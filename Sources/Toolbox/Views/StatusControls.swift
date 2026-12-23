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

/// Use one visible, labeled treatment for success, attention and failure across the app.
enum StatusTone {
    case success, caution, error

    var color: Color {
        switch self {
        case .success: Theme.success
        case .caution: Theme.caution
        case .error: Theme.error
        }
    }

    var symbol: String {
        switch self {
        case .success: "checkmark.circle.fill"
        case .caution: "exclamationmark.triangle.fill"
        case .error: "exclamationmark.circle.fill"
        }
    }

    var label: String {
        switch self {
        case .success: "Success"
        case .caution: "Warning"
        case .error: "Error"
        }
    }
}

struct StatusBanner<Actions: View>: View {
    let tone: StatusTone
    let text: String
    var dismiss: (() -> Void)?
    @ViewBuilder let actions: Actions

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        HStack(spacing: 10) {
            Image(systemName: tone.symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(tone.color).accessibilityLabel(tone.label)
            Text(verbatim: text).font(.body.weight(.semibold)).foregroundStyle(tone.color)
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            actions
            if let dismiss {
                Button(action: dismiss) {
                    Image(systemName: "xmark").fontWeight(.semibold).frame(width: 24, height: 24).contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(tone.color).accessibilityLabel("Dismiss").help("Dismiss")
            }
        }
        .padding(.vertical, 9).padding(.horizontal, 12)
        .background(tone.color.opacity(0.10), in: shape)
        .overlay(shape.strokeBorder(tone.color.opacity(0.60)))
    }
}
