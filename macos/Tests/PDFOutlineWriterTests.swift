import CoreGraphics
import PDFKit
import XCTest
@testable import MDreader

final class PDFOutlineWriterTests: XCTestCase {
    func testSnapshotDecodesDOMPayload() throws {
        let json = """
        {"documentHeight":1200,"headings":[{"level":2,"text":"Details","y":345.5}]}
        """

        let snapshot = try XCTUnwrap(PDFOutlineSnapshot.decode(json: json))

        XCTAssertEqual(snapshot.documentHeight, 1200)
        XCTAssertEqual(snapshot.headings, [PDFHeading(level: 2, text: "Details", y: 345.5)])
    }

    func testAddingOutlinePersistsHierarchyAndDestinations() throws {
        let sourceData = makePDF(pageCount: 2, pageSize: CGSize(width: 600, height: 800))
        let snapshot = PDFOutlineSnapshot(
            documentHeight: 1600,
            headings: [
                PDFHeading(level: 1, text: "Chapter A", y: 0),
                PDFHeading(level: 2, text: "Section A.1", y: 200),
                PDFHeading(level: 4, text: "Deep topic", y: 900),
                PDFHeading(level: 2, text: "Section A.2", y: 1100),
                PDFHeading(level: 1, text: "Chapter B", y: 1500),
                PDFHeading(level: 2, text: "   ", y: 1550),
                PDFHeading(level: 8, text: "Invalid level", y: 1550)
            ]
        )

        let outlinedData = PDFOutlineWriter.addingOutline(to: sourceData, snapshot: snapshot)
        let document = try XCTUnwrap(PDFDocument(data: outlinedData))
        let root = try XCTUnwrap(document.outlineRoot)
        let chapterA = try child(0, of: root)
        let chapterB = try child(1, of: root)
        let sectionA1 = try child(0, of: chapterA)
        let deepTopic = try child(0, of: sectionA1)

        XCTAssertEqual(root.numberOfChildren, 2)
        XCTAssertEqual(chapterA.label, "Chapter A")
        XCTAssertEqual(chapterB.label, "Chapter B")
        XCTAssertEqual(chapterA.numberOfChildren, 2)
        XCTAssertEqual(sectionA1.label, "Section A.1")
        XCTAssertEqual(try child(1, of: chapterA).label, "Section A.2")
        XCTAssertEqual(deepTopic.label, "Deep topic")

        let destination = try XCTUnwrap(deepTopic.destination)
        let page = try XCTUnwrap(destination.page)
        XCTAssertEqual(document.index(for: page), 1)
        XCTAssertEqual(destination.point.x, 0, accuracy: 0.5)
        XCTAssertEqual(destination.point.y, 700, accuracy: 0.5)
    }

    func testInvalidSnapshotLeavesPDFBytesUntouched() {
        let sourceData = makePDF(pageCount: 1, pageSize: CGSize(width: 600, height: 800))
        let snapshot = PDFOutlineSnapshot(
            documentHeight: 0,
            headings: [PDFHeading(level: 1, text: "Title", y: 0)]
        )

        XCTAssertEqual(
            PDFOutlineWriter.addingOutline(to: sourceData, snapshot: snapshot),
            sourceData
        )
    }

    private func child(_ index: Int, of outline: PDFOutline) throws -> PDFOutline {
        try XCTUnwrap(outline.child(at: index))
    }

    private func makePDF(pageCount: Int, pageSize: CGSize) -> Data {
        let data = NSMutableData()
        let consumer = CGDataConsumer(data: data as CFMutableData)!
        var mediaBox = CGRect(origin: .zero, size: pageSize)
        let context = CGContext(consumer: consumer, mediaBox: &mediaBox, nil)!

        for _ in 0..<pageCount {
            context.beginPDFPage(nil)
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(mediaBox)
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }
}
