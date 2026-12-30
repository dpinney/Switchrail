import XCTest
@testable import OpenContextsCore

final class WindowInfoTests: XCTestCase {
    func testDisplayTitleTrimsAndFallsBackWithoutChangingRawTitle() {
        var window = WindowInfo(id: "1", appID: "com.example.app", appName: "NetEase Music",
                                title: "  Playlist \n", processID: 1)
        XCTAssertEqual(window.displayTitle, "Playlist")
        XCTAssertEqual(window.title, "  Playlist \n")

        window.title = " \t\n "
        XCTAssertEqual(window.displayTitle, "NetEase Music")
        XCTAssertEqual(window.title, " \t\n ")
    }

    func testAppDetailDoesNotRepeatOrChangeTheWindowTitle() {
        var window = WindowInfo(id: "1", appID: "browser", appName: "Safari", title: "", processID: 1)
        for title in ["", "  Safari  ", "SAFARI"] {
            window.title = title
            XCTAssertNil(window.listTitles.app)
            XCTAssertEqual(window.listTitles.window, window.displayTitle)
        }
        for title in ["Field notes", "Field notes — Safari", "Field notes - SAFARI"] {
            window.title = title
            XCTAssertEqual(window.listTitles.window, "Field notes")
            XCTAssertEqual(window.listTitles.app, "Safari")
            XCTAssertEqual(window.displayTitle, title)
        }
        window.title = "Safari tips — Safari Extensions"
        XCTAssertEqual(window.listTitles.window, window.title)
    }

    func testSwitchingContextFollowsTheTitleWithoutRepeatingOrHidingTheApp() {
        var window = WindowInfo(id: "1", appID: "browser", appName: "Safari",
                                title: "Field notes — Safari", processID: 1)
        window.listContext = ["Desktop 2", "Research"]
        XCTAssertEqual(window.listTitles.window, "Field notes · Desktop 2 · Research")
        XCTAssertEqual(window.listTitles.app, "Safari")
        XCTAssertEqual(window.displayTitle, "Field notes — Safari · Desktop 2 · Research")
        XCTAssertEqual(window.title, "Field notes — Safari")

        for title in ["", "Safari", "Safari — SAFARI"] {
            window.title = title
            XCTAssertEqual(window.listTitles.window, "Safari · Desktop 2 · Research")
            XCTAssertNil(window.listTitles.app)
        }
        window.title = "Inbox"
        window.listContext = ["Desktop 2", "Safari"]
        XCTAssertEqual(window.listTitles.window, "Inbox · Desktop 2 · Safari")
        XCTAssertNil(window.listTitles.app)
    }
}
