using System;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text.Json;
using System.Threading.Tasks;
using MDreader.Render;
using MDreader.Store;
using MDreader.Util;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Data;
using Microsoft.UI.Xaml.Input;
using Microsoft.Web.WebView2.Core;

namespace MDreader;

/// <summary>
/// Main reader window: split layout with a library/outline sidebar and a WebView2 reader.
/// Covers WM3-WM6 — file open + cache, content management, outline, zoom, session restore,
/// external editor, PDF export, in-page drop.
/// </summary>
public sealed partial class MainWindow : Window
{
    private const string DropScript =
        "(function(){" +
        "  document.addEventListener('dragover', function(e){ e.preventDefault(); });" +
        "  document.addEventListener('drop', function(e){" +
        "    e.preventDefault();" +
        "    var f = e.dataTransfer && e.dataTransfer.files && e.dataTransfer.files[0];" +
        "    if (!f) return;" +
        "    if (!/\\.(md|markdown|mdown|mkd|mkdown)$/i.test(f.name || '')) return;" +
        "    var reader = new FileReader();" +
        "    reader.onload = function(){" +
        "      window.chrome.webview.postMessage({event:'dropFile', name:f.name, text:reader.result});" +
        "    };" +
        "    reader.readAsText(f);" +
        "  });" +
        "})();";

    // Drops the previous document's #fragment and scroll offset before another one renders
    // (see InjectPayloadAsync).
    private const string PageResetScript =
        "if(location.hash){history.replaceState(null,'',location.pathname);}window.scrollTo(0,0);";

    private const double SidebarDefaultWidth = 300;

    private readonly DocRepository _repo;
    private readonly SessionStore _session;
    private readonly ZoomStore _zoom;
    private readonly SettingsStore _settings;

    private Guid? _currentId;
    private string? _currentHash;
    private string? _currentSourceUri;
    private string? _currentTitle;
    private bool _favFilter;
    private string? _searchQuery;

    // Source of truth for what the page shows. The bridge is a static API, so every page load
    // (first navigation and each later reload alike) is rendered from these — never from a
    // snapshot taken when the WebView was created.
    private string? _currentMarkdown;
    private string? _currentBaseDir;
    private bool _navigating;
    private bool _pageLoaded;

    // Document the page shows right now. Showing a different one resets the page first.
    private bool _renderedOnce;
    private Guid? _renderedId;

    private bool _splitterDrag;
    private double _splitterStartX;
    private double _splitterStartWidth;

    // Zoom currently applied to the page (see ApplyZoomScript).
    private double _zoomFactor = 1.0;

    public MainWindow(string? filePath)
    {
        InitializeComponent();
        Title = "MDreader";
        // Reader layout needs the room: same default as the Linux port (macOS uses 1000x640).
        AppWindow.Resize(new Windows.Graphics.SizeInt32(1100, 700));
        // The window has no icon of its own otherwise: the title bar would show the system
        // default while the taskbar shows the exe's embedded icon.
        AppWindow.SetIcon(Path.Combine(AppContext.BaseDirectory, "Assets", "app.ico"));
        AddMainRowZoomAccelerators();
        var dir = DataDir;
        Directory.CreateDirectory(dir);
        _repo = DocRepository.Open(dir);
        _session = new SessionStore(dir);
        _zoom = new ZoomStore(dir);
        _settings = new SettingsStore(dir);
        LoadLibrary();
        _ = InitAsync(filePath);
    }

    private static string DataDir => Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "MDreader");

    private async Task InitAsync(string? filePath)
    {
        await EnsureWebViewAsync();
        if (filePath != null && File.Exists(filePath))
        {
            await OpenFileAsync(filePath);
        }
        else if (_session.LastDocID is Guid id && _repo.LoadContent(id) != null)
        {
            await OpenDocAsync(id);
        }
        else
        {
            await OpenSampleAsync();
        }
    }

    private async Task OpenFileAsync(string path)
    {
        var md = await File.ReadAllTextAsync(path);
        var title = Titles.FromPath(path);
        var id = _repo.Cache(title, md, path);
        await OpenDocAsync(id);
    }

    private async Task OpenDocAsync(Guid id)
    {
        var md = _repo.LoadContent(id);
        if (md == null) return;
        var doc = _repo.All().FirstOrDefault(d => d.Id == id);
        if (doc == null) return;
        _currentId = id;
        _currentHash = doc.ContentHash;
        _currentSourceUri = doc.SourceUri;
        _currentTitle = doc.Title;
        Title = doc.Title + " — MDreader";
        _session.SetLastDocID(id);
        await RenderDocumentAsync(md, doc.SourceUri != null ? Path.GetDirectoryName(doc.SourceUri) : null);
        ApplyZoom();
        // Opening bumps opened_at and may add the row itself (first open of a file).
        LoadLibrary();
    }

    private async Task OpenSampleAsync()
    {
        var samplePath = Path.Combine(AppContext.BaseDirectory, "sample.md");
        var md = File.Exists(samplePath) ? await File.ReadAllTextAsync(samplePath) : "# MDreader";
        _currentHash = ContentHash.Sha256Hex(md);
        _currentTitle = "MDreader";
        _currentId = null;
        _currentSourceUri = null;
        await RenderDocumentAsync(md, AppContext.BaseDirectory);
        ApplyZoom();
    }

    private async Task EnsureWebViewAsync()
    {
        if (WebView.CoreWebView2 != null) return;
        // The WebView2 profile (cache, storage) lives under the data dir. The default location
        // is next to the exe, which fails when the app is installed in a read-only folder.
        var environment = await CoreWebView2Environment.CreateWithOptionsAsync(
            null, Path.Combine(DataDir, "WebView2"), null);
        await WebView.EnsureCoreWebView2Async(environment);
        if (WebView.CoreWebView2 is not { } core) return;
        var renderDir = Path.Combine(AppContext.BaseDirectory, "render");
        core.SetVirtualHostNameToFolderMapping(
            "app.local", renderDir, CoreWebView2HostResourceAccessKind.Allow);
        core.WebMessageReceived += OnWebMessageReceived;
        core.NavigationStarting += OnNavigationStarting;
        // Re-inject the current document on every load: covers the first navigation and any
        // later reload (F5 / context menu), which re-creates the page from scratch.
        core.NavigationCompleted += OnNavigationCompleted;
        await core.AddScriptToExecuteOnDocumentCreatedAsync(DropScript);
        await core.AddScriptToExecuteOnDocumentCreatedAsync(BridgeShim.Build());
    }

    /// <summary>
    /// Only the renderer page loads in this WebView. Web links in the document go to the system
    /// browser instead of replacing the reader (same policy as the Linux port). The page is
    /// matched without its fragment: an in-document link leaves one on the URL, and the next
    /// reload arrives here as <c>…/index.html#install</c>.
    /// </summary>
    private void OnNavigationStarting(
        object? sender, Microsoft.Web.WebView2.Core.CoreWebView2NavigationStartingEventArgs e)
    {
        if (!RendererUrl.IsPage(e.Uri)
            && (e.Uri.StartsWith("http://") || e.Uri.StartsWith("https://")))
        {
            e.Cancel = true;
            try
            {
                System.Diagnostics.Process.Start(
                    new System.Diagnostics.ProcessStartInfo(e.Uri) { UseShellExecute = true });
            }
            catch
            {
                // No handler registered for the link — ignore.
            }
        }
    }

    private async Task RenderDocumentAsync(string md, string? baseDir)
    {
        await EnsureWebViewAsync();
        _currentMarkdown = md;
        _currentBaseDir = baseDir;
        if (!_pageLoaded)
        {
            // While the first load is in flight, just remember the latest document;
            // OnNavigationCompleted renders whatever is current when the page is up.
            if (_navigating) return;
            _navigating = true;
            WebView.CoreWebView2.Navigate(RendererUrl.Page);
            return;
        }
        await InjectPayloadAsync();
    }

    // render.js scrolls to whatever #fragment the page URL carries, and the URL as well as the
    // scroll offset outlive the document on this single WebView (macOS gives every tab a fresh
    // one). Showing a different document therefore starts from a clean page, while re-rendering
    // the same one — reload, theme change, refresh from source — keeps its position.
    private async Task InjectPayloadAsync()
    {
        var switched = _renderedOnce && _currentId != _renderedId;
        _renderedOnce = true;
        _renderedId = _currentId;
        await WebView.CoreWebView2.ExecuteScriptAsync(
            (switched ? PageResetScript : "") +
            "window.__mdrPayload = " + PayloadBuilder.BuildJson(_currentMarkdown ?? "", dark: IsDarkTheme, _currentBaseDir) +
            "; if(window.MDreader){window.MDreader.render();}");
    }

    // The page follows the window's effective theme, which tracks the system light/dark setting.
    private bool IsDarkTheme => Root.ActualTheme == ElementTheme.Dark;

    private void OnRootThemeChanged(object sender, object e)
    {
        if (_pageLoaded) _ = InjectPayloadAsync();
    }

    private async void OnNavigationCompleted(
        object? sender, Microsoft.Web.WebView2.Core.CoreWebView2NavigationCompletedEventArgs e)
    {
        if (!RendererUrl.IsPage(WebView.CoreWebView2.Source)) return;
        _navigating = false;
        try
        {
            if (!e.IsSuccess) return;
            if (_pageLoaded && _currentId is Guid id)
            {
                // Reload of an already-rendered page: re-read the source file first. The Windows
                // port has no file watcher, so a reload is the signal that it may have changed.
                if (_repo.RefreshFromSource(id)) LoadLibrary();
                if (_repo.LoadContent(id) is { } md) _currentMarkdown = md;
            }
            _pageLoaded = true;
            await InjectPayloadAsync();
            ApplyZoom();
        }
        catch
        {
            // WebView torn down mid-navigation — ignore.
        }
    }

    private void ApplyZoom()
    {
        if (WebView.CoreWebView2 == null || _currentHash == null) return;
        _zoomFactor = _zoom.ZoomFor(_currentHash) ?? 1.0;
        ApplyZoomScript();
    }

    // CSS zoom on the page root: the WinUI WebView2 control exposes no ZoomFactor (that lives
    // on the controller it keeps private), and a page reload discards the style, so this is
    // re-applied after every navigation.
    private void ApplyZoomScript()
    {
        ZoomLabel.Text = Math.Round(_zoomFactor * 100) + "%";
        _ = WebView.CoreWebView2?.ExecuteScriptAsync(
            "document.documentElement.style.zoom = " + _zoomFactor.ToString(CultureInfo.InvariantCulture) + ";");
    }

    private void LoadLibrary()
    {
        var docs = _repo.All();
        var groups = LibraryModel.Build(docs, _favFilter, _searchQuery);
        var cvs = new CollectionViewSource { IsSourceGrouped = true, Source = groups };
        DocList.ItemsSource = cvs.View;
    }

    private void OnTabToggle(object sender, RoutedEventArgs e)
    {
        if (ReferenceEquals(sender, LibTab) && LibTab.IsChecked == true) OutlineTab.IsChecked = false;
        else if (ReferenceEquals(sender, OutlineTab) && OutlineTab.IsChecked == true) LibTab.IsChecked = false;
        if (LibTab.IsChecked != true && OutlineTab.IsChecked != true) LibTab.IsChecked = true;
        DocList.Visibility = LibTab.IsChecked == true ? Visibility.Visible : Visibility.Collapsed;
        OutlineList.Visibility = OutlineTab.IsChecked == true ? Visibility.Visible : Visibility.Collapsed;
    }

    private void OnFavFilter(object sender, RoutedEventArgs e)
    {
        _favFilter = FavFilter.IsChecked == true;
        LoadLibrary();
    }

    private void OnSearch(object sender, TextChangedEventArgs e)
    {
        _searchQuery = string.IsNullOrWhiteSpace(SearchBox.Text) ? null : SearchBox.Text;
        LoadLibrary();
    }

    private async void OnDocClick(object sender, ItemClickEventArgs e)
    {
        if (e.ClickedItem is DocRow row) await OpenDocAsync(row.Id);
    }

    private void OnDocRightTapped(object sender, RightTappedRoutedEventArgs e)
    {
        var fe = e.OriginalSource as FrameworkElement;
        if (fe?.DataContext is not DocRow row) return;
        var doc = _repo.All().FirstOrDefault(d => d.Id == row.Id);
        if (doc == null) return;

        var flyout = new MenuFlyout();
        var fav = new MenuFlyoutItem { Text = doc.Favorite ? "取消收藏" : "收藏" };
        fav.Click += (_, _) => { _repo.SetFavorite(doc.Id, !doc.Favorite); LoadLibrary(); };
        var refresh = new MenuFlyoutItem { Text = "从源刷新" };
        refresh.Click += async (_, _) => { if (_repo.RefreshFromSource(doc.Id)) { await OpenDocAsync(doc.Id); LoadLibrary(); } };
        var newWin = new MenuFlyoutItem { Text = "新窗口打开" };
        newWin.Click += (_, _) => { var w = new MainWindow(null); w.Activate(); };
        var del = new MenuFlyoutItem { Text = "删除" };
        del.Click += (_, _) => { _repo.Delete(doc.Id); if (_currentId == doc.Id) _ = OpenSampleAsync(); LoadLibrary(); };

        flyout.Items.Add(fav);
        flyout.Items.Add(refresh);
        flyout.Items.Add(new MenuFlyoutSeparator());
        flyout.Items.Add(newWin);
        flyout.Items.Add(del);
        flyout.ShowAt(fe, e.GetPosition(fe));
    }

    private void OnOutlineClick(object sender, ItemClickEventArgs e)
    {
        if (e.ClickedItem is OutlineRow r && WebView.CoreWebView2 != null)
        {
            _ = WebView.CoreWebView2.ExecuteScriptAsync(
                "if(window.MDreader){window.MDreader.scrollToHeading(" + r.Index + ");}");
        }
    }

    private void OnZoomIn(object sender, RoutedEventArgs e) => BumpZoom(+0.1);
    private void OnZoomOut(object sender, RoutedEventArgs e) => BumpZoom(-0.1);
    private void OnZoomReset(object sender, RoutedEventArgs e) => SetZoom(1.0);

    // Ctrl+- / Ctrl++ on the main row. VK_OEM_MINUS / VK_OEM_PLUS have no names in VirtualKey,
    // so they cannot be written as XAML accelerator keys (WMC0055). "+" is Shift+= there, which
    // is why the zoom-in key gets a Ctrl+Shift variant too.
    private void AddMainRowZoomAccelerators()
    {
        ZoomOutButton.KeyboardAccelerators.Add(MainRowAccelerator(0xBD));
        ZoomInButton.KeyboardAccelerators.Add(MainRowAccelerator(0xBB));
        ZoomInButton.KeyboardAccelerators.Add(MainRowAccelerator(0xBB, shift: true));
    }

    private static KeyboardAccelerator MainRowAccelerator(int virtualKey, bool shift = false)
    {
        var modifiers = Windows.System.VirtualKeyModifiers.Control;
        if (shift) modifiers |= Windows.System.VirtualKeyModifiers.Shift;
        return new KeyboardAccelerator { Key = (Windows.System.VirtualKey)virtualKey, Modifiers = modifiers };
    }

    // Sidebar/column splitter (WinUI 3 has no GridSplitter): the 10px bar captures the
    // pointer on press and tracks its X against the root grid, which never moves.
    private void OnSplitterPressed(object sender, PointerRoutedEventArgs e)
    {
        _splitterDrag = true;
        _splitterStartX = e.GetCurrentPoint(Root).Position.X;
        _splitterStartWidth = SidebarColumn.Width.Value;
        Splitter.CapturePointer(e.Pointer);
    }

    private void OnSplitterMoved(object sender, PointerRoutedEventArgs e)
    {
        if (!_splitterDrag) return;
        var width = _splitterStartWidth + e.GetCurrentPoint(Root).Position.X - _splitterStartX;
        SidebarColumn.Width = new GridLength(Math.Clamp(width, 160, 560));
    }

    private void OnSplitterReleased(object sender, PointerRoutedEventArgs e)
    {
        if (_splitterDrag) Splitter.ReleasePointerCapture(e.Pointer);
    }

    private void OnSplitterCaptureLost(object sender, PointerRoutedEventArgs e) => _splitterDrag = false;

    private void OnSplitterDoubleTapped(object sender, DoubleTappedRoutedEventArgs e) =>
        SidebarColumn.Width = new GridLength(SidebarDefaultWidth);

    private void BumpZoom(double delta)
    {
        if (WebView.CoreWebView2 == null) return;
        SetZoom(Math.Clamp(_zoomFactor + delta, 0.3, 3.0));
    }

    private void SetZoom(double z)
    {
        if (WebView.CoreWebView2 == null) return;
        _zoomFactor = z;
        ApplyZoomScript();
        if (_currentHash != null) _zoom.SetZoom(z, _currentHash);
    }

    private async void OnRefresh(object sender, RoutedEventArgs e)
    {
        if (_currentId is Guid id && _repo.RefreshFromSource(id))
        {
            await OpenDocAsync(id);
            LoadLibrary();
        }
    }

    private void OnOpenEditor(object sender, RoutedEventArgs e)
    {
        var src = _currentSourceUri;
        if (string.IsNullOrEmpty(src)) return;
        var cmd = _settings.EditorCommand;
        try
        {
            if (string.IsNullOrWhiteSpace(cmd))
            {
                System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(src) { UseShellExecute = true });
                return;
            }
            var parts = cmd.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries);
            var exe = parts[0];
            var argList = parts.Skip(1).Append("\"" + src + "\"");
            System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(exe, string.Join(" ", argList))
            {
                UseShellExecute = false,
            });
        }
        catch
        {
            // Editor not found / launch failed — ignore.
        }
    }

    private async void OnExportPdf(object sender, RoutedEventArgs e)
    {
        if (WebView.CoreWebView2 == null) return;
        var name = string.IsNullOrWhiteSpace(_currentTitle) ? "mdreader" : _currentTitle;
        foreach (var c in Path.GetInvalidFileNameChars()) name = name.Replace(c, '_');
        var path = Path.Combine(Path.GetTempPath(), name + ".pdf");
        try
        {
            await WebView.CoreWebView2.PrintToPdfAsync(
                path, WebView.CoreWebView2.Environment.CreatePrintSettings());
            Title = (_currentTitle ?? "MDreader") + " — 已导出 " + path;
        }
        catch
        {
            // PrintToPdf failed — ignore.
        }
    }

    private async void OnAbout(object sender, RoutedEventArgs e)
    {
        var dlg = new ContentDialog
        {
            Title = "MDreader",
            Content = "Markdown 阅读器  ·  0.1.0\nAndroid · macOS · Linux · Windows",
            CloseButtonText = "关闭",
            XamlRoot = WebView.XamlRoot,
        };
        await dlg.ShowAsync();
    }

    // Fully qualified: WinUI's own WebView2 control declares same-named args in
    // Microsoft.UI.Xaml.Controls (CS0433). These are CoreWebView2's events, so the Core types apply.
    private void OnWebMessageReceived(
        object? sender, Microsoft.Web.WebView2.Core.CoreWebView2WebMessageReceivedEventArgs e)
    {
        try
        {
            using var doc = JsonDocument.Parse(e.WebMessageAsJson);
            if (!doc.RootElement.TryGetProperty("event", out var ev)) return;
            switch (ev.GetString())
            {
                case "dropFile":
                    {
                        var name = doc.RootElement.TryGetProperty("name", out var n) ? n.GetString() ?? "" : "";
                        var text = doc.RootElement.TryGetProperty("text", out var t) ? t.GetString() ?? "" : "";
                        var title = string.IsNullOrEmpty(name) ? DocRepository.DefaultTitle : Path.GetFileNameWithoutExtension(name);
                        var id = _repo.Cache(title, text, null);
                        _ = OpenDocAsync(id).ContinueWith(_ => LoadLibrary(), TaskScheduler.FromCurrentSynchronizationContext());
                        break;
                    }
                case "onOutline":
                    {
                        var json = doc.RootElement.TryGetProperty("json", out var j) ? j.GetString() ?? "[]" : "[]";
                        var items = Outline.Parse(json);
                        var rows = items?.Select(o =>
                            new OutlineRow(o.Index, o.Text,
                                new Thickness(Math.Max(0, (int)o.Level - 1) * 12, 0, 0, 0))).ToList();
                        OutlineList.ItemsSource = rows;
                        break;
                    }
                case "onActiveHeading":
                    // WM5: hook up scroll-spy highlight here if desired.
                    break;
            }
        }
        catch
        {
            // Ignore malformed bridge messages.
        }
    }
}
