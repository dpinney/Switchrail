import XCTest
@testable import OpenContextsCore

final class SwitcherSessionTests: XCTestCase {
    private let a = WindowInfo(id: "a", appID: "app", appName: "Editor", title: "Alpha", processID: 1)
    private let b = WindowInfo(id: "b", appID: "app", appName: "Editor", title: "Beta", processID: 1)
    private let c = WindowInfo(id: "c", appID: "web", appName: "Browser", title: "Gamma", processID: 2)
    private let groups = ["a": "work", "b": "work"]

    private func start(grouped: Bool = false, reverse: Bool = false) throws -> SwitcherSession {
        try XCTUnwrap(SwitcherSession(windows: [a, b, c], processID: nil, allSpaces: false,
                                     assignments: groups, startsInGroupMode: grouped,
                                     focusedID: "a", reverse: reverse))
    }

    func testTrailingSpacesAndEmptyBackspacePreserveSelection() throws {
        var session = try start()
        session.search(" ")
        XCTAssertEqual(session.selectedWindowID, "b")
        session.search("Editor")
        session.step(1)
        XCTAssertEqual(session.selectedWindowID, "b")
        session.search("Editor ")
        session.search("Editor")
        XCTAssertEqual(session.selectedWindowID, "b")
        session.search("Editor Alpha")
        XCTAssertEqual(session.selectedWindowID, "a")
        session.search("")
        session.step(1)
        session.search("")
        XCTAssertEqual(session.selectedWindowID, "c")
    }

    func testInitialSelectionAndWrapping() throws {
        var session = try start()
        XCTAssertEqual(session.selectedWindowID, "b")
        session.step(-5)
        XCTAssertEqual(session.selectedWindowID, "c")
        session.step(1)
        XCTAssertEqual(session.selectedWindowID, "a")
        XCTAssertEqual(try start(reverse: true).selectedWindowID, "c")
    }

    func testEmptySearchResultRestoresPreviousSelectionOnClear() throws {
        var session = try start()
        session.search(" Alpha ")
        XCTAssertEqual(session.selectedWindowID, "a")
        session.search("no match")
        session.step(1)
        XCTAssertNil(session.selectedWindowID)
        XCTAssertEqual(session.windowCount, 3)
        session.search("  ")
        XCTAssertEqual(session.selectedWindowID, "b")
    }

    func testScopeChangeWhileSearching() throws {
        var session = try start(grouped: true)
        XCTAssertEqual(session.groupID, "work")
        XCTAssertEqual(session.groupCounts, ["work": 2, GroupStore.ungroupedID: 1])
        session.search("Gamma")
        XCTAssertTrue(session.results.isEmpty)
        XCTAssertFalse(session.changeGroup(to: "missing"))
        XCTAssertTrue(session.changeGroup(to: GroupStore.ungroupedID))
        XCTAssertEqual(session.selectedWindowID, "c")
        XCTAssertTrue(session.changeGroup(to: nil))
        session.search("")
        XCTAssertEqual(session.selectedWindowID, "a")
    }

    func testLastWindowLeavingGroupFallsBackToAllWindows() throws {
        var session = try start(grouped: true)
        XCTAssertTrue(session.refresh(windows: [c], allSpaces: false, assignments: groups))
        XCTAssertNil(session.groupID)
        XCTAssertEqual(session.selectedWindowID, "c")
        XCTAssertFalse(session.refresh(windows: [], allSpaces: false, assignments: groups))
        XCTAssertNil(session.selectedWindowID)
    }

    func testSelectionSurvivesReorderingAndDisablingGroups() throws {
        var session = try start(grouped: true)
        XCTAssertTrue(session.select(id: "a"))
        XCTAssertFalse(session.select(id: "c"))
        XCTAssertTrue(session.refresh(windows: [c, b, a], allSpaces: false, assignments: nil))
        XCTAssertNil(session.groupID)
        XCTAssertTrue(session.groupCounts.isEmpty)
        XCTAssertEqual(session.selectedIndex, 2)
        XCTAssertTrue(session.refresh(windows: [c, b], allSpaces: false, assignments: nil))
        XCTAssertEqual(session.selectedWindowID, "b")
    }

    func testApplicationAndSpaceRestrictionsApplyBeforeCounting() throws {
        var remote = b
        remote.space = WindowSpace(id: 2, index: 2, isCurrent: false)
        let windows = [remote, c, a]
        var session = try XCTUnwrap(SwitcherSession(windows: windows, processID: 1, allSpaces: false,
                                                    assignments: groups, startsInGroupMode: true,
                                                    focusedID: "c", reverse: false))
        XCTAssertEqual(session.groupCounts, ["work": 1])
        XCTAssertEqual(session.selectedWindowID, "a")
        XCTAssertTrue(session.refresh(windows: windows, allSpaces: true, assignments: groups))
        session.search("Editor")
        XCTAssertEqual(session.results.map(\.window.id), ["a", "b"])
        XCTAssertFalse(session.refresh(windows: [c], allSpaces: true, assignments: groups))
        XCTAssertNil(SwitcherSession(windows: [c], processID: 1, allSpaces: true, assignments: nil,
                                     startsInGroupMode: false, focusedID: nil, reverse: true))
    }

    func testSidebarPresentationChangesNeverMoveWindowsBetweenGroups() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = GroupStore(fileURL: directory.appendingPathComponent("groups.json"))
        store.reconcile([a, b, c])
        store.createGroup(name: "Web")
        let web = try XCTUnwrap(store.groups.last?.id)
        store.moveWindow(id: c.id, to: web)
        let membership = store.groupIDsByWindowID
        let recent = [b, c, a]
        let other = GroupStore.ungroupedID
        XCTAssertEqual(store.sidebarWindows(recent: recent, grouped: false, savedOrder: false), [other: recent])
        XCTAssertEqual(store.sidebarWindows(recent: recent, grouped: false, savedOrder: true), [other: [a, b, c]])
        XCTAssertEqual(store.sidebarWindows(recent: recent, grouped: true, savedOrder: false), [other: [b, a], web: [c]])
        XCTAssertEqual(store.sidebarWindows(recent: recent, grouped: true, savedOrder: true), [other: [a, b], web: [c]])
        store.reorderInGroup(id: b.id, flatOrder: ["b", "c", "a"])
        XCTAssertEqual(store.groupIDsByWindowID, membership)
        XCTAssertEqual(store.orderedWindowIDs, ["b", "a", "c"])
        store.togglePin(id: a.id)
        XCTAssertEqual(store.pinnedWindowIDs, ["a"])
        store.togglePin(id: a.id)
        XCTAssertTrue(store.pinnedWindowIDs.isEmpty)
    }

    func testGroupMoveKeepsSelectionInRecentOrder() throws {
        var session = try start(grouped: true)
        XCTAssertEqual(session.selectedWindowID, "b")
        XCTAssertTrue(session.refresh(windows: [c, a, b], allSpaces: false,
                                      assignments: ["a": "work", "b": "personal", "c": "personal"]))
        XCTAssertEqual(session.groupID, "personal")
        XCTAssertEqual(session.selectedWindowID, "b")
    }

    func testDragInAnotherGroupDoesNotSaveTemporarilyClampedPin() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = GroupStore(fileURL: dir.appendingPathComponent("groups.json"))
        let d = WindowInfo(id: "d", appID: "web", appName: "Browser", title: "Delta", processID: 2)
        store.reconcile([a, b, c, d])
        store.createGroup(name: "Work")
        let work = try XCTUnwrap(store.groups.last?.id)
        store.moveWindow(id: "a", to: work)
        store.moveWindow(id: "b", to: work)
        store.togglePin(id: "b")
        XCTAssertEqual(store.pinPosition(id: "b"), 1)
        store.updateLiveWindows([b, c, d])
        store.moveWindow(id: "d", to: GroupStore.ungroupedID, before: "c")
        XCTAssertEqual(store.pinPosition(id: "b"), 1)
        store.moveWindow(id: "c", to: GroupStore.ungroupedID, before: "d",
                         visibleOrderByGroup: [work: ["b"], GroupStore.ungroupedID: ["c", "d"]])
        XCTAssertEqual(store.pinPosition(id: "b"), 1)
        store.updateLiveWindows([a, b, c, d])
        XCTAssertEqual(store.windows(in: work).map(\.id), ["a", "b"])
    }

    func testSavedOrderStepsRelativeToFocusAndWrapsWithoutGroupTabs() throws {
        func start(_ focus: String?, reverse: Bool = false) throws -> SwitcherSession {
            try XCTUnwrap(SwitcherSession(windows: [a, b, c], processID: nil, allSpaces: false,
                                         assignments: nil, startsInGroupMode: false, focusedID: focus,
                                         reverse: reverse, savedOrder: ["c", "a", "b"]))
        }
        let session = try start("a")
        XCTAssertTrue(session.followsSavedOrder)
        XCTAssertTrue(session.groupCounts.isEmpty)
        XCTAssertEqual(session.results.map(\.window.id), ["c", "a", "b"])
        XCTAssertEqual(session.selectedWindowID, "b")
        XCTAssertEqual(try start("a", reverse: true).selectedWindowID, "c")
        XCTAssertEqual(try start("b").selectedWindowID, "c")
        XCTAssertEqual(try start("c", reverse: true).selectedWindowID, "b")
        XCTAssertEqual(try start(nil).selectedWindowID, "c")
    }

    func testSavedOrderIgnoresStaleIDsAndRetainsNewWindows() throws {
        var session = try XCTUnwrap(SwitcherSession(windows: [a, b, a, c], processID: nil, allSpaces: false,
                                                    assignments: groups, startsInGroupMode: false, focusedID: nil,
                                                    reverse: false, savedOrder: ["gone", "c", "c"]))
        XCTAssertEqual(session.results.map(\.window.id), ["c", "a", "b"])
        XCTAssertEqual(session.groupCounts, [GroupStore.ungroupedID: 1, "work": 2])
        XCTAssertTrue(session.refresh(windows: [b, a, c], allSpaces: false, assignments: groups))
        XCTAssertFalse(session.followsSavedOrder)
        XCTAssertEqual(session.results.map(\.window.id), ["b", "a", "c"])
        XCTAssertEqual(session.selectedWindowID, "c")
    }

    func testSavedOrderWithinDesktopAndApplicationSurvivesSearch() throws {
        let remote = WindowSpace(id: 2, index: 2, isCurrent: false)
        let d = WindowInfo(id: "d", appID: "app", appName: "Editor", title: "Delta", processID: 1, space: remote)
        let e = WindowInfo(id: "e", appID: "app", appName: "Editor", title: "Echo", processID: 1, space: remote)
        let windows = [a, c, d, e, b]
        let order = ["e", "c", "b", "d", "a"]
        var session = try XCTUnwrap(SwitcherSession(windows: windows, processID: 1, allSpaces: false,
                                                    assignments: groups, startsInGroupMode: false,
                                                    focusedID: "b", reverse: false, savedOrder: order))
        XCTAssertEqual(session.results.map(\.window.id), ["b", "a"])
        XCTAssertEqual(session.groupCounts, ["work": 2])
        XCTAssertTrue(session.refresh(windows: windows, allSpaces: true, assignments: groups, savedOrder: order))
        session.search("Editor")
        XCTAssertEqual(session.results.map(\.window.id), ["b", "a", "e", "d"])
        session.search("Echo")
        XCTAssertEqual(session.selectedWindowID, "e")
        session.search("")
        XCTAssertEqual(session.selectedWindowID, "a")
    }

    func testSessionFollowsStoreGroupsAndDragDuringSearch() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = GroupStore(fileURL: directory.appendingPathComponent("groups.json"))
        store.reconcile([a, b, c])
        store.createGroup(name: "Work")
        let work = try XCTUnwrap(store.groups.last?.id)
        store.createGroup(name: "Web")
        let web = try XCTUnwrap(store.groups.last?.id)
        store.moveWindow(id: "b", to: work)
        store.moveWindow(id: "a", to: work)
        store.moveWindow(id: "c", to: web)
        store.moveGroup(id: web, before: work)
        XCTAssertEqual(store.orderedWindowIDs, ["c", "b", "a"])
        var session = try XCTUnwrap(SwitcherSession(windows: [a, b, c], processID: nil, allSpaces: false,
                                                    assignments: store.groupIDsByWindowID, startsInGroupMode: true,
                                                    focusedID: "a", reverse: false, savedOrder: store.orderedWindowIDs))
        XCTAssertEqual(session.groupID, work)
        XCTAssertEqual(session.results.map(\.window.id), ["b", "a"])
        session.search("Editor")
        store.moveWindow(id: "b", to: web, before: "c")
        XCTAssertTrue(session.refresh(windows: [a, c, b], allSpaces: false,
                                      assignments: store.groupIDsByWindowID, savedOrder: store.orderedWindowIDs))
        XCTAssertEqual(session.groupID, web)
        XCTAssertEqual(session.selectedWindowID, "b")
        XCTAssertEqual(session.query, "Editor")
        session.search("")
        XCTAssertTrue(session.changeGroup(to: nil))
        XCTAssertEqual(session.results.map(\.window.id), ["b", "c", "a"])
        XCTAssertEqual(session.selectedWindowID, "b")
    }

    func testNewWindowsCanBeReorderedAndPinnedBeforeRestart() {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("groups.json")
        let store = GroupStore(fileURL: url)
        store.reconcile([a])
        store.updateLiveWindows([a, b, c])
        store.moveWindow(id: "a", to: GroupStore.ungroupedID, before: "c")
        XCTAssertEqual(store.orderedWindowIDs, ["b", "a", "c"])
        store.togglePin(id: "a")
        store.updateLiveWindows([a, c])
        XCTAssertEqual(store.orderedWindowIDs, ["c", "a"])
        let restored = GroupStore(fileURL: url)
        restored.reconcile([c, b, a])
        XCTAssertEqual(restored.pinPosition(id: "a"), 1)
        XCTAssertEqual(restored.orderedWindowIDs, ["b", "a", "c"])
    }
}
