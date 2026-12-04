import SwiftUI

/// The photo at its new size, with grips on every side and corner to pull it bigger or smaller.
struct ResizeCanvas: View {
    let original: PixelSize
    let output: PixelSize
    let image: CGImage?
    var isEnabled = true
    /// A grip moved: where the cursor puts the photo's width and height, in the photo's own pixels.
    let onDrag: (ResizeHandle, Double, Double) -> Void

    /// Fixed while a grip is held, so the picture does not rescale under the cursor.
    @State private var frozenScale: CGFloat?

    private let margin: CGFloat = 40
    /// How much bigger than the original the canvas has room for, so there is space to pull it larger.
    private let headroom = 1.5

    var body: some View {
        GeometryReader { geo in
            let scale = frozenScale ?? fitScale(in: geo.size)
            let center = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
            let size = CGSize(width: CGFloat(output.width) * scale, height: CGFloat(output.height) * scale)
            ZStack {
                picture(size).position(center)
                // Where the photo started, drawn over it so growing shows how far it has come.
                Rectangle()
                    .strokeBorder(Color.white.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .shadow(color: .black.opacity(0.5), radius: 1)
                    .frame(width: CGFloat(original.width) * scale, height: CGFloat(original.height) * scale)
                    .position(center)
                    .allowsHitTesting(false)
                if isEnabled {
                    ResizeGrips(size: size, center: center) { handle, pulled in
                        frozenScale = scale
                        onDrag(handle, max(handle.dx == 0 ? Double(output.width) : pulled.width / scale, 1),
                               max(handle.dy == 0 ? Double(output.height) : pulled.height / scale, 1))
                    } onEnded: {
                        withAnimation(.easeOut(duration: 0.2)) { frozenScale = nil }
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
            .overlay(alignment: .top) { readout.padding(.top, 10) }
            .overlay(alignment: .bottom) {
                if isEnabled {
                    Text("Drag a side or corner to resize").font(.caption2).foregroundStyle(.secondary).padding(.bottom, 10)
                }
            }
        }
        .background(Theme.inset, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // MARK: Drawing

    @ViewBuilder private func picture(_ size: CGSize) -> some View {
        if let image {
            Image(decorative: image, scale: 1)
                .resizable()
                .frame(width: size.width, height: size.height)
                .overlay(Rectangle().strokeBorder(Theme.accent, lineWidth: 1.5))
                .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
        } else {
            Rectangle().fill(Theme.card)
                .frame(width: size.width, height: size.height)
                .overlay(ProgressView().controlSize(.small))
                .overlay(Rectangle().strokeBorder(Theme.accent, lineWidth: 1.5))
        }
    }

    private var readout: some View {
        let percent = Int((Double(output.longest) / Double(max(original.longest, 1)) * 100).rounded())
        return HStack(spacing: 6) {
            Text("\(original.width) × \(original.height)").foregroundStyle(.secondary)
            Image(systemName: "arrow.right").font(.caption2).foregroundStyle(.secondary)
            Text("\(output.width) × \(output.height) px").fontWeight(.semibold)
            Text("· \(percent)%").foregroundStyle(.secondary)
        }
        .font(.caption.monospacedDigit())
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(.regularMaterial, in: Capsule())
    }

    /// Points per pixel: the original (with room to grow) or the new size, whichever is bigger, fits the canvas.
    private func fitScale(in canvas: CGSize) -> CGFloat {
        let room = CGSize(width: max(canvas.width - 2 * margin, 40), height: max(canvas.height - 2 * margin, 40))
        let w = max(Double(original.width) * headroom, Double(output.width))
        let h = max(Double(original.height) * headroom, Double(output.height))
        return CGFloat(min(Double(room.width) / w, Double(room.height) / h))
    }
}
