import Foundation
import AppKit

/// A launch command belongs to one window, including when macOS restores several scenes.
final class DocumentLaunch {
    private var command: DocumentOpenCommand?
    private weak var window: NSWindow?
    private var restorationFinished = false
    private var didActivate = false
    private var observer: NSObjectProtocol?

    init(_ command: DocumentOpenCommand?) {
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

    func claim() -> DocumentOpenCommand? {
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

struct DocumentOpenCommand: Equatable {
    enum Action: Equatable {
        case find(String)
        case edit
    }

    let action: Action
    let fileURL: URL

    enum CommandError: LocalizedError {
        case findUsage
        case editUsage
        case unreadable(String)

        var errorDescription: String? {
            switch self {
            case .findUsage: return "用法：MDreader --find KEYWORD PATH（关键词不能为空）"
            case .editUsage: return "用法：MDreader --edit PATH"
            case .unreadable(let path): return "无法读取 Markdown 文件：\n\(path)"
            }
        }
    }

    static func parse(
        arguments: [String],
        currentDirectory: String = FileManager.default.currentDirectoryPath
    ) throws -> DocumentOpenCommand? {
        let action: Action
        let path: String
        switch arguments.first {
        case "--find":
            guard arguments.count == 3, !arguments[1].isEmpty, !arguments[2].isEmpty else {
                throw CommandError.findUsage
            }
            action = .find(arguments[1])
            path = arguments[2]
        case "--edit":
            guard arguments.count == 2, !arguments[1].isEmpty else { throw CommandError.editUsage }
            action = .edit
            path = arguments[1]
        default:
            return nil
        }
        let base = URL(fileURLWithPath: currentDirectory, isDirectory: true)
        let url = URL(fileURLWithPath: path, relativeTo: base).standardizedFileURL
        guard ReaderModel.isMarkdownURL(url),
              (try? String(contentsOf: url, encoding: .utf8)) != nil else {
            throw CommandError.unreadable(url.path)
        }
        return DocumentOpenCommand(action: action, fileURL: url)
    }
}
