import AppKit

/// Bind actions to the window from the initial press. Never look up a new window by title
/// or forward keyboard events. The real app handles typing after a click focuses its window.
struct LiveWindowSource {
    let window: DesktopWindow
    let target: WindowTarget?

    static func resolve(_ source: DesktopWindow, down: CGPoint) async -> Self? {
        if source.pid == ProcessInfo.processInfo.processIdentifier {
            return await MainActor.run {
                guard let local = source.localWindow, local.attachedSheet == nil, !local.styleMask.contains(.fullScreen) else { return nil }
                return Self(window: source, target: nil)
            }
        }
        // Identify the AX element at the press. Once the drag crosses the seam,
        // Accessibility can report a different position from Window Server.
        guard let owner = source.application, AccessibilityAccess.canControl(owner.bundle) else { return nil }
        let app = AXUIElementCreateApplication(source.pid)
        AXUIElementSetMessagingTimeout(app, 0.2)
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(app, Float(down.x), Float(down.y), &hit) == .success, let hit else { return nil }
        let element = (try? WindowTarget.read(hit, kAXWindowAttribute)) ?? hit
        guard CFGetTypeID(element) == AXUIElementGetTypeID() else { return nil }
        // swiftlint:disable:next force_cast
        let target = WindowTarget(owner: owner, element: element as! AXUIElement)
        AXUIElementSetMessagingTimeout(target.element, 0.25)
        guard let frame = try? target.frame(), source.matches(owner, frame) || DesktopWindow.visible().contains(where: {
            $0.id == source.id && $0.matches(owner, frame)
        }), (try? target.validate(selection: nil, resizing: false)) != nil else { return nil }
        return Self(window: source, target: target)
    }

    @MainActor var focused: Bool {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == window.pid else { return false }
        if let target { return (try? WindowTarget.focused(target.owner)) == target }
        return window.localWindow?.isKeyWindow == true
    }

    @MainActor func focus() {
        if let local = window.localWindow {
            NSApp.activate()
            local.makeKeyAndOrderFront(nil)
            return
        }
        guard let target, let app = NSRunningApplication(processIdentifier: window.pid),
              !app.isHidden, !app.isTerminated, app.bundleIdentifier == target.owner.bundle,
              AccessibilityAccess.canControl(target.owner.bundle),
              AXUIElementPerformAction(target.element, kAXRaiseAction as CFString) == .success else { return }
        let application = AXUIElementCreateApplication(window.pid)
        AXUIElementSetMessagingTimeout(application, 0.25)
        AXUIElementSetAttributeValue(application, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
    }

    @MainActor var desktopFrame: CGRect? {
        if let local = window.localWindow { return WindowScreens.current().flip(local.frame) }
        return try? target?.frame()
    }

    @MainActor var unavailable: Bool {
        if let local = window.localWindow { return local.isMiniaturized || NSApp.isHidden }
        guard let target, let app = NSRunningApplication(processIdentifier: window.pid), !app.isHidden else { return true }
        return (try? WindowTarget.read(target.element, kAXMinimizedAttribute)) as? Bool != false
    }

    // A new press on the original gives control back to the user. Holding
    // the mouse down in a different app must not block a return on quit.
    @MainActor var heldByUser: Bool {
        NSEvent.pressedMouseButtons & 1 != 0 &&
            NSWindow.windowNumber(at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0) == Int(window.id)
    }

    // The app can already know about a newer move when Window Server still
    // reports the old desktop frame. Check both again on every return attempt.
    @MainActor func roundedDrop(_ landing: WindowLanding, current: CGRect) -> CGRect? {
        guard !heldByUser, let goal = landing.roundedDrop(for: current, appFrame: desktopFrame),
              let latest = window.currentFrame(), WindowScreens.same(current, latest) else { return nil }
        return goal
    }

    @MainActor func restore(_ landing: WindowLanding, from display: CGRect, operation: WindowOperation,
                            retries: LiveWindowReturns, returned: @escaping @MainActor () -> Void = {}) {
        if case .dragging = landing { return }
        retries.perform(window.id) { attempt in
            // Recheck the same identity and expected drop on every retry. The
            // first frame can be missing and the app can still be busy later.
            if heldByUser { return .finished }
            let visible = DesktopWindow.visible().first { $0.id == window.id && $0.pid == window.pid }
            guard let current = visible?.frame ?? window.currentFrame() else { return .retry }
            guard landing.shouldReturn(current, on: display, visible: visible != nil) ||
                    (visible != nil && roundedDrop(landing, current: current) != nil) else { return .retry }
            do {
                try move(to: window.frame.origin, returning: true)
                returned()
            } catch WindowActionFailure.busy where attempt != .final {
                return .retry
            } catch {
                operation.log("Could not return the window to its desktop", .warning, cause: error)
            }
            return .finished
        }
    }

    @discardableResult
    @MainActor func move(to point: CGPoint, returning: Bool = false) throws -> CGRect {
        if let local = window.localWindow {
            guard !local.styleMask.contains(.fullScreen), returning || (local.isVisible && local.attachedSheet == nil),
                  let primary = NSScreen.screens.first else { throw WindowActionFailure.changed }
            local.setFrameTopLeftPoint(CGPoint(x: point.x, y: primary.frame.height - point.y))
            return WindowScreens.current().flip(local.frame)
        }
        guard let target else { throw WindowActionFailure.changed }
        if returning {
            // Use the original AX element and its verified Window Server identity. A
            // hidden or minimized window can be moved back without making it visible.
            // Looking up the frontmost app at quit can fail during AppKit shutdown.
            var pid: pid_t = 0
            try WindowTarget.check(AXUIElementGetPid(target.element, &pid))
            guard pid == window.pid, window.currentFrame() != nil else { throw WindowActionFailure.changed }
            guard AccessibilityAccess.canControl(target.owner.bundle) else { throw WindowActionFailure.permission }
            guard let full = try WindowTarget.read(target.element, "AXFullScreen") as? Bool else { throw WindowActionFailure.unsupported }
            if full { throw WindowActionFailure.fullScreen }
        } else {
            try target.validate(selection: nil, resizing: false)
        }
        let size = try target.frame().size
        guard returning || window.matchesSize(size) else { throw WindowActionFailure.changed }
        try target.write(.position(point))
        let applied = try target.frame()
        guard WindowScreens.same(applied, CGRect(origin: point, size: size)) else {
            throw WindowActionFailure.refused
        }
        return applied
    }

    /// NSEvent resolves an owned window's point from its lower left. For an external
    /// window the event is created in screen coordinates, then delivered in the recipient's
    /// window coordinates. Keep the mouse over the live view and address only that window.
    @MainActor func send(_ event: NSEvent, at point: CGPoint, release: Bool = false, background: Bool = false) -> Bool {
        let type: NSEvent.EventType = release ? .leftMouseUp : event.type
        let scroll = type == .scrollWheel
        guard let primary = NSScreen.screens.first,
              scroll || background || type == .leftMouseUp || NSWorkspace.shared.frontmostApplication?.processIdentifier == window.pid else { return false }
        if (background || type == .leftMouseUp) && window.currentFrame() == nil { return false }
        // For another process, postToPid interprets the Quartz point relative to
        // the addressed window's top left. Adding its desktop origin offsets the
        // click twice. NSEvent converts from AppKit using the primary height.
        let height = target == nil ? window.frame.height : primary.frame.height
        let position = CGPoint(x: point.x, y: height - point.y)
        guard let mouse = NSEvent.mouseEvent(with: scroll ? .mouseMoved : type, location: position, modifierFlags: event.modifierFlags,
              timestamp: release ? ProcessInfo.processInfo.systemUptime : event.timestamp, windowNumber: Int(window.id),
              context: nil, eventNumber: scroll ? 0 : event.eventNumber, clickCount: scroll ? 0 : event.clickCount,
              pressure: scroll || release ? 0 : event.pressure) else { return false }
        if target == nil && !scroll {
            NSApp.postEvent(mouse, atStart: false)
            return true
        }
        guard let copy = mouse.cgEvent?.copy() else { return false }
        if scroll {
            guard let original = event.cgEvent else { return false }
            Self.copyScroll(from: original, to: copy)
        }
        copy.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(window.id))
        copy.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: Int64(window.id))
        copy.setIntegerValueField(.eventSourceUserData, value: Self.marker)
        copy.postToPid(window.pid)
        return true
    }

    private static func copyScroll(from event: CGEvent, to routed: CGEvent) {
        routed.type = .scrollWheel
        let fields: [CGEventField] = [.scrollWheelEventDeltaAxis1, .scrollWheelEventDeltaAxis2,
            .scrollWheelEventPointDeltaAxis1, .scrollWheelEventPointDeltaAxis2,
            .scrollWheelEventScrollPhase, .scrollWheelEventMomentumPhase, .scrollWheelEventIsContinuous]
        for field in fields { routed.setIntegerValueField(field, value: event.getIntegerValueField(field)) }
        for field in [CGEventField.scrollWheelEventFixedPtDeltaAxis1, .scrollWheelEventFixedPtDeltaAxis2] {
            routed.setDoubleValueField(field, value: event.getDoubleValueField(field))
        }
    }

    static let marker: Int64 = 0x54424C56 // TBLV
}

/// A return can outlive its panel, including one closed just before quit.
@MainActor final class LiveWindowReturns {
    enum Attempt { case initial, settled, final }
    enum Outcome { case finished, retry }
    private var pending: [CGWindowID: Task<Void, Never>] = [:]
    func cancel(_ id: CGWindowID) {
        pending.removeValue(forKey: id)?.cancel()
    }

    // Keep both waits inside the task quit already owns. The first allows a
    // pending drag to settle, the second covers a busy app or Dock animation.
    func perform(_ id: CGWindowID, settle: Duration = .milliseconds(180), retry: Duration = .milliseconds(650),
                 action: @escaping @MainActor (Attempt) -> Outcome) {
        cancel(id)
        guard action(.initial) == .retry else { return }
        pending[id] = Task { [weak self] in
            for (attempt, delay) in [(Attempt.settled, settle), (.final, retry)] {
                do { try await Task.sleep(for: delay) } catch { return }
                guard self != nil, !Task.isCancelled else { return }
                if action(attempt) == .finished { break }
            }
            if !Task.isCancelled { self?.pending[id] = nil }
        }
    }

    func finishForQuit() -> Task<Void, Never>? {
        guard !pending.isEmpty else { return nil }
        let work = pending.values
        return Task {
            for task in work { await task.value }
        }
    }
}
