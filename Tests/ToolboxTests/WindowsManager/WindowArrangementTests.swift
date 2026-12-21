import XCTest
@testable import Toolbox

final class WindowArrangementTests: XCTestCase {
    func testUndoDiscardsClosedTarget() {
        var state = WindowArrangements<Int>()
        state.confirm(1, original: original, actual: desktop, screens: screens)
        state.failedUndo(.changed)
        XCTAssertNil(state.undo)
    }
    let desktop = CGRect(x: 0, y: 30, width: 1600, height: 970)
    let original = CGRect(x: 300, y: 75, width: 900, height: 640)
    var screens: WindowScreens { WindowScreens(primaryHeight: 1000, frames: [desktop]) }

    func testRepeatAndRestore() throws {
        var state = WindowArrangements<Int>()
        state.confirm(1, original: original, actual: desktop, screens: screens)
        XCTAssertNil(try state.destination(for: 1, command: .fill, frame: desktop, screens: screens))
        XCTAssertEqual(try state.destination(for: 1, command: .restore, frame: desktop, screens: screens), original)
        state.discard(1)
        XCTAssertNil(state.undo)
    }
    func testUnrelatedRestoreDoesNotConsumeUndo() throws {
        var state = WindowArrangements<Int>()
        for id in [1, 2] { state.confirm(id, original: original, actual: desktop, screens: screens) }
        state.discard(1)
        XCTAssertEqual(state.undo, 2)
        XCTAssertThrowsError(try state.destination(for: 2, command: .restore, frame: original, screens: screens))
        XCTAssertNil(state.undo)
    }
    func testInterruptedWindowIsBlocked() {
        var state = WindowArrangements<Int>()
        state.stop(1, before: original)
        XCTAssertThrowsError(try state.destination(for: 1, command: .fill, frame: original, screens: screens))
        XCTAssertNoThrow(try state.destination(for: 2, command: .fill, frame: original, screens: screens))
    }
    func testTopLeftToTopHalfLeavesLimitedWindowReadyForAnotherLayout() throws {
        let topLeft = CGRect(x: 0, y: 30, width: 960, height: 524)
        let topHalf = CGRect(x: 0, y: 30, width: 1920, height: 524)
        var frame = topLeft
        var writes = 0
        let placement = WindowPlacement(read: { frame }, validate: { _ in }, write: { change in
            writes += 1
            if case .size(let size) = change {
                frame.size = CGSize(width: min(size.width, 1400), height: size.height)
            }
        })
        XCTAssertThrowsError(try placement.apply(from: topLeft, to: topHalf)) {
            XCTAssertEqual(($0 as? WindowPlacement.PartialResize)?.frame, frame)
        }
        XCTAssertEqual(frame.width, 1400)
        XCTAssertEqual(writes, 1)
        XCTAssertEqual(try placement.apply(from: frame, to: topLeft), topLeft)
    }

    func testUnchangedSizeKeepsTheOriginalFrame() {
        let start = CGRect(x: 0, y: 30, width: 1400, height: 524)
        var writes = 0
        var refusals: [[CGRect]] = []
        let goal = CGRect(x: 0, y: 30, width: 1920, height: 524)
        let action = WindowPlacement(read: { start }, validate: { _ in }, write: { _ in writes += 1 },
                                     refused: { refusals.append([$0, $1]) })
        XCTAssertThrowsError(try action.apply(from: start, to: goal)) {
            XCTAssertEqual($0 as? WindowActionFailure, .refused)
        }
        XCTAssertEqual(writes, 1)
        XCTAssertEqual(refusals, [[goal, start]])
    }

    func testFinalMismatchReportsTheRequestedAndMeasuredFrames() {
        let start = CGRect(x: 0, y: 30, width: 900, height: 524)
        let goal = CGRect(x: 0, y: 30, width: 960, height: 524)
        var reads = 0
        var refusals: [[CGRect]] = []
        let action = WindowPlacement(read: {
            reads += 1
            return reads == 2 || reads == 3 ? goal : start
        }, validate: { _ in }, write: { _ in }, refused: { refusals.append([$0, $1]) })
        XCTAssertThrowsError(try action.apply(from: start, to: goal)) {
            XCTAssertEqual($0 as? WindowActionFailure, .refused)
        }
        XCTAssertEqual(refusals.first, [goal, start])
    }

    func testUnsettledResizeDoesNotEnableUndo() {
        let start = CGRect(origin: desktop.origin, size: original.size)
        var frame = start
        var writes = 0
        let action = WindowPlacement(read: { frame }, validate: { _ in
            if writes > 0 { frame.size.width += 20 }
        }, write: { _ in
            writes += 1
            frame.size.width = 1400
        })
        XCTAssertThrowsError(try action.apply(from: start, to: desktop)) {
            XCTAssertEqual($0 as? WindowActionFailure, .unsafe)
        }
        XCTAssertEqual(writes, 1)
    }

    func testMovementDuringResizeStillStopsTheWindow() {
        let start = CGRect(origin: desktop.origin, size: original.size)
        var frame = start
        var writes = 0
        let action = WindowPlacement(read: { frame }, validate: { _ in }, write: { _ in
            writes += 1
            frame.size.width = 1400
            frame.origin.x += 12
        })
        XCTAssertThrowsError(try action.apply(from: start, to: desktop)) {
            XCTAssertEqual($0 as? WindowActionFailure, .unsafe)
        }
        XCTAssertEqual(writes, 1)
    }

    func testRecoveryAfterOneWrite() {
        var current = original
        let action = WindowPlacement(read: { current }, validate: { _ in }, write: { change in
            if case .position(let point) = change { current.origin = point }
        })
        XCTAssertThrowsError(try action.apply(from: original, to: desktop, simulateFailure: true)) {
            XCTAssertEqual($0 as? WindowActionFailure, .refused)
        }
        XCTAssertEqual(current, original)
    }
    func testNoSecondWriteAfterTimeout() {
        var count = 0
        let action = WindowPlacement(read: { self.original }, validate: { _ in }, write: { _ in
            count += 1
            throw WindowActionFailure.busy
        })
        XCTAssertThrowsError(try action.apply(from: original, to: desktop)) {
            XCTAssertEqual($0 as? WindowActionFailure, .unsafe)
        }
        XCTAssertEqual(count, 1)
    }

    func testLateReadbackDoesNotCauseAnotherWrite() throws {
        let start = CGRect(origin: desktop.origin, size: original.size)
        var reads = 0
        var writes = 0
        let action = WindowPlacement(read: {
            reads += 1
            return reads < 4 ? start : self.desktop
        }, validate: { _ in }, write: { _ in writes += 1 })
        XCTAssertEqual(try action.apply(from: start, to: desktop), desktop)
        XCTAssertEqual(writes, 1)
    }

    func testIntermediateSizeIsObservedWithoutOverwritingIt() throws {
        let start = CGRect(origin: desktop.origin, size: original.size)
        var reads = 0
        var writes = 0
        let action = WindowPlacement(read: {
            reads += 1
            if reads == 1 { return start }
            if reads == 2 { return CGRect(x: 0, y: 30, width: 1200, height: 900) }
            return self.desktop
        }, validate: { _ in }, write: { _ in writes += 1 })
        XCTAssertEqual(try action.apply(from: start, to: desktop), desktop)
        XCTAssertEqual(writes, 1)
    }
    func testUserMovementDuringPlacementStopsBeforeSecondWrite() {
        var current = original
        var writes = 0
        let action = WindowPlacement(read: { current }, validate: { _ in }, write: { _ in
            writes += 1
            current.origin.x = 42
        })
        XCTAssertThrowsError(try action.apply(from: original, to: desktop))
        XCTAssertEqual(writes, 1)
    }

    func testReturningToControlsAfterFinalRestoreWriteStillConfirmsFrame() throws {
        var frame = desktop
        var focused = true
        var writes = 0
        let placement = WindowPlacement(read: { frame }, validate: { check in
            if check == .beforeWrite && !focused { throw WindowActionFailure.changed }
        }, write: { change in
            writes += 1
            switch change {
            case .size(let size): frame.size = size
            case .position(let point):
                frame.origin = point
                focused = false
            }
        })
        XCTAssertEqual(try placement.apply(from: desktop, to: original), original)
        XCTAssertEqual(writes, 2)
    }

    func testFocusLossBeforeFinalWritePreventsFurtherMoves() {
        var frame = desktop
        var writes = 0
        let placement = WindowPlacement(read: { frame }, validate: { check in
            if check == .beforeWrite && writes > 0 { throw WindowActionFailure.changed }
        }, write: { change in
            writes += 1
            if case .size(let size) = change { frame.size = size }
        })
        XCTAssertThrowsError(try placement.apply(from: desktop, to: original)) {
            XCTAssertEqual($0 as? WindowActionFailure, .unsafe)
        }
        XCTAssertEqual(writes, 1)
    }

    func testReadbackStillRequiresValidTarget() {
        var frame = CGRect(origin: original.origin, size: desktop.size)
        var permitted = true
        var writes = 0
        let placement = WindowPlacement(read: { frame }, validate: { check in
            if check == .readback { permitted = false }
            if !permitted { throw WindowActionFailure.permission }
        }, write: { change in
            writes += 1
            if case .size(let size) = change { frame.size = size }
        })
        XCTAssertThrowsError(try placement.apply(from: frame, to: original)) {
            XCTAssertEqual($0 as? WindowActionFailure, .unsafe)
        }
        XCTAssertEqual(writes, 1)
    }

    func testRestoreLetsShrinkSettleBeforeMoving() throws {
        var frame = desktop
        var resized = Date.distantPast
        let placement = WindowPlacement(read: { frame }, validate: { _ in }, write: { step in
            switch step {
            case .size(let size):
                frame.size = size
                resized = Date()
            case .position(let point):
                XCTAssertGreaterThanOrEqual(Date().timeIntervalSince(resized), 0.22)
                frame.origin = point
            }
        })
        XCTAssertEqual(try placement.apply(from: desktop, to: original), original)
    }
}
