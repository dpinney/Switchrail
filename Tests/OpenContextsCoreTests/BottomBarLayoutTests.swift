import XCTest
@testable import OpenContextsCore

final class BottomBarLayoutTests: XCTestCase {
    func testKeyboardBarScrollsInsteadOfDroppingTitles() {
        let bar = BottomBarLayout(available: 224.5, preferredWidths: [120, 400, 550],
                                  headerWidths: [85], showsTitles: true, scrollTitles: true)
        XCTAssertTrue(bar.showsTitles)
        XCTAssertEqual(bar.itemWidths, [120, 224, 224])
        XCTAssertEqual(bar.totalWidth, 612)
    }

    func testNaturalWidthsRoundUpAndRespectBounds() {
        let bar = BottomBarLayout(available: 1000, preferredWidths: [50, 105.25, 300],
                                  headerWidths: [22, 58.1, 200], showsTitles: true)
        XCTAssertTrue(bar.showsTitles)
        XCTAssertEqual(bar.itemWidths, [100, 106, 240])
        XCTAssertEqual(bar.headerWidths, [44, 59, 104])
        XCTAssertEqual(bar.totalWidth, 653)
    }

    func testSharedCreateButtonExpandsOnlyIntoAvailableSpace() {
        func layout(_ capacity: CGFloat) -> BottomBarLayout {
            BottomBarLayout(available: capacity, preferredWidths: [120, 140],
                            headerWidths: [128, 200], showsTitles: true, inlineCreateHeader: 0)
        }
        let wide = layout(1000)
        XCTAssertEqual(wide.headerWidths, [128, 104])
        XCTAssertEqual(wide.itemWidths, [120, 140])
        let snug = layout(415)
        XCTAssertTrue(snug.showsTitles)
        XCTAssertEqual(snug.headerWidths, [111, 104])
        XCTAssertEqual(snug.itemWidths, [100, 100])
        XCTAssertEqual(snug.totalWidth, 415)
        let compact = layout(288)
        XCTAssertEqual(compact.headerWidths, [44, 44])
        XCTAssertTrue(compact.showsTitles)
        XCTAssertFalse(layout(287).showsTitles)
    }

    func testShortTitlesReleaseSpaceToLongTitlesInOriginalOrder() {
        let bar = BottomBarLayout(available: 482.5, preferredWidths: [240, 101, 230],
                                  headerWidths: [70], showsTitles: true)
        XCTAssertEqual(bar.itemWidths, [156, 101, 155])
        XCTAssertEqual(bar.totalWidth, 482)
    }

    func testCompactHeadersPreserveTitlesAtThreshold() {
        let bar = BottomBarLayout(available: 244, preferredWidths: [145, 155],
                                  headerWidths: [96], showsTitles: true)
        XCTAssertTrue(bar.showsTitles)
        XCTAssertEqual(bar.headerWidths, [44])
        XCTAssertEqual(bar.itemWidths, [100, 100])
        XCTAssertEqual(bar.totalWidth, 244)
    }

    func testTooLittleRoomForTitlesFallsBackToEqualIcons() {
        let bar = BottomBarLayout(available: 243.9, preferredWidths: [145, 155],
                                  headerWidths: [96], showsTitles: true)
        XCTAssertFalse(bar.showsTitles)
        XCTAssertEqual(bar.itemWidths, [44, 44])
        XCTAssertEqual(bar.totalWidth, 132)
    }

    func testIconModeShrinksUniformlyThenOverflows() {
        for (available, width) in [(220, 44), (123, 39), (116, 36), (80, 36)] {
            let bar = BottomBarLayout(available: CGFloat(available), preferredWidths: [55, 220],
                                      headerWidths: [44], showsTitles: false)
            XCTAssertFalse(bar.showsTitles)
            XCTAssertEqual(bar.itemWidths, [CGFloat(width), CGFloat(width)])
            XCTAssertEqual(bar.totalWidth, CGFloat(44 + 2 * width))
            XCTAssertEqual(bar.totalWidth > CGFloat(available), available < 116)
        }
    }

    func testEmptyGroupsUseOnlyHeaderWidths() {
        let bar = BottomBarLayout(available: 300, preferredWidths: [],
                                  headerWidths: [72, 68], showsTitles: true)
        XCTAssertEqual(bar.itemWidths, [])
        XCTAssertEqual(bar.headerWidths, [72, 68])
        XCTAssertEqual(bar.totalWidth, 140)
    }

    func testCrowdedDisplayKeepsEveryWindowReachableByScrolling() {
        let bar = BottomBarLayout(available: 1440, preferredWidths: Array(repeating: 190, count: 200),
                                  headerWidths: [92, 80], showsTitles: true)
        XCTAssertFalse(bar.showsTitles)
        XCTAssertEqual(bar.itemWidths, Array(repeating: 36, count: 200))
        XCTAssertEqual(bar.totalWidth, 7288)
    }
}
