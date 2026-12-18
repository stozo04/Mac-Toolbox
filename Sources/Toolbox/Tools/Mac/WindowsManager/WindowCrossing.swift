import AppKit

/// Own the return trip from release, including the short interval when capture or
/// Window Server is still settling. Never undo a later move made outside the panel.
enum WindowLanding {
    case dragging, released(CGRect, previous: CGRect? = nil), kept(CGRect, desktop: CGRect? = nil)

    // A native drag can land anywhere inside the destination. For a correction
    // wait for Window Server to show the specific move before retiring the old frame.
    func confirms(_ frame: CGRect) -> Bool {
        guard case .released(let goal, .some) = self else { return true }
        return WindowScreens.same(goal, frame)
    }

    func matches(_ frame: CGRect, visible: Bool = true) -> Bool {
        guard case .kept(let expected, let desktop) = self else { return true }
        if WindowScreens.same(expected, frame) { return true }
        // A one-point adjustment can make Window Server switch to the app's
        // own desktop frame. Never accept that alternate for a visible window.
        guard !visible, let desktop else { return false }
        return WindowScreens.same(desktop, frame)
    }

    // When most of that desktop frame is on the first display, rounding can
    // actually bring the original back into view there. Only handle a size
    // adjustment at the recorded origin, never a subsequent window move.
    func roundedDrop(for frame: CGRect, appFrame: CGRect?) -> CGRect? {
        // Compare two consecutive app readings for a real move. Across APIs,
        // allow the same one-point disagreement as on the original drop.
        guard case .kept(let dropped, let desktop?) = self, let appFrame,
              appFrame.origin == desktop.origin, appFrame.size != desktop.size || frame.size != desktop.size,
              WindowScreens.same(appFrame, desktop), WindowScreens.same(frame, appFrame),
              !WindowScreens.same(frame, dropped) else { return nil }
        return CGRect(origin: dropped.origin, size: appFrame.size)
    }

    // A brief on-screen snapshot after an Accessibility move must never
    // cause the next click to activate a window on a different Space.
    func needsBackgroundClicks(at frame: CGRect, visible: Bool, movedUnderView: Bool) -> Bool {
        movedUnderView || (!visible && !matches(frame))
    }

    func shouldReturn(_ frame: CGRect, on display: CGRect, visible: Bool = true) -> Bool {
        func sameOrigin(_ expected: CGRect) -> Bool {
            abs(expected.minX - frame.minX) <= 1 && abs(expected.minY - frame.minY) <= 1
        }
        switch self {
        case .dragging: return false
        case .released(let expected, let previous):
            if let previous, WindowScreens.same(frame, previous) { return true }
            return frame.intersects(display) && sameOrigin(expected)
        case .kept(let expected, let desktop):
            if !visible, let desktop, sameOrigin(desktop) { return true }
            return frame.intersects(display) && sameOrigin(expected)
        }
    }
}

/// Window Server, Accessibility and the input points here all use the primary display's top left.
struct WindowCrossing {
    struct Candidate {
        let display: CGRect
        let host: DesktopWindow
    }

    let source: DesktopWindow
    let origin: CGRect
    let displays: [CGRect]
    private let down: CGPoint

    init?(source: DesktopWindow, down: CGPoint, displays: [CGRect]) {
        guard displays.count > 1, source.frame.width >= 180, source.frame.height >= 64,
              let origin = displays.first(where: { $0.contains(down) }),
              source.frame.contains(down), down.y - source.frame.minY < 90 else { return nil }
        self.source = source
        self.origin = origin
        self.displays = displays
        self.down = down
    }

    func destination(at point: CGPoint) -> CGRect? {
        displays.first { $0 != origin && $0.contains(point) }
    }

    // The leading edge of a window usually crosses before the pointer. Use that
    // time to check the host and get a first frame, even on a quick release.
    func approaching(at point: CGPoint) -> CGRect? {
        if let destination = destination(at: point) { return destination }
        guard origin.contains(point) else { return nil }
        let projected = frame(at: point)
        return displays.first { $0 != origin && $0.intersects(projected) }
    }

    /// Check the next display in the direction of travel before the last drag
    /// event. Capture still waits for the actual leading edge to cross.
    func preparing(at point: CGPoint) -> CGRect? {
        if let display = approaching(at: point) { return display }
        guard origin.contains(point) else { return nil }
        let ahead = frame(at: point).offsetBy(
            dx: min(origin.width / 3, max(-origin.width / 3, point.x - down.x)),
            dy: min(origin.height / 3, max(-origin.height / 3, point.y - down.y)))
        return displays.first { $0 != origin && $0.intersects(ahead) }
    }

    func landed(_ frame: CGRect, on display: CGRect) -> Bool {
        frame.intersects(display) && !displays.contains { $0 != display && $0.intersects(frame) }
    }

    func frame(at point: CGPoint) -> CGRect {
        source.frame.offsetBy(dx: point.x - down.x, dy: point.y - down.y)
    }

    /// The window must clear the old display, even if the title bar was grabbed
    /// at the far end. Keep the original size when the live view scales down.
    func clearBoundary(_ frame: CGRect, on display: CGRect) -> CGRect? {
        guard display != origin, frame.intersects(origin), frame.intersects(display) else { return nil }
        var goal = frame
        // A window can grow by a point while rounding on the new display.
        // Leave that clearance on a trailing edge when there is room.
        if display.minX >= origin.maxX { goal.origin.x = display.minX }
        else if display.maxX <= origin.minX { goal.origin.x = display.maxX - goal.width - (display.width > goal.width ? 1 : 0) }
        else if display.minY >= origin.maxY { goal.origin.y = display.minY }
        else if display.maxY <= origin.minY { goal.origin.y = display.maxY - goal.height - (display.height > goal.height ? 1 : 0) }
        guard !displays.contains(where: { $0 != display && goal.intersects($0) }) else { return nil }
        return goal
    }

    func lastDrag(at cursor: CGPoint, on display: CGRect) -> CGPoint? {
        let dropped = frame(at: cursor)
        guard display.contains(cursor), let goal = clearBoundary(dropped, on: display) else { return nil }
        let adjusted = CGPoint(x: cursor.x + goal.minX - dropped.minX, y: cursor.y + goal.minY - dropped.minY)
        return display.contains(adjusted) ? adjusted : nil
    }

    /// The mouse can be up before the host confirms Full Screen. The tap
    /// records a fully corrected release when it fires, so a stale frame
    /// after a native correction can never trigger a second move here.
    func lateDrop(_ landing: WindowLanding, current: CGRect, on display: CGRect) -> CGRect? {
        guard case .released(let expected, nil) = landing, !landed(expected, on: display),
              WindowScreens.same(current, expected), source.matchesSize(current.size) else { return nil }
        return clearBoundary(current, on: display)
    }

    func candidate(at point: CGPoint, windows: [DesktopWindow], presented: Set<CGWindowID> = []) -> Candidate? {
        // A tab, file, resize grip or text selection can cross the same boundary.
        // Require the exact window to move with the pointer before looking at the destination.
        guard let display = preparing(at: point),
              let moved = windows.first(where: { $0.id == source.id }), moved.pid == source.pid,
              source.matchesSize(moved.frame.size), WindowEdge.moved(from: source.frame, to: moved.frame),
              moved.frame.insetBy(dx: -8, dy: -8).contains(point),
              point.y - moved.frame.minY < 98 else { return nil }
        let center = CGPoint(x: display.midX, y: display.midY)
        // Chrome's full-screen toolbar is a separate window. Check the content window at
        // the center and verify AXFullScreen separately. A normally maximized app must not qualify.
        // Window Server also lists the originals of earlier live views in front of the host.
        guard let host = windows.first(where: { $0.id != source.id && !presented.contains($0.id) && $0.frame.contains(center) }),
              host.covers(display) else { return nil }
        return Candidate(display: display, host: host)
    }
}

/// The live content may need scaling on a smaller display. The strip above it is
/// always in points and does not belong to the source window's coordinate system.
struct LiveWindowLayout {
    static let header: CGFloat = 32
    let source: CGSize
    let display: CGRect
    let content: CGSize
    var size: CGSize { CGSize(width: content.width, height: content.height + Self.header) }

    init(source: CGSize, display: CGRect) {
        self.source = source
        self.display = display
        let scale = min(1, display.width / source.width, (display.height - Self.header) / source.height)
        content = CGSize(width: floor(source.width * scale), height: floor(source.height * scale))
    }

    func frame(at origin: CGPoint) -> CGRect {
        let top = CGPoint(x: origin.x, y: origin.y - Self.header)
        return WindowScreens.fit(CGRect(origin: top, size: size), in: display)
    }

    func sourcePoint(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x * source.width / content.width, y: (content.height - point.y) * source.height / content.height)
    }
}

extension DesktopWindow {
    // Accessibility and Window Server can round an edge differently by one point.
    func matchesSize(_ size: CGSize) -> Bool {
        abs(frame.width - size.width) <= 1 && abs(frame.height - size.height) <= 1
    }

    func covers(_ display: CGRect) -> Bool {
        abs(frame.minX - display.minX) <= 1 && abs(frame.maxX - display.maxX) <= 1 &&
            frame.contains(CGPoint(x: display.midX, y: display.midY))
    }

    @MainActor var localWindow: NSWindow? {
        guard pid == ProcessInfo.processInfo.processIdentifier,
              let window = NSApp.window(withWindowNumber: Int(id)), window.isToolboxWorkspace else { return nil }
        return window
    }

    var application: WindowOwner? {
        NSRunningApplication(processIdentifier: pid).flatMap(WindowOwner.init(running:))
    }

    /// Resolve the destination without changing focus, raising a window or leaving Full Screen.
    func isFullScreen() async -> Bool {
        if pid == ProcessInfo.processInfo.processIdentifier {
            return await MainActor.run { localWindow?.styleMask.contains(.fullScreen) == true }
        }
        guard let owner = application, AccessibilityAccess.canControl(owner.bundle) else { return false }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        guard let windows = try? WindowTarget.read(app, kAXWindowsAttribute) as? [AXUIElement] else { return false }
        for element in windows {
            AXUIElementSetMessagingTimeout(element, 0.25)
            guard (try? WindowTarget.read(element, "AXFullScreen")) as? Bool == true,
                  let frame = try? WindowTarget(owner: owner, element: element).frame() else { continue }
            if matches(owner, frame) { return true }
        }
        return false
    }
}
