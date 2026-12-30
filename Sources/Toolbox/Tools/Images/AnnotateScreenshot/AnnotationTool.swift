enum AnnotationTool: String, CaseIterable, Identifiable, Codable {
    case select, freeformSelect, rectSelect, arrow, line, rectangle, ellipse, text, highlight, step, pen, image, blur, crop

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
    /// Tools that leave a mark on the picture (Select, pixel selectors and Crop only change what you see or keep).
    var draws: Bool { self != .select && self != .crop && !isPixelSelect }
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
        case .image: "Choose a picture to place on the canvas"
        case .blur: "Drag to blur or pixelate sensitive areas underneath"
        case .crop: "Trim the image to a smaller frame"
        }
    }

    var help: String { "\(label) (\(key.uppercased())) — \(summary)" }
}
