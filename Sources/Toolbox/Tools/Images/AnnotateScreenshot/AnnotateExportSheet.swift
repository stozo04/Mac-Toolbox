import SwiftUI

/// The toolbar and export shortcut both open this sheet. The drawing itself stays editable.
struct AnnotateExportSheet: View {
    @Bindable var model: AnnotateScreenshotModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Export Image").font(.title2.bold())
                Text(model.isCanvas ? "Save the entire drawing in Downloads." : "Save the annotated image in Downloads.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: 12) {
                HStack {
                    Text("Format")
                    Spacer()
                    ToolboxTabs(title: "Format", selection: $model.format, choices: AnnotateFormat.allCases) {
                        Text($0.rawValue)
                    }.frame(width: 152)
                }
                if model.format == .jpeg {
                    HStack {
                        Text("Quality")
                        Spacer()
                        Slider(value: $model.jpegQuality, in: 0.5...1)
                            .accessibilityLabel("JPEG quality").frame(width: 152)
                        Text("\(Int((model.jpegQuality * 100).rounded()))%")
                            .monospacedDigit().foregroundStyle(.secondary).frame(width: 44, alignment: .trailing)
                    }
                }
            }
            .padding(14).cardBackground(corner: 12)
            HStack {
                Spacer()
                Button("Cancel") { model.showExport = false }.keyboardShortcut(.cancelAction)
                Button("Export") { model.exportImage() }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }
        .padding(22).frame(width: 380).background(Theme.background)
    }
}
