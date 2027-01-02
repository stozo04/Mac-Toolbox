import AppKit
import XCTest
@testable import Toolbox

final class AnnotationEraserTests: XCTestCase {
    private let black = AnnotationStyle(color: .black, width: 4, shadow: false, filled: true)

    @MainActor func testCursorKeepsItsPinkEraserInBothAppearances() throws {
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            let appearance = try XCTUnwrap(NSAppearance(named: name))
            var data: Data?
            appearance.performAsCurrentDrawingAppearance {
                data = AnnotationEraser.cursor(diameter: 16).image.tiffRepresentation
            }
            let bitmap = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(data)))
            let pixels = try RGBAPixels(XCTUnwrap(bitmap.cgImage), space: XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)), alpha: .premultipliedLast)
            var pink = 0
            for y in 0..<pixels.height {
                for x in 0..<pixels.width {
                    let p = try pixels.components(x, y)
                    if p.r > 200, p.g < 130, p.b > 100, p.b < 190, p.a > 200 { pink += 1 }
                }
            }
            XCTAssertGreaterThan(pink, 10, name.rawValue)
        }
    }

    @MainActor func testHoverPreviewsTheClickButLeavesHistoryAndExportAlone() throws {
        let model = AnnotateScreenshotModel()
        model.startCanvas()
        let frame = CGRect(x: 0, y: 0, width: 400, height: 300)
        let window = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
        let view = AnnotateCanvasView(model: model)
        view.frame = frame
        window.contentView = view
        defer { window.contentView = nil }
        let box = Annotation(kind: .rectangle, start: CGPoint(x: -60, y: -50), end: CGPoint(x: 60, y: 50), style: black)
        model.add(box)
        model.setTool(.eraser)
        let revision = model.revision
        func mouse(_ type: NSEvent.EventType, x: CGFloat = 200) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: 150), modifierFlags: [], timestamp: 0,
                                           windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        view.mouseMoved(with: try mouse(.mouseMoved))
        let eraser = AnnotationEraser.cursor(diameter: model.eraserSize)
        XCTAssertEqual(NSCursor.current.hotSpot, eraser.hotSpot)
        XCTAssertEqual(NSCursor.current.image.size, eraser.image.size)
        let preview = view.visibleMarks
        XCTAssertNotEqual(preview, [box])
        model.canvas?.spaceDown = true
        XCTAssertEqual(view.visibleMarks, [box])
        model.canvas?.spaceDown = false
        XCTAssertEqual(view.visibleMarks, preview)
        XCTAssertEqual(model.annotations, [box])
        XCTAssertEqual(model.revision, revision)
        XCTAssertFalse(model.canUndo)
        let export = try RGBAPixels(XCTUnwrap(model.rendered()), alpha: .premultipliedLast)
        XCTAssertLessThan(try export.components(export.width / 2, export.height / 2).r, 40)
        let pixels = try RGBAPixels(XCTUnwrap(BlankCanvas.render(preview)), alpha: .premultipliedLast)
        XCTAssertEqual(try pixels.components(pixels.width / 2, pixels.height / 2).r, 255)
        XCTAssertLessThan(try pixels.components(pixels.width / 2 + 30, pixels.height / 2).r, 40)
        view.mouseMoved(with: try mouse(.mouseMoved, x: 300))
        XCTAssertEqual(view.visibleMarks, [box])
        view.mouseMoved(with: try mouse(.mouseMoved))
        view.mouseDown(with: try mouse(.leftMouseDown))
        view.mouseUp(with: try mouse(.leftMouseUp))
        XCTAssertEqual(model.annotations, preview)
        model.undo()
        XCTAssertEqual(model.annotations, [box])
        XCTAssertTrue(model.canRedo)
    }

    func testCutsOnOtherMarksPreserveTheirIdentityAndFollowThemAfterSaveAndMove() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let brush = AnnotationEraser(start: CGPoint(x: -80, y: 0), end: CGPoint(x: 80, y: 0), radius: 4)
        var marks: [Annotation] = []
        for kind in [AnnotationTool.arrow, .rectangle, .ellipse, .text, .highlight, .step] {
            var mark = Annotation(kind: kind, start: CGPoint(x: -50, y: -30), end: CGPoint(x: 50, y: 30), style: black)
            if kind == .step { mark.start = .zero }
            if kind == .text { mark.text = "Sample"; mark.start.y = -16 }
            let cut = try XCTUnwrap(brush.cutting(mark, unit: 1)?.first, kind.label)
            XCTAssertEqual(cut.id, mark.id)
            XCTAssertEqual(cut.kind, kind)
            XCTAssertEqual(cut.text, mark.text)
            let moved = AnnotateGeometry.moved(cut, by: CGSize(width: 0, height: 64))
            let mask = try XCTUnwrap(moved.cuts?.first)
            XCTAssertTrue(mask.contains(CGPoint(x: 0, y: 64), on: moved))
            XCTAssertFalse(mask.contains(.zero, on: moved))
            marks.append(moved)
        }
        let file = CanvasFile(showsGrid: true, marks: marks)
        XCTAssertEqual(try CanvasFile.read(file.save(name: "Cuts", into: folder)).marks, marks)
    }

    func testCompletelyCoveredShapesDetachTheirArrowsAndStepsCloseTheGap() throws {
        let brush = AnnotationEraser(start: .zero, end: .zero, radius: 30)
        let box = Annotation(kind: .rectangle, start: CGPoint(x: -5, y: -5), end: CGPoint(x: 5, y: 5), style: black)
        let arrow = Annotation(kind: .arrow, start: CGPoint(x: 5, y: 0), end: CGPoint(x: 100, y: 0), style: black, startShape: box.id)
        var shapes = [arrow, box]
        _ = brush.apply(to: &shapes, unit: 1)
        XCTAssertEqual(shapes.count, 1)
        XCTAssertNil(try XCTUnwrap(shapes.first).startShape)
        let step = Annotation(kind: .step, start: .zero, end: .zero, style: black)
        var steps = [step, Annotation(kind: .step, start: CGPoint(x: 80, y: 0), end: .zero, number: 2, style: black)]
        _ = brush.apply(to: &steps, unit: 1)
        XCTAssertEqual(steps.map(\.number), [1])
    }

    @MainActor func testUndoDuringAnEmptyEraserPressStillUndoesTheLastEdit() {
        let m = AnnotateScreenshotModel()
        m.startCanvas()
        let line = Annotation(kind: .line, start: .zero, end: CGPoint(x: 60, y: 40), style: black)
        m.perform { m.add(line) }
        m.setTool(.eraser)
        m.beginEdit()
        let drag = m.erase(to: CGPoint(x: 160, y: 150), radius: 8)
        m.undo()
        m.erase(to: line.end, radius: 8, continuing: drag)
        m.endEdit()
        XCTAssertTrue(m.annotations.isEmpty)
        m.redo()
        XCTAssertEqual(m.annotations, [line])
    }

    func testSeveralCutsRemoveEmptyMarksAndUpdateAttachmentsAndNumbering() throws {
        let step = Annotation(kind: .step, start: .zero, end: .zero, style: black)
        let next = Annotation(kind: .step, start: CGPoint(x: 80, y: 0), end: .zero, number: 2, style: black)
        let box = Annotation(kind: .rectangle, start: CGPoint(x: -16, y: -16), end: CGPoint(x: 16, y: 16), style: black)
        let arrow = Annotation(kind: .arrow, start: CGPoint(x: 16, y: 0), end: CGPoint(x: 100, y: 0), style: black, startShape: box.id)
        var steps = [step, next]
        var shapes = [arrow, box]
        for x: CGFloat in [-8, 8] {
            let brush = AnnotationEraser(start: CGPoint(x: x, y: -24), end: CGPoint(x: x, y: 24), radius: 10)
            _ = brush.apply(to: &steps, unit: 1)
            _ = brush.apply(to: &shapes, unit: 1)
            if x < 0 {
                XCTAssertEqual(steps.count, 2)
                XCTAssertEqual(shapes.count, 2)
            }
        }
        XCTAssertEqual(steps.map(\.id), [next.id])
        XCTAssertEqual(steps.first?.number, 1)
        XCTAssertEqual(shapes.map(\.id), [arrow.id])
        XCTAssertNil(try XCTUnwrap(shapes.first).startShape)
    }

    func testErasingBothHalvesOfAnArrowRemovesItFromExportBounds() throws {
        let arrow = Annotation(kind: .arrow, start: CGPoint(x: -80, y: 0), end: CGPoint(x: 80, y: 0), style: black)
        let left = AnnotationEraser(start: arrow.start, end: .zero, radius: 16)
        let right = AnnotationEraser(start: .zero, end: arrow.end, radius: 16)
        let half = try XCTUnwrap(left.cutting(arrow, unit: 1)?.first)
        XCTAssertEqual(right.cutting(half, unit: 1), [])
    }

    func testThinOutlineIsErasableAtLowZoom() throws {
        var box = Annotation(kind: .rectangle, start: .zero, end: CGPoint(x: 2000, y: 2000), style: black)
        box.style.width = 1
        box.style.filled = false
        let point = CGPoint(x: 1000, y: 9)
        let brush = AnnotationEraser(start: point, end: point, radius: 600)
        let cut = try XCTUnwrap(brush.cutting(box, unit: 1)?.first)
        XCTAssertFalse(AnnotateGeometry.hit(cut, at: CGPoint(x: 1000, y: 0), tolerance: 0, unit: 1))
        XCTAssertTrue(AnnotateGeometry.hit(cut, at: CGPoint(x: 50, y: 0), tolerance: 0, unit: 1))
        let highlight = Annotation(kind: .highlight, start: CGPoint(x: 0, y: -2), end: CGPoint(x: 2000, y: 2), style: black)
        XCTAssertNotNil(brush.cutting(highlight, unit: 1))
    }

    func testTextAndBadgeCutsScaleWithTheMarkAndSurviveRenumbering() throws {
        let point = CGPoint(x: 8, y: 0)
        let brush = AnnotationEraser(start: point, end: point, radius: 2)
        var badge = Annotation(kind: .step, start: .zero, end: .zero, number: 10, style: black)
        badge = try XCTUnwrap(brush.cutting(badge, unit: 1)?.first)
        var steps = [badge]
        Annotation.renumberSteps(in: &steps)
        badge = try XCTUnwrap(steps.first)
        XCTAssertEqual(badge.number, 1)
        XCTAssertFalse(AnnotateGeometry.hit(badge, at: point, tolerance: 0, unit: 1))
        badge.style.width = 12
        XCTAssertFalse(AnnotateGeometry.hit(badge, at: CGPoint(x: 18, y: 0), tolerance: 0, unit: 1))
        XCTAssertTrue(AnnotateGeometry.hit(badge, at: point, tolerance: 0, unit: 1))

        var text = Annotation(kind: .text, start: .zero, end: .zero, text: "Sample", style: black)
        let line = AnnotationEraser(start: CGPoint(x: 10, y: 0), end: CGPoint(x: 10, y: 36), radius: 2)
        text = try XCTUnwrap(line.cutting(text, unit: 1)?.first)
        text.style.textSize *= 2
        let cut = try XCTUnwrap(text.cuts?.first)
        XCTAssertTrue(cut.contains(CGPoint(x: 20, y: 32), on: text))
        XCTAssertFalse(cut.contains(CGPoint(x: 10, y: 16), on: text))
    }

    func testEmptyOutlinesAndExistingHolesLetTheBrushReachInkBelow() throws {
        let brush = AnnotationEraser(start: .zero, end: .zero, radius: 10)
        var box = Annotation(kind: .rectangle, start: CGPoint(x: -40, y: -40), end: CGPoint(x: 40, y: 40), style: black)
        let line = Annotation(kind: .line, start: CGPoint(x: -60, y: 0), end: CGPoint(x: 60, y: 0), style: black)
        var marks = [line, box]
        _ = brush.apply(to: &marks, unit: 1)
        XCTAssertEqual(marks.first, line)
        let cut = try XCTUnwrap(marks.last)
        XCTAssertNotNil(cut.cuts)
        _ = brush.apply(to: &marks, unit: 1)
        XCTAssertEqual(marks.map(\.kind), [.line, .line, .rectangle])
        XCTAssertEqual(marks.last, cut)
        box.style.filled = false
        XCTAssertNil(brush.cutting(box, unit: 1))
        for kind in [AnnotationTool.blur, .image] {
            box.kind = kind
            XCTAssertNil(brush.cutting(box, unit: 1))
        }
    }
}
