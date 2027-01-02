import AppKit

extension AnnotationTool {
    /// Lines and pen strokes split into editable pieces. Keep pictures and privacy blurs intact.
    var supportsEraserMask: Bool {
        switch self {
        case .arrow, .rectangle, .ellipse, .text, .highlight, .step: true
        default: false
        }
    }
}

/// A hole in one annotation, relative to its origin. Drawing in an isolated layer lets the
/// original picture, guide dots and lower marks show through, including where cuts overlap.
struct AnnotationCut: Equatable, Codable {
    let from: CGPoint
    let to: CGPoint
    let radius: CGFloat
    let extent: CGSize

    /// Older cuts without a reference size keep their original position.
    let referenceSize: CGFloat?

    init(brush: AnnotationEraser, mark: Annotation, unit: CGFloat) {
        from = CGPoint(x: brush.start.x - mark.start.x, y: brush.start.y - mark.start.y)
        to = CGPoint(x: brush.end.x - mark.start.x, y: brush.end.y - mark.start.y)
        radius = brush.radius
        extent = CGSize(width: mark.end.x - mark.start.x, height: mark.end.y - mark.start.y)
        referenceSize = Self.size(of: mark, unit: unit)
    }

    var isValid: Bool {
        if let referenceSize, !(0.001...2e12).contains(referenceSize) { return false }
        return radius > 0 && [from.x, from.y, to.x, to.y, radius, extent.width, extent.height].allSatisfy { $0.isFinite && abs($0) <= 2e12 }
    }

    private static func size(of mark: Annotation, unit: CGFloat) -> CGFloat? {
        switch mark.kind {
        case .text: return mark.style.textSize * unit
        // A cut belongs to the badge, so renumbering must never fill it back in.
        case .step: return AnnotateGeometry.badgeRadius(mark, unit: unit)
        default: return nil
        }
    }

    /// Stretch a cut with a box and rotate it with a connector when its attached shapes move.
    private func transform(on mark: Annotation, unit: CGFloat) -> CGAffineTransform {
        let origin = CGAffineTransform(translationX: mark.start.x, y: mark.start.y)
        if let referenceSize, let size = Self.size(of: mark, unit: unit) {
            let scale = size / referenceSize
            return origin.scaledBy(x: scale, y: scale)
        }
        let x = mark.end.x - mark.start.x, y = mark.end.y - mark.start.y
        if mark.kind == .arrow {
            let length = hypot(extent.width, extent.height)
            guard length > 0.0001, hypot(x, y) > 0.0001 else { return origin }
            let angle = atan2(extent.height, extent.width)
            return origin.rotated(by: atan2(y, x)).scaledBy(x: hypot(x, y) / length, y: 1).rotated(by: -angle)
        }
        if mark.kind.isBox, abs(extent.width) > 0.0001, abs(extent.height) > 0.0001, x != 0, y != 0 {
            return origin.scaledBy(x: x / extent.width, y: y / extent.height)
        }
        return origin
    }

    func contains(_ point: CGPoint, on mark: Annotation, unit: CGFloat = 1) -> Bool {
        let local = point.applying(transform(on: mark, unit: unit).inverted())
        return AnnotateGeometry.distance(from: local, toSegment: from, to) <= radius
    }

    static func draw(_ mark: Annotation, unit: CGFloat, in context: CGContext, body: () -> Void) {
        guard let cuts = mark.cuts, !cuts.isEmpty else { return body() }
        context.saveGState()
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        body()
        context.setBlendMode(.clear)
        context.setLineCap(.round)
        for cut in cuts {
            context.saveGState()
            context.concatenate(cut.transform(on: mark, unit: unit))
            context.setLineWidth(2 * cut.radius)
            context.move(to: cut.from)
            context.addLine(to: cut.to)
            context.strokePath()
            context.restoreGState()
        }
        context.endTransparencyLayer()
        context.restoreGState()
    }
}

extension AnnotationCut {
    /// A series of small strokes can remove the last visible pixel without any single
    /// stroke covering the whole mark. Keep the mark if the check cannot be rendered.
    static func hasInk(_ mark: Annotation, unit: CGFloat) -> Bool {
        let area = AnnotateGeometry.bounds(of: mark, unit: unit)
        guard !area.isEmpty else { return false }
        if let cuts = mark.cuts, mark.kind != .text {
            let covered = cuts.reduce(CGRect.null) { result, cut in
                let bounds = AnnotateGeometry.rect(from: cut.from, to: cut.to).insetBy(dx: -cut.radius, dy: -cut.radius)
                return result.union(bounds.applying(cut.transform(on: mark, unit: unit)))
            }
            // A mask that cannot reach both ends cannot have emptied this mark.
            let required = mark.kind == .step ? area : mark.box
            if !covered.contains(required) { return true }
        }
        guard let sample = AnnotationInk(mark, unit: unit, area: area, scale: 4 / unit) else { return true }
        return sample.containsInk { _ in true }
    }
}

/// A bounded sample of the actual rendered ink, including glyphs, arrowheads and previous cuts.
private struct AnnotationInk {
    let context: CGContext
    let area: CGRect
    let scale: CGFloat

    init?(_ mark: Annotation, unit: CGFloat, area: CGRect, scale preferred: CGFloat) {
        self.area = area
        scale = min(preferred, 512 / max(area.width, area.height))
        let width = Int(ceil(area.width * scale)), height = Int(ceil(area.height * scale))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        self.context = context
        context.translateBy(x: 0, y: CGFloat(height))
        // Preserve fractional coverage of thin strokes even on a zoomed-out canvas.
        context.setShouldAntialias(true)
        context.scaleBy(x: scale, y: -scale)
        context.translateBy(x: -area.minX, y: -area.minY)
        var ink = mark
        ink.style.shadow = false
        AnnotateRenderer.drawMarks([ink], unit: unit, in: context, scale: scale, baseIsFlipped: false)
    }

    func containsInk(where matches: (CGPoint) -> Bool) -> Bool {
        guard let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { return false }
        let width = context.width
        for y in 0..<context.height {
            for x in 0..<width where pixels[(y * width + x) * 4 + 3] > 0 {
                let point = CGPoint(x: area.minX + (CGFloat(x) + 0.5) / scale, y: area.minY + (CGFloat(y) + 0.5) / scale)
                if matches(point) { return true }
            }
        }
        return false
    }
}

extension AnnotationEraser {
    func inkDistance(in mark: Annotation, unit: CGFloat) -> CGFloat? {
        let area = AnnotateGeometry.rect(from: start, to: end).insetBy(dx: -radius, dy: -radius)
        guard let sample = AnnotationInk(mark, unit: unit, area: area, scale: max(16 / radius, 2 / unit)) else { return nil }
        var nearest: CGFloat?
        let directHit = sample.containsInk { point in
            let gap = AnnotateGeometry.distance(from: point, toSegment: start, end)
            guard gap < (nearest ?? radius) else { return false }
            // Antialiased edges can tint a pixel whose center is inside an existing cut.
            guard mark.cuts?.contains(where: { $0.contains(point, on: mark, unit: unit) }) != true else { return false }
            if start != end || gap <= 1 / sample.scale { return true }
            nearest = gap
            return false
        }
        if directHit { return 0 }
        return nearest
    }
}
