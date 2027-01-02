import AppKit

/// The round brush swept between consecutive mouse events, in document coordinates.
struct AnnotationEraser {
    struct Drag {
        let last: CGPoint
        /// nil sweeps across all strokes. An empty set means the starting stroke is gone.
        let targetIDs: Set<UUID>?
    }

    let start: CGPoint
    let end: CGPoint
    let radius: CGFloat

    @MainActor final class Cursor {
        private var cached: (size: CGFloat, cursor: NSCursor)?

        func forSize(_ size: CGFloat) -> NSCursor {
            if let cached, cached.size == size { return cached.cursor }
            let cursor = AnnotationEraser.cursor(diameter: size)
            cached = (size, cursor)
            return cursor
        }
    }

    /// Keep the eraser symbol beside the ring so it never obscures the proposed cut.
    @MainActor static func cursor(diameter: CGFloat) -> NSCursor {
        let center = diameter / 2 + 2
        let iconCenter = center + (diameter / 2 + 12) / sqrt(2)
        let side = max(diameter + 4, iconCenter + 11)
        let symbol = NSImage(systemSymbolName: "eraser.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(paletteColors: [NSColor(Theme.eraserPink)]))
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { _ in
            let ring = NSBezierPath(ovalIn: CGRect(x: 2, y: 2, width: diameter, height: diameter))
            AnnotationColor.white.nsColor.setStroke()
            ring.lineWidth = 3
            ring.stroke()
            AnnotationColor.black.nsColor.setStroke()
            ring.lineWidth = 1
            ring.stroke()
            let badge = CGRect(x: iconCenter - 10, y: iconCenter - 10, width: 20, height: 20)
            AnnotationColor.white.nsColor.setFill()
            NSBezierPath(ovalIn: badge).fill()
            NSBezierPath(ovalIn: badge).stroke()
            symbol?.draw(in: badge.insetBy(dx: 3, dy: 3))
            return true
        }
        return NSCursor(image: image, hotSpot: CGPoint(x: center, y: side - center))
    }

    /// Hover uses the same operation on a temporary copy. Only mouse-down and drag commit it.
    func apply(to marks: inout [Annotation], unit: CGFloat, continuing drag: Drag? = nil) -> Drag {
        var ids = drag?.targetIDs
        if drag == nil, let hit = closestStroke(in: marks, unit: unit) { ids = [hit] }
        // Work backwards so split pieces retain their layer and earlier indices stay valid.
        for index in marks.indices.reversed() {
            let mark = marks[index]
            if let ids, !ids.contains(mark.id) { continue }
            guard let pieces = cutting(mark, unit: unit) else { continue }
            marks.replaceSubrange(index...index, with: pieces)
            if pieces.isEmpty {
                if mark.kind == .step { Annotation.renumberSteps(in: &marks) }
                if mark.kind.supportsLabel { CanvasConnections.refresh(in: &marks, touching: mark.id) }
            }
            ids?.remove(mark.id)
            ids?.formUnion(pieces.map(\.id))
        }
        return Drag(last: end, targetIDs: ids)
    }

    /// Favor the ink under the pointer over a neighboring line under the rim. Topmost wins ties.
    private func closestStroke(in marks: [Annotation], unit: CGFloat) -> UUID? {
        var closest: UUID?
        var best = radius
        for mark in marks.reversed() where overlapsBounds(of: mark, unit: unit) {
            if mark.kind.supportsEraserMask {
                guard let gap = inkDistance(in: mark, unit: unit) else { continue }
                if gap == 0 { return mark.id }
                if gap < best { best = gap; closest = mark.id }
                continue
            }
            let points = centerline(of: mark, unit: unit)
            guard let first = points.first else { continue }
            var distance = hypot(first.x - start.x, first.y - start.y)
            for (a, b) in zip(points, points.dropFirst()) {
                distance = min(distance, AnnotateGeometry.distance(from: start, toSegment: a, b))
            }
            let gap = distance - AnnotateGeometry.lineWidth(mark, unit: unit) / 2
            if gap <= 0 { return mark.id }
            if gap < best { best = gap; closest = mark.id }
        }
        return closest
    }

    private func overlapsBounds(of mark: Annotation, unit: CGFloat) -> Bool {
        guard mark.kind == .line || mark.kind == .pen || mark.kind.supportsEraserMask else { return false }
        let area = AnnotateGeometry.rect(from: start, to: end).insetBy(dx: -radius, dy: -radius)
        return area.intersects(AnnotateGeometry.bounds(of: mark, unit: unit))
    }

    /// A miss returns nil. An empty array removes the stroke entirely.
    func cutting(_ mark: Annotation, unit: CGFloat) -> [Annotation]? {
        guard overlapsBounds(of: mark, unit: unit) else { return nil }
        if mark.kind.supportsEraserMask {
            guard inkDistance(in: mark, unit: unit) != nil else { return nil }
            if covers(mark, unit: unit) { return [] }
            var copy = mark
            if copy.cuts == nil { copy.cuts = [] }
            copy.cuts?.append(AnnotationCut(brush: self, mark: mark, unit: unit))
            return AnnotationCut.hasInk(copy, unit: unit) ? [copy] : []
        }

        // Leave room for the round cap that the renderer adds at each new end.
        let reach = radius + AnnotateGeometry.lineWidth(mark, unit: unit) / 2
        let points = centerline(of: mark, unit: unit)
        guard let first = points.first else { return nil }
        if points.count == 1 || (mark.kind == .line && mark.start == mark.end) {
            return AnnotateGeometry.distance(from: first, toSegment: start, end) < reach ? [] : nil
        }

        var pieces: [Annotation] = []
        var run = [first]
        var changed = false
        func finishRun() {
            guard run.count >= 2, let first = run.first, let last = run.last else { return }
            var piece = mark
            if !pieces.isEmpty { piece.id = UUID() }
            piece.start = first
            piece.end = last
            if piece.kind == .pen {
                piece.points = run
                piece.penIsPolyline = true
            }
            pieces.append(piece)
        }

        for (a, b) in zip(points, points.dropFirst()) where a != b {
            guard let cut = intersection(from: a, to: b, reach: reach) else {
                if run.isEmpty { run.append(a) }
                run.append(b)
                continue
            }
            changed = true
            if cut.entry != a { run.append(cut.entry) }
            finishRun()
            run = cut.exit == b ? [] : [cut.exit, b]
        }
        guard changed else { return nil }
        finishRun()
        return pieces
    }

    /// Fully covered objects must leave the drawing, including its export bounds and step count.
    private func covers(_ mark: Annotation, unit: CGFloat) -> Bool {
        let box = AnnotateGeometry.bounds(of: mark, unit: unit)
        if mark.kind == .step {
            return AnnotateGeometry.distance(from: mark.start, toSegment: start, end) + box.width / 2 <= radius
        }
        return AnnotateGeometry.handles(of: box).allSatisfy {
            AnnotateGeometry.distance(from: $0.point, toSegment: start, end) <= radius
        }
    }

    private func centerline(of mark: Annotation, unit: CGFloat) -> [CGPoint] {
        if mark.kind == .line { return [mark.start, mark.end] }
        if mark.penIsPolyline == true || mark.points.count < 3 { return mark.points }
        // Flatten once. Applying the pen's smoothing again after each cut would distort distant bends.
        var result: [CGPoint] = []
        AnnotateGeometry.penPath(mark).flattened(threshold: 0.05 * unit).applyWithBlock { element in
            result.append(element.pointee.points.pointee)
        }
        return result
    }

    /// Align the stroke with the x axis. The brush is a convex capsule, so its two round ends
    /// and two straight sides cut out at most one interval, even on a very fast drag.
    private func intersection(from a: CGPoint, to b: CGPoint, reach: CGFloat) -> (entry: CGPoint, exit: CGPoint)? {
        let length = hypot(b.x - a.x, b.y - a.y)
        let ux = (b.x - a.x) / length, uy = (b.y - a.y) / length
        func local(_ p: CGPoint) -> CGPoint {
            let x = p.x - a.x, y = p.y - a.y
            return CGPoint(x: x * ux + y * uy, y: y * ux - x * uy)
        }
        let p = local(start), q = local(end)
        var lower = length, upper: CGFloat = 0
        func include(_ x: CGFloat) {
            lower = max(0, min(lower, x))
            upper = min(length, max(upper, x))
        }
        for cap in [p, q] where abs(cap.y) < reach {
            let half = sqrt(reach * reach - cap.y * cap.y)
            include(cap.x - half)
            include(cap.x + half)
        }
        let dx = q.x - p.x, dy = q.y - p.y
        if dy != 0 {
            let offset = reach / hypot(dx, dy)
            for side in [-offset, offset] {
                let t = -(p.y + side * dx) / dy
                if (0...1).contains(t) { include(p.x - side * dy + t * dx) }
            }
        }
        guard upper - lower > 0.000_001 else { return nil }
        let entry = lower == 0 ? a : CGPoint(x: a.x + lower * ux, y: a.y + lower * uy)
        let exit = upper == length ? b : CGPoint(x: a.x + upper * ux, y: a.y + upper * uy)
        return (entry, exit)
    }
}
