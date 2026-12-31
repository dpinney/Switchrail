import XCTest
@testable import OpenContextsCore

final class WindowSpaceTests: XCTestCase {
    private func window(_ id: String, app: String, space: WindowSpace?) -> WindowInfo {
        WindowInfo(id: id, appID: app, appName: app, title: "Project", processID: 1, space: space)
    }

    func testCurrentDesktopIsFirstAndKeepsRecentOrder() {
        let current = WindowSpace(id: 30, index: 3, isCurrent: true)
        let other = WindowSpace(id: 10, index: 1, isCurrent: false)
        let windows = [window("old-other", app: "Zulu", space: other),
                       window("recent", app: "Zulu", space: current),
                       window("older", app: "Alpha", space: current),
                       window("new-other", app: "Alpha", space: other)]
        XCTAssertEqual(WindowSwitcher.filter(windows, query: "", allSpaces: true).map(\.window.id),
                       ["recent", "older", "new-other", "old-other"])
        XCTAssertEqual(WindowSwitcher.filter(windows, query: "", allSpaces: false).map(\.window.id),
                       ["recent", "older"])
    }

    func testMultipleCurrentDisplaysKeepRecentOrderWhenOtherDesktopsAreEnabled() throws {
        let primary = WindowSpace(id: 10, index: 1, isCurrent: true)
        let secondary = WindowSpace(id: 30, index: 3, isCurrent: true)
        let other = WindowSpace(id: 20, index: 2, isCurrent: false)
        let focused = window("focus", app: "Editor", space: secondary)
        let recent = window("recent", app: "Editor", space: secondary)
        let older = window("older", app: "Browser", space: primary)
        let unknown = window("unknown", app: "Viewer", space: nil)
        let remote = window("remote", app: "Editor", space: other)
        let windows = [focused, recent, older, unknown, remote]
        let local = WindowSwitcher.filter(windows, query: "", allSpaces: false)
        let all = WindowSwitcher.filter(windows, query: "", allSpaces: true)
        XCTAssertEqual(all.map(\.window.id), local.map(\.window.id) + ["remote"])

        let forward = try XCTUnwrap(SwitcherSession(windows: windows, processID: nil, allSpaces: true,
            assignments: nil, startsInGroupMode: false, focusedID: focused.id, reverse: false))
        XCTAssertEqual(forward.selectedWindowID, recent.id)

        let reverse = try XCTUnwrap(SwitcherSession(windows: [focused, older], processID: nil, allSpaces: true,
            assignments: nil, startsInGroupMode: false, focusedID: focused.id, reverse: true))
        XCTAssertEqual(reverse.selectedWindowID, older.id)
    }

    func testSearchAndSavedOrderApplyAcrossVisibleDisplaysBeforeRemoteWindows() throws {
        let desktop = WindowSpace(id: 10, index: 1, isCurrent: true)
        let external = WindowSpace(id: 20, index: 2, isCurrent: true)
        let remote = WindowSpace(id: 30, index: 3, isCurrent: false)
        let windows = [window("prefix", app: "Code Editor", space: desktop),
                       window("exact", app: "Code", space: external),
                       window("away", app: "Code", space: remote)]
        let matches = WindowSwitcher.filter(windows, query: "Code", allSpaces: true)
        XCTAssertEqual(matches.map(\.window.id), ["exact", "prefix", "away"])

        var session = try XCTUnwrap(SwitcherSession(windows: windows, processID: nil, allSpaces: true,
            assignments: nil, startsInGroupMode: false, focusedID: "exact", reverse: false,
            savedOrder: ["away", "exact", "prefix"]))
        XCTAssertEqual(session.results.map(\.window.id), ["exact", "prefix", "away"])
        XCTAssertEqual(session.selectedWindowID, "prefix")
        XCTAssertTrue(session.refresh(windows: windows, allSpaces: false, assignments: nil,
                                      savedOrder: ["away", "exact", "prefix"]))
        XCTAssertEqual(session.results.map(\.window.id), ["exact", "prefix"])
        XCTAssertEqual(session.selectedWindowID, "prefix")
    }

    func testOtherDesktopsIgnoreRecentOrderAndFollowDesktopIndex() {
        let first = WindowSpace(id: 50, index: 1, isCurrent: false)
        let second = WindowSpace(id: 10, index: 2, isCurrent: false)
        let windows = [window("b", app: "Zulu", space: first), window("c", app: "Alpha", space: second),
                       window("a", app: "Alpha", space: first)]
        let expected = ["a", "b", "c"]
        XCTAssertEqual(WindowSwitcher.filter(windows, query: "", allSpaces: true).map(\.window.id), expected)
        XCTAssertEqual(WindowSwitcher.filter(windows.reversed(), query: "", allSpaces: true).map(\.window.id), expected)
    }

    func testSearchKeepsCurrentDesktopAheadOfStrongerOtherDesktopMatch() {
        let current = WindowSpace(id: 2, index: 2, isCurrent: true)
        let other = WindowSpace(id: 1, index: 1, isCurrent: false)
        let windows = [window("other", app: "Code", space: other), window("current", app: "My Code", space: current)]
        let results = WindowSwitcher.filter(windows, query: "code", allSpaces: true)
        XCTAssertEqual(results.map(\.window.id), ["current", "other"])
        XCTAssertFalse(results[0].appRanges.isEmpty)
        XCTAssertTrue(WindowSwitcher.filter(windows, query: "missing", allSpaces: true).isEmpty)
    }

    func testUnknownDesktopRemainsAvailableWhenTopologyIsUnavailable() {
        let windows = [window("fallback", app: "Editor", space: nil)]
        XCTAssertEqual(WindowSwitcher.filter(windows, query: "", allSpaces: false).map(\.window.id), ["fallback"])
    }
}
