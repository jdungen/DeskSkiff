using Xunit;

namespace DeskSkiff.Tests;

public class AccessTests
{
    [Theory]
    [InlineData("https://unifi.ui.com/clients/remote/a/b/c")]
    [InlineData("https://unifi.ui.com/clients/remote/abc%3A1/site-2/7f3e")]
    public void AcceptsExactViewerLinks(string href) => Assert.NotNull(Access.ViewerUrl(href));

    [Theory]
    [InlineData("http://unifi.ui.com/clients/remote/a/b/c")]
    [InlineData("https://unifi.ui.com:8443/clients/remote/a/b/c")]
    [InlineData("https://user:pw@unifi.ui.com/clients/remote/a/b/c")]
    [InlineData("https://account.ui.com/clients/remote/a/b/c")]
    [InlineData("https://unifi.ui.com.evil.example/clients/remote/a/b/c")]
    [InlineData("https://unifi.ui.com/clients/remote/a/b")]
    [InlineData("https://unifi.ui.com/clients/remote/a/b/c/d")]
    [InlineData("https://unifi.ui.com/clients/remote/a/b/c?x=1")]
    [InlineData("https://unifi.ui.com/clients/remote/a/b/c#x")]
    [InlineData("https://unifi.ui.com/clients/remote/a//c")]
    [InlineData("https://unifi.ui.com/clients/remote/a/%2F/c")]
    [InlineData("https://unifi.ui.com/clients/remote/a/%5C/c")]
    [InlineData("https://unifi.ui.com/clients/remote/a/../c")]
    [InlineData("https://unifi.ui.com/clients/remote/a/%2E%2E/c")]
    [InlineData("https://unifi.ui.com/clients/remote/a/b c/d")]
    [InlineData("https://unifi.ui.com/settings/remote/a/b/c")]
    [InlineData("javascript:alert(1)")]
    [InlineData("")]
    public void RejectsEverythingElse(string href) => Assert.Null(Access.ViewerUrl(href));

    [Fact]
    public void ViewerBaseAllowsStreamSuffixOnly()
    {
        var launch = new Uri("https://unifi.ui.com/clients/remote/a/b/c");
        Assert.Equal(launch, Access.ViewerBase(new Uri("https://unifi.ui.com/clients/remote/a/b/c/stream")));
        Assert.Null(Access.ViewerBase(new Uri("https://unifi.ui.com/clients/remote/a/b/c/other")));
        Assert.True(Access.MatchesViewer(new Uri("https://unifi.ui.com/clients/remote/a/b/c/stream"), launch));
        Assert.False(Access.MatchesViewer(new Uri("https://unifi.ui.com/clients/remote/a/b/d/stream"), launch));
    }

    [Fact]
    public void MatchesViewerToleratesEscapedColons()
    {
        var launch = new Uri("https://unifi.ui.com/clients/remote/x:1/b/c");
        Assert.True(Access.MatchesViewer(new Uri("https://unifi.ui.com/clients/remote/x%3A1/b/c/stream"), launch));
    }

    [Theory]
    [InlineData("https://unifi.ui.com/clients", true)]
    [InlineData("https://sso.ui.com/login", true)]
    [InlineData("https://account.ui.com/", true)]
    [InlineData("https://auth.ui.com:443/x", true)]
    [InlineData("about:blank", true)]
    [InlineData("https://example.com/", false)]
    [InlineData("http://unifi.ui.com/", false)]
    [InlineData("https://unifi.ui.com:444/", false)]
    [InlineData("https://a@unifi.ui.com/", false)]
    [InlineData("data:text/html,hi", false)]
    [InlineData("file:///C:/x", false)]
    public void PermitsOnlySiteManagerHosts(string url, bool expected) =>
        Assert.Equal(expected, Access.Permits(url, sample: false));

    [Fact]
    public void SampleNeverReachesTheNetwork()
    {
        Assert.False(Access.Permits("https://unifi.ui.com/clients", sample: true));
        Assert.True(Access.Permits("about:blank", sample: true));
        Assert.True(Access.Permits("data:text/html,hi", sample: true));
    }
}
