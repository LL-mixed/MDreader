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
        XCTAssertEqual(LibraryPathCommand.parse(arguments: ["--help"]), .help)
        XCTAssertEqual(
            LibraryPathCommand.parse(arguments: ["--copy-path"]),
            .invalid("--copy-path requires exactly one PATH")
        )
        XCTAssertNil(LibraryPathCommand.parse(arguments: ["document.md"]))
    }

    func testCopyCommandResolvesRelativePathAndWritesIt() {
        var copied: String?
        let result = LibraryPathCommand.copyPath("docs/report.md").execute(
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

    func testOpenLocationCommandReturnsFailureForMissingFile() {
        let result = LibraryPathCommand.openLocation("missing.md").execute(
            currentDirectory: "/tmp",
            writePath: { _ in false },
            fileExists: { _ in false },
            reveal: { _ in XCTFail("Missing file must not be revealed") }
        )

        XCTAssertEqual(result.exitCode, 1)
        XCTAssertTrue(result.writesToStandardError)
        XCTAssertTrue(result.output.contains("/tmp/missing.md"))
    }
}
