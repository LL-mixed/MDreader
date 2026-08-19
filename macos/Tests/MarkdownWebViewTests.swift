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
        let prefix = "window.__mdrPayload = "
        let suffix = "; if (window.MDreader)"
        let start = try XCTUnwrap(script.range(of: prefix)?.upperBound)
        let end = try XCTUnwrap(script.range(of: suffix, range: start..<script.endIndex)?.lowerBound)
        let data = Data(script[start..<end].utf8)
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        return try XCTUnwrap(payload["md"] as? String)
    }
}
