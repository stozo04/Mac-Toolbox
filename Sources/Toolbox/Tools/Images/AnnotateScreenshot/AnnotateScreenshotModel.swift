import AppKit
import Observation
import SwiftUI

@MainActor @Observable
final class AnnotateScreenshotModel {
    /// Shared so the picture and its marks survive switching to another tool and back.
    static let shared = AnnotateScreenshotModel()

    /// Everything undo has to bring back: the picture (it changes when cropped or replaced) and what is drawn on it.
    struct Document {
        enum Source { case screenshot(CGImage), canvas(CanvasSession) }
        var source: Source
        var annotations: [Annotation] = []
        /// What a saved file is called.
        var name: String

        var image: CGImage? { if case .screenshot(let image) = source { image } else { nil } }
        var canvas: CanvasSession? { if case .canvas(let session) = source { session } else { nil } }
        var size: CGSize { image.map { CGSize(width: $0.width, height: $0.height) } ?? .zero }
        mutating func refreshArrows(touching id: UUID) {
            guard annotations.contains(where: { $0.startShape == id || $0.endShape == id }) else { return }
            CanvasConnections.refresh(in: &annotations, touching: id)
        }

        func matches(_ other: Document) -> Bool { image === other.image && canvas === other.canvas && annotations == other.annotations }
    }

    private(set) var document: Document?
    private(set) var tool = AnnotationTool.arrow
    /// The style the next mark gets. Selecting a mark loads its style here, and changing it restyles the selected mark.
    var style = AnnotationStyle()
    private(set) var selectedID: UUID?
    /// While the Crop tool is picked: the part of the picture that stays, in image pixels.
    private(set) var cropRect: CGRect?
    /// Active pixel region from Rectangle Select or Free-Form Select.
    var pixelSelection: PixelSelection?
    /// Shown when the user clicks New / Clear or presses ⌘N.
    var confirmClear = false
    var showExport = false
    /// The text being typed right now. The canvas shows an editor for it and leaves it out of the drawing.
    private(set) var editingID: UUID?
    var format = AnnotateFormat.png
    var jpegQuality = 0.9

    private(set) var notice: String? {
        didSet {
            if notice != nil { savedURL = nil; copied = false }
        }
    }
    private(set) var savedURL: URL?
    private(set) var copied = false
    private(set) var isCapturing = false
    /// Counts every change to the picture or its marks; views redraw and re-render the thumbnail when it moves.
    private(set) var revision = 0

    let blurs = AnnotateBlurCache()
    let focusMode = CanvasFocus()
    /// Set by the canvas while a text editor is open; ends it and stores what was typed.
    var finishEditing: (() -> Void)?

    private var undoStack: [Document] = []
    private var redoStack: [Document] = []
    private var session: Document?
    private var lastStyleEdit: (id: UUID, at: Date)?
    private var colorBeforeHighlighter: AnnotationColor?
    private var copiedTask: Task<Void, Never>?

    var hasDocument: Bool { document != nil }
    var canvas: CanvasSession? { document?.canvas }
    var isCanvas: Bool { canvas != nil }
    var canExport: Bool { hasDocument && (!isCanvas || !annotations.isEmpty) }
    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    var annotations: [Annotation] { document?.annotations ?? [] }
    var selected: Annotation? { annotations.first { $0.id == selectedID } }
    var unit: CGFloat { isCanvas ? 1 : document.map { AnnotateGeometry.unit(for: $0.size) } ?? 1 }
    var pixelSize: CGSize { document?.size ?? .zero }
    var isCropping: Bool { tool == .crop && cropRect != nil }
    var cropChanged: Bool { cropRect.map { $0 != fullRect } ?? false }
    var hasPixelSelection: Bool { pixelSelection != nil }
    var floatingOverlay: (image: CGImage, origin: CGPoint)? {
        guard let sel = pixelSelection, let image = sel.floatingImage else { return nil }
        return (image, sel.currentFloatingOrigin)
    }
    private var fullRect: CGRect { CGRect(origin: .zero, size: pixelSize) }

    // MARK: Opening

    func open(url: URL) {
        if url.pathExtension.lowercased() == CanvasFile.ext {
            openCanvas(url)
            return
        }
        guard let image = AnnotateScreenshot.load(url) else {
            notice = "macOS could not read \(url.lastPathComponent) as an image."
            return
        }
        open(image: image, name: url.deletingPathExtension().lastPathComponent)
    }

    func open(image: CGImage, name: String? = nil) {
        if let canvas {
            insertPicture(image, at: canvas.viewport.center)
            return
        }
        replace(with: Document(source: .screenshot(image), name: name.map { $0 + " annotated" } ?? "Annotated " + AnnotateScreenshot.dateName()))
    }

    /// Takes whatever picture the pasteboard holds. Returns false when there is none.
    @discardableResult
    func open(from pasteboard: NSPasteboard, at point: CGPoint? = nil) -> Bool {
        if let url = (pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL])?.first,
           url.pathExtension.lowercased() == CanvasFile.ext {
            return openCanvas(url)
        }
        guard let found = AnnotateScreenshot.image(from: pasteboard) else {
            notice = "There is no image on the clipboard."
            return false
        }
        if isCanvas, let point { insertPicture(found.image, at: point) } else { open(image: found.image, name: found.name) }
        return true
    }

    func paste(from pasteboard: NSPasteboard = .general) {
        if !hasDocument || isCanvas {
            open(from: pasteboard)
            return
        }
        let isSelectionCopy = pasteboard.types?.contains(AnnotatePixelOps.selectionPasteboardType) == true
        if isSelectionCopy || tool.isPixelSelect {
            if !pastePixelSelection(from: pasteboard) {
                notice = "There is no image on the clipboard."
            }
            return
        }
        open(from: pasteboard)
    }

    /// A new picture replaces the old one, which stays one undo away.
    private func replace(with next: Document) {
        commitEditing()
        commitPixelSelection()
        if let old = document { record(old) }
        document = next
        session = nil
        lastStyleEdit = nil
        colorBeforeHighlighter = nil
        selectedID = nil
        cropRect = nil
        pixelSelection = nil
        editingID = nil
        savedURL = nil
        copied = false
        showExport = false
        notice = nil
        if isCanvas {
            style = AnnotationStyle(color: .black, width: 2, shadow: false, textSize: 18)
            tool = annotations.isEmpty ? .rectangle : .select
        } else {
            style = AnnotationStyle(color: style.color, width: style.width, shadow: style.shadow, textSize: style.textSize)
            if tool == .crop { tool = .arrow }
        }
        touch()
    }

    func requestClear() {
        guard hasDocument else { return }
        commitEditing()
        confirmClear = true
    }

    func close() {
        commitEditing()
        if isCanvas { focusMode.exit(); tool = .arrow; style = AnnotationStyle() }
        document = nil
        session = nil
        undoStack = []
        redoStack = []
        selectedID = nil
        cropRect = nil
        pixelSelection = nil
        confirmClear = false
        savedURL = nil
        copied = false
        showExport = false
        notice = nil
        touch()
    }

    // MARK: Capturing

    func capture() {
        guard !isCapturing else { return }
        commitEditing()
        isCapturing = true
        notice = nil
        Task {
            defer { isCapturing = false }
            do {
                if let image = try await AnnotateCapture.area() { open(image: image) }
            } catch {
                notice = error.localizedDescription
                Log.warning("Area capture failed", category: "annotate-screenshot", Log.details(error))
            }
        }
    }

    // MARK: Tools

    func setTool(_ new: AnnotationTool) {
        guard new != tool, new.available(onCanvas: isCanvas) else { return }
        if new == .image { choosePicture(); return }
        commitEditing()
        commitPixelSelection()
        if tool == .highlight, let before = colorBeforeHighlighter {
            style.color = before
            colorBeforeHighlighter = nil
        }
        tool = new
        cropRect = nil
        if new != .select { select(nil) }
        switch new {
        case .highlight:
            // Marker is yellow unless the color was picked on purpose; the old color comes back afterwards.
            colorBeforeHighlighter = style.color
            style.color = .yellow
        case .crop:
            cropRect = document == nil ? nil : fullRect
        default:
            break
        }
        touch()
    }

    // MARK: Selecting

    func select(_ id: UUID?) {
        guard id != selectedID else { return }
        if id != nil {
            commitEditing()
            commitPixelSelection()
        }
        selectedID = id
        if let a = selected {
            // The panel shows the mark's own style. The tool's blur and fill details stay as they were for kinds that lack them.
            style = a.style
        }
        touch()
    }

    /// Topmost mark at `point` (image pixels). `tolerance` is in pixels.
    func annotation(at point: CGPoint, tolerance: CGFloat) -> Annotation? {
        annotations.last {
            if isCanvas, $0.kind.supportsLabel {
                return CanvasConnections.contains(point, in: $0, tolerance: tolerance)
            }
            return AnnotateGeometry.hit($0, at: point, tolerance: tolerance, unit: unit)
        }
    }

    // MARK: Editing

    /// Marks the start of one gesture, so a whole drag is one undo step.
    func beginEdit() { session = document }

    func endEdit() {
        if let before = session, let now = document, !before.matches(now) { record(before) }
        session = nil
    }

    /// Runs one change as its own undo step.
    func perform(_ change: () -> Void) {
        guard let before = document else { return }
        change()
        if let now = document, !before.matches(now) { record(before) }
        touch()
    }

    func add(_ a: Annotation) {
        document?.annotations.append(a)
        touch()
    }

    func update(_ a: Annotation) {
        guard let i = annotations.firstIndex(where: { $0.id == a.id }) else { return }
        var mark = a
        if isCanvas, mark.kind.supportsLabel {
            let previous = annotations[i]
            if previous.text != mark.text || previous.style.textSize != mark.style.textSize || previous.box.size != mark.box.size {
                mark.makeRoomForLabel()
            }
            document?.annotations[i] = mark
            document?.refreshArrows(touching: mark.id)
        } else {
            document?.annotations[i] = mark
        }
        touch()
    }

    func remove(_ id: UUID) {
        guard let i = annotations.firstIndex(where: { $0.id == id }) else { return }
        let kind = annotations[i].kind
        document?.annotations.remove(at: i)
        if kind == .step { renumber() }
        if isCanvas, kind.supportsLabel { document?.refreshArrows(touching: id) }
        if selectedID == id { selectedID = nil }
        touch()
    }

    func deleteSelected() {
        guard let id = selectedID else { return }
        commitEditing()
        perform { remove(id) }
    }

    func duplicateSelected() {
        commitEditing()
        guard var copy = selected else { return }
        copy.id = UUID()
        copy = AnnotateGeometry.moved(copy, by: CGSize(width: 14 * unit, height: 14 * unit))
        if copy.kind == .step { copy.number = nextStepNumber }
        perform { add(copy) }
        select(copy.id)
    }

    func bringToFront() { reorder(toFront: true) }
    func sendToBack() { reorder(toFront: false) }

    private func reorder(toFront: Bool) {
        guard let a = selected, let i = annotations.firstIndex(where: { $0.id == a.id }) else { return }
        perform {
            document?.annotations.remove(at: i)
            if toFront { document?.annotations.append(a) } else { document?.annotations.insert(a, at: 0) }
            if a.kind == .step { renumber() }
        }
    }

    func nudge(_ dx: CGFloat, _ dy: CGFloat) {
        guard let a = selected else { return }
        perform { update(AnnotateGeometry.moved(a, by: CGSize(width: dx, height: dy))) }
    }

    /// The number the next step gets.
    var nextStepNumber: Int { (annotations.filter { $0.kind == .step }.map(\.number).max() ?? 0) + 1 }

    /// Steps count 1, 2, 3 in the order they were placed, so deleting one closes the gap.
    private func renumber() {
        guard var list = document?.annotations else { return }
        var n = 0
        for i in list.indices where list[i].kind == .step {
            n += 1
            list[i].number = n
        }
        document?.annotations = list
    }

    /// Stores the text typed into a text mark. An empty text removes the mark.
    func commitText(_ text: String, for id: UUID) {
        defer { editingID = nil; touch() }
        guard let a = annotations.first(where: { $0.id == id }) else { return }
        if text.isEmpty && a.kind == .text {
            remove(id)
        } else {
            var copy = a
            copy.text = text
            update(copy)
        }
        endEdit()
    }

    /// A new text mark has already started its undo step (`beginEdit`); one that is being changed starts it here.
    func beginTextEditing(_ id: UUID) {
        if session == nil { beginEdit() }
        editingID = id
        touch()
    }

    /// Ends any text being typed, keeping it, so saving and copying never miss the last words.
    func commitEditing() {
        guard editingID != nil else { return }
        finishEditing?()
        editingID = nil
    }

    // MARK: Style

    /// Changes the style for what is drawn next and for the selected mark. Dragging a slider is one undo step.
    func restyle(_ change: (inout AnnotationStyle) -> Void) {
        change(&style)
        guard var a = selected else { return }
        a.style = style
        let now = Date()
        if lastStyleEdit?.id != a.id || now.timeIntervalSince(lastStyleEdit?.at ?? .distantPast) > 1 {
            if let before = document { record(before) }
        }
        lastStyleEdit = (a.id, now)
        update(a)
    }

    // MARK: Crop

    func setCrop(_ rect: CGRect) {
        guard tool == .crop else { return }
        cropRect = AnnotateGeometry.fitted(rect, in: pixelSize)
        touch()
    }

    func applyCrop() {
        guard let doc = document, let rect = cropRect?.integral.intersection(fullRect), rect.width >= 1, rect.height >= 1,
              rect != fullRect, let cropped = doc.image?.cropping(to: rect) else {
            cancelCrop()
            return
        }
        record(doc)
        var next = doc
        next.source = .screenshot(cropped)
        // Marks keep their place on the picture, so they move with the new corner.
        next.annotations = doc.annotations.map { AnnotateGeometry.moved($0, by: CGSize(width: -rect.minX, height: -rect.minY)) }
        document = next
        cropRect = nil
        tool = .select
        selectedID = nil
        touch()
    }

    func cancelCrop() {
        cropRect = nil
        tool = .select
        touch()
    }

    // MARK: Undo

    func record(_ before: Document) {
        lastStyleEdit = nil
        undoStack.append(before)
        if undoStack.count > 100 { undoStack.removeFirst() }
        redoStack = []
    }

    func updateImage(_ image: CGImage) {
        document?.source = .screenshot(image)
        touch()
    }

    func selectPixelToolIfNeeded() {
        if !tool.isPixelSelect { tool = .rectSelect }
        selectedID = nil
    }

    func clearNotice() { notice = nil }
    func clearSaved() { savedURL = nil }

    func markCopied() {
        savedURL = nil
        notice = nil
        copied = true
        copiedTask?.cancel()
        copiedTask = Task {
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            if !Task.isCancelled { copied = false }
        }
    }

    func undo() {
        commitEditing()
        guard let previous = undoStack.popLast(), var current = document else { return }
        if let sel = pixelSelection, let floating = sel.floatingImage, let image = current.image,
           let stamped = AnnotatePixelOps.stamp(floating, at: sel.currentFloatingOrigin, onto: image) {
            current.source = .screenshot(stamped)
        }
        pixelSelection = nil
        redoStack.append(current)
        restore(previous)
    }

    func redo() {
        commitEditing()
        guard !redoStack.isEmpty else { return }
        commitPixelSelection()
        guard let next = redoStack.popLast(), let current = document else { return }
        undoStack.append(current)
        restore(next)
    }

    private func restore(_ doc: Document) {
        if doc.canvas == nil { focusMode.exit() }
        if canvas !== doc.canvas {
            tool = .select
            savedURL = nil
            notice = nil
        }
        document = doc
        pixelSelection = nil
        if let selected { style = selected.style } else { selectedID = nil }
        cropRect = tool == .crop ? CGRect(origin: .zero, size: doc.size) : nil
        lastStyleEdit = nil
        touch()
    }

}

extension AnnotateScreenshotModel {
    // MARK: Output

    /// The finished picture at full size, or at `scale` for a thumbnail.
    func rendered(scale: CGFloat = 1, opaque: Bool? = nil) -> CGImage? {
        guard let doc = document else { return nil }
        guard let image = doc.image else { return BlankCanvas.render(doc.annotations) }
        return AnnotateRenderer.render(image: image, annotations: doc.annotations, blurs: blurs, scale: scale,
                                       opaque: opaque ?? (format == .jpeg), floating: floatingOverlay)
    }

    func copy(to pasteboard: NSPasteboard = .general) {
        commitEditing()
        guard canExport else { return }
        do {
            guard let image = rendered(opaque: false) else { throw AnnotateError.encodeFailed }
            let png = try AnnotateScreenshot.encode(image, as: .png, quality: 1)
            pasteboard.clearContents()
            guard pasteboard.setData(png, forType: .png) else { throw AnnotateError.copyFailed }
            if let tiff = NSBitmapImageRep(cgImage: image).tiffRepresentation { pasteboard.setData(tiff, forType: .tiff) }
        } catch {
            notice = error.localizedDescription
            Log.error("Annotated image copy failed", category: "annotate-screenshot", Log.details(error, ["marks": "\(annotations.count)"]))
            return
        }
        markCopied()
        Log.info("Annotated image copied", category: "annotate-screenshot", ["marks": "\(annotations.count)"])
    }

    func requestExport() {
        commitEditing()
        showExport = canExport
    }

    /// Exports a new file in Downloads. The original is never touched.
    func exportImage(into folder: URL? = nil) {
        showExport = false
        commitEditing()
        guard let doc = document, canExport else { return }
        let downloads = folder ?? FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        do {
            guard let image = rendered() else { throw AnnotateError.encodeFailed }
            savedURL = try AnnotateScreenshot.save(image, name: doc.name, format: format, quality: jpegQuality, into: downloads)
            copied = false
            notice = nil
            Log.info("Annotated image saved", category: "annotate-screenshot", ["format": format.rawValue, "marks": "\(doc.annotations.count)"])
        } catch {
            notice = error.localizedDescription
            Log.error("Annotated image save failed", category: "annotate-screenshot", Log.details(error, ["format": format.rawValue, "image_name": doc.name]))
        }
    }

    /// A file to drag into a chat or an email, in the chosen format.
    func dragFile(into folder: URL = FileManager.default.temporaryDirectory.appendingPathComponent("Toolbox Annotated", isDirectory: true)) -> URL? {
        commitEditing()
        guard let doc = document, canExport else { return nil }
        do {
            guard let image = rendered() else { throw AnnotateError.encodeFailed }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = try AnnotateScreenshot.save(image, name: doc.name, format: format, quality: jpegQuality, into: folder)
            notice = nil
            return url
        } catch {
            notice = "The image could not be made ready to drag. Use Export or Copy instead."
            Log.error("Annotated image drag failed", category: "annotate-screenshot", Log.details(error, ["format": format.rawValue, "image_name": doc.name]))
            return nil
        }
    }

    func reveal(_ url: URL) { NSWorkspace.shared.activateFileViewerSelecting([url]) }

    func touch() { revision += 1 }

    // MARK: Blank canvas

    func startCanvas() {
        replace(with: Document(source: .canvas(CanvasSession()), name: AnnotateScreenshot.dateName(prefix: "Canvas")))
    }

    @discardableResult
    func openCanvas(_ url: URL) -> Bool {
        do {
            let file = try CanvasFile.read(url)
            replace(with: Document(source: .canvas(CanvasSession(file: file)), annotations: file.marks, name: file.baseName(of: url)))
            Log.info("Canvas opened", category: "annotate-screenshot", ["marks": "\(file.marks.count)"])
            return true
        } catch {
            notice = error.localizedDescription
            Log.warning("Canvas open failed", category: "annotate-screenshot", Log.details(error, file: url))
            return false
        }
    }

    func saveCanvas(into folder: URL? = nil) {
        commitEditing()
        guard let doc = document, let canvas else { return }
        let downloads = folder ?? FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        do {
            let file = CanvasFile(showsGrid: canvas.viewport.showsGrid, marks: doc.annotations)
            savedURL = try file.save(name: doc.name, into: downloads)
            copied = false
            notice = nil
            Log.info("Canvas saved", category: "annotate-screenshot", ["marks": "\(file.marks.count)"])
        } catch {
            notice = error.localizedDescription
            Log.error("Canvas save failed", category: "annotate-screenshot", Log.details(error, ["marks": "\(annotations.count)"]))
        }
    }

    func fitCanvas() {
        guard let canvas else { return }
        commitEditing()
        canvas.viewport.fit(BlankCanvas.frame(for: annotations), in: canvas.size)
    }

    private func choosePicture() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = AnnotateScreenshot.supportedContentTypes
        panel.prompt = "Add Image"
        if panel.runModal() == .OK, let url = panel.url { open(url: url) }
    }

    private func insertPicture(_ image: CGImage, at point: CGPoint) {
        guard let canvas else { return }
        commitEditing()
        let width = CGFloat(image.width), height = CGFloat(image.height)
        let scale = min(1, max(120, canvas.size.width * 0.6) / width, max(100, canvas.size.height * 0.6) / height) / canvas.viewport.zoom
        let dx = width * scale / 2, dy = height * scale / 2
        let mark = Annotation(kind: .image, start: CGPoint(x: point.x - dx, y: point.y - dy), end: CGPoint(x: point.x + dx, y: point.y + dy),
                              style: style, picture: CanvasPicture(image))
        setTool(.select)
        perform { add(mark) }
        select(mark.id)
        notice = nil
    }

    // MARK: Keys

    /// Handles a key press while this tool is on screen. Returns true when the key was used.
    func handle(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let key = event.charactersIgnoringModifiers ?? ""

        if flags.contains(.command) {
            return handleCommand(key: key.lowercased(), flags: flags)
        }
        guard !flags.contains(.control), !flags.contains(.option) else { return false }

        switch event.keyCode {
        case 51, 117: // delete, forward delete
            guard hasPixelSelection || selected != nil else { return false }
            deleteSelectionOrAnnotation()
            return true
        case 53: // escape
            return handleEscape()
        case 36, 76: // return, enter
            if hasPixelSelection { commitPixelSelection(); return true }
            if isCropping { applyCrop(); return true }
            if let a = selected, a.kind == .text || (isCanvas && a.kind.supportsLabel) {
                NotificationCenter.default.post(name: .annotateEditSelectedText, object: a.id)
                return true
            }
            return false
        case 123, 124, 125, 126: // arrows
            guard hasPixelSelection || selected != nil else { return false }
            let step: CGFloat = flags.contains(.shift) ? 10 : 1
            let dx: CGFloat = event.keyCode == 123 ? -step : event.keyCode == 124 ? step : 0
            let dy: CGFloat = event.keyCode == 125 ? step : event.keyCode == 126 ? -step : 0
            if hasPixelSelection { nudgePixelSelection(dx, dy) } else { nudge(dx, dy) }
            return true
        default:
            break
        }
        guard hasDocument, let character = key.first, !flags.contains(.shift) || character.isLetter, let picked = AnnotationTool(key: character) else { return false }
        guard picked.available(onCanvas: isCanvas) else { return false }
        setTool(picked)
        return true
    }

    private func handleCommand(key: String, flags: NSEvent.ModifierFlags) -> Bool {
        guard !flags.contains(.option), !flags.contains(.control) else { return false }
        switch key {
        case "v": paste(); return true
        case "z": if flags.contains(.shift) { redo() } else { undo() }; return true
        case "c":
            guard hasDocument else { return false }
            if hasPixelSelection { copyPixelSelection() } else { copy() }
            return true
        case "x":
            guard hasDocument, hasPixelSelection else { return false }
            cutPixelSelection()
            return true
        case "n":
            guard hasDocument else { return false }
            requestClear()
            return true
        case "s":
            guard hasDocument else { return false }
            if isCanvas && !flags.contains(.shift) { saveCanvas() } else { requestExport() }
            return true
        case "=", "+", "-", "0", "1":
            guard let canvas else { return false }
            if key == "0" { fitCanvas() }
            else if key == "1" { canvas.viewport.actualSize() }
            else { canvas.viewport.zoom(by: key == "-" ? 0.8 : 1.25) }
            return true
        case "d": guard selected != nil else { return false }; duplicateSelected(); return true
        default: return false
        }
    }

    private func handleEscape() -> Bool {
        if focusMode.isActive { focusMode.exit(); return true }
        if hasPixelSelection { commitPixelSelection(); return true }
        if isCropping { cancelCrop(); return true }
        if selected != nil { select(nil); return true }
        if tool != .select, hasDocument { setTool(.select); return true }
        return false
    }
}

extension Notification.Name {
    /// Asks the canvas to open the editor for the selected text.
    static let annotateEditSelectedText = Notification.Name("AnnotateEditSelectedText")
}
