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

    func testRendererReloadReinjectsLatestMarkdownEveryTime() throws {
        let rendererURL = URL(fileURLWithPath: "/tmp/shared/render/index.html")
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
        let rendererURL = URL(fileURLWithPath: "/tmp/shared/render/index.html")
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
        let rendererURL = URL(fileURLWithPath: "/tmp/shared/render/index.html")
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
        let rendererURL = URL(fileURLWithPath: "/tmp/shared/render/index.html")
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
