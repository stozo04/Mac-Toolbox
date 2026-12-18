import AppKit

/// A view can outlive the mouse gesture. A pending capture belongs to just one gesture
/// and must never finish on another display after a cancellation or a second drag.
@MainActor final class FullScreenViews {
    let returns = LiveWindowReturns()
    private var windows: [CGWindowID: LiveWindow] = [:]
    private var pending: FullScreenDrag?
    private var timer: Timer?

    func cancelPending() {
        pending?.cancel()
        pending = nil
    }

    func begin(_ source: DesktopWindow, at down: CGPoint) -> FullScreenDrag? {
        cancelPending()
        let screens = WindowScreens.current()
        let displays = NSScreen.screens.map { screens.flip($0.frame) }
        guard windows[source.id] == nil,
              let crossing = WindowCrossing(source: source, down: down, displays: displays) else { return nil }
        returns.cancel(source.id)
        let drag = FullScreenDrag(crossing: crossing, down: down, views: self)
        pending = drag
        return drag
    }

    func keep(_ window: LiveWindow, for drag: FullScreenDrag) {
        let id = window.sourceID
        guard pending === drag, windows[id] == nil else { window.stop(); return }
        pending = nil
        windows[id] = window
        window.onReturn = { [weak self, weak window] in
            guard let self, self.windows[id] === window else { return }
            self.windows[id] = nil
            if self.windows.isEmpty { self.stopTimer() }
        }
        window.land()
        if timer == nil { watchWindows() }
    }

    var presented: Set<CGWindowID> { Set(windows.keys) }

    // One Window Server snapshot for the entire stack. A returned window removes
    // itself from the dictionary, so iterate the original collection of values.
    private func watchWindows() {
        let timer = Timer(timeInterval: 0.4, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { timer.invalidate(); return }
                let visible = DesktopWindow.visible()
                for window in self.windows.values { window.check(visible) }
            }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    func stop() {
        cancelPending()
        stopTimer()
        let open = windows.values
        windows.removeAll()
        for window in open { window.stop() }
    }
}

@MainActor final class FullScreenDrag {
    private let crossing: WindowCrossing
    private let source: Task<LiveWindowSource?, Never>
    private weak var views: FullScreenViews?
    private var destination: CGRect?
    private var loading: Task<Void, Never>?
    private var preview: LiveWindow?
    private var boundary: WindowDropBoundary?
    private var pointer = CGPoint.zero
    private var released = false
    private var cancelled = false
    private var ignored: CGRect?
    private let operation = WindowOperation(.overlap)

    init(crossing: WindowCrossing, down: CGPoint, views: FullScreenViews) {
        self.crossing = crossing
        self.views = views
        source = Task { await LiveWindowSource.resolve(crossing.source, down: down) }
    }

    /// An actual drag event can start the checks between timer ticks.
    func prepareIfNeeded(at point: CGPoint) {
        guard preview == nil, loading == nil, destination != crossing.preparing(at: point) else { return }
        _ = update(at: point)
    }

    /// Only suppress the edge chooser while crossing onto a full-screen destination.
    func update(at point: CGPoint) -> Bool {
        guard !cancelled, !released else { return false }
        pointer = point
        let display = crossing.preparing(at: point)
        if destination != display {
            reset()
            destination = display
        }
        guard let display, display != ignored else { return false }
        if loading != nil { return false }
        if let preview {
            guard preview.hasFrame else {
                startIfCrossing(preview, on: display)
                return false
            }
            guard display.contains(point) else {
                if preview.isVisible { preview.orderOut(nil) }
                return false
            }
            preview.follow(crossing.frame(at: point))
            return true
        }
        guard let views, crossing.source.pid == NSWorkspace.shared.frontmostApplication?.processIdentifier else { return false }
        var windows = DesktopWindow.visible()
        if !windows.contains(where: { $0.id == crossing.source.id }), let frame = crossing.source.currentFrame() {
            windows.append(DesktopWindow(id: crossing.source.id, pid: crossing.source.pid, frame: frame))
        }
        guard let candidate = crossing.candidate(at: point, windows: windows, presented: views.presented) else { return false }

        loading = Task { [weak self] in await self?.prepare(candidate) }
        return false
    }

    private func prepare(_ candidate: WindowCrossing.Candidate) async {
        let display = candidate.display
        let full = await candidate.host.isFullScreen()
        guard !Task.isCancelled else { return }
        guard full else { ignore(display); return }
        let resolved = await source.value
        guard !Task.isCancelled else { return }
        guard let resolved, resolved.focused else { ignore(display); return }
        guard CGPreflightScreenCaptureAccess() else {
            ignore(display)
            operation.log("Live view needs Screen Recording access")
            return
        }
        guard let returns = views?.returns else { return }
        let window = LiveWindow(source: resolved, crossing: crossing, host: candidate.host, display: display, operation: operation, returns: returns)
        preview = window
        window.onReturn = { [weak self, weak window] in
            guard let self, self.preview === window else { return }
            self.ignore(display)
        }
        if released { window.released(at: crossing.frame(at: pointer)) }
        else if NSEvent.pressedMouseButtons == 1 {
            boundary = WindowDropBoundary(crossing: crossing, display: display, preview: window)
        }
        loading = nil
        startIfCrossing(window, on: display)
    }

    private func startIfCrossing(_ window: LiveWindow, on display: CGRect) {
        guard crossing.approaching(at: pointer) == display else { return }
        loading = Task { [weak self] in await self?.show(window, on: display) }
    }

    private func show(_ window: LiveWindow, on display: CGRect) async {
        do {
            let ready = try await window.start()
            guard !Task.isCancelled, !cancelled else { window.stop(); return }
            guard ready else { ignore(display); return }
            loading = nil
            if display.contains(pointer) { window.follow(crossing.frame(at: pointer)) }
            if released { commit(window) }
        } catch {
            guard !Task.isCancelled else { return }
            ignore(display)
            operation.log("Could not start the full-screen live view", .warning, cause: error)
        }
    }

    func finish(at point: CGPoint, hasSnap: Bool) -> Bool {
        boundary = nil
        guard crossing.destination(at: point) != nil,
              update(at: point) || (!hasSnap && loading != nil) else { cancel(); return false }
        released = true
        preview?.released(at: crossing.frame(at: point))
        if loading == nil, let preview { commit(preview) }
        return true
    }

    private func commit(_ window: LiveWindow) {
        preview = nil
        guard let views, !cancelled, NSEvent.pressedMouseButtons == 0,
              crossing.source.pid == NSWorkspace.shared.frontmostApplication?.processIdentifier else {
            window.stop()
            return
        }
        views.keep(window, for: self)
    }

    func cancel() {
        cancelled = true
        source.cancel()
        reset()
    }

    private func ignore(_ display: CGRect) {
        reset()
        ignored = display
    }

    private func reset() {
        boundary = nil
        loading?.cancel()
        loading = nil
        preview?.stop()
        preview = nil
        ignored = nil
    }
}
