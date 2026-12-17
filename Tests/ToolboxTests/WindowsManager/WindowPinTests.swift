import XCTest
@testable import Toolbox

final class WindowPinTests: XCTestCase {
    let display = CGRect(x: 0, y: 31, width: 1920, height: 1049)
    private func left() throws -> WindowPair {
        let screens = WindowScreens(primaryHeight: 1080, frames: [display])
        return try XCTUnwrap(WindowPair(goal: WindowLayout.left.frame(in: display), screens: screens))
    }

    func testMatchingHalvesAndStackedWindowsDoNotCreatePins() throws {
        let pair = try left()
        var pins = WindowPins()
        pins.reconcile([DesktopWindow(id: 1, pid: 9, frame: pair.goal),
                        DesktopWindow(id: 2, pid: 10, frame: pair.goal),
                        DesktopWindow(id: 3, pid: 11, frame: pair.goal),
                        DesktopWindow(id: 4, pid: 12, frame: pair.other)])
        XCTAssertTrue(pins.entries.isEmpty)
        let sides = WindowSides(pair: pair, pointer: .zero, pins: pins.entries, excluding: 5)
        XCTAssertTrue(sides.left && sides.right)
    }

    func testMoveResizeMinimizeCloseAndReplacementReleaseOnlyThatPin() throws {
        let pair = try left()
        let original = DesktopWindow(id: 1, pid: 10, frame: pair.goal)
        let other = DesktopWindow(id: 2, pid: 10, frame: pair.other)
        let sameSpot = DesktopWindow(id: 3, pid: 10, frame: pair.goal)
        for now in [
            [DesktopWindow(id: 1, pid: 10, frame: pair.goal.offsetBy(dx: 1, dy: 0))],
            [DesktopWindow(id: 1, pid: 10, frame: pair.goal.insetBy(dx: 0, dy: 2))],
            [DesktopWindow(id: 1, pid: 11, frame: pair.goal)],
            []
        ] {
            var pins = WindowPins()
            pins.confirm(pair, window: original)
            pins.confirm(pair.reversed(), window: other)
            pins.reconcile([original, sameSpot, other])
            XCTAssertFalse(pair.available(in: pins.entries, excluding: 3))
            pins.reconcile(now + [sameSpot, other])
            XCTAssertTrue(pair.available(in: pins.entries, excluding: 3))
            XCTAssertFalse(pair.reversed().available(in: pins.entries, excluding: 3))
            pins.reconcile([original, sameSpot, other])
            XCTAssertTrue(pair.available(in: pins.entries, excluding: 3))
        }
    }

    func testVerifiedWindowWinsOverSiblingAlreadyAtDestination() throws {
        let pair = try left()
        let owner = WindowOwner(pid: 10, bundle: "test", name: "Sample")
        let existing = DesktopWindow(id: 1, pid: owner.pid, frame: pair.goal)
        let before = DesktopWindow(id: 2, pid: owner.pid, frame: display)
        let after = DesktopWindow(id: 2, pid: owner.pid, frame: pair.goal)
        XCTAssertEqual(DesktopWindow.placed(owner: owner, from: display, to: pair.goal,
            before: [existing, before], after: [existing, after], knownID: nil)?.id, 2)
        XCTAssertNil(DesktopWindow.placed(owner: owner, from: pair.goal, to: pair.goal,
            before: [existing, after], after: [existing, after], knownID: nil))
    }

    func testAlreadyPositionedWindowCannotCreateAPin() throws {
        let half = try left()
        let owner = WindowOwner(pid: 10, bundle: "test", name: "Sample")
        for goal in [half.goal, half.other] {
            for dx in [CGFloat.zero, 1] {
                let frame = goal.offsetBy(dx: dx, dy: 0)
                let window = DesktopWindow(id: 1, pid: owner.pid, frame: frame)
                for id in [nil, window.id] {
                    XCTAssertNil(DesktopWindow.placed(owner: owner, from: frame, to: goal,
                        before: [window], after: [window], knownID: id))
                }
            }
        }
    }
}
