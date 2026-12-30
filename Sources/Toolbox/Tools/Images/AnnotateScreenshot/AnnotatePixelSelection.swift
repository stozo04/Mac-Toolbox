import AppKit
import CoreGraphics

/// The region picked with Rectangle Select or Free-Form Select, in image pixels (origin at top left).
enum PixelSelectionShape: Equatable {
    case rectangle(CGRect)
    case freeform([CGPoint])

    var bounds: CGRect {
        switch self {
        case .rectangle(let rect):
            return rect.standardized
        case .freeform(let points):
            guard let first = points.first else { return .zero }
            return points.dropFirst().reduce(CGRect(origin: first, size: .zero)) {
                $0.union(CGRect(origin: $1, size: .zero))
            }
        }
    }

    func translated(by offset: CGSize) -> PixelSelectionShape {
        switch self {
        case .rectangle(let rect):
            return .rectangle(rect.offsetBy(dx: offset.width, dy: offset.height))
        case .freeform(let points):
            return .freeform(points.map { CGPoint(x: $0.x + offset.width, y: $0.y + offset.height) })
        }
    }

    func cgPath(offset: CGSize = .zero) -> CGPath {
        let path = CGMutablePath()
        switch self {
        case .rectangle(let rect):
            path.addRect(rect.standardized.offsetBy(dx: offset.width, dy: offset.height))
        case .freeform(let points):
            guard let first = points.first else { return path }
            path.move(to: CGPoint(x: first.x + offset.width, y: first.y + offset.height))
            for point in points.dropFirst() {
                path.addLine(to: CGPoint(x: point.x + offset.width, y: point.y + offset.height))
            }
            path.closeSubpath()
        }
        return path
    }

    func contains(_ point: CGPoint) -> Bool {
        switch self {
        case .rectangle(let rect):
            return rect.standardized.contains(point)
        case .freeform(let points):
            guard points.count >= 3 else { return false }
            return cgPath().contains(point, using: .winding)
        }
    }

    /// Integral pixel bounds clamped inside an image of `size`.
    func pixelBounds(clampedTo size: CGSize) -> CGRect {
        let full = CGRect(origin: .zero, size: size)
        return bounds.integral.intersection(full)
    }
}

/// An active MS Paint-style pixel selection on the canvas.
/// Before the user drags or pastes it, `floatingImage` is nil and the selection simply marks a region.
/// Once lifted (dragged) or pasted, `floatingImage` holds the cutout pixels drawn at `currentBounds.origin`.
struct PixelSelection: Equatable {
    var shape: PixelSelectionShape
    var offset: CGSize = .zero
    var floatingImage: CGImage?
    /// Top-left origin of `floatingImage` before `offset` is applied (in image pixels).
    var floatingOrigin: CGPoint?

    var currentShape: PixelSelectionShape { shape.translated(by: offset) }
    var currentBounds: CGRect { currentShape.bounds }
    var currentFloatingOrigin: CGPoint {
        let base = floatingOrigin ?? shape.bounds.origin
        return CGPoint(x: base.x + offset.width, y: base.y + offset.height)
    }
    var isFloating: Bool { floatingImage != nil }

    static func == (lhs: PixelSelection, rhs: PixelSelection) -> Bool {
        lhs.shape == rhs.shape && lhs.offset == rhs.offset && lhs.floatingOrigin == rhs.floatingOrigin && lhs.floatingImage === rhs.floatingImage
    }
}

/// Raster operations behind Rectangle Select and Free-Form Select: extract, erase to white, and stamp down.
enum AnnotatePixelOps {
    /// Marks clipboard data copied or cut from a pixel selection so ⌘V onto an open canvas pastes it as a floating cutout.
    static let selectionPasteboardType = NSPasteboard.PasteboardType("com.toolbox.annotate.pixelSelection")

    private static let white = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)

    /// Copies the pixels inside `shape` from `source`. Rectangle selections crop losslessly; free-form selections
    /// return a tight bounding box with transparent pixels outside the polygon.
    static func extract(from source: CGImage, shape: PixelSelectionShape) -> CGImage? {
        let size = CGSize(width: source.width, height: source.height)
        let crop = shape.pixelBounds(clampedTo: size)
        guard crop.width >= 1, crop.height >= 1 else { return nil }

        switch shape {
        case .rectangle:
            return source.cropping(to: crop)
        case .freeform(let points):
            guard points.count >= 3,
                  let ctx = makeContext(width: Int(crop.width), height: Int(crop.height), matching: source) else { return nil }
            ctx.translateBy(x: 0, y: crop.height)
            ctx.scaleBy(x: 1, y: -1)
            ctx.translateBy(x: -crop.minX, y: -crop.minY)
            ctx.addPath(shape.cgPath())
            ctx.clip()
            drawUpright(source, in: CGRect(origin: .zero, size: size), ctx)
            return ctx.makeImage()
        }
    }

    /// Fills `shape` on `source` with `fillColor` (solid white, matching MS Paint).
    static func erase(shape: PixelSelectionShape, in source: CGImage, fillColor: CGColor? = nil) -> CGImage? {
        let size = CGSize(width: source.width, height: source.height)
        guard !shape.pixelBounds(clampedTo: size).isEmpty,
              let ctx = makeContext(width: source.width, height: source.height, matching: source) else { return nil }
        ctx.translateBy(x: 0, y: size.height)
        ctx.scaleBy(x: 1, y: -1)
        drawUpright(source, in: CGRect(origin: .zero, size: size), ctx)
        ctx.addPath(shape.cgPath())
        ctx.setFillColor(fillColor ?? white)
        ctx.fillPath()
        return ctx.makeImage()
    }

    /// Stamps `floating` onto `base` at `origin` (in image pixels, top-left origin).
    static func stamp(_ floating: CGImage, at origin: CGPoint, onto base: CGImage) -> CGImage? {
        let size = CGSize(width: base.width, height: base.height)
        guard let ctx = makeContext(width: base.width, height: base.height, matching: base) else { return nil }
        ctx.translateBy(x: 0, y: size.height)
        ctx.scaleBy(x: 1, y: -1)
        drawUpright(base, in: CGRect(origin: .zero, size: size), ctx)
        let target = CGRect(x: origin.x.rounded(), y: origin.y.rounded(), width: CGFloat(floating.width), height: CGFloat(floating.height))
        drawUpright(floating, in: target, ctx)
        return ctx.makeImage()
    }

    private static func makeContext(width: Int, height: Int, matching source: CGImage) -> CGContext? {
        guard width >= 1, height >= 1 else { return nil }
        let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
        let own = source.colorSpace.flatMap { $0.model == .rgb ? $0 : nil }
        let info = CGImageAlphaInfo.premultipliedLast.rawValue
        return [own, sRGB].compactMap { $0 }.lazy.compactMap {
            CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: $0, bitmapInfo: info)
        }.first
    }

    private static func drawUpright(_ image: CGImage, in rect: CGRect, _ ctx: CGContext) {
        ctx.saveGState()
        ctx.translateBy(x: rect.minX, y: rect.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(image, in: CGRect(origin: .zero, size: rect.size))
        ctx.restoreGState()
    }
}

extension AnnotateScreenshotModel {
    func setPixelSelection(_ shape: PixelSelectionShape?) {
        guard document?.image != nil else { return }
        commitPixelSelection()
        pixelSelection = shape.map { PixelSelection(shape: $0) }
        touch()
    }

    /// Lifts an in-place selection off the image, leaving solid white behind (classic MS Paint behavior).
    func beginMovingPixelSelection() {
        guard let doc = document, let image = doc.image, var sel = pixelSelection, !sel.isFloating else { return }
        guard let cutout = AnnotatePixelOps.extract(from: image, shape: sel.shape),
              let erased = AnnotatePixelOps.erase(shape: sel.shape, in: image) else { return }
        record(doc)
        updateImage(erased)
        let origin = sel.shape.pixelBounds(clampedTo: doc.size).origin
        sel.floatingImage = cutout
        sel.floatingOrigin = origin
        pixelSelection = sel
        touch()
    }

    func movePixelSelection(toOffset offset: CGSize) {
        guard pixelSelection != nil else { return }
        pixelSelection?.offset = offset
        touch()
    }

    func nudgePixelSelection(_ dx: CGFloat, _ dy: CGFloat) {
        guard pixelSelection != nil else { return }
        beginMovingPixelSelection()
        pixelSelection?.offset.width += dx
        pixelSelection?.offset.height += dy
        touch()
    }

    /// Stamps any floating cutout onto the base image and clears the selection marquee.
    func commitPixelSelection() {
        guard let sel = pixelSelection else { return }
        if let floating = sel.floatingImage, let image = document?.image,
           let stamped = AnnotatePixelOps.stamp(floating, at: sel.currentFloatingOrigin, onto: image) {
            updateImage(stamped)
        }
        pixelSelection = nil
        touch()
    }

    @discardableResult
    func copyPixelSelection(to pasteboard: NSPasteboard = .general) -> Bool {
        guard let sel = pixelSelection else { return false }
        let cutout: CGImage?
        if let floating = sel.floatingImage {
            cutout = floating
        } else {
            guard let image = document?.image else { return false }
            cutout = AnnotatePixelOps.extract(from: image, shape: sel.currentShape)
        }
        guard let cutout, let png = try? AnnotateScreenshot.encode(cutout, as: .png, quality: 1) else { return false }
        pasteboard.clearContents()
        guard pasteboard.setData(png, forType: .png) else { return false }
        if let tiff = NSBitmapImageRep(cgImage: cutout).tiffRepresentation {
            pasteboard.setData(tiff, forType: .tiff)
        }
        pasteboard.setString("1", forType: AnnotatePixelOps.selectionPasteboardType)
        markCopied()
        Log.info("Pixel selection copied", category: "annotate-screenshot", ["size": "\(cutout.width)x\(cutout.height)"])
        return true
    }

    @discardableResult
    func cutPixelSelection(to pasteboard: NSPasteboard = .general) -> Bool {
        guard let doc = document, let image = doc.image, let sel = pixelSelection else { return false }
        guard copyPixelSelection(to: pasteboard) else { return false }
        if sel.isFloating {
            pixelSelection = nil
            touch()
            return true
        }
        guard let erased = AnnotatePixelOps.erase(shape: sel.currentShape, in: image) else { return false }
        record(doc)
        updateImage(erased)
        pixelSelection = nil
        touch()
        return true
    }

    func deletePixelSelection() {
        guard let doc = document, let image = doc.image, let sel = pixelSelection else { return }
        if sel.isFloating {
            pixelSelection = nil
            touch()
            return
        }
        guard let erased = AnnotatePixelOps.erase(shape: sel.currentShape, in: image) else { return }
        record(doc)
        updateImage(erased)
        pixelSelection = nil
        touch()
    }

    func deleteSelectionOrAnnotation() {
        if hasPixelSelection {
            deletePixelSelection()
        } else {
            deleteSelected()
        }
    }

    @discardableResult
    func pastePixelSelection(from pasteboard: NSPasteboard = .general) -> Bool {
        guard let found = AnnotateScreenshot.image(from: pasteboard) else { return false }
        commitEditing()
        commitPixelSelection()
        guard let doc = document, doc.image != nil else { return false }
        record(doc)
        let width = CGFloat(found.image.width), height = CGFloat(found.image.height)
        let origin = CGPoint(
            x: max(0, ((doc.size.width - width) / 2).rounded()),
            y: max(0, ((doc.size.height - height) / 2).rounded())
        )
        let rect = CGRect(origin: origin, size: CGSize(width: width, height: height))
        selectPixelToolIfNeeded()
        pixelSelection = PixelSelection(shape: .rectangle(rect), floatingImage: found.image, floatingOrigin: origin)
        clearNotice()
        touch()
        return true
    }
}
