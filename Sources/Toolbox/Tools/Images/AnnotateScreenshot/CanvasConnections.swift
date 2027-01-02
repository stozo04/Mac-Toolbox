import CoreGraphics
import Foundation

/// Attached ends remember shapes by ID. Recompute both ends from the centers so a box can move past
/// its neighbor without the arrow crossing through either label.
enum CanvasConnections {
    static func target(at point: CGPoint, among marks: [Annotation], tolerance: CGFloat, excluding id: UUID? = nil) -> Annotation? {
        marks.last { $0.kind.supportsLabel && $0.id != id && contains(point, in: $0, tolerance: tolerance) }
    }

    static func contains(_ point: CGPoint, in mark: Annotation, tolerance: CGFloat) -> Bool {
        if mark.cuts?.contains(where: { $0.contains(point, on: mark) }) == true { return false }
        let box = mark.box.insetBy(dx: -tolerance, dy: -tolerance)
        return mark.kind == .ellipse ? CGPath(ellipseIn: box, transform: nil).contains(point) : box.contains(point)
    }

    /// On creation both ends can snap. When dragging a grip, keep the opposite end's attachment.
    static func snap(_ arrow: Annotation, handle: AnnotateGeometry.Handle? = nil, among marks: [Annotation], tolerance: CGFloat) -> Annotation {
        var copy = arrow
        if handle != .end {
            copy.startShape = target(at: arrow.start, among: marks, tolerance: tolerance, excluding: copy.endShape)?.id
        }
        if handle != .start {
            copy.endShape = target(at: arrow.end, among: marks, tolerance: tolerance, excluding: copy.startShape)?.id
        }
        return resolved(copy, start: marks.first { $0.id == copy.startShape }, end: marks.first { $0.id == copy.endShape })
    }

    /// Called in the same undo step as moving, resizing or deleting a shape. A deleted shape leaves a free end.
    static func refresh(in marks: inout [Annotation], touching id: UUID? = nil) {
        let shapes = Dictionary(uniqueKeysWithValues: marks.filter { $0.kind.supportsLabel }.map { ($0.id, $0) })
        for index in marks.indices where marks[index].kind == .arrow {
            let arrow = marks[index]
            guard id == nil || arrow.startShape == id || arrow.endShape == id else { continue }
            marks[index] = resolved(arrow, start: arrow.startShape.flatMap { shapes[$0] }, end: arrow.endShape.flatMap { shapes[$0] })
        }
    }

    private static func resolved(_ arrow: Annotation, start: Annotation?, end: Annotation?) -> Annotation {
        var result = arrow
        result.startShape = start?.id
        result.endShape = end?.id
        if let start { result.start = edge(of: start, toward: end.map(center) ?? arrow.end) }
        if let end { result.end = edge(of: end, toward: start.map(center) ?? arrow.start) }
        return result
    }

    private static func center(of shape: Annotation) -> CGPoint { CGPoint(x: shape.box.midX, y: shape.box.midY) }

    /// Intersect the ray from the center with the rectangle or ellipse boundary.
    private static func edge(of shape: Annotation, toward other: CGPoint) -> CGPoint {
        let center = center(of: shape)
        let dx = other.x - center.x, dy = other.y - center.y
        let rx = max(0.5, shape.box.width / 2), ry = max(0.5, shape.box.height / 2)
        let distance = shape.kind == .ellipse ? hypot(dx / rx, dy / ry) : max(abs(dx / rx), abs(dy / ry))
        guard distance > 0 else { return center }
        return CGPoint(x: center.x + dx / distance, y: center.y + dy / distance)
    }
}
