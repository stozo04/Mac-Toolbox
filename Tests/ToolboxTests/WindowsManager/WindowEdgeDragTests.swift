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
