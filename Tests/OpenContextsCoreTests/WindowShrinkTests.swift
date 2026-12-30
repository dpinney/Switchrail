import XCTest
@testable import OpenContextsCore

final class WindowShrinkTests: XCTestCase {
    private let screen = CGRect(x: 54, y: 28, width: 1386, height: 872)
    private let initial = CGRect(x: 100, y: 70, width: 1000, height: 800)

    func testEachPressUsesCurrentSizeAndKeepsOriginalCenter() throws {
        var frame = initial
        for size in [CGSize(width: 900, height: 720), CGSize(width: 810, height: 648),
                     CGSize(width: 729, height: 583), CGSize(width: 656, height: 525)] {
            let plan = try XCTUnwrap(WindowShrink(frame: frame, visible: screen))
            frame = plan.destination()
            XCTAssertEqual(frame.size, size)
            XCTAssertEqual(frame.midX, initial.midX)
            XCTAssertEqual(frame.midY, initial.midY)
        }
    }

    func testEachDimensionStopsAtItsOwnMinimum() throws {
        let minimum = CGSize(width: 950, height: 570)
        var frame = initial
        for i in 0..<15 {
            let next = try XCTUnwrap(WindowShrink(frame: frame, visible: screen)).destination(minimum: minimum)
            XCTAssertEqual(next.width, minimum.width)
            if i == 0 { XCTAssertEqual(next.height, 720) }
            XCTAssertGreaterThanOrEqual(next.height, minimum.height)
            XCTAssertLessThanOrEqual(next.height, frame.height)
            XCTAssertEqual(next.midX, initial.midX)
            XCTAssertEqual(next.midY, initial.midY)
            frame = next
        }
        XCTAssertEqual(frame.size, minimum)
    }

    func testMenuBarDockAndOverhangingEdges() throws {
        let frame = CGRect(x: -90, y: -40, width: 600, height: 400)
        let plan = try XCTUnwrap(WindowShrink(frame: frame, visible: screen))
        XCTAssertEqual(plan.destination(), CGRect(origin: screen.origin, size: CGSize(width: 540, height: 360)))
        let corner = try XCTUnwrap(WindowShrink(frame: frame.offsetBy(dx: 1080, dy: 710), visible: screen))
        XCTAssertEqual(corner.destination().maxX, screen.maxX)
        XCTAssertEqual(corner.destination().maxY, screen.maxY)
    }

    func testDisplaysWithNegativeOriginsAndTallNarrowDisplay() throws {
        for display in [CGRect(x: -1920, y: 25, width: 1920, height: 995),
                        CGRect(x: 0, y: -976, width: 1600, height: 976),
                        CGRect(x: 1440, y: -480, width: 900, height: 1500)] {
            let frame = CGRect(x: display.minX + 40, y: display.minY + 52, width: 660, height: 490)
            let result = try XCTUnwrap(WindowShrink(frame: frame, visible: display)).destination()
            XCTAssertTrue(display.contains(result))
            XCTAssertEqual(result.size, CGSize(width: 594, height: 441))
            XCTAssertEqual(result.midX, frame.midX)
            XCTAssertEqual(result.midY, frame.midY)
        }
    }

    func testDisconnectedDisplayAndOversizeMinimum() throws {
        let old = CGRect(x: 2800, y: -1220, width: 1800, height: 1100)
        let plan = try XCTUnwrap(WindowShrink(frame: old, visible: screen))
        XCTAssertEqual(plan.destination(), screen)
        let minimum = CGSize(width: 1500, height: 960)
        XCTAssertEqual(plan.destination(minimum: minimum), CGRect(origin: screen.origin, size: minimum))
    }

    func testAcceptedSizeWinsForAppMinimumAndTextCellRounding() throws {
        var frame = initial
        var moves = 0
        for _ in 0..<12 {
            let plan = try XCTUnwrap(WindowShrink(frame: frame, visible: screen))
            let success = plan.apply(resize: { size in
                frame.size = CGSize(width: max(910, (size.width / 10).rounded() * 10),
                                    height: max(680, (size.height / 16).rounded() * 16))
                return true
            }, readFrame: { frame }, move: { point in
                moves += 1
                frame.origin = point
                return true
            })
            XCTAssertTrue(success)
            XCTAssertEqual(frame.midX, initial.midX)
            XCTAssertEqual(frame.midY, initial.midY)
        }
        XCTAssertEqual(frame.size, CGSize(width: 910, height: 680))
        XCTAssertEqual(moves, 2, "A window at minimum size should stay put")
    }

    func testMinimumSizeStillRecoversAnOffscreenWindow() throws {
        for frame in [initial.offsetBy(dx: -150, dy: -100), initial.offsetBy(dx: 1800, dy: 900)] {
            let plan = try XCTUnwrap(WindowShrink(frame: frame, visible: screen))
            var actual = frame
            var moves = 0
            // The app accepts the AX write but clamps it to its current minimum size.
            XCTAssertTrue(plan.apply(resize: { _ in true }, readFrame: { actual }, move: {
                actual.origin = $0
                moves += 1
                return true
            }))
            XCTAssertEqual(actual, plan.destination(minimum: frame.size))
            XCTAssertTrue(screen.contains(actual))
            XCTAssertEqual(moves, 1)
        }
    }

    func testRoundingToTheSameSizeOnlyMovesWhenNecessary() throws {
        for frame in [CGRect(x: 200, y: 100, width: 4, height: 4),
                      CGRect(x: -100, y: -100, width: 4, height: 4)] {
            let plan = try XCTUnwrap(WindowShrink(frame: frame, visible: screen))
            var moves: [CGPoint] = []
            XCTAssertTrue(plan.apply(resize: { _ in XCTFail(); return false },
                                     readFrame: { XCTFail(); return nil },
                                     move: { moves.append($0); return true }))
            XCTAssertEqual(moves, screen.contains(frame) ? [] : [screen.origin])
        }
    }

    func testRefusedResizeDoesNotMoveTheWindow() throws {
        let plan = try XCTUnwrap(WindowShrink(frame: initial, visible: screen))
        XCTAssertFalse(plan.apply(resize: { _ in false }, readFrame: { XCTFail(); return nil },
                                  move: { _ in XCTFail(); return true }))
        XCTAssertTrue(plan.apply(resize: { _ in true }, readFrame: { self.initial },
                                 move: { _ in XCTFail(); return true }))
    }

    func testFailedReadOrMoveRestoresOriginalSize() throws {
        let plan = try XCTUnwrap(WindowShrink(frame: initial, visible: screen))
        for readFails in [true, false] {
            var writes: [CGSize] = []
            var moves = 0
            let success = plan.apply(resize: { writes.append($0); return true }, readFrame: {
                readFails ? nil : CGRect(origin: self.initial.origin, size: plan.destination().size)
            }, move: { _ in moves += 1; return false })
            XCTAssertFalse(success)
            XCTAssertEqual(writes, [plan.destination().size, initial.size])
            XCTAssertEqual(moves, readFails ? 0 : 1)
        }
    }

    func testInvalidFramesAndEmptyDisplaysAreIgnored() {
        for invalid in [CGRect.zero, .null, .infinite, CGRect(x: 0, y: 0, width: -7, height: 10),
                        CGRect(x: CGFloat.nan, y: 0, width: 800, height: 600)] {
            XCTAssertNil(WindowShrink(frame: invalid, visible: screen))
            XCTAssertNil(WindowShrink(frame: initial, visible: invalid))
        }
    }
}
