using System.Text.Json.Serialization;

namespace DeskSkiff;

/// <summary>A remote desktop card read from Site Manager. Its identity is [site, name] only.</summary>
public sealed record Desktop(
    [property: JsonPropertyName("name")] string Name,
    [property: JsonPropertyName("site")] string Site,
    [property: JsonPropertyName("hasAnchor")] bool HasAnchor,
    [property: JsonPropertyName("linkID")] string? LinkId,
    [property: JsonPropertyName("inUse")] bool InUse = false,
    [property: JsonPropertyName("offline")] bool Offline = false)
{
    [JsonIgnore] public DesktopId Id => new(Site, Name);
}

public readonly record struct DesktopId(string Site, string Name);

/// <summary>One snapshot from the directory script.</summary>
public sealed record Listing(
    [property: JsonPropertyName("phase")] string Phase,
    [property: JsonPropertyName("cards")] IReadOnlyList<Desktop> Cards,
    [property: JsonPropertyName("didVisit")] bool DidVisit,
    [property: JsonPropertyName("didEnable")] bool DidEnable,
    [property: JsonPropertyName("userTookOver")] bool UserTookOver)
{
    public const int MaxBytes = 2_000_000;

    /// <summary>Parses a listing from untrusted page output. Returns null for anything unexpected.</summary>
    public static Listing? Parse(string? raw)
    {
        if (string.IsNullOrEmpty(raw) || System.Text.Encoding.UTF8.GetByteCount(raw) >= MaxBytes) return null;
        try
        {
            var listing = System.Text.Json.JsonSerializer.Deserialize<Listing>(raw);
            if (listing?.Phase is null || listing.Cards is null) return null;
            if (listing.Cards.Any(c => c is null || c.Name is null || c.Site is null)) return null;
            return listing;
        }
        catch (System.Text.Json.JsonException) { return null; }
    }
}

/// <summary>Records the first detected playback of a viewer once.</summary>
public sealed class ViewerPlayback
{
    public bool Recorded { get; private set; }

    public bool RecordFirstPlayback(bool playing, bool sample)
    {
        if (!playing || sample || Recorded) return false;
        Recorded = true;
        return true;
    }
}
