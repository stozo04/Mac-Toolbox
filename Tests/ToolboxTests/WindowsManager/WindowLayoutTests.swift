import XCTest
@testable import Toolbox

final class WindowLayoutTests: XCTestCase {
    private let left = CGRect(x: -1920, y: -200, width: 1920, height: 1049)
    private let right = CGRect(x: 0, y: 27, width: 1511, height: 953)
    private let start = CGRect(x: 30, y: 70, width: 900, height: 630)
    private var screens: WindowScreens { WindowScreens(primaryHeight: 1000, frames: [right, left]) }

    func testBothInnerHalvesUseTheChosenDisplay() throws {
        var state = WindowArrangements<Int>()
        XCTAssertEqual(screens.orderedDisplays, [left, right])
        XCTAssertEqual(screens.label(for: left), "Left Display")
        XCTAssertEqual(screens.label(for: right), "Right Display")
        XCTAssertEqual(try state.destination(for: 1, command: .place(.right, display: left),
                                             frame: start, screens: screens),
                       CGRect(x: -960, y: -200, width: 960, height: 1049))
        XCTAssertEqual(try state.destination(for: 2, command: .place(.left, display: right),
                                             frame: left, screens: screens),
                       CGRect(x: 0, y: 27, width: 755, height: 953))
    }

    func testFullCoverageWithoutOverlapsOrRoundingGaps() {
        let groups: [[WindowLayout]] = [[.left, .right], [.top, .bottom],
            [.topLeft, .topRight, .bottomLeft, .bottomRight], [.first, .middle, .last],
            [.wideLeft, .last], [.first, .wideRight], [.left, .topRight, .bottomRight]]
        for display in screens.frames {
            for group in groups {
                let tiles = group.map { $0.frame(in: display) }
                for (i, tile) in tiles.enumerated() {
                    XCTAssertTrue(display.contains(tile))
                    XCTAssertFalse(tiles.prefix(i).contains { $0.intersects(tile) })
                    XCTAssertEqual(screens.flip(screens.flip(tile)), tile)
                }
                XCTAssertEqual(tiles.reduce(0) { $0 + $1.width * $1.height }, display.width * display.height)
            }
        }
    }

    func testUpperScreenAndPreviewUseSameTopCorner() {
        let upper = CGRect(x: 175, y: -900, width: 1200, height: 900)
        let pair = WindowScreens(primaryHeight: 1000, frames: [right, upper])
        XCTAssertEqual(pair.label(for: upper), "Upper Display")
        XCTAssertEqual(pair.label(for: right), "Lower Display")
        XCTAssertEqual(pair.flip(WindowLayout.topRight.frame(in: upper)),
                       CGRect(x: 775, y: 1450, width: 600, height: 450))
    }

    func testChangedDisplayCancelsAndReplacementDisplayIsDistinct() {
        let unplugged = WindowScreens(primaryHeight: 1000, frames: [right], displayIDs: [8])
        var state = WindowArrangements<Int>()
        XCTAssertThrowsError(try state.destination(for: 1, command: .place(.left, display: left),
                                                   frame: start, screens: unplugged)) {
            XCTAssertEqual($0 as? WindowActionFailure, .changed)
        }
        XCTAssertNotEqual(unplugged, WindowScreens(primaryHeight: 1000, frames: [right], displayIDs: [9]))
    }

    func testUndoStepsBackOnceAndRestoreStillReturnsToOriginal() throws {
        var state = WindowArrangements<Int>()
        let half = WindowLayout.left.frame(in: right)
        state.confirm(1, original: start, actual: half, screens: screens)
        state.confirm(1, original: half, actual: left, screens: screens)
        XCTAssertNil(try state.destination(for: 1, command: .fill, frame: left, screens: screens))
        XCTAssertEqual(try state.destination(for: 1, command: .undo, frame: left, screens: screens), half)
        state.didUndo(1, actual: half)
        XCTAssertNil(state.undo)
        XCTAssertEqual(try state.destination(for: 1, command: .restore, frame: half, screens: screens), start)
    }

    func testNewPlacementAfterManualMoveRestoresTheManualPosition() throws {
        var state = WindowArrangements<Int>()
        state.confirm(1, original: start, actual: right, screens: screens)
        let moved = start.offsetBy(dx: 90, dy: 10)
        let goal = try XCTUnwrap(state.destination(for: 1, command: .place(.left), frame: moved, screens: screens))
        XCTAssertNil(state.undo)
        state.confirm(1, original: moved, actual: goal, screens: screens)
        XCTAssertEqual(try state.destination(for: 1, command: .restore, frame: goal, screens: screens), moved)
    }
}
