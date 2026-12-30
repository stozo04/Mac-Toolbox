import AppKit
import CoreGraphics
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import XCTest
@testable import Toolbox

final class AnnotatePixelSelectionTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("annotate-pixel-selection-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    // MARK: Helpers

    private func picture(width: Int = 200, height: Int = 100,
                         top: (UInt8, UInt8, UInt8) = (255, 0, 0),
                         bottom: (UInt8, UInt8, UInt8) = (0, 0, 255)) throws -> CGImage {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let ctx = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(CGColor(srgbRed: CGFloat(bottom.0) / 255, green: CGFloat(bottom.1) / 255, blue: CGFloat(bottom.2) / 255, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height / 2))
        ctx.setFillColor(CGColor(srgbRed: CGFloat(top.0) / 255, green: CGFloat(top.1) / 255, blue: CGFloat(top.2) / 255, alpha: 1))
        ctx.fill(CGRect(x: 0, y: height / 2, width: width, height: height - height / 2))
        return try XCTUnwrap(ctx.makeImage())
    }

    private func splitPicture(width: Int = 200, height: Int = 100) throws -> CGImage {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let ctx = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.setFillColor(CGColor(gray: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
        return try XCTUnwrap(ctx.makeImage())
    }

    private func rgba(_ image: CGImage, _ x: Int, _ y: Int, file: StaticString = #filePath, line: UInt = #line) throws -> (r: Int, g: Int, b: Int, a: Int) {
        let pixels = try RGBAPixels(image, alpha: .premultipliedLast)
        let c = try pixels.rgba(x, y)
        return (Int(try c.element(at: 0)), Int(try c.element(at: 1)), Int(try c.element(at: 2)), Int(try c.element(at: 3)))
    }

    // MARK: Tools and Tooltips

    func testPixelSelectToolsHaveKeysAndDescriptiveTooltips() {
        XCTAssertEqual(AnnotationTool(key: "f"), .freeformSelect)
        XCTAssertEqual(AnnotationTool(key: "m"), .rectSelect)
        XCTAssertTrue(AnnotationTool.freeformSelect.isPixelSelect)
        XCTAssertTrue(AnnotationTool.rectSelect.isPixelSelect)
        XCTAssertFalse(AnnotationTool.freeformSelect.draws)
        XCTAssertFalse(AnnotationTool.rectSelect.draws)
        for tool in AnnotationTool.allCases {
            XCTAssertFalse(tool.summary.isEmpty)
            XCTAssertTrue(tool.help.contains(tool.label))
            XCTAssertTrue(tool.help.contains("(\(tool.key.uppercased()))"))
            XCTAssertTrue(tool.help.contains(tool.summary))
        }
        for color in AnnotationColor.palette {
            XCTAssertFalse(color.paletteName.isEmpty)
        }
    }

    // MARK: MS Paint Selectors

    @MainActor func testRectangleSelectionCopyClearAndPasteWorkflow() throws {
        let board = makeScratchPasteboard()
        let m = AnnotateScreenshotModel()
        m.open(image: try picture(width: 200, height: 100), name: "Full")

        m.setTool(.rectSelect)
        m.setPixelSelection(.rectangle(CGRect(x: 40, y: 10, width: 80, height: 30)))
        XCTAssertTrue(m.hasPixelSelection)
        m.copy(to: board)
        XCTAssertTrue(m.copied)
        let region = try XCTUnwrap(AnnotateScreenshot.image(from: board)?.image)
        XCTAssertEqual(region.width, 80)
        XCTAssertEqual(region.height, 30)
        XCTAssertEqual(board.string(forType: AnnotatePixelOps.selectionPasteboardType), "1")

        m.requestClear()
        XCTAssertTrue(m.confirmClear)
        m.close()
        XCTAssertFalse(m.hasDocument)
        XCTAssertFalse(m.confirmClear)
        XCTAssertNil(m.pixelSelection)

        m.paste(from: board)
        XCTAssertTrue(m.hasDocument)
        XCTAssertEqual(m.pixelSize, CGSize(width: 80, height: 30))
        let p = try rgba(try XCTUnwrap(m.document?.image), 40, 15)
        XCTAssertEqual(p.r, 255)
        XCTAssertEqual(p.g, 0)
        XCTAssertEqual(p.b, 0)
    }

    @MainActor func testRectangleSelectionCutCopiesFillsWhiteAndUndoes() throws {
        let board = makeScratchPasteboard()
        let m = AnnotateScreenshotModel()
        m.open(image: try picture(width: 200, height: 100), name: "CutTest")

        m.setTool(.rectSelect)
        m.setPixelSelection(.rectangle(CGRect(x: 20, y: 10, width: 60, height: 30)))
        XCTAssertTrue(m.cutPixelSelection(to: board))
        XCTAssertNil(m.pixelSelection)

        let pasted = try XCTUnwrap(AnnotateScreenshot.image(from: board)?.image)
        XCTAssertEqual(pasted.width, 60)
        XCTAssertEqual(pasted.height, 30)
        XCTAssertEqual(try rgba(pasted, 30, 15).r, 255)

        let afterCut = try XCTUnwrap(m.document?.image)
        let inside = try rgba(afterCut, 50, 25)
        XCTAssertEqual(inside.r, 255)
        XCTAssertEqual(inside.g, 255)
        XCTAssertEqual(inside.b, 255, "cut area fills with solid white")
        let outside = try rgba(afterCut, 10, 25)
        XCTAssertEqual(outside.r, 255)
        XCTAssertEqual(outside.g, 0, "outside remains untouched")

        m.undo()
        let undone = try XCTUnwrap(m.document?.image)
        XCTAssertEqual(try rgba(undone, 50, 25).g, 0, "undo brings back the red pixels")
        m.redo()
        let redone = try XCTUnwrap(m.document?.image)
        XCTAssertEqual(try rgba(redone, 50, 25).g, 255, "redo restores the white cutout")
    }

    @MainActor func testFreeformSelectionExtractsMaskedPolygonAndErasesToWhite() throws {
        let board = makeScratchPasteboard()
        let m = AnnotateScreenshotModel()
        m.open(image: try picture(width: 200, height: 100, top: (0, 0, 255), bottom: (0, 0, 255)), name: "Lasso")

        let triangle = [CGPoint(x: 100, y: 10), CGPoint(x: 160, y: 90), CGPoint(x: 40, y: 90)]
        m.setTool(.freeformSelect)
        m.setPixelSelection(.freeform(triangle))
        XCTAssertTrue(m.copyPixelSelection(to: board))

        let cutout = try XCTUnwrap(AnnotateScreenshot.image(from: board)?.image)
        XCTAssertEqual(cutout.width, 120)
        XCTAssertEqual(cutout.height, 80)
        let center = try rgba(cutout, 60, 55)
        XCTAssertEqual(center.b, 255)
        XCTAssertEqual(center.a, 255, "inside the triangle is opaque blue")
        let corner = try rgba(cutout, 4, 4)
        XCTAssertEqual(corner.a, 0, "outside the free-form polygon is transparent")

        m.deletePixelSelection()
        XCTAssertNil(m.pixelSelection)
        let erased = try XCTUnwrap(m.document?.image)
        let insideAfter = try rgba(erased, 100, 60)
        XCTAssertEqual(insideAfter.r, 255)
        XCTAssertEqual(insideAfter.g, 255)
        XCTAssertEqual(insideAfter.b, 255, "erased polygon fills with solid white")
        let outsideAfter = try rgba(erased, 44, 14)
        XCTAssertEqual(outsideAfter.r, 0)
        XCTAssertEqual(outsideAfter.b, 255, "outside polygon stays blue")

        m.undo()
        XCTAssertEqual(try rgba(try XCTUnwrap(m.document?.image), 100, 60).r, 0)
    }

    @MainActor func testMovingSelectionLiftsLeavesWhiteAndStampsAtNewPosition() throws {
        let m = AnnotateScreenshotModel()
        m.open(image: try splitPicture(width: 200, height: 100), name: "Move")

        m.setTool(.rectSelect)
        m.setPixelSelection(.rectangle(CGRect(x: 10, y: 10, width: 40, height: 40)))
        m.beginMovingPixelSelection()
        XCTAssertTrue(m.pixelSelection?.isFloating == true)
        XCTAssertEqual(try rgba(try XCTUnwrap(m.document?.image), 30, 30).r, 255, "lifted hole is solid white")

        m.movePixelSelection(toOffset: CGSize(width: 110, height: 20))
        let preview = try XCTUnwrap(m.rendered())
        XCTAssertEqual(try rgba(preview, 30, 30).r, 255, "original spot stays white in preview")
        XCTAssertEqual(try rgba(preview, 140, 50).r, 0, "floating cutout appears at moved position")

        m.commitPixelSelection()
        XCTAssertNil(m.pixelSelection)
        let stamped = try XCTUnwrap(m.document?.image)
        XCTAssertEqual(try rgba(stamped, 30, 30).r, 255)
        XCTAssertEqual(try rgba(stamped, 140, 50).r, 0)

        m.undo()
        let restored = try XCTUnwrap(m.document?.image)
        XCTAssertEqual(try rgba(restored, 30, 30).r, 0, "undo puts the lifted pixels back")
        XCTAssertEqual(try rgba(restored, 140, 50).r, 255)
    }

    @MainActor func testPasteSelectionOntoOpenDocumentCreatesFloatingCutout() throws {
        let board = makeScratchPasteboard()
        let m = AnnotateScreenshotModel()
        m.open(image: try splitPicture(width: 200, height: 100), name: "PasteFloat")

        m.setTool(.rectSelect)
        m.setPixelSelection(.rectangle(CGRect(x: 10, y: 10, width: 40, height: 30)))
        XCTAssertTrue(m.copyPixelSelection(to: board))
        m.commitPixelSelection()
        m.setTool(.arrow)

        // Even after switching back to Arrow, pasting a selection cutout floats it on the current canvas.
        m.paste(from: board)
        XCTAssertEqual(m.pixelSize, CGSize(width: 200, height: 100), "document itself is not replaced")
        XCTAssertTrue(m.pixelSelection?.isFloating == true)
        XCTAssertEqual(m.pixelSelection?.currentBounds.size, CGSize(width: 40, height: 30))

        m.movePixelSelection(toOffset: CGSize(width: 60, height: 0))
        m.commitPixelSelection()
        XCTAssertEqual(try rgba(try XCTUnwrap(m.document?.image), 160, 50).r, 0, "pasted black cutout stamped onto white half")

        m.undo()
        XCTAssertEqual(try rgba(try XCTUnwrap(m.document?.image), 160, 50).r, 255, "undo removes the pasted cutout")
    }

    @MainActor func testSecondPasteUndoPreservesFirstCommittedCutout() throws {
        let board = makeScratchPasteboard()
        let m = AnnotateScreenshotModel()
        m.open(image: try splitPicture(width: 200, height: 100), name: "PasteUndo")

        // Copy a 40x30 black patch, then lift and move it onto the white right half.
        m.setTool(.rectSelect)
        m.setPixelSelection(.rectangle(CGRect(x: 10, y: 10, width: 40, height: 30)))
        XCTAssertTrue(m.copyPixelSelection(to: board))
        m.beginMovingPixelSelection()
        m.movePixelSelection(toOffset: CGSize(width: 110, height: 0))

        // Paste while the moved cutout is still floating: commits the first move, then floats the new paste.
        XCTAssertTrue(m.pastePixelSelection(from: board))
        XCTAssertTrue(m.pixelSelection?.isFloating == true)

        // Undoing the paste must keep the first moved cutout at (140, 25), not lose it.
        m.undo()
        let afterFirstUndo = try XCTUnwrap(m.document?.image)
        XCTAssertEqual(try rgba(afterFirstUndo, 140, 25).r, 0, "first committed cutout survives undoing the second paste")
        XCTAssertEqual(try rgba(afterFirstUndo, 30, 25).r, 255, "first move's white hole stays")

        // A second undo restores the original untouched picture.
        m.undo()
        let original = try XCTUnwrap(m.document?.image)
        XCTAssertEqual(try rgba(original, 30, 25).r, 0)
        XCTAssertEqual(try rgba(original, 140, 25).r, 255)
    }

    @MainActor func testRedoWhenEmptyDoesNotCommitFloatingSelection() throws {
        let m = AnnotateScreenshotModel()
        m.open(image: try splitPicture(width: 200, height: 100), name: "RedoEmpty")

        m.setTool(.rectSelect)
        m.setPixelSelection(.rectangle(CGRect(x: 10, y: 10, width: 40, height: 40)))
        m.beginMovingPixelSelection()
        m.movePixelSelection(toOffset: CGSize(width: 110, height: 0))
        XCTAssertFalse(m.canRedo)

        m.redo()
        XCTAssertTrue(m.pixelSelection?.isFloating == true, "empty redo must not bake or drop the floating cutout")
        XCTAssertEqual(m.pixelSelection?.offset, CGSize(width: 110, height: 0))
    }

    @MainActor func testCopyingFloatingSelectionPreservesExactCutoutPastEdgeAndTransparency() throws {
        let board = makeScratchPasteboard()
        let m = AnnotateScreenshotModel()
        m.open(image: try picture(width: 200, height: 100, top: (0, 0, 255), bottom: (0, 0, 255)), name: "FloatCopy")

        // Lift a free-form triangle cutout, then drag it by a fractional offset partly past the right edge.
        let triangle = [CGPoint(x: 60, y: 10), CGPoint(x: 100, y: 90), CGPoint(x: 20, y: 90)]
        m.setTool(.freeformSelect)
        m.setPixelSelection(.freeform(triangle))
        m.beginMovingPixelSelection()
        m.movePixelSelection(toOffset: CGSize(width: 130.4, height: 0.6))
        XCTAssertTrue(m.copyPixelSelection(to: board))

        let copied = try XCTUnwrap(AnnotateScreenshot.image(from: board)?.image)
        XCTAssertEqual(copied.width, 80, "off-canvas floating cutout is not clipped")
        XCTAssertEqual(copied.height, 80)
        XCTAssertEqual(try rgba(copied, 40, 55).b, 255, "inside the triangle stays blue")
        XCTAssertEqual(try rgba(copied, 4, 4).a, 0, "transparent corners stay transparent without background fringe")
    }

    @MainActor func testCommandNRequestsClearConfirmationOnlyWhenImageIsOpen() throws {
        let m = AnnotateScreenshotModel()
        let cmdN = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                                                  timestamp: 0, windowNumber: 0, context: nil,
                                                  characters: "n", charactersIgnoringModifiers: "n", isARepeat: false, keyCode: 45))
        XCTAssertFalse(m.handle(cmdN))
        XCTAssertFalse(m.confirmClear)

        m.open(image: try picture(), name: "Shot")
        XCTAssertTrue(m.handle(cmdN))
        XCTAssertTrue(m.confirmClear)
        XCTAssertTrue(m.hasDocument, "image stays until the user confirms the modal")
    }

    // MARK: Live Canvas Mouse Gestures & View Rendering

    @MainActor private func mouseEvent(_ type: NSEvent.EventType, at point: CGPoint, in window: NSWindow) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0,
                                         windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                         clickCount: 1, pressure: 1))
    }

    @MainActor func testCanvasMouseDragSelectsLiftsMovesAndStampsRectangle() throws {
        let m = AnnotateScreenshotModel()
        m.open(image: try splitPicture(width: 200, height: 100), name: "CanvasRect")
        m.setTool(.rectSelect)

        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 600, height: 400),
                              styleMask: [.titled], backing: .buffered, defer: false)
        let canvas = AnnotateCanvasView(model: m)
        canvas.frame = CGRect(x: 0, y: 0, width: 600, height: 400)
        window.contentView = canvas

        // In 600x400 with inset 22, 200x100 scales by min(556/200, 356/100, 3) = 2.78 -> origin (22, 61).
        let scale: CGFloat = 556.0 / 200.0
        let ox: CGFloat = 22, oy: CGFloat = (400 - 100 * scale) / 2
        func winPt(_ ix: CGFloat, _ iy: CGFloat) -> CGPoint {
            canvas.convert(CGPoint(x: ox + ix * scale, y: oy + iy * scale), to: nil)
        }

        // 1. Drag a rectangle over the black left half: (10, 10) -> (60, 60).
        canvas.mouseDown(with: try mouseEvent(.leftMouseDown, at: winPt(10, 10), in: window))
        canvas.mouseDragged(with: try mouseEvent(.leftMouseDragged, at: winPt(60, 60), in: window))
        canvas.mouseUp(with: try mouseEvent(.leftMouseUp, at: winPt(60, 60), in: window))

        let sel = try XCTUnwrap(m.pixelSelection)
        XCTAssertEqual(sel.currentBounds.width, 50, accuracy: 1.5)
        XCTAssertEqual(sel.currentBounds.height, 50, accuracy: 1.5)
        XCTAssertFalse(sel.isFloating)

        // 2. Drag from inside the selection (35, 35) over to the white right half (145, 35).
        canvas.mouseDown(with: try mouseEvent(.leftMouseDown, at: winPt(35, 35), in: window))
        canvas.mouseDragged(with: try mouseEvent(.leftMouseDragged, at: winPt(145, 35), in: window))
        canvas.mouseUp(with: try mouseEvent(.leftMouseUp, at: winPt(145, 35), in: window))
        XCTAssertTrue(m.pixelSelection?.isFloating == true)

        // 3. Click outside to stamp it down.
        canvas.mouseDown(with: try mouseEvent(.leftMouseDown, at: winPt(5, 5), in: window))
        canvas.mouseUp(with: try mouseEvent(.leftMouseUp, at: winPt(5, 5), in: window))
        XCTAssertNil(m.pixelSelection)

        let stamped = try XCTUnwrap(m.document?.image)
        XCTAssertEqual(try rgba(stamped, 35, 35).r, 255, "lifted hole is solid white")
        XCTAssertEqual(try rgba(stamped, 145, 35).r, 0, "moved black block stamped onto white side")
    }

    @MainActor func testCanvasMouseDragCreatesFreeformPolygonSelection() throws {
        let m = AnnotateScreenshotModel()
        m.open(image: try picture(width: 200, height: 100, top: (0, 128, 255), bottom: (0, 128, 255)), name: "CanvasLasso")
        m.setTool(.freeformSelect)

        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 600, height: 400),
                              styleMask: [.titled], backing: .buffered, defer: false)
        let canvas = AnnotateCanvasView(model: m)
        canvas.frame = CGRect(x: 0, y: 0, width: 600, height: 400)
        window.contentView = canvas

        let scale: CGFloat = 556.0 / 200.0
        let ox: CGFloat = 22, oy: CGFloat = (400 - 100 * scale) / 2
        func winPt(_ ix: CGFloat, _ iy: CGFloat) -> CGPoint {
            canvas.convert(CGPoint(x: ox + ix * scale, y: oy + iy * scale), to: nil)
        }

        canvas.mouseDown(with: try mouseEvent(.leftMouseDown, at: winPt(100, 15), in: window))
        canvas.mouseDragged(with: try mouseEvent(.leftMouseDragged, at: winPt(155, 85), in: window))
        canvas.mouseDragged(with: try mouseEvent(.leftMouseDragged, at: winPt(45, 85), in: window))
        canvas.mouseUp(with: try mouseEvent(.leftMouseUp, at: winPt(45, 85), in: window))

        guard case .freeform(let points) = try XCTUnwrap(m.pixelSelection).shape else {
            return XCTFail("Expected a freeform polygon selection")
        }
        XCTAssertGreaterThanOrEqual(points.count, 3)
        m.deletePixelSelection()
        XCTAssertEqual(try rgba(try XCTUnwrap(m.document?.image), 100, 60).r, 255, "inside lasso erased to white")
    }

    @MainActor func testAnnotateScreenshotViewRendersEmptyAndEditorStatesCleanly() throws {
        let model = AnnotateScreenshotModel()

        let snapshotDir = ProcessInfo.processInfo.environment["ANNOTATE_SNAPSHOT_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
        func renderView(named filename: String, dark: Bool, size: CGSize = CGSize(width: 1120, height: 740)) throws {
            let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let controller = NSHostingController(rootView: AnnotateScreenshotView().environment(model).padding(16).background(Theme.background))
            let host = controller.view
            host.frame = CGRect(origin: .zero, size: size)
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            if model.isCanvas {
                // The toolbar can use a wider layout when space is unlimited. Measure the layout
                // SwiftUI actually chooses for this window, including its compact toolbar.
                let layout = controller.sizeThatFits(in: size)
                XCTAssertLessThanOrEqual(layout.width, size.width)
                XCTAssertLessThanOrEqual(layout.height, size.height)
            }
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            XCTAssertEqual(rep.pixelsWide, Int(size.width * window.backingScaleFactor))
            if let snapshotDir, let png = rep.representation(using: .png, properties: [:]) {
                try FileManager.default.createDirectory(at: snapshotDir, withIntermediateDirectories: true)
                try png.write(to: snapshotDir.appendingPathComponent(filename))
            }
        }

        try renderView(named: "01_empty_dark.png", dark: true)
        try renderView(named: "02_empty_light.png", dark: false)

        model.open(image: try picture(width: 800, height: 480, top: (45, 110, 210), bottom: (230, 95, 70)), name: "Demo")
        model.setTool(.rectSelect)
        model.setPixelSelection(.rectangle(CGRect(x: 120, y: 80, width: 320, height: 220)))
        try renderView(named: "03_editor_rect_select.png", dark: true)

        model.setTool(.freeformSelect)
        model.setPixelSelection(.freeform([CGPoint(x: 400, y: 60), CGPoint(x: 560, y: 260), CGPoint(x: 240, y: 260)]))
        model.beginMovingPixelSelection()
        model.movePixelSelection(toOffset: CGSize(width: 120, height: 90))
        try renderView(named: "04_editor_freeform_moved.png", dark: true)

        // The minimum Toolbox window leaves about 450 points for the editor below its header.
        model.startCanvas()
        let box = Annotation(kind: .rectangle, start: CGPoint(x: -95, y: -48), end: CGPoint(x: 95, y: 48),
                             text: "In review", style: AnnotationStyle(color: .blue, width: 2, shadow: false, textSize: 18))
        model.add(box)
        model.select(box.id)
        try renderView(named: "05_canvas_small_dark.png", dark: true, size: CGSize(width: 900, height: 450))
        model.setTool(.arrow)
        model.restyle { $0.direction = .twoWay }
        try renderView(named: "06_canvas_arrows_light.png", dark: false, size: CGSize(width: 900, height: 450))
    }

    // MARK: Supported Formats

    func testSupportedImageFormatsLoadPNGJPGJPEGHEICAndWebP() throws {
        XCTAssertTrue(AnnotateScreenshot.supportedContentTypes.contains(.png))
        XCTAssertTrue(AnnotateScreenshot.supportedContentTypes.contains(.jpeg))
        XCTAssertTrue(AnnotateScreenshot.supportedContentTypes.contains(.heic))
        XCTAssertTrue(AnnotateScreenshot.supportedContentTypes.contains(.webP))

        let source = try picture(width: 80, height: 40)
        let pngURL = dir.appendingPathComponent("sample.png")
        try AnnotateScreenshot.encode(source, as: .png, quality: 1).write(to: pngURL)

        let formats: [(ImageFormat, String)] = [(.png, "png"), (.jpg, "jpg"), (.jpeg, "jpeg"), (.heic, "heic"), (.webp, "webp")]
        for (format, ext) in formats {
            let folder = dir.appendingPathComponent(ext, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let result = try ImageConverter.convert(source: pngURL, settings: ConvertSettings(format: format, quality: 90), into: folder)
            XCTAssertEqual(result.url.pathExtension.lowercased(), ext)
            let loaded = try XCTUnwrap(AnnotateScreenshot.load(result.url), "failed to load .\(ext)")
            XCTAssertEqual(loaded.width, 80, "width mismatch for .\(ext)")
            XCTAssertEqual(loaded.height, 40, "height mismatch for .\(ext)")
        }
    }
}
