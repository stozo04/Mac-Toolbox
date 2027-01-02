import SwiftUI

enum Theme {
    static let background = adaptive(light: 0.94, dark: 0.13)
    static let card = adaptive(light: 1.0, dark: 0.17)
    static let inset = adaptive(light: 0.92, dark: 0.10)
    /// Base for translucent overlays: white on dark, black on light.
    static let tint = adaptive(light: 0.0, dark: 1.0)
    static let stroke = tint.opacity(0.08)
    static let accent = Color.accentColor
    static let corner: CGFloat = 20
    /// Solid warning red that stays strong on both the dark and the light background; text on it is white.
    static let warning = Color(red: 0.82, green: 0.10, blue: 0.12)
    static let info = Color.blue
    static let selection = Color.blue
    /// A deeper blue keeps small white tab titles legible in both appearances.
    static let selectionFill = Color(red: 0.0, green: 0.40, blue: 0.84)
    static let prominentText = Color(nsColor: .alternateSelectedControlTextColor)
    static let attentionText = Color(nsColor: NSColor(white: 0.10, alpha: 1))
    static let attention = Color.orange

    // Small status text needs a darker shade on light surfaces.
    static let success = adaptive(light: NSColor(srgbRed: 0.0, green: 0.44, blue: 0.19, alpha: 1), dark: .systemGreen)
    static let caution = adaptive(light: NSColor(srgbRed: 0.62, green: 0.30, blue: 0.0, alpha: 1), dark: .systemOrange)
    static let error = adaptive(light: NSColor(srgbRed: 0.74, green: 0.10, blue: 0.12, alpha: 1),
                                dark: NSColor(srgbRed: 1, green: 0.45, blue: 0.42, alpha: 1))
    static let assistant = Color.purple
    /// The eraser symbol sits on the cursor's white disc in both appearances.
    static let eraserPink = Color(red: 0.91, green: 0.28, blue: 0.53)
    static let assistantText = Color(nsColor: NSColor(name: nil) { appearance in
        var result = NSColor.systemPurple
        appearance.performAsCurrentDrawingAppearance {
            result = result.blended(withFraction: 0.37, of: .systemIndigo) ?? result
            result = result.blended(withFraction: 0.32, of: .labelColor) ?? result
        }
        return result
    })

    private static func adaptive(light: CGFloat, dark: CGFloat) -> Color {
        adaptive(light: NSColor(white: light, alpha: 1), dark: NSColor(white: dark, alpha: 1))
    }

    private static func adaptive(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        })
    }
}

extension View {
    /// Keep selected tabs visible when another window has keyboard focus.
    func tabSelection(_ selected: Bool, in shape: some Shape) -> some View {
        fontWeight(selected ? .semibold : .regular)
            .foregroundStyle(selected ? Theme.prominentText : Color.primary)
            .background(selected ? Theme.selectionFill : .clear, in: shape)
            .contentShape(shape)
    }

    func cardBackground(corner: CGFloat = Theme.corner) -> some View {
        background(Theme.card, in: RoundedRectangle(cornerRadius: corner, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: corner, style: .continuous).strokeBorder(Theme.stroke))
    }
}
