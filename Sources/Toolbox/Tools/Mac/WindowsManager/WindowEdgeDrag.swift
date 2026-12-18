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

    // A fresh edge entry can reopen the chooser during the same drag.
    mutating func leaveChooser() {
        pending = nil
        preview = nil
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
    private var crossing: FullScreenDrag?
    private var released: (goal: CGRect, time: TimeInterval, point: CGPoint)?

    static func screens() -> [WindowEdge.Display] {
        NSScreen.screens.map {
            .init(frame: $0.frame, usable: $0.visibleFrame,
                  id: ($0.deviceDescription[.init("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0)
        }
    }

    init(window: NSWindow, model: WindowsManagerModel, panels: WindowPreviews, liveViews: FullScreenViews? = nil) {
        self.window = window
        original = window.frame
        self.model = model
        self.panels = panels
        drag = WindowEdge(displays: Self.screens())
        if let liveViews {
            let screens = WindowScreens.current()
            let start = DesktopWindow(id: CGWindowID(window.windowNumber), pid: ProcessInfo.processInfo.processIdentifier, frame: screens.flip(original))
            let point = NSEvent.mouseLocation
            crossing = liveViews.begin(start, at: CGPoint(x: point.x, y: screens.primaryHeight - point.y))
        }
        event.log("Started Toolbox title bar drag")
        escape = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] key in
            if key.keyCode == 53 { self?.cancel() }
            return key
        }
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func tick() {
        guard let window, window.isVisible, window.isKeyWindow, !window.isMiniaturized,
              !window.styleMask.contains(.fullScreen),
              model.edgeSnapping || model.dragOverFullScreen, !model.paused, !model.working,
              !NSEvent.modifierFlags.contains(.option) else { cancel(); return }
        let now = ProcessInfo.processInfo.systemUptime
        if let released {
            // Give AppKit time to finish restoring or tiling before we change the frame.
            guard NSEvent.pressedMouseButtons == 0, now - released.time < 0.6,
                  Self.screens() == drag.displays else { cancel(); return }
            let direct = panels.chooser?.sides.hit(released.point) != nil
            guard direct || now - released.time >= 0.18, !window.inLiveResize else { return }
            let goal = released.goal
            let screens = WindowScreens.current()
            if let pair = WindowPair(goal: screens.flip(goal), screens: screens) {
                stop(keepChooser: true)
                panels.chooseSide(pair, at: released.point) { [weak self, weak window] choice in
                    guard let self, let window, window.isVisible, choice.screens == .current(),
                          self.model.edgeSnapping, !self.model.paused, !self.model.working else { return }
                    self.place(choice.screens.flip(choice.goal), window: window, selected: choice)
                }
            } else {
                stop()
                place(goal, window: window)
            }
            return
        }
        let point = NSEvent.mouseLocation
        let location = CGPoint(x: point.x, y: (NSScreen.screens.first?.frame.height ?? 0) - point.y)
        if NSEvent.pressedMouseButtons & 1 == 0 {
            if crossing?.finish(at: location, hasSnap: drag.preview != nil) == true {
                crossing = nil
                stop()
                return
            }
            guard model.edgeSnapping else { cancel(); return }
            guard let goal = panels.chooser != nil ? drag.preview : drag.drop(at: point), panels.chooser != nil || fits(goal, window) else { cancel(); return }
            released = (goal, now, point)
            return
        }
        if !moved {
            guard WindowEdge.moved(from: original, to: window.frame) else { return }
            moved = true
        }
        if crossing?.update(at: location) == true {
            if drag.preview != nil { panels.hideDestination(); drag.leaveChooser() }
            return
        }
        guard model.edgeSnapping else { return }
        if panels.trackChooser(at: point, drag: &drag) { return }
        let old = drag.preview
        drag.update(at: point, time: now)
        guard old != drag.preview else { return }
        if let goal = drag.preview {
            let screens = WindowScreens.current()
            if let pair = WindowPair(goal: screens.flip(goal), screens: screens) {
                panels.preview(pair, pins: WindowPinMonitor.shared.current(), excluding: CGWindowID(window.windowNumber))
            } else if fits(goal, window) { panels.showDestination(goal) }
        } else { panels.hideDestination() }
    }

    private func place(_ requested: CGRect, window: NSWindow, selected: WindowPair? = nil) {
        let screens = WindowScreens.current()
        let id = CGWindowID(window.windowNumber)
        var pair = selected ?? WindowPair(goal: screens.flip(requested), screens: screens)
        if let original = pair {
            let pins = WindowPinMonitor.shared.current()
            guard original.available(in: pins, excluding: id) else { return }
            let content = window.contentRect(forFrameRect: requested)
            let minimum = max(window.minSize.width, window.contentMinSize.width + requested.width - content.width)
            if minimum > requested.width {
                guard original.reversed().available(in: pins, excluding: id),
                      let wider = original.fitting(width: minimum), wider.other.width >= WindowGalleryLayout.minimumWidth else {
                    panels.show(.message(WindowActionFailure.noRoom.userMessage))
                    return
                }
                pair = wider
            }
        }
        let goal = pair.map { screens.flip($0.goal) } ?? requested
        guard fits(goal, window) else { return }
        if WindowScreens.same(window.frame, goal) {
            event.log("Mac already placed window at edge")
            return
        }
        let result = WindowEdge.place(goal, read: { window.frame }) {
            window.setFrame($0, display: true, animate: false)
        }
        switch result {
        case .placed:
            if let pair { confirm(pair, id: id) }
            event.log("Confirmed Toolbox edge placement")
        case .restored:
            event.log("Window declined placement, restored drop frame", .warning)
        case .unsafe:
            model.suspendEdgeSnapping()
            event.log("Could not restore drop frame, suspended edge snapping for this session", .critical, cause: WindowActionFailure.unsafe)
        }
    }

    private func confirm(_ pair: WindowPair, id: CGWindowID) {
        guard let actual = DesktopWindow.visible().first(where: { $0.id == id }) else { return }
        WindowPinMonitor.shared.record(pair, window: actual)
        model.offer(pair.reversed(), after: id)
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

    private func stop(keepChooser: Bool = false) {
        crossing?.cancel()
        crossing = nil
        timer?.invalidate()
        timer = nil
        if let escape { NSEvent.removeMonitor(escape) }
        escape = nil
        if !keepChooser { panels.hideDestination() }
    }
}
