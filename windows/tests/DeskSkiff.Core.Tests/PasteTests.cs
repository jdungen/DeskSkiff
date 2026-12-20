using Xunit;

namespace DeskSkiff.Tests;

public class PasteTests
{
    [Fact]
    public void ValidatesClipboardText()
    {
        Assert.Equal(Paste.Failure.None, Paste.Validate("echo hi\n", hasFiles: false));
        Assert.Equal(Paste.Failure.NoText, Paste.Validate("", hasFiles: false));
        Assert.Equal(Paste.Failure.NoText, Paste.Validate(null, hasFiles: false));
        Assert.Equal(Paste.Failure.NoText, Paste.Validate("C:\\file.txt", hasFiles: true));
        Assert.Equal(Paste.Failure.Unsupported, Paste.Validate("a\0b", hasFiles: false));
        Assert.Equal(Paste.Failure.None, Paste.Validate(new string('x', Paste.MaxBytes), hasFiles: false));
        Assert.Equal(Paste.Failure.TooLarge, Paste.Validate(new string('x', Paste.MaxBytes + 1), hasFiles: false));
        // The limit counts UTF-8 bytes, not characters.
        Assert.Equal(Paste.Failure.TooLarge, Paste.Validate(new string('é', Paste.MaxBytes / 2 + 1), hasFiles: false));
    }

    [Theory]
    [InlineData(true, true, false, false, 'V', true)]
    [InlineData(true, true, false, false, 'v', true)]
    [InlineData(true, false, false, false, 'V', false)]
    [InlineData(true, true, true, false, 'V', false)]
    [InlineData(true, true, false, true, 'V', false)]
    [InlineData(false, true, false, false, 'V', false)]
    [InlineData(true, true, false, false, 'C', false)]
    public void OnlyCtrlShiftVPastesFromThisPc(bool ctrl, bool shift, bool alt, bool win, char key, bool expected) =>
        Assert.Equal(expected, Paste.IsPasteShortcut(ctrl, shift, alt, win, key));

    [Fact]
    public void UnknownOutcomesAskForReview()
    {
        Assert.Equal("Sent to the viewer", Paste.Message("sent"));
        Assert.Equal(Paste.Message("review"), Paste.Message("whatever"));
    }

    [Fact]
    public void FirstPlaybackIsRecordedOnce()
    {
        var playback = new ViewerPlayback();
        Assert.False(playback.RecordFirstPlayback(playing: true, sample: true));
        Assert.False(playback.RecordFirstPlayback(playing: false, sample: false));
        Assert.True(playback.RecordFirstPlayback(playing: true, sample: false));
        Assert.False(playback.RecordFirstPlayback(playing: true, sample: false));
    }
}
