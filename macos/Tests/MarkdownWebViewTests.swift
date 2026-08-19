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
            completionHandler: ((Any?, Error?) -> Void)? = nil
        ) {
            evaluatedScripts.append(javaScriptString)
            completionHandler?(nil, nil)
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
        XCTAssertEqual(payload["svgs"] as? [String], [svg])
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
        XCTAssertEqual(
            try payload(from: XCTUnwrap(webView.evaluatedScripts.last))["svgs"] as? [String],
            [oldSVG]
        )

        try newSVG.write(to: svgURL, atomically: true, encoding: .utf8)
        coordinator.webView(webView, didFinish: nil)

        XCTAssertEqual(
            try payload(from: XCTUnwrap(webView.evaluatedScripts.last))["svgs"] as? [String],
            [newSVG]
        )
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
}
