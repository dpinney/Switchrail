import Foundation
import XCTest
@testable import OpenContextsCore

final class GroupPersistenceRegressionTests: XCTestCase {
    private func temporaryFile() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir.appendingPathComponent("groups.json")
    }

    private func window(_ id: String, _ title: String, _ url: String? = nil) -> WindowInfo {
        WindowInfo(id: id, appID: "org.example.editor", appName: "Editor", title: title,
                   documentURL: url, processID: 23)
    }

    private func saveGroup(at url: URL, window: WindowInfo) throws -> String {
        let store = GroupStore(fileURL: url)
        store.reconcile([window])
        store.createGroup(name: "Project")
        let id = try XCTUnwrap(store.groups.last?.id)
        store.moveWindow(id: window.id, to: id)
        return id
    }

    func testCorruptFileBlocksEditsButNotWindowAccessAndRetryRestoresLiveBindings() throws {
        let url = try temporaryFile()
        let group = try saveGroup(at: url, window: window("original", "Draft"))
        let backup = try Data(contentsOf: url)
        let corrupt = Data("invalid".utf8)
        try corrupt.write(to: url)
        let store = GroupStore(fileURL: url)
        store.reconcile([window("a", "Draft"), window("b", "Other")])
        XCTAssertTrue(store.isReadOnly)
        store.createGroup(name: "Lost")
        store.togglePin(id: "a")
        store.moveWindow(id: "b", to: GroupStore.ungroupedID, before: "a")
        XCTAssertEqual(store.groups.map(\.id), [GroupStore.ungroupedID])
        XCTAssertEqual(store.orderedWindowIDs, ["a", "b"])
        XCTAssertFalse(store.isPinned(id: "a"))
        XCTAssertFalse(store.retryPersistence())
        XCTAssertEqual(try Data(contentsOf: url), corrupt)
        try backup.write(to: url, options: .atomic)
        XCTAssertTrue(store.retryPersistence())
        XCTAssertFalse(store.isReadOnly)
        XCTAssertEqual(store.windows(in: group).map(\.id), ["a"])
        XCTAssertEqual(store.windows(in: GroupStore.ungroupedID).map(\.id), ["b"])
        XCTAssertEqual(try Data(contentsOf: url), backup)
        store.togglePin(id: "a")
        XCTAssertTrue(store.isPinned(id: "a"))
    }

    func testRetryAfterWriteFailureKeepsEdits() throws {
        let url = try temporaryFile()
        let store = GroupStore(fileURL: url)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        store.createGroup(name: "Unsaved")
        XCTAssertEqual(store.persistenceErrorOperation, .write)
        XCTAssertFalse(store.isReadOnly)
        try FileManager.default.removeItem(at: url)
        XCTAssertTrue(store.retryPersistence())
        XCTAssertNil(store.persistenceErrorDetail)
        XCTAssertEqual(GroupStore(fileURL: url).groups.last?.name, "Unsaved")
    }

    func testLateDocumentReplacesInitialPlaceholderAndSurvivesRestart() throws {
        let url = try temporaryFile()
        let doc = "file:///project.txt"
        let group = try saveGroup(at: url, window: window("old", "Original", doc))
        let store = GroupStore(fileURL: url)
        store.reconcile([window("a", "Loading")])
        XCTAssertTrue(store.windows(in: group).isEmpty)
        store.updateLiveWindows([window("a", "New name", doc)])
        XCTAssertEqual(store.windows(in: group).map(\.id), ["a"])
        XCTAssertTrue(store.windows(in: GroupStore.ungroupedID).isEmpty)
        store.flushPendingChanges()
        let next = GroupStore(fileURL: url)
        next.reconcile([window("b", "Different title", doc)])
        XCTAssertEqual(next.windows(in: group).map(\.id), ["b"])
    }

    func testLateTitleRebindsWithoutAnInventoryChange() throws {
        let url = try temporaryFile()
        let group = try saveGroup(at: url, window: window("old", "Draft"))
        for initialScan in [true, false] {
            let store = GroupStore(fileURL: url)
            let placeholder = window("same", "")
            if initialScan { store.reconcile([placeholder]) } else { store.updateLiveWindows([placeholder]) }
            store.updateLiveWindows([window("same", "Draft")])
            XCTAssertEqual(store.windows(in: group).map(\.id), ["same"])
            store.flushPendingChanges()
        }
    }

    func testLateIdentityNeverOverridesAnExplicitMove() throws {
        let url = try temporaryFile()
        let group = try saveGroup(at: url, window: window("old", "Draft"))
        let store = GroupStore(fileURL: url)
        store.reconcile([window("a", "")])
        store.createGroup(name: "Manual")
        let manual = try XCTUnwrap(store.groups.last?.id)
        store.moveWindow(id: "a", to: manual)
        store.updateLiveWindows([window("a", "Draft")])
        XCTAssertTrue(store.windows(in: group).isEmpty)
        XCTAssertEqual(store.windows(in: manual).map(\.id), ["a"])
    }

    func testGroupedRenameDefersDiskWriteAndFlushKeepsLastUsefulTitle() throws {
        let url = try temporaryFile()
        let group = try saveGroup(at: url, window: window("original", "Original"))
        let store = GroupStore(fileURL: url)
        store.reconcile([window("live", "Original")])
        let before = try Data(contentsOf: url)
        for title in ["Renaming", "Final", "  "] {
            store.updateLiveWindows([window("live", title)])
        }
        XCTAssertEqual(try Data(contentsOf: url), before)
        store.flushPendingChanges()
        let next = GroupStore(fileURL: url)
        next.reconcile([window("new", "Final")])
        XCTAssertEqual(next.windows(in: group).map(\.id), ["new"])
    }

    func testTransientMissingURLAndRecencyChangesDoNotReplaceKnownIdentity() throws {
        let url = try temporaryFile()
        let doc = "file:///project.txt"
        let group = try saveGroup(at: url, window: window("old", "Original", doc))
        let store = GroupStore(fileURL: url)
        let a = window("a", "Original", doc)
        let b = window("b", "Other")
        store.reconcile([a, b])
        let before = try Data(contentsOf: url)
        store.updateLiveWindows([b, a])
        store.updateLiveWindows([window("a", "Transient"), b])
        store.flushPendingChanges()
        XCTAssertEqual(try Data(contentsOf: url), before)
        let next = GroupStore(fileURL: url)
        next.reconcile([window("new", "Another title", doc)])
        XCTAssertEqual(next.windows(in: group).map(\.id), ["new"])
    }

    func testRepeatedOrUnavailablePinsDoNotConsumeSlots() {
        let order = GroupStore.arrangedWindowIDs(["a", "b", "c"],
                                                 pinned: [("missing", 0), ("b", 2), ("b", 2), ("c", -1)])
        XCTAssertEqual(order, ["c", "a", "b"])
    }
}
