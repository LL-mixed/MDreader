import AppKit
import Foundation

enum LibrarySourcePathError: LocalizedError, Equatable, Identifiable {
    case unavailable
    case missing(String)
    case copyFailed(String)
    case directoryUnavailable(String)
    case iTermNotInstalled(String)
    case iTermLaunchFailed(String, String)

    var id: String { errorDescription ?? String(describing: self) }

    var errorDescription: String? {
        switch self {
        case .unavailable:
            return "此记录没有源文件路径"
        case .missing(let path):
            return "源文件已经不存在：\n\(path)"
        case .copyFailed(let path):
            return "无法将路径写入剪贴板：\n\(path)"
        case .directoryUnavailable(let path):
            return "找不到所在目录或没有访问权限，请检查路径：\n\(path)"
        case .iTermNotInstalled(let path):
            return "未找到 iTerm2，请安装后重试。\n\(path)"
        case .iTermLaunchFailed(let path, let reason):
            return "无法在 iTerm2 中打开目录：\n\(path)\n\n\(reason)"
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
        for sourceURI: String?,
        to pasteboard: NSPasteboard = .general
    ) -> Result<String, LibrarySourcePathError> {
        copyPath(for: sourceURI) { path in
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

    static func openInITerm(
        for sourceURI: String?,
        launch: (URL) async throws -> Void = launchITerm
    ) async -> Result<URL, LibrarySourcePathError> {
        guard let source = sourceURL(for: sourceURI) else { return .failure(.unavailable) }
        let directory = source.deletingLastPathComponent()
        var isDirectory: ObjCBool = false
        let files = FileManager.default
        guard files.fileExists(atPath: directory.path, isDirectory: &isDirectory),
              isDirectory.boolValue, files.isExecutableFile(atPath: directory.path) else {
            return .failure(.directoryUnavailable(directory.path))
        }
        do {
            try await launch(directory)
            return .success(directory)
        } catch let error as LibrarySourcePathError {
            return .failure(error)
        } catch {
            return .failure(.iTermLaunchFailed(directory.path, error.localizedDescription))
        }
    }

    // Let iTerm2 start a fresh session in the folder without typing into a running shell.
    static func launchITerm(_ directory: URL) async throws {
        let workspace = NSWorkspace.shared
        guard let app = workspace.urlForApplication(withBundleIdentifier: "com.googlecode.iterm2") else {
            throw LibrarySourcePathError.iTermNotInstalled(directory.path)
        }
        _ = try await workspace.open([directory], withApplicationAt: app, configuration: .init())
    }
}
