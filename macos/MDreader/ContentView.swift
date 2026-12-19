import SwiftUI
import AppKit

private struct ContentErrorAlert: Identifiable {
    let id = UUID()
    let title: String
    let message: String
}

struct ContentView: View {
    let initialDocID: UUID?
    var launch: DocumentLaunch? = nil
    @Environment(\.mdRepository) private var repository
    @Environment(\.mdZoomStore) private var zoomStore
    @Environment(\.mdThemeStore) private var themeStore
    @Environment(\.mdSessionStore) private var sessionStore
    @Environment(\.openWindow) private var openWindow
    @EnvironmentObject private var settingsStore: SettingsStore
    @Environment(\.colorScheme) private var systemColorScheme
    @StateObject private var model = ReaderModel()
    @StateObject private var search = DocumentSearch()
    @State private var restoreTabIDs: [UUID] = []
    @State private var didRestoreTabs = false
    @State private var errorAlert: ContentErrorAlert?
    @State private var copyConfirmation: UUID?
    @State private var didInitialize = false
    @State private var ownsLaunch = false
    @State private var draft: MarkdownDraft?

    var body: some View {
        NavigationSplitView {
            SidebarView()
        } detail: {
            ZStack(alignment: .topLeading) {
                MarkdownWebView(
                    markdown: model.markdown,
                    isDark: model.isDark,
                    baseDir: model.currentSourceURL?.deletingLastPathComponent(),
                    zoom: model.zoom,
                    scrollRequest: model.scrollRequest,
                    exportRequest: model.exportRequest,
                    pdfFilename: model.suggestedPDFFilename,
                    returnRequest: model.returnRequest,
                    search: search,
                    statistics: model.statistics,
                    onDropFile: { openDocument($0) },
                    onDropText: { model.openText($0, named: $1) },
                    onOutline: { model.outline = $0 },
                    onActiveHeading: { model.activeHeadingIndex = $0 },
                    onRendererReload: {
                        model.reloadCurrentSource()
                        return model.markdown
                    },
                    onCommandScroll: { delta in
                        if delta > 0 { model.zoomIn() } else { model.zoomOut() }
                    },
                    onNavigatedAway: { model.navigatedAway = $0 },
                    onOpenLocalURL: { openLocalURL($0) }
                )

                if model.navigatedAway {
                Button {
                    model.goBackToDocument()
                } label: {
                    Label("返回文档", systemImage: "chevron.left")
                }
                .buttonStyle(.borderedProminent)
                .padding(10)
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                if search.isPresented && !model.navigatedAway {
                    DocumentSearchBar(search: search)
                }
            }
            .navigationTitle(model.title)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    if !model.navigatedAway {
                        DocumentStatisticsView(statistics: model.statistics)
                    }
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    Button { search.show() } label: {
                        Label("在文档中查找", systemImage: "magnifyingglass")
                    }
                    .help("在文档中查找（⌘F）")
                    .disabled(model.navigatedAway)
                    Button { model.zoomOut() } label: { Image(systemName: "minus") }
                        .keyboardShortcut("-", modifiers: .command)
                        .disabled(model.zoom <= 0.3)
                    Text("\(Int((model.zoom * 100).rounded()))%")
                        .monospacedDigit()
                        .frame(minWidth: 44)
                        .foregroundStyle(.secondary)
                    Button { model.zoomIn() } label: { Image(systemName: "plus") }
                        .keyboardShortcut("+", modifiers: .command)
                        .disabled(model.zoom >= 3.0)
                    Button { model.resetZoom() } label: { Image(systemName: "1.magnifyingglass") }
                        .keyboardShortcut("0", modifiers: .command)
                        .disabled(model.zoom == 1.0)

                    Divider()

                    Button { presentSaveAsPanel() } label: {
                        Label("另存为…", systemImage: "square.and.arrow.down")
                    }
                    .keyboardShortcut("s", modifiers: [.command, .shift])
                    Button { model.exportPDF() } label: {
                        Label("导出 PDF", systemImage: "doc.richtext")
                    }
                    Button { editDocument() } label: {
                        Label("编辑", systemImage: "pencil")
                    }
                    .disabled(!model.canEdit)
                    .help(model.externalEditor.map { "用 \($0) 编辑" } ?? "编辑 Markdown 原文")
                    sourcePathButtons

                    Divider()

                    Button { model.toggleTheme() } label: {
                        Label(model.isDark ? "浅色" : "深色", systemImage: model.isDark ? "sun.max" : "moon")
                    }
                }
            }
        }
        // Chrome tracks the rendered doc's dark flag (model.isDark), so the window chrome stays in
        // sync with the body — pinned docs recolor the whole window, not just the WebView.
        .preferredColorScheme(model.isDark ? .dark : .light)
        .environmentObject(model)
        .focusedSceneValue(\.documentSearch, model.navigatedAway || draft != nil ? nil : search)
        .background {
            DocumentWindowProbe { window in
                model.documentWindow = window
                WindowTabber.register(
                    window: window,
                    documentID: model.currentDocID ?? initialDocID,
                    onClose: { sessionStore?.closeWindow(model.windowSessionID) },
                    onActivate: { sessionStore?.selectWindow(model.windowSessionID) }
                )
                restoreTabsIfReady()
                if ownsLaunch { launch?.attach(to: window) }
            }
        }
        .onAppear {
            guard !didInitialize else { return }
            didInitialize = true
            model.repository = repository
            model.zoomStore = zoomStore
            model.themeStore = themeStore
            model.sessionStore = sessionStore
            model.settings = settingsStore
            model.systemDark = (systemColorScheme == .dark)
            model.refreshDocs()
            if let command = launch?.claim() {
                ownsLaunch = true
                if let window = model.documentWindow { launch?.attach(to: window) }
                // The explicit CLI document takes precedence over our saved-session plan.
                _ = sessionStore?.claimRestorePlan(validDocumentIDs: Set(model.docs.map(\.id)))
                guard openDocument(command.fileURL) else { return }
                switch command.action {
                case .find(let keyword):
                    search.query = keyword
                    search.show()
                case .edit:
                    draft = model.makeDraft()
                }
            } else if let id = initialDocID, let doc = model.docs.first(where: { $0.id == id }) {
                model.openCached(doc)
            } else if initialDocID == nil {
                restoreSession()
            }
        }
        .onChange(of: model.currentDocID) { _, documentID in
            search.refresh()
            guard let window = model.documentWindow else { return }
            WindowTabber.updateDocumentID(documentID, for: window)
        }
        .onChange(of: model.navigatedAway) { _, away in
            if away { search.close() }
        }
        .onChange(of: systemColorScheme) { _, newScheme in
            model.setSystemDark(newScheme == .dark)
        }
        .onChange(of: settingsStore.settings.themePref) { _, _ in
            model.reapplyThemeIfUnpinned()
        }
        .onOpenURL { url in openDocument(url) }
        .sheet(item: $draft) { document in
            MarkdownEditor(draft: document) { text, url in
                try model.saveEdit(text, draft: document, to: url)
            }
        }
        .alert(item: $errorAlert) { error in
            Alert(
                title: Text(error.title),
                message: Text(error.message),
                dismissButton: .cancel(Text("好"))
            )
        }
    }

    @discardableResult
    private func openDocument(_ url: URL) -> Bool {
        guard model.open(url) else {
            errorAlert = ContentErrorAlert(title: "无法读取 Markdown", message: url.path)
            return false
        }
        return true
    }

    private func editDocument() {
        guard let editor = model.externalEditor, let url = model.currentSourceURL else {
            draft = model.makeDraft()
            return
        }
        do {
            try Process.run(URL(fileURLWithPath: "/usr/bin/open"), arguments: ["-a", editor, url.path]) {
                process in
                guard process.terminationStatus != 0 else { return }
                DispatchQueue.main.async {
                    errorAlert = ContentErrorAlert(
                        title: "无法用 \(editor) 打开文件",
                        message: "请检查设置中的应用名称，或留空以使用内置编辑器。\n\(url.path)"
                    )
                }
            }
        } catch {
            errorAlert = ContentErrorAlert(title: "无法启动编辑器", message: error.localizedDescription)
        }
    }

    @ViewBuilder
    private var sourcePathButtons: some View {
        let path = model.sourcePathForActions
        let unavailable = model.navigatedAway ? "请先返回文档" : "当前文档没有源文件路径"
        Button {
            switch LibraryPathActions.copyPath(for: path) {
            case .success:
                copyConfirmation = UUID()
            case .failure(let error):
                errorAlert = ContentErrorAlert(title: "无法复制路径", message: error.localizedDescription)
            }
        } label: {
            Label("复制绝对路径", systemImage: copyConfirmation == nil ? "doc.on.doc" : "checkmark")
        }
        .disabled(path == nil)
        .help(path.map { "复制绝对路径\n\($0)" } ?? unavailable)
        .onChange(of: path) { copyConfirmation = nil }
        .task(id: copyConfirmation) {
            guard copyConfirmation != nil else { return }
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { copyConfirmation = nil }
        }

        Button {
            Task {
                if case .failure(let error) = await LibraryPathActions.openInITerm(for: path) {
                    errorAlert = ContentErrorAlert(
                        title: "无法打开 iTerm2", message: error.localizedDescription
                    )
                }
            }
        } label: {
            Label("在 iTerm2 中打开所在目录", systemImage: "terminal")
        }
        .disabled(path == nil)
        .help(path.map { "在 iTerm2 中打开所在目录\n\(($0 as NSString).deletingLastPathComponent)" } ?? unavailable)
    }

    private func presentSaveAsPanel() {
        let panel = NSSavePanel.markdown(filename: model.suggestedMarkdownFilename)
        panel.message = "将当前显示的 Markdown 原文保存为副本"

        let completion: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try model.saveCurrentMarkdown(to: url)
            } catch {
                errorAlert = ContentErrorAlert(
                    title: "无法保存 Markdown",
                    message: error.localizedDescription
                )
            }
        }

        if let window = model.documentWindow {
            panel.beginSheetModal(for: window, completionHandler: completion)
        } else {
            completion(panel.runModal())
        }
    }

    private func openLocalURL(_ url: URL) {
        guard FileManager.default.fileExists(atPath: url.path) else {
            errorAlert = ContentErrorAlert(
                title: "无法打开链接",
                message: "找不到文件：\n\(url.path)"
            )
            return
        }

        if ReaderModel.isMarkdownURL(url) {
            do {
                let id = try model.cacheLinkedMarkdown(at: url)
                WindowTabber.openDocAsTab(
                    id: id,
                    source: model.documentWindow,
                    using: openWindow
                )
            } catch {
                errorAlert = ContentErrorAlert(
                    title: "无法打开 Markdown",
                    message: "\(url.path)\n\n\(error.localizedDescription)"
                )
            }
            return
        }

        guard NSWorkspace.shared.open(url) else {
            errorAlert = ContentErrorAlert(
                title: "无法打开链接",
                message: "macOS 没有可用于打开此文件的应用：\n\(url.path)"
            )
            return
        }
    }

    private func restoreSession() {
        let validIDs = Set(model.docs.map(\.id))
        guard let plan = sessionStore?.claimRestorePlan(validDocumentIDs: validIDs) else {
            model.restoreLastDoc()
            return
        }
        let primaryID = plan.selectedDocID ?? plan.openDocIDs.first
        if let primaryID, let doc = model.docs.first(where: { $0.id == primaryID }) {
            model.openCached(doc)
        }
        restoreTabIDs = plan.openDocIDs.filter { $0 != primaryID }
        DispatchQueue.main.async { restoreTabsIfReady() }
    }

    private func restoreTabsIfReady() {
        guard !didRestoreTabs, !restoreTabIDs.isEmpty,
              let source = model.documentWindow else { return }
        didRestoreTabs = true
        for id in restoreTabIDs {
            WindowTabber.openDocAsTab(id: id, source: source, using: openWindow)
        }
    }

}
