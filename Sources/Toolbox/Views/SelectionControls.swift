import SwiftUI

/// A shared alternative to the native macOS segments, which turn gray in an inactive window.
struct ToolboxTabs<Choice: Hashable, Content: View>: View {
    let title: String
    @Binding var selection: Choice
    let choices: [Choice]
    var height: CGFloat = 23
    @ViewBuilder let label: (Choice) -> Content
    @Environment(\.isEnabled) private var enabled
    @Environment(\.controlSize) private var size
    @Environment(\.layoutDirection) private var layout

    var body: some View {
        HStack(spacing: 1) {
            ForEach(choices, id: \.self) { choice in
                Button {
                    if selection != choice { selection = choice }
                } label: {
                    label(choice)
                        .font(size == .small ? .caption : .callout).lineLimit(1)
                        .padding(.horizontal, size == .small ? 4 : 5).fixedSize(horizontal: true, vertical: false)
                        .frame(maxWidth: .infinity, minHeight: height)
                        .tabSelection(selection == choice, in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .focusable(false)
                .accessibilityAddTraits(selection == choice ? .isSelected : [])
            }
        }
        .padding(2).cardBackground(corner: 8)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
        // One Tab stop for the entire group. Individual buttons remain available to VoiceOver.
        .focusable(enabled)
        .onKeyPress(.leftArrow) { move(by: -1) }
        .onKeyPress(.rightArrow) { move(by: 1) }
        .onKeyPress(.space) { .handled }
    }

    private func move(by step: Int) -> KeyPress.Result {
        guard enabled, let index = choices.firstIndex(of: selection) else { return .ignored }
        let next = index + (layout == .rightToLeft ? -step : step)
        if choices.indices.contains(next) { selection = choices[next] }
        return .handled
    }
}

extension View {
    /// Preserve the native radio group’s keyboard and accessibility behavior. Scope the
    /// active appearance to the indicator so it stays blue beside a foreground call.
    func toolboxRadioGroup() -> some View {
        pickerStyle(.radioGroup).labelsHidden()
            .tint(Theme.selection)
            .environment(\.controlActiveState, .key)
    }
}

/// Keep the on-state readable when macOS dims a switch in a background window.
/// Let the native control size its own track and handle keyboard, pointer and VoiceOver.
struct ToolboxSwitchStyle: ToggleStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        Toggle(configuration)
            .toggleStyle(.switch).font(.callout).tint(Theme.selection)
            .background(alignment: .trailing) {
                if configuration.isOn {
                    Toggle("", isOn: .constant(false))
                        .toggleStyle(.switch).labelsHidden().fixedSize().hidden()
                        .background(Theme.selection.opacity(enabled ? 1 : 0.65), in: Capsule())
                        .accessibilityHidden(true).allowsHitTesting(false)
                }
            }
    }
}
