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

    func testQuitRetriesUnsavedChangesAndRecoveryCopyKeepsLiveEdits() throws {
        let url = try temporaryFile()
        let store = GroupStore(fileURL: url)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        store.createGroup(name: "Unwritten")
        XCTAssertFalse(store.prepareToQuit())
        let recovery = url.deletingLastPathComponent().appendingPathComponent("copy.json")
        try store.saveRecoveryCopy(to: recovery)
        XCTAssertEqual(GroupStore(fileURL: recovery).groups.last?.name, "Unwritten")
        XCTAssertEqual(store.persistenceErrorOperation, .write)
        store.createGroup(name: "Later")
        XCTAssertThrowsError(try store.saveRecoveryCopy(to: recovery))
        XCTAssertEqual(GroupStore(fileURL: recovery).groups.last?.name, "Unwritten")
        try FileManager.default.removeItem(at: url)
        XCTAssertTrue(store.prepareToQuit())
        XCTAssertNil(store.persistenceErrorOperation)
        XCTAssertEqual(GroupStore(fileURL: url).groups.last?.name, "Later")
    }

    func testReadOnlyRecoveryPreservesRawDataAndQuitDoesNotOverwrite() throws {
        let url = try temporaryFile()
        let damaged = Data([0, 1, 2, 255])
        try damaged.write(to: url)
        let store = GroupStore(fileURL: url)
        XCTAssertTrue(store.isReadOnly)
        XCTAssertThrowsError(try store.saveRecoveryCopy(to: url))
        let recovery = url.deletingLastPathComponent().appendingPathComponent("copy.json")
        try store.saveRecoveryCopy(to: recovery)
        XCTAssertEqual(try Data(contentsOf: recovery), damaged)
        XCTAssertTrue(store.prepareToQuit())
        XCTAssertEqual(try Data(contentsOf: url), damaged)
        XCTAssertEqual(store.persistenceErrorOperation, .read)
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

    func testExactDocumentWinsRegardlessOfTitleCollisionAndScanOrder() throws {
        let url = try temporaryFile()
        let doc = "file:///one"
        let group = try saveGroup(at: url, window: window("saved", "Draft", doc))
        let exact = window("exact", "Draft", doc)
        for other in [window("other", "Draft"), window("other", "Draft", "file:///two")] {
            for order in [[exact, other], [other, exact]] {
                let store = GroupStore(fileURL: url)
                store.updateLiveWindows(order)
                XCTAssertEqual(store.windows(in: group).map(\.id), ["exact"])
                XCTAssertEqual(store.windows(in: GroupStore.ungroupedID).map(\.id), ["other"])
            }
        }
    }

    private func saveGroupedDocuments(at url: URL) throws -> (String, String) {
        let original = GroupStore(fileURL: url)
        let first = window("one", "Draft", "file:///one")
        let second = window("two", "Draft", "file:///two")
        original.reconcile([first, second])
        original.createGroup(name: "Pinned")
        let pinned = try XCTUnwrap(original.groups.last?.id)
        original.createGroup(name: "Other")
        let other = try XCTUnwrap(original.groups.last?.id)
        original.moveWindow(id: first.id, to: pinned)
        original.moveWindow(id: second.id, to: other)
        original.togglePin(id: first.id)
        return (pinned, other)
    }

    func testExplicitlyGroupedDocumentBeatsUnrelatedSinglePin() throws {
        let url = try temporaryFile()
        let (pinned, other) = try saveGroupedDocuments(at: url)
        let restored = GroupStore(fileURL: url)
        restored.reconcile([window("new", "Draft", "file:///two")])
        XCTAssertTrue(restored.windows(in: pinned).isEmpty)
        XCTAssertEqual(restored.windows(in: other).map(\.id), ["new"])
        XCTAssertFalse(restored.isPinned(id: "new"))
    }

    func testFirstDocumentAfterPinFallbackRestoresBothGroupsAcrossRestart() throws {
        for initial in [true, false] {
            let url = try temporaryFile()
            let (pinned, other) = try saveGroupedDocuments(at: url)
            let store = GroupStore(fileURL: url)
            let placeholder = window("b", "Draft")
            if initial { store.reconcile([placeholder]) } else { store.updateLiveWindows([placeholder]) }
            XCTAssertTrue(store.isPinned(id: "b"))
            let before = try Data(contentsOf: url)
            store.updateLiveWindows([window("b", "Draft", "file:///two")])
            XCTAssertEqual(store.windows(in: other).map(\.id), ["b"])
            XCTAssertTrue(store.windows(in: pinned).isEmpty)
            XCTAssertFalse(store.isPinned(id: "b"))
            store.flushPendingChanges()
            XCTAssertEqual(try Data(contentsOf: url), before)

            let next = GroupStore(fileURL: url)
            next.reconcile([window("x", "Draft", "file:///one"), window("y", "Draft", "file:///two")])
            XCTAssertEqual(next.windows(in: pinned).map(\.id), ["x"])
            XCTAssertEqual(next.windows(in: other).map(\.id), ["y"])
            XCTAssertTrue(next.isPinned(id: "x"))
        }
    }

    func testLateDocumentFreesPinForAnotherWindowInTheSameScan() throws {
        for reversed in [false, true] {
            let url = try temporaryFile()
            let (pinned, other) = try saveGroupedDocuments(at: url)
            let store = GroupStore(fileURL: url)
            store.reconcile([window("b", "Draft", "")])
            let rows = [window("a", "Draft", "file:///one"), window("b", "Draft", "file:///two")]
            store.updateLiveWindows(reversed ? Array(rows.reversed()) : rows)
            XCTAssertEqual(store.windows(in: pinned).map(\.id), ["a"])
            XCTAssertEqual(store.windows(in: other).map(\.id), ["b"])
            XCTAssertTrue(store.isPinned(id: "a"))
            XCTAssertFalse(store.isPinned(id: "b"))
        }
    }

    func testManualEditsAndEstablishedPinsSurviveLaterDocumentChanges() throws {
        enum Action: CaseIterable { case unpin, move, established, confirmed }
        for action in Action.allCases {
            let url = try temporaryFile()
            let (pinned, other) = try saveGroupedDocuments(at: url)
            let store = GroupStore(fileURL: url)
            let known = action == .established ? "file:///one" : nil
            store.reconcile([window("b", "Draft", known)])
            var expected = pinned
            if action == .unpin { store.togglePin(id: "b") }
            if action == .confirmed { store.updateLiveWindows([window("b", "Draft", "file:///one")]) }
            if action == .move {
                store.createGroup(name: "Manual")
                expected = try XCTUnwrap(store.groups.last?.id)
                store.moveWindow(id: "b", to: expected)
            }
            store.updateLiveWindows([window("b", "Loading")])
            store.updateLiveWindows([window("b", "Draft", "file:///two")])
            XCTAssertEqual(store.windows(in: expected).map(\.id), ["b"], "\(action)")
            XCTAssertTrue(store.windows(in: other).isEmpty, "\(action)")
            XCTAssertEqual(store.isPinned(id: "b"), action != .unpin, "\(action)")
        }
    }

    func testReadPinAndMoveWithTransientAXValuesKeepUsefulMetadata() throws {
        let url = try temporaryFile()
        let doc = "file:///draft"
        let project = try saveGroup(at: url, window: window("saved", "Draft", doc))
        let store = GroupStore(fileURL: url)
        store.reconcile([window("live", "Draft")])
        XCTAssertEqual(store.windows(in: project).map(\.id), ["live"])
        store.updateLiveWindows([window("live", "  ", "")])
        store.togglePin(id: "live")
        store.createGroup(name: "Destination")
        let destination = try XCTUnwrap(store.groups.last?.id)
        store.moveWindow(id: "live", to: destination)
        store.togglePin(id: "live")

        for candidate in [window("a", "Draft"), window("b", "New title", doc)] {
            let restored = GroupStore(fileURL: url)
            restored.updateLiveWindows([candidate])
            XCTAssertEqual(restored.windows(in: destination).map(\.id), [candidate.id])
        }
    }

    func testAutomaticNeighborsOfPinOrMoveCanStillRestoreTheirGroup() throws {
        for shouldPin in [false, true] {
            let url = try temporaryFile()
            let group = try saveGroup(at: url, window: window("saved", "Report"))
            let store = GroupStore(fileURL: url)
            let neighbor = window("neighbor", "Other")
            store.updateLiveWindows([window("loading", ""), neighbor])
            if shouldPin {
                store.togglePin(id: neighbor.id)
            } else {
                store.moveWindow(id: neighbor.id, to: GroupStore.ungroupedID, before: "loading")
            }
            store.updateLiveWindows([window("loading", "Report"), neighbor])
            XCTAssertEqual(store.windows(in: group).map(\.id), ["loading"])
            XCTAssertEqual(store.windows(in: GroupStore.ungroupedID).map(\.id), ["neighbor"])
            XCTAssertEqual(store.isPinned(id: neighbor.id), shouldPin)
        }
    }

    func testRepeatedOrUnavailablePinsDoNotConsumeSlots() {
        let order = GroupStore.arrangedWindowIDs(["a", "b", "c"],
                                                 pinned: [("missing", 0), ("b", 2), ("b", 2), ("c", -1)])
        XCTAssertEqual(order, ["c", "a", "b"])
    }
}
