import XCTest
@testable import MDreader

final class SessionStoreTest: XCTestCase {
    private func makeDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func testStartsNil() throws {
        let store = SessionStore(directory: try makeDir())
        XCTAssertNil(store.lastDocID)
    }

    func testSetAndGetSameInstance() throws {
        let store = SessionStore(directory: try makeDir())
        let id = UUID()
        store.setLastDocID(id)
        XCTAssertEqual(store.lastDocID, id)
    }

    func testPersistsAcrossInstances() throws {
        let dir = try makeDir()
        let id = UUID()
        let writer = SessionStore(directory: dir)
        writer.setLastDocID(id)
        let reader = SessionStore(directory: dir)
        XCTAssertEqual(reader.lastDocID, id)
    }

    func testClearWithNilPersists() throws {
        let dir = try makeDir()
        let store = SessionStore(directory: dir)
        store.setLastDocID(UUID())
        store.setLastDocID(nil)
        XCTAssertNil(store.lastDocID)
        let reader = SessionStore(directory: dir)
        XCTAssertNil(reader.lastDocID)
    }

    func testTracksAndPersistsMultipleWindowDocuments() throws {
        let dir = try makeDir()
        let firstID = UUID()
        let secondID = UUID()
        let store = SessionStore(directory: dir)
        store.setDocument(firstID, for: UUID())
        store.setDocument(secondID, for: UUID())

        XCTAssertEqual(store.openDocIDs, [firstID, secondID])
        XCTAssertEqual(store.selectedDocID, secondID)

        let reader = SessionStore(directory: dir)
        XCTAssertEqual(reader.openDocIDs, [firstID, secondID])
        XCTAssertEqual(reader.selectedDocID, secondID)
    }

    func testSwitchingDocumentReplacesOnlyThatWindowsEntry() throws {
        let store = SessionStore(directory: try makeDir())
        let firstWindow = UUID()
        let secondWindow = UUID()
        let oldID = UUID()
        let retainedID = UUID()
        let replacementID = UUID()
        store.setDocument(oldID, for: firstWindow)
        store.setDocument(retainedID, for: secondWindow)

        store.setDocument(replacementID, for: firstWindow)

        XCTAssertEqual(store.openDocIDs, [retainedID, replacementID])
        XCTAssertEqual(store.selectedDocID, replacementID)
    }

    func testClosingTabRemovesOnlyItsDocument() throws {
        let store = SessionStore(directory: try makeDir())
        let firstWindow = UUID()
        let secondWindow = UUID()
        let firstID = UUID()
        let secondID = UUID()
        store.setDocument(firstID, for: firstWindow)
        store.setDocument(secondID, for: secondWindow)

        store.closeWindow(secondWindow)

        XCTAssertEqual(store.openDocIDs, [firstID])
        XCTAssertEqual(store.selectedDocID, firstID)
    }

    func testTerminationPreservesOpenDocumentsWhileWindowsClose() throws {
        let store = SessionStore(directory: try makeDir())
        let windowID = UUID()
        let documentID = UUID()
        store.setDocument(documentID, for: windowID)

        store.prepareForTermination()
        store.closeWindow(windowID)

        XCTAssertEqual(store.openDocIDs, [documentID])
        XCTAssertEqual(store.selectedDocID, documentID)
    }

    func testRestorePlanFiltersMissingDocumentsAndCanOnlyBeClaimedOnce() throws {
        let dir = try makeDir()
        let availableID = UUID()
        let missingID = UUID()
        let writer = SessionStore(directory: dir)
        writer.setDocument(availableID, for: UUID())
        writer.setDocument(missingID, for: UUID())

        let reader = SessionStore(directory: dir)
        let plan = reader.claimRestorePlan(validDocumentIDs: [availableID])

        XCTAssertEqual(plan, SessionStore.RestorePlan(openDocIDs: [availableID], selectedDocID: availableID))
        XCTAssertNil(reader.claimRestorePlan(validDocumentIDs: [availableID]))
    }

    func testLoadsLegacySingleDocumentSnapshot() throws {
        let dir = try makeDir()
        let id = UUID()
        let fileURL = dir.appendingPathComponent("session.json")
        let legacyJSON = "{\"lastDocID\":\"" + id.uuidString + "\"}"
        try legacyJSON.write(
            to: fileURL,
            atomically: true,
            encoding: .utf8
        )

        let store = SessionStore(directory: dir)

        XCTAssertEqual(store.openDocIDs, [id])
        XCTAssertEqual(store.selectedDocID, id)
    }
}
