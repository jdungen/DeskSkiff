using System.Text.Json;

namespace DeskSkiff;

/// <summary>
/// Wraps a script body the way WebKit's callAsyncJavaScript does: an async function whose
/// parameters are the named arguments. Values are passed only as JSON literals, never spliced as code.
/// </summary>
public static class ScriptCall
{
    public static string Build(string body, IReadOnlyDictionary<string, object?> arguments)
    {
        foreach (var name in arguments.Keys)
            if (name.Length == 0 || !name.All(c => char.IsAsciiLetterOrDigit(c) || c == '_') || char.IsAsciiDigit(name[0]))
                throw new ArgumentException($"Invalid argument name: {name}");
        var names = string.Join(", ", arguments.Keys);
        var values = string.Join(", ", arguments.Values.Select(v => JsonSerializer.Serialize(v)));
        return $"(async function({names}) {{\n{body}\n}})({values})";
    }
}
