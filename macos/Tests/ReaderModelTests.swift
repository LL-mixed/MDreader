import XCTest
import SwiftData
@testable import MDreader

final class ReaderModelTests: XCTestCase {
    func testLoadSampleSetsDefaultContent() {
        let model = ReaderModel()
        model.loadSample()
        XCTAssertFalse(model.markdown.isEmpty)
        XCTAssertEqual(model.title, "MDreader")
    }

    func testOpenReadsFileContentAndTitle() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("note.md")
        let body = "# Title\n\nbody text"
        try body.write(to: url, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: dir) }

        let model = makeModel()
        model.open(url)
        XCTAssertEqual(model.markdown, body)
        XCTAssertEqual(model.title, "note")
    }

    func testCachingLinkedMarkdownPreservesCurrentDocument() throws {
        let (repo, session) = try makeRepo()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let currentURL = dir.appendingPathComponent("current.md")
        let linkedURL = dir.appendingPathComponent("linked.markdown")
        try "# Current".write(to: currentURL, atomically: true, encoding: .utf8)
        try "# Linked".write(to: linkedURL, atomically: true, encoding: .utf8)
        let model = makeModel(repository: repo, session: session)
        model.open(currentURL)
        let currentID = try XCTUnwrap(model.currentDocID)

        let linkedID = try model.cacheLinkedMarkdown(at: linkedURL)

        XCTAssertNotEqual(linkedID, currentID)
        XCTAssertEqual(model.currentDocID, currentID)
        XCTAssertEqual(model.currentSourceURL, currentURL)
        XCTAssertEqual(model.markdown, "# Current")
        XCTAssertEqual(repo.loadContent(id: linkedID), "# Linked")
        XCTAssertEqual(repo.all().first(where: { $0.id == linkedID })?.sourceURI, linkedURL.path)
    }

    func testMarkdownLinkExtensionsMatchOpenTextSupport() {
        for ext in ["md", "markdown", "mdown", "mkd", "mkdown", "MD"] {
            XCTAssertTrue(ReaderModel.isMarkdownURL(URL(fileURLWithPath: "/tmp/doc.\(ext)")))
        }
        XCTAssertFalse(ReaderModel.isMarkdownURL(URL(fileURLWithPath: "/tmp/doc.txt")))
    }

    func testZoomInCapsAtMax() {
        let model = ReaderModel()
        model.zoom = 2.9
        model.zoomIn()
        XCTAssertEqual(model.zoom, 3.0, accuracy: 0.001)
    }

    func testZoomOutFloorsAtMin() {
        let model = ReaderModel()
        model.zoom = 0.32
        model.zoomOut()
        XCTAssertEqual(model.zoom, 0.3, accuracy: 0.001)
    }

    func testResetZoom() {
        let model = ReaderModel()
        model.zoom = 2.0
        model.resetZoom()
        XCTAssertEqual(model.zoom, 1.0)
    }

    func testRepeatedOutlineClickCreatesDistinctNavigationRequests() throws {
        let model = ReaderModel()

        model.jumpToHeading(9)
        let first = try XCTUnwrap(model.scrollRequest)
        model.jumpToHeading(9)
        let second = try XCTUnwrap(model.scrollRequest)

        XCTAssertEqual(first.headingIndex, 9)
        XCTAssertEqual(second.headingIndex, 9)
        XCTAssertNotEqual(first.id, second.id)
    }

    func testOutlineNavigationIDRemainsUniqueAfterDocumentReset() throws {
        let model = ReaderModel()
        model.jumpToHeading(6)
        let beforeReset = try XCTUnwrap(model.scrollRequest)

        model.loadSample()
        XCTAssertNil(model.scrollRequest)
        model.jumpToHeading(6)
        let afterReset = try XCTUnwrap(model.scrollRequest)

        XCTAssertEqual(afterReset.headingIndex, beforeReset.headingIndex)
        XCTAssertNotEqual(afterReset.id, beforeReset.id)
    }

    func testRepeatedTextAndSampleOpenPreserveOutlineAndActiveHeading() {
        let model = makeModel()
        let items = [OutlineItem(index: 0, level: 1, text: "Title")]
        model.openText("# Title", named: "first.md")
        model.outline = items
        model.activeHeadingIndex = 0
        model.jumpToHeading(0)

        model.openText("# Title", named: "copy.md")

        XCTAssertEqual(model.outline, items)
        XCTAssertEqual(model.activeHeadingIndex, 0)
        XCTAssertNil(model.scrollRequest)
        model.loadSample()
        model.outline = items
        model.activeHeadingIndex = 0
        model.loadSample()
        XCTAssertEqual(model.outline, items)
        XCTAssertEqual(model.activeHeadingIndex, 0)
    }

    func testRepeatedFileOpenPreservesOutline() throws {
        let model = makeModel()
        let firstURL = try writeSource("first.md", "# Title")
        let secondURL = try writeSource("copy.md", "# Title")
        let items = [OutlineItem(index: 0, level: 1, text: "Title")]
        model.open(firstURL)
        model.outline = items
        model.activeHeadingIndex = 0

        model.open(firstURL)
        XCTAssertEqual(model.outline, items)
        XCTAssertEqual(model.activeHeadingIndex, 0)
        model.open(secondURL)
        XCTAssertEqual(model.currentSourceURL, secondURL)
        XCTAssertEqual(model.outline, items)
        XCTAssertEqual(model.activeHeadingIndex, 0)
    }

    func testCachedReopenAndUnchangedSourceRefreshPreserveOutline() throws {
        let (repo, session) = try makeRepo()
        let url = try writeSource("note.md", "# Title")
        let model = makeModel(repository: repo, session: session)
        model.open(url)
        let doc = try XCTUnwrap(model.docs.first)
        let items = [OutlineItem(index: 0, level: 1, text: "Title")]
        model.outline = items
        model.activeHeadingIndex = 0

        model.openCached(doc)
        XCTAssertEqual(model.outline, items)
        XCTAssertEqual(model.activeHeadingIndex, 0)
        model.refreshDoc(doc)
        XCTAssertEqual(model.outline, items)
        XCTAssertEqual(model.activeHeadingIndex, 0)
        XCTAssertFalse(model.reloadCurrentSource())
        XCTAssertEqual(model.outline, items)
    }

    func testChangedMarkdownInvalidatesOutlineAndNavigation() {
        let model = makeModel()
        model.openText("# Old", named: "note.md")
        model.outline = [OutlineItem(index: 0, level: 1, text: "Old")]
        model.activeHeadingIndex = 0
        model.jumpToHeading(0)

        model.markdown = "# New"

        XCTAssertTrue(model.outline.isEmpty)
        XCTAssertNil(model.activeHeadingIndex)
        XCTAssertNil(model.scrollRequest)
    }

    func testMarkdownFilenameSanitizesTitleAndAddsExtension() {
        XCTAssertEqual(ReaderModel.markdownFilename(for: "  报告:第一/版  "), "报告-第一-版.md")
        XCTAssertEqual(ReaderModel.markdownFilename(for: "notes.MD"), "notes.MD")
        XCTAssertEqual(ReaderModel.markdownFilename(for: "  "), "MDreader.md")
    }

    func testPathActionsAndPDFNameUseTheCurrentTabEvenWhenContentIsShared() throws {
        let (repo, session) = try makeRepo()
        let first = makeModel(repository: repo, session: session)
        let second = makeModel(repository: repo, session: session)
        let a = try writeSource("one.md", "# Shared")
        let b = try writeSource("报告 v1.2.MARKDOWN", "# Shared")
        first.open(a)
        second.open(b)
        XCTAssertEqual(first.currentDocID, second.currentDocID)
        XCTAssertEqual(first.sourcePathForActions, a.path)
        XCTAssertEqual(second.sourcePathForActions, b.path)
        XCTAssertEqual(second.suggestedPDFFilename, "报告 v1.2.pdf")
        second.navigatedAway = true
        XCTAssertNil(second.sourcePathForActions)
        second.navigatedAway = false
        second.openText("# Shared", named: "draft.v2.md")
        XCTAssertNil(second.sourcePathForActions)
        XCTAssertEqual(second.suggestedPDFFilename, "draft.v2.pdf")
        second.loadSample()
        XCTAssertNil(second.sourcePathForActions)
        XCTAssertEqual(second.suggestedPDFFilename, "MDreader.pdf")
    }

    func testCachedPathAndPDFNameSurviveMissingSource() throws {
        let (repo, session) = try makeRepo()
        let model = makeModel(repository: repo, session: session)
        let path = "/missing/Stored Name.v3.md"
        repo.cache(title: "Display title", markdown: "# Hello", sourceURI: path)
        model.openCached(try XCTUnwrap(repo.all().first))
        XCTAssertNil(model.currentSourceURL)
        XCTAssertEqual(model.sourcePathForActions, path)
        XCTAssertEqual(model.suggestedPDFFilename, "Stored Name.v3.pdf")
    }

    func testSaveCurrentMarkdownWritesUTF8CopyWithoutChangingSource() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let sourceURL = dir.appendingPathComponent("source.md")
        let targetURL = dir.appendingPathComponent("copy.md")
        let body = "# 标题\n\nUTF-8: café 🚀\n"
        try body.write(to: sourceURL, atomically: true, encoding: .utf8)

        let model = makeModel()
        model.open(sourceURL)
        let originalSourceURL = model.currentSourceURL
        model.markdown = body

        try model.saveCurrentMarkdown(to: targetURL)

        XCTAssertEqual(try Data(contentsOf: targetURL), Data(body.utf8))
        XCTAssertEqual(model.currentSourceURL, originalSourceURL)
        XCTAssertEqual(model.title, "source")
    }

    func testEditorDefaultsToBuiltInAndHonorsConfiguredAppOnlyForFiles() throws {
        let url = try writeSource("report.md", "# Original")
        let dir = url.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: dir) }
        let model = makeModel()
        model.settings = SettingsStore(directory: dir)
        model.open(url)
        XCTAssertTrue(model.canEdit)
        XCTAssertNil(model.externalEditor)
        model.settings?.settings.editorCommand = "  "
        XCTAssertNil(model.externalEditor)
        model.settings?.settings.editorCommand = "Example Editor"
        XCTAssertEqual(model.externalEditor, "Example Editor")
        model.navigatedAway = true
        XCTAssertFalse(model.canEdit)
        model.navigatedAway = false
        model.loadSample()
        XCTAssertTrue(model.canEdit)
        XCTAssertNil(model.externalEditor)
    }

    func testEditWritesUTF8AndRefreshesReadingViewAndCacheInPlace() throws {
        let (repo, session) = try makeRepo()
        let model = makeModel(repository: repo, session: session)
        let url = try writeSource("draft.md", "# Original")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        model.open(url)
        model.zoomIn()
        let id = try XCTUnwrap(model.currentDocID)
        let draft = model.makeDraft()
        XCTAssertEqual(draft.original, "# Original")
        XCTAssertEqual(draft.sourceURL, url)
        let changed = "# 新标题\n\n- [x] \"quote\" -- code\n"
        try model.saveEdit(changed, draft: draft, to: url)
        XCTAssertEqual(try Data(contentsOf: url), Data(changed.utf8))
        XCTAssertEqual(model.markdown, changed)
        XCTAssertEqual(model.currentDocID, id)
        XCTAssertEqual(model.currentSourceURL, url)
        XCTAssertEqual(model.zoom, 1.1)
        XCTAssertEqual(repo.loadContent(id: id), changed)
        XCTAssertEqual(repo.all().count, 1)
        XCTAssertEqual(session.lastDocID, id)
    }

    func testEditingUTF8BOMPreservesOneMarkerAndKeepsItOutOfTheCache() throws {
        let (repo, session) = try makeRepo()
        let model = makeModel(repository: repo, session: session)
        let url = try writeSource("note.md", "\u{FEFF}# Original\n")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        XCTAssertTrue(model.open(url))
        let id = try XCTUnwrap(model.currentDocID)
        let draft = model.makeDraft()
        XCTAssertEqual(draft.original, "# Original\n")
        let changed = "# 新标题\n"
        try model.saveEdit(changed, draft: draft, to: url)
        let expected = Data([0xEF, 0xBB, 0xBF]) + Data(changed.utf8)
        XCTAssertEqual(try Data(contentsOf: url), expected)
        XCTAssertEqual(model.markdown, changed)
        XCTAssertEqual(repo.loadContent(id: id), changed)
        try model.saveEdit(changed, draft: model.makeDraft(), to: url)
        XCTAssertEqual(try Data(contentsOf: url), expected)
    }

    func testBOMDraftDetectsExternalChangesAndPreservesBOMWhenSavingACopy() throws {
        let model = makeModel()
        let url = try writeSource("note.md", "\u{FEFF}Original")
        let dir = url.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: dir) }
        XCTAssertTrue(model.open(url))
        let draft = model.makeDraft()
        for external in ["Original", "\u{FEFF}External"] {
            try Data(external.utf8).write(to: url)
            XCTAssertThrowsError(try model.saveEdit("Local", draft: draft, to: url)) {
                XCTAssertTrue($0 is MarkdownDraft.Conflict)
            }
            XCTAssertEqual(try Data(contentsOf: url), Data(external.utf8))
        }
        let copy = dir.appendingPathComponent("copy.md")
        try model.saveEdit("Local", draft: draft, to: copy)
        XCTAssertEqual(try Data(contentsOf: copy), Data("\u{FEFF}Local".utf8))
        XCTAssertEqual(model.markdown, "Local")
    }

    func testEditingEqualContentDoesNotWriteToTheOtherSourceOrItsCache() throws {
        let (repo, session) = try makeRepo()
        let model = makeModel(repository: repo, session: session)
        let first = try writeSource("first.md", "shared")
        let second = try writeSource("second.md", "shared")
        defer {
            try? FileManager.default.removeItem(at: first.deletingLastPathComponent())
            try? FileManager.default.removeItem(at: second.deletingLastPathComponent())
        }
        model.open(first)
        let firstID = try XCTUnwrap(model.currentDocID)
        model.open(second)
        try model.saveEdit("second only", draft: model.makeDraft(), to: second)
        XCTAssertEqual(try String(contentsOf: first, encoding: .utf8), "shared")
        XCTAssertEqual(repo.loadContent(id: firstID), "shared")
        XCTAssertNotEqual(model.currentDocID, firstID)
        XCTAssertEqual(model.currentSourceURL, second)
        XCTAssertEqual(model.markdown, "second only")
    }

    func testAutoReloadCannotOverwriteDraftOrLoseExternalChangesOnSave() throws {
        let url = try writeSource("report.md", "# Initial")
        let directory = url.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = makeModel()
        model.open(url)
        let draft = model.makeDraft()
        try "# External".write(to: url, atomically: true, encoding: .utf8)
        XCTAssertTrue(model.reloadCurrentSource())
        XCTAssertEqual(draft.original, "# Initial")
        XCTAssertThrowsError(try model.saveEdit("# Local", draft: draft, to: url)) {
            XCTAssertTrue($0 is MarkdownDraft.Conflict)
        }
        XCTAssertEqual(model.markdown, "# External")
        let copy = directory.appendingPathComponent("copy.md")
        try model.saveEdit("# Local", draft: draft, to: copy)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "# External")
        XCTAssertEqual(try String(contentsOf: copy, encoding: .utf8), "# Local")
        XCTAssertEqual(model.currentSourceURL, copy)
    }

    func testEditingCachedTextCreatesAFileWithoutMutatingTheOriginal() throws {
        let (repo, session) = try makeRepo()
        let model = makeModel(repository: repo, session: session)
        model.openText("# Note", named: "note.md")
        let originalID = try XCTUnwrap(model.currentDocID)
        let draft = model.makeDraft()
        XCTAssertNil(draft.sourceURL)
        let target = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".md")
        defer { try? FileManager.default.removeItem(at: target) }
        try model.saveEdit("# New", draft: draft, to: target)
        XCTAssertEqual(repo.loadContent(id: originalID), "# Note")
        XCTAssertEqual(model.currentSourceURL, target)
        XCTAssertEqual(model.markdown, "# New")
    }

    func testResolveDarkPerDocOverrideWins() {
        for pref in [ThemePref.system, .light, .dark] {
            for sys in [false, true] {
                XCTAssertEqual(ReaderModel.resolveDark(perDoc: true, pref: pref, systemDark: sys), true)
                XCTAssertEqual(ReaderModel.resolveDark(perDoc: false, pref: pref, systemDark: sys), false)
            }
        }
    }

    func testResolveDarkGlobalFallback() {
        XCTAssertEqual(ReaderModel.resolveDark(perDoc: nil, pref: .light, systemDark: false), false)
        XCTAssertEqual(ReaderModel.resolveDark(perDoc: nil, pref: .light, systemDark: true), false)
        XCTAssertEqual(ReaderModel.resolveDark(perDoc: nil, pref: .dark, systemDark: false), true)
        XCTAssertEqual(ReaderModel.resolveDark(perDoc: nil, pref: .dark, systemDark: true), true)
        XCTAssertEqual(ReaderModel.resolveDark(perDoc: nil, pref: .system, systemDark: false), false)
        XCTAssertEqual(ReaderModel.resolveDark(perDoc: nil, pref: .system, systemDark: true), true)
    }

    private func makeRepo() throws -> (DocRepository, SessionStore) {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: CachedDoc.self, configurations: config)
        let docsDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: docsDir, withIntermediateDirectories: true)
        let sessionDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        return (DocRepository(container: container, docsDir: docsDir), SessionStore(directory: sessionDir))
    }

    /// Builds a `ReaderModel` with live source-watching DISABLED. The watcher's
    /// `DispatchSource` lifecycle is incompatible with the short-lived test-host
    /// process; watcher behaviour is covered separately. Tests that need the
    /// watcher armed can set `model.sourceWatcherFactory` themselves.
    private func makeModel(repository: DocRepository? = nil, session: SessionStore? = nil) -> ReaderModel {
        let model = ReaderModel(repository: repository)
        model.sessionStore = session
        model.sourceWatcherFactory = { _ in nil }
        return model
    }

    func testRestoreLastDocReopensStoredDoc() throws {
        let (repo, session) = try makeRepo()
        let model = makeModel(repository: repo, session: session)

        let id = repo.cache(title: "Hello", markdown: "# Hello", sourceURI: nil)
        session.setLastDocID(id)
        model.refreshDocs()

        model.restoreLastDoc()
        XCTAssertEqual(model.selectedDocID, id)
        XCTAssertEqual(model.title, "Hello")
    }

    func testRestoreLastDocClearsWhenDocMissing() {
        let sessionDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let session = SessionStore(directory: sessionDir)
        session.setLastDocID(UUID())
        let model = makeModel(session: session)
        model.restoreLastDoc()
        XCTAssertNil(session.lastDocID)
    }

    func testOpenCachedRecordsLastDocID() throws {
        let (repo, session) = try makeRepo()
        repo.cache(title: "Cached", markdown: "# Body", sourceURI: nil)

        let model = makeModel(repository: repo, session: session)
        model.refreshDocs()
        let doc = try XCTUnwrap(model.docs.first)
        model.openCached(doc)
        XCTAssertEqual(session.lastDocID, doc.id)
    }

    func testOpenURLRecordsLastDocID() throws {
        let (repo, session) = try makeRepo()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("note.md")
        try "# Note".write(to: url, atomically: true, encoding: .utf8)

        let model = makeModel(repository: repo, session: session)
        model.open(url)
        XCTAssertEqual(session.lastDocID, repo.all().first?.id)
    }

    func testOpeningAnotherDocumentInSameWindowReplacesSessionTab() throws {
        let (repo, session) = try makeRepo()
        repo.cache(title: "First", markdown: "# First", sourceURI: nil)
        repo.cache(title: "Second", markdown: "# Second", sourceURI: nil)
        let model = makeModel(repository: repo, session: session)
        model.refreshDocs()

        model.openCached(try XCTUnwrap(model.docs.first(where: { $0.title == "First" })))
        model.openCached(try XCTUnwrap(model.docs.first(where: { $0.title == "Second" })))

        XCTAssertEqual(session.openDocIDs.count, 1)
        XCTAssertEqual(session.openDocIDs.first, model.currentDocID)
    }

    private func writeSource(_ name: String, _ body: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(name)
        try body.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    func testOpenCachedAutoRefreshesFromSource() throws {
        let (repo, session) = try makeRepo()
        let url = try writeSource("note.md", "# v1")
        let id = repo.cache(title: "note", markdown: "# v1", sourceURI: url.path)
        try "# v2".write(to: url, atomically: true, encoding: .utf8)

        let model = makeModel(repository: repo, session: session)
        model.refreshDocs()
        let doc = try XCTUnwrap(model.docs.first(where: { $0.id == id }))
        model.openCached(doc)
        XCTAssertEqual(model.markdown, "# v2")
    }

    func testRefreshDocReloadsFromSource() throws {
        let (repo, session) = try makeRepo()
        let url = try writeSource("note.md", "# v1")
        let id = repo.cache(title: "note", markdown: "# v1", sourceURI: url.path)

        let model = makeModel(repository: repo, session: session)
        model.refreshDocs()
        let doc = try XCTUnwrap(model.docs.first(where: { $0.id == id }))
        model.openCached(doc)
        XCTAssertEqual(model.markdown, "# v1")

        try "# v2".write(to: url, atomically: true, encoding: .utf8)
        model.refreshDoc(doc)
        XCTAssertEqual(model.markdown, "# v2")
    }

    // MARK: - Source change tracking (auto-reload)

    /// Opening a file via `open(URL:)` records the cache UUID as `currentDocID`,
    /// which the source watcher needs in order to reload.
    func testOpenRecordsCurrentDocID() throws {
        let (repo, session) = try makeRepo()
        let url = try writeSource("note.md", "# v1")

        let model = makeModel(repository: repo, session: session)
        model.open(url)

        XCTAssertEqual(model.currentDocID, repo.all().first?.id)
    }

    func testManualReloadReplacesASCIIWithLocalSVGReference() throws {
        let (repo, session) = try makeRepo()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let markdownURL = dir.appendingPathComponent("diagram.md")
        let svgURL = dir.appendingPathComponent("diagram.svg")
        let asciiMarkdown = "# Diagram\n\n```\n+---+\n| A |\n+---+\n```"
        let svgMarkdown = "# Diagram\n\n![Diagram](diagram.svg)"
        let svg = "<svg xmlns=\"http://www.w3.org/2000/svg\"><rect width=\"20\" height=\"20\"/></svg>"
        try asciiMarkdown.write(to: markdownURL, atomically: true, encoding: .utf8)
        try svg.write(to: svgURL, atomically: true, encoding: .utf8)

        let model = makeModel(repository: repo, session: session)
        model.open(markdownURL)
        try svgMarkdown.write(to: markdownURL, atomically: true, encoding: .utf8)

        XCTAssertTrue(model.reloadCurrentSource())
        XCTAssertEqual(model.markdown, svgMarkdown)
        XCTAssertEqual(repo.loadContent(id: try XCTUnwrap(model.currentDocID)), svgMarkdown)
        let prepared = MarkdownWebView.prepareImages(model.markdown, baseDir: dir)
        XCTAssertEqual(prepared.assets.count, 1)
        XCTAssertEqual(prepared.assets.first?.value.data, Data(svg.utf8))
        XCTAssertTrue(prepared.markdown.contains("\(LocalImageSchemeHandler.scheme)://asset/"))
    }

    // The full "external edit → auto reload" path is exercised by
    // SourceFileWatcherTests (watcher fires on real disk changes) combined with
    // testRefreshDocReloadsFromSource (which runs the same refreshFromSource +
    // reopen path the watcher's callback uses). A single-process end-to-end test
    // that arms a live DispatchSource inside the test host crashes the host at
    // process shutdown, so the contract is split across those two instead.

    /// Deleting the current doc tears down the watcher and clears the tracking id.
    func testDeleteCurrentDocClearsWatcher() throws {
        let (repo, session) = try makeRepo()
        let url = try writeSource("note.md", "# v1")

        let model = makeModel(repository: repo, session: session)
        model.open(url)
        let id = try XCTUnwrap(model.currentDocID)

        model.deleteDoc(id: id)
        XCTAssertNil(model.currentDocID)
        XCTAssertNil(model.currentSourceURL)
    }
}
