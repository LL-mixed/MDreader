import Foundation
import AppKit

/// A launch command belongs to one window, including when macOS restores several scenes.
final class DocumentSearchLaunch {
    private var command: DocumentSearchCommand?
    private weak var window: NSWindow?
    private var restorationFinished = false
    private var didActivate = false
    private var observer: NSObjectProtocol?

    init(_ command: DocumentSearchCommand?) {
        self.command = command
        observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didFinishRestoringWindowsNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            self?.restorationFinished = true
            self?.activateWhenReady()
        }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    func claim() -> DocumentSearchCommand? {
        defer { command = nil }
        return command
    }

    func attach(to window: NSWindow) {
        self.window = window
        activateWhenReady()
    }

    private func activateWhenReady() {
        guard restorationFinished, !didActivate, let window else { return }
        didActivate = true
        DispatchQueue.main.async { window.makeKeyAndOrderFront(nil) }
    }
}

struct DocumentSearchCommand: Equatable {
    let keyword: String
    let fileURL: URL

    enum CommandError: LocalizedError {
        case usage
        case unreadable(String)

        var errorDescription: String? {
            switch self {
            case .usage: return "用法：MDreader --find KEYWORD PATH（关键词不能为空）"
            case .unreadable(let path): return "无法读取 Markdown 文件：\n\(path)"
            }
        }
    }

    static func parse(
        arguments: [String],
        currentDirectory: String = FileManager.default.currentDirectoryPath
    ) throws -> DocumentSearchCommand? {
        guard arguments.first == "--find" else { return nil }
        guard arguments.count == 3, !arguments[1].isEmpty, !arguments[2].isEmpty else {
            throw CommandError.usage
        }
        let base = URL(fileURLWithPath: currentDirectory, isDirectory: true)
        let url = URL(fileURLWithPath: arguments[2], relativeTo: base).standardizedFileURL
        guard ReaderModel.isMarkdownURL(url),
              (try? String(contentsOf: url, encoding: .utf8)) != nil else {
            throw CommandError.unreadable(url.path)
        }
        return DocumentSearchCommand(keyword: arguments[1], fileURL: url)
    }
}
