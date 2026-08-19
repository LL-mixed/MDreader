import Foundation
import AppKit

/// Persists all open document tabs and the selected document for session restore.
/// Stored at `~/.mdreader/session.json`; symmetric with `ZoomStore`.
final class SessionStore {
    struct RestorePlan: Equatable {
        let openDocIDs: [UUID]
        let selectedDocID: UUID?
    }

    let fileURL: URL
    private(set) var openDocIDs: [UUID] = []
    private(set) var selectedDocID: UUID?
    var lastDocID: UUID? { selectedDocID }

    private var documentsByWindowID: [UUID: UUID] = [:]
    private var didClaimRestorePlan = false
    private var isTerminating = false
    private var terminationObserver: NSObjectProtocol?

    init(directory: URL? = nil) {
        let dir = directory ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".mdreader")
        self.fileURL = dir.appendingPathComponent("session.json")
        load()
        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.prepareForTermination()
        }
    }

    private struct Snapshot: Codable {
        var lastDocID: UUID?
        var openDocIDs: [UUID]?
        var selectedDocID: UUID?
    }

    deinit {
        if let terminationObserver {
            NotificationCenter.default.removeObserver(terminationObserver)
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let snap = try? JSONDecoder().decode(Snapshot.self, from: data) else { return }
        selectedDocID = snap.selectedDocID ?? snap.lastDocID
        openDocIDs = unique(snap.openDocIDs ?? selectedDocID.map { [$0] } ?? [])
        if let selectedDocID, !openDocIDs.contains(selectedDocID) {
            openDocIDs.append(selectedDocID)
        }
    }

    /// Compatibility API for old callers and old one-document session files.
    func setLastDocID(_ id: UUID?) {
        selectedDocID = id
        openDocIDs = id.map { [$0] } ?? []
        documentsByWindowID.removeAll()
        save()
    }

    func setDocument(_ documentID: UUID?, for windowID: UUID) {
        let previousID = documentsByWindowID[windowID]
        if previousID == documentID {
            if let documentID { selectDocument(documentID) }
            return
        }

        if let previousID {
            documentsByWindowID.removeValue(forKey: windowID)
            if !documentsByWindowID.values.contains(previousID) {
                openDocIDs.removeAll { $0 == previousID }
            }
        }

        if let documentID {
            documentsByWindowID[windowID] = documentID
            if !openDocIDs.contains(documentID) { openDocIDs.append(documentID) }
            selectedDocID = documentID
        } else if selectedDocID == previousID {
            selectedDocID = openDocIDs.last
        }
        save()
    }

    func selectWindow(_ windowID: UUID) {
        guard let documentID = documentsByWindowID[windowID] else { return }
        selectDocument(documentID)
    }

    func closeWindow(_ windowID: UUID) {
        guard !isTerminating, let documentID = documentsByWindowID.removeValue(forKey: windowID) else { return }
        if !documentsByWindowID.values.contains(documentID) {
            openDocIDs.removeAll { $0 == documentID }
        }
        if selectedDocID == documentID { selectedDocID = openDocIDs.last }
        save()
    }

    func prepareForTermination() {
        isTerminating = true
    }

    func claimRestorePlan(validDocumentIDs: Set<UUID>) -> RestorePlan? {
        guard !didClaimRestorePlan else { return nil }
        didClaimRestorePlan = true
        openDocIDs = openDocIDs.filter { validDocumentIDs.contains($0) }
        if let selectedDocID, !validDocumentIDs.contains(selectedDocID) {
            self.selectedDocID = openDocIDs.last
        }
        save()
        return RestorePlan(openDocIDs: openDocIDs, selectedDocID: selectedDocID)
    }

    private func selectDocument(_ documentID: UUID) {
        guard selectedDocID != documentID else { return }
        selectedDocID = documentID
        if !openDocIDs.contains(documentID) { openDocIDs.append(documentID) }
        save()
    }

    private func save() {
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let snapshot = Snapshot(
            lastDocID: selectedDocID,
            openDocIDs: openDocIDs,
            selectedDocID: selectedDocID
        )
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    private func unique(_ ids: [UUID]) -> [UUID] {
        var seen: Set<UUID> = []
        return ids.filter { seen.insert($0).inserted }
    }
}
