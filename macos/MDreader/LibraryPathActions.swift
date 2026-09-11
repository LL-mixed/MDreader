import AppKit
import Foundation

enum LibrarySourcePathError: LocalizedError, Equatable, Identifiable {
    case unavailable
    case missing(String)
    case copyFailed(String)

    var id: String { errorDescription ?? String(describing: self) }

    var errorDescription: String? {
        switch self {
        case .unavailable:
            return "此记录没有源文件路径"
        case .missing(let path):
            return "源文件已经不存在：\n\(path)"
        case .copyFailed(let path):
            return "无法将路径写入剪贴板：\n\(path)"
        }
    }
}

enum LibraryPathActions {
    static func sourceURL(for sourceURI: String?) -> URL? {
        guard let sourceURI else { return nil }
        let value = sourceURI.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }

        if let url = URL(string: value), url.isFileURL {
            return url.standardizedFileURL
        }
        guard (value as NSString).isAbsolutePath else { return nil }
        return URL(fileURLWithPath: value).standardizedFileURL
    }

    static func displayPath(for sourceURI: String?) -> String? {
        sourceURL(for: sourceURI)?.path
    }

    static func copyPath(
        for sourceURI: String?,
        write: (String) -> Bool
    ) -> Result<String, LibrarySourcePathError> {
        guard let path = displayPath(for: sourceURI) else {
            return .failure(.unavailable)
        }
        guard write(path) else { return .failure(.copyFailed(path)) }
        return .success(path)
    }

    static func copyPath(
        for sourceURI: String?
    ) -> Result<String, LibrarySourcePathError> {
        copyPath(for: sourceURI) { path in
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            return pasteboard.setString(path, forType: .string)
        }
    }

    static func openLocation(
        for sourceURI: String?,
        fileExists: (String) -> Bool,
        reveal: ([URL]) -> Void
    ) -> Result<URL, LibrarySourcePathError> {
        guard let url = sourceURL(for: sourceURI) else {
            return .failure(.unavailable)
        }
        guard fileExists(url.path) else { return .failure(.missing(url.path)) }
        reveal([url])
        return .success(url)
    }

    static func openLocation(
        for sourceURI: String?
    ) -> Result<URL, LibrarySourcePathError> {
        openLocation(
            for: sourceURI,
            fileExists: { FileManager.default.fileExists(atPath: $0) },
            reveal: { NSWorkspace.shared.activateFileViewerSelecting($0) }
        )
    }
}
