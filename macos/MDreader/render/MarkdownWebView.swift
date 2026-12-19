import SwiftUI
import AppKit
import WebKit
import UniformTypeIdentifiers

final class ZoomWebView: WKWebView {
    var onCommandScroll: ((CGFloat) -> Void)?
    var onDropFile: ((URL) -> Void)?

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        // Finder supplies the full URL here. The DOM File API only exposes a basename.
        guard MarkdownWebView.Coordinator.isRendererURL(url), let onDropFile,
              let file = Self.droppedMarkdown(in: sender.draggingPasteboard) else {
            return super.performDragOperation(sender)
        }
        super.draggingExited(sender)
        onDropFile(file)
        return true
    }

    static func droppedMarkdown(in pasteboard: NSPasteboard) -> URL? {
        guard let value = pasteboard.string(forType: .fileURL),
              let file = URL(string: value), file.isFileURL,
              ReaderModel.isMarkdownURL(file) else { return nil }
        return file
    }

    override func scrollWheel(with event: NSEvent) {
        if event.modifierFlags.contains(.command), event.deltaY != 0 {
            onCommandScroll?(event.deltaY)
            return
        }
        super.scrollWheel(with: event)
    }
}

struct MarkdownWebView: NSViewRepresentable {
    let markdown: String
    let isDark: Bool
    var baseDir: URL? = nil
    var zoom: Double = 1.0
    var scrollRequest: OutlineNavigationRequest? = nil
    var exportRequest: Int = 0
    var pdfFilename: String
    var returnRequest: Int = 0
    var search: DocumentSearch? = nil
    var statistics: DocumentStatistics? = nil
    var onDropFile: ((URL) -> Void)? = nil
    var onDropText: ((String, String) -> Void)? = nil
    var onOutline: (([OutlineItem]) -> Void)? = nil
    var onActiveHeading: ((Int) -> Void)? = nil
    var onRendererReload: (() -> String)? = nil
    var onCommandScroll: ((CGFloat) -> Void)? = nil
    var onNavigatedAway: ((Bool) -> Void)? = nil
    var onOpenLocalURL: ((URL) -> Void)? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator(markdown: markdown, isDark: isDark)
    }

    func makeNSView(context: Context) -> ZoomWebView {
        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(
            context.coordinator.imageSchemeHandler,
            forURLScheme: LocalImageSchemeHandler.scheme
        )
        let ucc = config.userContentController
        ucc.add(context.coordinator, name: "mdreaderNative")
        ucc.addUserScript(WKUserScript(
            source: Coordinator.bridgeBootstrapScript(),
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        ))
        ucc.addUserScript(WKUserScript(
            source: Self.dropScript(),
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true
        ))
        context.coordinator.installLocalLinkHandler(in: ucc)
        ucc.addUserScript(WKUserScript(
            source: Self.findScript(),
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true
        ))
        ucc.addUserScript(WKUserScript(
            source: DocumentStatisticsScript.source,
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true
        ))
        let webView = ZoomWebView(frame: .zero, configuration: config)
        webView.onDropFile = onDropFile
        webView.onCommandScroll = onCommandScroll
        webView.navigationDelegate = context.coordinator
        context.coordinator.webView = webView
        context.coordinator.search = search
        context.coordinator.statistics = statistics
        context.coordinator.onDropText = onDropText
        context.coordinator.onOutline = onOutline
        context.coordinator.onActiveHeading = onActiveHeading
        context.coordinator.onRendererReload = onRendererReload
        context.coordinator.baseDir = baseDir
        context.coordinator.onNavigatedAway = onNavigatedAway
        context.coordinator.onOpenLocalURL = onOpenLocalURL

        Coordinator.loadRenderer(in: webView)
        return webView
    }

    func updateNSView(_ webView: ZoomWebView, context: Context) {
        webView.onDropFile = onDropFile
        let coord = context.coordinator
        coord.markdown = markdown
        coord.isDark = isDark
        coord.baseDir = baseDir
        coord.onDropText = onDropText
        coord.onOutline = onOutline
        coord.onActiveHeading = onActiveHeading
        coord.onRendererReload = onRendererReload
        coord.onNavigatedAway = onNavigatedAway
        coord.onOpenLocalURL = onOpenLocalURL
        coord.search = search
        coord.statistics = statistics
        webView.onCommandScroll = onCommandScroll

        if webView.pageZoom != zoom {
            webView.pageZoom = zoom
            if statistics != nil && Coordinator.isRendererURL(webView.url) {
                webView.evaluateJavaScript(
                    "window.MDreaderStatistics && window.MDreaderStatistics.refresh()"
                )
            }
        }

        coord.handleScrollRequest(scrollRequest, in: webView)
        coord.handleSearch(in: webView)

        if exportRequest != coord.lastExportRequest {
            coord.lastExportRequest = exportRequest
            Self.exportPDF(webView, filename: pdfFilename)
        }

        if returnRequest != coord.lastReturnRequest {
            coord.lastReturnRequest = returnRequest
            Coordinator.loadRenderer(in: webView)
        }

        coord.renderIfNeeded(in: webView)
    }

    static func exportPDF(_ webView: WKWebView, filename: String) {
        webView.evaluateJavaScript(pdfOutlineSnapshotScript()) { value, _ in
            let snapshot = (value as? String).flatMap(PDFOutlineSnapshot.decode(json:))
            DispatchQueue.main.async {
                webView.createPDF { result in
                    DispatchQueue.main.async {
                        webView.evaluateJavaScript("window.MDreaderFind && window.MDreaderFind.suspend(false)")
                        guard case .success(let data) = result else { return }
                        let outlinedData = PDFOutlineWriter.addingOutline(
                            to: data,
                            snapshot: snapshot
                        )
                        let panel = NSSavePanel()
                        panel.allowedContentTypes = [UTType.pdf]
                        panel.nameFieldStringValue = filename
                        guard panel.runModal() == .OK, let url = panel.url else { return }
                        try? outlinedData.write(to: url)
                    }
                }
            }
        }
    }

    static func pdfOutlineSnapshotScript() -> String {
        """
        (function(){
          if (window.MDreaderFind) window.MDreaderFind.suspend(true);
          var root = document.documentElement;
          var body = document.body;
          var height = Math.max(
            1,
            root ? root.scrollHeight : 0,
            root ? root.offsetHeight : 0,
            body ? body.scrollHeight : 0,
            body ? body.offsetHeight : 0,
            window.innerHeight || 0
          );
          var headings = Array.from(document.querySelectorAll('h1,h2,h3,h4,h5,h6')).map(function(el){
            return {
              level: parseInt(el.tagName.substring(1), 10),
              text: (el.textContent || '').trim(),
              y: Math.max(0, el.getBoundingClientRect().top + (window.scrollY || 0))
            };
          });
          return JSON.stringify({documentHeight: height, headings: headings});
        })();
        """
    }

    static func findScript() -> String {
        guard let url = Bundle.main.resourceURL?.appendingPathComponent("shared/render/find.js"),
              let script = try? String(contentsOf: url, encoding: .utf8) else { return "" }
        return script
    }

    static func dropScript() -> String {
        """
        (function(){
          document.addEventListener('dragover', function(e){ e.preventDefault(); });
          document.addEventListener('drop', function(e){
            e.preventDefault();
            var f = e.dataTransfer && e.dataTransfer.files && e.dataTransfer.files[0];
            if (!f) return;
            if (!/\\.(md|markdown|mdown|mkd|mkdown)$/i.test(f.name || '')) return;
            var reader = new FileReader();
            reader.onload = function(){
              window.webkit.messageHandlers.mdreaderNative.postMessage({event:'dropFile', name:f.name, text:reader.result});
            };
            reader.readAsText(f);
          });
        })();
        """
    }

    static func localLinkScript() -> String {
        """
        (function(){
          document.addEventListener('click', function(e){
            if (window.location.protocol !== 'file:' ||
                !window.location.pathname.endsWith('/render/index.html')) return;
            var target = e.target;
            var anchor = target && target.closest ? target.closest('a[href]') : null;
            if (!anchor) return;
            var href = (anchor.getAttribute('href') || '').trim();
            if (!href || href.charAt(0) === '#' || href.indexOf('//') === 0) return;
            if (/^[a-z][a-z0-9+.-]*:/i.test(href) && !/^file:/i.test(href)) return;
            e.preventDefault();
            if (!e.isTrusted) return;
            window.webkit.messageHandlers.mdreaderLocalLink.postMessage(href);
          });
        })();
        """
    }

    static func resolveLocalLink(_ href: String, baseDir: URL?) -> URL? {
        let trimmed = href.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.hasPrefix("#"),
              !trimmed.hasPrefix("//") else { return nil }

        if let scheme = URL(string: trimmed)?.scheme?.lowercased(), scheme != "file" {
            return nil
        }
        guard let resolved = URL(string: trimmed, relativeTo: baseDir)?.absoluteURL,
              resolved.isFileURL else { return nil }
        return resolved.standardizedFileURL
    }

    static func prepareImages(_ markdown: String, baseDir: URL) -> LocalImagePreparation {
        let markdownPattern = #"(!\[[^\]]*\]\()([^)]+)(\))"#
        let htmlPattern = #"<img\b[^>]*?\ssrc\s*=\s*(?:(\"|')(.*?)\1|([^\s\"'=<>`]+))[^>]*>"#
        var resolved = markdown
        var assets: [String: LocalImageAsset] = [:]
        var tokensByURL: [URL: String] = [:]

        if let regex = try? NSRegularExpression(pattern: markdownPattern) {
            resolved = replacingLocalImageSources(
                in: resolved,
                regex: regex,
                sourceRange: { match, text in
                    let destinationRange = match.range(at: 2)
                    guard destinationRange.location != NSNotFound else { return nil }
                    let destination = (text as NSString).substring(with: destinationRange)
                    guard let pathRange = markdownImagePathRange(in: destination) else { return nil }
                    return NSRange(
                        location: destinationRange.location + pathRange.location,
                        length: pathRange.length
                    )
                },
                baseDir: baseDir,
                assets: &assets,
                tokensByURL: &tokensByURL
            )
        }

        if let regex = try? NSRegularExpression(
            pattern: htmlPattern,
            options: [.caseInsensitive]
        ) {
            resolved = replacingLocalImageSources(
                in: resolved,
                regex: regex,
                sourceRange: { match, _ in
                    let quotedRange = match.range(at: 2)
                    if quotedRange.location != NSNotFound { return quotedRange }
                    let unquotedRange = match.range(at: 3)
                    return unquotedRange.location == NSNotFound ? nil : unquotedRange
                },
                baseDir: baseDir,
                assets: &assets,
                tokensByURL: &tokensByURL
            )
        }

        return LocalImagePreparation(markdown: resolved, assets: assets)
    }

    private static func replacingLocalImageSources(
        in markdown: String,
        regex: NSRegularExpression,
        sourceRange: (NSTextCheckingResult, String) -> NSRange?,
        baseDir: URL,
        assets: inout [String: LocalImageAsset],
        tokensByURL: inout [URL: String]
    ) -> String {
        let mutable = NSMutableString(string: markdown)
        let fullRange = NSRange(location: 0, length: mutable.length)
        let fencedRanges = fencedCodeRanges(in: markdown)
        let matches = regex.matches(in: markdown, range: fullRange)

        for match in matches.reversed() {
            if fencedRanges.contains(where: {
                NSIntersectionRange($0, match.range).length > 0
            }) {
                continue
            }
            guard let range = sourceRange(match, markdown) else { continue }
            let source = (markdown as NSString).substring(with: range)
            guard let (url, asset) = localImageAsset(for: source, baseDir: baseDir) else { continue }
            let token: String
            if let existing = tokensByURL[url] {
                token = existing
            } else {
                token = UUID().uuidString.lowercased()
                tokensByURL[url] = token
                assets[token] = asset
            }
            mutable.replaceCharacters(
                in: range,
                with: "\(LocalImageSchemeHandler.scheme)://asset/\(token)"
            )
        }
        return mutable as String
    }

    private static func markdownImagePathRange(in destination: String) -> NSRange? {
        let text = destination as NSString
        let whitespace = CharacterSet.whitespacesAndNewlines as NSCharacterSet
        var start = 0
        while start < text.length && whitespace.characterIsMember(text.character(at: start)) {
            start += 1
        }
        guard start < text.length else { return nil }

        if text.character(at: start) == 60 {
            var end = start + 1
            while end < text.length && text.character(at: end) != 62 {
                end += 1
            }
            guard end < text.length, end > start + 1 else { return nil }
            return NSRange(location: start + 1, length: end - start - 1)
        }

        var end = start
        while end < text.length && !whitespace.characterIsMember(text.character(at: end)) {
            end += 1
        }
        return end > start ? NSRange(location: start, length: end - start) : nil
    }

    private static func localImageAsset(
        for source: String,
        baseDir: URL
    ) -> (URL, LocalImageAsset)? {
        let lowercased = source.lowercased()
        guard !lowercased.hasPrefix("http://"),
              !lowercased.hasPrefix("https://"),
              !lowercased.hasPrefix("data:"),
              !lowercased.hasPrefix("file:"),
              !source.hasPrefix("/"),
              !source.hasPrefix("#") else { return nil }

        let path = source
            .split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)[0]
            .split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)[0]
        guard !path.isEmpty else { return nil }
        let decodedPath = String(path).removingPercentEncoding ?? String(path)
        let fileURL = baseDir.appendingPathComponent(decodedPath).standardizedFileURL
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        let mime = UTType(filenameExtension: fileURL.pathExtension)?.preferredMIMEType
            ?? "application/octet-stream"
        return (fileURL, LocalImageAsset(data: data, mimeType: mime))
    }

    private static func fencedCodeRanges(in markdown: String) -> [NSRange] {
        let text = markdown as NSString
        var ranges: [NSRange] = []
        var cursor = 0
        var openFence: (start: Int, marker: String)?

        while cursor < text.length {
            let lineRange = text.lineRange(for: NSRange(location: cursor, length: 0))
            var contentLength = lineRange.length
            while contentLength > 0 {
                let character = text.character(at: lineRange.location + contentLength - 1)
                if character == 10 || character == 13 {
                    contentLength -= 1
                } else {
                    break
                }
            }
            let line = text.substring(
                with: NSRange(location: lineRange.location, length: contentLength)
            )
            if let match = Fence.match(trimTrailingWhitespace(line)) {
                if let open = openFence,
                   match.tag.isEmpty,
                   match.marker.first == open.marker.first,
                   match.marker.count >= open.marker.count {
                    ranges.append(
                        NSRange(
                            location: open.start,
                            length: NSMaxRange(lineRange) - open.start
                        )
                    )
                    openFence = nil
                } else if openFence == nil {
                    openFence = (lineRange.location, match.marker)
                }
            }
            cursor = NSMaxRange(lineRange)
        }

        if let open = openFence {
            ranges.append(NSRange(location: open.start, length: text.length - open.start))
        }
        return ranges
    }

    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        weak var webView: WKWebView?
        var markdown: String
        var isDark: Bool
        var baseDir: URL? = nil
        var hasRendered = false
        var lastMarkdown: String
        var lastDark: Bool
        var lastBaseDir: URL?
        var lastScrollRequestID: UInt64? = nil
        var lastExportRequest: Int = 0
        var lastReturnRequest: Int = 0
        weak var search: DocumentSearch?
        weak var statistics: DocumentStatistics?
        var lastSearchRequestID: UUID?
        var onDropText: ((String, String) -> Void)?
        var onOutline: (([OutlineItem]) -> Void)?
        var onActiveHeading: ((Int) -> Void)?
        var onRendererReload: (() -> String)?
        var onNavigatedAway: ((Bool) -> Void)?
        var onOpenLocalURL: ((URL) -> Void)?
        let imageSchemeHandler = LocalImageSchemeHandler()

        init(markdown: String, isDark: Bool) {
            self.markdown = markdown
            self.isDark = isDark
            self.lastMarkdown = markdown
            self.lastDark = isDark
        }

        func handleScrollRequest(
            _ request: OutlineNavigationRequest?,
            in webView: WKWebView
        ) {
            guard let request, request.id != lastScrollRequestID else { return }
            lastScrollRequestID = request.id
            webView.evaluateJavaScript(
                "window.MDreader && window.MDreader.scrollToHeading(\(request.headingIndex))"
            )
        }

        func installLocalLinkHandler(in controller: WKUserContentController) {
            // Page scripts must not have a callable native file opener.
            controller.add(self, contentWorld: .defaultClient, name: "mdreaderLocalLink")
            controller.addUserScript(WKUserScript(
                source: MarkdownWebView.localLinkScript(),
                injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient
            ))
        }

        func handleLocalLink(_ href: String, from sender: WKWebView?, frameURL: URL?, isMainFrame: Bool) {
            // The sender may have navigated since the originating frame posted the message.
            guard let webView, sender === webView, isMainFrame,
                  Self.isRendererURL(frameURL), Self.isRendererURL(webView.url),
                  let url = MarkdownWebView.resolveLocalLink(href, baseDir: baseDir) else { return }
            onOpenLocalURL?(url)
        }

        func handleSearch(in webView: WKWebView, force: Bool = false) {
            guard hasRendered, Self.isRendererURL(webView.url), let search else { return }
            let request = search.request
            guard force || request.id != lastSearchRequestID else { return }
            lastSearchRequestID = request.id
            let arguments: [String: Any] = [
                "query": request.query, "id": request.id.uuidString,
                "direction": force ? 0 : request.direction
            ]
            guard let data = try? JSONSerialization.data(withJSONObject: arguments),
                  let json = String(data: data, encoding: .utf8) else { return }
            let script = """
            (function(){
              if (!window.MDreaderFind) throw new Error('Search unavailable');
              var request = \(json);
              return window.MDreaderFind.search(request.query, request.id, request.direction);
            })();
            """
            webView.evaluateJavaScript(script) { [weak search] value, error in
                DispatchQueue.main.async {
                    if error != nil { search?.fail(id: request.id); return }
                    guard let result = value as? [String: Any],
                          let count = result["count"] as? Int,
                          let current = result["current"] as? Int else { return }
                    search?.receive(id: request.id.uuidString, count: count, current: current)
                }
            }
        }

        func webView(_ webView: WKWebView,
                     decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if let u = navigationAction.request.url {
                if Self.isRendererURL(u) {
                    onNavigatedAway?(false)
                } else if u.scheme == "http" || u.scheme == "https" {
                    onNavigatedAway?(true)
                }
            }
            decisionHandler(.allow)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard Self.isRendererURL(webView.url) else { return }
            if hasRendered, let latestMarkdown = onRendererReload?() {
                markdown = latestMarkdown
            }
            hasRendered = true
            renderCurrentDocument(in: webView)
            handleSearch(in: webView, force: true)
        }

        static func bridgeBootstrapScript() -> String {
            """
            (function(){
              window.__mdrPayload = {md:"",dark:false,svgs:[]};
              window.mdreaderNative = {
                getMarkdown: function(){ return window.__mdrPayload.md; },
                getDark: function(){ return window.__mdrPayload.dark; },
                getSvg: function(i){ return (window.__mdrPayload.svgs || [])[i] || ""; },
                markRendered: function(){ window.webkit.messageHandlers.mdreaderNative.postMessage({event:"markRendered"}); },
                onOutline: function(j){ window.webkit.messageHandlers.mdreaderNative.postMessage({event:"onOutline",json:j}); },
                onActiveHeading: function(i){ window.webkit.messageHandlers.mdreaderNative.postMessage({event:"onActiveHeading",index:i}); }
              };
            })();
            """
        }

        static let rendererURL = Bundle.main.resourceURL!
            .appendingPathComponent("shared/render/index.html").absoluteURL

        static func loadRenderer(in webView: WKWebView) {
            webView.loadFileURL(rendererURL, allowingReadAccessTo: rendererURL.deletingLastPathComponent())
        }

        static func isRendererURL(_ url: URL?) -> Bool {
            guard let url, url.isFileURL,
                  var components = URLComponents(url: url, resolvingAgainstBaseURL: true) else { return false }
            components.fragment = nil
            return components.url == rendererURL
        }

        func renderIfNeeded(in webView: WKWebView) {
            guard hasRendered, Self.isRendererURL(webView.url) else { return }
            guard lastMarkdown != markdown || lastDark != isDark || lastBaseDir != baseDir else { return }
            renderCurrentDocument(in: webView)
        }

        func renderCurrentDocument(in webView: WKWebView) {
            lastMarkdown = markdown
            lastDark = isDark
            lastBaseDir = baseDir
            let prepared = baseDir.map {
                MarkdownWebView.prepareImages(markdown, baseDir: $0)
            } ?? LocalImagePreparation(markdown: markdown, assets: [:])
            imageSchemeHandler.replaceAssets(prepared.assets)
            let measure = statistics.map {
                " if (window.MDreaderStatistics) { window.MDreaderStatistics.start('\($0.revision.uuidString)'); }"
            } ?? ""
            let js = "window.__mdrPayload = \(payloadJSON(markdown: prepared.markdown)); if (window.MDreader) { window.MDreader.render(); }" + measure
            webView.evaluateJavaScript(js)
        }

        func receiveStatistics(_ report: [String: Any], from url: URL?) {
            guard Self.isRendererURL(url) else { return }
            statistics?.receive(report)
        }

        func payloadJSON(markdown: String) -> String {
            let guarded = SvgGuard.protect(MermaidFenceNormalizer.normalize(markdown))
            let payload: [String: Any] = [
                "md": guarded.markdown,
                "dark": isDark,
                "svgs": guarded.svgs,
            ]
            guard let data = try? JSONSerialization.data(withJSONObject: payload),
                  let json = String(data: data, encoding: .utf8) else {
                return "{\"md\":\"\",\"dark\":false,\"svgs\":[]}"
            }
            return json
        }

        func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage) {
            if message.name == "mdreaderLocalLink" {
                guard message.world == .defaultClient, let href = message.body as? String else { return }
                handleLocalLink(href, from: message.webView, frameURL: message.frameInfo.request.url,
                                isMainFrame: message.frameInfo.isMainFrame)
                return
            }
            guard let body = message.body as? [String: Any],
                  let event = body["event"] as? String else { return }
            switch event {
            case "onDocumentStatistics":
                if message.frameInfo.isMainFrame {
                    receiveStatistics(body, from: message.webView?.url)
                }
            case "markRendered":
                hasRendered = true
            case "dropFile":
                if let text = body["text"] as? String {
                    let name = body["name"] as? String ?? "Untitled"
                    onDropText?(text, name)
                }
            case "onOutline":
                if let json = body["json"] as? String,
                   let data = json.data(using: .utf8),
                   let items = try? JSONDecoder().decode([OutlineItem].self, from: data) {
                    onOutline?(items)
                }
            case "onActiveHeading":
                if let index = body["index"] as? Int {
                    onActiveHeading?(index)
                }
            case "onFindResult":
                if Self.isRendererURL(message.webView?.url),
                   let id = body["id"] as? String,
                   let count = body["count"] as? Int,
                   let current = body["current"] as? Int {
                    search?.receive(id: id, count: count, current: current)
                }
            default:
                break
            }
        }
    }
}
