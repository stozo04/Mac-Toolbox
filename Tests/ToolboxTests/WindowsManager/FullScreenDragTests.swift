import XCTest
@testable import Toolbox

final class FullScreenDragTests: XCTestCase {
    private let source = DesktopWindow(id: 12, pid: 31, frame: CGRect(x: 200, y: 190, width: 656, height: 422))
    private let left = CGRect(x: 0, y: 0, width: 1920, height: 1080)
    private let right = CGRect(x: 1920, y: -47, width: 1920, height: 1080)
    private let pointer = CGPoint(x: 2540, y: 190)
    private let moving = DesktopWindow(id: 12, pid: 31, frame: CGRect(x: 2200, y: 178, width: 656, height: 422))

    func testCrossingOntoFullScreenChromeWithASeparateToolbar() throws {
        let drag = try XCTUnwrap(WindowCrossing(source: source, down: CGPoint(x: 540, y: 202), displays: [left, right]))
        let toolbar = DesktopWindow(id: 2, pid: 8, frame: CGRect(x: 1920, y: -47, width: 1920, height: 158))
        let chrome = DesktopWindow(id: 3, pid: 8, frame: CGRect(x: 1920, y: 75, width: 1920, height: 958))
        let candidate = try XCTUnwrap(drag.candidate(at: pointer, windows: [moving, toolbar, chrome]))
        XCTAssertEqual(candidate.host.id, chrome.id)
        XCTAssertEqual(candidate.display, right)
        XCTAssertEqual(drag.frame(at: pointer), moving.frame)
        XCTAssertEqual(drag.frame(at: CGPoint(x: 2580, y: 195)), moving.frame.offsetBy(dx: 40, dy: 5))
    }

    func testOnlyTheMovingWindowCanStartAView() throws {
        let drag = try XCTUnwrap(WindowCrossing(source: source, down: CGPoint(x: 540, y: 202), displays: [left, right]))
        let host = DesktopWindow(id: 9, pid: 8, frame: right)
        let other = DesktopWindow(id: 99, pid: source.pid, frame: moving.frame)
        let reused = DesktopWindow(id: source.id, pid: 88, frame: moving.frame)
        let resized = DesktopWindow(id: source.id, pid: source.pid, frame: moving.frame.insetBy(dx: 0, dy: 18))
        for wrong in [source, other, reused, resized] {
            XCTAssertNil(drag.candidate(at: pointer, windows: [wrong, host]))
        }
        XCTAssertNil(drag.candidate(at: pointer, windows: [moving]))
        XCTAssertNil(drag.candidate(at: CGPoint(x: 445, y: 215), windows: [moving, host]))
        XCTAssertNil(WindowCrossing(source: source, down: CGPoint(x: 399, y: 333), displays: [left, right]))
        XCTAssertNil(WindowCrossing(source: source, down: CGPoint(x: 399, y: 205), displays: [left]))
    }

    func testDragBackAndNegativeDisplayCoordinates() throws {
        let upper = CGRect(x: -120, y: -900, width: 1600, height: 900)
        let drag = try XCTUnwrap(WindowCrossing(source: source, down: CGPoint(x: 358, y: 205), displays: [left, upper]))
        let point = CGPoint(x: 500, y: -700)
        let above = DesktopWindow(id: source.id, pid: source.pid, frame: drag.frame(at: point))
        let host = DesktopWindow(id: 9, pid: 8, frame: upper)
        XCTAssertEqual(drag.candidate(at: point, windows: [above, host])?.display, upper)
        XCTAssertNil(drag.destination(at: CGPoint(x: 500, y: 0)))
        XCTAssertNil(drag.destination(at: CGPoint(x: 1490, y: -700)))
    }

    func testNoOverlayOverAnUnrelatedFrontWindowOrAHiddenHost() throws {
        let drag = try XCTUnwrap(WindowCrossing(source: source, down: CGPoint(x: 540, y: 202), displays: [left, right]))
        let host = DesktopWindow(id: 9, pid: 8, frame: right)
        let other = DesktopWindow(id: 7, pid: 8, frame: right.insetBy(dx: 420, dy: 150))
        XCTAssertNil(drag.candidate(at: pointer, windows: [moving, other, host]))
        XCTAssertNil(drag.candidate(at: pointer, windows: [moving, other]))
    }

    func testTwoExistingViewsDoNotBlockTheThirdDropOrHideARealObstruction() throws {
        let drag = try XCTUnwrap(WindowCrossing(source: source, down: CGPoint(x: 540, y: 202), displays: [left, right]))
        let host = DesktopWindow(id: 9, pid: 8, frame: right)
        let first = DesktopWindow(id: 7, pid: 8, frame: right.insetBy(dx: 420, dy: 150))
        let second = DesktopWindow(id: 8, pid: 31, frame: right.insetBy(dx: 580, dy: 230))
        let windows = [moving, second, first, host]
        XCTAssertNil(drag.candidate(at: pointer, windows: windows, presented: [first.id]))
        let candidate = try XCTUnwrap(drag.candidate(at: pointer, windows: windows, presented: [first.id, second.id]))
        XCTAssertEqual(candidate.host.id, host.id)
        XCTAssertNil(drag.candidate(at: pointer, windows: [moving, first, second], presented: [first.id, second.id]))
    }

    func testOnlyPartialDropsNeedAnExtraDragAndItPreservesTheGrabPoint() throws {
        let drag = try XCTUnwrap(WindowCrossing(source: source, down: CGPoint(x: 540, y: 202), displays: [left, right]))
        let small = CGPoint(x: 1975, y: 325)
        let corrected = try XCTUnwrap(drag.lastDrag(at: small, on: right))
        XCTAssertEqual(corrected, CGPoint(x: 2260, y: 325))
        XCTAssertEqual(drag.frame(at: corrected), CGRect(x: 1920, y: 313, width: 656, height: 422))
        XCTAssertNil(drag.lastDrag(at: corrected, on: right))
        XCTAssertNil(drag.lastDrag(at: CGPoint(x: 1919, y: 325), on: right))
        XCTAssertNil(drag.lastDrag(at: pointer, on: right))
        XCTAssertNil(drag.clearBoundary(source.frame, on: right))
    }

    func testReverseDropKeepsTheEntireWindowOnTheLeft() throws {
        let drag = try XCTUnwrap(WindowCrossing(source: moving, down: pointer, displays: [left, right]))
        let corrected = try XCTUnwrap(drag.lastDrag(at: CGPoint(x: 1800, y: 325), on: left))
        XCTAssertEqual(corrected, CGPoint(x: 1603, y: 325))
        var rounded = drag.frame(at: corrected)
        rounded.size.width += 1
        XCTAssertEqual(rounded.maxX, right.minX)
        XCTAssertTrue(drag.landed(rounded, on: left))
        XCTAssertFalse(drag.frame(at: corrected).intersects(right))
    }

    func testLeadingEdgeCanPrepareAViewButCannotCommitBeforeThePointerCrosses() throws {
        let drag = try XCTUnwrap(WindowCrossing(source: source, down: CGPoint(x: 540, y: 202), displays: [left, right]))
        let approaching = CGPoint(x: 1780, y: 220)
        let overlap = DesktopWindow(id: source.id, pid: source.pid, frame: drag.frame(at: approaching))
        let host = DesktopWindow(id: 9, pid: 8, frame: right)
        XCTAssertEqual(drag.candidate(at: approaching, windows: [overlap, host])?.display, right)
        XCTAssertNil(drag.candidate(at: approaching, windows: [source, host]))
        XCTAssertNil(drag.destination(at: approaching))
        XCTAssertNil(drag.lastDrag(at: approaching, on: right))
        XCTAssertNil(drag.approaching(at: CGPoint(x: 1200, y: 220)))
    }

    func testShortVerticalDropsAndThirdScreen() throws {
        let above = CGRect(x: 0, y: -800, width: 1200, height: 800)
        let drag = try XCTUnwrap(WindowCrossing(source: source, down: CGPoint(x: 540, y: 202), displays: [left, above]))
        let point = CGPoint(x: 420, y: -100)
        let corrected = try XCTUnwrap(drag.lastDrag(at: point, on: above))
        var rounded = drag.frame(at: corrected)
        rounded.size.height += 1
        XCTAssertEqual(rounded.maxY, 0)
        XCTAssertTrue(drag.landed(rounded, on: above))
        let small = CGRect(x: 1920, y: 0, width: 540, height: 750)
        let third = CGRect(x: 2460, y: 0, width: 700, height: 850)
        let across = try XCTUnwrap(WindowCrossing(source: source, down: CGPoint(x: 540, y: 202), displays: [left, small, third]))
        XCTAssertNil(across.lastDrag(at: CGPoint(x: 1990, y: 300), on: small))
    }

    func testPrepareBeforeLastMovementWithoutCapturingOnFirstDisplay() throws {
        let drag = try XCTUnwrap(WindowCrossing(source: source, down: CGPoint(x: 775, y: 202), displays: [left, right]))
        let before = CGPoint(x: 1773, y: 290)
        let moving = DesktopWindow(id: source.id, pid: source.pid, frame: drag.frame(at: before))
        let host = DesktopWindow(id: 9, pid: 8, frame: right)
        XCTAssertFalse(moving.frame.intersects(right))
        XCTAssertNil(drag.approaching(at: before))
        XCTAssertNil(drag.destination(at: before))
        XCTAssertNil(drag.candidate(at: before, windows: [source, host]))
        XCTAssertEqual(drag.candidate(at: before, windows: [moving, host])?.host.id, host.id)
        let release = CGPoint(x: 1940, y: 305)
        let corrected = try XCTUnwrap(drag.lastDrag(at: release, on: right))
        XCTAssertFalse(drag.landed(drag.frame(at: release), on: right))
        XCTAssertTrue(drag.landed(drag.frame(at: corrected), on: right))
        XCTAssertFalse(drag.landed(source.frame, on: right))
    }

    func testLateShortDropNeedsTheExactUncorrectedReleaseAndCannotMoveTwice() throws {
        let start = DesktopWindow(id: 3, pid: 4, frame: CGRect(x: 2560, y: 210, width: 660, height: 473))
        let drag = try XCTUnwrap(WindowCrossing(source: start, down: CGPoint(x: 2675, y: 223), displays: [left, right]))
        let short = drag.frame(at: CGPoint(x: 1900, y: 365))
        let goal = try XCTUnwrap(drag.lateDrop(.released(short), current: short, on: left))
        XCTAssertTrue(drag.landed(goal, on: left))
        XCTAssertNil(drag.lateDrop(.released(goal), current: short, on: left))
        XCTAssertNil(drag.lateDrop(.released(goal), current: goal, on: left))
        let regrabbed = short.offsetBy(dx: 15, dy: 1)
        XCTAssertNil(drag.lateDrop(.released(short), current: regrabbed, on: left))
        let correcting = WindowLanding.released(goal, previous: short)
        XCTAssertTrue(correcting.shouldReturn(short, on: left))
        XCTAssertTrue(correcting.shouldReturn(goal, on: left))
        XCTAssertFalse(correcting.shouldReturn(regrabbed, on: left))
        XCTAssertNil(drag.lateDrop(correcting, current: short, on: left))
        XCTAssertFalse(WindowLanding.released(short).shouldReturn(regrabbed, on: left))
        XCTAssertFalse(WindowLanding.released(goal).shouldReturn(short, on: left))
        XCTAssertNil(drag.lateDrop(.dragging, current: short, on: left))
        XCTAssertNil(drag.lateDrop(.kept(short), current: short, on: left))
    }

    func testOnePointRoundingKeepsTheSameWindowWithoutAcceptingAResize() throws {
        let drag = try XCTUnwrap(WindowCrossing(source: source, down: CGPoint(x: 540, y: 202), displays: [left, right]))
        let host = DesktopWindow(id: 9, pid: 8, frame: right)
        for extra in [-1.0, 1.0, 2.0] {
            var frame = moving.frame
            frame.size.width += extra
            frame.size.height -= extra
            let rounded = DesktopWindow(id: source.id, pid: source.pid, frame: frame)
            let accepted = abs(extra) <= 1
            XCTAssertEqual(source.matchesSize(frame.size), accepted)
            XCTAssertEqual(WindowLanding.kept(moving.frame).matches(frame), accepted)
            XCTAssertEqual(drag.candidate(at: pointer, windows: [rounded, host]) != nil, accepted)
        }
    }

    func testRoundingCanRevealTheOriginalAppsDesktopFrameOnlyWhileOffScreen() {
        let desktop = CGRect(x: 1754, y: 321, width: 660, height: 473)
        let dropped = CGRect(x: 2520, y: 352, width: 660, height: 473)
        let kept = WindowLanding.kept(dropped, desktop: desktop)
        var rounded = desktop
        rounded.size.width += 1
        XCTAssertTrue(kept.matches(rounded, visible: false))
        XCTAssertTrue(kept.shouldReturn(rounded, on: right, visible: false))
        XCTAssertFalse(kept.matches(rounded, visible: true))
        XCTAssertFalse(kept.shouldReturn(rounded, on: right, visible: true))
        XCTAssertFalse(kept.shouldReturn(rounded.offsetBy(dx: 30, dy: 0), on: right, visible: false))
        rounded.size.width += 20
        XCTAssertFalse(kept.matches(rounded, visible: false))
        XCTAssertTrue(kept.shouldReturn(rounded, on: right, visible: false))
    }

    func testRoundingBackOntoTheFirstDesktopCanOnlyCorrectTheRecordedWindowOnce() throws {
        let dropped = CGRect(x: 1259, y: 352, width: 660, height: 473)
        let desktop = CGRect(x: 1771, y: 331, width: 660, height: 473)
        let kept = WindowLanding.kept(dropped, desktop: desktop)
        var rounded = desktop
        rounded.size.width += 1
        let goal = try XCTUnwrap(kept.roundedDrop(for: rounded, appFrame: rounded))
        XCTAssertTrue(left.contains(goal))
        XCTAssertEqual(goal.maxX, right.minX)
        XCTAssertEqual(goal.size, rounded.size)
        XCTAssertFalse(kept.shouldReturn(rounded, on: left))
        XCTAssertNil(WindowLanding.kept(goal).roundedDrop(for: rounded, appFrame: rounded))
        XCTAssertNil(WindowLanding.released(dropped).roundedDrop(for: rounded, appFrame: rounded))
        XCTAssertNil(kept.roundedDrop(for: desktop, appFrame: desktop))
        let moved = rounded.offsetBy(dx: -1, dy: 0)
        XCTAssertNil(kept.roundedDrop(for: rounded, appFrame: moved))
        XCTAssertNil(kept.roundedDrop(for: rounded, appFrame: nil))
        XCTAssertNil(kept.roundedDrop(for: moved, appFrame: moved))
        XCTAssertFalse(kept.shouldReturn(moved, on: left))
        rounded.size.width += 1
        XCTAssertNil(kept.roundedDrop(for: rounded, appFrame: rounded))
        XCTAssertFalse(kept.shouldReturn(rounded, on: left))
    }

    func testRoundedCorrectionWaitsForTheServerAndRetainsBothReturnFrames() throws {
        let dropped = CGRect(x: 1259, y: 352, width: 660, height: 473)
        let desktop = CGRect(x: 1771, y: 331, width: 660, height: 473)
        let app = CGRect(x: 1771, y: 331, width: 661, height: 473)
        let server = app.offsetBy(dx: -1, dy: 1)
        let kept = WindowLanding.kept(dropped, desktop: desktop)
        let goal = try XCTUnwrap(kept.roundedDrop(for: server, appFrame: app))
        XCTAssertEqual(goal.size, app.size)
        XCTAssertEqual(kept.roundedDrop(for: app.offsetBy(dx: 1, dy: -1), appFrame: app), goal)
        XCTAssertEqual(kept.roundedDrop(for: app, appFrame: desktop), dropped)
        XCTAssertNil(kept.roundedDrop(for: server.offsetBy(dx: -2, dy: 0), appFrame: app))
        let moving = WindowLanding.released(goal, previous: server)
        XCTAssertFalse(moving.confirms(server))
        XCTAssertTrue(moving.shouldReturn(server, on: left))
        XCTAssertFalse(moving.shouldReturn(server.offsetBy(dx: 40, dy: 0), on: left))
        XCTAssertTrue(moving.confirms(goal))
        XCTAssertTrue(moving.shouldReturn(goal, on: left))
        XCTAssertFalse(WindowLanding.kept(goal).shouldReturn(server, on: left))
    }

    func testCorrectionUsesTheAppliedPositionWhenTheAppAndServerEachRoundOnePoint() {
        let previous = CGRect(x: 1785, y: 352, width: 660, height: 473)
        let requested = CGRect(x: 1259, y: 352, width: 660, height: 473)
        let applied = requested.offsetBy(dx: -1, dy: 0)
        let server = applied.offsetBy(dx: -1, dy: 0)
        XCTAssertTrue(WindowScreens.same(requested, applied))
        XCTAssertFalse(WindowScreens.same(requested, server))
        let pending = WindowLanding.released(applied, previous: previous)
        XCTAssertFalse(pending.confirms(previous))
        XCTAssertTrue(pending.shouldReturn(previous, on: left))
        XCTAssertTrue(pending.confirms(server))
        XCTAssertTrue(pending.shouldReturn(server, on: left))
        let moved = server.offsetBy(dx: -1, dy: 0)
        XCTAssertFalse(pending.confirms(moved))
        XCTAssertFalse(pending.shouldReturn(moved, on: left))
    }

    @MainActor func testQuitWaitsForEachOutstandingReturnAndIgnoresSupersededAttempts() async throws {
        let returns = LiveWindowReturns()
        let preparation = QuitPreparation()
        preparation.addCleanup(patience: .seconds(2)) { returns.finishForQuit() }
        var completed = Set<Int>()
        var atQuit: Set<Int>?
        func schedule(_ id: CGWindowID, completing value: Int) {
            returns.perform(id, settle: .milliseconds(10)) { attempt in
                guard attempt != .initial else { return .retry }
                completed.insert(value)
                return .finished
            }
        }
        schedule(12, completing: 0)
        schedule(12, completing: 12)
        schedule(15, completing: 15)
        schedule(17, completing: 17)
        returns.cancel(17)
        let reply = preparation.terminateReply { if $0 { atQuit = completed } }
        XCTAssertEqual(reply, .terminateLater)
        XCTAssertNil(atQuit)
        try await waitUntil("waiting for pending window returns before quit") { atQuit != nil }
        XCTAssertEqual(atQuit, [12, 15])
        XCTAssertNil(returns.finishForQuit())
    }

    @MainActor func testQuitWaitsThroughAMissingFrameAndABusyReturnWithoutRetryingForever() async throws {
        let returns = LiveWindowReturns()
        var attempts: [LiveWindowReturns.Attempt] = []
        returns.perform(9, settle: .zero, retry: .milliseconds(12)) { attempt in
            attempts.append(attempt)
            return .retry
        }
        let preparation = QuitPreparation()
        preparation.addCleanup(patience: .seconds(2)) { returns.finishForQuit() }
        var replied = false
        let reply = preparation.terminateReply { replied = $0 }
        XCTAssertEqual(reply, .terminateLater)
        try await waitUntil("waiting through both return attempts") { replied }
        XCTAssertEqual(attempts, [.initial, .settled, .final])
        XCTAssertNil(returns.finishForQuit())
        returns.perform(10) { _ in .finished }
        XCTAssertNil(returns.finishForQuit())
    }

    @MainActor func testCancelledPreviewDoesNotCreateAVideoLayerBeforeTheFirstFrame() {
        let stream = LiveWindowStream()
        XCTAssertNil(stream.video)
        XCTAssertFalse(stream.ready)
        stream.stop()
        stream.stop()
        XCTAssertNil(stream.video)
        XCTAssertFalse(stream.ready)
    }

    func testScaledLiveViewHasRoomForReturnAndMapsClicksToSource() {
        let screen = CGRect(x: -900, y: -400, width: 900, height: 632)
        let layout = LiveWindowLayout(source: CGSize(width: 2000, height: 1500), display: screen)
        XCTAssertEqual(layout.content, CGSize(width: 800, height: 600))
        XCTAssertEqual(layout.size.height, 632)
        XCTAssertEqual(layout.frame(at: CGPoint(x: -200, y: -100)), CGRect(x: -800, y: -400, width: 800, height: 632))
        XCTAssertEqual(layout.sourcePoint(CGPoint(x: 120, y: 580)), CGPoint(x: 300, y: 50))
        XCTAssertEqual(layout.sourcePoint(CGPoint(x: 400, y: 300)), CGPoint(x: 1000, y: 750))
    }

    func testNormalSizeIsNotUpscaledAndTitleBarStaysInReach() {
        let layout = LiveWindowLayout(source: source.frame.size, display: right)
        XCTAssertEqual(layout.content, source.frame.size)
        let frame = layout.frame(at: CGPoint(x: right.minX - 212, y: right.minY))
        XCTAssertEqual(frame.origin, right.origin)
        XCTAssertEqual(layout.sourcePoint(CGPoint(x: 110, y: 384)), CGPoint(x: 110, y: 38))
    }

    func testCorrectedDropNeverActivatesADifferentSpaceAfterATransientVisibleFrame() {
        let frame = moving.frame
        let kept = WindowLanding.kept(frame)
        for visible in [true, false] {
            XCTAssertTrue(kept.needsBackgroundClicks(at: frame, visible: visible, movedUnderView: true))
            XCTAssertFalse(kept.needsBackgroundClicks(at: frame, visible: visible, movedUnderView: false))
        }
        let desktop = source.frame
        let adjusted = WindowLanding.kept(frame, desktop: desktop)
        XCTAssertTrue(adjusted.needsBackgroundClicks(at: desktop, visible: false, movedUnderView: false))
    }

    func testReturnDuringStartupAfterReleaseAndAfterAnotherMove() {
        let frame = moving.frame
        XCTAssertFalse(WindowLanding.dragging.shouldReturn(frame, on: right))
        let released = WindowLanding.released(frame)
        XCTAssertTrue(released.shouldReturn(frame, on: right))
        XCTAssertFalse(released.shouldReturn(source.frame, on: right))
        XCTAssertFalse(released.shouldReturn(frame.offsetBy(dx: 64, dy: 0), on: right))
        let kept = WindowLanding.kept(frame)
        XCTAssertTrue(kept.shouldReturn(frame, on: right))
        XCTAssertTrue(kept.shouldReturn(frame.offsetBy(dx: 1, dy: -1), on: right))
        let resized = CGRect(origin: frame.origin, size: CGSize(width: 750, height: 500))
        XCTAssertFalse(kept.matches(resized))
        XCTAssertTrue(kept.shouldReturn(resized, on: right))
        XCTAssertFalse(kept.shouldReturn(frame.offsetBy(dx: 42, dy: -12), on: right))
        XCTAssertFalse(kept.shouldReturn(source.frame, on: right))
    }

    @MainActor func testIndependentOptionStartsOffAndRemembersChoice() throws {
        let defaults = try makeScratchDefaults()
        let model = WindowsManagerModel(defaults: defaults)
        XCTAssertFalse(model.dragOverFullScreen)
        model.setDragOverFullScreen(true)
        XCTAssertTrue(model.dragOverFullScreen)
        XCTAssertTrue(defaults.bool(forKey: "windowsManager.dragOverFullScreen"))
        XCTAssertFalse(model.edgeSnapping)
        XCTAssertFalse(model.minimizeFullScreen)
        model.togglePause()
        XCTAssertTrue(model.dragOverFullScreen)
        model.setDragOverFullScreen(false)
        XCTAssertFalse(defaults.bool(forKey: "windowsManager.dragOverFullScreen"))
    }
}
