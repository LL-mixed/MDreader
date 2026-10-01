import Foundation
import Combine

struct MarkdownSourceStatistics: Equatable {
    let characters: Int
    let lines: Int

    init(markdown: String) {
        let normalized = markdown
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        characters = normalized.count
        if normalized.isEmpty {
            lines = 0
        } else {
            let breaks = normalized.reduce(0) { $0 + ($1 == "\n" ? 1 : 0) }
            lines = breaks + (normalized.hasSuffix("\n") ? 0 : 1)
        }
    }
}

struct ReadingEstimate: Equatable {
    let cjkCharacters: Int
    let words: Int
    let seconds: Int

    var minutes: Int { Int(ceil(Double(seconds) / 60)) }

    init(text: String) {
        var cjk = 0
        var otherWords = 0
        var insideWord = false
        for character in text {
            if character.unicodeScalars.contains(where: Self.isCJK) {
                cjk += 1
                insideWord = false
            } else if character.unicodeScalars.contains(where: CharacterSet.alphanumerics.contains) {
                if !insideWord { otherWords += 1 }
                insideWord = true
            } else if character != "'" && character != "’" {
                insideWord = false
            }
        }
        cjkCharacters = cjk
        words = otherWords
        seconds = Int(ceil((Double(cjk) / 500 + Double(otherWords) / 200) * 60))
    }

    private static func isCJK(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF,
             0x20000...0x323AF, 0x3040...0x30FF, 0x31F0...0x31FF,
             0x1100...0x11FF, 0xAC00...0xD7AF:
            return true
        default:
            return false
        }
    }
}

struct DocumentLayoutStatistics: Equatable {
    let documentHeight: Double
    let viewportHeight: Double
    let pages: Int
    let pendingResources: Int

    static func pageCount(documentHeight: Double, viewportHeight: Double) -> Int? {
        guard documentHeight.isFinite, viewportHeight.isFinite,
              documentHeight >= 0, viewportHeight > 0 else { return nil }
        let pages = ceil(documentHeight / viewportHeight)
        guard pages.isFinite, pages < Double(Int.max) else { return nil }
        return max(1, Int(pages))
    }
}

/// The source revision prevents delayed WebKit reports from a previous tab/document
/// from overwriting the counts for the Markdown that is currently displayed.
final class DocumentStatistics: ObservableObject {
    @Published private(set) var source: MarkdownSourceStatistics
    @Published private(set) var reading: ReadingEstimate?
    @Published private(set) var layout: DocumentLayoutStatistics?
    private(set) var revision = UUID()
    private var markdown: String

    init(markdown: String) {
        self.markdown = markdown
        source = MarkdownSourceStatistics(markdown: markdown)
    }

    func updateMarkdown(_ markdown: String) {
        guard self.markdown != markdown else { return }
        self.markdown = markdown
        revision = UUID()
        source = MarkdownSourceStatistics(markdown: markdown)
        reading = nil
        layout = nil
    }

    @discardableResult
    func receive(_ report: [String: Any]) -> Bool {
        guard report["id"] as? String == revision.uuidString,
              let height = report["documentHeight"] as? Double,
              let viewport = report["viewportHeight"] as? Double,
              let pages = DocumentLayoutStatistics.pageCount(
                documentHeight: height, viewportHeight: viewport
              ),
              let pending = report["pendingResources"] as? Int, pending >= 0 else { return false }
        if let text = report["text"] as? String {
            let next = ReadingEstimate(text: text)
            if reading != next { reading = next }
        }
        let next = DocumentLayoutStatistics(
            documentHeight: height, viewportHeight: viewport,
            pages: pages, pendingResources: pending
        )
        if layout != next { layout = next }
        return true
    }

    func summary(compact: Bool = false) -> String {
        let characters = Self.displayCount(source.characters, compact: compact)
        let lines = Self.displayCount(source.lines, compact: compact)
        let pages = layout.map { Self.displayCount($0.pages, compact: compact) } ?? "…"
        let time = reading.map { "约 \($0.minutes) 分钟" } ?? "… 分钟"
        return "\(characters) 字符 · \(lines) 行 · \(pages) 页 · \(time)"
    }

    var help: String {
        """
        \(summary())
        字符：Markdown 原文的 Unicode 字符数，包含语法、空格及换行；换行统一为 LF。
        行数：包含空行，末尾换行不额外增加一行。
        页数：按当前缩放和正文窗口高度折算的阅读屏数。
        时间：按可见正文估算，中日韩字符 500 字/分钟，其他文字 200 词/分钟。
        """
    }

    private static func displayCount(_ count: Int, compact: Bool) -> String {
        if compact && count >= 10_000 {
            return (Double(count) / 10_000).formatted(
                .number.precision(.fractionLength(0...1)).locale(Locale(identifier: "zh_CN"))
            ) + "万"
        }
        return count.formatted(.number.locale(Locale(identifier: "zh_CN")))
    }
}
