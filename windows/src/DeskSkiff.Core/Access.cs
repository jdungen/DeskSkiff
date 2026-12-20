namespace DeskSkiff;

/// <summary>The only destinations DeskSkiff windows may load. Ported from Core/Directory.swift.</summary>
public static class Access
{
    public static readonly Uri Home = new("https://unifi.ui.com/");
    public static readonly Uri Clients = new("https://unifi.ui.com/clients");
    public const string HomeHost = "unifi.ui.com";
    private static readonly string[] Hosts = ["unifi.ui.com", "account.ui.com", "sso.ui.com", "auth.ui.com"];

    /// <summary>Accepts only an exact Site Manager viewer destination: /clients/remote/{a}/{b}/{c}.</summary>
    public static Uri? ViewerUrl(string? href)
    {
        if (href is null || !Uri.TryCreate(href, UriKind.Absolute, out var url)) return null;
        // Reject characters that a browser would silently re-encode.
        if (href.Any(ch => char.IsWhiteSpace(ch) || char.IsControl(ch) || ch > 0x7e)) return null;
        if (!Permits(url, sample: false) || url.Host != HomeHost) return null;
        if (url.Query.Length > 0 || url.Fragment.Length > 0 || href.Contains('?') || href.Contains('#')) return null;
        var components = url.AbsolutePath.Split('/');
        if (components.Length != 6 || components[0] != "" || components[1] != "clients" || components[2] != "remote")
            return null;
        foreach (var component in components[3..])
        {
            string id;
            try { id = Uri.UnescapeDataString(component); } catch (UriFormatException) { return null; }
            if (id.Length == 0 || id == "." || id == ".." || id.Contains('/') || id.Contains('\\')) return null;
        }
        return url;
    }

    /// <summary>Site Manager changes the route in place as the stream starts: the launch path, or that path plus /stream.</summary>
    public static Uri? ViewerBase(Uri? url)
    {
        if (url is null) return null;
        if (ViewerUrl(url.OriginalString) is { } exact) return exact;
        const string suffix = "/stream";
        var text = url.OriginalString;
        return text.EndsWith(suffix, StringComparison.Ordinal) ? ViewerUrl(text[..^suffix.Length]) : null;
    }

    public static bool MatchesViewer(Uri? url, Uri launch)
    {
        if (ViewerUrl(launch.OriginalString) is null || ViewerBase(url) is not { } current) return false;
        // The site may escape colons when it changes routes; separators were rejected above.
        return string.Equals(Uri.UnescapeDataString(current.AbsolutePath),
                             Uri.UnescapeDataString(launch.AbsolutePath), StringComparison.Ordinal);
    }

    public static bool Permits(Uri? url, bool sample)
    {
        if (url is null) return false;
        if (url.OriginalString == "about:blank") return true;
        if (sample) return url.Scheme == "data";
        if (url.Scheme != Uri.UriSchemeHttps || url.UserInfo.Length > 0) return false;
        if (!url.IsDefaultPort && url.Port != 443) return false;
        return Hosts.Contains(url.Host, StringComparer.Ordinal);
    }

    public static bool Permits(string? url, bool sample) =>
        url is not null && Uri.TryCreate(url, UriKind.Absolute, out var parsed) && Permits(parsed, sample);
}
