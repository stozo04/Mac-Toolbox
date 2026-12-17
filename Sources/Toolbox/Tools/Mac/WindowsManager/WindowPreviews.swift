import AppKit
import SwiftUI

extension WindowLayout {
    @MainActor var menuIcon: NSImage {
        let image = NSImage(size: NSSize(width: 20, height: 16), flipped: true) { canvas in
            NSColor.black.set()
            NSBezierPath(roundedRect: canvas.insetBy(dx: 0.5, dy: 0.5), xRadius: 3, yRadius: 3).stroke()
            let tile = self.frame(in: canvas.insetBy(dx: 2, dy: 2))
            NSBezierPath(roundedRect: tile, xRadius: 1, yRadius: 1).fill()
            return true
        }
        image.isTemplate = true
        return image
    }
}

@MainActor final class WindowPreviews {
    var chooser: WindowSideChooser?
    private var notice: NSPanel?
    private var destination: NSPanel?
    private var previewEvent: WindowOperation?

    func hideDestination() {
        chooser?.orderOut(nil)
        chooser = nil
        hideOutline()
    }

    func hideOutline() {
        destination?.orderOut(nil)
        previewEvent?.log("Destination preview dismissed")
        previewEvent = nil
    }

    func showDestination(_ rect: CGRect, duringDrag: Bool = false) {
        if !duringDrag { chooser?.orderOut(nil) }
        if destination == nil {
            let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.ignoresMouseEvents = true
            panel.hidesOnDeactivate = false
            panel.level = .floating
            panel.animationBehavior = .none
            panel.contentView?.wantsLayer = true
            destination = panel
        }
        if previewEvent == nil {
            previewEvent = WindowOperation(.preview)
            previewEvent?.log("Showing layout destination")
        }
        let layer = destination?.contentView?.layer
        let solid = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        let color = duringDrag ? NSColor.systemBlue : NSColor.controlAccentColor
        layer?.borderColor = color.cgColor
        layer?.borderWidth = solid ? 6 : 4
        layer?.backgroundColor = color.withAlphaComponent(solid ? 0 : (duringDrag ? 0.22 : 0.12)).cgColor
        layer?.cornerRadius = 12
        destination?.setFrame(rect, display: true, animate: false)
        destination?.orderFrontRegardless()
    }
    func show(_ result: WindowFeedback, updateGuide: (String) -> Void = { _ in }) {
        notice?.orderOut(nil)
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.level = .popUpMenu
        let duration: TimeInterval
        switch result {
        case .outline(let rect):
            duration = 2.5
            updateGuide("Preview · \(Int(rect.width)) × \(Int(rect.height)) points")
            panel.setFrame(rect, display: false)
            let border = NSView(frame: NSRect(origin: .zero, size: rect.size))
            border.wantsLayer = true
            border.layer?.borderWidth = 4
            border.layer?.borderColor = NSColor.controlAccentColor.cgColor
            border.layer?.cornerRadius = 12
            panel.contentView = border
        case .message(let text), .complete(let text):
            duration = 5
            updateGuide(text)
            guard let screen = NSScreen.main else { return }
            let label = NSTextField(wrappingLabelWithString: text)
            label.font = .systemFont(ofSize: 14, weight: .medium)
            label.textColor = .labelColor
            label.alignment = .center
            label.preferredMaxLayoutWidth = 385
            let rect = NSRect(x: screen.visibleFrame.midX - 210, y: screen.visibleFrame.maxY - 106,
                              width: 420, height: 82)
            panel.setFrame(rect, display: false)
            let container = NSView(frame: NSRect(origin: .zero, size: rect.size))
            container.wantsLayer = true
            container.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
            container.layer?.cornerRadius = 14
            label.frame = NSRect(x: 18, y: (rect.height - label.fittingSize.height) / 2,
                                 width: 384, height: label.fittingSize.height)
            container.addSubview(label)
            panel.contentView = container
            NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                                 userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
        }
        notice = panel
        panel.orderFrontRegardless()
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak panel] in panel?.orderOut(nil) }
    }
}
