import SwiftUI

/// Describe a result with words and a symbol as well as the shared status color.
struct SuccessLabel: View {
    let title: String

    init(_ title: String) { self.title = title }

    var body: some View {
        Label(title, systemImage: "checkmark.circle").foregroundStyle(Theme.success)
    }
}

/// Native prominent buttons lose their tint when another app has focus.
struct StatusButtonStyle: ButtonStyle {
    enum Kind { case preparation, destructive }
    @Environment(\.isEnabled) private var enabled
    let kind: Kind

    init(_ kind: Kind) { self.kind = kind }

    func makeBody(configuration: Configuration) -> some View {
        let background = kind == .preparation ? Theme.attention : Theme.warning
        let foreground = kind == .preparation ? Theme.attentionText : Theme.prominentText
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        configuration.label
            .font(.body.weight(.medium))
            .foregroundStyle(enabled ? foreground : Color.secondary)
            .padding(.horizontal, 12).frame(minHeight: 24)
            .background(enabled ? background : Theme.tint.opacity(0.07), in: shape)
            .contentShape(shape)
            .opacity(configuration.isPressed ? 0.74 : 1)
    }
}

struct DisconnectButton: View {
    let action: () -> Void

    var body: some View {
        Button("Disconnect", role: .destructive, action: action)
            .buttonStyle(StatusButtonStyle(.destructive))
    }
}
