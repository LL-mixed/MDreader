using MDreader.Render;
using Xunit;

namespace MDreader.Tests;

public class RendererUrlTests
{
    [Theory]
    [InlineData("https://app.local/index.html")]
    [InlineData("https://app.local/index.html#install")]
    [InlineData("https://app.local/index.html#%E5%AE%89%E8%A3%85-%E8%AF%B4%E6%98%8E")]
    [InlineData("https://app.local/index.html#")]
    [InlineData("https://app.local/index.html?v=2#install")]
    [InlineData("HTTPS://APP.LOCAL/index.html#install")]
    public void MatchesTheRendererPageWhateverFragmentItCarries(string uri)
        => Assert.True(RendererUrl.IsPage(uri));

    [Theory]
    [InlineData("https://app.local/")]
    [InlineData("https://app.local/other.html")]
    [InlineData("https://app.local/index.html/other")]
    [InlineData("https://app.local.example.com/index.html")]
    [InlineData("https://example.com/index.html")]
    [InlineData("http://app.local/index.html")]
    [InlineData("about:blank")]
    [InlineData("file:///index.html")]
    [InlineData("/index.html")]
    [InlineData("index.html#install")]
    [InlineData("")]
    [InlineData(null)]
    public void RejectsEverythingElse(string? uri) => Assert.False(RendererUrl.IsPage(uri));
}
