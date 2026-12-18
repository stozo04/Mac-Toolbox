import AppKit

/// A nonactivating panel can join a native Full Screen Space. A normal window owned by
/// another app cannot. Keep the original under that Space until the user returns it.
@MainActor final class LiveWindow: NSPanel {
    private let source: LiveWindowSource
    private let host: DesktopWindow
    private let crossing: WindowCrossing
    private let display: CGRect
    private let operation: WindowOperation
    private let returns: LiveWindowReturns
    private let output = LiveWindowStream()
    private var anchor: CGPoint?
    private var landing = WindowLanding.dragging
    private var ended = false
    private var press: NSEvent?
    private var settlingClicks: [NSEvent] = []
    private var lastScroll: TimeInterval = 0
    private var activating: Task<Void, Never>?
    private var releasedClick: NSEvent?
    private let layout: LiveWindowLayout
    private let label = NSTextField(labelWithString: "")
    private var liveTitle = ""
    private var backgroundOnly = false
    private var movedUnderView = false
    var onReturn: (() -> Void)?

    var sourceID: CGWindowID { source.window.id }
    var hasFrame: Bool { output.ready }
    override var canBecomeKey: Bool { backgroundOnly }
    override var canBecomeMain: Bool { false }

    func start() async throws -> Bool {
        guard try await output.start(crossing.source), !ended,
              let video = output.video, let content = contentView?.layer else { return false }
        video.frame = CGRect(origin: .zero, size: layout.content)
        content.addSublayer(video)
        return true
    }

    init(source: LiveWindowSource, crossing: WindowCrossing, host: DesktopWindow, display: CGRect, operation: WindowOperation,
         returns: LiveWindowReturns) {
        self.source = source
        self.crossing = crossing
        self.host = host
        self.display = display
        self.operation = operation
        self.returns = returns
        layout = LiveWindowLayout(source: crossing.source.frame.size, display: display)
        let rect = CGRect(origin: .zero, size: layout.size)
        super.init(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        level = .floating
        hidesOnDeactivate = false
        // The original app still owns the ongoing title-bar drag. Once a view
        // is visible, the next press must never go to a window underneath it.
        ignoresMouseEvents = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .canJoinAllApplications, .ignoresCycle]
        animationBehavior = .none
        title = "Live window over Full Screen"
        configureContent(CGRect(origin: .zero, size: layout.content))
        output.stopped = { [weak self] error in
            guard let self, !self.ended else { return }
            if let error, self.pairIsVisible {
                self.operation.log("Live window capture stopped", .warning, cause: error)
            }
            self.finish()
        }
    }

    private func configureContent(_ bounds: CGRect) {
        guard let content = contentView else { return }
        content.wantsLayer = true
        content.layer?.cornerRadius = 12
        content.layer?.masksToBounds = true
        content.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        let app = NSRunningApplication(processIdentifier: source.window.pid)
        let name = bounds.width >= 360 ? app?.localizedName : nil
        var leading: CGFloat = 13
        if let image = app?.icon, bounds.width >= 240 {
            let icon = NSImageView(image: image)
            icon.frame = CGRect(x: 11, y: bounds.height + 7, width: 18, height: 18)
            content.addSubview(icon)
            leading = 34
        }
        liveTitle = name.map { "\($0) · Live view" } ?? "Live view"
        label.stringValue = liveTitle
        label.font = .systemFont(ofSize: 12, weight: .medium)
        label.textColor = .labelColor
        label.lineBreakMode = .byTruncatingTail
        label.frame = CGRect(x: leading, y: bounds.height + 8, width: max(0, bounds.midX - leading - 14), height: 16)
        content.addSubview(label)
        let handle = NSImageView(image: NSImage(systemSymbolName: "line.3.horizontal", accessibilityDescription: "Drag live view") ?? NSImage())
        handle.frame = CGRect(x: bounds.midX - 10, y: bounds.height + 6, width: 20, height: 20)
        handle.contentTintColor = .secondaryLabelColor
        content.addSubview(handle)
        let button = NSButton(title: "Return", target: self, action: #selector(returnWindow))
        button.bezelStyle = .rounded
        button.controlSize = .small
        button.toolTip = "Show the original window on its desktop and close the live view"
        button.frame = CGRect(x: bounds.width - 84, y: bounds.height + 4, width: 76, height: 24)
        content.addSubview(button)
    }

    func follow(_ rect: CGRect) {
        guard !ended else { return }
        let screen = WindowScreens.current()
        setFrameOrigin(screen.flip(layout.frame(at: rect.origin)).origin)
        if !isVisible {
            orderFrontRegardless()
            operation.log("Showing live window over Full Screen")
        }
    }

    func released(at expected: CGRect, previous: CGRect? = nil) {
        // The mouse-up tap may already have supplied the corrected frame.
        if !ended, case .dragging = landing { landing = .released(expected, previous: previous) }
    }

    func land() {
        // Window Server may still report the previous drag position at mouse-up.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.035) { [weak self] in self?.acceptDrop() }
    }

    private func acceptDrop(retries: Int = 8) {
        guard !ended, !source.heldByUser, movedUnderView || source.focused else { finish(); return }
        let current = source.window.currentFrame()
        guard let dropped = current, landing.confirms(dropped), crossing.landed(dropped, on: display), pairIsVisible else {
            if retries == 0 {
                guard let current, completeLateDrop(current) else { finish(); return }
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.016) { [weak self] in
                self?.acceptDrop(retries: retries - 1)
            }
            return
        }
        landing = .kept(dropped, desktop: movedUnderView ? nil : source.desktopFrame)
        for event in settlingClicks.reversed() { NSApp.postEvent(event, atStart: true) }
        settlingClicks.removeAll()
        operation.log("Kept live window over Full Screen")
    }

    private func completeLateDrop(_ current: CGRect) -> Bool {
        guard let goal = crossing.lateDrop(landing, current: current, on: display),
              NSEvent.pressedMouseButtons == 0, pairIsVisible, source.window.currentFrame() == current else { return false }
        return moveUnderView(from: current, to: goal)
    }

    func check(_ visible: [DesktopWindow]) {
        guard case .kept = landing, !ended else { return }
        if !present(in: visible) { finish() }
    }

    private var pairIsVisible: Bool { present(in: DesktopWindow.visible()) }

    private func present(in visible: [DesktopWindow]) -> Bool {
        guard visible.contains(where: { $0.id == host.id && $0.pid == host.pid && $0.covers(display) }) else { return false }
        let original = visible.first { $0.id == source.window.id && $0.pid == source.window.pid }
        guard let current = original?.frame ?? source.window.currentFrame(), source.window.matchesSize(current.size) else { return false }
        if original == nil {
            guard landing.matches(current, visible: false), !source.unavailable else { return false }
        } else if !landing.matches(current) {
            // The original can reappear across the seam on a one-point adjustment.
            guard let goal = source.roundedDrop(landing, current: current),
                  crossing.landed(goal, on: display), moveUnderView(from: current, to: goal) else { return false }
        }
        setBackgroundOnly(landing.needsBackgroundClicks(at: current, visible: original != nil, movedUnderView: movedUnderView))
        return true
    }

    // Raising a window on an inactive desktop switches Spaces. Mouse events
    // can still reach that exact window without activating the app.
    private func setBackgroundOnly(_ inactive: Bool) {
        if inactive != backgroundOnly {
            backgroundOnly = inactive
            label.stringValue = inactive ? "Return to type" : liveTitle
            if !inactive && isKeyWindow { resignKey() }
        }
    }

    private func moveUnderView(from current: CGRect, to goal: CGRect) -> Bool {
        do {
            let applied = try source.move(to: goal.origin)
            movedUnderView = true
            // The app can round the request and Window Server can round again.
            // Confirm against the app's reply and keep the old frame for Return.
            landing = .released(applied, previous: current)
            setBackgroundOnly(true)
            land()
            return true
        } catch {
            operation.log("Could not keep the adjusted window over Full Screen", .warning, cause: error)
            return false
        }
    }

    private func finish() {
        let returned = onReturn
        stop()
        returned?()
    }

    func stop() {
        guard !ended else { return }
        ended = true
        onReturn = nil
        activating?.cancel()
        activating = nil
        settlingClicks.removeAll()
        cancelPress()
        releasedClick = nil
        output.stop()
        orderOut(nil)
        returns.cancel(sourceID)
        source.restore(landing, from: display, operation: operation, retries: returns)
        operation.log("Closed full-screen live view")
    }

    @objc private func returnWindow() {
        guard pairIsVisible else { finish(); return }
        // Keep Return available if the app is busy or macOS refuses the move.
        returns.cancel(sourceID)
        source.restore(landing, from: display, operation: operation, retries: returns) { [weak self] in
            guard let self, !self.ended else { return }
            self.landing = .dragging
            self.finish()
            self.source.focus()
        }
    }

    override func sendEvent(_ event: NSEvent) {
        guard !ended else { return }
        guard case .kept = landing else {
            if case .released = landing, [.leftMouseDown, .leftMouseUp].contains(event.type) { settlingClicks.append(event) }
            return
        }
        let point = event.locationInWindow
        let contentHeight = layout.content.height
        if event.type == .scrollWheel, point.y < contentHeight {
            if event.timestamp - lastScroll > 0.2 || event.phase == .began {
                guard pairIsVisible else { finish(); return }
            }
            lastScroll = event.timestamp
            _ = send(event)
            return
        }
        if event.type == .leftMouseDown {
            // The nonactivating panels share a level. Raise just the clicked one
            // before forwarding the same click to its source.
            orderFrontRegardless()
            activating?.cancel()
            activating = nil
            releasedClick = nil
            cancelPress()
            if point.y >= contentHeight && point.x >= frame.width - 90 { super.sendEvent(event); return }
            guard pairIsVisible else { finish(); return }
            if case .released = landing { settlingClicks.append(event); return }
            if point.y >= contentHeight - 28 {
                if !backgroundOnly && !source.focused { source.focus() }
                anchor = point
                return
            }
            if backgroundOnly {
                // Keep typed characters out of the full-screen app underneath.
                makeKey()
                beginPress(event)
            } else if source.focused { beginPress(event) } else { activateAndClick(event) }
            return
        }
        if let anchor, event.type == .leftMouseDragged || event.type == .leftMouseUp {
            let cursor = NSEvent.mouseLocation
            setFrameOrigin(CGPoint(x: cursor.x - anchor.x, y: cursor.y - anchor.y))
            if event.type == .leftMouseUp { endMove(at: cursor) }
            return
        }
        if activating != nil && event.type == .leftMouseUp {
            releasedClick = event
            return
        }
        if press != nil && [.leftMouseUp, .leftMouseDragged].contains(event.type) {
            _ = send(event)
            if event.type == .leftMouseUp { press = nil }
            return
        }
        super.sendEvent(event)
    }

    private func send(_ event: NSEvent) -> Bool {
        source.send(event, at: layout.sourcePoint(event.locationInWindow), background: backgroundOnly)
    }

    private func beginPress(_ down: NSEvent) {
        if send(down) { press = down }
    }

    private func cancelPress() {
        guard let down = press else { return }
        press = nil
        // Balance a down even if the panel disappears mid-click. Release outside
        // the control so a button waiting for mouse-up does not trigger.
        _ = source.send(down, at: CGPoint(x: -1, y: -1), release: true)
    }

    // Activation can finish after mouse-up. Only send a complete click to the original
    // window, never an orphaned release to whichever document now has focus.
    private func activateAndClick(_ down: NSEvent) {
        source.focus()
        activating = Task { [weak self] in
            for _ in 0..<10 {
                guard let self, !Task.isCancelled, !self.ended else { return }
                if self.source.focused && self.pairIsVisible {
                    self.activating = nil
                    self.beginPress(down)
                    if let up = self.releasedClick, self.press != nil {
                        _ = self.send(up)
                        self.press = nil
                    }
                    self.releasedClick = nil
                    return
                }
                try? await Task.sleep(for: .milliseconds(20))
            }
            guard !Task.isCancelled else { return }
            self?.activating = nil
            self?.releasedClick = nil
        }
    }

    private func endMove(at cursor: CGPoint) {
        anchor = nil
        let screens = WindowScreens.current()
        let point = CGPoint(x: cursor.x, y: screens.primaryHeight - cursor.y)
        if crossing.origin.contains(point), pairIsVisible, let bounds = screens.usable(for: crossing.origin) {
            var goal = screens.flip(frame)
            goal.origin.y += LiveWindowLayout.header
            goal.size = crossing.source.frame.size
            do {
                try source.move(to: WindowScreens.fit(goal, in: bounds).origin)
                landing = .dragging
                source.focus()
            } catch {
                operation.log("Could not move the window back from Full Screen", .warning, cause: error)
            }
            finish()
        } else {
            setFrameOrigin(screens.flip(WindowScreens.fit(screens.flip(frame), in: display)).origin)
        }
    }
}
