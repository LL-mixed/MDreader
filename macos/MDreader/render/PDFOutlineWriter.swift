import Foundation
import PDFKit

struct PDFHeading: Codable, Equatable {
    let level: Int
    let text: String
    let y: CGFloat
}

struct PDFOutlineSnapshot: Codable, Equatable {
    let documentHeight: CGFloat
    let headings: [PDFHeading]

    static func decode(json: String) -> PDFOutlineSnapshot? {
        guard let data = json.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(PDFOutlineSnapshot.self, from: data)
    }
}

enum PDFOutlineWriter {
    static func addingOutline(to data: Data, snapshot: PDFOutlineSnapshot?) -> Data {
        guard let snapshot,
              let document = PDFDocument(data: data),
              addOutline(to: document, snapshot: snapshot) > 0 else {
            return data
        }
        // PDFKit can omit outline-only changes when serializing an imported PDF.
        // Reinsert the same page to force a rewrite without changing its contents.
        if let firstPage = document.page(at: 0) {
            document.removePage(at: 0)
            document.insert(firstPage, at: 0)
        }
        return document.dataRepresentation() ?? data
    }

    @discardableResult
    static func addOutline(to document: PDFDocument, snapshot: PDFOutlineSnapshot) -> Int {
        guard snapshot.documentHeight.isFinite,
              snapshot.documentHeight > 0,
              document.pageCount > 0 else {
            return 0
        }

        let root = PDFOutline()
        var stack: [(level: Int, outline: PDFOutline)] = []
        var count = 0

        for heading in snapshot.headings {
            let title = heading.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard (1...6).contains(heading.level),
                  !title.isEmpty,
                  heading.y.isFinite,
                  let destination = destination(
                      in: document,
                      documentHeight: snapshot.documentHeight,
                      headingY: heading.y
                  ) else {
                continue
            }

            while let last = stack.last, last.level >= heading.level {
                stack.removeLast()
            }

            let outline = PDFOutline()
            outline.label = title
            outline.destination = destination
            let parent = stack.last?.outline ?? root
            parent.insertChild(outline, at: parent.numberOfChildren)
            stack.append((heading.level, outline))
            count += 1
        }

        guard count > 0 else { return 0 }
        document.outlineRoot = root
        return count
    }

    private static func destination(
        in document: PDFDocument,
        documentHeight: CGFloat,
        headingY: CGFloat
    ) -> PDFDestination? {
        var pages: [(page: PDFPage, bounds: CGRect)] = []
        pages.reserveCapacity(document.pageCount)

        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            let bounds = page.bounds(for: .mediaBox)
            guard bounds.height.isFinite, bounds.height > 0 else { continue }
            pages.append((page, bounds))
        }

        let totalHeight = pages.reduce(CGFloat.zero) { $0 + $1.bounds.height }
        guard totalHeight.isFinite, totalHeight > 0 else { return nil }

        let progress = min(max(headingY / documentHeight, 0), 1)
        var offsetFromTop = progress * totalHeight

        for (index, entry) in pages.enumerated() {
            let isLastPage = index == pages.count - 1
            if offsetFromTop <= entry.bounds.height || isLastPage {
                let localOffset = min(max(offsetFromTop, 0), entry.bounds.height)
                return PDFDestination(
                    page: entry.page,
                    at: CGPoint(
                        x: entry.bounds.minX,
                        y: entry.bounds.maxY - localOffset
                    )
                )
            }
            offsetFromTop -= entry.bounds.height
        }

        return nil
    }
}
