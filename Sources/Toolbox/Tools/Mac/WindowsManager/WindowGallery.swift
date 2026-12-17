import AppKit
import ScreenCaptureKit
import SwiftUI

// Pack windows at a common preview height, preserving portrait and landscape proportions.
struct WindowGalleryLayout {
    static let gap: CGFloat = 16
    static let minimumTileWidth: CGFloat = 124
    static let minimumWidth = minimumTileWidth + 48
    struct Tile: Identifiable {
        let id: Int
        let size: CGSize
    }
    let rows: [[Tile]]

    init(sizes: [CGSize], available: CGSize) {
        let width = max(1, available.width)
        let area = width * max(1, available.height) / CGFloat(max(1, sizes.count))
        var height = min(300, max(118, sqrt(area / 1.55) - 42))
        while true {
            let packed = Self.pack(sizes, width: width, height: height)
            let used = packed.reduce(-Self.gap) { total, row in
                total + Self.gap + 30 + (row.map { $0.size.height }.max() ?? 0)
            }
            if used <= available.height || height <= 118 {
                rows = packed
                return
            }
            height = max(118, height - 8)
        }
    }

    private static func pack(_ sizes: [CGSize], width: CGFloat, height: CGFloat) -> [[Tile]] {
        var rows: [[Tile]] = []
        var row: [Tile] = []
        var used: CGFloat = 0
        for (index, size) in sizes.enumerated() {
            let aspect = size.width / max(1, size.height)
            let tileWidth = min(width, max(minimumTileWidth, min(416, height * aspect)))
            let tileHeight = min(360, tileWidth / max(0.1, aspect))
            if !row.isEmpty, used + tileWidth > width {
                rows.append(row)
                row = []
                used = 0
            }
            row.append(Tile(id: index, size: CGSize(width: tileWidth, height: tileHeight)))
            used += tileWidth + Self.gap
        }
        if !row.isEmpty { rows.append(row) }
        return rows
    }
}

extension WindowChoice {
    // Stacked documents can have identical bounds. Never guess which one to show.
    func previewID(in candidates: [WindowCandidate]) -> CGWindowID? {
        let matches = candidates.filter {
            $0.pid == target.owner.pid && $0.isOnScreen && $0.layer == 0 && WindowScreens.same($0.frame, frame)
        }
        if matches.count == 1, let match = matches.first {
            return title.isEmpty || match.title.isEmpty || title == match.title ? match.id : nil
        }
        let titled = matches.filter { !title.isEmpty && $0.title == title }
        return titled.count == 1 ? titled.first?.id : nil
    }
}

struct WindowGallery: View {
    let choices: [WindowChoice]
    let dismiss: () -> Void
    let choose: (WindowChoice) -> Void
    @State private var windows: [UUID: SCWindow] = [:]
    @State private var needsAccess = false
    @State private var previewShown = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                if needsAccess {
                    Text("Allow Screen Recording for window previews.").font(.callout)
                    Button("Open Settings") {
                        dismiss()
                        NSWorkspace.shared.open(RecordScreenModel.screenSettingsURL)
                    }
                }
                Spacer()
                Button("Dismiss", systemImage: "xmark.circle.fill", action: dismiss)
                    .labelStyle(.iconOnly).buttonStyle(.plain).font(.title2)
                    .keyboardShortcut(.cancelAction)
            }.padding(.horizontal, 20).padding(.top, 16)
            GeometryReader { proxy in
                let layout = WindowGalleryLayout(sizes: choices.map { $0.frame.size },
                    available: CGSize(width: proxy.size.width - 48, height: proxy.size.height - 48))
                ScrollView {
                    LazyVStack(spacing: WindowGalleryLayout.gap) {
                        ForEach(layout.rows.indices, id: \.self) { index in
                            HStack(spacing: WindowGalleryLayout.gap) {
                                ForEach(layout.rows[index]) { tile in
                                    let choice = choices[tile.id]
                                    GalleryTile(choice: choice, size: tile.size, window: windows[choice.id],
                                                previewShown: $previewShown) { choose(choice) }
                                }
                            }
                        }
                    }
                    .padding(24)
                    .frame(maxWidth: .infinity, minHeight: proxy.size.height)
                }
                .contentShape(Rectangle())
                .onTapGesture(perform: dismiss)
            }
        }
        .background { Color.clear.contentShape(Rectangle()).onTapGesture(perform: dismiss) }
        .task { await loadWindows() }
    }

    @MainActor private func loadWindows() async {
        guard CGPreflightScreenCaptureAccess() else {
            needsAccess = true
            WindowOperation(.preview).log("Using app icons without Screen Recording access")
            return
        }
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            guard !Task.isCancelled else { return }
            let candidates = content.windows.map {
                WindowCandidate(id: $0.windowID, pid: $0.owningApplication?.processID ?? 0, app: "",
                                title: $0.title ?? "", layer: $0.windowLayer, isOnScreen: $0.isOnScreen, frame: $0.frame)
            }
            for choice in choices {
                guard let id = choice.previewID(in: candidates) else { continue }
                windows[choice.id] = content.windows.first { $0.windowID == id }
            }
        } catch {
            guard !Task.isCancelled else { return }
            needsAccess = !CGPreflightScreenCaptureAccess()
            WindowOperation(.preview).log("Window previews unavailable, using app icons")
        }
    }
}

private struct GalleryTile: View {
    let choice: WindowChoice
    let size: CGSize
    let window: SCWindow?
    @Binding var previewShown: Bool
    let choose: () -> Void
    @State private var thumbnail: NSImage?
    @State private var hovering = false
    @FocusState private var focused: Bool

    var body: some View {
        let app = choice.target.owner
        let title = choice.title.isEmpty ? app.name : choice.title
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        let icon = NSRunningApplication(processIdentifier: app.pid)?.icon
        Button(action: choose) {
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    if let icon { Image(nsImage: icon).resizable().frame(width: 16, height: 16) }
                    Text(title).font(.system(size: 12, weight: .medium)).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                }.padding(.horizontal, 9).frame(height: 30)
                ZStack {
                    Theme.inset
                    if let thumbnail {
                        Image(nsImage: thumbnail).resizable().scaledToFit()
                    } else if let icon {
                        Image(nsImage: icon).resizable().scaledToFit().padding(12).frame(maxHeight: 96)
                    } else {
                        Image(systemName: "macwindow").font(.largeTitle)
                    }
                }.frame(width: size.width, height: size.height)
            }
            .frame(width: size.width)
            .background(Theme.card)
            .clipShape(shape)
            .overlay(shape.strokeBorder(hovering || focused ? Theme.accent : Theme.stroke, lineWidth: hovering || focused ? 3 : 1))
            .shadow(color: Color(nsColor: .shadowColor).opacity(0.28), radius: 6, y: 3)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .focused($focused)
        .onHover { hovering = $0 }
        .accessibilityLabel(title == app.name ? title : "\(title), \(app.name)")
        .help(title)
        .task(id: window?.windowID) {
            guard let window, !Task.isCancelled else { return }
            let image = await CaptureSources.thumbnail(window: window)
            guard !Task.isCancelled else { return }
            thumbnail = image
            if image != nil && !previewShown {
                previewShown = true
                WindowOperation(.preview).log("Window gallery previews available")
            }
        }
        .onDisappear { thumbnail = nil }
    }
}
