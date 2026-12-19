import XCTest
import WebKit
@testable import MDreader

@MainActor
final class MarkdownWebViewTests: XCTestCase {
    private final class RecordingWebView: WKWebView {
        let reportedURL: URL
        var evaluatedScripts: [String] = []

        init(reportedURL: URL) {
            self.reportedURL = reportedURL
            super.init(frame: .zero, configuration: WKWebViewConfiguration())
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override var url: URL? { reportedURL }

        override func evaluateJavaScript(
            _ javaScriptString: String,
            completionHandler: (@MainActor (Any?, Error?) -> Void)? = nil
        ) {
            evaluatedScripts.append(javaScriptString)
            completionHandler?(nil, nil)
        }
    }

    private final class RecordingSchemeTask: NSObject, WKURLSchemeTask {
        let request: URLRequest
        private(set) var response: URLResponse?
        private(set) var data = Data()
        private(set) var finished = false
        private(set) var error: Error?

        init(url: URL) {
            request = URLRequest(url: url)
        }

        func didReceive(_ response: URLResponse) {
            self.response = response
        }

        func didReceive(_ data: Data) {
            self.data.append(data)
        }

        func didFinish() {
            finished = true
        }

        func didFailWithError(_ error: Error) {
            self.error = error
        }
    }

    func testFinderDropKeepsMarkdownURLAndRejectsOtherTypes() {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let file = URL(fileURLWithPath: "/tmp/示例 #1.md")
        pasteboard.setString(file.absoluteString, forType: .fileURL)
        XCTAssertEqual(ZoomWebView.droppedMarkdown(in: pasteboard), file)
        pasteboard.clearContents()
        pasteboard.setString("https://example.org/note.md", forType: .fileURL)
        XCTAssertNil(ZoomWebView.droppedMarkdown(in: pasteboard))
        pasteboard.clearContents()
        pasteboard.setString("file:///tmp/image.png", forType: .fileURL)
        XCTAssertNil(ZoomWebView.droppedMarkdown(in: pasteboard))
    }

    func testRendererReloadReinjectsLatestMarkdownEveryTime() throws {
        let rendererURL = MarkdownWebView.Coordinator.rendererURL
        let webView = RecordingWebView(reportedURL: rendererURL)
        let coordinator = MarkdownWebView.Coordinator(markdown: "# Current", isDark: false)

        coordinator.webView(webView, didFinish: nil)
        XCTAssertEqual(try markdownPayload(from: XCTUnwrap(webView.evaluatedScripts.last)), "# Current")

        coordinator.markdown = "# Updated before reload"
        coordinator.webView(webView, didFinish: nil)
        XCTAssertEqual(
            try markdownPayload(from: XCTUnwrap(webView.evaluatedScripts.last)),
            "# Updated before reload"
        )
        XCTAssertEqual(webView.evaluatedScripts.count, 2)
    }

    func testRenderInvalidationIncludesSourceDirectoryAndSkipsUnchangedPayload() {
        let webView = RecordingWebView(reportedURL: MarkdownWebView.Coordinator.rendererURL)
        let coordinator = MarkdownWebView.Coordinator(markdown: "# Current", isDark: false)
        coordinator.baseDir = URL(fileURLWithPath: "/tmp/first", isDirectory: true)
        coordinator.webView(webView, didFinish: nil)
        coordinator.renderIfNeeded(in: webView)
        XCTAssertEqual(webView.evaluatedScripts.count, 1)

        coordinator.baseDir = URL(fileURLWithPath: "/tmp/second", isDirectory: true)
        coordinator.renderIfNeeded(in: webView)
        XCTAssertEqual(webView.evaluatedScripts.count, 2)
        coordinator.renderIfNeeded(in: webView)
        XCTAssertEqual(webView.evaluatedScripts.count, 2)

        coordinator.isDark = true
        coordinator.renderIfNeeded(in: webView)
        XCTAssertEqual(webView.evaluatedScripts.count, 3)
        coordinator.markdown = "# Changed"
        coordinator.renderIfNeeded(in: webView)
        XCTAssertEqual(webView.evaluatedScripts.count, 4)
    }

    func testRenderInvalidationDoesNotInjectIntoExternalPages() {
        let webView = RecordingWebView(reportedURL: URL(string: "https://example.test/")!)
        let coordinator = MarkdownWebView.Coordinator(markdown: "# Current", isDark: false)
        coordinator.hasRendered = true
        coordinator.markdown = "# Changed"
        coordinator.renderIfNeeded(in: webView)
        XCTAssertTrue(webView.evaluatedScripts.isEmpty)
    }

    func testReopeningUnchangedDocumentRetainsRenderedOutlineAndScrollPosition() async throws {
        let body = "# Title\n\n" + String(repeating: "Paragraph text.\n\n", count: 100) + "## Details"
        let model = ReaderModel()
        let zoomDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: zoomDirectory) }
        model.zoomStore = ZoomStore(directory: zoomDirectory)
        model.zoomStore?.setZoom(1.6, for: ContentHash.sha256Hex(body))
        model.openText(body, named: "note.md")
        let coordinator = MarkdownWebView.Coordinator(markdown: model.markdown, isDark: model.isDark)
        let loaded = expectation(description: "Outline received from actual renderer")
        var receivedInitialOutline = false
        coordinator.onOutline = { items in
            model.outline = items
            if items.count == 2 && !receivedInitialOutline {
                receivedInitialOutline = true
                loaded.fulfill()
            }
        }
        coordinator.onActiveHeading = { model.activeHeadingIndex = $0 }
        let configuration = WKWebViewConfiguration()
        configuration.userContentController.add(coordinator, name: "mdreaderNative")
        configuration.userContentController.addUserScript(WKUserScript(
            source: MarkdownWebView.Coordinator.bridgeBootstrapScript(),
            injectionTime: .atDocumentStart, forMainFrameOnly: true
        ))
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 500), configuration: configuration)
        view.pageZoom = model.zoom
        view.navigationDelegate = coordinator
        let resources = try XCTUnwrap(Bundle.main.resourceURL).appendingPathComponent("shared/render")
        view.loadFileURL(resources.appendingPathComponent("index.html"), allowingReadAccessTo: resources)
        await fulfillment(of: [loaded], timeout: 10)
        let before = try await view.callAsyncJavaScript("""
            window.__outlineFirst = document.getElementById('content').firstElementChild;
            window.scrollTo(0, 700);
            await new Promise(resolve => setTimeout(resolve, 100));
            return window.scrollY;
            """, arguments: [:], in: nil, contentWorld: .page)
        let scroll = try XCTUnwrap(before as? Double)
        XCTAssertGreaterThan(scroll, 0)
        let outline = model.outline
        let activeHeading = try XCTUnwrap(model.activeHeadingIndex)

        model.openText(body, named: "copy.md")
        coordinator.markdown = model.markdown
        coordinator.isDark = model.isDark
        coordinator.renderIfNeeded(in: view)

        XCTAssertEqual(model.outline, outline)
        XCTAssertEqual(model.activeHeadingIndex, activeHeading)
        XCTAssertEqual(model.zoom, 1.6)
        XCTAssertEqual(view.pageZoom, 1.6)
        let after = try await view.evaluateJavaScript("window.scrollY")
        XCTAssertEqual(try XCTUnwrap(after as? Double), scroll, accuracy: 1)
        let unchangedDOM = try await view.evaluateJavaScript(
            "window.__outlineFirst === document.getElementById('content').firstElementChild"
        )
        XCTAssertEqual(unchangedDOM as? Bool, true)

        let changed = expectation(description: "Changed document reports a new outline")
        coordinator.onOutline = { items in
            model.outline = items
            if items.map(\.text) == ["Replacement"] { changed.fulfill() }
        }
        model.openText("# Replacement", named: "changed.md")
        XCTAssertTrue(model.outline.isEmpty)
        coordinator.markdown = model.markdown
        coordinator.renderIfNeeded(in: view)
        await fulfillment(of: [changed], timeout: 10)
        XCTAssertEqual(model.outline.map(\.text), ["Replacement"])
    }

    func testDistinctRequestsForSameHeadingAreDispatchedEveryTime() {
        let rendererURL = MarkdownWebView.Coordinator.rendererURL
        let webView = RecordingWebView(reportedURL: rendererURL)
        let coordinator = MarkdownWebView.Coordinator(markdown: "# Current", isDark: false)
        let first = OutlineNavigationRequest(id: 1, headingIndex: 9)
        let repeatedClick = OutlineNavigationRequest(id: 2, headingIndex: 9)

        coordinator.handleScrollRequest(nil, in: webView)
        coordinator.handleScrollRequest(first, in: webView)
        coordinator.handleScrollRequest(first, in: webView)
        coordinator.handleScrollRequest(repeatedClick, in: webView)

        XCTAssertEqual(
            webView.evaluatedScripts,
            [
                "window.MDreader && window.MDreader.scrollToHeading(9)",
                "window.MDreader && window.MDreader.scrollToHeading(9)",
            ]
        )
    }

    func testLocalLinkScriptInterceptsRawLocalHrefOnlyOnRendererPage() {
        let script = MarkdownWebView.localLinkScript()

        XCTAssertTrue(script.contains("pathname.endsWith('/render/index.html')"))
        XCTAssertTrue(script.contains("anchor.getAttribute('href')"))
        XCTAssertTrue(script.contains("href.charAt(0) === '#'"))
        XCTAssertTrue(script.contains("!/^file:/i.test(href)"))
        XCTAssertTrue(script.contains("e.preventDefault()"))
        XCTAssertTrue(script.contains("mdreaderLocalLink.postMessage(href)"))
    }

    func testResolvesLocalLinksAgainstMarkdownDirectory() {
        let baseDir = URL(fileURLWithPath: "/example/guide/docs", isDirectory: true)

        XCTAssertEqual(
            MarkdownWebView.resolveLocalLink(
                "chapter.md",
                baseDir: baseDir
            )?.path,
            "/example/guide/docs/chapter.md"
        )
        XCTAssertEqual(
            MarkdownWebView.resolveLocalLink(
                "../examples/src/hello.c",
                baseDir: baseDir
            )?.path,
            "/example/guide/examples/src/hello.c"
        )
        XCTAssertEqual(
            MarkdownWebView.resolveLocalLink("file%20with%20spaces.md", baseDir: baseDir)?.path,
            "/example/guide/docs/file with spaces.md"
        )
        XCTAssertEqual(
            MarkdownWebView.resolveLocalLink(
                "overview.md#2-%E6%9E%B6%E6%9E%84%E5%9B%BE",
                baseDir: baseDir
            )?.absoluteString,
            "file:///example/guide/docs/overview.md"
        )
    }

    func testRemoteAndFragmentLinksRemainWebViewNavigation() {
        let baseDir = URL(fileURLWithPath: "/tmp", isDirectory: true)

        XCTAssertNil(MarkdownWebView.resolveLocalLink("#details", baseDir: baseDir))
        XCTAssertNil(MarkdownWebView.resolveLocalLink("https://example.com/doc", baseDir: baseDir))
        XCTAssertNil(MarkdownWebView.resolveLocalLink("mailto:reader@example.com", baseDir: baseDir))
        XCTAssertNil(MarkdownWebView.resolveLocalLink("//example.com/doc", baseDir: baseDir))
    }

    func testOnlyBundledRendererIsTrustedIncludingAfterFragmentNavigation() throws {
        let renderer = MarkdownWebView.Coordinator.rendererURL
        let fragment = try XCTUnwrap(URL(string: "#chapter", relativeTo: renderer)?.absoluteURL)
        XCTAssertTrue(MarkdownWebView.Coordinator.isRendererURL(renderer))
        XCTAssertTrue(MarkdownWebView.Coordinator.isRendererURL(fragment))
        for url in [
            nil, URL(string: "https://example.test/shared/render/index.html"),
            URL(fileURLWithPath: "/example/shared/render/index.html"),
            URL(string: renderer.absoluteString + "?other"),
            URL(string: "file://example.test" + renderer.path)
        ] {
            XCTAssertFalse(MarkdownWebView.Coordinator.isRendererURL(url))
        }
    }

    func testLocalLinkRequiresMatchingWebViewAndCurrentRendererMainFrame() {
        let renderer = MarkdownWebView.Coordinator.rendererURL
        let view = RecordingWebView(reportedURL: renderer)
        let other = RecordingWebView(reportedURL: renderer)
        let external = RecordingWebView(reportedURL: URL(string: "https://example.test/")!)
        let coordinator = MarkdownWebView.Coordinator(markdown: "# Current", isDark: false)
        coordinator.baseDir = URL(fileURLWithPath: "/example/guide/docs", isDirectory: true)
        var opened: [String] = []
        coordinator.onOpenLocalURL = { opened.append($0.path) }
        coordinator.webView = view
        coordinator.handleLocalLink("chapter.md", from: view, frameURL: renderer, isMainFrame: false)
        coordinator.handleLocalLink("chapter.md", from: view, frameURL: external.url, isMainFrame: true)
        coordinator.handleLocalLink("chapter.md", from: view, frameURL: nil, isMainFrame: true)
        coordinator.handleLocalLink("chapter.md", from: other, frameURL: renderer, isMainFrame: true)
        coordinator.webView = external
        coordinator.handleLocalLink("chapter.md", from: external, frameURL: renderer, isMainFrame: true)
        XCTAssertTrue(opened.isEmpty)

        coordinator.webView = view
        coordinator.handleLocalLink("chapter.md", from: view, frameURL: renderer, isMainFrame: true)
        XCTAssertEqual(opened, ["/example/guide/docs/chapter.md"])
    }

    func testLocalLinkBridgeIsIsolatedFromPageScriptsAndSyntheticClicks() async throws {
        let coordinator = MarkdownWebView.Coordinator(
            markdown: "# Guide\n\n[Next](chapter.md)", isDark: false
        )
        coordinator.baseDir = URL(fileURLWithPath: "/example/docs", isDirectory: true)
        let configuration = WKWebViewConfiguration()
        let controller = configuration.userContentController
        controller.add(coordinator, name: "mdreaderNative")
        controller.addUserScript(WKUserScript(
            source: MarkdownWebView.Coordinator.bridgeBootstrapScript(),
            injectionTime: .atDocumentStart, forMainFrameOnly: true
        ))
        coordinator.installLocalLinkHandler(in: controller)
        let view = WKWebView(frame: .zero, configuration: configuration)
        coordinator.webView = view
        view.navigationDelegate = coordinator
        let rendered = expectation(description: "Rendered document with a local link")
        coordinator.onOutline = { if $0.first?.text == "Guide" { rendered.fulfill() } }
        MarkdownWebView.Coordinator.loadRenderer(in: view)
        await fulfillment(of: [rendered], timeout: 10)

        let forwarded = expectation(description: "Isolated handler receives the link")
        var opened: [String] = []
        coordinator.onOpenLocalURL = { url in
            opened.append(url.path)
            if url.lastPathComponent == "allowed.md" { forwarded.fulfill() }
        }
        let hidden = try await view.callAsyncJavaScript("""
            history.replaceState(null, '', '#guide');
            document.querySelector('#content a').click();
            window.webkit.messageHandlers.mdreaderNative.postMessage({
              event: 'openLocalLink', href: 'ignored.md'
            });
            return !window.webkit.messageHandlers.mdreaderLocalLink;
            """, arguments: [:], in: nil, contentWorld: .page)
        XCTAssertEqual(hidden as? Bool, true)
        _ = try await view.callAsyncJavaScript("""
            window.webkit.messageHandlers.mdreaderLocalLink.postMessage('allowed.md');
            """, arguments: [:], in: nil, contentWorld: .defaultClient)
        await fulfillment(of: [forwarded], timeout: 5)
        XCTAssertEqual(opened, ["/example/docs/allowed.md"])
    }

    func testRendererReloadRefreshesSourceBeforeResolvingNewSVGReference() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let svg = "<svg data-version=\"fresh\"><circle r=\"5\"/></svg>"
        try svg.write(
            to: dir.appendingPathComponent("diagram.svg"),
            atomically: true,
            encoding: .utf8
        )
        let rendererURL = MarkdownWebView.Coordinator.rendererURL
        let webView = RecordingWebView(reportedURL: rendererURL)
        let coordinator = MarkdownWebView.Coordinator(markdown: "```\nASCII\n```", isDark: false)
        coordinator.baseDir = dir
        var reloadCount = 0
        coordinator.onRendererReload = {
            reloadCount += 1
            return "![Diagram](diagram.svg)"
        }

        coordinator.webView(webView, didFinish: nil)
        XCTAssertEqual(reloadCount, 0)

        coordinator.webView(webView, didFinish: nil)

        XCTAssertEqual(reloadCount, 1)
        let payload = try payload(from: XCTUnwrap(webView.evaluatedScripts.last))
        XCTAssertTrue(try markdownPayload(from: XCTUnwrap(webView.evaluatedScripts.last)).contains(
            "\(LocalImageSchemeHandler.scheme)://asset/"
        ))
        XCTAssertEqual(coordinator.imageSchemeHandler.assetCount, 1)
        XCTAssertEqual(
            try imageAsset(
                from: XCTUnwrap(payload["md"] as? String),
                handler: coordinator.imageSchemeHandler
            ).data,
            Data(svg.utf8)
        )
        XCTAssertEqual(payload["svgs"] as? [String], [])
    }

    func testRendererReloadReReadsLocalSVGWhenMarkdownIsUnchanged() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let svgURL = dir.appendingPathComponent("diagram.svg")
        let oldSVG = "<svg data-version=\"old\"></svg>"
        let newSVG = "<svg data-version=\"new\"></svg>"
        try oldSVG.write(to: svgURL, atomically: true, encoding: .utf8)
        let rendererURL = MarkdownWebView.Coordinator.rendererURL
        let webView = RecordingWebView(reportedURL: rendererURL)
        let markdown = "![Diagram](diagram.svg)"
        let coordinator = MarkdownWebView.Coordinator(markdown: markdown, isDark: false)
        coordinator.baseDir = dir
        coordinator.onRendererReload = { markdown }

        coordinator.webView(webView, didFinish: nil)
        XCTAssertTrue(try markdownPayload(from: XCTUnwrap(webView.evaluatedScripts.last)).contains(
            "\(LocalImageSchemeHandler.scheme)://asset/"
        ))
        XCTAssertEqual(
            try imageAsset(
                from: markdownPayload(from: XCTUnwrap(webView.evaluatedScripts.last)),
                handler: coordinator.imageSchemeHandler
            ).data,
            Data(oldSVG.utf8)
        )

        try newSVG.write(to: svgURL, atomically: true, encoding: .utf8)
        coordinator.webView(webView, didFinish: nil)

        XCTAssertEqual(
            try imageAsset(
                from: markdownPayload(from: XCTUnwrap(webView.evaluatedScripts.last)),
                handler: coordinator.imageSchemeHandler
            ).data,
            Data(newSVG.utf8)
        )
    }

    func testResolvesMarkdownAndHTMLImagesRelativeToMarkdownDirectory() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let markdownDir = root.appendingPathComponent("docs")
        let assetDir = root.appendingPathComponent("assets/figures")
        try FileManager.default.createDirectory(at: markdownDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: assetDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let svg = "<svg xmlns=\"http://www.w3.org/2000/svg\"><rect width=\"20\"/></svg>"
        let relativePath = "../assets/figures/01-sample-diagram.svg"
        try svg.write(
            to: assetDir.appendingPathComponent("01-sample-diagram.svg"),
            atomically: true,
            encoding: .utf8
        )
        let markdown = """
        ![Markdown diagram](\(relativePath) "Diagram title")
        <img src="\(relativePath)" alt="Sample diagram">
        """

        let prepared = MarkdownWebView.prepareImages(markdown, baseDir: markdownDir)
        let (token, asset) = try XCTUnwrap(prepared.assets.first)
        let assetURL = "\(LocalImageSchemeHandler.scheme)://asset/\(token)"

        XCTAssertEqual(prepared.assets.count, 1)
        XCTAssertEqual(asset, LocalImageAsset(data: Data(svg.utf8), mimeType: "image/svg+xml"))
        XCTAssertEqual(prepared.markdown.components(separatedBy: assetURL).count - 1, 2)
        XCTAssertTrue(prepared.markdown.contains(
            "![Markdown diagram](\(assetURL) \"Diagram title\")"
        ))
        XCTAssertTrue(prepared.markdown.contains(
            "<img src=\"\(assetURL)\" alt=\"Sample diagram\">"
        ))
        XCTAssertFalse(prepared.markdown.contains(relativePath))
    }

    func testResolvesSingleQuotedAndUnquotedHTMLImageSources() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let bytes = Data([0x89, 0x50, 0x4e, 0x47])
        try bytes.write(to: dir.appendingPathComponent("diagram.png"))
        let markdown = """
        <IMG alt='one' SRC='diagram.png'>
        <img src=diagram.png alt="two">
        """

        let prepared = MarkdownWebView.prepareImages(markdown, baseDir: dir)
        let token = try XCTUnwrap(prepared.assets.first?.key)
        let assetURL = "\(LocalImageSchemeHandler.scheme)://asset/\(token)"

        XCTAssertEqual(prepared.assets.count, 1)
        XCTAssertEqual(prepared.assets[token]?.data, bytes)
        XCTAssertEqual(prepared.markdown.components(separatedBy: assetURL).count - 1, 2)
        XCTAssertTrue(prepared.markdown.contains("alt='one'"))
        XCTAssertTrue(prepared.markdown.contains("alt=\"two\""))
    }

    func testDoesNotResolveImageSyntaxInsideFencedCode() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let svg = "<svg><circle/></svg>"
        try svg.write(
            to: dir.appendingPathComponent("diagram.svg"),
            atomically: true,
            encoding: .utf8
        )
        let markdown = """
        ```markdown
        ![Example](diagram.svg)
        <img src="diagram.svg">
        ```
        <img src="diagram.svg" alt="rendered">
        """

        let prepared = MarkdownWebView.prepareImages(markdown, baseDir: dir)
        let token = try XCTUnwrap(prepared.assets.first?.key)
        let assetURL = "\(LocalImageSchemeHandler.scheme)://asset/\(token)"

        XCTAssertTrue(prepared.markdown.contains("![Example](diagram.svg)"))
        XCTAssertTrue(prepared.markdown.contains("<img src=\"diagram.svg\">"))
        XCTAssertEqual(prepared.markdown.components(separatedBy: assetURL).count - 1, 1)
    }

    func testPreservesRemoteDataAndUnreadableImageSources() {
        let markdown = """
        ![Remote](https://example.com/diagram.svg)
        <img src="data:image/svg+xml;base64,PHN2Zy8+">
        <img src="missing.svg">
        """

        let prepared = MarkdownWebView.prepareImages(
            markdown,
            baseDir: URL(fileURLWithPath: "/tmp")
        )
        XCTAssertEqual(prepared.markdown, markdown)
        XCTAssertTrue(prepared.assets.isEmpty)
    }

    func testLargeLocalImagesStayOutOfRendererJavaScript() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        var lines: [String] = ["# Large image document"]
        for index in 0..<13 {
            let name = "image-\(index).png"
            try Data(repeating: UInt8(index), count: 1_500_000)
                .write(to: dir.appendingPathComponent(name))
            lines.append("![Image \(index)](\(name))")
        }
        let rendererURL = MarkdownWebView.Coordinator.rendererURL
        let webView = RecordingWebView(reportedURL: rendererURL)
        let coordinator = MarkdownWebView.Coordinator(
            markdown: lines.joined(separator: "\n"),
            isDark: false
        )
        coordinator.baseDir = dir

        coordinator.renderCurrentDocument(in: webView)

        let script = try XCTUnwrap(webView.evaluatedScripts.last)
        XCTAssertLessThan(script.utf8.count, 100_000)
        XCTAssertFalse(script.contains("data:image"))
        XCTAssertEqual(coordinator.imageSchemeHandler.assetCount, 13)
        let payload = try markdownPayload(from: script)
        XCTAssertEqual(
            payload.components(separatedBy: "\(LocalImageSchemeHandler.scheme)://asset/").count - 1,
            13
        )
    }

    func testImageSchemeHandlerServesOnlyRegisteredToken() throws {
        let handler = LocalImageSchemeHandler()
        let bytes = Data([0x89, 0x50, 0x4e, 0x47])
        handler.replaceAssets([
            "known": LocalImageAsset(data: bytes, mimeType: "image/png")
        ])
        let webView = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        let known = RecordingSchemeTask(
            url: try XCTUnwrap(URL(string: "\(LocalImageSchemeHandler.scheme)://asset/known"))
        )
        let unknown = RecordingSchemeTask(
            url: try XCTUnwrap(URL(string: "\(LocalImageSchemeHandler.scheme)://asset/unknown"))
        )

        handler.webView(webView, start: known)
        handler.webView(webView, start: unknown)

        XCTAssertEqual(known.response?.mimeType, "image/png")
        XCTAssertEqual(known.response?.expectedContentLength, Int64(bytes.count))
        XCTAssertEqual(known.data, bytes)
        XCTAssertTrue(known.finished)
        XCTAssertNil(known.error)
        XCTAssertFalse(unknown.finished)
        XCTAssertNotNil(unknown.error)
    }

    func testBridgeBootstrapDoesNotFreezeInitialMarkdown() {
        let script = MarkdownWebView.Coordinator.bridgeBootstrapScript()

        XCTAssertTrue(script.contains("window.__mdrPayload = {md:\"\",dark:false,svgs:[]};"))
        XCTAssertFalse(script.contains(ReaderModel.sampleMarkdown))
    }

    func testExternalNavigationDoesNotInjectMarkdown() {
        let webView = RecordingWebView(reportedURL: URL(string: "https://example.com")!)
        let coordinator = MarkdownWebView.Coordinator(markdown: "# Private document", isDark: false)

        coordinator.webView(webView, didFinish: nil)

        XCTAssertTrue(webView.evaluatedScripts.isEmpty)
    }

    func testPDFOutlineSnapshotScriptCapturesRenderedHeadingPositions() {
        let script = MarkdownWebView.pdfOutlineSnapshotScript()

        XCTAssertTrue(script.contains("querySelectorAll('h1,h2,h3,h4,h5,h6')"))
        XCTAssertTrue(script.contains("el.textContent"))
        XCTAssertTrue(script.contains("el.getBoundingClientRect().top"))
        XCTAssertTrue(script.contains("documentHeight: height"))
        XCTAssertTrue(script.contains("JSON.stringify"))
    }

    private func markdownPayload(from script: String) throws -> String {
        try XCTUnwrap(payload(from: script)["md"] as? String)
    }

    private func payload(from script: String) throws -> [String: Any] {
        let prefix = "window.__mdrPayload = "
        let suffix = "; if (window.MDreader)"
        let start = try XCTUnwrap(script.range(of: prefix)?.upperBound)
        let end = try XCTUnwrap(script.range(of: suffix, range: start..<script.endIndex)?.lowerBound)
        let data = Data(script[start..<end].utf8)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func imageAsset(
        from markdown: String,
        handler: LocalImageSchemeHandler
    ) throws -> LocalImageAsset {
        let prefix = "\(LocalImageSchemeHandler.scheme)://asset/"
        let start = try XCTUnwrap(markdown.range(of: prefix)?.lowerBound)
        let remainder = markdown[start...]
        let end = remainder.firstIndex(where: {
            $0 == ")" || $0 == "\"" || $0 == "'" || $0.isWhitespace
        }) ?? markdown.endIndex
        let url = try XCTUnwrap(URL(string: String(markdown[start..<end])))
        return try XCTUnwrap(handler.asset(for: url))
    }

}
