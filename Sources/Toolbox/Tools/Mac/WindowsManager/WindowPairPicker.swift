import AppKit
import SwiftUI

@MainActor final class WindowPairPicker: NSPanel {
    var onDismiss: (() -> Void)?
    override func orderOut(_ sender: Any?) {
        onDismiss?()
        onDismiss = nil
        super.orderOut(sender)
        contentView = nil
    }

    override var canBecomeKey: Bool { true }
    override func resignKey() {
        super.resignKey()
        if isVisible { orderOut(nil) }
    }
    override func cancelOperation(_ sender: Any?) { orderOut(nil) }

    static func bounds(for pair: WindowPair) -> CGRect {
        pair.screens.flip(pair.goal)
    }

    init(pair: WindowPair, choices: [WindowChoice], choose: @escaping (WindowChoice) -> Void) {
        let bounds = Self.bounds(for: pair)
        super.init(contentRect: bounds, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isOpaque = false
        hasShadow = false
        backgroundColor = .clear
        level = .floating
        hidesOnDeactivate = false
        let backdrop = NSVisualEffectView(frame: CGRect(origin: .zero, size: bounds.size))
        backdrop.blendingMode = .behindWindow
        backdrop.material = .hudWindow
        backdrop.state = .active
        let gallery = PickerContent(rootView: WindowGallery(choices: choices, dismiss: { [weak self] in
            self?.orderOut(nil)
        }, choose: { [weak self] choice in
            guard let self, self.isVisible else { return }
            self.orderOut(nil)
            choose(choice)
        }))
        gallery.frame = backdrop.bounds
        gallery.autoresizingMask = [.width, .height]
        backdrop.addSubview(gallery)
        contentView = backdrop
        setFrame(bounds, display: true)
    }
}

// A drag in another app can leave that app active. Accept the first click on a preview.
private final class PickerContent: NSHostingView<WindowGallery> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
