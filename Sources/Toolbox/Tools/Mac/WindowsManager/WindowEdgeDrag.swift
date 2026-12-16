import AppKit

// Use physical edges for hit testing, visible frames for placement. Both are in AppKit points.
struct WindowEdge {
    struct Display: Equatable {
        let frame, usable: CGRect
        let id: UInt32

        init(frame: CGRect, usable: CGRect, id: UInt32 = 0) {
            self.frame = frame
            self.usable = usable
            self.id = id
        }

        // AppKit measures y upwards. The top and left pixels belong to this screen.
        func contains(_ point: CGPoint) -> Bool {
            point.x >= frame.minX && point.x < frame.maxX &&
                point.y > frame.minY && point.y <= frame.maxY
        }
    }
    private struct Candidate: Equatable {
        let destination: CGRect
        let shared: Bool
    }
    let displays: [Display]
    private var pending: Candidate?
    private var anchor = CGPoint.zero
    private var since: TimeInterval = 0
    private(set) var preview: CGRect?

    init(displays: [Display]) { self.displays = displays }

    static func moved(from start: CGRect, to current: CGRect) -> Bool {
        // Pulling a tiled window away can change its size during the title-bar drag.
        abs(start.minX - current.minX) > 1 || abs(start.maxY - current.maxY) > 1
    }

    private func candidate(at point: CGPoint) -> Candidate? {
        // A join belongs to the display on the right. The outermost edge can report maxX.
        guard let display = displays.first(where: { $0.contains(point) }) ?? displays.first(where: {
            point.x == $0.frame.maxX && point.y > $0.frame.minY && point.y <= $0.frame.maxY
        }) else { return nil }
        let bounds = display.frame
        let layout: WindowLayout
        let across: CGPoint
        let left = point.x - bounds.minX < 12
        let right = bounds.maxX - point.x <= 12
        let top = bounds.maxY - point.y <= 12
        if left || right {
            across = CGPoint(x: left ? bounds.minX - 1 : bounds.maxX, y: point.y)
            layout = left ? .left : .right
        } else if top {
            across = CGPoint(x: point.x, y: bounds.maxY + 1)
            layout = .fill
        } else { return nil }
        let shared = displays.contains { $0 != display && $0.contains(across) }
        return Candidate(destination: layout.frame(in: display.usable), shared: shared)
    }

    // Remaining in the strip while moving is not a pause. Crossing resets the timer.
    mutating func update(at point: CGPoint, time: TimeInterval) {
        let next = candidate(at: point)
        if next != pending || !nearAnchor(point) {
            pending = next
            anchor = point
            since = time
        }
        guard let next, !next.shared || time - since >= 0.35 else {
            preview = nil
            return
        }
        preview = next.destination
    }

    private func nearAnchor(_ point: CGPoint) -> Bool {
        hypot(point.x - anchor.x, point.y - anchor.y) <= 4
    }

    func drop(at point: CGPoint) -> CGRect? {
        guard let preview, let pending, pending == candidate(at: point),
              !pending.shared || nearAnchor(point) else { return nil }
        return preview
    }

    enum Outcome { case placed, restored, unsafe }

    // Only for our own synchronous AppKit windows. A refused snap should preserve the drag.
    static func place(_ goal: CGRect, read: () -> CGRect, write: (CGRect) -> Void) -> Outcome {
        let released = read()
        write(goal)
        if WindowScreens.same(read(), goal) { return .placed }
        write(released)
        return WindowScreens.same(read(), released) ? .restored : .unsafe
    }
}

// AppKit starts this only for a move of one of our own windows. No global input monitor.
@MainActor final class WindowEdgeDrag {
    private weak var window: NSWindow?
    private let original: CGRect
    private unowned let model: WindowsManagerModel
    private let panels: WindowPreviews
    private let event = WindowOperation(.layout)
    private var drag: WindowEdge
    private var timer: Timer?
    private var escape: Any?
    private var moved = false
    private var released: (goal: CGRect, time: TimeInterval)?

    private static func screens() -> [WindowEdge.Display] {
        NSScreen.screens.map {
            .init(frame: $0.frame, usable: $0.visibleFrame,
                  id: ($0.deviceDescription[.init("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0)
        }
    }

    init(window: NSWindow, model: WindowsManagerModel, panels: WindowPreviews) {
        self.window = window
        original = window.frame
        self.model = model
        self.panels = panels
        drag = WindowEdge(displays: Self.screens())
        event.log("Started Toolbox title bar drag")
        escape = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] key in
            if key.keyCode == 53 { self?.cancel() }
            return key
        }
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func tick() {
        guard let window, window.isVisible, window.isKeyWindow, !window.isMiniaturized,
              !window.styleMask.contains(.fullScreen),
              model.edgeSnapping, !model.paused, !model.working,
              !NSEvent.modifierFlags.contains(.option) else { cancel(); return }
        let now = ProcessInfo.processInfo.systemUptime
        if let released {
            // Give AppKit time to finish restoring or tiling before we change the frame.
            guard NSEvent.pressedMouseButtons == 0, now - released.time < 0.6,
                  Self.screens() == drag.displays else { cancel(); return }
            guard now - released.time >= 0.18, !window.inLiveResize else { return }
            let goal = released.goal
            guard fits(goal, window) else { cancel(); return }
            stop()
            if WindowScreens.same(window.frame, goal) {
                event.log("Mac already placed window at edge")
                return
            }
            let result = WindowEdge.place(goal, read: { window.frame }) {
                window.setFrame($0, display: true, animate: false)
            }
            switch result {
            case .placed:
                event.log("Confirmed Toolbox edge placement")
            case .restored:
                event.log("Window declined placement, restored drop frame", .warning)
            case .unsafe:
                model.edgeSnapping = false
                event.log("Could not restore drop frame, disabled edge trial", .critical)
            }
            return
        }
        let point = NSEvent.mouseLocation
        if NSEvent.pressedMouseButtons & 1 == 0 {
            guard let goal = drag.drop(at: point), fits(goal, window) else { cancel(); return }
            released = (goal, now)
            return
        }
        if !moved {
            guard WindowEdge.moved(from: original, to: window.frame) else { return }
            moved = true
        }
        let old = drag.preview
        drag.update(at: point, time: now)
        guard old != drag.preview else { return }
        if let goal = drag.preview, fits(goal, window) {
            panels.showDestination(goal)
        } else { panels.hideDestination() }
    }

    private func fits(_ goal: CGRect, _ window: NSWindow) -> Bool {
        let content = window.contentRect(forFrameRect: goal)
        return goal.width >= window.minSize.width && goal.height >= window.minSize.height &&
            content.width >= window.contentMinSize.width && content.height >= window.contentMinSize.height
    }

    func cancel() {
        guard timer != nil else { return }
        stop()
        event.log("Cancelled Toolbox edge placement")
    }

    private func stop() {
        timer?.invalidate()
        timer = nil
        if let escape { NSEvent.removeMonitor(escape) }
        escape = nil
        panels.hideDestination()
    }
}
