import Foundation
import AppKit

enum ReaderModelError: LocalizedError {
    case repositoryUnavailable

    var errorDescription: String? {
        switch self {
        case .repositoryUnavailable:
            return "文档库尚未初始化，请稍后重试"
        }
    }
}

final class ReaderModel: ObservableObject {
    static let markdownExtensions: Set<String> = ["md", "markdown", "mdown", "mkd", "mkdown"]
    static let sampleMarkdown: String = {
        guard let url = Bundle.main.url(forResource: "sample", withExtension: "md", subdirectory: "shared"),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            return "# MDreader\n\n无法加载样例文档。"
        }
        return text
    }()

    @Published var markdown: String = ReaderModel.sampleMarkdown {
        didSet {
            statistics.updateMarkdown(markdown)
            if oldValue != markdown { resetOutline() }
        }
    }
    let statistics = DocumentStatistics(markdown: ReaderModel.sampleMarkdown)
    @Published var isDark: Bool = false
    @Published var title: String = "MDreader"
    @Published var docs: [DocInfo] = []
    @Published var query: String = ""
    @Published var selectedDocID: UUID?
    @Published var outline: [OutlineItem] = []
    @Published var activeHeadingIndex: Int? = nil
    @Published var scrollRequest: OutlineNavigationRequest? = nil
    @Published var zoom: Double = 1.0
    // Keep the path from this open, even if the cached file is gone. Equal content
    // can share a library ID across distinct paths, including a pathless text drop.
    @Published private var source: (url: URL?, available: Bool) = (nil, false) {
        willSet {
            if !newValue.available || newValue.url?.path != source.url?.path { teardownWatcher() }
        }
    }
    var currentSourceURL: URL? { source.available ? source.url : nil }
    var sourcePathForActions: String? {
        navigatedAway ? nil : source.url?.path
    }
    @Published var exportRequest: Int = 0
    @Published var returnRequest: Int = 0
    @Published var navigatedAway: Bool = false

    /// UUID of the cached doc backing whatever is currently displayed, regardless
    /// of how it was opened (file, drag-drop, or library). `nil` for the bundled
    /// sample or drag-dropped text with no source. Drives source-change tracking.
    @Published private(set) var currentDocID: UUID?
    weak var documentWindow: NSWindow?
    let windowSessionID = UUID()
    var repository: DocRepository?
    var zoomStore: ZoomStore?
    var themeStore: ThemeStore?
    var sessionStore: SessionStore?
    var settings: SettingsStore?
    /// Live OS color scheme, pushed in by ContentView; used only when the global pref is `.system`
    /// and the current doc has no per-doc override.
    var systemDark: Bool = false

    /// Per-window source watcher; observes `currentSourceURL` for external edits.
    private var sourceWatcher: SourceFileWatcher?
    private var nextOutlineNavigationID: UInt64 = 0

    /// Builds the watcher for a given path. Overridable so tests can disable live
    /// file watching (the production default arms a real `DispatchSource`).
    var sourceWatcherFactory: (String) -> SourceFileWatcher? = { SourceFileWatcher(path: $0) }

    init(repository: DocRepository? = nil) {
        self.repository = repository
    }

    deinit {
        // `SourceFileWatcher` hops to its own queue on cancel, so this is safe from
        // any thread (e.g. the SwiftUI teardown path).
        sourceWatcher?.cancel()
    }

    func loadSample() {
        markdown = Self.sampleMarkdown
        title = "MDreader"
        currentDocID = nil
        sessionStore?.setDocument(nil, for: windowSessionID)
        source = (nil, false)
        scrollRequest = nil
        restoreZoom()
        restoreTheme()
    }

    func refreshDocs() {
        docs = repository?.all() ?? []
    }

    var filteredDocs: [DocInfo] {
        let q = query.lowercased()
        guard !q.isEmpty else { return docs }
        return docs.filter { $0.title.lowercased().contains(q) }
    }

    @discardableResult
    func open(_ url: URL) -> Bool {
        guard url.isFileURL, let text = try? String(contentsOf: url, encoding: .utf8) else { return false }
        applyText(text, named: url.lastPathComponent, sourceURI: url.path, sourceURL: url)
        return true
    }

    func openText(_ text: String, named: String, sourceURI: String? = nil) {
        let ext = (named as NSString).pathExtension.lowercased()
        guard Self.markdownExtensions.contains(ext) else { return }
        applyText(text, named: named, sourceURI: sourceURI, sourceURL: nil)
    }

    static func isMarkdownURL(_ url: URL) -> Bool {
        markdownExtensions.contains(url.pathExtension.lowercased())
    }

    func cacheLinkedMarkdown(at url: URL) throws -> UUID {
        let text = try String(contentsOf: url, encoding: .utf8)
        guard let repository else { throw ReaderModelError.repositoryUnavailable }
        let title = url.deletingPathExtension().lastPathComponent
        let id = repository.cache(title: title, markdown: text, sourceURI: url.path)
        refreshDocs()
        return id
    }

    private func applyText(_ text: String, named: String, sourceURI: String?, sourceURL: URL?) {
        markdown = text
        title = (named as NSString).deletingPathExtension
        let cachedID = repository?.cache(title: title, markdown: text, sourceURI: sourceURI)
        currentDocID = cachedID
        sessionStore?.setDocument(cachedID, for: windowSessionID)
        source = (sourceURL?.standardizedFileURL ?? LibraryPathActions.sourceURL(for: sourceURI), sourceURL != nil)
        refreshDocs()
        scrollRequest = nil
        restoreZoom()
        rebuildWatcherIfNeeded()
        restoreTheme()
    }

    func openCached(_ doc: DocInfo) {
        let refreshed = repository?.refreshFromSource(id: doc.id) ?? false
        guard let text = repository?.loadContent(id: doc.id) else { return }
        markdown = text
        title = doc.title
        selectedDocID = doc.id
        currentDocID = doc.id
        let url = LibraryPathActions.sourceURL(for: doc.sourceURI)
        source = (url, url.map { FileManager.default.fileExists(atPath: $0.path) } ?? false)
        scrollRequest = nil
        restoreZoom()
        restoreTheme()
        sessionStore?.setDocument(doc.id, for: windowSessionID)
        if refreshed { refreshDocs() }
        rebuildWatcherIfNeeded()
    }

    /// Manually forces a re-read of the original file for `doc`, then displays it.
    func refreshDoc(_ doc: DocInfo) {
        repository?.refreshFromSource(id: doc.id)
        refreshDocs()
        if let latest = docs.first(where: { $0.id == doc.id }) {
            openCached(latest)
        }
    }

    /// Restores the last-opened document on a normal launch; clears the record if
    /// the stored doc no longer exists. Invoked only when no explicit doc is requested.
    func restoreLastDoc() {
        guard let id = sessionStore?.lastDocID else { return }
        if let doc = docs.first(where: { $0.id == id }) {
            openCached(doc)
        } else {
            sessionStore?.setLastDocID(nil)
        }
    }

    func deleteDoc(id: UUID) {
        repository?.delete(id: id)
        if selectedDocID == id { selectedDocID = nil }
        if currentDocID == id {
            currentDocID = nil
            sessionStore?.setDocument(nil, for: windowSessionID)
            source = (nil, false)
        }
        refreshDocs()
    }

    func toggleFavorite(id: UUID) {
        guard let doc = docs.first(where: { $0.id == id }) else { return }
        repository?.setFavorite(id: id, favorite: !doc.favorite)
        refreshDocs()
    }

    func jumpToHeading(_ index: Int) {
        nextOutlineNavigationID &+= 1
        scrollRequest = OutlineNavigationRequest(
            id: nextOutlineNavigationID,
            headingIndex: index
        )
    }

    func zoomIn() { zoom = min(zoom * 1.1, 3.0); saveZoom() }
    func zoomOut() { zoom = max(zoom / 1.1, 0.3); saveZoom() }
    func resetZoom() { zoom = 1.0; saveZoom() }

    func exportPDF() {
        exportRequest += 1
    }

    var suggestedPDFFilename: String {
        Self.pdfFilename(sourceURL: source.url, title: title)
    }

    static func pdfFilename(sourceURL: URL?, title: String) -> String {
        let base = sourceURL?.deletingPathExtension().lastPathComponent
            ?? (markdownFilename(for: title) as NSString).deletingPathExtension
        return base + ".pdf"
    }

    var suggestedMarkdownFilename: String {
        Self.markdownFilename(for: title)
    }

    static func markdownFilename(for title: String) -> String {
        let invalidCharacters = CharacterSet(charactersIn: "/:")
        let sanitized = title
            .components(separatedBy: invalidCharacters)
            .joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let base = sanitized.isEmpty ? "MDreader" : sanitized
        return base.lowercased().hasSuffix(".md") ? base : "\(base).md"
    }

    func saveCurrentMarkdown(to url: URL) throws {
        try markdown.write(to: url, atomically: true, encoding: .utf8)
    }

    func goBackToDocument() {
        returnRequest += 1
    }

    var externalEditor: String? {
        guard currentSourceURL != nil, let name = settings?.settings.editorCommand
            .trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return nil }
        return name
    }

    var canEdit: Bool { !navigatedAway }

    func makeDraft() -> MarkdownDraft {
        MarkdownDraft(
            documentID: currentDocID, sourceURL: currentSourceURL,
            filename: currentSourceURL?.lastPathComponent ?? suggestedMarkdownFilename,
            original: markdown
        )
    }

    func saveEdit(_ text: String, draft: MarkdownDraft, to url: URL) throws {
        try draft.write(text, to: url)
        // A Finder open can change the reader underneath the editor sheet.
        guard currentDocID == draft.documentID, currentSourceURL == draft.sourceURL else { return }
        let cached = docs.first { $0.id == currentDocID }
        if currentSourceURL == url,
           LibraryPathActions.displayPath(for: cached?.sourceURI) == url.path {
            reloadCurrentSource()
        } else {
            // A saved copy or an equal-content file with a different source needs its own entry.
            open(url)
        }
    }

    // MARK: - Source change tracking

    /// Synchronously re-reads the current source for an explicit WebView reload.
    /// This is intentionally independent of the file watcher: DispatchSource can
    /// coalesce or miss an editor's replacement event, but a user-requested reload
    /// must always consult the source file as the authority.
    @discardableResult
    func reloadCurrentSource() -> Bool {
        guard let url = currentSourceURL,
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            return false
        }

        if let id = currentDocID {
            repository?.refreshFromSource(id: id)
        }
        guard text != markdown else { return false }

        markdown = text
        refreshDocs()
        return true
    }

    /// Arms a watcher on `currentSourceURL` (if any). Called from the open paths.
    private func rebuildWatcherIfNeeded() {
        teardownWatcher()
        guard let url = currentSourceURL else { return }
        guard let watcher = sourceWatcherFactory(url.path) else { return }
        watcher.onChange = { [weak self] in self?.sourceDidChange() }
        watcher.onCancel = { [weak self] in
            // Source vanished (deleted/moved away). Drop the watcher so we don't
            // leak; the displayed snapshot stays as-is.
            DispatchQueue.main.async { self?.sourceWatcher = nil }
        }
        sourceWatcher = watcher
    }

    private func teardownWatcher() {
        sourceWatcher?.cancel()
        sourceWatcher = nil
    }

    /// Invoked on the watcher's queue when the current source file changes on disk.
    /// Re-reads via the (idempotent, hash-gated) `refreshFromSource`, then hops to
    /// main to update the displayed content without disturbing scroll/zoom/outline.
    private func sourceDidChange() {
        guard let id = currentDocID, let repo = repository else { return }
        guard repo.refreshFromSource(id: id) else { return } // unchanged / unreadable
        DispatchQueue.main.async { [weak self] in
            guard let self, self.currentDocID == id,
                  let text = repo.loadContent(id: id) else { return }
            self.markdown = text
            self.refreshDocs()
        }
    }

    private func restoreZoom() {
        let hash = ContentHash.sha256Hex(markdown)
        zoom = zoomStore?.zoom(for: hash) ?? 1.0
    }

    private func saveZoom() {
        guard let store = zoomStore else { return }
        let hash = ContentHash.sha256Hex(markdown)
        store.setZoom(zoom, for: hash)
    }

    // MARK: - Theme

    /// Pure decision rule (unit-tested): a per-doc override wins; otherwise the global default,
    /// where `.system` follows the OS color scheme.
    static func resolveDark(perDoc: Bool?, pref: ThemePref, systemDark: Bool) -> Bool {
        if let d = perDoc { return d }
        switch pref {
        case .system: return systemDark
        case .light: return false
        case .dark: return true
        }
    }

    private var currentThemePref: ThemePref {
        settings?.settings.themePref ?? .system
    }

    /// Recompute isDark from persisted state. Call after any content change (open/drop/sample) so
    /// the displayed theme matches the decision rule.
    func restoreTheme() {
        let hash = ContentHash.sha256Hex(markdown)
        let perDoc = themeStore?.isDark(forHash: hash)
        isDark = Self.resolveDark(perDoc: perDoc, pref: currentThemePref, systemDark: systemDark)
    }

    /// Toolbar toggle: flip this doc's theme and persist the override so it sticks on reopen.
    func toggleTheme() {
        let newDark = !isDark
        let hash = ContentHash.sha256Hex(markdown)
        if !hash.isEmpty {
            themeStore?.setDark(newDark, forHash: hash)
        }
        isDark = newDark
    }

    /// Push the live OS color scheme into the model; docs without a per-doc override re-follow it.
    func setSystemDark(_ dark: Bool) {
        systemDark = dark
        reapplyThemeIfUnpinned()
    }

    /// When the global pref changes, docs WITHOUT an override re-follow; docs WITH one keep it.
    func reapplyThemeIfUnpinned() {
        let hash = ContentHash.sha256Hex(markdown)
        if themeStore?.isDark(forHash: hash) != nil { return }
        isDark = Self.resolveDark(perDoc: nil, pref: currentThemePref, systemDark: systemDark)
    }

    private func resetOutline() {
        outline = []
        activeHeadingIndex = nil
        scrollRequest = nil
    }
}
