import AppKit
import ApplicationServices

/// Observe clicks without consuming them. Only the disabled minimize control of the
/// focused full-screen window qualifies, including when its title bar slides down.
@MainActor final class FullScreenMinimize {
    private var monitors: [Any] = []
    private var pending: Task<Void, Never>?
    private var restores: [DockRestore] = []
    private var reopening: [UUID: Task<Void, Never>] = [:]
    private let light = MinimizeLight()
    private let local = LocalDockRestore()
    private var press: Press?

    struct Press {
        let pid: pid_t
        let point: CGPoint

        // Keep unrelated clicks out of Accessibility. The actual button is
        // identified by hit testing, never by an assumed traffic-light offset.
        func nearControls(on frame: CGRect, primaryHeight: CGFloat) -> Bool {
            (0..<160).contains(point.x - frame.minX) && (0..<160).contains(point.y - (primaryHeight - frame.maxY))
        }

        func matches(_ release: Press) -> Bool {
            pid == release.pid && hypot(point.x - release.point.x, point.y - release.point.y) <= 4
        }
    }

    func start() {
        guard monitors.isEmpty else { return }
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseUp, .mouseMoved]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] event in
            self?.handle(event)
        }) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            self?.handle(event)
            return event
        }) { monitors.append(local) }
    }

    func stop() {
        light.stop()
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        press = nil
        pending?.cancel()
        pending = nil
        restores.removeAll()
        for task in reopening.values { task.cancel() }
        reopening.removeAll()
        local.stop()
    }

    func appClosed(_ pid: pid_t) {
        restores.removeAll { $0.target.owner.pid == pid }
    }

    private func handle(_ event: NSEvent) {
        if event.type == .mouseMoved {
            light.pointerMoved()
            return
        }
        guard event.cgEvent?.getIntegerValueField(.eventSourceUserData) != LiveWindowSource.marker else { return }
        let down = press
        press = nil
        guard pending == nil, event.clickCount == 1, !event.modifierFlags.contains(.control),
              let app = NSWorkspace.shared.frontmostApplication,
              let point = event.cgEvent?.location, let height = NSScreen.screens.first?.frame.height else { return }
        let current = Press(pid: app.processIdentifier, point: point)
        guard NSScreen.screens.contains(where: { current.nearControls(on: $0.frame, primaryHeight: height) }) else { return }
        if event.type == .leftMouseDown {
            press = current
            return
        }
        guard let down, down.matches(current) else { return }
        light.stop()
        if current.pid == ProcessInfo.processInfo.processIdentifier {
            local.click(at: CGPoint(x: down.point.x, y: height - down.point.y))
            return
        }
        guard let owner = WindowOwner.foreground(app) else { return }
        pending = Task { [weak self] in
            guard let self else { return }
            defer { if !Task.isCancelled { pending = nil } }
            guard let target = await WindowTarget.minimizeHit(owner, at: down.point),
                  !Task.isCancelled else { return }
            let operation = WindowOperation(.minimize)
            do {
                let restore = try DockRestore(target: target) { [weak self] watch, opened in
                    self?.finish(watch, opened: opened)
                }
                restores.append(restore)
                do {
                    try await target.minimizeFromFullScreen()
                } catch {
                    restores.removeAll { $0 === restore }
                    throw error
                }
                operation.log("Full-screen window minimized to Dock")
            } catch is CancellationError {
                return
            } catch {
                operation.log("Could not minimize full-screen window", .warning, cause: error)
            }
        }
    }

    private func finish(_ watch: DockRestore, opened: Bool) {
        guard let index = restores.firstIndex(where: { $0 === watch }) else { return }
        restores.remove(at: index)
        guard opened else { return }
        let id = UUID()
        reopening[id] = Task {
            defer { reopening[id] = nil }
            let operation = WindowOperation(.minimize)
            do {
                try await watch.target.restoreFullScreen()
                operation.log("Reopened window returned to Full Screen")
            } catch is CancellationError {
                return
            } catch {
                operation.log("Could not return reopened window to Full Screen", .warning, cause: error)
            }
        }
    }
}

extension WindowTarget {
    static func minimizeHit(_ owner: WindowOwner, at point: CGPoint) async -> WindowTarget? {
        guard let target = try? focused(owner),
              let button = try? read(target.element, kAXMinimizeButtonAttribute),
              CFGetTypeID(button) == AXUIElementGetTypeID() else { return nil }
        return target.buttonVisible(button, at: point) ? target : nil
    }

    func buttonVisible(_ button: CFTypeRef, at point: CGPoint) -> Bool {
        var hit: AXUIElement?
        let app = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(app, 0.35)
        guard AXUIElementCopyElementAtPosition(app, Float(point.x), Float(point.y), &hit) == .success,
              let hit, CFEqual(hit, button),
              (try? Self.read(hit, kAXEnabledAttribute)) as? Bool == false,
              (try? Self.read(element, "AXFullScreen")) as? Bool == true else { return false }
        return true
    }
}

private extension WindowTarget {
    func requireFocus() throws {
        try Task.checkCancellation()
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == owner.pid,
              try Self.focused(owner) == self else { throw WindowActionFailure.changed }
    }

    func setFlag(_ key: String, _ flag: Bool) throws {
        try Task.checkCancellation()
        try Self.check(AXUIElementSetAttributeValue(element, key as CFString, flag as CFBoolean))
    }

    func minimizeFromFullScreen() async throws {
        try requireFocus()
        var allowed = DarwinBoolean(false)
        try Self.check(AXUIElementIsAttributeSettable(element, kAXMinimizedAttribute as CFString, &allowed))
        guard allowed.boolValue, try Self.read(element, "AXFullScreen") as? Bool == true else {
            throw WindowActionFailure.unsupported
        }
        try setFlag("AXFullScreen", false)
        // AppKit flips AXFullScreen before the Space animation finishes. An early
        // minimize can bounce straight back out of the Dock.
        try await Task.sleep(for: .milliseconds(850))
        try requireFocus()
        guard try Self.read(element, "AXFullScreen") as? Bool == false else { throw WindowActionFailure.busy }
        try setFlag(kAXMinimizedAttribute, true)
        try await confirm(kAXMinimizedAttribute)
    }

    func restoreFullScreen() async throws {
        // Some apps announce a Dock reopen before they become active.
        for _ in 0..<10 {
            if (try? requireFocus()) != nil { break }
            try await Task.sleep(for: .milliseconds(60))
        }
        try requireFocus()
        guard try Self.read(element, kAXMinimizedAttribute) as? Bool == false else { throw WindowActionFailure.changed }
        try setFlag("AXFullScreen", true)
        try await confirm("AXFullScreen")
    }

    func confirm(_ key: String) async throws {
        for _ in 0..<20 {
            if try Self.read(element, key) as? Bool == true { return }
            try await Task.sleep(for: .milliseconds(75))
        }
        throw WindowActionFailure.busy
    }
}

/// One observer per minimized window. No polling or matching by title or app.
@MainActor private final class DockRestore {
    let target: WindowTarget
    private let observer: AXObserver
    private let finish: (DockRestore, Bool) -> Void

    init(target: WindowTarget, finish: @escaping (DockRestore, Bool) -> Void) throws {
        self.target = target
        self.finish = finish
        var created: AXObserver?
        try WindowTarget.check(AXObserverCreate(target.owner.pid, { _, _, name, context in
            guard let context else { return }
            MainActor.assumeIsolated {
                let watch = Unmanaged<DockRestore>.fromOpaque(context).takeUnretainedValue()
                watch.finish(watch, name as String == kAXWindowDeminiaturizedNotification)
            }
        }, &created))
        guard let created else { throw WindowActionFailure.unavailable }
        observer = created
        for key in [kAXWindowDeminiaturizedNotification, kAXUIElementDestroyedNotification] {
            try WindowTarget.check(AXObserverAddNotification(created, target.element, key as CFString,
                                                             Unmanaged.passUnretained(self).toOpaque()))
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(created), .commonModes)
    }

    deinit {
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
    }
}

/// Our own title bar can move into a separate AppKit window in Full Screen.
/// Use the button's actual window for hit testing, without Accessibility permission.
@MainActor private final class LocalDockRestore: NSObject {
    private weak var exiting: NSWindow?
    private let minimized = NSHashTable<NSWindow>.weakObjects()

    func click(at point: CGPoint) {
        guard let window = NSApp.mainWindow, MinimizeLight.localFrame(window)?.contains(point) == true else { return }
        exiting = window
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(didExit), name: NSWindow.didExitFullScreenNotification, object: window)
        window.toggleFullScreen(nil)
    }

    @objc private func didExit(_ event: Notification) {
        guard let window = event.object as? NSWindow, exiting === window else { return }
        exiting = nil
        NotificationCenter.default.removeObserver(self, name: NSWindow.didExitFullScreenNotification, object: window)
        guard window.isMainWindow, window.styleMask.contains(.miniaturizable) else { return }
        NotificationCenter.default.addObserver(self, selector: #selector(didOpen), name: NSWindow.didDeminiaturizeNotification, object: window)
        minimized.add(window)
        window.miniaturize(nil)
        WindowOperation(.minimize).log("Minimized full-screen Toolbox window")
    }

    @objc private func didOpen(_ event: Notification) {
        guard let window = event.object as? NSWindow, minimized.contains(window) else { return }
        minimized.remove(window)
        NotificationCenter.default.removeObserver(self, name: NSWindow.didDeminiaturizeNotification, object: window)
        if !window.styleMask.contains(.fullScreen) { window.toggleFullScreen(nil) }
        WindowOperation(.minimize).log("Reopened Toolbox window in Full Screen")
    }

    func stop() {
        exiting = nil
        minimized.removeAllObjects()
        let center = NotificationCenter.default
        center.removeObserver(self, name: NSWindow.didExitFullScreenNotification, object: nil)
        center.removeObserver(self, name: NSWindow.didDeminiaturizeNotification, object: nil)
    }
}
