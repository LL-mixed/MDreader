using MDreader.Render;
using Xunit;

namespace MDreader.Tests;

public class BridgeShimTests
{
    [Fact]
    public void ShimExposesTheFullNativeApi()
    {
        var js = BridgeShim.Build();
        foreach (var api in new[]
                 {
                     "getMarkdown", "getDark", "getSvg", "markRendered", "onOutline", "onActiveHeading",
                 })
        {
            Assert.Contains(api + ": function", js);
        }
    }

    [Fact]
    public void ShimIsStaticAndCarriesNoDocumentSnapshot()
    {
        // The shim runs at document start on every load, so it may only read
        // window.__mdrPayload — never assign it (that would resurrect a stale document on reload).
        var js = BridgeShim.Build();
        Assert.Contains("window.__mdrPayload.md", js);
        Assert.DoesNotContain("window.__mdrPayload =", js);
    }

    [Fact]
    public void ShimToleratesMissingPayloadBeforeFirstInjection()
    {
        // render.js renders once at DOMContentLoaded, before the payload is injected.
        Assert.Contains("window.__mdrPayload &&", BridgeShim.Build());
    }
}
