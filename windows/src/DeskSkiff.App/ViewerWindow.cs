using System.Runtime.InteropServices;
using System.Text.Json;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Shapes;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.Wpf;

namespace DeskSkiff.App;

/// <summary>
/// One remote desktop session in its own window. Ported from the popup part of Core/Browser.swift,
/// Core/Views.swift (viewer header), Core/ViewerPaste.swift and Core/ViewerAudio.swift.
/// </summary>
public sealed class ViewerWindow : Window
{
    private static readonly List<ViewerWindow> open = [];

    private readonly WebView2 web = new();
    private readonly bool remember, sample;
    private readonly MachineLibrary library;
    private readonly Desktop? session;
    private Uri? viewerLaunch, viewerAddress;
    private ScriptWorld? world;
    private readonly ViewerPlayback playback = new();
    private CancellationTokenSource? observe;
    private CancellationTokenSource? pasteTask, clearNotice;
    private int pageNumber, audioRevision;
    private bool loading, videoPlaying, pasteBusy, closed;
    private string audio = "unknown", waiting = "Waiting for video", pasteNotice = "", note = "";

    private readonly TextBlock originText = new() { Foreground = Brushes.Gray, VerticalAlignment = VerticalAlignment.Center };
    private readonly Ellipse dot = new() { Width = 7, Height = 7, Margin = new Thickness(12, 0, 5, 0) };
    private readonly TextBlock statusText = new() { VerticalAlignment = VerticalAlignment.Center, TextTrimming = TextTrimming.CharacterEllipsis };
    private readonly Button audioButton = new() { Padding = new Thickness(8, 2, 8, 2), Margin = new Thickness(8, 0, 0, 0) };
    private readonly Button pasteButton = new()
    {
        Content = "Paste Text  Ctrl+Shift+V", Padding = new Thickness(8, 2, 8, 2), Margin = new Thickness(8, 0, 0, 0),
        ToolTip = "Paste plain text from this PC into the active remote desktop (Ctrl+Shift+V). Ctrl+V stays with the remote computer.",
    };
    private readonly Grid header = new() { Margin = new Thickness(12, 6, 12, 6) };
    private readonly TextBlock noteText = new()
    {
        Foreground = Brushes.Gray, Margin = new Thickness(10, 0, 10, 5), TextWrapping = TextWrapping.Wrap,
    };

    public CoreWebView2 Core => web.CoreWebView2;

    private ViewerWindow(bool remember, bool sample, Desktop? session, Uri? launch)
    {
        this.remember = remember;
        this.sample = sample;
        this.session = session;
        viewerLaunch = launch;
        library = Libraries.For(remember, sample);
        Width = 1100;
        Height = 760;
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        Title = session is null ? "Site Manager" : $"{session.Name} · {session.Site}";
        if (sample && session is not null) Title += " (Sample)";
        Icon = MainWindow.AppIcon;

        foreach (var column in new[] { GridLength.Auto, GridLength.Auto, new GridLength(1, GridUnitType.Star), GridLength.Auto, GridLength.Auto })
            header.ColumnDefinitions.Add(new ColumnDefinition { Width = column });
        var status = new StackPanel { Orientation = Orientation.Horizontal, Children = { dot, statusText } };
        Grid.SetColumn(status, 1);
        Grid.SetColumn(audioButton, 3);
        Grid.SetColumn(pasteButton, 4);
        header.Children.Add(originText);
        header.Children.Add(status);
        header.Children.Add(audioButton);
        header.Children.Add(pasteButton);
        audioButton.Click += async (_, _) => await ToggleAudioAsync();
        pasteButton.Click += (_, _) => PasteFromPc(shortcut: false, repeating: false);
        AutomationProperties_SetName(pasteButton, "Paste Text to Remote Desktop");

        var top = new StackPanel();
        if (!sample) { top.Children.Add(header); top.Children.Add(noteText); }
        top.Children.Add(new Border { Height = 1, Background = new SolidColorBrush(Color.FromArgb(40, 128, 128, 128)) });
        var layout = new DockPanel();
        DockPanel.SetDock(top, Dock.Top);
        layout.Children.Add(top);
        layout.Children.Add(web);
        Content = layout;

        web.PreviewKeyDown += OnWebKeyDown;
        PreviewKeyDown += OnWindowKeyDown;
        Deactivated += (_, _) => CancelPaste();
        Closed += OnClosed;
        Render();
    }

    private static void AutomationProperties_SetName(DependencyObject element, string name) =>
        System.Windows.Automation.AutomationProperties.SetName(element, name);

    /// <summary>Opens a window and waits until its CoreWebView2 exists. It hasn't navigated yet.</summary>
    public static async Task<ViewerWindow> OpenAsync(bool remember, bool sample, Desktop? session, Uri? launch)
    {
        var window = new ViewerWindow(remember, sample, session, launch);
        window.Show();
        await window.InitializeAsync();
        return window;
    }

    /// <summary>Brings an existing session window for this machine to the front.</summary>
    public static bool Show(MachineLibrary library, Desktop item)
    {
        if (library.WindowFor(item) is not ViewerWindow window) return false;
        if (window.WindowState == WindowState.Minimized) window.WindowState = WindowState.Normal;
        window.Activate();
        return true;
    }

    public void Navigate(Uri url) => Core.Navigate(url.AbsoluteUri);

    private async Task InitializeAsync()
    {
        await WebHost.InitializeAsync(web, remember, sample);
        world = await ScriptWorld.CreateAsync(Core);
        Core.NavigationStarting += (_, e) =>
        {
            if (!Access.Permits(e.Uri, sample))
            {
                e.Cancel = true;
                note = "Blocked a destination outside the allowed sites.";
                Render();
                return;
            }
            CancelPaste();
            ResetAudio();
            observe?.Cancel();
            videoPlaying = false;
            pageNumber++;
            loading = true;
            note = "";
            Render();
        };
        Core.NavigationCompleted += (_, e) =>
        {
            loading = false;
            if (playback.Recorded && viewerAddress is not null && CurrentUrl == Access.Clients) { Close(); return; }
            if (!e.IsSuccess && e.WebErrorStatus is not CoreWebView2WebErrorStatus.OperationCanceled)
                note = "Loading failed. Reload or open a new window.";
            Render();
            ObserveViewer();
        };
        Core.SourceChanged += (_, _) => { Render(); ObserveViewer(); };
        Core.WindowCloseRequested += (_, _) => Close();
        Core.NewWindowRequested += OnNewWindowRequested;
        Core.ProcessFailed += (_, _) => { note = "Loading failed. Reload or open a new window."; Render(); };
        if (session is not null)
        {
            library.Register(this, session);
            if (sample) library.Record(session);
        }
        open.Add(this);
    }

    private async void OnNewWindowRequested(object? sender, CoreWebView2NewWindowRequestedEventArgs e)
    {
        if (!Access.Permits(e.Uri, sample)) { e.Handled = true; return; }
        using var deferral = e.GetDeferral();
        try
        {
            var child = await OpenAsync(remember, sample, null, null);
            e.NewWindow = child.Core;
        }
        catch (Exception) { }
        e.Handled = true;
    }

    private Uri? CurrentUrl => WebHost.Parse(web.CoreWebView2?.Source);
    private string Origin => CurrentUrl?.Host ?? "";
    private bool HasViewer => viewerAddress is not null && CurrentUrl == viewerAddress && Origin == Access.HomeHost;

    private void Render()
    {
        if (closed) return;
        originText.Text = Origin.Length == 0 ? "Site Manager window" : Origin;
        var viewer = HasViewer;
        dot.Visibility = statusText.Visibility = pasteButton.Visibility = viewer ? Visibility.Visible : Visibility.Collapsed;
        dot.Fill = videoPlaying ? Brushes.LimeGreen : Brushes.Gray;
        statusText.Text = pasteNotice.Length > 0 ? pasteNotice
            : pasteBusy ? "Preparing paste…"
            : !videoPlaying ? waiting
            : audio == "videoOnly" ? "Video only"
            : audio == "waiting" ? "Waiting for audio"
            : "Video playing";
        statusText.ToolTip = audio == "videoOnly" ? "UniFi isn’t sending an audio track for this desktop." : statusText.Text;
        var canToggle = viewer && videoPlaying && audio is "muted" or "unmuted";
        audioButton.Visibility = canToggle ? Visibility.Visible : Visibility.Collapsed;
        audioButton.Content = audio == "muted" ? "🔈 Listen" : "🔊 Mute";
        audioButton.ToolTip = audio == "muted" ? "Play remote audio on this PC" : "Mute this viewer";
        pasteButton.IsEnabled = videoPlaying && !pasteBusy;
        noteText.Text = note;
        noteText.Visibility = note.Length > 0 ? Visibility.Visible : Visibility.Collapsed;
    }

    private Task<JsonElement> EvaluateAsync(string operation, Uri address, string text = "")
    {
        if (Access.ViewerBase(address) is null || CurrentUrl != address || loading || world is null)
            return Task.FromResult(JsonSerializer.SerializeToElement("changed"));
        var script = operation == "status" ? WebHost.Script("viewer-checks.js")
            : WebHost.Script("viewer-checks.js") + "\n" + WebHost.Script("viewer-panel.js");
        return world.CallAsync(script, new Dictionary<string, object?>
        {
            ["address"] = address.OriginalString,
            ["operation"] = operation,
            ["contents"] = text,
        }, userGesture: operation is "prepare" or "send");
    }

    private static string AsString(JsonElement value, string fallback) =>
        value.ValueKind == JsonValueKind.String ? value.GetString() ?? fallback : fallback;

    private async Task<string> PlaybackAsync(Uri address)
    {
        if (loading) return "loading";
        try { return AsString(await EvaluateAsync("status", address), "unavailable"); }
        catch (Exception) { return "unavailable"; }
    }

    private async Task<bool> InlinePlaybackAsync()
    {
        if (world is null || CurrentUrl is not { } url || !WebHost.IsHome(url)) return false;
        try
        {
            var result = await world.CallAsync(WebHost.Script("viewer-checks.js"), new Dictionary<string, object?>
            {
                ["address"] = url.OriginalString,
                ["operation"] = "inline",
            });
            return result.ValueKind == JsonValueKind.True;
        }
        catch (Exception) { return false; }
    }

    private async Task<string> AudioAsync(Uri address, bool? muted = null)
    {
        if (Access.ViewerBase(address) is null || CurrentUrl != address || loading || world is null) return "unknown";
        try
        {
            var value = await world.CallAsync(WebHost.Script("viewer-audio.js"), new Dictionary<string, object?>
            {
                ["address"] = address.OriginalString,
                ["action"] = muted is null ? "inspect" : muted.Value ? "mute" : "listen",
            }, userGesture: muted is not null);
            if (CurrentUrl != address || loading) return "unknown";
            return AsString(value, "unknown") is var raw && raw is "videoOnly" or "waiting" or "muted" or "unmuted" ? raw : "unknown";
        }
        catch (Exception) { return "unknown"; }
    }

    private void ResetAudio()
    {
        audioRevision++;
        audio = "unknown";
    }

    private async Task ToggleAudioAsync()
    {
        if (sample || !videoPlaying || loading || !HasViewer || viewerAddress is not { } address ||
            audio is not ("muted" or "unmuted")) return;
        var revision = ++audioRevision;
        var result = await AudioAsync(address, muted: audio == "unmuted");
        if (revision != audioRevision || CurrentUrl != address || !HasViewer || !videoPlaying) return;
        audio = result;
        Render();
    }

    // A playing video is a better signal than a page load. Keep checking so the window
    // also reflects a reconnect or a disconnect.
    private void ObserveViewer()
    {
        if (sample || loading || closed || CurrentUrl is not { } address || address.Host != Access.HomeHost) return;
        viewerLaunch ??= Access.ViewerBase(address);
        var launch = viewerLaunch;
        if (launch is null && session is null) return;
        observe?.Cancel();
        var cancel = observe = new CancellationTokenSource();
        _ = ObserveLoopAsync(launch, cancel.Token);
    }

    private async Task ObserveLoopAsync(Uri? launch, CancellationToken token)
    {
        try
        {
            while (!token.IsCancellationRequested && !closed)
            {
                var current = CurrentUrl;
                bool status;
                if (launch is not null)
                {
                    if (playback.Recorded && current == Access.Clients) { Close(); return; }
                    if (current is not null && Access.MatchesViewer(current, launch))
                    {
                        if (viewerAddress != current)
                        {
                            CancelPaste();
                            ResetAudio();
                            viewerAddress = current;
                        }
                        var state = await PlaybackAsync(current);
                        if (token.IsCancellationRequested) return;
                        waiting = Paste.PlaybackMessage(state);
                        status = state == "playing";
                        if (status)
                        {
                            var revision = audioRevision;
                            var result = await AudioAsync(current);
                            if (token.IsCancellationRequested) return;
                            if (revision == audioRevision) audio = result;
                        }
                    }
                    else
                    {
                        viewerAddress = null;
                        status = false;
                    }
                }
                else status = await InlinePlaybackAsync();
                if (token.IsCancellationRequested || closed) return;
                var playing = status && !loading && CurrentUrl == current;
                if (!playing && audio != "unknown") ResetAudio();
                videoPlaying = playing;
                if (session is not null && playback.RecordFirstPlayback(playing, sample)) library.Record(session);
                if (videoPlaying && note.StartsWith("Opening ", StringComparison.Ordinal)) note = "";
                if (launch is null)
                {
                    if (videoPlaying && note.Length == 0) note = "Video playback detected";
                    if (!videoPlaying && note == "Video playback detected") note = "";
                }
                Render();
                await Task.Delay(TimeSpan.FromSeconds(videoPlaying ? 3 : 1), token);
            }
        }
        catch (OperationCanceledException) { }
    }

    // --- Paste -------------------------------------------------------------------------------

    [DllImport("user32.dll")]
    private static extern uint GetClipboardSequenceNumber();

    private static bool PasteKeys(KeyEventArgs e) =>
        Paste.IsPasteShortcut(
            ctrl: Keyboard.Modifiers.HasFlag(ModifierKeys.Control),
            shift: Keyboard.Modifiers.HasFlag(ModifierKeys.Shift),
            alt: Keyboard.Modifiers.HasFlag(ModifierKeys.Alt),
            win: Keyboard.Modifiers.HasFlag(ModifierKeys.Windows),
            key: (e.Key == Key.System ? e.SystemKey : e.Key) == Key.V ? 'V' : '\0');

    // WebView2 forwards accelerator keys such as Ctrl+Shift+V here before the page sees them.
    private void OnWebKeyDown(object sender, KeyEventArgs e)
    {
        if (PasteKeys(e) && PasteFromPc(shortcut: true, repeating: e.IsRepeat, webFocused: true)) e.Handled = true;
    }

    private void OnWindowKeyDown(object sender, KeyEventArgs e)
    {
        if (e.Handled || ReferenceEquals(e.OriginalSource, web) || !PasteKeys(e)) return;
        if (PasteFromPc(shortcut: true, repeating: e.IsRepeat, webFocused: false)) e.Handled = true;
    }

    /// <summary>Only a user action in this window can start a transfer. Returns whether the key was consumed.</summary>
    private bool PasteFromPc(bool shortcut, bool repeating, bool webFocused = false)
    {
        if (sample || viewerAddress is not { } address || CurrentUrl != address || loading) return false;
        // Never forward the literal V to the remote machine if this window can't safely paste.
        if (!IsActive) { ShowNotice("Activate this viewer to paste."); return true; }
        if (shortcut && !webFocused) { ShowNotice("Click the remote desktop first."); return true; }
        if (repeating || pasteBusy) return true;
        clearNotice?.Cancel();
        pasteNotice = "";
        pasteBusy = true;
        Render();
        var change = GetClipboardSequenceNumber();
        var page = pageNumber;
        var cancel = pasteTask = new CancellationTokenSource();
        bool Valid() => !cancel.IsCancellationRequested && IsActive && pageNumber == page &&
                        CurrentUrl == address && !loading && (!shortcut || web.IsKeyboardFocusWithin);
        // Let the accelerator handler return before talking to WebView2 again.
        Dispatcher.InvokeAsync(async () =>
        {
            var result = await DeliverAsync(address, change, Valid, cancel.Token);
            if (cancel.IsCancellationRequested) return;
            pasteBusy = false;
            if (!Valid()) { Render(); return; }
            if (result == "editing")
            {
                if (shortcut && GetClipboardSequenceNumber() == change) await InsertTextAsync();
                else ShowNotice("Click the remote desktop first.");
                Render();
                return;
            }
            ShowNotice(Paste.Message(result));
        });
        return true;
    }

    // A text field in the page itself has focus: paste plain text there, as the browser would.
    private async Task InsertTextAsync()
    {
        if (!TryReadClipboard(out var text, out _)) return;
        try { await Core.CallDevToolsProtocolMethodAsync("Input.insertText", JsonSerializer.Serialize(new { text })); }
        catch (Exception) { }
    }

    private static bool TryReadClipboard(out string text, out Paste.Failure failure)
    {
        text = "";
        try
        {
            var hasFiles = Clipboard.ContainsFileDropList();
            var value = Clipboard.ContainsText(TextDataFormat.UnicodeText) ? Clipboard.GetText(TextDataFormat.UnicodeText) : null;
            failure = Paste.Validate(value, hasFiles);
            if (failure != Paste.Failure.None) return false;
            text = value!;
            return true;
        }
        catch (COMException) { failure = Paste.Failure.Unsupported; return false; }
    }

    private async Task<string> DeliverAsync(Uri address, uint change, Func<bool> isCurrent, CancellationToken token)
    {
        bool Current() => isCurrent() && !token.IsCancellationRequested && CurrentUrl == address &&
                          GetClipboardSequenceNumber() == change;
        try
        {
            if (!Current()) return "changed";
            var probe = AsString(await EvaluateAsync("probe", address), "unsupported");
            if (!Current()) return "changed";
            if (probe != "ready") return probe;
            if (!TryReadClipboard(out var text, out var failure))
                return failure switch
                {
                    Paste.Failure.TooLarge => "tooLarge",
                    Paste.Failure.Unsupported => "unsupported",
                    _ => "noText",
                };
            if (!Current()) return "changed";
            var prepared = AsString(await EvaluateAsync("prepare", address), "unsupported");
            if (!Current()) return "changed";
            if (prepared != "prepared") return prepared;
            var filled = AsString(await EvaluateAsync("fill", address, text), "review");
            if (!Current()) return "review";
            if (filled != "filled") return filled;
            // Never retry a send. A dismissed popover or a navigation can race the reply.
            return AsString(await EvaluateAsync("send", address, text), "review");
        }
        catch (Exception) { return "review"; }
    }

    private void ShowNotice(string message)
    {
        pasteNotice = message;
        Render();
        var cancel = clearNotice = new CancellationTokenSource();
        _ = Task.Delay(TimeSpan.FromSeconds(5), cancel.Token).ContinueWith(_ =>
        {
            if (cancel.IsCancellationRequested) return;
            pasteNotice = "";
            Render();
        }, CancellationToken.None, TaskContinuationOptions.OnlyOnRanToCompletion, TaskScheduler.FromCurrentSynchronizationContext());
    }

    private void CancelPaste()
    {
        pasteTask?.Cancel();
        clearNotice?.Cancel();
        pasteBusy = false;
        pasteNotice = "";
        Render();
    }

    private void OnClosed(object? sender, EventArgs e)
    {
        CancelPaste();
        closed = true;
        library.Unregister(this);
        observe?.Cancel();
        open.Remove(this);
        web.Dispose();
    }
}
