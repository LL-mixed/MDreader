import AppKit
import Combine
import Darwin
import WebKit

struct DocumentStatisticsCommand: Equatable {
    let fileURL: URL
    var viewportWidth: Double = 800
    var viewportHeight: Double = 600
    var zoom: Double = 1

    enum CommandError: LocalizedError {
        case usage
        case unreadable(String)
        case rendering(String)

        var errorDescription: String? {
            switch self {
            case .usage:
                return "用法：MDreader --stats PATH [--viewport WIDTHxHEIGHT] [--zoom FACTOR]（视口 100–10000，缩放 0.3–3）"
            case .unreadable(let path):
                return "无法读取 UTF-8 Markdown 文件：\n\(path)"
            case .rendering(let reason):
                return "无法完成文档统计：\(reason)"
            }
        }
    }

    static func parse(
        arguments: [String],
        currentDirectory: String = FileManager.default.currentDirectoryPath
    ) throws -> DocumentStatisticsCommand? {
        guard arguments.first == "--stats" else { return nil }
        guard arguments.count >= 2, !arguments[1].isEmpty,
              (arguments.count - 2).isMultiple(of: 2) else { throw CommandError.usage }
        let directory = URL(fileURLWithPath: currentDirectory, isDirectory: true)
        let url = URL(fileURLWithPath: arguments[1], relativeTo: directory).standardizedFileURL
        guard ReaderModel.isMarkdownURL(url) else { throw CommandError.unreadable(url.path) }
        var command = DocumentStatisticsCommand(fileURL: url)
        var seen = Set<String>()
        for index in stride(from: 2, to: arguments.count, by: 2) {
            let option = arguments[index]
            guard seen.insert(option).inserted else { throw CommandError.usage }
            switch option {
            case "--viewport":
                let dimensions = arguments[index + 1].lowercased().split(separator: "x")
                guard dimensions.count == 2,
                      let width = Double(dimensions[0]), let height = Double(dimensions[1]),
                      (100...10_000).contains(width), (100...10_000).contains(height) else {
                    throw CommandError.usage
                }
                command.viewportWidth = width
                command.viewportHeight = height
            case "--zoom":
                guard let zoom = Double(arguments[index + 1]),
                      (0.3...3).contains(zoom) else { throw CommandError.usage }
                command.zoom = zoom
            default:
                throw CommandError.usage
            }
        }
        return command
    }

    func run() -> Never {
        guard let markdown = try? String(contentsOf: fileURL, encoding: .utf8) else {
            Self.fail(CommandError.unreadable(fileURL.path))
        }
        let runner = DocumentStatisticsCommandRunner(command: self, markdown: markdown)
        runner.start()
        NSApplication.shared.run()
        withExtendedLifetime(runner) {}
        Self.fail(CommandError.rendering("渲染进程提前结束，请重试"))
    }

    static func fail(_ error: Error) -> Never {
        try? FileHandle.standardError.write(contentsOf: Data("\(error.localizedDescription)\n".utf8))
        Darwin.exit(2)
    }
}

/// Runs the same renderer and image allowlist as the reader without opening or
/// caching a document window. JSON pages are reproducible for the supplied viewport.
private final class DocumentStatisticsCommandRunner: NSObject, WKNavigationDelegate {
    private let command: DocumentStatisticsCommand
    private let statistics: DocumentStatistics
    private let coordinator: MarkdownWebView.Coordinator
    private var webView: WKWebView?
    private var subscription: AnyCancellable?
    private var completion: DispatchWorkItem?

    init(command: DocumentStatisticsCommand, markdown: String) {
        self.command = command
        statistics = DocumentStatistics(markdown: markdown)
        coordinator = MarkdownWebView.Coordinator(markdown: markdown, isDark: false)
        super.init()
        coordinator.statistics = statistics
        coordinator.baseDir = command.fileURL.deletingLastPathComponent()
    }

    func start() {
        NSApplication.shared.setActivationPolicy(.prohibited)
        guard let resources = Bundle.main.resourceURL?.appendingPathComponent("shared/render"),
              FileManager.default.fileExists(atPath: resources.appendingPathComponent("index.html").path) else {
            DocumentStatisticsCommand.fail(
                DocumentStatisticsCommand.CommandError.rendering("缺少应用渲染资源，请重新安装 MDreader")
            )
        }
        let configuration = WKWebViewConfiguration()
        configuration.setURLSchemeHandler(
            coordinator.imageSchemeHandler, forURLScheme: LocalImageSchemeHandler.scheme
        )
        let controller = configuration.userContentController
        controller.add(coordinator, name: "mdreaderNative")
        controller.addUserScript(WKUserScript(
            source: MarkdownWebView.Coordinator.bridgeBootstrapScript(),
            injectionTime: .atDocumentStart, forMainFrameOnly: true
        ))
        controller.addUserScript(WKUserScript(
            source: DocumentStatisticsScript.source,
            injectionTime: .atDocumentEnd, forMainFrameOnly: true
        ))
        let view = WKWebView(
            frame: CGRect(x: 0, y: 0, width: command.viewportWidth, height: command.viewportHeight),
            configuration: configuration
        )
        view.pageZoom = command.zoom
        view.navigationDelegate = self
        webView = view
        coordinator.webView = view
        subscription = statistics.$layout.sink { [weak self] layout in
            guard let self else { return }
            self.completion?.cancel()
            guard let layout, layout.pendingResources == 0, self.statistics.reading != nil else { return }
            let complete = DispatchWorkItem { [weak self] in self?.finish() }
            self.completion = complete
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: complete)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) {
            DocumentStatisticsCommand.fail(
                DocumentStatisticsCommand.CommandError.rendering("20 秒内未完成图片、图表或字体加载，请检查文档引用")
            )
        }
        view.loadFileURL(resources.appendingPathComponent("index.html"), allowingReadAccessTo: resources)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        coordinator.webView(webView, didFinish: navigation)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        DocumentStatisticsCommand.fail(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        DocumentStatisticsCommand.fail(error)
    }

    private func finish() {
        guard let layout = statistics.layout, layout.pendingResources == 0,
              let reading = statistics.reading else { return }
        let result: [String: Any] = [
            "path": command.fileURL.path,
            "characters": statistics.source.characters,
            "lines": statistics.source.lines,
            "pages": layout.pages,
            "estimatedReadingSeconds": reading.seconds,
            "estimatedReadingMinutes": reading.minutes,
            "cjkCharacters": reading.cjkCharacters,
            "words": reading.words,
            "viewportWidth": command.viewportWidth,
            "viewportHeight": command.viewportHeight,
            "zoom": command.zoom,
            "pageBasis": "viewport",
            "cjkCharactersPerMinute": 500,
            "wordsPerMinute": 200
        ]
        do {
            var data = try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys])
            data.append(0x0A)
            try FileHandle.standardOutput.write(contentsOf: data)
            Darwin.exit(0)
        } catch {
            DocumentStatisticsCommand.fail(error)
        }
    }
}
