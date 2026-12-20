using System.Text.Json;
using System.Windows;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.Wpf;

namespace DeskSkiff.App;

/// <summary>
/// The Site Manager page behind the gallery. Ported from Core/Browser.swift (directory part).
/// </summary>
public sealed class DirectorySession
{
    public WebView2CompositionControl Web { get; } = new() { DefaultBackgroundColor = System.Drawing.Color.White };
    public bool Remember { get; }
    public bool Sample { get; }
    public MachineLibrary Library { get; }

    public IReadOnlyList<Desktop> Cards { get; private set; } = [];
    public string Note { get; private set; } = "";
    public string Origin { get; private set; } = "";
    public bool Loading { get; private set; }
    public bool RequiresSignIn { get; private set; }
    public bool DirectoryFailed { get; private set; }
    public bool Connecting { get; private set; }
    public string? ConnectionIssue { get; private set; }
    public bool OpenedChild { get; private set; }
    public bool Ready { get; private set; }

    public bool HasStartupResult =>
        RequiresSignIn || DirectoryFailed || (!Loading && Origin == Access.HomeHost && Cards.Count > 0);

    public event EventHandler? Changed;

    private ScriptWorld? world;
    private int revision, pageNumber;
    private bool visited, enabled, manual;
    private Desktop? pending;

    public DirectorySession(bool remember, bool sample)
    {
        Remember = remember;
        Sample = sample;
        Library = Libraries.For(remember, sample);
    }

    private void Notify() => Changed?.Invoke(this, EventArgs.Empty);

    public async Task InitializeAsync()
    {
        await WebHost.InitializeAsync(Web, Remember, Sample);
        var core = Web.CoreWebView2;
        core.Settings.AreDefaultScriptDialogsEnabled = true;
        world = await ScriptWorld.CreateAsync(core, binding: "deskSkiffDirectory");
        world.BindingCalled += OnDirectoryMessage;
        core.NavigationStarting += OnNavigationStarting;
        core.ContentLoading += (_, _) => { Origin = WebHost.Parse(core.Source)?.Host ?? ""; Notify(); };
        core.NavigationCompleted += OnNavigationCompleted;
        core.ProcessFailed += (_, _) => Failed(cancelled: false);
        core.NewWindowRequested += OnNewWindowRequested;
        core.SourceChanged += (_, _) => { Origin = WebHost.Parse(core.Source)?.Host ?? ""; Notify(); };
        Ready = true;
    }

    public void Start()
    {
        visited = enabled = manual = false;
        if (Web.CoreWebView2 is not { } core) return;
#if SAMPLE
        if (Sample) { core.NavigateToString(WebHost.Script("sample.html")); return; }
#endif
        core.Navigate(Access.Clients.AbsoluteUri);
    }

    public void GoBack() { if (Web.CoreWebView2?.CanGoBack == true) Web.CoreWebView2.GoBack(); }

    public void Reload()
    {
        if (Sample || Web.CoreWebView2?.Source is null or "about:blank") Start();
        else Web.CoreWebView2.Reload();
    }

    private Uri? Current => WebHost.Parse(Web.CoreWebView2?.Source);

    // Only "connect" follows a native click; it may need activation to open the viewer pop-up.
    private Task<JsonElement> RunAsync(string operation, Desktop? item = null, int ticket = 0) =>
        world!.CallAsync(WebHost.Script("directory.js"), new Dictionary<string, object?>
        {
            ["sample"] = Sample,
            ["operation"] = operation,
            ["ticket"] = ticket,
            ["visited"] = visited,
            ["enabled"] = enabled,
            ["manual"] = manual,
            ["name"] = item?.Name ?? "",
            ["site"] = item?.Site ?? "",
            ["expectedLink"] = item?.HasAnchor ?? false,
            ["expectedID"] = item?.LinkId ?? "",
        }, userGesture: operation == "connect");

    private void OnDirectoryMessage(string payload)
    {
        try
        {
            using var json = JsonDocument.Parse(payload);
            var ticket = json.RootElement.GetProperty("ticket").GetInt32();
            var listing = Listing.Parse(json.RootElement.GetProperty("result").GetString());
            if (listing is null) return;
            if (Sample ? !(Web.CoreWebView2?.Source ?? "").StartsWith("data:", StringComparison.Ordinal) &&
                         Web.CoreWebView2?.Source != "about:blank"
                       : !WebHost.IsHome(Current)) return;
            Show(listing, ticket);
        }
        catch (Exception e) when (e is JsonException or KeyNotFoundException or InvalidOperationException) { }
    }

    private void Show(Listing result, int ticket)
    {
        if (ticket != pageNumber || Loading) return;
        RequiresSignIn = result.Phase == "private";
        visited |= result.DidVisit;
        enabled |= result.DidEnable;
        manual |= result.UserTookOver;
        if (!Cards.SequenceEqual(result.Cards)) Cards = result.Cards;
        Note = result.Phase switch
        {
            "private" => "Use your password and verification method here, or continue in your browser for passkeys.",
            "opening" => "Opening Clients…",
            "enabling" => "Showing Remote Desktops…",
            "waiting" => "Looking for Clients. If it doesn’t open automatically, select Clients in Site Manager.",
            "off" => "Remote Desktops is off. Turn it on to see paired computers.",
            _ => Cards.Count == 0 ? "Waiting for desktop cards. Check your site and status filters."
                : "Click to locate a card. Double-click to open a separate window.",
        };
        Notify();
    }

    public async Task ConnectAsync(Desktop item)
    {
        if (Loading || Connecting || !Cards.Contains(item) || world is null) return;
        ConnectionIssue = null;
        if (item.Offline) { Note = ConnectionIssue = "This computer is offline."; Notify(); return; }
        if (item.InUse)
        {
            if (!ViewerWindow.Show(Library, item)) { Note = "This desktop is in use. Check its card in Site Manager."; Notify(); }
            return;
        }
        Connecting = true;
        revision++;
        pending = item;
        Notify();
        try { await ConnectCoreAsync(item); }
        finally
        {
            pending = null;
            Connecting = false;
            Notify();
        }
    }

    private async Task ConnectCoreAsync(Desktop item)
    {
        var originalPage = pageNumber;
        var originalUrl = Current;
        var alreadyPlaying = false;
        if (!Sample && !item.HasAnchor)
        {
            alreadyPlaying = await InlinePlaybackAsync();
            if (Loading || originalPage != pageNumber || pending != item) return;
        }
        try
        {
            var result = await RunAsync("connect", item);
            if (result.ValueKind == JsonValueKind.String)
            {
                if (Sample || Access.ViewerUrl(result.GetString()) is not { } url) { Unavailable(); return; }
                if (originalPage != pageNumber || Loading || pending != item || !Cards.Contains(item)) return;
                pending = null;
                var viewer = await ViewerWindow.OpenAsync(Remember, Sample, item, url);
                viewer.Navigate(url);
                OpenedChild = true;
                Note = $"Opened a window for {item.Name}.";
                return;
            }
            if (result.ValueKind != JsonValueKind.True)
            {
                await FindAsync();
                Unavailable();
                return;
            }
        }
        catch (Exception) when (originalPage != pageNumber && pending is not null)
        {
            // A same-tab navigation replaced the page before the result came back.
        }
        catch (Exception)
        {
            Note = ConnectionIssue = "Unable to open this card. Try it directly in Site Manager.";
            return;
        }
        // A popup consumes pending in NewWindowRequested. A click alone is no evidence of a session.
        var deadline = DateTime.UtcNow.AddSeconds(4);
        var inline = false;
        while (pending is not null)
        {
            if (!Loading)
            {
                if (Sample) { }
                else if (Current is { } url && url != originalUrl && Access.ViewerBase(url) is not null) inline = true;
                else if (!alreadyPlaying) inline = await InlinePlaybackAsync();
            }
            if (pending is null || inline || DateTime.UtcNow >= deadline) break;
            await Task.Delay(125);
        }
        if (pending is null) { Note = $"Opened a window for {item.Name}."; return; }
        if (!inline) { Note = ConnectionIssue = "No viewer detected. Check the card in Site Manager."; return; }
        // The Mac app moves an inline viewer into its own window. Here it stays in Site Manager.
        pending = null;
        Note = "The viewer opened in this window.";
        InlineViewerOpened?.Invoke(this, EventArgs.Empty);
    }

    public event EventHandler? InlineViewerOpened;

    private void Unavailable() =>
        Note = ConnectionIssue = "The card changed or is unavailable. Check the desktop in Site Manager.";

    public async Task<bool> InlinePlaybackAsync()
    {
        if (world is null || Current is not { } url || !WebHost.IsHome(url) || !Access.Permits(url, false)) return false;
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

    public async Task FindAsync(Desktop? item = null)
    {
        if (Loading || world is null) return;
        var ticket = ++revision;
        ConnectionIssue = null;
        try
        {
            if (item is not null)
            {
                var found = (await RunAsync("reveal", item)).ValueKind == JsonValueKind.True;
                if (ticket != revision) return;
                if (!found)
                {
                    var current = await ScanAsync();
                    if (ticket != revision) return;
                    Cards = current ?? [];
                }
                Note = !found ? "The card changed. Select a current desktop."
                    : item.InUse ? "Another viewer is using this desktop."
                    : item.Offline ? "This computer is offline."
                    : "Double-click the name or click the highlighted card to connect.";
            }
            else
            {
                var results = await ScanAsync();
                if (ticket != revision) return;
                Cards = results ?? [];
                Note = Cards.Count == 0
                    ? "No clear matches. Open Clients and enable Remote Desktops. You can always use the page directly."
                    : "Select a name to locate its card. Only rendered, unique matches are listed.";
            }
        }
        catch (Exception)
        {
            if (ticket != revision) return;
            Cards = [];
            Note = "Couldn’t read the cards. Use the page directly.";
        }
        Notify();
    }

    private async Task<IReadOnlyList<Desktop>?> ScanAsync()
    {
        var raw = await RunAsync("scan");
        return raw.ValueKind == JsonValueKind.String ? Listing.Parse(raw.GetString())?.Cards : null;
    }

    private void OnNavigationStarting(object? sender, CoreWebView2NavigationStartingEventArgs e)
    {
        if (!Access.Permits(e.Uri, Sample))
        {
            e.Cancel = true;
            Note = e.IsRedirected ? "Blocked a redirect outside the allowed sites."
                : "Blocked a destination outside the allowed sites.";
            Notify();
            return;
        }
        revision++;
        pageNumber++;
        ConnectionIssue = null;
        Cards = [];
        Note = Origin = "";
        DirectoryFailed = false;
        Loading = true;
        Notify();
    }

    private void OnNavigationCompleted(object? sender, CoreWebView2NavigationCompletedEventArgs e)
    {
        Loading = false;
        Origin = Current?.Host ?? "";
        if (!e.IsSuccess)
        {
            Failed(cancelled: e.WebErrorStatus is CoreWebView2WebErrorStatus.OperationCanceled
                                         or CoreWebView2WebErrorStatus.ConnectionAborted);
            return;
        }
        Notify();
        if (!Sample && Origin != Access.HomeHost)
        {
            RequiresSignIn = true;
            Note = "Use your password and verification method here. Passkeys require a browser.";
            Notify();
            return;
        }
        _ = WatchAsync(pageNumber);
    }

    private async Task WatchAsync(int ticket)
    {
        if (ticket != pageNumber || Loading) return;
        try { await RunAsync("watch", ticket: ticket); }
        catch (Exception)
        {
            if (ticket == pageNumber) { Note = "Automatic discovery paused. Use Scan Cards to refresh."; Notify(); }
        }
    }

    private void Failed(bool cancelled)
    {
        Loading = false;
        if (cancelled) { Notify(); return; }
        DirectoryFailed = true;
        pageNumber++;
        ConnectionIssue = null;
        Cards = [];
        Note = "Loading failed. Reload or open a new window.";
        Notify();
    }

    private async void OnNewWindowRequested(object? sender, CoreWebView2NewWindowRequestedEventArgs e)
    {
        // Only the top frame may open a session window, and only to an allowed site.
        if (!e.IsUserInitiated && pending is null || !Access.Permits(e.Uri, Sample))
        {
            e.Handled = true;
            Note = "Blocked a pop-up from an unknown site.";
            Notify();
            return;
        }
        using var deferral = e.GetDeferral();
        var item = pending;
        pending = null;
        try
        {
            var viewer = await ViewerWindow.OpenAsync(Remember, Sample, item, launch: null);
            // Handing over the new CoreWebView2 keeps window.opener, as WebKit's createWebViewWith does.
            e.NewWindow = viewer.Core;
            e.Handled = true;
            OpenedChild = true;
        }
        catch (Exception)
        {
            e.Handled = true;
            Note = "Couldn’t open a new window.";
        }
        Notify();
    }
}
