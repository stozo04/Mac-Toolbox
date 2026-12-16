import Foundation

struct WindowScreens: Equatable {
    let primaryHeight: CGFloat
    let frames: [CGRect]
    var displayIDs: [UInt32] = []

    // Sort in desktop coordinates, independently of which display has the menu bar.
    var orderedDisplays: [CGRect] {
        frames.sorted { ($0.midX, $0.midY) < ($1.midX, $1.midY) }
    }

    func label(for frame: CGRect) -> String {
        let ordered = orderedDisplays
        guard let index = ordered.firstIndex(of: frame) else { return "Display" }
        if ordered.count == 1 { return "More Layouts" }
        if ordered.count == 2 {
            if ordered[0].maxX <= ordered[1].minX { return index == 0 ? "Left Display" : "Right Display" }
            return frame.midY < ordered[1 - index].midY ? "Upper Display" : "Lower Display"
        }
        return "Display \(index + 1)"
    }

    // Both systems use points. Accessibility measures y down from the primary display.
    func flip(_ frame: CGRect) -> CGRect {
        CGRect(x: frame.minX, y: primaryHeight - frame.maxY, width: frame.width, height: frame.height)
    }

    func usable(for window: CGRect) -> CGRect? {
        let candidates = frames.filter { $0.intersects(window) }
        func area(_ frame: CGRect) -> CGFloat {
            let overlap = frame.intersection(window)
            return overlap.width * overlap.height
        }
        return candidates.max { area($0) < area($1) }
    }

    static func fit(_ frame: CGRect, in bounds: CGRect) -> CGRect {
        let width = min(frame.width, bounds.width)
        let height = min(frame.height, bounds.height)
        return CGRect(x: max(bounds.minX, min(frame.minX, bounds.maxX - width)),
                      y: max(bounds.minY, min(frame.minY, bounds.maxY - height)), width: width, height: height)
    }

    static func same(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) <= 1 && abs(a.minY - b.minY) <= 1 &&
        abs(a.maxX - b.maxX) <= 1 && abs(a.maxY - b.maxY) <= 1
    }
}
