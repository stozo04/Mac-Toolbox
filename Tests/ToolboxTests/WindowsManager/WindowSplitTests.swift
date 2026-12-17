import XCTest
@testable import Toolbox

final class WindowSplitTests: XCTestCase {
    private let display = CGRect(x: -1920, y: 31, width: 1920, height: 1049)

    private func pair(_ side: WindowLayout) throws -> WindowPair {
        let screens = WindowScreens(primaryHeight: 1080, frames: [display])
        return try XCTUnwrap(WindowPair(goal: side.frame(in: display), screens: screens))
    }

    private final class Fixture {
        var frame: CGRect
        let minimum: CGFloat

        init(_ start: CGRect, minimum: CGFloat) {
            frame = start
            self.minimum = minimum
        }

        var placement: WindowPlacement {
            WindowPlacement(read: { self.frame }, validate: { _ in }, write: { change in
                switch change {
                case .position(let point): self.frame.origin = point
                case .size(let size): self.frame.size = CGSize(width: max(self.minimum, size.width), height: size.height)
                }
            })
        }
    }

    func testFailedWidthWriteNeverChangesPartner() throws {
        let half = try pair(.left)
        let placement = WindowPlacement(read: { self.display }, validate: { _ in }, write: { _ in
            throw WindowActionFailure.unsupported
        })
        XCTAssertThrowsError(try placement.snap(from: display, into: half) { _ in XCTFail("Must not resize the partner") }) {
            XCTAssertEqual($0 as? WindowActionFailure, .refused)
        }
    }

    func testEqualHalvesWhenBothCanShrink() throws {
        let half = try pair(.left)
        let window = Fixture(display, minimum: 750)
        let result = try window.placement.snap(from: display, into: half) { _ in XCTFail("Should keep equal halves") }
        XCTAssertEqual(result, half.goal)
    }

    func testPartialShrinkMovesDividerAndGalleryIntoRemainder() throws {
        let half = try pair(.right)
        let original = CGRect(x: -1800, y: 37, width: 1522, height: 1007)
        let window = Fixture(original, minimum: 1232)
        var adjusted: WindowPair?
        let result = try window.placement.snap(from: original, into: half) { adjusted = $0 }
        let actual = try XCTUnwrap(adjusted)
        XCTAssertEqual(result.width, 1232)
        XCTAssertEqual(result.maxX, display.maxX)
        XCTAssertEqual(actual.other.width, 688)
        XCTAssertEqual(actual.other.maxX, result.minX)
        XCTAssertEqual(actual.other.union(result), display)
        var pins = WindowPins()
        let first = DesktopWindow(id: 1, pid: 2, frame: result)
        pins.confirm(actual, window: first)
        XCTAssertTrue(actual.reversed().canOffer(after: 1, in: pins.entries))
        XCTAssertEqual(half.reversed().respecting(pins.entries, excluding: 5).goal, actual.other)
        XCTAssertEqual(half.respecting(pins.entries, excluding: 5).reversed().goal, actual.other)
        let second = DesktopWindow(id: 3, pid: 4, frame: actual.other)
        pins.confirm(actual.reversed(), window: second)
        XCTAssertFalse(half.available(in: pins.entries, excluding: 5))
        XCTAssertFalse(half.reversed().available(in: pins.entries, excluding: 5))
    }

    func testSecondAlreadyAtMinimumGivesFirstRemainder() throws {
        let half = try pair(.right)
        let first = Fixture(half.other, minimum: 650)
        let second = Fixture(CGRect(x: -1600, y: 80, width: 1140, height: 850), minimum: 1140)
        let result = try second.placement.snap(from: second.frame, into: half) {
            try first.placement.makeRoom(from: first.frame, for: $0.other)
        }
        XCTAssertEqual(result.width, 1140)
        XCTAssertEqual(first.frame.width, 780)
        XCTAssertEqual(first.frame.maxX, result.minX)
        XCTAssertEqual(first.frame.union(result), display)
    }

    func testImpossiblePairRestoresBothFrames() throws {
        let half = try pair(.left)
        let first = Fixture(half.other, minimum: 860)
        let original = CGRect(x: -1700, y: 45, width: 1400, height: 850)
        let second = Fixture(original, minimum: 1140)
        XCTAssertThrowsError(try second.placement.snap(from: original, into: half) {
            try first.placement.makeRoom(from: first.frame, for: $0.other)
        }) { XCTAssertEqual($0 as? WindowActionFailure, .noRoom) }
        XCTAssertEqual(first.frame, half.other)
        XCTAssertEqual(second.frame, original)
    }

    func testRefusedShrinkUsesMeasuredFrameWithinOnePoint() throws {
        let start = CGRect(x: -1600, y: 80, width: 1140, height: 850)
        for side in [WindowLayout.left, .right] {
            let half = try pair(side)
            var frame = start
            let placement = WindowPlacement(read: { frame }, validate: { _ in }, write: { change in
                switch change {
                case .position(let point): frame.origin = point
                case .size(let size) where size.width == half.goal.width:
                    // The app rounds its minimum width while declining the smaller size.
                    frame.size.width = start.width + 1
                case .size(let size): frame.size = size
                }
            })
            var remainder: CGRect?
            let result = try placement.snap(from: start, into: half) { remainder = $0.other }
            let neighbor = try XCTUnwrap(remainder)
            XCTAssertEqual(result.width, 1141)
            XCTAssertEqual(neighbor.width, 779)
            XCTAssertEqual(result.union(neighbor), display)
            XCTAssertFalse(result.intersects(neighbor))
        }
    }

    func testRefusedShrinkStillStopsAfterARealMove() throws {
        let half = try pair(.right)
        let start = CGRect(x: -1600, y: 80, width: 1140, height: 850)
        var frame = start
        var writes = 0
        let placement = WindowPlacement(read: { frame }, validate: { _ in }, write: { _ in
            writes += 1
            frame.origin.x += 2
        })
        XCTAssertThrowsError(try placement.snap(from: start, into: half) { _ in XCTFail("Partner changed") }) {
            XCTAssertEqual($0 as? WindowActionFailure, .unsafe)
        }
        XCTAssertEqual(writes, 1)
    }
}
