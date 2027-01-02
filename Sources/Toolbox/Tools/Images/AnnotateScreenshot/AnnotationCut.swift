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

    init(brush: AnnotationEraser, mark: Annotation) {
        from = CGPoint(x: brush.start.x - mark.start.x, y: brush.start.y - mark.start.y)
        to = CGPoint(x: brush.end.x - mark.start.x, y: brush.end.y - mark.start.y)
        radius = brush.radius
        extent = CGSize(width: mark.end.x - mark.start.x, height: mark.end.y - mark.start.y)
    }

    var isValid: Bool {
        radius > 0 && [from.x, from.y, to.x, to.y, radius, extent.width, extent.height].allSatisfy { $0.isFinite && abs($0) <= 2e12 }
    }

    /// Stretch a cut with a box and rotate it with a connector when its attached shapes move.
    private func transform(on mark: Annotation) -> CGAffineTransform {
        let origin = CGAffineTransform(translationX: mark.start.x, y: mark.start.y)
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

    func contains(_ point: CGPoint, on mark: Annotation) -> Bool {
        let local = point.applying(transform(on: mark).inverted())
        return AnnotateGeometry.distance(from: local, toSegment: from, to) <= radius
    }

    static func draw(_ mark: Annotation, in context: CGContext, body: () -> Void) {
        guard let cuts = mark.cuts, !cuts.isEmpty else { return body() }
        context.saveGState()
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        body()
        context.setBlendMode(.clear)
        context.setLineCap(.round)
        for cut in cuts {
            context.saveGState()
            context.concatenate(cut.transform(on: mark))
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

extension AnnotationEraser {
    /// Sample only the brush neighborhood using the real glyphs, arrowheads, outlines and
    /// previous cuts. A bounding-box hit alone would erase empty space inside a shape or letter.
    func inkDistance(in mark: Annotation, unit: CGFloat) -> CGFloat? {
        let area = AnnotateGeometry.rect(from: start, to: end).insetBy(dx: -radius, dy: -radius)
        let scale = min(16 / radius, 512 / max(area.width, area.height))
        let width = Int(ceil(area.width * scale)), height = Int(ceil(area.height * scale))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        context.translateBy(x: 0, y: CGFloat(height))
        context.setShouldAntialias(false)
        context.scaleBy(x: scale, y: -scale)
        context.translateBy(x: -area.minX, y: -area.minY)
        var ink = mark
        ink.style.shadow = false
        AnnotateRenderer.drawMarks([ink], unit: unit, in: context, scale: scale, baseIsFlipped: false)
        var nearest: CGFloat?
        for y in 0..<height {
            for x in 0..<width where pixels[(y * width + x) * 4 + 3] > 0 {
                let point = CGPoint(x: area.minX + (CGFloat(x) + 0.5) / scale, y: area.minY + (CGFloat(y) + 0.5) / scale)
                let gap = AnnotateGeometry.distance(from: point, toSegment: start, end)
                guard gap < radius else { continue }
                if start != end || gap <= 1 / scale { return 0 }
                nearest = min(nearest ?? radius, gap)
            }
        }
        return nearest
    }
}
