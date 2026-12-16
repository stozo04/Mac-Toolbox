import Foundation

enum WindowLayout: String, CaseIterable {
    case left = "Left Half", right = "Right Half", top = "Top Half", bottom = "Bottom Half"
    case topLeft = "Top Left", topRight = "Top Right", bottomLeft = "Bottom Left", bottomRight = "Bottom Right"
    case first = "Left Third", middle = "Center Third", last = "Right Third"
    case wideLeft = "Left Two Thirds", wideRight = "Right Two Thirds"
    case fill = "Fill Desktop"

    static let groups: [[WindowLayout]] = [
        [.top, .bottom],
        [.topLeft, .topRight, .bottomLeft, .bottomRight],
        [.first, .middle, .last, .wideLeft, .wideRight]
    ]

    // Use shared cuts in Accessibility coordinates so odd widths leave no gap.
    func frame(in bounds: CGRect) -> CGRect {
        let x = bounds.minX, y = bounds.minY
        let half = x + floor(bounds.width / 2), mid = y + floor(bounds.height / 2)
        let first = x + floor(bounds.width / 3), second = x + floor(bounds.width * 2 / 3)
        let right = bounds.maxX, bottom = bounds.maxY
        func rect(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat) -> CGRect {
            CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
        }
        switch self {
        case .left: return rect(x, y, half, bottom)
        case .right: return rect(half, y, right, bottom)
        case .top: return rect(x, y, right, mid)
        case .bottom: return rect(x, mid, right, bottom)
        case .topLeft: return rect(x, y, half, mid)
        case .topRight: return rect(half, y, right, mid)
        case .bottomLeft: return rect(x, mid, half, bottom)
        case .bottomRight: return rect(half, mid, right, bottom)
        case .first: return rect(x, y, first, bottom)
        case .middle: return rect(first, y, second, bottom)
        case .last: return rect(second, y, right, bottom)
        case .wideLeft: return rect(x, y, second, bottom)
        case .wideRight: return rect(first, y, right, bottom)
        case .fill: return bounds
        }
    }
}
