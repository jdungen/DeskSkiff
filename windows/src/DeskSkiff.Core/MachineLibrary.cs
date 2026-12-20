using System.Globalization;
using System.Text.Json;

namespace DeskSkiff;

public abstract record CollectionFilter
{
    public sealed record All : CollectionFilter;
    public sealed record Favorites : CollectionFilter;
    public sealed record Recent : CollectionFilter;
    public sealed record Sessions : CollectionFilter;
    public sealed record Site(string Name) : CollectionFilter;

    public string Title => this switch
    {
        All => "All Machines",
        Favorites => "Favorites",
        Recent => "Recent",
        Sessions => "Open Sessions",
        Site s => s.Name,
        _ => "",
    };

    public string Hint => this switch
    {
        Favorites => "Click the star on a machine to add it here.",
        Recent => "Machines appear here after a session starts.",
        Sessions => "Double-click a machine to open a session.",
        _ => "Check your site and status filters in Site Manager.",
    };
}

/// <summary>Where favorites and recent machines are saved. Only [site, name] pairs are stored.</summary>
public interface ILibraryStore
{
    LibraryState Load();
    void Save(LibraryState state);
}

public sealed record LibraryState(List<string[]> Favorites, List<string[]> Recent)
{
    public static LibraryState Empty => new([], []);
}

/// <summary>A JSON file store, used only when the user chose to remember sign-in.</summary>
public sealed class JsonLibraryStore(string path) : ILibraryStore
{
    public LibraryState Load()
    {
        try
        {
            if (!File.Exists(path)) return LibraryState.Empty;
            var state = JsonSerializer.Deserialize<LibraryState>(File.ReadAllText(path));
            return state is null ? LibraryState.Empty
                : new(Clean(state.Favorites), Clean(state.Recent));
        }
        catch (Exception e) when (e is IOException or JsonException or UnauthorizedAccessException)
        {
            return LibraryState.Empty;
        }
    }

    private static List<string[]> Clean(List<string[]>? pairs) =>
        (pairs ?? []).Where(p => p is { Length: 2 } && p[0] is not null && p[1] is not null).ToList();

    public void Save(LibraryState state)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        var temp = path + ".tmp";
        File.WriteAllText(temp, JsonSerializer.Serialize(state));
        File.Move(temp, path, overwrite: true);
    }
}

/// <summary>
/// Favorites, recent machines and open session windows. Ported from Core/MachineLibrary.swift.
/// A bookmark never stores links or page identifiers, so it can never start a connection by itself.
/// </summary>
public sealed class MachineLibrary
{
    public const int RecentLimit = 20;
    private readonly ILibraryStore? store;
    private readonly HashSet<DesktopId> favorites;
    private List<DesktopId> recent;
    private readonly List<(Desktop Item, object Window)> sessions = [];

    public event EventHandler? Changed;

    public MachineLibrary(ILibraryStore? store = null)
    {
        this.store = store;
        var state = store?.Load() ?? LibraryState.Empty;
        favorites = state.Favorites.Select(p => new DesktopId(p[0], p[1])).ToHashSet();
        recent = state.Recent.Select(p => new DesktopId(p[0], p[1])).Distinct().Take(RecentLimit).ToList();
    }

    public IReadOnlyCollection<DesktopId> FavoriteIds => favorites;
    public IReadOnlyList<DesktopId> RecentIds => recent;

    public bool IsFavorite(Desktop item) => favorites.Contains(item.Id);

    public void ToggleFavorite(Desktop item)
    {
        if (!favorites.Add(item.Id)) favorites.Remove(item.Id);
        Persist();
    }

    public void Record(Desktop item)
    {
        recent.Remove(item.Id);
        recent.Insert(0, item.Id);
        recent = recent.Take(RecentLimit).ToList();
        Persist();
    }

    public void ClearRecent()
    {
        recent = [];
        Persist();
    }

    public void Register(object window, Desktop item)
    {
        sessions.RemoveAll(s => ReferenceEquals(s.Window, window));
        sessions.Add((item, window));
        Changed?.Invoke(this, EventArgs.Empty);
    }

    public void Unregister(object window)
    {
        sessions.RemoveAll(s => ReferenceEquals(s.Window, window));
        Changed?.Invoke(this, EventArgs.Empty);
    }

    public bool HasWindow(Desktop item) => sessions.Any(s => s.Item.Id == item.Id);

    /// <summary>The most recent window open for this machine, if any.</summary>
    public object? WindowFor(Desktop item) => sessions.LastOrDefault(s => s.Item.Id == item.Id).Window;

    /// <summary>Current cards plus machines with an open window, sorted like Finder.</summary>
    public List<Desktop> Machines(IEnumerable<Desktop> cards)
    {
        var result = cards.ToList();
        var seen = result.Select(c => c.Id).ToHashSet();
        foreach (var (item, _) in sessions)
            if (seen.Add(item.Id)) result.Add(item);
        result.Sort(Compare);
        return result;
    }

    private static readonly CompareOptions Natural = CompareOptions.IgnoreCase | CompareOptions.NumericOrdering;

    public static int Compare(Desktop a, Desktop b)
    {
        var compare = CultureInfo.CurrentCulture.CompareInfo;
        var byName = compare.Compare(a.Name, b.Name, Natural);
        return byName != 0 ? byName : compare.Compare(a.Site, b.Site, Natural);
    }

    public List<Desktop> Filtered(IEnumerable<Desktop> items, CollectionFilter filter, string query = "")
    {
        var needle = query.Trim();
        var matches = items.Where(i => needle.Length == 0 ||
            i.Name.Contains(needle, StringComparison.CurrentCultureIgnoreCase) ||
            i.Site.Contains(needle, StringComparison.CurrentCultureIgnoreCase)).ToList();
        return filter switch
        {
            CollectionFilter.Favorites => matches.Where(i => favorites.Contains(i.Id)).ToList(),
            CollectionFilter.Recent => recent.Select(id => matches.FirstOrDefault(i => i.Id == id))
                                             .OfType<Desktop>().ToList(),
            CollectionFilter.Sessions => matches.Where(HasWindow).ToList(),
            CollectionFilter.Site site => matches.Where(i => i.Site == site.Name).ToList(),
            _ => matches,
        };
    }

    private void Persist()
    {
        store?.Save(new(favorites.Select(f => new[] { f.Site, f.Name }).ToList(),
                        recent.Select(r => new[] { r.Site, r.Name }).ToList()));
        Changed?.Invoke(this, EventArgs.Empty);
    }
}
