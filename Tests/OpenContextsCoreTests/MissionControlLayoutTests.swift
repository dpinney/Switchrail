import XCTest
@testable import OpenContextsCore

final class MissionControlLayoutTests: XCTestCase {
    typealias Layout = MissionControlLayout
    let a = CGRect(x: 16, y: 576, width: 554, height: 407)
    let b = CGRect(x: 452, y: 184, width: 582, height: 379)

    private func tile(_ frame: CGRect, _ title: String = "Draft") -> Layout.Thumbnail {
        .init(frame: frame, title: title)
    }

    private func window(_ frame: CGRect, _ id: UInt32 = 1, _ pid: Int32 = 33) -> Layout.Window {
        .init(id: id, pid: pid, frame: frame)
    }

    private func quartz(_ frame: CGRect) -> CGRect {
        CGRect(x: frame.minX, y: 1080 - frame.maxY, width: frame.width, height: frame.height)
    }

    func testSameTitlesAcrossAppsAndReorderedThumbnails() {
        let labels = Layout.labels(thumbnails: [tile(b), tile(a)], windows: [window(a), window(b, 2, 88)])
        XCTAssertEqual(labels.map(\.window.pid), [33, 88])
        XCTAssertEqual(labels.map(\.window.id), [1, 2])
        XCTAssertEqual(labels.map(\.visible), [a, b])
        XCTAssertEqual(labels.map(\.title), ["Draft", "Draft"])
    }

    func testNoGuessingWhenTheDockOrWindowsAreMissingOrAmbiguous() {
        XCTAssertTrue(Layout.labels(thumbnails: [], windows: [window(a)]).isEmpty)
        XCTAssertTrue(Layout.labels(thumbnails: [tile(a)], windows: []).isEmpty)
        XCTAssertTrue(Layout.labels(thumbnails: [tile(a)], windows: [window(b)]).isEmpty)
        XCTAssertTrue(Layout.labels(thumbnails: [tile(a)], windows: [window(a), window(a, 2, 88)]).isEmpty)
        XCTAssertTrue(Layout.labels(thumbnails: [tile(a), tile(a, "Other")], windows: [window(a)]).isEmpty)
        XCTAssertTrue(Layout.labels(thumbnails: [tile(a)], windows: [window(a, 0)]).isEmpty)
        XCTAssertTrue(Layout.labels(thumbnails: [tile(a)], windows: [window(a, 1, 0)]).isEmpty)
    }

    func testRoundingButNotMismatchedAnimationFrames() {
        let rounded = a.offsetBy(dx: -0.5, dy: 0.5)
        let moved = a.offsetBy(dx: 5, dy: -3)
        XCTAssertEqual(Layout.labels(thumbnails: [tile(a)], windows: [window(rounded)]).count, 1)
        XCTAssertTrue(Layout.labels(thumbnails: [tile(a)], windows: [window(moved)]).isEmpty)
    }

    func testMultipleDisplaysWithNegativeCoordinatesAndDifferentScaling() throws {
        // Quartz and AppKit both use points, independent of backing pixel scale.
        let screens = [CGRect(x: 0, y: 0, width: 1920, height: 1080),
                       CGRect(x: -1440, y: -110, width: 1440, height: 900),
                       CGRect(x: 0, y: -1080, width: 1920, height: 1080),
                       CGRect(x: 1920, y: 20, width: 1080, height: 1920)]
        let frames = screens.map { $0.insetBy(dx: 130, dy: 180) }
        let labels = Layout.labels(thumbnails: frames.map { tile($0) },
                                   windows: frames.enumerated().map { window($0.element, UInt32($0.offset + 1)) })
        XCTAssertEqual(labels.count, screens.count)
        for (index, label) in labels.enumerated() {
            let badge = quartz(label.frame(width: 280, primaryTop: 1080))
            XCTAssertTrue(screens[index].contains(badge))
            XCTAssertTrue(frames[index].contains(badge))
            XCTAssertEqual(badge.midX, frames[index].midX, accuracy: 0.5)
            XCTAssertEqual(badge.maxY, frames[index].maxY - 28)
        }
    }

    func testChangingSpaceReplacesWindowIDAndTitleWithoutHistory() {
        let before = Layout.labels(thumbnails: [tile(a)], windows: [window(a)])
        let after = Layout.labels(thumbnails: [tile(a, "Notes")], windows: [window(a, 7, 55)])
        XCTAssertNotEqual(before, after)
        XCTAssertEqual(after.first?.window.id, 7)
        XCTAssertEqual(after.first?.title, "Notes")
    }

    func testGroupedWindowsOnlyLabelTheirVisibleClickTargets() {
        let stack = [CGRect(x: 182, y: 407, width: 720, height: 529),
                     CGRect(x: 380, y: 330, width: 775, height: 474),
                     CGRect(x: 256, y: 275, width: 757, height: 492),
                     CGRect(x: 265, y: 263, width: 739, height: 511)]
        let labels = Layout.labels(thumbnails: stack.map { tile($0) },
                                   windows: stack.enumerated().map { window($0.element, UInt32($0.offset + 1)) })
        // The final window has only a 12-point strip and can't hold a readable label.
        XCTAssertEqual(labels.map(\.window.id), [1, 2, 3])
        for (index, label) in labels.enumerated() {
            let badge = quartz(label.frame(width: 230, primaryTop: 1080))
            XCTAssertTrue(stack[index].contains(badge))
            XCTAssertTrue(stack.prefix(index).allSatisfy { !$0.intersects(badge) })
        }
    }

    func testSmallThumbnailGetsCompactLabelWithinItsBounds() throws {
        let strip = CGRect(x: -600, y: 140, width: 115, height: 29)
        let label = try XCTUnwrap(Layout.labels(thumbnails: [tile(strip, "")], windows: [window(strip)]).first)
        let badge = quartz(label.frame(width: 300, primaryTop: 1080))
        XCTAssertTrue(strip.contains(badge))
        XCTAssertEqual(badge.height, 20)
        XCTAssertEqual(badge.width, 107)
    }

    func testStationarySwitchBarCannotInterceptAClickThroughALabel() throws {
        let thumbnail = CGRect(x: 597, y: 467, width: 352, height: 229)
        for bar in [CGRect(x: 836, y: 553, width: 188, height: 157),
                    CGRect(x: 648, y: 553, width: 376, height: 157),
                    CGRect(x: 0, y: 630, width: 1024, height: 80)] {
            let labels = Layout.labels(thumbnails: [tile(thumbnail)], windows: [window(thumbnail)], obstacles: [bar])
            let badge = try XCTUnwrap(labels.first).frame(width: 300, primaryTop: 768)
            let target = CGRect(x: badge.minX, y: 768 - badge.maxY, width: badge.width, height: badge.height)
            XCTAssertTrue(thumbnail.contains(target))
            XCTAssertFalse(target.intersects(bar))
        }
        XCTAssertTrue(Layout.labels(thumbnails: [tile(thumbnail)], windows: [window(thumbnail)],
                                    obstacles: [thumbnail]).isEmpty)
    }

    func testHiddenAndTinyWindowsGetNoMisleadingLabel() {
        let inside = a.insetBy(dx: 30, dy: 40)
        let tiny = CGRect(x: 10, y: 20, width: 32, height: 39)
        let labels = Layout.labels(thumbnails: [tile(inside), tile(a), tile(tiny)],
                                   windows: [window(a), window(inside, 2), window(tiny, 3)])
        XCTAssertEqual(labels.map(\.window.id), [1])
    }
}
