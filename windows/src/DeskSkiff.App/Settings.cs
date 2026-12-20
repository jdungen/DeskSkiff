using System.IO;
using System.Text.Json;

namespace DeskSkiff.App;

/// <summary>App preferences. Only the remember choice and the view mode are stored here.</summary>
public sealed class Settings
{
    public bool RememberSignIn { get; set; }
    public bool ListMode { get; set; }

    private static readonly string FilePath = Path.Combine(WebHost.DataFolder, "settings.json");
    private static Settings? current;

    public static Settings Current => current ??= Load();

    private static Settings Load()
    {
        try
        {
            return File.Exists(FilePath)
                ? JsonSerializer.Deserialize<Settings>(File.ReadAllText(FilePath)) ?? new()
                : new();
        }
        catch (Exception e) when (e is IOException or JsonException or UnauthorizedAccessException) { return new(); }
    }

    public void Save()
    {
        Directory.CreateDirectory(WebHost.DataFolder);
        File.WriteAllText(FilePath, JsonSerializer.Serialize(this));
    }
}

public static class Libraries
{
    // Remembered windows save favorites and recent machine names. Private windows keep them in memory.
    public static readonly MachineLibrary Remembered =
        new(new JsonLibraryStore(Path.Combine(WebHost.DataFolder, "library.json")));
    public static readonly MachineLibrary Ephemeral = new();
#if SAMPLE
    public static readonly MachineLibrary Sample = new();
#endif

    public static MachineLibrary For(bool remember, bool sample)
    {
#if SAMPLE
        if (sample) return Sample;
#endif
        return remember ? Remembered : Ephemeral;
    }
}
