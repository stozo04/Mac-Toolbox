import AppKit
import ImageIO
import XCTest
@testable import Toolbox

final class AnnotateBlankCanvasTests: XCTestCase {
    private func scratchFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("canvas-\(UUID())")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func picture() throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: 160, height: 80, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(AnnotationColor.blue.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 160, height: 80))
        context.setFillColor(AnnotationColor.red.cgColor)
        context.fill(CGRect(x: 0, y: 40, width: 160, height: 40))
        return try XCTUnwrap(context.makeImage())
    }

    private func mark(_ kind: AnnotationTool, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> Annotation {
        Annotation(kind: kind, start: CGPoint(x: x, y: y), end: CGPoint(x: x + width, y: y + height),
                   style: AnnotationStyle(color: .black, width: 2, shadow: false, textSize: 18))
    }

    @MainActor func testStartWithoutAScreenshotAndKeepPixelToolsOnScreenshots() throws {
        let model = AnnotateScreenshotModel()
        model.startCanvas()
        XCTAssertTrue(model.isCanvas)
        XCTAssertNil(model.document?.image)
        XCTAssertEqual(model.tool, .rectangle)
        XCTAssertEqual(model.unit, 1)
        XCTAssertEqual(model.canvas?.viewport.showsGrid, true)
        XCTAssertFalse(model.canExport)
        XCTAssertNil(model.rendered())
        model.requestExport()
        XCTAssertFalse(model.showExport)
        for tool in [AnnotationTool.freeformSelect, .rectSelect, .crop, .blur] {
            model.setTool(tool)
            XCTAssertEqual(model.tool, .rectangle)
        }
        model.setPixelSelection(.rectangle(CGRect(x: 1, y: 1, width: 10, height: 10)))
        XCTAssertFalse(model.hasPixelSelection)
        model.close()
        XCTAssertFalse(model.hasDocument)
        model.open(image: try picture())
        model.setTool(.image)
        XCTAssertEqual(model.tool, .arrow)
        model.setTool(.crop)
        XCTAssertTrue(model.isCropping)
        model.startCanvas()
        model.undo()
        XCTAssertNotNil(model.document?.image)
        XCTAssertFalse(model.isCanvas)
        model.redo()
        XCTAssertTrue(model.isCanvas)
        XCTAssertFalse(model.isCropping)
    }

    func testPointerAnchoredZoomFitOnResizeAndManualNavigation() {
        var view = CanvasViewport()
        view.pan(by: CGSize(width: 200, height: -80))
        let offset = CGSize(width: -40, height: 60)
        let point = CGPoint(x: view.center.x + offset.width, y: view.center.y + offset.height)
        view.zoom(by: 2, around: offset)
        XCTAssertEqual(view.center.x + offset.width / view.zoom, point.x)
        XCTAssertEqual(view.center.y + offset.height / view.zoom, point.y)
        view.zoom(by: 100)
        XCTAssertEqual(view.zoom, 8)
        view.zoom(by: 0)
        XCTAssertEqual(view.zoom, 0.05)

        let marks = [mark(.rectangle, -700, -200, 100, 75), mark(.ellipse, 500, 100, 300, 100)]
        let session = CanvasSession(file: CanvasFile(showsGrid: false, marks: marks))
        let small = CGSize(width: 600, height: 400)
        let large = CGSize(width: 1_920, height: 1_080)
        session.resize(to: small, marks: marks)
        let initial = session.viewport
        XCTAssertFalse(initial.showsGrid)
        XCTAssertLessThan(initial.zoom, 0.5)
        XCTAssertEqual(initial.center.x, 50)
        session.resize(to: large, marks: marks)
        XCTAssertEqual(session.viewport.zoom, 1)
        session.resize(to: small, marks: marks)
        XCTAssertEqual(session.viewport, initial)
        session.viewport.pan(by: CGSize(width: -100, height: 230))
        let panned = session.viewport
        session.resize(to: large, marks: marks)
        XCTAssertEqual(session.viewport, panned)
        session.viewport.fit(BlankCanvas.frame(for: marks), in: small)
        session.viewport.actualSize()
        session.resize(to: small, marks: marks)
        XCTAssertEqual(session.viewport.zoom, 1)
    }

    func testPreviewMovesWithinEveryEdgeAndKeepsItsRelativePosition() {
        let space = CGSize(width: 400, height: 300)
        let bottomRight = CGPoint(x: 1, y: 1)
        let middle = CanvasPreviewLayout.moved(bottomRight, by: CGSize(width: -200, height: -150), in: space)
        XCTAssertEqual(middle, CGPoint(x: 0.5, y: 0.5))
        XCTAssertEqual(CanvasPreviewLayout.moved(middle, by: CGSize(width: 900, height: 500), in: space), bottomRight)
        XCTAssertEqual(CanvasPreviewLayout.moved(middle, by: CGSize(width: -810, height: -450), in: space), .zero)
        XCTAssertEqual(CanvasPreviewLayout.moved(middle, by: .zero, in: CGSize(width: 900, height: 620)), middle)
    }

    // A real canvas in a private, offscreen window. Inputs here are view coordinates, with the origin at the top left.
    @MainActor private final class Drawing {
        let model = AnnotateScreenshotModel()
        let window: NSWindow
        let view: AnnotateCanvasView

        init() {
            let frame = CGRect(x: 0, y: 0, width: 600, height: 400)
            window = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
            view = AnnotateCanvasView(model: model)
            model.startCanvas()
            model.canvas?.resize(to: frame.size, marks: [])
            view.frame = frame
            window.contentView = view
        }

        private func mouse(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat, clicks: Int = 1) throws -> NSEvent {
            let point = view.convert(CGPoint(x: x, y: y), to: nil)
            return try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0,
                                                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1))
        }

        func drag(_ x: CGFloat, _ y: CGFloat, to endX: CGFloat, _ endY: CGFloat) throws {
            view.mouseDown(with: try mouse(.leftMouseDown, x, y))
            view.mouseDragged(with: try mouse(.leftMouseDragged, (x + endX) / 2, (y + endY) / 2))
            view.mouseDragged(with: try mouse(.leftMouseDragged, endX, endY))
            view.mouseUp(with: try mouse(.leftMouseUp, endX, endY))
        }

        func edit(_ text: String, at x: CGFloat, _ y: CGFloat, clicks: Int = 2) throws {
            view.mouseDown(with: try mouse(.leftMouseDown, x, y, clicks: clicks))
            view.mouseUp(with: try mouse(.leftMouseUp, x, y, clicks: clicks))
            let editor = try XCTUnwrap(view.subviews.compactMap { $0 as? AnnotateTextView }.first)
            editor.string = text
            model.commitEditing()
        }
    }

    @MainActor func testEraserTrimsADiagonalAtACornerInOneUndoStep() throws {
        let drawing = Drawing()
        let model = drawing.model
        model.setTool(.line)
        try drawing.drag(300, 50, to: 300, 200)
        try drawing.drag(220, 260, to: 340, 170)
        let original = model.annotations
        let diagonal = try XCTUnwrap(model.selected)
        model.setTool(.eraser)
        XCTAssertNil(model.selected)
        model.eraserSize = 18
        // Stop the brush just beyond the corner. The cap of the line reaches the joint.
        try drawing.drag(340, 170, to: 309, 193.25)
        XCTAssertEqual(model.annotations.count, 2)
        XCTAssertEqual(model.annotations.first, original.first)
        let cut = try XCTUnwrap(model.annotations.last)
        XCTAssertEqual(cut.id, diagonal.id)
        XCTAssertEqual(cut.start, diagonal.start)
        XCTAssertEqual(cut.end.x, 1, accuracy: 0.01)
        XCTAssertEqual(cut.end.y, -0.75, accuracy: 0.01)
        model.undo()
        XCTAssertEqual(model.annotations, original)
        try drawing.drag(20, 20, to: 30, 30)
        XCTAssertTrue(model.canRedo, "Erasing empty space leaves history alone")
        model.redo()
        XCTAssertEqual(model.annotations.last, cut)
    }

    @MainActor func testFastEraserDragAtDoubleZoomLeavesTwoEditableLinesAfterReopening() throws {
        let drawing = Drawing()
        let model = drawing.model
        model.canvas?.viewport.zoom(by: 2)
        model.setTool(.line)
        try drawing.drag(100, 200, to: 500, 200)
        model.setTool(.eraser)
        model.eraserSize = 20
        try drawing.drag(300, 50, to: 300, 260)
        XCTAssertEqual(model.annotations.count, 2)
        XCTAssertEqual(try XCTUnwrap(model.annotations.first).end.x, -6, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(model.annotations.last).start.x, 6, accuracy: 0.001)
        XCTAssertNil(model.annotation(at: .zero, tolerance: 0))
        let file = CanvasFile(showsGrid: true, marks: model.annotations)
        let url = try file.save(name: "Split", into: scratchFolder())
        XCTAssertTrue(model.openCanvas(url))
        XCTAssertEqual(model.annotations, file.marks)
        model.select(model.annotations.last?.id)
        model.nudge(4, 5)
        XCTAssertEqual(model.annotations.first, file.marks.first)
        XCTAssertNotEqual(model.annotations.last, file.marks.last)
    }

    @MainActor func testDrawingLabelingAndMovingConnectedShapesWithUndo() throws {
        let drawing = Drawing()
        let model = drawing.model
        try drawing.drag(50, 120, to: 190, 200)
        try drawing.edit("Draft", at: 120, 160)
        let box = try XCTUnwrap(model.selected)
        XCTAssertEqual(box.start, CGPoint(x: -250, y: -80))
        XCTAssertEqual(box.text, "Draft")
        model.setTool(.ellipse)
        try drawing.drag(410, 120, to: 550, 200)
        try drawing.edit("Review", at: 480, 160)
        let ellipse = try XCTUnwrap(model.selected)
        model.setTool(.arrow)
        model.restyle { $0.direction = .twoWay }
        try drawing.drag(120, 160, to: 480, 160)
        let arrow = try XCTUnwrap(model.selected)
        XCTAssertEqual(arrow.startShape, box.id)
        XCTAssertEqual(arrow.endShape, ellipse.id)
        XCTAssertEqual(arrow.start, CGPoint(x: -110, y: -40))
        XCTAssertEqual(arrow.end, CGPoint(x: 110, y: -40))
        XCTAssertEqual(arrow.style.direction, .twoWay)

        model.setTool(.select)
        try drawing.drag(480, 160, to: 480, 260)
        let moved = try XCTUnwrap(model.selected)
        XCTAssertEqual(moved.text, "Review")
        let updated = try XCTUnwrap(model.annotations.last)
        XCTAssertGreaterThan(updated.end.y, arrow.end.y)
        XCTAssertGreaterThan(updated.start.y, arrow.start.y)
        try drawing.drag(550, 300, to: 580, 315)
        let resized = try XCTUnwrap(model.annotations.last)
        XCTAssertNotEqual(resized.end, updated.end)
        XCTAssertEqual(resized.endShape, ellipse.id)
        model.undo()
        XCTAssertEqual(model.annotations.last, updated)
        model.undo()
        XCTAssertEqual(model.annotations.last, arrow)
        model.redo()
        XCTAssertEqual(model.annotations.last, updated)
        XCTAssertEqual(model.selected, moved)
    }

    @MainActor func testSnappingAcrossAOnePointGapKeepsTheConnectorWhenShapesMoveApart() throws {
        let drawing = Drawing()
        let model = drawing.model
        try drawing.drag(90, 120, to: 229, 200)
        let first = try XCTUnwrap(model.selected)
        model.setTool(.ellipse)
        try drawing.drag(230, 120, to: 370, 200)
        let second = try XCTUnwrap(model.selected)
        model.setTool(.arrow)
        try drawing.drag(160, 160, to: 300, 160)
        let arrow = try XCTUnwrap(model.selected)
        XCTAssertEqual(arrow.startShape, first.id)
        XCTAssertEqual(arrow.endShape, second.id)
        XCTAssertEqual(arrow.end.x - arrow.start.x, 1, accuracy: 0.01)
        model.setTool(.select)
        try drawing.drag(300, 160, to: 500, 160)
        let moved = try XCTUnwrap(model.annotations.last)
        XCTAssertEqual(moved.id, arrow.id)
        XCTAssertEqual(moved.end.x - moved.start.x, 201, accuracy: 0.01)
        model.undo()
        XCTAssertEqual(model.annotations.last, arrow)
        model.undo()
        XCTAssertEqual(model.annotations, [first, second])
    }

    @MainActor func testEditingAndRemovingALabelKeepsTheShapeAndFreeTextSeparate() throws {
        let drawing = Drawing()
        let model = drawing.model
        try drawing.drag(110, 105, to: 190, 155)
        try drawing.edit("A much longer label", at: 150, 130)
        let shape = try XCTUnwrap(model.selected)
        XCTAssertGreaterThan(shape.box.width, 80)
        XCTAssertEqual(shape.box.midX, -150, accuracy: 0.01)
        XCTAssertEqual(shape.box.midY, -70, accuracy: 0.01)
        model.restyle { $0.filled = true }
        XCTAssertEqual(model.selected?.labelColor, .white)
        try drawing.edit("", at: 150, 130)
        XCTAssertEqual(model.selected?.id, shape.id)
        XCTAssertEqual(model.selected?.text, "")
        model.setTool(.text)
        try drawing.edit("Standalone", at: 250, 320, clicks: 1)
        XCTAssertEqual(model.annotations.count, 2)
        XCTAssertEqual(model.selected?.kind, .text)
        XCTAssertEqual(model.selected?.text, "Standalone")
        model.undo()
        model.undo()
        XCTAssertEqual(model.annotations.first?.text, "A much longer label")
    }

    @MainActor func testPanningInSelectAndWithSpaceNeverMovesContentOrEntersHistory() throws {
        let drawing = Drawing()
        let model = drawing.model
        let session = try XCTUnwrap(model.canvas)
        try drawing.drag(150, 150, to: 230, 220)
        let marks = model.annotations
        session.spaceDown = true
        try drawing.drag(180, 165, to: 100, 42)
        session.spaceDown = false
        XCTAssertEqual(session.viewport.center, CGPoint(x: 80, y: 123))
        model.setTool(.select)
        try drawing.drag(480, 240, to: 500, 250)
        XCTAssertEqual(session.viewport.center, CGPoint(x: 60, y: 113))
        XCTAssertEqual(model.annotations, marks)
        model.undo()
        XCTAssertTrue(model.annotations.isEmpty)
        model.redo()
        XCTAssertEqual(model.annotations, marks)
        XCTAssertEqual(session.viewport.center, CGPoint(x: 60, y: 113))
    }

    @MainActor func testDetachReattachAndDeleteOneEndOfAConnector() throws {
        let model = AnnotateScreenshotModel()
        model.startCanvas()
        let left = mark(.ellipse, -200, -80, 120, 60)
        let right = mark(.rectangle, 200, -80, 100, 60)
        let shapes = [left, right]
        let initial = mark(.arrow, -140, -50, 390, 0)
        let arrow = CanvasConnections.snap(initial, among: shapes, tolerance: 10)
        XCTAssertEqual(arrow.start.x, -80, accuracy: 0.001)
        XCTAssertEqual(arrow.end.x, 200, accuracy: 0.001)
        let moved = AnnotateGeometry.resized(arrow, handle: .end, to: CGPoint(x: 0, y: 70))
        let detached = CanvasConnections.snap(moved, handle: .end, among: shapes, tolerance: 10)
        XCTAssertEqual(detached.startShape, left.id)
        XCTAssertNil(detached.endShape)
        let near = AnnotateGeometry.resized(detached, handle: .end, to: CGPoint(x: 192, y: -50))
        XCTAssertEqual(CanvasConnections.snap(near, handle: .end, among: shapes, tolerance: 10), arrow)
        model.perform { model.add(left); model.add(right); model.add(arrow) }
        model.select(right.id)
        model.deleteSelected()
        let free = try XCTUnwrap(model.annotations.last)
        XCTAssertNil(free.endShape)
        XCTAssertEqual(free.startShape, left.id)
        XCTAssertEqual(free.end, arrow.end)
        model.undo()
        XCTAssertEqual(model.annotations.last, arrow)
        model.select(arrow.id)
        model.duplicateSelected()
        XCTAssertNil(model.selected?.startShape)
        XCTAssertNil(model.selected?.endShape)
        XCTAssertNotEqual(model.selected?.id, arrow.id)
    }

    @MainActor func testImagePasteAndFileDropStayMovableAndSurviveRemovingTheSource() async throws {
        let model = AnnotateScreenshotModel()
        model.startCanvas()
        let session = try XCTUnwrap(model.canvas)
        session.resize(to: CGSize(width: 640, height: 480), marks: [])
        session.viewport.pan(by: CGSize(width: -420, height: 100))
        session.viewport.zoom(by: 2)
        let board = makeScratchPasteboard()
        let png = try AnnotateScreenshot.encode(picture(), as: .png, quality: 1)
        board.setData(png, forType: .png)
        board.setString("1", forType: AnnotatePixelOps.selectionPasteboardType)
        model.paste(from: board)
        let pasted = try XCTUnwrap(model.selected)
        XCTAssertEqual(pasted.kind, .image)
        XCTAssertEqual(pasted.box.midX, session.viewport.center.x)
        XCTAssertEqual(pasted.box.midY, session.viewport.center.y)
        XCTAssertEqual(pasted.box.size, CGSize(width: 80, height: 40))
        XCTAssertFalse(model.hasPixelSelection)
        let folder = try scratchFolder()
        let source = folder.appendingPathComponent("input.png")
        try png.write(to: source)
        let drag = makeScratchPasteboard()
        XCTAssertTrue(drag.writeObjects([source as NSURL]))
        XCTAssertTrue(model.open(from: drag, at: CGPoint(x: 0, y: 0)))
        let dropped = try XCTUnwrap(model.selected)
        XCTAssertEqual(dropped.box.midX, 0)
        XCTAssertEqual(dropped.box.midY, 0)
        XCTAssertEqual(model.annotations.count, 2)
        model.nudge(-100, 20)
        let moved = try XCTUnwrap(model.selected)
        let vertical = AnnotateGeometry.resized(moved, handle: .bottomRight, to: CGPoint(x: -60, y: 100))
        XCTAssertEqual(vertical.box, CGRect(x: -140, y: 0, width: 104, height: 52))
        let resized = AnnotateGeometry.resized(moved, handle: .bottomRight, to: CGPoint(x: 60, y: 100))
        XCTAssertEqual(resized.box.size, CGSize(width: 200, height: 100))
        model.perform { model.update(resized) }
        _ = await model.saveCanvas(into: folder)?.value
        let file = try XCTUnwrap(model.savedURL)
        try FileManager.default.removeItem(at: source)
        let reopened = AnnotateScreenshotModel()
        XCTAssertTrue(reopened.openCanvas(file))
        let picture = try XCTUnwrap(reopened.annotations.last)
        XCTAssertEqual(picture.box, resized.box)
        XCTAssertEqual(picture.picture?.image.width, 160)
        let pixels = try RGBAPixels(try XCTUnwrap(BlankCanvas.render([picture])), alpha: .premultipliedLast)
        XCTAssertGreaterThan(try pixels.components(100, 75).r, 220)
        XCTAssertGreaterThan(try pixels.components(100, 220).b, 220)
        reopened.select(picture.id)
        reopened.deleteSelected()
        XCTAssertEqual(reopened.annotations.count, 1)
        reopened.undo()
        XCTAssertEqual(reopened.annotations.count, 2)
    }

    @MainActor func testRoundTripKeepsLabelsGridAndTwoWayConnectionsWithoutChainingSuffixes() async throws {
        let folder = try scratchFolder()
        let model = AnnotateScreenshotModel()
        model.startCanvas()
        model.canvas?.viewport.showsGrid = false
        var a = mark(.rectangle, -300, -50, 140, 100)
        a.text = "Start"
        let b = mark(.ellipse, 160, -50, 140, 100)
        var line = mark(.arrow, -250, 0, 500, 0)
        line.style.direction = .twoWay
        let arrow = CanvasConnections.snap(line, among: [a, b], tolerance: 10)
        model.perform { model.add(a); model.add(b); model.add(arrow) }
        _ = await model.saveCanvas(into: folder)?.value
        let first = try XCTUnwrap(model.savedURL)
        let name = first.deletingPathExtension().lastPathComponent
        let original = try Data(contentsOf: first)
        XCTAssertEqual(first.pathExtension, "toolboxcanvas")
        XCTAssertTrue(name.hasPrefix("Canvas "))
        let other = AnnotateScreenshotModel()
        other.open(url: first)
        XCTAssertEqual(other.annotations, [a, b, arrow])
        XCTAssertEqual(other.canvas?.viewport.showsGrid, false)
        XCTAssertEqual(other.annotations.last?.style.direction, .twoWay)
        other.select(a.id)
        other.nudge(10, 0)
        XCTAssertEqual(other.annotations.last?.start.x, arrow.start.x + 10)
        _ = await other.saveCanvas(into: folder)?.value
        let second = try XCTUnwrap(other.savedURL)
        XCTAssertEqual(second.lastPathComponent, name + " 2.toolboxcanvas")
        XCTAssertTrue(other.openCanvas(second))
        _ = await other.saveCanvas(into: folder)?.value
        XCTAssertEqual(other.savedURL?.lastPathComponent, name + " 3.toolboxcanvas")
        XCTAssertEqual(try Data(contentsOf: first), original)
        let file = try CanvasFile.read(first)
        XCTAssertEqual(file.baseName(of: folder.appendingPathComponent(name + " 2 2.toolboxcanvas")), name)
        let renamed = folder.appendingPathComponent("Plan 2027.toolboxcanvas")
        try FileManager.default.copyItem(at: second, to: renamed)
        XCTAssertTrue(other.openCanvas(renamed))
        XCTAssertEqual(other.document?.name, "Plan 2027")
        _ = await other.saveCanvas(into: folder)?.value
        let plan2 = try XCTUnwrap(other.savedURL)
        XCTAssertEqual(plan2.lastPathComponent, "Plan 2027 2.toolboxcanvas")
        XCTAssertTrue(other.openCanvas(plan2))
        _ = await other.saveCanvas(into: folder)?.value
        XCTAssertEqual(other.savedURL?.lastPathComponent, "Plan 2027 3.toolboxcanvas")
    }

    @MainActor func testCopyAndExportIncludeOffscreenMarksWithoutGridSelectionOrPreview() throws {
        let folder = try scratchFolder()
        let model = AnnotateScreenshotModel()
        model.startCanvas()
        var left = mark(.rectangle, -250, 0, 100, 60)
        left.style.filled = true
        var right = mark(.ellipse, 150, 0, 100, 60)
        right.style.filled = true
        model.perform { model.add(left); model.add(right) }
        let image = try XCTUnwrap(model.rendered())
        let pixels = try RGBAPixels(image, alpha: .premultipliedLast)
        XCTAssertEqual(image.width, 1_100)
        XCTAssertEqual(image.height, 220)
        XCTAssertLessThan(try pixels.components(150, 110).r, 60)
        XCTAssertLessThan(try pixels.components(950, 110).r, 60)
        XCTAssertEqual(try pixels.components(550, 110).r, 255)
        model.select(left.id)
        model.canvas?.viewport.pan(by: CGSize(width: -9_999, height: 18_000))
        model.canvas?.viewport.zoom(by: 8)
        model.canvas?.viewport.showsGrid = false
        model.canvas?.previewPosition = .zero
        let board = makeScratchPasteboard()
        model.copy(to: board)
        XCTAssertTrue(model.copied)
        let copy = try XCTUnwrap(AnnotateScreenshot.image(from: board)?.image)
        XCTAssertEqual(try RGBAPixels(copy, alpha: .premultipliedLast).bytes, pixels.bytes)
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command, .shift], timestamp: 0,
                                                 windowNumber: 0, context: nil, characters: "S", charactersIgnoringModifiers: "s", isARepeat: false, keyCode: 1))
        XCTAssertTrue(model.handle(event))
        XCTAssertTrue(model.showExport)
        XCTAssertNil(model.savedURL)
        for format in AnnotateFormat.allCases {
            model.requestExport()
            model.format = format
            model.exportImage(into: folder)
            XCTAssertFalse(model.showExport)
            XCTAssertFalse(model.copied)
            let url = try XCTUnwrap(model.savedURL)
            XCTAssertEqual(url.pathExtension, format.ext)
            let reader = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
            XCTAssertEqual(CGImageSourceGetType(reader) as String?, format.type.identifier)
            let exported = try XCTUnwrap(AnnotateScreenshot.load(url))
            XCTAssertEqual(exported.width, 1_100)
            XCTAssertEqual(exported.height, 220)
        }
        XCTAssertEqual(model.annotations, [left, right])
    }

    func testArrowDirectionChangesTheStartTipInRenderedPixels() throws {
        var arrow = mark(.arrow, 0, 0, 100, 0)
        let frame = BlankCanvas.frame(for: [arrow])
        let x = Int((9 - frame.minX) * 2), y = Int((3 - frame.minY) * 2)
        XCTAssertEqual(arrow.style.direction, .oneWay)
        let one = try RGBAPixels(try XCTUnwrap(BlankCanvas.render([arrow])), alpha: .premultipliedLast)
        XCTAssertEqual(try one.components(x, y).r, 255)
        arrow.style.direction = .twoWay
        let two = try RGBAPixels(try XCTUnwrap(BlankCanvas.render([arrow])), alpha: .premultipliedLast)
        XCTAssertLessThan(try two.components(x, y).r, 80)
        XCTAssertLessThan(try two.components(two.width - x, y).r, 80)
    }

    func testWidelySeparatedMarksUseABoundedExportAndCanFitBelowTheNormalZoomMinimum() throws {
        let marks = [mark(.rectangle, -8_000_000, 0, 10, 10), mark(.ellipse, 8_000_000, 0, 10, 10)]
        let image = try XCTUnwrap(BlankCanvas.render(marks))
        XCTAssertLessThanOrEqual(image.width, 16_384)
        XCTAssertGreaterThan(image.height, 0)
        let frame = BlankCanvas.frame(for: marks)
        var viewport = CanvasViewport()
        viewport.fit(frame, in: CGSize(width: 600, height: 400))
        XCTAssertLessThan(viewport.zoom, 0.05)
        XCTAssertEqual(viewport.zoom * frame.width, 568, accuracy: 0.001)
        let square = CGRect(x: 0, y: 0, width: 10_000, height: 10_000)
        XCTAssertLessThanOrEqual(pow(BlankCanvas.exportScale(for: square), 2) * 100_000_000, 32_000_001)
    }

    @MainActor func testInvalidCanvasesCannotReplaceAnOpenDiagramOrLeaveAStaleSuccessMessage() async throws {
        let folder = try scratchFolder()
        let file = folder.appendingPathComponent("bad.toolboxcanvas")
        let model = AnnotateScreenshotModel()
        model.startCanvas()
        let box = mark(.rectangle, 20, 20, 80, 80)
        model.perform { model.add(box) }
        _ = await model.saveCanvas(into: folder)?.value
        XCTAssertNotNil(model.savedURL)
        var dangling = mark(.arrow, 40, 40, 200, 0)
        dangling.startShape = UUID()
        var broken = box
        broken.start.x = .infinity
        for marks in [[box, box], [dangling], [broken], [mark(.image, 0, 0, 10, 10)], [mark(.blur, 0, 0, 1, 1)]] {
            let invalid = CanvasFile(showsGrid: true, marks: marks)
            try PropertyListEncoder().encode(invalid).write(to: file)
            XCTAssertFalse(model.openCanvas(file))
            XCTAssertNil(model.savedURL)
            XCTAssertNotNil(model.notice)
            XCTAssertEqual(model.annotations, [box])
        }
        try Data("not a drawing".utf8).write(to: file)
        XCTAssertFalse(model.openCanvas(file))
        XCTAssertEqual(model.annotations, [box])
        _ = await model.saveCanvas(into: folder)?.value
        XCTAssertNil(model.notice)
    }

    func testOpenChecksEachEmbeddedPictureAgainstTheRemainingPixels() throws {
        let folder = try scratchFolder()
        let image = try picture()
        var first = mark(.image, 0, 0, 16, 8)
        first.picture = try CanvasPicture(image)
        var second = first
        second.id = UUID()
        let url = try CanvasFile(showsGrid: true, marks: [first, second]).save(name: "Images", into: folder)
        let pixels = image.width * image.height
        // Small limits exercise the PNG preflight without having to allocate a huge bitmap.
        for limit in [pixels - 1, pixels * 2 - 1] {
            XCTAssertThrowsError(try CanvasFile.read(url, pixelLimit: limit)) { error in
                XCTAssertEqual(error as? CanvasFile.Problem, .tooLarge)
            }
        }
        XCTAssertEqual(try CanvasFile.read(url, pixelLimit: pixels * 2).marks.count, 2)
    }

    @MainActor func testExcessPictureIsRejectedBeforeDuplicatePasteOrDropCanBreakSave() async throws {
        // Repeating the same picture reaches the decoded pixel cap without allocating 128 million pixels.
        let context = try XCTUnwrap(CGContext(data: nil, width: 1_600, height: 800, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let model = AnnotateScreenshotModel()
        model.startCanvas()
        model.open(image: try XCTUnwrap(context.makeImage()))
        let first = try XCTUnwrap(model.selected)
        for _ in 1..<100 {
            var another = first
            another.id = UUID()
            model.add(another)
        }
        let before = model.annotations
        model.duplicateSelected()
        XCTAssertTrue(model.notice?.contains("would make the canvas too large") == true)
        XCTAssertEqual(model.selectedID, first.id)
        XCTAssertEqual(before, model.annotations)
        let board = makeScratchPasteboard()
        board.setData(try AnnotateScreenshot.encode(picture(), as: .png, quality: 1), forType: .png)
        model.clearNotice()
        model.paste(from: board)
        XCTAssertNotNil(model.notice)
        XCTAssertFalse(model.open(from: board, at: CGPoint(x: -5, y: 20)))
        XCTAssertEqual(before, model.annotations)
        let folder = try scratchFolder()
        _ = await model.saveCanvas(into: folder)?.value
        let file = try CanvasFile.read(XCTUnwrap(model.savedURL))
        XCTAssertEqual(file.marks.count, 100)
    }

    @MainActor func testConcurrentCanvasSavesCaptureTheClickAndKeepFeedbackInTheCorrectDocument() async throws {
        let folder = try scratchFolder()
        let original = mark(.rectangle, 0, 0, 160, 80)
        let seed = try CanvasFile(showsGrid: true, marks: [original]).save(name: "Plan", into: folder)
        let first = AnnotateScreenshotModel()
        let second = AnnotateScreenshotModel()
        XCTAssertTrue(first.openCanvas(seed))
        XCTAssertTrue(second.openCanvas(seed))
        first.select(original.id)
        first.nudge(20, 0)
        let firstSave = try XCTUnwrap(first.saveCanvas(into: folder))
        let secondSave = try XCTUnwrap(second.saveCanvas(into: folder))
        first.nudge(40, 0)
        second.startCanvas()
        let firstResult = await firstSave.value
        let secondResult = await secondSave.value
        XCTAssertTrue(firstResult && secondResult)
        XCTAssertEqual(first.savedURL?.lastPathComponent, "Plan 2.toolboxcanvas")
        XCTAssertNil(second.savedURL)
        XCTAssertEqual(first.selected?.box.minX, 60)
        XCTAssertEqual(try CanvasFile.read(XCTUnwrap(first.savedURL)).marks.first?.box.minX, 20)
        XCTAssertEqual(try CanvasFile.read(folder.appendingPathComponent("Plan 3.toolboxcanvas")).marks, [original])
    }

    func testCenteredLabelsUseDarkInkOnBrightFillAndWhiteOnDarkFill() {
        var box = mark(.rectangle, -40, -20, 80, 40)
        box.style.filled = true
        XCTAssertEqual(box.labelColor, .white)
        box.style.color = .green
        XCTAssertEqual(box.labelColor, .black)
        box.style.filled = false
        box.style.color = .black
        XCTAssertEqual(box.labelColor, .black)
    }
}

// MARK: - Window sessions and quit

extension AnnotateBlankCanvasTests {
    @MainActor func testReturnOnlyEditsTheShapeInTheTargetWindowEvenWithTheSameMarkID() throws {
        let first = Drawing()
        let second = Drawing()
        let shape = mark(.ellipse, 0, 0, 90, 50)
        for drawing in [first, second] {
            drawing.model.add(shape)
            drawing.model.select(shape.id)
        }
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                  windowNumber: second.window.windowNumber, context: nil, characters: "\r",
                                                  charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        XCTAssertTrue(second.model.handle(event))
        XCTAssertNil(first.model.editingID)
        XCTAssertEqual(second.model.editingID, shape.id)
        second.model.commitEditing()
    }

    @MainActor func testReopeningTheLastWindowRestoresTheDocumentExactlyOnce() throws {
        let session = AnnotateWindowSession()
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
        session.model.focusMode.window = window
        session.model.startCanvas()
        let box = mark(.rectangle, -20, 13, 105, 50)
        session.model.perform { session.model.add(box) }
        let other = AnnotateWindowSession()
        XCTAssertFalse(other.model.hasDocument)
        let secondWindow = NSWindow(contentRect: window.frame, styleMask: [.titled], backing: .buffered, defer: false)
        other.model.focusMode.window = secondWindow
        other.model.startCanvas()
        let circle = mark(.ellipse, 0, 0, 30, 30)
        other.model.perform { other.model.add(circle) }
        session.model.showsPreview = false
        session.closing(window)
        session.closing(window)
        other.closing(window)
        XCTAssertEqual(other.model.annotations, [circle])
        other.closing(secondWindow)

        // A window opened on another page may inherit the drawing and close without ever mounting the editor.
        let intermediate = AnnotateWindowSession()
        let reader = AnnotateWindow.Reader()
        reader.focus = intermediate.model.focusMode
        secondWindow.contentView = reader
        XCTAssertTrue(intermediate.model.focusMode.window === secondWindow)
        intermediate.closing(secondWindow)
        let recent = AnnotateWindowSession()
        XCTAssertEqual(recent.model.annotations, [circle])
        XCTAssertTrue(recent.model.showsPreview)
        let reopened = AnnotateWindowSession()
        XCTAssertEqual(reopened.model.annotations, [box])
        XCTAssertFalse(reopened.model.showsPreview)
        XCTAssertTrue(reopened.model.canUndo)
        XCTAssertFalse(AnnotateWindowSession().model.hasDocument)
    }

    private final class TransitionWindow: NSWindow {
        var toggleCount = 0
        override func toggleFullScreen(_ sender: Any?) { toggleCount += 1 }
    }

    @MainActor func testEarlyEscapeLeavesNativeFullScreenAfterEntryFinishesInTheRightWindow() async throws {
        let window = TransitionWindow(contentRect: CGRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
        let other = TransitionWindow(contentRect: window.frame, styleMask: [.titled], backing: .buffered, defer: false)
        let focus = CanvasFocus()
        focus.window = window
        focus.toggle()
        XCTAssertTrue(focus.isActive)
        focus.exit()
        XCTAssertFalse(focus.isActive)
        XCTAssertEqual(window.toggleCount, 1)
        focus.windowEntered(Notification(name: NSWindow.didEnterFullScreenNotification, object: other))
        XCTAssertEqual(window.toggleCount, 1)
        let entered = Notification(name: NSWindow.didEnterFullScreenNotification, object: window)
        focus.windowEntered(entered)
        focus.windowEntered(entered)
        XCTAssertEqual(window.toggleCount, 1, "AppKit ignores an exit inside the didEnter notification")
        try await waitUntil("the pending exit ran outside the enter notification") { window.toggleCount == 2 }
        focus.windowExited(Notification(name: NSWindow.didExitFullScreenNotification, object: window))
        focus.toggle()
        XCTAssertTrue(focus.isActive)
        focus.detach()
        focus.windowEntered(entered)
        XCTAssertFalse(focus.isActive)
        XCTAssertEqual(window.toggleCount, 3)
        XCTAssertEqual(other.toggleCount, 0)
    }

    @MainActor func testQuitWaitsForEveryPendingCanvasSaveAndRefusesIfAnyFailed() async throws {
        let quit = QuitPreparation()
        let saves = CanvasSaves(quit: quit)
        let folder = try scratchFolder()
        let file = CanvasFile(showsGrid: true, marks: [mark(.ellipse, 0, 0, 30, 30)])
        let failed = saves.enqueue(file, name: "One", into: folder.appendingPathComponent("missing")) { _ in }
        let saved = saves.enqueue(file, name: "Two", into: folder) { _ in }
        var mayQuit: Bool?
        XCTAssertEqual(quit.terminateReply { mayQuit = $0 }, .terminateLater)
        try await waitUntil("both pending canvas saves completed") { mayQuit != nil }
        XCTAssertEqual(mayQuit, false)
        let first = await failed.value
        let second = await saved.value
        XCTAssertFalse(first)
        XCTAssertTrue(second)
        XCTAssertEqual(quit.terminateReply { _ in }, .terminateNow)
    }
}
