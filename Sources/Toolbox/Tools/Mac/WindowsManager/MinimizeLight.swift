import AppKit
import ApplicationServices

/// The full-screen toolbar can slide in after the pointer stops moving.
/// Recheck while the pointer is near the top, without polling the desktop at idle.
@MainActor final class MinimizeLight {
    private var panel: NSPanel?
    private var lastMotion: TimeInterval = 0
    private var tracking: Task<Void, Never>?

    func pointerMoved() {
        guard nearTitleBar else {
            if tracking != nil { stop() }
            return
        }
        lastMotion = ProcessInfo.processInfo.systemUptime
        guard tracking == nil else { return }
        tracking = Task { [weak self] in
            while let self, !Task.isCancelled {
                guard self.nearTitleBar, let app = NSWorkspace.shared.frontmostApplication else {
                    self.stop()
                    return
                }
                let frame: CGRect?
                if app.processIdentifier == ProcessInfo.processInfo.processIdentifier {
                    frame = NSApp.mainWindow.flatMap(Self.localFrame)
                } else if let owner = WindowOwner.foreground(app), let height = NSScreen.screens.first?.frame.height {
                    frame = await WindowTarget.minimizeFrame(owner).map {
                        WindowScreens(primaryHeight: height, frames: []).flip($0)
                    }
                } else {
                    frame = nil
                }
                guard !Task.isCancelled else { return }
                if let frame, app.isActive, self.nearTitleBar {
                    self.show(frame)
                } else {
                    if self.panel?.isVisible == true { self.panel?.orderOut(nil) }
                    if ProcessInfo.processInfo.systemUptime - self.lastMotion > 1 {
                        self.stop()
                        return
                    }
                }
                let idle = ProcessInfo.processInfo.systemUptime - self.lastMotion > 1
                try? await Task.sleep(for: .milliseconds(idle ? 300 : 100))
            }
        }
    }

    private var nearTitleBar: Bool {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.contains { screen in
            screen.frame.contains(mouse) && screen.frame.maxY - mouse.y <= 150
        }
    }

    static func localFrame(_ window: NSWindow) -> CGRect? {
        guard window.isToolboxWorkspace, window.styleMask.contains(.fullScreen), window.attachedSheet == nil,
              let button = window.standardWindowButton(.miniaturizeButton),
              let bar = button.window, bar.isVisible, !button.isEnabled, !button.isHiddenOrHasHiddenAncestor else { return nil }
        let frame = bar.convertToScreen(button.convert(button.bounds, to: nil))
        guard NSWindow.windowNumber(at: CGPoint(x: frame.midX, y: frame.midY), belowWindowWithWindowNumber: 0) == bar.windowNumber else { return nil }
        return frame
    }

    static func dotFrame(_ frame: CGRect) -> CGRect? {
        guard (10...28).contains(frame.width), (10...28).contains(frame.height) else { return nil }
        return CGRect(x: frame.midX - 6, y: frame.midY - 6, width: 12, height: 12)
    }

    private func show(_ frame: CGRect) {
        guard let rect = Self.dotFrame(frame) else { panel?.orderOut(nil); return }
        if panel == nil {
            let light = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            light.isOpaque = false
            light.backgroundColor = .clear
            light.hasShadow = false
            light.ignoresMouseEvents = true
            light.hidesOnDeactivate = false
            light.level = .statusBar
            light.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            light.animationBehavior = .none
            light.setAccessibilityElement(false)
            light.contentView = MinimizeDot(frame: CGRect(origin: .zero, size: rect.size))
            panel = light
        }
        guard let panel else { return }
        if panel.frame != rect { panel.setFrame(rect, display: true) }
        let hovered = frame.insetBy(dx: -24, dy: -3).contains(NSEvent.mouseLocation)
        (panel.contentView as? MinimizeDot)?.hovered = hovered
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    func stop() {
        tracking?.cancel()
        tracking = nil
        panel?.orderOut(nil)
    }
}

private final class MinimizeDot: NSView {
    var hovered = false { didSet { if hovered != oldValue { needsDisplay = true } } }

    override func draw(_ dirtyRect: NSRect) {
        NSColor(srgbRed: 1, green: 0.74, blue: 0.18, alpha: 1).setFill()
        NSBezierPath(ovalIn: bounds).fill()
        if hovered {
            NSColor(srgbRed: 0.52, green: 0.34, blue: 0, alpha: 1).setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 2.5, dy: 5.25), xRadius: 0.75, yRadius: 0.75).fill()
        }
    }
}

private extension WindowTarget {
    static func minimizeFrame(_ owner: WindowOwner) async -> CGRect? {
        guard let target = try? focused(owner),
              (try? read(target.element, "AXFullScreen")) as? Bool == true,
              let button = try? read(target.element, kAXMinimizeButtonAttribute),
              CFGetTypeID(button) == AXUIElementGetTypeID() else { return nil }
        // swiftlint:disable:next force_cast
        let control = WindowTarget(owner: owner, element: button as! AXUIElement)
        guard let frame = try? control.frame(),
              target.buttonVisible(button, at: CGPoint(x: frame.midX, y: frame.midY)) else { return nil }
        return frame
    }
}
