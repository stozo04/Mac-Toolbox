import AppKit

/// Finish a short crossing in the same native drag. An AX position change after
/// release can put the window on an inactive desktop, so focusing it changes Spaces.
/// Installed only during a confirmed drag over Full Screen. Never consume mouse-up.
@MainActor final class WindowDropBoundary {
    private let crossing: WindowCrossing
    private let display: CGRect
    private weak var preview: LiveWindow?
    private var tap: CFMachPort?
    private var sent = false

    init?(crossing: WindowCrossing, display: CGRect, preview: LiveWindow) {
        self.crossing = crossing
        self.display = display
        self.preview = preview
        let callback: CGEventTapCallBack = { proxy, type, event, refcon in
            if type == .leftMouseUp, let refcon {
                let owner = Unmanaged<WindowDropBoundary>.fromOpaque(refcon).takeUnretainedValue()
                MainActor.assumeIsolated { owner.complete(event, through: proxy) }
            }
            return Unmanaged.passUnretained(event)
        }
        let mask = CGEventMask(1 << CGEventType.leftMouseUp.rawValue)
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                          eventsOfInterest: mask, callback: callback, userInfo: Unmanaged.passUnretained(self).toOpaque()),
              let source = CFMachPortCreateRunLoopSource(nil, port, 0) else { return nil }
        tap = port
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
    }

    deinit {
        if let tap { CFMachPortInvalidate(tap) }
    }

    private func complete(_ event: CGEvent, through proxy: CGEventTapProxy) {
        guard !sent else { return }
        sent = true
        let release = event.location
        guard let preview, !event.flags.contains(.maskAlternate),
              let point = crossing.lastDrag(at: release, on: display),
              crossing.source.pid == NSWorkspace.shared.frontmostApplication?.processIdentifier,
              let drag = event.copy() else { return }
        drag.type = .leftMouseDragged
        drag.location = point
        drag.setIntegerValueField(.eventSourceUserData, value: LiveWindowSource.marker)
        preview.released(at: crossing.frame(at: point), previous: crossing.frame(at: release))
        drag.tapPostEvent(proxy)
        // Window Server updates the pointer after this callback. Don't warp it
        // back if the user has already moved on or started a new gesture.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.008) {
            if NSEvent.pressedMouseButtons == 0, CGEvent(source: nil)?.location == point {
                CGWarpMouseCursorPosition(release)
            }
        }
    }
}
