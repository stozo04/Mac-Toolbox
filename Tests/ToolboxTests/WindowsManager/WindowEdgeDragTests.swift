import XCTest
@testable import Toolbox

final class WindowEdgeDragTests: XCTestCase {
    let left = WindowEdge.Display(frame: CGRect(x: -1920, y: -100, width: 1920, height: 1080),
                                usable: CGRect(x: -1860, y: -100, width: 1860, height: 1050))
    let right = WindowEdge.Display(frame: CGRect(x: 0, y: 0, width: 1511, height: 1000),
                                 usable: CGRect(x: 0, y: 30, width: 1511, height: 940))

    func testPhysicalOutsideEdgesLandInsideMenuBarAndDock() {
        for (point, expected) in [(CGPoint(x: -1920, y: 40), WindowLayout.left.frame(in: left.usable)),
                                  (CGPoint(x: 1510, y: 800), WindowLayout.right.frame(in: right.usable)),
                                  (CGPoint(x: -142, y: 979), left.usable),
                                  (CGPoint(x: 920, y: 999), right.usable)] {
            var drag = WindowEdge(displays: [left, right])
            XCTAssertNil(drag.drop(at: point))
            drag.update(at: point, time: 0)
            XCTAssertEqual(drag.preview, expected)
            XCTAssertEqual(drag.drop(at: point), expected)
            XCTAssertNil(drag.drop(at: CGPoint(x: 65, y: 500)))
        }
    }

    func testOnlyOverlappingPartOfEdgeIsShared() {
        var drag = WindowEdge(displays: [left, right])
        drag.update(at: CGPoint(x: -1, y: -55), time: 0)
        XCTAssertEqual(drag.preview, WindowLayout.right.frame(in: left.usable))
        drag.update(at: CGPoint(x: -1, y: 55), time: 1)
        XCTAssertNil(drag.preview)
    }

    func testPauseOnEitherSideAndCrossingCancelsBeforeRelease() {
        var drag = WindowEdge(displays: [right, left])
        let a = CGPoint(x: -1, y: 500), b = CGPoint(x: 0, y: 500)
        drag.update(at: a, time: 0)
        drag.update(at: a, time: 0.3)
        XCTAssertNil(drag.drop(at: a))
        drag.update(at: a, time: 0.36)
        XCTAssertEqual(drag.drop(at: a), WindowLayout.right.frame(in: left.usable))
        XCTAssertNil(drag.drop(at: b))
        drag.update(at: b, time: 0.4)
        XCTAssertNil(drag.preview)
        drag.update(at: b, time: 0.8)
        XCTAssertEqual(drag.drop(at: b), WindowLayout.left.frame(in: right.usable))
        drag.update(at: CGPoint(x: 55, y: 500), time: 1)
        XCTAssertNil(drag.preview)
        XCTAssertNil(drag.drop(at: b))
    }

    func testSlowCrossingAndMovingAlongSeamDoNotCountAsPauses() {
        var drag = WindowEdge(displays: [left, right])
        for (i, x) in [-11, -6, -1, 0, 5, 10, 15].enumerated() {
            drag.update(at: CGPoint(x: x, y: 60), time: Double(i) * 0.22)
            XCTAssertNil(drag.preview)
        }
        drag.update(at: CGPoint(x: 3, y: 75), time: 2)
        drag.update(at: CGPoint(x: 3, y: 99), time: 2.4)
        XCTAssertNil(drag.preview)
    }

    func testVerticallySharedTopWaitsForAPause() {
        let upper = WindowEdge.Display(frame: right.frame.offsetBy(dx: 0, dy: 1000),
                                     usable: right.usable.offsetBy(dx: 0, dy: 1000))
        var drag = WindowEdge(displays: [upper, right])
        let p = CGPoint(x: 600, y: 1000)
        drag.update(at: p, time: 0)
        XCTAssertNil(drag.preview)
        drag.update(at: p, time: 0.4)
        XCTAssertEqual(drag.preview, right.usable)
        XCTAssertNil(drag.drop(at: CGPoint(x: 600, y: 1001)))
    }

    func testDraggingAnAlreadyTiledWindowMayRestoreItsFloatingSize() {
        let start = CGRect(x: 960, y: 31, width: 960, height: 1049)
        let moving = CGRect(x: 1735, y: 455, width: 741, height: 459)
        XCTAssertTrue(WindowEdge.moved(from: start, to: moving))
        let resized = CGRect(x: start.minX, y: start.maxY - moving.height, width: moving.width, height: moving.height)
        XCTAssertFalse(WindowEdge.moved(from: start, to: resized))
    }

    func testExactRightEdgeUsesOutsideDisplayButJoinBelongsToNextDisplay() {
        var drag = WindowEdge(displays: [left, right])
        let end = CGPoint(x: right.frame.maxX, y: 500)
        drag.update(at: end, time: 0)
        XCTAssertEqual(drag.drop(at: end), WindowLayout.right.frame(in: right.usable))
        drag.update(at: CGPoint(x: 0, y: 500), time: 1)
        XCTAssertNil(drag.preview)
    }

    func testExactTopAtThePhysicalBoundary() {
        var drag = WindowEdge(displays: [right])
        let p = CGPoint(x: 920, y: 1000)
        drag.update(at: p, time: 0)
        XCTAssertEqual(drag.drop(at: p), right.usable)
    }

    func testReleaseAfterLeavingThePausePointBetweenTimerTicks() {
        var drag = WindowEdge(displays: [left, right])
        let p = CGPoint(x: -1, y: 500)
        drag.update(at: p, time: 0)
        drag.update(at: p, time: 0.4)
        XCTAssertNotNil(drag.preview)
        XCTAssertNil(drag.drop(at: CGPoint(x: -1, y: 540)))
    }

    func testRefusedSnapRecoversTheReleasedFrameAndChecksRecovery() {
        let released = CGRect(x: 33, y: 142, width: 740, height: 458)
        let goal = WindowLayout.left.frame(in: right.usable)
        for allowRestore in [true, false] {
            var frame = released
            var writes: [CGRect] = []
            let result = WindowEdge.place(goal, read: { frame }) { requested in
                writes.append(requested)
                frame = requested == released && allowRestore ? released : goal.offsetBy(dx: 50, dy: 0)
            }
            XCTAssertEqual(writes, [goal, released])
            XCTAssertEqual(result, allowRestore ? .restored : .unsafe)
        }
    }
}

extension WindowEdgeDragTests {
    func testMirrorsBothHalvesOnlyOnTheTargetDisplay() throws {
        let screens = WindowScreens(primaryHeight: 1000, frames: [left.usable, right.usable])
        for display in screens.frames {
            for side in [WindowLayout.left, .right] {
                let goal = side.frame(in: display)
                let pair = try XCTUnwrap(WindowPair(goal: goal, screens: screens))
                XCTAssertEqual(pair.side, side)
                XCTAssertEqual(pair.goal.union(pair.other), display)
                XCTAssertEqual(pair.goal.intersection(pair.other).width, 0)
                XCTAssertEqual(pair.reversed().goal, pair.other)
                XCTAssertEqual(pair.reversed().other, goal)
                XCTAssertEqual(screens.flip(screens.flip(pair.other)), pair.other)
            }
            XCTAssertNil(WindowPair(goal: display, screens: screens))
        }
    }

    func testOccupancyDistinguishesSiblingWindowsAndOtherMonitors() throws {
        let screens = WindowScreens(primaryHeight: 1000, frames: [left.usable, right.usable])
        let pair = try XCTUnwrap(WindowPair(goal: WindowLayout.right.frame(in: right.usable), screens: screens))
        let elsewhere = WindowLayout.left.frame(in: left.usable)
        var pins = WindowPins()
        let first = DesktopWindow(id: 1, pid: 10, frame: pair.goal)
        let unrelated = DesktopWindow(id: 2, pid: 10, frame: elsewhere)
        pins.confirm(pair, window: first)
        pins.reconcile([first, unrelated])
        XCTAssertTrue(pair.available(in: pins.entries, excluding: 1))
        XCTAssertTrue(pair.reversed().available(in: pins.entries, excluding: 1))
        XCTAssertTrue(pair.reversed().canOffer(after: 1, in: pins.entries))
        XCTAssertFalse(pair.reversed().canOffer(after: 2, in: pins.entries))
        XCTAssertFalse(pair.reversed().canOffer(after: 1, in: []))
        pins.confirm(pair.reversed(), window: DesktopWindow(id: 3, pid: 10, frame: pair.other.offsetBy(dx: 1, dy: 0)))
        XCTAssertFalse(pair.reversed().canOffer(after: 1, in: pins.entries))
        XCTAssertFalse(pair.reversed().available(in: pins.entries, excluding: 1))
        XCTAssertFalse(pair.available(in: pins.entries, excluding: 3))
    }
}

extension WindowEdgeDragTests {
    func testEitherEdgeOffersBothTargetsAndRespectsLocks() throws {
        let screens = WindowScreens(primaryHeight: 1000, frames: [left.usable, right.usable])
        for display in screens.frames {
            for edge in [WindowLayout.left, .right] {
                let pair = try XCTUnwrap(WindowPair(goal: edge.frame(in: display), screens: screens))
                let pointer = CGPoint(x: display.midX, y: screens.flip(display).maxY)
                let choices = WindowSides(pair: pair, pointer: pointer, pins: [], excluding: 7)
                XCTAssertTrue(screens.flip(display).contains(choices.frame))
                let center = CGPoint(x: choices.frame.midX, y: choices.frame.midY)
                let a = CGPoint(x: center.x - 30, y: center.y)
                let b = CGPoint(x: center.x + 30, y: center.y)
                XCTAssertNil(choices.hit(center))
                XCTAssertEqual(choices.hit(a), .left)
                XCTAssertEqual(choices.hit(b), .right)
                let pinned = DesktopWindow(id: 8, pid: 1, frame: pair.goal)
                let locked = WindowSides(pair: pair, pointer: pointer, pins: [WindowPin(window: pinned, pair: pair, target: nil)], excluding: 7)
                XCTAssertNil(locked.hit(edge == .left ? a : b))
                XCTAssertEqual(locked.hit(edge == .left ? b : a), pair.reversed().side)
            }
        }
    }
}

extension WindowEdgeDragTests {
    func testPointerCanCrossASideDockToReachTheChooser() throws {
        let screens = WindowScreens(primaryHeight: 1000, frames: [left.usable])
        let pair = try XCTUnwrap(WindowPair(goal: WindowLayout.left.frame(in: left.usable), screens: screens))
        let point = CGPoint(x: left.frame.minX, y: 300)
        let sides = WindowSides(pair: pair, pointer: CGPoint(x: point.x + 9, y: point.y), physical: left.frame, pins: [], excluding: 7)
        XCTAssertTrue(sides.approach.contains(point))
        XCTAssertTrue(sides.approach.contains(CGPoint(x: left.frame.minX + 35, y: 300)))
        XCTAssertFalse(sides.approach.contains(CGPoint(x: left.frame.minX - 1, y: 300)))
    }
}

extension WindowEdgeDragTests {
    @MainActor func testPickerTouchesFirstWindowAndEveryUsableEdge() throws {
        let screens = WindowScreens(primaryHeight: 1000, frames: [left.usable, right.usable])
        for display in screens.frames {
            for edge in [WindowLayout.left, .right] {
                let pair = try XCTUnwrap(WindowPair(goal: edge.frame(in: display), screens: screens))
                let first = screens.flip(pair.goal)
                let picker = WindowPairPicker.bounds(for: pair.reversed())
                XCTAssertEqual(first.union(picker), screens.flip(display))
                XCTAssertEqual(first.minY, picker.minY)
                XCTAssertEqual(first.maxY, picker.maxY)
                XCTAssertEqual(edge == .left ? first.maxX : picker.maxX, edge == .left ? picker.minX : first.minX)
            }
        }
    }
}

extension WindowEdgeDragTests {
    func testApproachSwitchThroughGapAndLeaveBothTargets() throws {
        let screens = WindowScreens(primaryHeight: 1000, frames: [left.usable, right.usable])
        for display in screens.frames {
            for side in [WindowLayout.left, .right] {
                let pair = try XCTUnwrap(WindowPair(goal: side.frame(in: display), screens: screens))
                let edge = CGPoint(x: side == .left ? display.minX : display.maxX - 1, y: 400)
                let sides = WindowSides(pair: pair, pointer: edge, pins: [], excluding: 1)
                let drag = WindowSideDrag()
                XCTAssertEqual(drag.position(at: edge, in: sides), .approaching)
                let x = sides.frame.midX, y = sides.frame.midY
                XCTAssertEqual(drag.position(at: CGPoint(x: x - 30, y: y), in: sides), .target(.left))
                XCTAssertEqual(drag.position(at: CGPoint(x: x, y: y), in: sides), .between)
                XCTAssertEqual(drag.position(at: CGPoint(x: x + 30, y: y), in: sides), .target(.right))
                XCTAssertEqual(drag.position(at: edge, in: sides), .approaching)
                XCTAssertEqual(drag.position(at: CGPoint(x: x, y: y + 80), in: sides), .approaching)
                let inward = side == .left ? x + 120 : x - 120
                XCTAssertEqual(drag.position(at: CGPoint(x: inward, y: y), in: sides), .away)
            }
        }
    }

    func testLockedSideDoesNotHighlightOrPreventReachingFreeSide() throws {
        let screens = WindowScreens(primaryHeight: 1000, frames: [right.usable])
        let pair = try XCTUnwrap(WindowPair(goal: WindowLayout.left.frame(in: right.usable), screens: screens))
        let occupant = DesktopWindow(id: 2, pid: 20, frame: pair.goal)
        let sides = WindowSides(pair: pair, pointer: CGPoint(x: 0, y: 300), pins: [WindowPin(window: occupant, pair: pair, target: nil)], excluding: 1)
        let drag = WindowSideDrag()
        XCTAssertEqual(drag.position(at: CGPoint(x: sides.frame.midX - 30, y: 300), in: sides), .between)
        XCTAssertEqual(drag.position(at: CGPoint(x: sides.frame.midX + 30, y: 300), in: sides), .target(.right))
    }

    func testLeavingInwardAllowsImmediateReturnDuringSameDrag() {
        var edge = WindowEdge(displays: [right])
        let origin = CGPoint(x: right.frame.minX, y: 500)
        edge.update(at: origin, time: 0)
        XCTAssertNotNil(edge.preview)
        edge.leaveChooser()
        edge.update(at: CGPoint(x: 180, y: 660), time: 1)
        XCTAssertNil(edge.preview)
        XCTAssertNil(edge.drop(at: origin))
        edge.update(at: origin, time: 2)
        XCTAssertEqual(edge.drop(at: origin), WindowLayout.left.frame(in: right.usable))
    }

    func testChooserTracksVerticalMovementOnEitherEdgeWithoutLosingTarget() throws {
        let screens = WindowScreens(primaryHeight: 1000, frames: [right.usable])
        for side in [WindowLayout.left, .right] {
            let pair = try XCTUnwrap(WindowPair(goal: side.frame(in: right.usable), screens: screens))
            let x = side == .left ? right.frame.minX : right.frame.maxX - 1
            var sides = WindowSides(pair: pair, pointer: CGPoint(x: x, y: 400), physical: right.frame, pins: [], excluding: 1)
            let drag = WindowSideDrag()
            let original = sides.frame
            sides.follow(CGPoint(x: x, y: 415))
            XCTAssertEqual(sides.frame, original)
            for y: CGFloat in [100, 820, 340, 650] {
                let edge = CGPoint(x: x, y: y)
                sides.follow(edge)
                XCTAssertEqual(drag.position(at: edge, in: sides), .approaching)
                let target = CGPoint(x: original.midX - 30, y: y)
                XCTAssertEqual(drag.position(at: target, in: sides), .target(.left))
                let down = CGPoint(x: target.x, y: y - 40)
                sides.follow(down)
                XCTAssertEqual(drag.position(at: down, in: sides), .target(.left))
                XCTAssertEqual(sides.frame.minX, original.minX)
            }
            for y: CGFloat in [right.frame.maxY, right.frame.minY + 1] {
                let point = CGPoint(x: x, y: y)
                sides.follow(point)
                XCTAssertTrue(sides.isNearEdge(point))
                XCTAssertTrue(screens.flip(right.usable).contains(sides.frame))
            }
            XCTAssertFalse(sides.isNearEdge(CGPoint(x: side == .left ? x - 1 : x + 1, y: 400)))
        }
    }
}

extension WindowEdgeDragTests {
    @MainActor func testOffscreenChooserFollowsEdgeAndStaysInsideUsableScreen() throws {
        let screens = WindowScreens(primaryHeight: 1000, frames: [right.usable])
        for side in [WindowLayout.left, .right] {
            let pair = try XCTUnwrap(WindowPair(goal: side.frame(in: right.usable), screens: screens))
            let x = side == .left ? right.frame.minX : right.frame.maxX - 1
            let sides = WindowSides(pair: pair, pointer: CGPoint(x: x, y: 200), physical: right.frame, pins: [], excluding: 1)
            let panel = WindowSideChooser(sides, pair: pair)
            let previews = WindowPreviews()
            for y: CGFloat in [700, 150, 460, 920, 40] {
                XCTAssertTrue(panel.track(CGPoint(x: x, y: y), panels: previews))
                XCTAssertEqual(panel.frame, panel.sides.frame)
                XCTAssertTrue(screens.flip(pair.display).contains(panel.frame))
                XCTAssertLessThanOrEqual(abs(panel.frame.midY - y), 50)
                XCTAssertEqual(panel.frame.minX, sides.frame.minX)
            }
            XCTAssertFalse(panel.track(CGPoint(x: right.frame.midX, y: 400), panels: previews))
        }
    }
}
