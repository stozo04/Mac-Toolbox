import SwiftUI

/// Screenshot thumbnails can be dragged into another app. On a blank canvas, dragging anywhere
/// on the floating preview moves it without changing the drawing or its undo history.
struct AnnotatePreview: View {
    let model: AnnotateScreenshotModel
    @State private var thumbnail: CGImage?
    @GestureState private var translation = CGSize.zero

    var body: some View {
        Group {
            if let canvas = model.canvas {
                GeometryReader { proxy in
                    if let thumbnail {
                        floatingPreview(thumbnail, canvas: canvas, area: proxy.size)
                    }
                }
                .padding(14)
            } else {
                screenshotPreview
            }
        }
        .task(id: model.revision) { await renderThumbnail() }
    }

    private func floatingPreview(_ image: CGImage, canvas: CanvasSession, area: CGSize) -> some View {
        let size = CGSize(width: min(164, area.width * 0.29), height: min(108, area.height * 0.28))
        let space = CGSize(width: area.width - size.width, height: area.height - size.height)
        let position = canvas.previewPosition
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        let offset = CanvasPreviewLayout.moved(position, by: translation, in: space)
        return Image(decorative: image, scale: 1).resizable().scaledToFit()
            .padding(6).frame(width: size.width, height: size.height)
            .background(Theme.card, in: shape)
            .overlay(shape.strokeBorder(Theme.tint.opacity(0.25)))
            .shadow(color: Theme.tint.opacity(0.15), radius: 5, y: 2)
            .contentShape(Rectangle())
            .accessibilityLabel("Drawing preview")
            .help("Drag to move the preview")
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .updating($translation) { value, state, _ in state = value.translation }
                .onEnded { canvas.previewPosition = CanvasPreviewLayout.moved(position, by: $0.translation, in: space) })
            .offset(x: offset.x * space.width, y: offset.y * space.height)
    }

    private var screenshotPreview: some View {
        VStack(spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.inset)
                if let thumbnail {
                    Image(decorative: thumbnail, scale: 1).resizable().scaledToFit().padding(6)
                        .onDrag { dragProvider() }
                        .help("Drag into a chat or an email")
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .frame(height: 94)
            Label("Drag this into any app", systemImage: "hand.draw").font(.caption2).foregroundStyle(.secondary)
        }
    }

    private func dragProvider() -> NSItemProvider {
        guard let url = model.dragFile(), let provider = NSItemProvider(contentsOf: url) else { return NSItemProvider() }
        return provider
    }

    private func renderThumbnail() async {
        // Avoid rendering every intermediate frame while a handle is moving.
        try? await Task.sleep(for: .milliseconds(160))
        guard !Task.isCancelled else { return }
        guard let doc = model.document else { thumbnail = nil; return }
        let base = doc.image
        let annotations = doc.annotations
        let scale = min(1, 520 / max(doc.size.width, doc.size.height, 1))
        let blurs = model.blurs
        let floating = model.floatingOverlay
        let image = await Task.detached(priority: .utility) {
            guard let base else { return BlankCanvas.render(annotations, maxSide: 520) }
            return AnnotateRenderer.render(image: base, annotations: annotations, blurs: blurs, scale: scale, opaque: true, floating: floating)
        }.value
        guard !Task.isCancelled else { return }
        thumbnail = image
    }
}

/// Store the relative position so a preview parked in any corner stays there on resize or full screen.
enum CanvasPreviewLayout {
    static func moved(_ position: CGPoint, by delta: CGSize, in space: CGSize) -> CGPoint {
        CGPoint(x: min(1, max(0, position.x + delta.width / max(1, space.width))),
                y: min(1, max(0, position.y + delta.height / max(1, space.height))))
    }
}
