import AppKit
import SwiftUI

struct WindowSides: Equatable {
    private(set) var frame: CGRect
    let approach: CGRect
    private let usable: CGRect
    let left, right: Bool

    init(pair: WindowPair, pointer: CGPoint, physical: CGRect? = nil, pins: [WindowPin], excluding id: CGWindowID) {
        let screen = pair.screens.flip(pair.display)
        usable = screen
        let x = pair.side == .left ? screen.minX + 12 : screen.maxX - 152
        frame = WindowScreens.fit(CGRect(x: x, y: pointer.y - 50, width: 140, height: 100), in: screen)
        // Keep the full height of the originating edge, including a side Dock.
        let bounds = physical ?? screen
        let minX = pair.side == .left ? bounds.minX : frame.minX - 12
        let maxX = pair.side == .right ? bounds.maxX : frame.maxX + 12
        approach = CGRect(x: minX, y: bounds.minY, width: maxX - minX, height: bounds.height)
        let first = pair.side == .left ? pair : pair.reversed()
        left = first.available(in: pins, excluding: id)
        right = first.reversed().available(in: pins, excluding: id)
    }

    func isNearEdge(_ point: CGPoint) -> Bool {
        // AppKit assigns the top pixel, but not the bottom one, to this display.
        point.x >= approach.minX && point.x < approach.maxX &&
            point.y > approach.minY && point.y <= approach.maxY
    }

    mutating func follow(_ point: CGPoint) {
        guard isNearEdge(point) else { return }
        // Leave small hand movements alone. Beyond that, slide just enough to
        // keep the pointer inside the rectangles, without moving them sideways.
        let offset = point.y - frame.midY
        let travel = offset - min(20, max(-20, offset))
        guard travel != 0 else { return }
        frame = WindowScreens.fit(frame.offsetBy(dx: 0, dy: travel), in: usable)
    }

    func hit(_ point: CGPoint) -> WindowLayout? {
        let targets = frame.insetBy(dx: 12, dy: 12)
        guard targets.contains(point), abs(point.x - targets.midX) >= 3 else { return nil }
        if point.x < targets.midX { return left ? .left : nil }
        return right ? .right : nil
    }
}

// A held title bar owns mouse events. Track the pointer independently of SwiftUI hover.
struct WindowSideDrag {
    enum Position: Equatable {
        case approaching, between, target(WindowLayout), away
    }
    func position(at point: CGPoint, in sides: WindowSides) -> Position {
        if sides.frame.insetBy(dx: 12, dy: 12).contains(point) {
            return sides.hit(point).map(Position.target) ?? .between
        }
        return sides.isNearEdge(point) ? .approaching : .away
    }
}

private final class SideHighlight: ObservableObject {
    @Published var side: WindowLayout?
    // SwiftUI may still send hover events through a click-through panel. Only
    // accept them in click mode, after drag tracking has handed off the chooser.
    var acceptsHover = false
}

@MainActor final class WindowSideChooser: NSPanel {
    private(set) var sides: WindowSides
    let pair: WindowPair
    private let highlight = SideHighlight()
    private let drag = WindowSideDrag()
    private var action: ((WindowLayout) -> Void)?
    override var canBecomeKey: Bool { true }

    init(_ sides: WindowSides, pair: WindowPair) {
        self.pair = pair
        self.sides = sides
        super.init(contentRect: sides.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        level = .popUpMenu
        hidesOnDeactivate = false
        animationBehavior = .none
        ignoresMouseEvents = true
        contentView = NSHostingView(rootView: SideTargets(sides: sides, highlight: highlight) { [weak self] in self?.select($0) })
        setFrame(sides.frame, display: true)
    }

    private func follow(_ point: CGPoint) {
        let previous = sides.frame
        sides.follow(point)
        if previous != sides.frame { setFrameOrigin(sides.frame.origin) }
    }

    func track(_ point: CGPoint, panels: WindowPreviews) -> Bool {
        follow(point)
        let position = drag.position(at: point, in: sides)
        guard position != .away else { return false }
        if case let .target(side) = position {
            if highlight.side != side {
                highlight.side = side
                let half = side == pair.side ? pair.goal : pair.other
                panels.showDestination(pair.screens.flip(half), duringDrag: true)
            }
        } else if highlight.side != nil {
            highlight.side = nil
            panels.hideOutline()
        }
        return true
    }

    func release(at point: CGPoint, choose: @escaping (WindowLayout) -> Void) {
        action = choose
        follow(point)
        switch drag.position(at: point, in: sides) {
        case .target(let side): select(side); return
        case .between, .away: orderOut(nil); return
        case .approaching: break
        }
        highlight.acceptsHover = true
        ignoresMouseEvents = false
        makeKeyAndOrderFront(nil)
    }

    private func select(_ side: WindowLayout) {
        let choose = action
        orderOut(nil)
        choose?(side)
    }

    override func orderOut(_ sender: Any?) {
        action = nil
        super.orderOut(sender)
    }
    override func cancelOperation(_ sender: Any?) { orderOut(nil) }
    override func resignKey() {
        super.resignKey()
        if isVisible { orderOut(nil) }
    }
}

private struct SideTargets: View {
    let sides: WindowSides
    @ObservedObject var highlight: SideHighlight
    let choose: (WindowLayout) -> Void

    var body: some View {
        HStack(spacing: 6) {
            target(.left, enabled: sides.left)
            target(.right, enabled: sides.right)
        }
        .padding(12)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 10))
        .environment(\.colorScheme, .dark)
    }

    private func target(_ side: WindowLayout, enabled: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 5)
        return Button { choose(side) } label: {
            shape.fill(highlight.side == side ? Color(nsColor: .systemBlue) : Theme.tint.opacity(enabled ? 0.16 : 0.04))
                .overlay(shape.strokeBorder(Theme.tint.opacity(enabled ? 0.55 : 0.15)))
                .overlay { if !enabled { Image(systemName: "lock.fill").foregroundStyle(.secondary) } }
                .frame(width: 55, height: 76)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(side.rawValue)
        .onHover { inside in
            guard highlight.acceptsHover else { return }
            if inside && enabled { highlight.side = side }
            else if highlight.side == side { highlight.side = nil }
        }
    }
}

extension WindowPreviews {
    func preview(_ pair: WindowPair, pins: [WindowPin], excluding id: CGWindowID) {
        let pair = pair.respecting(pins, excluding: id)
        let display = NSScreen.screens.first { $0.visibleFrame == pair.screens.flip(pair.display) }
        let sides = WindowSides(pair: pair, pointer: NSEvent.mouseLocation, physical: display?.frame, pins: pins, excluding: id)
        if let chooser, chooser.isVisible, chooser.sides == sides { return }
        hideDestination()
        let panel = WindowSideChooser(sides, pair: pair)
        chooser = panel
        panel.orderFrontRegardless()
        WindowOperation(.preview).log("Showing both snap choices")
    }

    func trackChooser(at point: CGPoint, drag: inout WindowEdge) -> Bool {
        guard let chooser, chooser.isVisible else { return false }
        if chooser.track(point, panels: self) { return true }
        hideDestination()
        drag.leaveChooser()
        return false
    }

    func chooseSide(_ pair: WindowPair, at point: CGPoint, choose: @escaping (WindowPair) -> Void) {
        hideOutline()
        guard let chooser, chooser.pair.display == pair.display else { return }
        let split = chooser.pair
        chooser.release(at: point) { side in choose(side == split.side ? split : split.reversed()) }
    }
}
