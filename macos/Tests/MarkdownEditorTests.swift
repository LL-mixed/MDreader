import SwiftUI
import XCTest
@testable import MDreader

@MainActor
final class MarkdownEditorTests: XCTestCase {
    func testCommandSSavesTheEditedPlainText() async throws {
        let url = URL(fileURLWithPath: "/example/guide.md")
        let draft = MarkdownDraft(documentID: nil, sourceURL: url, filename: "guide.md", original: "# One")
        var saved: (String, URL)?
        let editor = MarkdownEditor(draft: draft) { saved = ($0, $1) }
        let controller = NSHostingController(rootView: editor)
        let window = NSWindow(contentViewController: controller)
        window.isReleasedWhenClosed = false
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        for _ in 0..<50 where !(window.firstResponder is NSTextView) {
            try await Task.sleep(for: .milliseconds(20))
        }
        let textView = try XCTUnwrap(window.firstResponder as? NSTextView)
        XCTAssertEqual(textView.string, draft.original)
        textView.insertText("# 二 -- \"test\"", replacementRange: NSRange(location: 0, length: 5))
        XCTAssertNil(saved)
        let save = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .command,
            timestamp: 0, windowNumber: window.windowNumber, context: nil,
            characters: "s", charactersIgnoringModifiers: "s", isARepeat: false, keyCode: 1
        ))
        XCTAssertTrue(window.performKeyEquivalent(with: save))
        XCTAssertEqual(saved?.0, "# 二 -- \"test\"")
        XCTAssertEqual(saved?.1, url)
    }

    func testPlainTextKeepsMarkdownSyntaxAndSupportsUndo() throws {
        let view = MarkdownTextView.makeScrollView(text: "# Title\n")
        let editor = try XCTUnwrap(view.documentView as? NSTextView)
        XCTAssertFalse(editor.isRichText)
        XCTAssertFalse(editor.importsGraphics)
        XCTAssertTrue(editor.allowsUndo)
        XCTAssertFalse(editor.isAutomaticQuoteSubstitutionEnabled)
        XCTAssertFalse(editor.isAutomaticDashSubstitutionEnabled)
        XCTAssertFalse(editor.isAutomaticTextReplacementEnabled)
        XCTAssertFalse(editor.isAutomaticSpellingCorrectionEnabled)
        XCTAssertEqual(editor.string, "# Title\n")
    }

    func testSavingThroughSymlinkKeepsLinkAndEditsTarget() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let target = folder.appendingPathComponent("target.md")
        let link = folder.appendingPathComponent("link.md")
        try "original".write(to: target, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        let draft = MarkdownDraft(documentID: nil, sourceURL: link, filename: "link.md", original: "original")
        try draft.write("updated", to: link)
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "updated")
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: link.path), target.path)
    }
}
