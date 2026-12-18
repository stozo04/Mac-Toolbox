import AppKit
import ApplicationServices

extension WindowScreens {
    @MainActor static func current() -> WindowScreens {
        let displays = NSScreen.screens
        let height = displays.first?.frame.height ?? 0
        let converter = WindowScreens(primaryHeight: height, frames: [])
        return WindowScreens(primaryHeight: height, frames: displays.map { converter.flip($0.visibleFrame) },
                       displayIDs: displays.map { ($0.deviceDescription[.init("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0 })
    }
}

enum WindowActionFailure: Error {
    case permission, unavailable, unsupported, changed, fullScreen, busy, nothing, refused, partial, unsafe, stopped
    case noRoom, occupied
    var userMessage: String {
        switch self {
        case .occupied: return "Move the snapped window away to free this half."
        case .noRoom: return "These windows need more space to fit side by side. Try a different window."
        case .permission: return "macOS didn’t let Toolbox control this window. Try the action again."
        case .unavailable: return "Select a regular app window, then try again."
        case .unsupported: return "This window can’t be resized. Select a regular window instead."
        case .changed: return "The window or display changed. Select the window again."
        case .fullScreen: return "Exit Full Screen first, then choose Fill Desktop."
        case .busy: return "The app didn’t respond in time. No further moves will be sent."
        case .nothing: return "There’s no saved position to restore."
        case .refused: return "The window stayed in its original position and size. Try another layout."
        case .partial: return "The window resized partway. Try another layout or click Undo Last Arrangement."
        case .unsafe, .stopped: return "Check the window, then quit and reopen Toolbox to try again."
        }
    }
}

struct WindowOwner: Hashable {
    let pid: pid_t
    let bundle: String
    let name: String

    static func foreground(_ app: NSRunningApplication?) -> WindowOwner? {
        guard let app,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              let bundle = app.bundleIdentifier else { return nil }
        return WindowOwner(pid: app.processIdentifier, bundle: bundle, name: app.localizedName ?? "this app")
    }
}

struct WindowTarget: Equatable {
    let owner: WindowOwner
    let element: AXUIElement

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.owner.pid == rhs.owner.pid && CFEqual(lhs.element, rhs.element)
    }

    static func check(_ result: AXError) throws {
        switch result {
        case .success: return
        case .apiDisabled: throw WindowActionFailure.permission
        case .cannotComplete: throw WindowActionFailure.busy
        case .invalidUIElement: throw WindowActionFailure.changed
        default: throw WindowActionFailure.unsupported
        }
    }

    static func read(_ element: AXUIElement, _ key: String) throws -> CFTypeRef {
        var value: CFTypeRef?
        try check(AXUIElementCopyAttributeValue(element, key as CFString, &value))
        guard let value else { throw WindowActionFailure.unavailable }
        return value
    }

    static func focused(_ owner: WindowOwner?) throws -> WindowTarget {
        guard let owner else { throw WindowActionFailure.unavailable }
        guard AccessibilityAccess.canControl(owner.bundle) else { throw WindowActionFailure.permission }
        let app = AXUIElementCreateApplication(owner.pid)
        AXUIElementSetMessagingTimeout(app, 0.35)
        let value = try read(app, kAXFocusedWindowAttribute)
        guard CFGetTypeID(value) == AXUIElementGetTypeID() else { throw WindowActionFailure.unavailable }
        // The Core Foundation type ID above establishes the concrete AX type.
        // swiftlint:disable:next force_cast
        let window = value as! AXUIElement
        AXUIElementSetMessagingTimeout(window, 0.85)
        return WindowTarget(owner: owner, element: window)
    }

    func validate(selection: WindowSelection?, resizing: Bool = true) throws {
        guard AccessibilityAccess.canControl(owner.bundle) else { throw WindowActionFailure.permission }
        guard let running = NSRunningApplication(processIdentifier: owner.pid),
              !running.isTerminated, !running.isHidden, running.bundleIdentifier == owner.bundle else {
            throw WindowActionFailure.changed
        }
        if let selection {
            guard selection.stillTargets(owner, frontmostPID: NSWorkspace.shared.frontmostApplication?.processIdentifier),
                  try Self.focused(owner) == self else { throw WindowActionFailure.changed }
        }
        guard try Self.read(element, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole,
              try Self.read(element, kAXMinimizedAttribute) as? Bool == false else { throw WindowActionFailure.unsupported }
        guard let full = try Self.read(element, "AXFullScreen") as? Bool else { throw WindowActionFailure.unsupported }
        if full { throw WindowActionFailure.fullScreen }
        let children = try Self.read(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
        for child in children where try Self.read(child, kAXRoleAttribute) as? String == kAXSheetRole {
            throw WindowActionFailure.unsupported
        }
        for key in resizing ? [kAXPositionAttribute, kAXSizeAttribute] : [kAXPositionAttribute] {
            var allowed = DarwinBoolean(false)
            try Self.check(AXUIElementIsAttributeSettable(element, key as CFString, &allowed))
            guard allowed.boolValue else { throw WindowActionFailure.unsupported }
        }
    }

    func write(_ change: WindowAdjustment) throws {
        let key: String
        let value: AXValue?
        switch change {
        case .position(var point):
            key = kAXPositionAttribute
            value = AXValueCreate(.cgPoint, &point)
        case .size(var size):
            key = kAXSizeAttribute
            value = AXValueCreate(.cgSize, &size)
        }
        guard let value else { throw WindowActionFailure.unsupported }
        try Self.check(AXUIElementSetAttributeValue(element, key as CFString, value))
    }

    func frame() throws -> CGRect {
        let point = try Self.read(element, kAXPositionAttribute)
        let size = try Self.read(element, kAXSizeAttribute)
        var result = CGRect.zero
        // AXValue is a Core Foundation type. Both type IDs are checked before casting.
        // swiftlint:disable force_cast
        guard CFGetTypeID(point) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID(),
              AXValueGetValue(point as! AXValue, .cgPoint, &result.origin),
              AXValueGetValue(size as! AXValue, .cgSize, &result.size),
              !result.isInfinite, !result.isNull, !result.isEmpty else { throw WindowActionFailure.unsupported }
        // swiftlint:enable force_cast
        return result
    }
}

extension WindowOwner {
    init?(running app: NSRunningApplication) {
        guard app.activationPolicy == .regular, app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              let name = app.localizedName, let bundle = app.bundleIdentifier else { return nil }
        self.init(pid: app.processIdentifier, bundle: bundle, name: name)
    }
}
