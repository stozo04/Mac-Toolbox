import AppKit

// Window Server and Accessibility both measure down from the primary display.
struct DesktopWindow {
    let id: CGWindowID
    let pid: pid_t
    let frame: CGRect

    static func visible() -> [Self] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        return windows(in: list)
    }

    // The dragged window can belong to a desktop behind a full-screen Space.
    func currentFrame() -> CGRect? {
        let list = CGWindowListCopyWindowInfo(.optionIncludingWindow, id)
        if let match = Self.windows(in: list).first(where: { $0.id == id && $0.pid == pid }) { return match.frame }
        // A direct lookup can omit a hidden or minimized window. Only use that
        // window's exact ID and owner, even when several windows have the same size.
        let all = CGWindowListCopyWindowInfo(.excludeDesktopElements, kCGNullWindowID)
        return Self.windows(in: all).first { $0.id == id && $0.pid == pid }?.frame
    }

    private static func windows(in list: CFArray?) -> [Self] {
        return (list as? [[String: Any]] ?? []).compactMap { row in
            guard row[kCGWindowLayer as String] as? Int == 0,
                  let id = row[kCGWindowNumber as String] as? CGWindowID,
                  let pid = row[kCGWindowOwnerPID as String] as? pid_t,
                  let bounds = row[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds), !frame.isEmpty else { return nil }
            return Self(id: id, pid: pid, frame: frame)
        }
    }

    func matches(_ owner: WindowOwner, _ rect: CGRect) -> Bool {
        pid == owner.pid && WindowScreens.same(frame, rect)
    }
}

struct WindowPair {
    let screens: WindowScreens
    let display: CGRect
    let side: WindowLayout
    private let split: CGFloat

    init?(goal: CGRect, screens: WindowScreens) {
        for display in screens.frames {
            for side in [WindowLayout.left, .right] where side.frame(in: display) == goal {
                self.screens = screens
                self.display = display
                self.side = side
                split = WindowLayout.left.frame(in: display).maxX
                return
            }
        }
        return nil
    }

    var goal: CGRect {
        let x = side == .left ? display.minX : split
        let end = side == .left ? split : display.maxX
        return CGRect(x: x, y: display.minY, width: end - x, height: display.height)
    }
    var other: CGRect { reversed().goal }

    func reversed() -> Self {
        Self(screens: screens, display: display, side: side == .left ? .right : .left, split: split)
    }

    func fitting(width: CGFloat) -> Self? {
        guard width > 0, width < display.width else { return nil }
        let cut = side == .left ? display.minX + width : display.maxX - width
        return Self(screens: screens, display: display, side: side, split: cut)
    }

    private init(screens: WindowScreens, display: CGRect, side: WindowLayout, split: CGFloat) {
        self.screens = screens
        self.display = display
        self.side = side
        self.split = split
    }

    func available(in pins: [WindowPin], excluding id: CGWindowID) -> Bool {
        !pins.contains { $0.window.id != id && $0.occupies(self) }
    }

    func canOffer(after id: CGWindowID, in pins: [WindowPin]) -> Bool {
        pins.contains { $0.window.id == id && WindowScreens.same($0.window.frame, other) } &&
            available(in: pins, excluding: id)
    }

    func respecting(_ pins: [WindowPin], excluding id: CGWindowID) -> Self {
        guard let existing = pins.first(where: { $0.window.id != id && $0.pair.display == display }) else { return self }
        return Self(screens: screens, display: display, side: side, split: existing.pair.split)
    }
}

struct WindowChoice: Identifiable {
    let id = UUID()
    let target: WindowTarget
    let title: String
    let frame: CGRect

    static func choices(excluding pins: [WindowPin], owners: [WindowOwner]) -> [Self] {
        let visible = DesktopWindow.visible()
        var choices = [Self]()
        for owner in owners where visible.contains(where: { $0.pid == owner.pid }) && AccessibilityAccess.canControl(owner.bundle) {
            let app = AXUIElementCreateApplication(owner.pid)
            AXUIElementSetMessagingTimeout(app, 0.25)
            guard let elements = try? WindowTarget.read(app, kAXWindowsAttribute) as? [AXUIElement] else { continue }
            for element in elements {
                AXUIElementSetMessagingTimeout(element, 0.35)
                let target = WindowTarget(owner: owner, element: element)
                guard !pins.contains(where: { $0.target == target }), let frame = try? target.frame(),
                      visible.contains(where: { $0.matches(owner, frame) }),
                      (try? target.validate(selection: nil)) != nil else { continue }
                let title = (try? WindowTarget.read(element, kAXTitleAttribute) as? String) ?? ""
                choices.append(Self(target: target, title: title, frame: frame))
            }
        }
        return choices
    }
}

// The drag follows the focused window. A picker click instead identifies a specific AX window.
struct WindowSnap {
    let pair: WindowPair
    let draggedID: CGWindowID
    let choice: WindowChoice?
    var first: WindowSelection?

    func validate(_ target: WindowTarget, frame: CGRect) throws {
        let windows = DesktopWindow.visible()
        let pins = DispatchQueue.main.sync { WindowPinMonitor.shared.current(windows) }
        guard let dragged = windows.first(where: { $0.id == draggedID }),
              pair.available(in: pins, excluding: draggedID) else { throw WindowActionFailure.changed }
        if let choice {
            guard pair.canOffer(after: draggedID, in: pins), !pins.contains(where: { $0.target == target }),
                  WindowScreens.same(choice.frame, frame),
                  windows.contains(where: { $0.matches(target.owner, frame) }) else { throw WindowActionFailure.changed }
        } else if !dragged.matches(target.owner, frame) {
            throw WindowActionFailure.changed
        }
    }
}
