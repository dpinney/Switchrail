import Foundation
import XCTest
@testable import OpenContextsCore

final class SidebarKeyboardTests: XCTestCase {
    private let ungrouped = GroupStore.ungroupedID
    private let windows = ["a","b","c"].map {
        WindowInfo(id: $0, appID: "test", appName: "Test", title: $0, processID: 1)
    }

    private func newStore() throws -> GroupStore {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let store = GroupStore(fileURL: dir.appendingPathComponent("groups.json"))
        store.reconcile(windows)
        store.createGroup(name: "Work")
        store.createGroup(name: "Later")
        return store
    }

    func testCursorFollowsIdentityAndHandlesDisappearingWindows() {
        var cursor = SidebarCursor()
        cursor.refresh([.create, .window("a"), .window("b"), .window("c")], preferred: .window("b"))
        XCTAssertEqual(cursor.selected, .window("b"))
        cursor.refresh([.window("c"), .window("b"), .window("a")])
        XCTAssertEqual(cursor.selected, .window("b"))
        cursor.refresh([.window("c"), .window("a")])
        XCTAssertEqual(cursor.selected, .window("a"))
        cursor.refresh([.window("c")])
        XCTAssertEqual(cursor.selected, .window("c"))
        cursor.refresh([])
        cursor.step(-1)
        XCTAssertNil(cursor.selected)
    }

    func testCursorJumpsAndWrapsAcrossHeadersIncludingEmptyGroups() {
        var cursor = SidebarCursor()
        cursor.refresh([.create, .group("one"), .window("a"), .group("empty"), .window("c")])
        XCTAssertEqual(cursor.selected, .window("a"))
        cursor.step(1, groupsOnly: true)
        XCTAssertEqual(cursor.selected, .group("empty"))
        cursor.step(1, groupsOnly: true)
        XCTAssertEqual(cursor.selected, .group("one"))
        cursor.step(-1, groupsOnly: true)
        XCTAssertEqual(cursor.selected, .group("empty"))
        cursor.jump(toEnd: true)
        cursor.step(1)
        XCTAssertEqual(cursor.selected, .create)
        cursor.step(-1)
        XCTAssertEqual(cursor.selected, .window("c"))
        cursor.jump(toEnd: false)
        XCTAssertEqual(cursor.selected, .create)
    }

    func testMovesUseVisibleOrderAndKeepPinnedWindow() throws {
        let store = try newStore()
        store.togglePin(id: "b")
        XCTAssertTrue(store.moveSidebarTarget(.window("b"), direction: -1, acrossGroups: false,
                                             visible: [ungrouped: ["c","b","a"]]))
        XCTAssertEqual(store.orderedWindowIDs, ["b","c","a"])
        XCTAssertEqual(store.pinPosition(id: "b"), 0)
        XCTAssertTrue(store.moveSidebarTarget(.window("b"), direction: 1, acrossGroups: false,
                                             visible: [ungrouped: ["b","c","a"]]))
        XCTAssertEqual(store.orderedWindowIDs, ["c","b","a"])
        XCTAssertEqual(store.pinPosition(id: "b"), 1)
    }

    func testSendToEmptyGroupAndBackWithPinIntact() throws {
        let store = try newStore()
        let work = store.groups[1].id
        store.togglePin(id: "a")
        XCTAssertTrue(store.moveSidebarTarget(.window("a"), direction: 1, acrossGroups: true,
                                             visible: [ungrouped: ["a","b","c"]]))
        XCTAssertEqual(store.windows(in: work).map(\.id), ["a"])
        XCTAssertTrue(store.isPinned(id: "a"))
        XCTAssertTrue(store.moveSidebarTarget(.window("a"), direction: -1, acrossGroups: true,
                                             visible: [ungrouped: ["b","c"], work: ["a"]]))
        XCTAssertEqual(store.orderedWindowIDs, ["b","c","a"])
        XCTAssertEqual(store.pinPosition(id: "a"), 2)
    }

    func testGroupMovesProtectUngroupedAndNeverWrap() throws {
        let store = try newStore()
        let first = store.groups[1].id
        let last = store.groups[2].id
        func move(_ id: String, _ delta: Int) -> Bool {
            store.moveSidebarTarget(.group(id), direction: delta, acrossGroups: false, visible: [:])
        }
        XCTAssertFalse(move(ungrouped, 1))
        XCTAssertFalse(move(first, -1))
        XCTAssertFalse(move(last, 1))
        XCTAssertTrue(move(first, 1))
        XCTAssertEqual(store.groups.map(\.id), [ungrouped, last, first])
        XCTAssertTrue(move(first, -1))
        XCTAssertEqual(store.groups.map(\.id), [ungrouped, first, last])
    }

    func testMissingAndBoundaryTargetsDoNotChangeLayout() throws {
        let store = try newStore()
        let before = store.revision
        for row: SidebarTarget in [.window("missing"), .window("a"), .create] {
            for across in [false, true] {
                XCTAssertFalse(store.moveSidebarTarget(row, direction: -1, acrossGroups: across,
                                                      visible: [ungrouped: ["a","b","c"]]))
            }
        }
        XCTAssertEqual(store.revision, before)
    }
}
