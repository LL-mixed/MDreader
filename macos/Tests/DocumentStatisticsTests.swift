import XCTest
import WebKit
import SwiftUI
@testable import MDreader

final class DocumentStatisticsTests: XCTestCase {
    func testSourceCountsUnicodeCharactersAndNormalizesNewlines() {
        let summary = MarkdownSourceStatistics(markdown: "中文 e\u{301} 👨‍👩‍👧‍👦\r\n\r\nlast\r")
        XCTAssertEqual(summary.characters, 13)
        XCTAssertEqual(summary.lines, 3)
        XCTAssertEqual(MarkdownSourceStatistics(markdown: "").characters, 0)
        XCTAssertEqual(MarkdownSourceStatistics(markdown: "").lines, 0)
        XCTAssertEqual(MarkdownSourceStatistics(markdown: "a\n").lines, 1)
        XCTAssertEqual(MarkdownSourceStatistics(markdown: "a\n\n").lines, 2)
        XCTAssertEqual(MarkdownSourceStatistics(markdown: "a\nb").lines, 2)
    }

    func testReadingEstimateCountsCJKAndOtherWordsSeparately() {
        let text = String(repeating: "中", count: 500) + " " +
            Array(repeating: "word", count: 200).joined(separator: " ")
        let estimate = ReadingEstimate(text: text)
        XCTAssertEqual(estimate.cjkCharacters, 500)
        XCTAssertEqual(estimate.words, 200)
        XCTAssertEqual(estimate.seconds, 120)
        XCTAssertEqual(estimate.minutes, 2)

        let mixed = ReadingEstimate(text: "中文 hello world，かな 한글 café don't 😀")
        XCTAssertEqual(mixed.cjkCharacters, 6)
        XCTAssertEqual(mixed.words, 4)
        XCTAssertEqual(mixed.minutes, 1)
        XCTAssertEqual(ReadingEstimate(text: " … 😀\n").seconds, 0)
    }

    func testPageCountUsesViewportAndRejectsInvalidGeometry() {
        XCTAssertEqual(DocumentLayoutStatistics.pageCount(documentHeight: 600, viewportHeight: 600), 1)
        XCTAssertEqual(DocumentLayoutStatistics.pageCount(documentHeight: 601, viewportHeight: 600), 2)
        XCTAssertEqual(DocumentLayoutStatistics.pageCount(documentHeight: 1500, viewportHeight: 500), 3)
        XCTAssertEqual(DocumentLayoutStatistics.pageCount(documentHeight: 0, viewportHeight: 500), 1)
        XCTAssertNil(DocumentLayoutStatistics.pageCount(documentHeight: .infinity, viewportHeight: 500))
        XCTAssertNil(DocumentLayoutStatistics.pageCount(documentHeight: 500, viewportHeight: 0))
        XCTAssertNil(DocumentLayoutStatistics.pageCount(documentHeight: -1, viewportHeight: 500))
    }

    func testDocumentChangesResetLayoutAndRejectDelayedReports() {
        let statistics = DocumentStatistics(markdown: "# First")
        let oldReport = report(statistics, text: "First")
        XCTAssertTrue(statistics.receive(oldReport))
        XCTAssertEqual(statistics.layout?.pages, 3)

        statistics.updateMarkdown("# Second\n\n正文")
        XCTAssertEqual(statistics.source.lines, 3)
        XCTAssertNil(statistics.layout)
        XCTAssertNil(statistics.reading)
        XCTAssertFalse(statistics.receive(oldReport))
        XCTAssertTrue(statistics.receive(report(statistics, text: "Second 正文")))
        XCTAssertEqual(statistics.reading?.cjkCharacters, 2)
        XCTAssertEqual(statistics.reading?.words, 1)

        let revision = statistics.revision
        statistics.updateMarkdown("# Second\n\n正文")
        XCTAssertEqual(statistics.revision, revision)
        XCTAssertNotNil(statistics.layout)
    }

    func testLayoutOnlyReportsPreserveReadingTimeAndTabsAreIndependent() {
        let first = DocumentStatistics(markdown: "# First")
        let second = DocumentStatistics(markdown: "# Second")
        XCTAssertTrue(first.receive(report(first, text: "word word")))
        var resized = report(first)
        resized["viewportHeight"] = 250.0
        XCTAssertTrue(first.receive(resized))
        XCTAssertEqual(first.layout?.pages, 6)
        XCTAssertEqual(first.reading?.words, 2)
        XCTAssertNil(second.layout)
        XCTAssertFalse(second.receive(resized))
    }

    func testReaderModelUpdatesStatisticsForDisplayedMarkdown() {
        let model = ReaderModel()
        model.openText("# Title\n\nbody", named: "test.md")
        XCTAssertEqual(model.statistics.source, MarkdownSourceStatistics(markdown: model.markdown))
        model.markdown = "edited\n"
        XCTAssertEqual(model.statistics.source.characters, 7)
        XCTAssertEqual(model.statistics.source.lines, 1)
        model.loadSample()
        XCTAssertEqual(model.statistics.source, MarkdownSourceStatistics(markdown: ReaderModel.sampleMarkdown))
    }

    func testStatisticsCommandParsesViewportZoomAndRejectsBadArguments() throws {
        let command = try XCTUnwrap(DocumentStatisticsCommand.parse(
            arguments: ["--stats", "报告 one.md", "--viewport", "900x500", "--zoom", "1.61"],
            currentDirectory: "/tmp"
        ))
        XCTAssertEqual(command.fileURL.path, "/tmp/报告 one.md")
        XCTAssertEqual(command.viewportWidth, 900)
        XCTAssertEqual(command.viewportHeight, 500)
        XCTAssertEqual(command.zoom, 1.61)
        let defaults = try XCTUnwrap(DocumentStatisticsCommand.parse(arguments: ["--stats", "test.md"]))
        XCTAssertEqual(defaults.viewportWidth, 800)
        XCTAssertEqual(defaults.viewportHeight, 600)
        XCTAssertEqual(defaults.zoom, 1)
        for arguments in [
            ["--stats"], ["--stats", ""], ["--stats", "test.txt"],
            ["--stats", "test.md", "--viewport", "0x500"],
            ["--stats", "test.md", "--zoom", "nan"],
            ["--stats", "test.md", "--zoom", "4"],
            ["--stats", "test.md", "--zoom"],
            ["--stats", "test.md", "--zoom", "1", "--zoom", "2"]
        ] {
            XCTAssertThrowsError(try DocumentStatisticsCommand.parse(arguments: arguments))
        }
        XCTAssertNil(try DocumentStatisticsCommand.parse(arguments: ["--find", "x", "test.md"]))
    }

    private func report(_ statistics: DocumentStatistics, text: String? = nil) -> [String: Any] {
        var report: [String: Any] = [
            "id": statistics.revision.uuidString,
            "documentHeight": 1500.0,
            "viewportHeight": 500.0,
            "pendingResources": 0
        ]
        report["text"] = text
        return report
    }
}

@MainActor
final class DocumentStatisticsViewTests: XCTestCase {
    func testStatisticsTextKeepsInsetsAtItsNaturalWidth() throws {
        try assertTextInsets(width: nil)
    }

    func testStatisticsTextKeepsInsetsInANarrowToolbar() throws {
        try assertTextInsets(width: 220)
    }

    private func assertTextInsets(width: CGFloat?) throws {
        let statistics = DocumentStatistics(markdown: String(repeating: "x\n", count: 22_438))
        statistics.receive([
            "id": statistics.revision.uuidString, "text": "正文",
            "documentHeight": 33_000.0, "viewportHeight": 600.0, "pendingResources": 0
        ])
        for scheme in [ColorScheme.light, .dark] {
            let renderer = ImageRenderer(content:
                DocumentStatisticsView(statistics: statistics)
                    .frame(width: width)
                    .fixedSize(horizontal: width == nil, vertical: true)
                    .environment(\.colorScheme, scheme)
            )
            renderer.scale = 2
            let image = try XCTUnwrap(renderer.cgImage)
            let bitmap = NSBitmapImageRep(cgImage: image)
            let occupied = (0..<bitmap.pixelsWide).filter { x in
                (0..<bitmap.pixelsHigh).contains { y in
                    (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.05
                }
            }
            let first = try XCTUnwrap(occupied.first)
            let last = try XCTUnwrap(occupied.last)
            XCTAssertGreaterThanOrEqual(first, 24, "Leading inset must be at least 12 points")
            XCTAssertGreaterThanOrEqual(bitmap.pixelsWide - last - 1, 24,
                                        "Trailing inset must be at least 12 points")
            if let width { XCTAssertEqual(bitmap.pixelsWide, Int(width * renderer.scale)) }
            let attachment = XCTAttachment(image: NSImage(cgImage: image, size: .zero))
            attachment.name = "Statistics-\(scheme)-\(width.map { String(Int($0)) } ?? "natural")"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }
}

@MainActor
final class DocumentStatisticsWebViewTests: XCTestCase {
    private final class Navigation: NSObject, WKNavigationDelegate {
        let loaded: XCTestExpectation
        init(_ loaded: XCTestExpectation) { self.loaded = loaded }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { loaded.fulfill() }
    }

    private final class Reports: NSObject, WKScriptMessageHandler {
        var values: [[String: Any]] = []
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            if let value = message.body as? [String: Any] { values.append(value) }
        }
    }

    private func page(_ html: String) async throws -> (WKWebView, Reports) {
        let configuration = WKWebViewConfiguration()
        let reports = Reports()
        configuration.userContentController.add(reports, name: "mdreaderNative")
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 500), configuration: configuration)
        let loaded = expectation(description: "Statistics page loaded")
        let navigation = Navigation(loaded)
        view.navigationDelegate = navigation
        view.loadHTMLString("<html><body><main id='content'>\(html)</main></body></html>", baseURL: nil)
        await fulfillment(of: [loaded], timeout: 10)
        _ = try await view.evaluateJavaScript(DocumentStatisticsScript.source)
        _ = try await view.evaluateJavaScript("window.MDreaderStatistics.start('test')")
        try await settle(view)
        withExtendedLifetime(navigation) {}
        return (view, reports)
    }

    private func settle(_ view: WKWebView) async throws {
        _ = try await view.callAsyncJavaScript(
            "await new Promise(resolve => setTimeout(resolve, 300)); return true;",
            arguments: [:], in: nil, contentWorld: .page
        )
    }

    func testMeasuresVisibleTextWithoutHiddenMathOrLinkTargets() async throws {
        let (view, reports) = try await page("""
        <p>Hello <strong>world</strong> 中文 <a href='https://example.test/secret'>label</a></p>
        <p style='display:none'>invisible</p><div hidden><span>also invisible</span></div>
        <script>var hiddenCode = 'secret';</script>
        <span class='katex-mathml'>duplicate math</span>
        <pre><code>code visible</code></pre>
        <svg><defs><text>hidden definition</text></defs><text>diagram text</text></svg>
        """)
        let value = try await view.evaluateJavaScript(
            "window.MDreaderStatistics.snapshot()"
        )
        let snapshot = try XCTUnwrap(value as? [String: Any])
        let text = try XCTUnwrap(snapshot["text"] as? String)
        XCTAssertTrue(text.contains("Hello world 中文 label"))
        XCTAssertTrue(text.contains("code visible"))
        XCTAssertTrue(text.contains("diagram text"))
        for hidden in ["invisible", "secret", "duplicate math", "hidden definition", "example.test"] {
            XCTAssertFalse(text.contains(hidden))
        }
        XCTAssertEqual(reports.values.last?["id"] as? String, "test")
        XCTAssertEqual(snapshot["viewportHeight"] as? Double, 500)
    }

    func testAsynchronousLayoutResizeAndZoomRefreshPagesWithoutRecountingText() async throws {
        let (view, reports) = try await page("<p>word</p><div id='diagram' style='height:1000px'></div>")
        let initial = try XCTUnwrap(reports.values.last)
        let initialHeight = try XCTUnwrap(initial["documentHeight"] as? Double)
        _ = try await view.evaluateJavaScript("document.getElementById('diagram').style.height = '2000px'")
        try await settle(view)
        let grown = try XCTUnwrap(reports.values.last)
        XCTAssertGreaterThan(try XCTUnwrap(grown["documentHeight"] as? Double), initialHeight)

        view.setFrameSize(CGSize(width: 800, height: 250))
        try await settle(view)
        let resized = try XCTUnwrap(reports.values.last)
        XCTAssertEqual(resized["viewportHeight"] as? Double, 250)
        XCTAssertNil(resized["text"])

        view.pageZoom = 2
        try await settle(view)
        let zoomed = try XCTUnwrap(reports.values.last)
        XCTAssertEqual(try XCTUnwrap(zoomed["viewportHeight"] as? Double), 125, accuracy: 1)
        XCTAssertNil(zoomed["text"])

        let count = reports.values.count
        _ = try await view.evaluateJavaScript("window.scrollTo(0, 500)")
        try await settle(view)
        XCTAssertEqual(reports.values.count, count)
    }

    func testCoordinatorIgnoresExternalPageStatistics() {
        let statistics = DocumentStatistics(markdown: "# Source")
        let coordinator = MarkdownWebView.Coordinator(markdown: "# Source", isDark: false)
        coordinator.statistics = statistics
        let report: [String: Any] = [
            "id": statistics.revision.uuidString, "text": "Source",
            "documentHeight": 1000.0, "viewportHeight": 500.0, "pendingResources": 0
        ]
        coordinator.receiveStatistics(report, from: URL(string: "https://example.test/render/index.html"))
        XCTAssertNil(statistics.layout)
        coordinator.receiveStatistics(report, from: MarkdownWebView.Coordinator.rendererURL)
        XCTAssertEqual(statistics.layout?.pages, 2)
    }
}
