import AppKit
import Observation

/// All undo snapshots of one drawing share its camera. Undo changes marks without taking the user
/// back to where they were looking when they made the edit.
@Observable final class CanvasSession {
    var viewport: CanvasViewport
    var spaceDown = false
    var previewPosition = CGPoint(x: 1, y: 1)
    private(set) var size = CGSize.zero

    init(file: CanvasFile? = nil) {
        viewport = CanvasViewport(showsGrid: file?.showsGrid ?? true, fitsDrawing: file != nil)
    }

    /// Fit survives a full-screen transition and opening or hiding the inspector.
    /// Once the user pans or zooms, keep their chosen center and magnification instead.
    func resize(to size: CGSize, marks: [Annotation]) {
        guard size.width > 0, size.height > 0 else { return }
        self.size = size
        if viewport.fitsDrawing { viewport.fit(BlankCanvas.frame(for: marks), in: size) }
    }
}

/// Only the camera moves. The marks keep their own coordinates, including above and to the left of the origin.
struct CanvasViewport: Equatable {
    var center: CGPoint = .zero
    private(set) var zoom: CGFloat = 1
    var showsGrid = true
    private(set) var fitsDrawing = false

    func origin(in size: CGSize) -> CGPoint {
        CGPoint(x: size.width / 2 - center.x * zoom, y: size.height / 2 - center.y * zoom)
    }

    mutating func pan(by delta: CGSize) {
        fitsDrawing = false
        center.x -= delta.width / zoom
        center.y -= delta.height / zoom
    }

    /// The point under the pointer stays put while zooming. The toolbar zooms around the center.
    mutating func zoom(by factor: CGFloat, around offset: CGSize = .zero) {
        fitsDrawing = false
        let previous = zoom
        zoom = min(8, max(min(previous, 0.05), previous * factor))
        center.x += offset.width * (1 / previous - 1 / zoom)
        center.y += offset.height * (1 / previous - 1 / zoom)
    }

    mutating func actualSize() {
        fitsDrawing = false
        zoom = 1
    }

    mutating func fit(_ frame: CGRect, in size: CGSize) {
        fitsDrawing = true
        guard !frame.isEmpty else { center = .zero; zoom = 1; return }
        center = CGPoint(x: frame.midX, y: frame.midY)
        zoom = min(1, max(1, size.width - 32) / frame.width, max(1, size.height - 32) / frame.height)
    }

    /// The grid is a view guide. Draw only visible dots, at a legible spacing even when zoomed far out.
    func drawPaper(in bounds: CGRect, context: CGContext) {
        context.setFillColor(AnnotationColor.white.cgColor)
        context.fill(bounds)
        guard showsGrid, zoom > 0 else { return }
        let origin = origin(in: bounds.size)
        var step = 20 * zoom
        while step < 12 { step *= 2 }
        while step > 40 { step /= 2 }
        let startX = origin.x.truncatingRemainder(dividingBy: step)
        let startY = origin.y.truncatingRemainder(dividingBy: step)
        context.setFillColor(AnnotationColor.black.nsColor.withAlphaComponent(0.18).cgColor)
        for x in stride(from: startX, through: bounds.maxX, by: step) {
            for y in stride(from: startY, through: bounds.maxY, by: step) {
                context.fillEllipse(in: CGRect(x: x - 0.9, y: y - 0.9, width: 1.8, height: 1.8))
            }
        }
    }
}

enum BlankCanvas {
    /// One frame for Fit, the thumbnail, Copy, Save and drag-out. The margin includes room for shadows.
    static func frame(for marks: [Annotation]) -> CGRect {
        let content = marks.reduce(CGRect.null) { $0.union(AnnotateGeometry.bounds(of: $1, unit: 1)) }
        return content.isNull ? .null : content.insetBy(dx: -24, dy: -24).integral
    }

    /// Normally render at Retina resolution. A very spread-out diagram gets a smaller scale, never a clipped edge
    /// or an allocation proportional to the distance the user has panned.
    static func exportScale(for frame: CGRect) -> CGFloat {
        guard !frame.isEmpty else { return 1 }
        return min(2, 16_384 / max(frame.width, frame.height), sqrt(32_000_000 / (frame.width * frame.height)))
    }

    static func render(_ marks: [Annotation], maxSide: CGFloat? = nil) -> CGImage? {
        let frame = frame(for: marks)
        guard !frame.isEmpty else { return nil }
        var scale = exportScale(for: frame)
        if let maxSide { scale = min(scale, maxSide / max(frame.width, frame.height)) }
        let width = Int(ceil(frame.width * scale)), height = Int(ceil(frame.height * scale))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.setFillColor(AnnotationColor.white.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: scale, y: -scale)
        ctx.translateBy(x: -frame.minX, y: -frame.minY)
        AnnotateRenderer.drawMarks(marks, unit: 1, in: ctx, scale: scale, baseIsFlipped: false)
        return ctx.makeImage()
    }
}

extension Annotation {
    /// A label belongs to the shape. Its contrast and center follow the fill and size of the shape.
    var labelColor: AnnotationColor {
        guard style.filled else { return .black }
        let fill = RGBAColor(red: style.color.red, green: style.color.green, blue: style.color.blue)
        let dark = AnnotationColor.black
        let ink = RGBAColor(red: dark.red, green: dark.green, blue: dark.blue)
        return ColorContrast(text: .white, background: fill).ratio > ColorContrast(text: ink, background: fill).ratio ? .white : .black
    }

    var label: NSAttributedString? {
        guard kind.supportsLabel, !text.isEmpty else { return nil }
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        return NSAttributedString(string: text, attributes: [
            .font: AnnotateGeometry.font(self, unit: 1),
            .foregroundColor: labelColor.nsColor,
            .paragraphStyle: paragraph,
        ])
    }

    /// Keep a label inside its shape, including the rounded ends of an ellipse.
    mutating func makeRoomForLabel() {
        guard let label else { return }
        let size = label.size()
        let extra: CGFloat = kind == .ellipse ? sqrt(2) : 1
        let width = max(box.width, (size.width + 20) * extra)
        let height = max(box.height, (size.height + 12) * extra)
        guard width > box.width || height > box.height else { return }
        let center = CGPoint(x: box.midX, y: box.midY)
        start = CGPoint(x: center.x - width / 2, y: center.y - height / 2)
        end = CGPoint(x: center.x + width / 2, y: center.y + height / 2)
    }
}
