import AppKit
import XCTest
@testable import MDreader

final class LibraryPathActionsTests: XCTestCase {
    func testSourcePathNormalizesAbsolutePathAndFileURL() {
        XCTAssertEqual(
            LibraryPathActions.displayPath(for: "/example/guide/docs/../README.md"),
            "/example/guide/README.md"
        )
        XCTAssertEqual(
            LibraryPathActions.displayPath(for: "file:///tmp/report%20one.md"),
            "/tmp/report one.md"
        )
    }

    func testSourcePathRejectsMissingEmptyAndRelativeValues() {
        XCTAssertNil(LibraryPathActions.displayPath(for: nil))
        XCTAssertNil(LibraryPathActions.displayPath(for: "  "))
        XCTAssertNil(LibraryPathActions.displayPath(for: "docs/report.md"))
    }

    func testCopyPathWritesRecordedPathEvenWhenFileIsMissing() throws {
        var copied: String?
        let result = LibraryPathActions.copyPath(
            for: "/missing/archive/report.md",
            write: {
                copied = $0
                return true
            }
        )

        XCTAssertEqual(try result.get(), "/missing/archive/report.md")
        XCTAssertEqual(copied, "/missing/archive/report.md")
    }

    func testCopyStoresAbsolutePathAsPlainTextOnThePasteboard() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let url = URL(fileURLWithPath: "/example/文档/../报告 #1.md")
        let path = try LibraryPathActions.copyPath(for: url.absoluteString, to: board).get()
        XCTAssertEqual(path, "/example/报告 #1.md")
        XCTAssertEqual(board.string(forType: .string), path)
    }

    func testCopyPathReportsClipboardFailure() {
        let result = LibraryPathActions.copyPath(
            for: "/tmp/report.md",
            write: { _ in false }
        )

        guard case .failure(let error) = result else {
            return XCTFail("Expected clipboard failure")
        }
        XCTAssertEqual(error, .copyFailed("/tmp/report.md"))
    }

    func testOpenLocationRevealsExistingSource() throws {
        var revealed: [URL] = []
        let result = LibraryPathActions.openLocation(
            for: "/tmp/report.md",
            fileExists: { $0 == "/tmp/report.md" },
            reveal: { revealed = $0 }
        )

        XCTAssertEqual(try result.get().path, "/tmp/report.md")
        XCTAssertEqual(revealed.map(\.path), ["/tmp/report.md"])
    }

    func testOpenLocationReportsMissingSourceWithoutOpeningFinder() {
        var didReveal = false
        let result = LibraryPathActions.openLocation(
            for: "/missing/report.md",
            fileExists: { _ in false },
            reveal: { _ in didReveal = true }
        )

        guard case .failure(let error) = result else {
            return XCTFail("Expected missing source failure")
        }
        XCTAssertEqual(error, .missing("/missing/report.md"))
        XCTAssertFalse(didReveal)
    }

    func testCommandParserRecognizesPathActionsAndUsageErrors() {
        XCTAssertEqual(
            LibraryPathCommand.parse(arguments: ["--copy-path", "/tmp/report.md"]),
            .copyPath("/tmp/report.md")
        )
        XCTAssertEqual(
            LibraryPathCommand.parse(arguments: ["--open-location", "/tmp/report.md"]),
            .openLocation("/tmp/report.md")
        )
        XCTAssertEqual(LibraryPathCommand.parse(arguments: ["--open-iterm", "a.md"]), .openITerm("a.md"))
        XCTAssertEqual(LibraryPathCommand.parse(arguments: ["--pdf-name", "a.md"]), .pdfName("a.md"))
        XCTAssertEqual(
            LibraryPathCommand.parse(arguments: ["--open-iterm", "a.md", "b.md"]),
            .invalid("--open-iterm requires exactly one PATH")
        )
        XCTAssertEqual(LibraryPathCommand.parse(arguments: ["--help"]), .help)
        XCTAssertEqual(
            LibraryPathCommand.parse(arguments: ["--copy-path"]),
            .invalid("--copy-path requires exactly one PATH")
        )
        XCTAssertNil(LibraryPathCommand.parse(arguments: ["document.md"]))
    }

    func testCopyCommandResolvesRelativePathAndWritesIt() async {
        var copied: String?
        let result = await LibraryPathCommand.copyPath("docs/report.md").execute(
            currentDirectory: "/example/guide",
            writePath: {
                copied = $0
                return true
            },
            fileExists: { _ in false },
            reveal: { _ in XCTFail("Copy must not reveal a file") }
        )

        XCTAssertEqual(result.exitCode, 0)
        XCTAssertEqual(result.output, "/example/guide/docs/report.md")
        XCTAssertFalse(result.writesToStandardError)
        XCTAssertEqual(copied, result.output)
    }

    func testOpenLocationCommandReturnsFailureForMissingFile() async {
        let result = await LibraryPathCommand.openLocation("missing.md").execute(
            currentDirectory: "/tmp",
            writePath: { _ in false },
            fileExists: { _ in false },
            reveal: { _ in XCTFail("Missing file must not be revealed") }
        )

        XCTAssertEqual(result.exitCode, 1)
        XCTAssertTrue(result.writesToStandardError)
        XCTAssertTrue(result.output.contains("/tmp/missing.md"))
    }

    func testPDFNameCommandKeepsMultipleDotsAndReplacesTheLastExtension() async {
        let result = await LibraryPathCommand.pdfName("docs/Notes 1.2.markdown").execute(
            currentDirectory: "/example",
            writePath: { _ in false },
            fileExists: { _ in false },
            reveal: { _ in XCTFail("No UI expected") }
        )
        XCTAssertEqual(result.exitCode, 0)
        XCTAssertEqual(result.output, "Notes 1.2.pdf")
    }

    func testITermCommandOpensParentOfRelativeFileOnEveryInvocation() async throws {
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let directory = parent.appendingPathComponent("资料 'quote' #$() %", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: parent) }
        var launched: [URL] = []
        let command = LibraryPathCommand.openITerm(directory.lastPathComponent + "/missing.md")
        for _ in 0..<2 {
            let result = await command.execute(
                currentDirectory: parent.path,
                writePath: { _ in XCTFail("Should not copy"); return false },
                fileExists: { _ in false },
                reveal: { _ in XCTFail("Should not reveal") },
                launchITerm: { launched.append($0) }
            )
            XCTAssertEqual(result.exitCode, 0)
            XCTAssertEqual(result.output, directory.path)
        }
        XCTAssertEqual(launched, [directory, directory])
    }

    func testITermRejectsUnavailableDirectoryBeforeLaunching() async {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let result = await LibraryPathActions.openInITerm(for: missing.appendingPathComponent("a.md").path) {
            _ in XCTFail("Directory is missing")
        }
        XCTAssertEqual(result, .failure(.directoryUnavailable(missing.path)))
    }

    func testITermFailuresIncludeDirectoryAndReason() async {
        let directory = FileManager.default.temporaryDirectory
        let path = directory.appendingPathComponent("a.md").path
        let result = await LibraryPathActions.openInITerm(for: path) { _ in
            throw CocoaError(.fileReadNoPermission)
        }
        guard case .failure(.iTermLaunchFailed(let failedPath, let reason)) = result else {
            return XCTFail("Expected launch failure")
        }
        XCTAssertEqual(failedPath, directory.path)
        XCTAssertFalse(reason.isEmpty)
    }
}
