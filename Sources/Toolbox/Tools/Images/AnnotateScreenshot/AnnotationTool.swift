import AppKit

enum AnnotationTool: String, CaseIterable, Identifiable, Codable {
    case select, freeformSelect, rectSelect, arrow, line, rectangle, ellipse, text, highlight, step, pen, eraser, image, blur, crop

    var id: String { rawValue }

    var label: String {
        switch self {
        case .select: "Select"
        case .freeformSelect: "Free-Form Select"
        case .rectSelect: "Rectangle Select"
        case .arrow: "Arrow"
        case .line: "Line"
        case .rectangle: "Rectangle"
        case .ellipse: "Ellipse"
        case .text: "Text"
        case .highlight: "Highlighter"
        case .step: "Numbered Step"
        case .pen: "Pen"
        case .eraser: "Eraser"
        case .image: "Add Image"
        case .blur: "Blur"
        case .crop: "Crop"
        }
    }

    var symbol: String {
        switch self {
        case .select: "cursorarrow"
        case .freeformSelect: "lasso"
        case .rectSelect: "rectangle.dashed"
        case .arrow: "arrow.up.right"
        case .line: "line.diagonal"
        case .rectangle: "rectangle"
        case .ellipse: "circle"
        case .text: "textformat"
        case .highlight: "highlighter"
        case .step: "1.circle.fill"
        case .pen: "pencil.tip"
        case .eraser: "eraser"
        case .image: "photo.badge.plus"
        case .blur: "drop.halffull"
        case .crop: "crop"
        }
    }

    /// The key that picks the tool.
    var key: Character {
        switch self {
        case .select: "v"
        case .freeformSelect: "f"
        case .rectSelect: "m"
        case .arrow: "a"
        case .line: "l"
        case .rectangle: "r"
        case .ellipse: "e"
        case .text: "t"
        case .highlight: "h"
        case .step: "n"
        case .pen: "p"
        case .eraser: "x"
        case .image: "i"
        case .blur: "b"
        case .crop: "c"
        }
    }

    init?(key: Character) {
        guard let tool = Self.allCases.first(where: { $0.key == Character(key.lowercased()) }) else { return nil }
        self = tool
    }

    var supportsLabel: Bool { self == .rectangle || self == .ellipse }

    func available(onCanvas: Bool) -> Bool {
        onCanvas ? !isPixelSelect && self != .crop && self != .blur : self != .image
    }

    /// Tools that select raw image pixels (MS Paint-style).
    var isPixelSelect: Bool { self == .freeformSelect || self == .rectSelect }
    /// Only tools that create a mark can appear as a saved annotation.
    var draws: Bool { self != .select && self != .crop && self != .eraser && !isPixelSelect }
    /// Tools whose mark is dragged out between two corners.
    var isBox: Bool { self == .rectangle || self == .ellipse || self == .highlight || self == .image || self == .blur }
    var isLine: Bool { self == .arrow || self == .line }

    var summary: String {
        switch self {
        case .select: "Click, move, resize, or restyle arrows, shapes, and text"
        case .freeformSelect: "Draw a freehand outline to cut, copy, move, or erase part of the image"
        case .rectSelect: "Drag a rectangle to cut, copy, move, or erase part of the image"
        case .arrow: "Draw a directional arrow (hold Shift for 45° angles)"
        case .line: "Draw a straight line (hold Shift for 45° angles)"
        case .rectangle: "Draw an outlined or filled rectangle (hold Shift for a square)"
        case .ellipse: "Draw an outlined or filled oval (hold Shift for a circle)"
        case .text: "Click anywhere on the image to add a text label"
        case .highlight: "Drag to highlight an area with translucent color"
        case .step: "Click to place auto-numbered callout badges (1, 2, 3…)"
        case .pen: "Draw smooth freehand strokes on the image"
        case .eraser: "Hover to preview, then click or drag to erase part of a mark"
        case .image: "Choose a picture to place on the canvas"
        case .blur: "Drag to blur or pixelate sensitive areas underneath"
        case .crop: "Trim the image to a smaller frame"
        }
    }

    var help: String { "\(label) (\(key.uppercased())) — \(summary)" }
}

extension AnnotateScreenshotModel {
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
                startEditing?(a.id)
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
            copy()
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
