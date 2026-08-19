import AppKit
import XCTest
@testable import MDreader

@MainActor
final class WindowTabberTests: XCTestCase {
    override func setUp() {
        super.setUp()
        WindowTabber.resetForTesting()
    }

    override func tearDown() {
        WindowTabber.resetForTesting()
        super.tearDown()
    }

    func testRegisterDoesNotMutateTransientPanel() {
        let document = makeDocumentWindow()
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 100, height: 50),
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        let originalMode = panel.tabbingMode
        let originalIdentifier = panel.tabbingIdentifier

        WindowTabber.register(window: document, documentID: UUID())
        WindowTabber.register(window: panel, documentID: UUID())

        XCTAssertEqual(WindowTabber.registeredWindowCountForTesting, 1)
        XCTAssertEqual(panel.tabbingMode, originalMode)
        XCTAssertEqual(panel.tabbingIdentifier, originalIdentifier)
    }

    func testOpenMergesExactRegisteredDocumentWindow() {
        let source = makeDocumentWindow()
        let target = makeDocumentWindow()
        let documentID = UUID()
        WindowTabber.register(window: source, documentID: UUID())

        WindowTabber.openDocAsTab(id: documentID, source: source) {
            WindowTabber.register(window: target, documentID: documentID)
        }

        XCTAssertEqual(source.tabbedWindows?.count, 2)
        XCTAssertTrue(source.tabbedWindows?.contains(where: { $0 === target }) == true)
    }

    func testConcurrentOpensPairTargetsByDocumentID() {
        let source = makeDocumentWindow()
        let first = makeDocumentWindow()
        let second = makeDocumentWindow()
        let firstID = UUID()
        let secondID = UUID()
        WindowTabber.register(window: source, documentID: UUID())

        WindowTabber.openDocAsTab(id: firstID, source: source, open: {})
        WindowTabber.openDocAsTab(id: secondID, source: source, open: {})
        WindowTabber.register(window: second, documentID: secondID)
        WindowTabber.register(window: first, documentID: firstID)

        XCTAssertEqual(source.tabbedWindows?.count, 3)
        XCTAssertTrue(source.tabbedWindows?.contains(where: { $0 === first }) == true)
        XCTAssertTrue(source.tabbedWindows?.contains(where: { $0 === second }) == true)
    }

    func testDocumentMappingMovesWhenWindowDisplaysAnotherDocument() {
        let source = makeDocumentWindow()
        let target = makeDocumentWindow()
        let oldID = UUID()
        let newID = UUID()
        WindowTabber.register(window: source, documentID: UUID())
        WindowTabber.register(window: target, documentID: oldID)
        WindowTabber.updateDocumentID(newID, for: target)

        var openedOldDocument = false
        WindowTabber.openDocAsTab(id: oldID, source: source) {
            openedOldDocument = true
        }
        WindowTabber.openDocAsTab(id: newID, source: source, open: {})

        XCTAssertTrue(openedOldDocument)
        XCTAssertTrue(source.tabbedWindows?.contains(where: { $0 === target }) == true)
    }

    private func makeDocumentWindow() -> NSWindow {
        NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
    }
}
