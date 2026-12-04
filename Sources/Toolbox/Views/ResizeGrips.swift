import SwiftUI

/// The eight grips around a picture.
enum ResizeHandle: CaseIterable {
    case topLeft, top, topRight, left, right, bottomLeft, bottom, bottomRight

    /// -1 = grips the left side, 1 = the right side, 0 = leaves the width alone.
    var dx: Int {
        switch self {
        case .topLeft, .left, .bottomLeft: -1
        case .topRight, .right, .bottomRight: 1
        case .top, .bottom: 0
        }
    }

    /// -1 = grips the top, 1 = the bottom, 0 = leaves the height alone.
    var dy: Int {
        switch self {
        case .topLeft, .top, .topRight: -1
        case .bottomLeft, .bottom, .bottomRight: 1
        case .left, .right: 0
        }
    }

    /// One factor for both sides. A corner follows whichever way the cursor leans along the picture's diagonal.
    func factor(from original: CGSize, to pulled: CGSize) -> Double {
        switch (dx != 0, dy != 0) {
        case (true, false): pulled.width / original.width
        case (false, true): pulled.height / original.height
        default:
            (pulled.width * original.width + pulled.height * original.height)
                / (original.width * original.width + original.height * original.height)
        }
    }
}

/// Grips on every side and corner of a picture that stays centered, so a grip always sits under the cursor while it is dragged.
struct ResizeGrips: View {
    let size: CGSize
    let center: CGPoint
    /// Where the cursor puts the picture's width and height; a side's grip leaves the other measure as it is.
    let onDrag: (ResizeHandle, CGSize) -> Void
    var onEnded: () -> Void = {}

    private let space = "resize-grips"

    var body: some View {
        ZStack {
            ForEach(ResizeHandle.allCases, id: \.self, content: grip)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .coordinateSpace(name: space)
    }

    private func grip(_ handle: ResizeHandle) -> some View {
        let isCorner = handle.dx != 0 && handle.dy != 0
        let at = CGPoint(x: center.x + CGFloat(handle.dx) * size.width / 2, y: center.y + CGFloat(handle.dy) * size.height / 2)
        // A side can be grabbed anywhere along it (apart from the corners); a corner only near its point.
        let hit = CGSize(width: handle.dx == 0 ? max(size.width - 24, 18) : 18, height: handle.dy == 0 ? max(size.height - 24, 18) : 18)
        return ZStack {
            Rectangle().fill(Color.clear).frame(width: hit.width, height: hit.height).contentShape(Rectangle())
            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                .fill(.white)
                .overlay(RoundedRectangle(cornerRadius: 2.5, style: .continuous).strokeBorder(Theme.accent, lineWidth: 1.5))
                .frame(width: 10, height: 10)
                .allowsHitTesting(false)
        }
        .position(at)
        .zIndex(isCorner ? 2 : 1)
        .resizeCursor(handle)
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .named(space))
                .onChanged { onDrag(handle, pulledSize(handle, to: $0.location)) }
                .onEnded { _ in onEnded() }
        )
    }

    /// Distance from the center to the cursor, doubled because the picture grows on both sides.
    private func pulledSize(_ handle: ResizeHandle, to cursor: CGPoint) -> CGSize {
        CGSize(width: handle.dx == 0 ? size.width : 2 * CGFloat(handle.dx) * (cursor.x - center.x),
               height: handle.dy == 0 ? size.height : 2 * CGFloat(handle.dy) * (cursor.y - center.y))
    }
}

private extension ResizeHandle {
    @available(macOS 15, *)
    var position: FrameResizePosition {
        switch self {
        case .topLeft: .topLeading
        case .top: .top
        case .topRight: .topTrailing
        case .left: .leading
        case .right: .trailing
        case .bottomLeft: .bottomLeading
        case .bottom: .bottom
        case .bottomRight: .bottomTrailing
        }
    }

    var cursor: NSCursor {
        switch (dx != 0, dy != 0) {
        case (true, false): .resizeLeftRight
        case (false, true): .resizeUpDown
        default: .crosshair
        }
    }
}

private extension View {
    /// The resize arrow for this grip: diagonal arrows on corners need macOS 15; earlier systems get a plain pointer shape.
    @ViewBuilder func resizeCursor(_ handle: ResizeHandle) -> some View {
        if #available(macOS 15, *) {
            pointerStyle(.frameResize(position: handle.position))
        } else {
            onHover { inside in if inside { handle.cursor.push() } else { NSCursor.pop() } }
        }
    }
}
