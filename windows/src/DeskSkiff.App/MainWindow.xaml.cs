using System.Diagnostics;
using System.Reflection;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Shapes;

namespace DeskSkiff.App;

/// <summary>Welcome, gallery and Site Manager in one window. Ported from App/DeskSkiff.swift and App/Gallery.swift.</summary>
public partial class MainWindow : Window
{
    public enum Request { Default, Welcome, Sample }

    public static readonly BitmapImage AppIcon = new(new Uri("pack://application:,,,/Assets/DeskSkiff.png"));
    public static readonly string Version =
        Assembly.GetExecutingAssembly().GetCustomAttribute<AssemblyInformationalVersionAttribute>()?.InformationalVersion
            .Split('+')[0] ?? "";

    private DirectorySession? browser;
    private bool restoring, managerRequested, listMode;
    private CollectionFilter filter = new CollectionFilter.All();
    private string query = "";
    private DesktopId? selected;
    private Desktop? directorySelection;
    private bool updatingFilters;

    public MainWindow(Request request)
    {
        InitializeComponent();
        Icon = WelcomeIcon.Source = SidebarIcon.Source = AppIcon;
        WelcomeVersion.Text = Version;
        SidebarVersion.Text = "Version " + Version;
        listMode = Settings.Current.ListMode;
        ListToggle.IsChecked = listMode;
        RememberBox.IsChecked = Settings.Current.RememberSignIn;
        UpdateRememberHint();
#if SAMPLE
        SampleButton.Visibility = Visibility.Visible;
#endif
        Loaded += (_, _) => Begin(request);
    }

    // Resolve once. Changing the preference on Welcome never starts a session.
    private void Begin(Request request)
    {
#if SAMPLE
        if (request == Request.Sample) { Open(new DirectorySession(remember: false, sample: true)); return; }
#endif
        if (request == Request.Default && Settings.Current.RememberSignIn)
        {
            restoring = true;
            Open(new DirectorySession(remember: true, sample: false));
            return;
        }
        WelcomePanel.Visibility = Visibility.Visible;
        Workspace.Visibility = Visibility.Collapsed;
    }

    private async void Open(DirectorySession session)
    {
        browser = session;
        WelcomePanel.Visibility = Visibility.Collapsed;
        Workspace.Visibility = Visibility.Visible;
        WebSlot.Child = session.Web;
        session.Changed += (_, _) => Dispatcher.InvokeAsync(Refresh);
        session.Library.Changed += (_, _) => Dispatcher.InvokeAsync(Refresh);
        session.InlineViewerOpened += (_, _) => { managerRequested = true; Refresh(); };
        Refresh();
        if (restoring) _ = StopRestoringLaterAsync();
        try
        {
            await session.InitializeAsync();
            session.Start();
        }
        catch (Exception e)
        {
            restoring = false;
            MessageBox.Show(this, "DeskSkiff couldn’t start its web view: " + e.Message, "DeskSkiff");
        }
        Refresh();
    }

    private async Task StopRestoringLaterAsync()
    {
        // Let the user inspect an empty directory or an unexpected page.
        await Task.Delay(TimeSpan.FromSeconds(6));
        restoring = false;
        Refresh();
    }

    private List<Desktop> Machines => browser is null ? [] : browser.Library.Machines(browser.Cards);

    private bool SignedInDirectory => browser is not null &&
        (browser.Sample || (browser.Origin == Access.HomeHost && !browser.Loading && !browser.RequiresSignIn));

    private bool ShowingGallery => SignedInDirectory && !managerRequested && Machines.Count > 0;

    private bool wasSignIn;

    private void Refresh()
    {
        if (browser is null) return;
        if (browser.HasStartupResult) restoring = false;
        if (browser.RequiresSignIn && !wasSignIn)
        {
            managerRequested = false;
            filter = new CollectionFilter.All();
            selected = null;
            SearchBox.Text = "";
        }
        wasSignIn = browser.RequiresSignIn;
        var machines = Machines;
        if (filter is CollectionFilter.Site site && machines.All(m => m.Site != site.Name)) filter = new CollectionFilter.All();

        var gallery = ShowingGallery;
        RestoringPanel.Visibility = restoring ? Visibility.Visible : Visibility.Collapsed;
        GalleryPanel.Visibility = gallery ? Visibility.Visible : Visibility.Collapsed;
        GallerySidebar.Visibility = gallery ? Visibility.Visible : Visibility.Collapsed;
        DirectorySidebar.Visibility = gallery ? Visibility.Collapsed : Visibility.Visible;
        // The page stays loaded at full size under the gallery, but takes no input there.
        browser.Web.IsHitTestVisible = !gallery && !restoring;
        browser.Web.Focusable = !gallery && !restoring;

        foreach (var button in new UIElement[] { ListToggle, ManagerButton })
            button.Visibility = gallery ? Visibility.Visible : Visibility.Collapsed;
        foreach (var button in new UIElement[] { BackButton, ReloadButton })
            button.Visibility = gallery ? Visibility.Collapsed : Visibility.Visible;
        GalleryButton.Visibility = !gallery && SignedInDirectory && machines.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
        ClientsButton.Visibility = !gallery && !browser.Sample ? Visibility.Visible : Visibility.Collapsed;
        ClientsButton.IsEnabled = !browser.Loading && browser.Origin == Access.HomeHost;
        ScanButton.Content = gallery ? "⟳ Scan Cards" : "Scan Cards";
        ScanButton.IsEnabled = gallery ? !browser.Connecting : !browser.Loading && SignedInDirectory;

        var matches = browser.Library.Filtered(machines, filter, query);
        if (gallery)
        {
            HeaderTitle.Text = filter.Title;
            var count = matches.Count == 1 ? "1 machine" : $"{matches.Count} machines";
            HeaderSubtitle.Text = browser.Sample ? "Offline Sample · " + count : count;
            Title = "DeskSkiff — " + filter.Title;
            RefreshFilters(machines);
            RefreshGallery(matches);
        }
        else
        {
            HeaderTitle.Text = "DeskSkiff " + Version;
            HeaderSubtitle.Text = browser.Sample ? "Offline Sample" : browser.Origin;
            Title = "DeskSkiff";
            RefreshDirectory();
        }
    }

    // --- Gallery ---------------------------------------------------------------------------

    private void RefreshFilters(List<Desktop> machines)
    {
        updatingFilters = true;
        FilterList.Items.Clear();
        void Header(string text) => FilterList.Items.Add(new ListBoxItem
        {
            Content = new TextBlock { Text = text, FontSize = 12, FontWeight = FontWeights.Bold, Foreground = Brushes.Gray },
            IsEnabled = false, Margin = new Thickness(4, 10, 0, 2),
        });
        void Row(CollectionFilter item, string glyph)
        {
            var row = new DockPanel { Margin = new Thickness(4, 3, 4, 3) };
            var badge = new TextBlock { Text = browser!.Library.Filtered(machines, item).Count.ToString(), Foreground = Brushes.Gray };
            DockPanel.SetDock(badge, Dock.Right);
            row.Children.Add(badge);
            row.Children.Add(new TextBlock { Text = $"{glyph}  {item.Title}", TextTrimming = TextTrimming.CharacterEllipsis });
            var entry = new ListBoxItem { Content = row, Tag = item, HorizontalContentAlignment = HorizontalAlignment.Stretch };
            FilterList.Items.Add(entry);
            if (item == filter) FilterList.SelectedItem = entry;
        }
        Header("Library");
        Row(new CollectionFilter.All(), "🖥");
        Row(new CollectionFilter.Favorites(), "☆");
        Row(new CollectionFilter.Recent(), "🕘");
        Row(new CollectionFilter.Sessions(), "🗗");
        Header("Sites");
        foreach (var site in machines.Select(m => m.Site).Distinct().Order(StringComparer.CurrentCultureIgnoreCase))
            Row(new CollectionFilter.Site(site), "🏢");
        updatingFilters = false;
    }

    private void RefreshGallery(List<Desktop> items)
    {
        Tiles.Children.Clear();
        GalleryEmpty.Visibility = items.Count == 0 ? Visibility.Visible : Visibility.Collapsed;
        GalleryScroll.Visibility = items.Count == 0 ? Visibility.Collapsed : Visibility.Visible;
        if (items.Count == 0)
        {
            GalleryEmptyTitle.Text = query.Length > 0 ? "No matching machines" : filter.Title;
            GalleryEmptyHint.Text = query.Length > 0 ? $"Try another name or site in {filter.Title}." : filter.Hint;
            GalleryEmptyClear.Visibility = query.Length > 0 ? Visibility.Visible : Visibility.Collapsed;
        }
        var width = Math.Max(245, Math.Min(380, (GalleryScroll.ActualWidth - 48) / Math.Max(1, Math.Floor((GalleryScroll.ActualWidth - 48) / 265))) - 20);
        foreach (var item in items) Tiles.Children.Add(Tile(item, listMode ? Math.Max(400, GalleryScroll.ActualWidth - 60) : width));
        GalleryFooter.Text = browser!.Connecting ? "Opening session…"
            : browser.ConnectionIssue ?? (browser.Sample ? "Double-click to open a sample window. No computer will be contacted."
                                                         : "Double-click a machine to open it in its own window.");
        ClearRecentButton.Visibility = filter is CollectionFilter.Recent && browser.Library.RecentIds.Count > 0
            ? Visibility.Visible : Visibility.Collapsed;
    }

    private static readonly (Color, Color, Color)[] Palettes =
    [
        (Color.FromRgb(0x14, 0x2d, 0x53), Color.FromRgb(0x31, 0x8c, 0xf0), Color.FromRgb(0x76, 0xe5, 0xcd)),
        (Color.FromRgb(0x44, 0x25, 0x44), Color.FromRgb(0xbb, 0x56, 0x40), Color.FromRgb(0xff, 0xce, 0x88)),
        (Color.FromRgb(0x20, 0x24, 0x4e), Color.FromRgb(0x67, 0x5a, 0xdd), Color.FromRgb(0xb7, 0xcc, 0xff)),
        (Color.FromRgb(0x10, 0x3b, 0x3a), Color.FromRgb(0x23, 0x8f, 0x7c), Color.FromRgb(0xc8, 0xf0, 0xa8)),
    ];

    // A stable illustration per machine name. No screenshots of remote desktops are taken.
    private static Brush Seascape(string name)
    {
        var hash = name.Aggregate(17, (h, c) => unchecked(h * 31 + c));
        var (a, b, c) = Palettes[(hash & 0x7fffffff) % Palettes.Length];
        return new LinearGradientBrush(new GradientStopCollection
        {
            new(a, 0), new(b, 0.55), new(c, 1),
        }, new Point(0, 0), new Point(1, 1));
    }

    private FrameworkElement Tile(Desktop item, double width)
    {
        var library = browser!.Library;
        var isOpen = library.HasWindow(item);
        var busy = item.InUse && !isOpen;
        var status = isOpen ? "Window open" : browser.Sample ? "Sample" : busy ? "In use" : item.Offline ? "Offline" : "Available";
        var needsManager = !isOpen && (busy || item.Offline);
        var actionTitle = isOpen ? "Show" : needsManager ? "Locate" : "Connect";
        var favorite = library.IsFavorite(item);
        var isSelected = selected == item.Id;

        void Activate()
        {
            selected = item.Id;
            if (ViewerWindow.Show(library, item)) return;
            if (needsManager) { Locate(item); return; }
            _ = browser!.ConnectAsync(item);
        }

        var picture = new Border
        {
            Background = Seascape(item.Name),
            Height = listMode ? 56 : width / 1.78,
            Width = listMode ? 95 : double.NaN,
            CornerRadius = listMode ? new CornerRadius(9) : new CornerRadius(15, 15, 0, 0),
            Child = new TextBlock
            {
                Text = "🖥", FontSize = listMode ? 20 : 40, Foreground = new SolidColorBrush(Color.FromArgb(200, 255, 255, 255)),
                HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center,
            },
        };
        var caption = new StackPanel { Margin = listMode ? new Thickness(14, 0, 0, 0) : new Thickness(15, 10, 15, 10), VerticalAlignment = VerticalAlignment.Center };
        caption.Children.Add(new TextBlock { Text = item.Name, FontWeight = FontWeights.SemiBold, FontSize = 14, TextTrimming = TextTrimming.CharacterEllipsis });
        caption.Children.Add(new TextBlock { Text = item.Site, Foreground = Brushes.Gray, TextTrimming = TextTrimming.CharacterEllipsis });

        var dotColor = isOpen ? Brushes.DodgerBlue : busy ? Brushes.Orange : (browser.Sample || item.Offline) ? Brushes.Gray : Brushes.LimeGreen;
        var statusLabel = new Border
        {
            Background = new SolidColorBrush(Color.FromArgb(225, 255, 255, 255)), CornerRadius = new CornerRadius(12),
            Padding = new Thickness(10, 3, 10, 3), VerticalAlignment = VerticalAlignment.Center,
            Child = new StackPanel
            {
                Orientation = Orientation.Horizontal,
                Children =
                {
                    new Ellipse { Width = 7, Height = 7, Fill = dotColor, Margin = new Thickness(0, 0, 6, 0) },
                    new TextBlock { Text = status, FontSize = 12, FontWeight = FontWeights.Medium },
                },
            },
        };
        var star = new Button
        {
            Content = favorite ? "★" : "☆", Foreground = favorite ? Brushes.Orange : Brushes.Black, FontSize = 15,
            Background = new SolidColorBrush(Color.FromArgb(225, 255, 255, 255)), BorderThickness = new Thickness(0),
            Width = 28, Height = 28, Padding = new Thickness(0), Margin = new Thickness(8, 0, 0, 0),
            ToolTip = favorite ? "Remove from Favorites" : "Add to Favorites",
        };
        System.Windows.Automation.AutomationProperties.SetName(star, $"{star.ToolTip} · {item.Name}");
        star.Click += (_, e) => { library.ToggleFavorite(item); e.Handled = true; };
        var action = new Button
        {
            Content = actionTitle, IsEnabled = !(browser.Connecting && !isOpen), ToolTip = $"{actionTitle} {item.Name}",
            VerticalAlignment = VerticalAlignment.Center,
        };
        action.Click += (_, e) => { Activate(); e.Handled = true; };

        var menu = new ContextMenu();
        if (isOpen) AddMenu(menu, "Show Session", Activate);
        var connect = AddMenu(menu, "Connect in New Window", () => _ = browser!.ConnectAsync(item));
        connect.IsEnabled = !(item.InUse || item.Offline || browser.Connecting || !browser.Cards.Contains(item));
        AddMenu(menu, "Locate Card in Site Manager", () => Locate(item));
        menu.Items.Add(new Separator());
        AddMenu(menu, favorite ? "Remove from Favorites" : "Add to Favorites", () => library.ToggleFavorite(item));

        FrameworkElement body;
        if (listMode)
        {
            var row = new DockPanel { Margin = new Thickness(10) };
            foreach (var right in new FrameworkElement[] { action, star, statusLabel })
            {
                DockPanel.SetDock(right, Dock.Right);
                right.Margin = new Thickness(10, 0, 0, 0);
                row.Children.Add(right);
            }
            DockPanel.SetDock(picture, Dock.Left);
            row.Children.Add(picture);
            row.Children.Add(caption);
            body = row;
        }
        else
        {
            var grid = new Grid();
            grid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            grid.RowDefinitions.Add(new RowDefinition { Height = new GridLength(66) });
            grid.Children.Add(picture);
            var overlay = new DockPanel { Margin = new Thickness(11), VerticalAlignment = VerticalAlignment.Top };
            DockPanel.SetDock(star, Dock.Right);
            overlay.Children.Add(star);
            statusLabel.HorizontalAlignment = HorizontalAlignment.Left;
            overlay.Children.Add(statusLabel);
            grid.Children.Add(overlay);
            Grid.SetRow(caption, 1);
            caption.Margin = new Thickness(15, 0, 100, 0);
            grid.Children.Add(caption);
            Grid.SetRow(action, 1);
            action.HorizontalAlignment = HorizontalAlignment.Right;
            action.Margin = new Thickness(0, 0, 14, 0);
            grid.Children.Add(action);
            body = grid;
        }

        var tile = new Border
        {
            Child = body, Width = width, Margin = new Thickness(10), CornerRadius = new CornerRadius(16),
            Background = Brushes.White, Cursor = Cursors.Hand, Focusable = true, ContextMenu = menu,
            BorderBrush = isSelected ? (Brush)FindResource("Accent") : new SolidColorBrush(Color.FromArgb(25, 0, 0, 0)),
            BorderThickness = new Thickness(isSelected ? 2.5 : 1),
            ToolTip = needsManager ? "Double-click to locate the card in Site Manager." : $"Double-click to open {item.Name}.",
        };
        tile.Tag = item.Id;
        System.Windows.Automation.AutomationProperties.SetName(tile, $"{item.Name}, {item.Site}, {status}");
        tile.MouseLeftButtonDown += (_, e) =>
        {
            if (e.ClickCount == 2) Activate();
            else { selected = item.Id; Highlight(); tile.Focus(); }
        };
        tile.KeyDown += (_, e) => { if (e.Key == Key.Enter) { Activate(); e.Handled = true; } };
        return tile;
    }

    // Update the selection outline in place. Rebuilding the tiles would interrupt a double-click.
    private void Highlight()
    {
        foreach (var tile in Tiles.Children.OfType<Border>())
        {
            var on = tile.Tag is DesktopId id && id == selected;
            tile.BorderBrush = on ? (Brush)FindResource("Accent") : new SolidColorBrush(Color.FromArgb(25, 0, 0, 0));
            tile.BorderThickness = new Thickness(on ? 2.5 : 1);
        }
    }

    private static MenuItem AddMenu(ContextMenu menu, string header, Action action)
    {
        var item = new MenuItem { Header = header };
        item.Click += (_, _) => action();
        menu.Items.Add(item);
        return item;
    }

    private void Locate(Desktop item)
    {
        managerRequested = true;
        Refresh();
        _ = browser!.FindAsync(item);
    }

    // --- Directory sidebar (Site Manager mode) ---------------------------------------------

    private void RefreshDirectory()
    {
        var text = DirectoryFilter.Text;
        var matches = browser!.Cards.Where(c => text.Length == 0 ||
            c.Name.Contains(text, StringComparison.CurrentCultureIgnoreCase) ||
            c.Site.Contains(text, StringComparison.CurrentCultureIgnoreCase)).ToList();
        DirectoryList.SelectionChanged -= OnDirectorySelection;
        DirectoryList.Items.Clear();
        foreach (var item in matches)
        {
            var panel = new StackPanel { Margin = new Thickness(4, 3, 4, 3) };
            panel.Children.Add(new TextBlock { Text = (item.HasAnchor ? "🔗 " : "🖥 ") + item.Name, FontWeight = FontWeights.Medium });
            panel.Children.Add(new TextBlock { Text = item.Site, FontSize = 12, Opacity = 0.78 });
            var entry = new ListBoxItem
            {
                Content = panel, Tag = item, ToolTip = "Click to locate. Double-click to open a separate window.",
            };
            var menu = new ContextMenu();
            AddMenu(menu, "Connect in New Window", () => _ = browser.ConnectAsync(item));
            AddMenu(menu, "Locate Card", () => _ = browser.FindAsync(item));
            entry.ContextMenu = menu;
            DirectoryList.Items.Add(entry);
            if (item == directorySelection) DirectoryList.SelectedItem = entry;
        }
        DirectoryList.SelectionChanged += OnDirectorySelection;
        DirectoryCount.Text = browser.Cards.Count > 0 ? matches.Count.ToString() : "";
        DirectoryEmpty.Text = matches.Count > 0 ? "" : text.Length > 0 ? "No matching desktops"
            : browser.Loading ? "Loading…" : "Waiting for desktops";
        ConnectButton.IsEnabled = !browser.Connecting && !browser.Loading && directorySelection is not null &&
                                  matches.Contains(directorySelection);
        OpenedChildText.Visibility = browser.OpenedChild ? Visibility.Visible : Visibility.Collapsed;
        DirectoryNote.Text = browser.Note;
    }

    private void OnDirectorySelection(object sender, SelectionChangedEventArgs e)
    {
        if (DirectoryList.SelectedItem is not ListBoxItem { Tag: Desktop item }) return;
        directorySelection = item;
        _ = browser!.FindAsync(item);
    }

    private void OnDirectoryDoubleClick(object sender, MouseButtonEventArgs e)
    {
        if (DirectoryList.SelectedItem is ListBoxItem { Tag: Desktop item }) _ = browser!.ConnectAsync(item);
    }

    private void OnConnectSelected(object sender, RoutedEventArgs e)
    {
        if (directorySelection is { } item) _ = browser!.ConnectAsync(item);
    }

    private void OnDirectoryFilterChanged(object sender, TextChangedEventArgs e) { if (browser is not null) RefreshDirectory(); }

    // --- Commands ----------------------------------------------------------------------------

    private void OnFilterChanged(object sender, SelectionChangedEventArgs e)
    {
        if (updatingFilters || FilterList.SelectedItem is not ListBoxItem { Tag: CollectionFilter item }) return;
        filter = item;
        Refresh();
    }

    private void OnSearchChanged(object sender, TextChangedEventArgs e)
    {
        query = SearchBox.Text;
        ClearSearch.Visibility = query.Length > 0 ? Visibility.Visible : Visibility.Collapsed;
        Refresh();
    }

    private void OnClearSearch(object sender, RoutedEventArgs e) => SearchBox.Text = "";
    private void OnClearRecent(object sender, RoutedEventArgs e) => browser?.Library.ClearRecent();

    private void OnListToggle(object sender, RoutedEventArgs e)
    {
        listMode = ListToggle.IsChecked == true;
        Settings.Current.ListMode = listMode;
        Settings.Current.Save();
        Refresh();
    }

    private void OnShowGallery(object sender, RoutedEventArgs e) { managerRequested = false; Refresh(); }
    private void OnShowManager(object sender, RoutedEventArgs e) { managerRequested = true; Refresh(); }
    private void OnBack(object sender, RoutedEventArgs e) => browser?.GoBack();
    private void OnReload(object sender, RoutedEventArgs e) => browser?.Reload();
    private void OnClients(object sender, RoutedEventArgs e) => browser?.Start();
    private void OnScan(object sender, RoutedEventArgs e) => _ = browser?.FindAsync();
    private void OnStopRestoring(object sender, RoutedEventArgs e) { restoring = false; Refresh(); }

    private void OnOpenManager(object sender, RoutedEventArgs e) =>
        Open(new DirectorySession(remember: RememberBox.IsChecked == true, sample: false));

    private void OnSample(object sender, RoutedEventArgs e) => Open(new DirectorySession(remember: false, sample: true));

    private void OnRememberChanged(object sender, RoutedEventArgs e)
    {
        Settings.Current.RememberSignIn = RememberBox.IsChecked == true;
        Settings.Current.Save();
        UpdateRememberHint();
    }

    private void UpdateRememberHint() => RememberHint.Text = RememberBox.IsChecked == true
        ? "Open my computers automatically and save sign-in, favorites and recent machine names on this PC."
        : "Private windows share a sign-in until you quit.";

    private void OnOpenBrowser(object sender, RoutedEventArgs e) => OpenExternal(Access.Clients.AbsoluteUri);
    private void OnReleases(object sender, RoutedEventArgs e) => OpenExternal("https://github.com/jdungen/DeskSkiff/releases");

    private static void OpenExternal(string url) =>
        Process.Start(new ProcessStartInfo(url) { UseShellExecute = true });

    private void OnNewWindow(object sender, RoutedEventArgs e) => new MainWindow(Request.Default).Show();
    private void OnShowWelcome(object sender, RoutedEventArgs e) => new MainWindow(Request.Welcome).Show();

    private void OnAbout(object sender, RoutedEventArgs e) => MessageBox.Show(this,
        $"DeskSkiff for Windows {Version}\n\nA Windows port of DeskSkiff by Omar Shahine (MIT license).\n" +
        "Your UniFi remote desktops, each in its own window.\n\nhttps://github.com/jdungen/DeskSkiff",
        "About DeskSkiff", MessageBoxButton.OK, MessageBoxImage.Information);

    protected override void OnRenderSizeChanged(SizeChangedInfo sizeInfo)
    {
        base.OnRenderSizeChanged(sizeInfo);
        if (ShowingGallery) Refresh();
    }
}
