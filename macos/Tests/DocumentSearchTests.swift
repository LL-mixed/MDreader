import XCTest
import WebKit
@testable import MDreader

@MainActor
final class DocumentSearchTests: XCTestCase {
    private final class RecordingWindow: NSWindow {
        var activations = 0
        var onActivate: (() -> Void)?
        override func makeKeyAndOrderFront(_ sender: Any?) {
            activations += 1
            onActivate?()
        }
    }

    private final class Navigation: NSObject, WKNavigationDelegate {
        let ready: XCTestExpectation
        init(_ ready: XCTestExpectation) { self.ready = ready }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            ready.fulfill()
        }
    }

    private func page(_ html: String) async throws -> WKWebView {
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 500))
        let ready = expectation(description: "HTML loaded")
        let navigation = Navigation(ready)
        view.navigationDelegate = navigation
        view.loadHTMLString("<html><body><main id='content'>\(html)</main></body></html>", baseURL: nil)
        await fulfillment(of: [ready], timeout: 10)
        XCTAssertFalse(MarkdownWebView.findScript().isEmpty)
        _ = try await view.evaluateJavaScript(MarkdownWebView.findScript())
        withExtendedLifetime(navigation) {}
        return view
    }

    private func find(_ query: String, in view: WKWebView, direction: Int = 0) async throws -> [String: Any] {
        let data = try JSONSerialization.data(withJSONObject: [query])
        let argument = try XCTUnwrap(String(data: data, encoding: .utf8))
        let value = try await view.evaluateJavaScript(
            "window.MDreaderFind.search(\(argument)[0], 'test', \(direction))"
        )
        return try XCTUnwrap(value as? [String: Any])
    }

    func testRenderedTextMatchesAcrossFormattingWithoutChangingDocument() async throws {
        let view = try await page("<p>Hello <strong>World</strong>，中文关键词</p><pre><code>Hello World</code></pre>")
        let before = try await view.evaluateJavaScript("document.getElementById('content').innerHTML") as? String
        let result = try await find("hello world", in: view)
        XCTAssertEqual(result["count"] as? Int, 2)
        XCTAssertEqual(result["current"] as? Int, 1)
        let chinese = try await find("中文关键词", in: view)
        XCTAssertEqual(chinese["count"] as? Int, 1)
        let after = try await view.evaluateJavaScript("document.getElementById('content').innerHTML") as? String
        XCTAssertEqual(before, after)
    }

    func testLiteralQueryVisibilityAndBlockBoundaries() async throws {
        let view = try await page("""
        <p>a+b [x] 😀</p><p style="display:none">a+b</p>
        <p>first</p><p>second</p><table><tr><td>first</td><td>second</td></tr></table>
        <p><span class="katex-mathml">a+b</span></p>
        """)
        let literal = try await find("a+b", in: view)
        XCTAssertEqual(literal["count"] as? Int, 1)
        let punctuation = try await find("[x] 😀", in: view)
        XCTAssertEqual(punctuation["count"] as? Int, 1)
        let boundary = try await find("firstsecond", in: view)
        XCTAssertEqual(boundary["count"] as? Int, 0)
    }

    func testNavigationWrapsAndEmptyQueryClearsHighlights() async throws {
        let view = try await page("<p>match match match</p>")
        _ = try await find("match", in: view)
        let previous = try await find("match", in: view, direction: -1)
        XCTAssertEqual(previous["current"] as? Int, 3)
        let next = try await find("match", in: view, direction: 1)
        XCTAssertEqual(next["current"] as? Int, 1)
        let second = try await find("match", in: view, direction: 1)
        XCTAssertEqual(second["current"] as? Int, 2)
        let empty = try await find("", in: view)
        XCTAssertEqual(empty["count"] as? Int, 0)
        let boxes = try await view.evaluateJavaScript("document.getElementById('mdreader-find-highlights').childElementCount")
        XCTAssertEqual(boxes as? Int, 0)
    }

    func testRendererChangesRefreshResultsAndPDFSuspensionKeepsSearch() async throws {
        let view = try await page("<p>needle</p>")
        _ = try await find("needle", in: view)
        let refreshed = try await view.callAsyncJavaScript("""
            document.getElementById('content').innerHTML = '<p>needle needle</p>';
            await new Promise(resolve => setTimeout(resolve, 150));
            return window.MDreaderFind.snapshot();
            """, arguments: [:], in: nil, contentWorld: .page)
        XCTAssertEqual((refreshed as? [String: Any])?["count"] as? Int, 2)
        let hidden = try await view.evaluateJavaScript("""
            window.MDreaderFind.suspend(true);
            document.getElementById('mdreader-find-highlights').childElementCount;
            """)
        XCTAssertEqual(hidden as? Int, 0)
        _ = try await view.evaluateJavaScript("window.MDreaderFind.suspend(false)")
        let result = try await find("needle", in: view, direction: 1)
        XCTAssertEqual(result["count"] as? Int, 2)
        XCTAssertEqual(result["current"] as? Int, 2)
    }

    func testStateIgnoresStaleResultsAndRetainsQueryWhenClosed() {
        let search = DocumentSearch()
        search.show()
        search.query = "old"
        let stale = search.request.id.uuidString
        search.query = "new"
        search.receive(id: stale, count: 100, current: 1)
        XCTAssertEqual(search.count, 0)
        XCTAssertTrue(search.isSearching)
        search.receive(id: search.request.id.uuidString, count: 3, current: 1)
        XCTAssertEqual(search.status, "1 / 3")
        search.close()
        XCTAssertEqual(search.request.query, "")
        XCTAssertEqual(search.query, "new")
        search.show()
        XCTAssertEqual(search.request.query, "new")
    }

    func testSearchStateIsIndependentBetweenTabs() {
        let first = DocumentSearch(), second = DocumentSearch()
        first.show()
        first.query = "first"
        second.show()
        second.query = "second"
        first.close()
        XCTAssertTrue(second.isPresented)
        XCTAssertEqual(second.request.query, "second")
    }

    func testLaunchSearchIsConsumedByOnlyOneRestoredWindow() {
        let command = DocumentOpenCommand(action: .find("needle"), fileURL: URL(fileURLWithPath: "/tmp/doc.md"))
        let launch = DocumentLaunch(command)
        XCTAssertEqual(launch.claim(), command)
        XCTAssertNil(launch.claim())
    }

    func testCLITargetIsActivatedOnceAfterSystemWindowRestoration() async {
        let launch = DocumentLaunch(nil)
        let window = RecordingWindow()
        let activated = expectation(description: "CLI search window activated")
        window.onActivate = { activated.fulfill() }
        launch.attach(to: window)
        XCTAssertEqual(window.activations, 0)
        NotificationCenter.default.post(name: NSApplication.didFinishRestoringWindowsNotification, object: nil)
        await fulfillment(of: [activated], timeout: 2)
        XCTAssertEqual(window.activations, 1)
        launch.attach(to: window)
        NotificationCenter.default.post(name: NSApplication.didFinishRestoringWindowsNotification, object: nil)
        XCTAssertEqual(window.activations, 1)
    }

    func testCLIParsesReadableMarkdownAndRejectsInvalidArguments() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("报告 one.md")
        try "# 关键词".write(to: url, atomically: true, encoding: .utf8)
        let command = try DocumentOpenCommand.parse(
            arguments: ["--find", "关键词", "报告 one.md"], currentDirectory: directory.path
        )
        XCTAssertEqual(command?.action, .find("关键词"))
        XCTAssertEqual(command?.fileURL.path, url.path)
        XCTAssertThrowsError(try DocumentOpenCommand.parse(arguments: ["--find", "keyword"]))
        XCTAssertThrowsError(try DocumentOpenCommand.parse(arguments: ["--find", "", url.path]))
        XCTAssertThrowsError(try DocumentOpenCommand.parse(arguments: ["--find", "x", "/missing.md"]))
        XCTAssertNil(try DocumentOpenCommand.parse(arguments: ["--copy-path", url.path]))
        let edit = try DocumentOpenCommand.parse(
            arguments: ["--edit", "报告 one.md"], currentDirectory: directory.path
        )
        XCTAssertEqual(edit?.action, .edit)
        XCTAssertEqual(edit?.fileURL.path, url.path)
        XCTAssertThrowsError(try DocumentOpenCommand.parse(arguments: ["--edit"]))
        XCTAssertThrowsError(try DocumentOpenCommand.parse(arguments: ["--edit", "a.md", "b.md"]))
        XCTAssertThrowsError(try DocumentOpenCommand.parse(arguments: ["--edit", "/missing.md"]))
    }
}
