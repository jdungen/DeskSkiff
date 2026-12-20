using System.IO;
using System.Reflection;
using System.Text.Json;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.Wpf;

namespace DeskSkiff.App;

/// <summary>Shared WebView2 environment, profiles and bundled scripts.</summary>
public static class WebHost
{
    public static readonly string DataFolder =
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "DeskSkiff");

    // A hidden or covered directory must keep updating its card list, like the Mac app's
    // web view that stays rendered behind the gallery.
    private const string BrowserArguments =
        "--disable-background-timer-throttling --disable-renderer-backgrounding " +
        "--disable-backgrounding-occluded-windows " +
        // Listen comes from a native button, so the page itself has no user activation.
        "--autoplay-policy=no-user-gesture-required";

    private static Task<CoreWebView2Environment>? environment;

    public static Task<CoreWebView2Environment> Environment2 =>
        environment ??= CoreWebView2Environment.CreateAsync(null, Path.Combine(DataFolder, "WebView2"),
            new CoreWebView2EnvironmentOptions(BrowserArguments));

    /// <summary>
    /// Remembered windows share a persistent profile. Private windows share an InPrivate
    /// profile that disappears when the last private window closes.
    /// </summary>
    public static CoreWebView2ControllerOptions Profile(CoreWebView2Environment env, bool remember, bool sample)
    {
        var options = env.CreateCoreWebView2ControllerOptions();
        options.ProfileName = sample ? "Sample" : remember ? "Remembered" : "Private";
        options.IsInPrivateModeEnabled = sample || !remember;
        return options;
    }

    public static async Task InitializeAsync(IWebView2 web, bool remember, bool sample)
    {
        var env = await Environment2;
        if (web is WebView2 classic) await classic.EnsureCoreWebView2Async(env, Profile(env, remember, sample));
        else if (web is WebView2CompositionControl composed)
            await composed.EnsureCoreWebView2Async(env, Profile(env, remember, sample));
        var settings = web.CoreWebView2.Settings;
        settings.AreHostObjectsAllowed = false;
        settings.IsWebMessageEnabled = false;
        settings.IsStatusBarEnabled = false;
        settings.IsGeneralAutofillEnabled = false;
#if !DEBUG
        settings.AreDevToolsEnabled = false;
#endif
    }

    private static readonly Dictionary<string, string> scripts = new();

    public static string Script(string name)
    {
        lock (scripts)
        {
            if (scripts.TryGetValue(name, out var cached)) return cached;
            using var stream = Assembly.GetExecutingAssembly().GetManifestResourceStream("Scripts." + name)
                ?? throw new InvalidOperationException("Missing script " + name);
            using var reader = new StreamReader(stream);
            return scripts[name] = reader.ReadToEnd();
        }
    }

    public static bool IsHome(Uri? url) => url?.Scheme == Uri.UriSchemeHttps && url.Host == Access.HomeHost;

    public static Uri? Parse(string? source) =>
        Uri.TryCreate(source, UriKind.Absolute, out var url) ? url : null;
}

public sealed class ScriptException(string message) : Exception(message);

/// <summary>
/// Runs DeskSkiff's scripts in an isolated JavaScript world of the top frame, the Windows
/// counterpart of WebKit's defaultClient content world. The page cannot see these scripts'
/// globals, and the directory callback exists only in this world.
/// </summary>
public sealed class ScriptWorld
{
    public const string WorldName = "DeskSkiff";
    private readonly CoreWebView2 core;
    private readonly string? binding;
    private Task<long>? context;
    private int generation;

    public event Action<string>? BindingCalled;

    private ScriptWorld(CoreWebView2 core, string? binding)
    {
        this.core = core;
        this.binding = binding;
        core.NavigationStarting += (_, _) => Reset();
    }

    public static async Task<ScriptWorld> CreateAsync(CoreWebView2 core, string? binding = null)
    {
        var world = new ScriptWorld(core, binding);
        if (binding is not null)
        {
            await core.CallDevToolsProtocolMethodAsync("Runtime.enable", "{}");
            core.GetDevToolsProtocolEventReceiver("Runtime.bindingCalled").DevToolsProtocolEventReceived +=
                world.OnBindingCalled;
            core.GetDevToolsProtocolEventReceiver("Runtime.executionContextsCleared").DevToolsProtocolEventReceived +=
                (_, _) => world.Reset();
            await core.CallDevToolsProtocolMethodAsync("Runtime.addBinding", JsonSerializer.Serialize(new
            {
                name = binding,
                executionContextName = WorldName,
            }));
        }
        return world;
    }

    public void Reset()
    {
        generation++;
        context = null;
    }

    private void OnBindingCalled(object? sender, CoreWebView2DevToolsProtocolEventReceivedEventArgs e)
    {
        try
        {
            using var json = JsonDocument.Parse(e.ParameterObjectAsJson);
            var root = json.RootElement;
            if (root.GetProperty("name").GetString() != binding) return;
            // Accept a callback only from the isolated world this object created for the current document.
            if (context is not { IsCompletedSuccessfully: true } current ||
                root.GetProperty("executionContextId").GetInt64() != current.Result) return;
            if (root.GetProperty("payload").GetString() is { } payload) BindingCalled?.Invoke(payload);
        }
        catch (Exception ex) when (ex is JsonException or KeyNotFoundException or InvalidOperationException) { }
    }

    private async Task<long> CreateContextAsync()
    {
        var tree = await core.CallDevToolsProtocolMethodAsync("Page.getFrameTree", "{}");
        using var frames = JsonDocument.Parse(tree);
        var frameId = frames.RootElement.GetProperty("frameTree").GetProperty("frame").GetProperty("id").GetString();
        var created = await core.CallDevToolsProtocolMethodAsync("Page.createIsolatedWorld", JsonSerializer.Serialize(new
        {
            frameId,
            worldName = WorldName,
            grantUniveralAccess = false,
        }));
        using var result = JsonDocument.Parse(created);
        return result.RootElement.GetProperty("executionContextId").GetInt64();
    }

    /// <summary>Calls a script body with JSON-encoded arguments and awaits its promise.</summary>
    public async Task<JsonElement> CallAsync(string body, IReadOnlyDictionary<string, object?> arguments,
        bool userGesture = false)
    {
        var expression = ScriptCall.Build(body, arguments);
        for (var attempt = 0; ; attempt++)
        {
            var started = generation;
            context ??= CreateContextAsync();
            long id;
            try { id = await context; }
            catch
            {
                if (started == generation) context = null;
                throw;
            }
            string raw;
            try
            {
                raw = await core.CallDevToolsProtocolMethodAsync("Runtime.evaluate", JsonSerializer.Serialize(new
                {
                    expression,
                    contextId = id,
                    awaitPromise = true,
                    returnByValue = true,
                    userGesture,
                }));
            }
            catch (Exception) when (attempt == 0)
            {
                // The document changed underneath the cached world. Build a fresh one once.
                if (started == generation) Reset();
                continue;
            }
            if (started != generation) throw new ScriptException("The page changed.");
            using var reply = JsonDocument.Parse(raw);
            if (reply.RootElement.TryGetProperty("exceptionDetails", out var details))
                throw new ScriptException(details.TryGetProperty("text", out var text) ? text.GetString() ?? "" : "Script failed");
            var result = reply.RootElement.GetProperty("result");
            return result.TryGetProperty("value", out var value) ? value.Clone() : default;
        }
    }
}
