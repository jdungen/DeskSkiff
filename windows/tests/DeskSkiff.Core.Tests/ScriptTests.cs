using Xunit;

namespace DeskSkiff.Tests;

public class ScriptTests
{
    [Fact]
    public void ArgumentsAreJsonLiteralsNotCode()
    {
        var script = ScriptCall.Build("return contents;", new Dictionary<string, object?>
        {
            ["contents"] = "\"); alert(1); (\"</script>\u2028",
            ["ticket"] = 3,
        });
        Assert.StartsWith("(async function(contents, ticket) {", script);
        Assert.DoesNotContain("\"); alert(1)", script);
        Assert.DoesNotContain("</script>", script);
        Assert.EndsWith(", 3)", script);
    }

    [Fact]
    public void RejectsInjectedArgumentNames() =>
        Assert.Throws<ArgumentException>(() => ScriptCall.Build("", new Dictionary<string, object?> { ["a){x}("] = 1 }));

    [Fact]
    public void ListingRejectsMalformedOutput()
    {
        Assert.Null(Listing.Parse(null));
        Assert.Null(Listing.Parse("nope"));
        Assert.Null(Listing.Parse("{\"phase\":\"clients\"}"));
        Assert.Null(Listing.Parse(new string(' ', Listing.MaxBytes)));
        var listing = Listing.Parse("""
            {"phase":"clients","didVisit":true,"didEnable":true,"userTookOver":false,
             "cards":[{"name":"Aurora","site":"Home","hasAnchor":true,"linkID":"x","inUse":false,"offline":true}]}
            """);
        Assert.NotNull(listing);
        Assert.True(listing.Cards[0].Offline);
        Assert.Equal(new DesktopId("Home", "Aurora"), listing.Cards[0].Id);
    }

    [Theory]
    [InlineData("directory.js", "deskSkiffDirectory(JSON.stringify({ticket, result}))")]
    [InlineData("viewer-checks.js", "operation === 'inline'")]
    [InlineData("viewer-panel.js", "operation === 'prepare'")]
    [InlineData("viewer-audio.js", "action === 'listen'")]
    public void ScriptsAreBundledAndFreeOfWebKit(string file, string marker)
    {
        var text = File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "Scripts", file));
        Assert.Contains(marker, text);
        Assert.DoesNotContain("webkit.messageHandlers", text);
    }
}
