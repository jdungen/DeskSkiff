using System.Text;

namespace DeskSkiff;

/// <summary>Paste rules and messages. Ported from Core/ViewerPaste.swift.</summary>
public static class Paste
{
    public const int MaxBytes = 64 * 1024;

    public enum Failure { None, NoText, TooLarge, Unsupported }

    /// <summary>Validates clipboard text read once for an explicit user request.</summary>
    public static Failure Validate(string? text, bool hasFiles)
    {
        if (hasFiles || string.IsNullOrEmpty(text)) return Failure.NoText;
        if (Encoding.UTF8.GetByteCount(text) > MaxBytes) return Failure.TooLarge;
        if (text.Contains('\0')) return Failure.Unsupported;
        return Failure.None;
    }

    public static readonly IReadOnlyDictionary<string, string> Messages = new Dictionary<string, string>
    {
        ["sent"] = "Sent to the viewer",
        ["editing"] = "A text field has focus.",
        ["notPlaying"] = "Wait for remote video.",
        ["changed"] = "Paste canceled. The target or clipboard changed.",
        ["unsupported"] = "Use the viewer’s Clipboard control.",
        ["panelMissing"] = "Couldn’t find the Clipboard text box and Paste button.",
        ["noText"] = "Copy plain text first.",
        ["tooLarge"] = "Copy a smaller selection.",
        ["occupied"] = "Finish the current Clipboard entry first.",
        ["review"] = "Check the viewer’s Clipboard panel before trying again.",
    };

    public static string Message(string outcome) =>
        Messages.TryGetValue(outcome, out var message) ? message : Messages["review"];

    public static readonly IReadOnlyDictionary<string, string> Playback = new Dictionary<string, string>
    {
        ["playing"] = "Video playing",
        ["noVideo"] = "Waiting for a video stream",
        ["notPlaying"] = "Waiting for playback",
        ["offscreen"] = "Video display hidden",
        ["inactive"] = "Media stream inactive",
        ["changed"] = "Viewer address changed",
        ["loading"] = "Viewer still loading",
        ["unavailable"] = "Unable to check playback",
    };

    public static string PlaybackMessage(string state) =>
        Playback.TryGetValue(state, out var message) ? message : Playback["unavailable"];

    /// <summary>
    /// Exactly Ctrl+Shift+V. Plain Ctrl+V stays with the remote computer, so copy and paste
    /// inside the remote session keeps working (Jan, 20-12-2026).
    /// </summary>
    public static bool IsPasteShortcut(bool ctrl, bool shift, bool alt, bool win, char key) =>
        ctrl && shift && !alt && !win && char.ToUpperInvariant(key) == 'V';
}
