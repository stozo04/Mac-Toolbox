import AppKit

// Only a confirmed Toolbox placement creates a pin. The frame is evidence
// that the original window stayed put, never evidence of a new placement.
struct WindowPin {
    let window: DesktopWindow
    let pair: WindowPair
    let target: WindowTarget?

    func occupies(_ candidate: WindowPair) -> Bool {
        pair.side == candidate.side && pair.display == candidate.display
    }
}

struct WindowPins {
    private(set) var entries: [WindowPin] = []

    mutating func reconcile(_ visible: [DesktopWindow], keepingMissing: Set<CGWindowID> = []) {
        entries.removeAll { pin in
            guard let current = visible.first(where: { $0.id == pin.window.id }) else {
                return !keepingMissing.contains(pin.window.id)
            }
            return current.pid != pin.window.pid || current.frame != pin.window.frame
        }
    }

    mutating func remove(_ id: CGWindowID) {
        entries.removeAll { $0.window.id == id }
    }

    mutating func confirm(_ pair: WindowPair, window: DesktopWindow, target: WindowTarget? = nil) {
        guard WindowScreens.same(pair.goal, window.frame) else { return }
        entries.removeAll { $0.window.id == window.id }
        entries.append(WindowPin(window: window, pair: pair, target: target))
    }
}

@MainActor final class WindowPinMonitor {
    static let shared = WindowPinMonitor()
    private init() {}
    private var pins = WindowPins()
    private var timer: Timer?
    private var observers: [CGWindowID: PinObserver] = [:]

    func current(_ visible: [DesktopWindow] = DesktopWindow.visible()) -> [WindowPin] {
        // An observed window on a different Space is dormant, not closed.
        pins.reconcile(visible, keepingMissing: Set(observers.keys))
        updateMonitoring()
        return pins.entries.filter { pin in visible.contains { $0.id == pin.window.id } }
    }

    private func updateMonitoring() {
        observers = observers.filter { id, _ in pins.entries.contains { $0.window.id == id } }
        if pins.entries.count == observers.count {
            timer?.invalidate()
            timer = nil
            return
        }
        guard timer == nil else { return }
        // AppKit windows and apps without AX notifications need a fallback.
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { _ = self?.current() }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func appClosed(_ pid: pid_t) {
        for pin in pins.entries where pin.window.pid == pid { pins.remove(pin.window.id) }
        updateMonitoring()
    }

    func record(_ pair: WindowPair, window: DesktopWindow, target: WindowTarget? = nil) {
        guard pair.screens == .current(), WindowScreens.same(pair.goal, window.frame) else { return }
        pins.confirm(pair, window: window, target: target)
        observers[window.id] = target.flatMap { PinObserver(target: $0) }
        updateMonitoring()
    }

    // A delayed callback from a replaced observer cannot unlock a newer pin.
    fileprivate func notified(_ observer: AXObserver) {
        guard let id = observers.first(where: { $0.value.observer === observer })?.key else { return }
        pins.remove(id)
        updateMonitoring()
    }
}

// Resolve callbacks by observer identity on the main run loop. No Swift
// object pointer escapes to Accessibility, even during partial registration.
@MainActor private final class PinObserver {
    let observer: AXObserver
    private let element: AXUIElement
    private var registered: [CFString] = []

    init?(target: WindowTarget) {
        var created: AXObserver?
        guard AXObserverCreate(target.owner.pid, { observer, _, _, _ in
            MainActor.assumeIsolated { WindowPinMonitor.shared.notified(observer) }
        }, &created) == .success, let created else { return nil }
        observer = created
        element = target.element
        for key in [kAXMovedNotification, kAXResizedNotification, kAXWindowMiniaturizedNotification, kAXUIElementDestroyedNotification] {
            guard AXObserverAddNotification(created, element, key as CFString, nil) == .success else { return nil }
            registered.append(key as CFString)
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(created), .commonModes)
    }

    deinit {
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        for key in registered { AXObserverRemoveNotification(observer, element, key) }
    }
}

extension DesktopWindow {
    // Menu commands and gallery clicks start with an AX window. Match its
    // verified move by window number across the two snapshots, never by app alone.
    static func placed(owner: WindowOwner, from start: CGRect, to goal: CGRect,
                       before: [Self], after: [Self], knownID: CGWindowID?) -> Self? {
        guard !WindowScreens.same(start, goal) else { return nil }
        let matches = after.filter { $0.matches(owner, goal) }
        if let knownID { return matches.first { $0.id == knownID } }
        let original = before.filter { $0.matches(owner, start) }
        let moved = matches.filter { candidate in original.contains { $0.id == candidate.id } }
        return moved.count == 1 ? moved.first : nil
    }
}
