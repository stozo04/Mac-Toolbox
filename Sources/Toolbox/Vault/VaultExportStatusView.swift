import AppKit
import SwiftUI

struct VaultExportStatusView: View {
    @Environment(VaultModel.self) private var vault
    let status: VaultExporter.Status

    var body: some View {
        HStack(spacing: 8) {
            switch status {
            case .saving:
                ProgressView().controlSize(.small)
                Text("Downloading…")
                Button("Cancel") { vault.exporter.cancel() }.controlSize(.small)
            case .saved(let file):
                Label("Downloaded", systemImage: "checkmark.circle")
                RevealButton { NSWorkspace.shared.activateFileViewerSelecting([file]) }
                dismiss
            case .failed(let reason):
                Label("Not downloaded: \(reason)", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).lineLimit(2).help(reason)
                dismiss
            }
        }
        .font(.callout)
    }

    private var dismiss: some View {
        Button { vault.exporter.dismissStatus() } label: { Image(systemName: "xmark") }
            .buttonStyle(.borderless)
            .accessibilityLabel("Dismiss")
    }
}
