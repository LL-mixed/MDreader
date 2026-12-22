namespace MDreader.Render;

/// <summary>
/// Tells the bundled renderer page apart from everything else the WebView may navigate to.
/// </summary>
/// <remarks>
/// render.js answers a click on an in-document <c>#fragment</c> link with
/// <c>history.replaceState</c>, so from then on the page URL reads
/// <c>…/index.html#install</c>. The navigation guards therefore match the URL without its
/// fragment and query. Comparing the whole string made the next reload look like a web link:
/// it was cancelled and handed to the system browser, and a reload that did go through was
/// never re-rendered. The macOS shell draws the same line with <c>location.pathname</c>.
/// </remarks>
public static class RendererUrl
{
    /// <summary>
    /// URL of the renderer page. app.local is mapped to the bundled <c>render/</c> folder.
    /// </summary>
    public const string Page = "https://app.local/index.html";

    /// <summary>
    /// Whether <paramref name="uri"/> is the renderer page, whatever fragment or query it carries.
    /// </summary>
    public static bool IsPage(string? uri)
    {
        if (uri is null) return false;
        if (!Uri.TryCreate(uri, UriKind.Absolute, out var parsed)) return false;
        return parsed.GetLeftPart(UriPartial.Path) == Page;
    }
}
