import AppKit

// Observe mouse events only while the user has enabled a drag option. A click or
// selection drag inside an app does not count unless the window itself moves.
@MainActor final class ExternalEdgeDrag {
    private let start: DesktopWindow
    private let wasPinned: Bool
    private let screens = WindowScreens.current()
    private let panels: WindowPreviews
    private var drag = WindowEdge(displays: WindowEdgeDrag.screens())
    private var timer: Timer?
    private var cancelled = false
    private let snapping: Bool
    private var crossing: FullScreenDrag?

    init?(panels: WindowPreviews, down: CGPoint?, snapping: Bool, liveViews: FullScreenViews?) {
        let point = NSEvent.mouseLocation
        let location = down ?? CGPoint(x: point.x, y: screens.primaryHeight - point.y)
        let visible = DesktopWindow.visible()
        guard let window = visible.first(where: { $0.frame.contains(location) }),
              window.pid != ProcessInfo.processInfo.processIdentifier,
              location.y - window.frame.minY < 90,
              let app = NSRunningApplication(processIdentifier: window.pid),
              let owner = WindowOwner(running: app), AccessibilityAccess.canControl(owner.bundle) else { return nil }
        wasPinned = snapping && WindowPinMonitor.shared.current(visible).contains { $0.window.id == window.id }
        start = window
        self.panels = panels
        self.snapping = snapping
        crossing = liveViews?.begin(window, at: location)
    }

    func begin() {
        guard !cancelled else { return }
        if timer != nil {
            if shown != nil {
                update()
            } else if let crossing, !NSEvent.modifierFlags.contains(.option) {
                let point = NSEvent.mouseLocation
                crossing.prepareIfNeeded(at: CGPoint(x: point.x, y: screens.primaryHeight - point.y))
            }
            return
        }
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
        update()
    }

    func cancel() {
        cancelled = true
        crossing?.cancel()
        crossing = nil
        timer?.invalidate()
        timer = nil
        panels.hideDestination()
    }

    private func update() {
        guard NSEvent.pressedMouseButtons & 1 != 0 else {
            timer?.invalidate()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                if self?.timer != nil { self?.cancel() }
            }
            return
        }
        guard !NSEvent.modifierFlags.contains(.option), screens == .current() else { cancel(); return }
        let point = NSEvent.mouseLocation
        if crossing?.update(at: CGPoint(x: point.x, y: screens.primaryHeight - point.y)) == true {
            if shown != nil { panels.hideDestination(); shown = nil }
            drag.leaveChooser()
            return
        }
        guard snapping else { return }
        if shown != nil, panels.trackChooser(at: NSEvent.mouseLocation, drag: &drag) { return }
        shown = nil
        let previous = drag.preview
        drag.update(at: NSEvent.mouseLocation, time: ProcessInfo.processInfo.systemUptime)
        guard let goal = drag.preview, let pair = WindowPair(goal: screens.flip(goal), screens: screens) else {
            if previous != nil { panels.hideDestination() }
            return
        }
        let windows = DesktopWindow.visible()
        guard let window = windows.first(where: { $0.id == start.id }),
              window.pid == NSWorkspace.shared.frontmostApplication?.processIdentifier,
              WindowEdge.moved(from: screens.flip(start.frame), to: screens.flip(window.frame)),
              window.frame.size == start.frame.size || wasPinned else {
            panels.hideDestination()
            return
        }
        panels.preview(pair, pins: WindowPinMonitor.shared.current(windows), excluding: start.id)
        shown = pair
    }

    private var shown: WindowPair?
    func finish(model: WindowsManagerModel, release: CGPoint?) {
        timer?.invalidate()
        timer = nil
        let point = NSEvent.mouseLocation
        let location = release ?? CGPoint(x: point.x, y: screens.primaryHeight - point.y)
        if !cancelled, !NSEvent.modifierFlags.contains(.option), screens == .current(),
           crossing?.finish(at: location, hasSnap: shown != nil) == true {
            crossing = nil
            panels.hideDestination()
            return
        }
        guard !cancelled, !NSEvent.modifierFlags.contains(.option), let shown,
              screens == .current(),
              start.pid == NSWorkspace.shared.frontmostApplication?.processIdentifier else { cancel(); return }
        let direct = panels.chooser?.sides.hit(point) != nil
        let released = ProcessInfo.processInfo.systemUptime
        panels.chooseSide(shown, at: point) { [weak self, weak model] choice in
            // A direct drop ends inside the screen, away from macOS’s tiling edge.
            let delay = direct ? 0 : max(0, released + 0.18 - ProcessInfo.processInfo.systemUptime)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                guard let self, !self.cancelled, NSEvent.pressedMouseButtons == 0,
                      self.start.pid == NSWorkspace.shared.frontmostApplication?.processIdentifier else { return }
                model?.snap(WindowSnap(pair: choice, draggedID: self.start.id, choice: nil))
            }
        }
    }
}
