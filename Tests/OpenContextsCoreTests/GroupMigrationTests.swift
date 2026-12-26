import Foundation
import XCTest
@testable import OpenContextsCore

final class GroupMigrationTests: XCTestCase {
    private func directory() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    func testImportsOnceWithPinsAndNeverWritesBackToOpenContexts() throws {
        let root = try directory()
        let old = root.appendingPathComponent("OpenContexts/groups.json")
        let new = root.appendingPathComponent("Switchrail/groups.json")
        let source = GroupStore(fileURL: old)
        let window = WindowInfo(id: "w", appID: "editor", appName: "Editor", title: "Draft", processID: 4)
        source.reconcile([window])
        source.createGroup(name: "Work")
        let id = try XCTUnwrap(source.groups.last?.id)
        source.moveWindow(id: window.id, to: id)
        source.togglePin(id: window.id)
        let original = try Data(contentsOf: old)

        let store = GroupStore(applicationSupport: root)
        XCTAssertEqual(try Data(contentsOf: new), original)
        store.updateLiveWindows([window])
        XCTAssertEqual(store.groupIDsByWindowID[window.id], id)
        XCTAssertTrue(store.isPinned(id: window.id))
        store.renameGroup(id: id, name: "New")
        XCTAssertEqual(try Data(contentsOf: old), original)
        XCTAssertEqual(GroupStore(applicationSupport: root).groups.last?.name, "New")
    }

    func testDamagedLegacyDataStaysRecoverableUntilRetry() throws {
        let root = try directory()
        let old = root.appendingPathComponent("OpenContexts/groups.json")
        let new = root.appendingPathComponent("Switchrail/groups.json")
        GroupStore(fileURL: old).createGroup(name: "Restored")
        let valid = try Data(contentsOf: old)
        let damaged = Data("invalid".utf8)
        try damaged.write(to: old)
        let store = GroupStore(applicationSupport: root)
        XCTAssertTrue(store.isReadOnly)
        store.createGroup(name: "Blocked")
        XCTAssertFalse(FileManager.default.fileExists(atPath: new.path))
        let copy = root.appendingPathComponent("backup.json")
        try store.saveRecoveryCopy(to: copy)
        XCTAssertEqual(try Data(contentsOf: copy), damaged)
        XCTAssertEqual(try Data(contentsOf: old), damaged)
        try valid.write(to: old)
        XCTAssertTrue(store.retryPersistence())
        XCTAssertEqual(try Data(contentsOf: new), valid)
        XCTAssertEqual(store.groups.last?.name, "Restored")
    }

    func testExistingDamagedDestinationWinsOverLegacy() throws {
        let root = try directory()
        let old = root.appendingPathComponent("OpenContexts/groups.json")
        let new = root.appendingPathComponent("Switchrail/groups.json")
        GroupStore(fileURL: old).createGroup(name: "Original")
        try FileManager.default.createDirectory(at: new.deletingLastPathComponent(), withIntermediateDirectories: true)
        let damaged = Data("bad".utf8)
        try damaged.write(to: new)
        let store = GroupStore(applicationSupport: root)
        XCTAssertTrue(store.isReadOnly)
        XCTAssertFalse(store.retryPersistence())
        XCTAssertEqual(try Data(contentsOf: new), damaged)
        XCTAssertEqual(store.groups.count, 1)
    }

    func testBlockedDestinationStaysReadOnlyUntilRetry() throws {
        let root = try directory()
        let old = root.appendingPathComponent("OpenContexts/groups.json")
        GroupStore(fileURL: old).createGroup(name: "Protected")
        let original = try Data(contentsOf: old)
        let blocker = root.appendingPathComponent("Switchrail")
        try Data("blocked".utf8).write(to: blocker)
        let store = GroupStore(applicationSupport: root)
        XCTAssertTrue(store.isReadOnly)
        XCTAssertFalse(store.retryPersistence())
        try FileManager.default.removeItem(at: blocker)
        XCTAssertTrue(store.retryPersistence())
        XCTAssertEqual(store.groups.last?.name, "Protected")
        XCTAssertEqual(try Data(contentsOf: old), original)
    }

    func testFreshInstallAndCustomStoresStayIndependent() throws {
        let root = try directory()
        let fresh = GroupStore(applicationSupport: root)
        XCTAssertFalse(fresh.isReadOnly)
        fresh.createGroup(name: "Fresh")
        XCTAssertEqual(GroupStore(applicationSupport: root).groups.last?.name, "Fresh")
        GroupStore(fileURL: root.appendingPathComponent("OpenContexts/groups.json")).createGroup(name: "Legacy")
        let custom = root.appendingPathComponent("test.json")
        let isolated = GroupStore(fileURL: custom, applicationSupport: root)
        XCTAssertEqual(isolated.groups.map(\.id), [GroupStore.ungroupedID])
        XCTAssertFalse(FileManager.default.fileExists(atPath: custom.path))
    }
}
