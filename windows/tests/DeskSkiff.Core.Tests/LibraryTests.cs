using Xunit;

namespace DeskSkiff.Tests;

public class LibraryTests
{
    private static Desktop D(string name, string site = "Home") => new(name, site, false, null);

    private sealed class MemoryStore : ILibraryStore
    {
        public LibraryState State = LibraryState.Empty;
        public LibraryState Load() => State;
        public void Save(LibraryState state) => State = state;
    }

    [Fact]
    public void SortsNaturallyByNameThenSite()
    {
        var library = new MachineLibrary();
        var sorted = library.Machines([D("PC10"), D("pc2", "B"), D("PC2", "A")]);
        Assert.Equal(["PC2/A", "pc2/B", "PC10/Home"], sorted.Select(d => $"{d.Name}/{d.Site}"));
    }

    [Fact]
    public void FavoritesAndRecentPersistOnlyIdentities()
    {
        var store = new MemoryStore();
        var library = new MachineLibrary(store);
        library.ToggleFavorite(D("Aurora") with { LinkId = "secret-link" });
        library.Record(D("Ember"));
        Assert.Equal([["Home", "Aurora"]], store.State.Favorites);
        Assert.Equal([["Home", "Ember"]], store.State.Recent);
        var reloaded = new MachineLibrary(store);
        Assert.True(reloaded.IsFavorite(D("Aurora")));
        library.ToggleFavorite(D("Aurora"));
        Assert.Empty(store.State.Favorites);
    }

    [Fact]
    public void RecentIsMostRecentFirstAndCapped()
    {
        var library = new MachineLibrary();
        for (var i = 0; i < 25; i++) library.Record(D($"M{i}"));
        library.Record(D("M20"));
        Assert.Equal(MachineLibrary.RecentLimit, library.RecentIds.Count);
        Assert.Equal("M20", library.RecentIds[0].Name);
        var items = library.Machines(Enumerable.Range(0, 25).Select(i => D($"M{i}")));
        var recent = library.Filtered(items, new CollectionFilter.Recent());
        Assert.Equal(["M20", "M24", "M23"], recent.Take(3).Select(d => d.Name));
    }

    [Fact]
    public void OpenSessionsStayListedAfterTheirCardDisappears()
    {
        var library = new MachineLibrary();
        var window = new object();
        library.Register(window, D("Quartz"));
        var machines = library.Machines([D("Aurora")]);
        Assert.Equal(["Aurora", "Quartz"], machines.Select(d => d.Name));
        Assert.Equal(["Quartz"], library.Filtered(machines, new CollectionFilter.Sessions()).Select(d => d.Name));
        Assert.Same(window, library.WindowFor(D("Quartz")));
        library.Unregister(window);
        Assert.False(library.HasWindow(D("Quartz")));
    }

    [Fact]
    public void SearchMatchesNameOrSite()
    {
        var library = new MachineLibrary();
        var items = new[] { D("Aurora", "Studio"), D("Ember", "Office") };
        Assert.Equal(["Ember"], library.Filtered(items, new CollectionFilter.All(), " off ").Select(d => d.Name));
        Assert.Equal(["Aurora"], library.Filtered(items, new CollectionFilter.Site("Studio")).Select(d => d.Name));
    }

    [Fact]
    public void BrokenStoreFileLoadsEmpty()
    {
        var path = Path.Combine(Path.GetTempPath(), Guid.NewGuid() + ".json");
        File.WriteAllText(path, "{not json");
        var library = new MachineLibrary(new JsonLibraryStore(path));
        Assert.Empty(library.FavoriteIds);
        library.ToggleFavorite(D("Aurora"));
        Assert.True(new MachineLibrary(new JsonLibraryStore(path)).IsFavorite(D("Aurora")));
        File.Delete(path);
    }
}
