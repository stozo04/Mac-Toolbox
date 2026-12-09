import AVKit
import SwiftUI

/// The open photo or video, with grips to resize it on screen. The file in the vault never changes.
struct VaultViewerContent: View {
    @Environment(VaultModel.self) private var vault
    let item: VaultItem
    @State private var image: CGImage?
    @State private var player: AVPlayer?
    @State private var pictureSize: CGSize?
    @State private var chosenWidth: CGFloat?
    @State private var zoom = VaultPhotoZoom()

    private static let smallestPhotoWidth: CGFloat = 120
    private static let smallestVideoWidth: CGFloat = 240

    var body: some View {
        GeometryReader { window in
            let center = CGPoint(x: window.size.width / 2, y: window.size.height / 2)
            if let pictureSize {
                let layout = VaultViewerLayout(picture: pictureSize, area: window.size,
                                               smallestWidth: item.kind == .video ? Self.smallestVideoWidth : Self.smallestPhotoWidth)
                let size = layout.size(chosenWidth: chosenWidth)
                ZStack {
                    media(size).frame(width: size.width, height: size.height).position(center)
                    ResizeGrips(size: size, center: center) { handle, pulled in
                        chosenWidth = size.width * handle.factor(from: size, to: pulled)
                    }
                }
            } else {
                ProgressView().tint(.white).position(center)
            }
        }
        .overlay(alignment: .bottom) {
            if image != nil { VaultZoomControls(zoom: $zoom).padding(.bottom, 10) }
        }
        .task { await load() }
        .onDisappear {
            autoreleasepool {
                player?.currentItem?.asset.cancelLoading()
                player?.pause()
                player?.replaceCurrentItem(with: nil)
                if let player, vault.player === player { vault.player = nil }
                player = nil
            }
        }
    }

    @ViewBuilder private func media(_ size: CGSize) -> some View {
        if let image {
            VaultZoomablePhoto(image: image, name: item.name, size: size, zoom: $zoom)
        } else if let player {
            PlayerView(player: player, vault: vault)
        }
    }

    private func load() async {
        switch item.kind {
        case .image:
            let url = item.url
            guard let decoded = await Task.detached(priority: .userInitiated, operation: { VaultPicture.uprightImage(at: url) }).value,
                  !Task.isCancelled, !vault.isLocking, vault.viewing == item.id else { return }
            image = decoded
            pictureSize = CGSize(width: decoded.width, height: decoded.height)
        case .video:
            let url = await vault.playableURL(for: item)
            let size = await VaultPicture.uprightVideoSize(at: url)
            guard !Task.isCancelled, !vault.isLocking, vault.viewing == item.id else { return }
            let made = AVPlayer(url: url)
            player = made
            vault.player = made
            pictureSize = size ?? Self.sizeOfUnreadableVideo
            made.play()
        }
    }

    private static let sizeOfUnreadableVideo = CGSize(width: 16, height: 9)
}

private struct VaultZoomablePhoto: View {
    let image: CGImage
    let name: String
    let size: CGSize
    @Binding var zoom: VaultPhotoZoom
    @State private var beforeGesture: VaultPhotoZoom?

    var body: some View {
        Image(image, scale: 1, label: Text(name))
            .resizable()
            .interpolation(.high)
            .frame(width: size.width, height: size.height)
            .scaleEffect(zoom.scale)
            .offset(x: zoom.shift.width * size.width, y: zoom.shift.height * size.height)
            .frame(width: size.width, height: size.height)
            .clipped()
            .contentShape(Rectangle())
            .gesture(DragGesture()
                .onChanged { zoom = zoomBeforeGesture().moved(by: $0.translation, in: size) }
                .onEnded { _ in beforeGesture = nil })
            .simultaneousGesture(MagnifyGesture()
                .onChanged { pinch in
                    let start = zoomBeforeGesture()
                    zoom = start.zoomed(to: start.scale * pinch.magnification, around: pinch.startAnchor)
                }
                .onEnded { _ in beforeGesture = nil })
    }

    private func zoomBeforeGesture() -> VaultPhotoZoom {
        let start = beforeGesture ?? zoom
        beforeGesture = start
        return start
    }
}

struct VaultZoomControls: View {
    @Binding var zoom: VaultPhotoZoom

    var body: some View {
        HStack(spacing: 4) {
            button("minus", help: "Zoom out (⌘−)", key: "-") { zoom = zoom.zoomed(to: zoom.scale / VaultPhotoZoom.step) }
                .disabled(!zoom.isZoomed)
            Button { zoom = VaultPhotoZoom() } label: {
                Text(zoom.scale, format: .percent.precision(.fractionLength(0))).monospacedDigit().frame(width: 56, height: 28)
            }
            .keyboardShortcut("0", modifiers: .command)
            .help("Back to normal (⌘0)")
            button("plus", help: "Zoom in (⌘+)", key: "=", action: zoomIn)
                .disabled(zoom.scale >= VaultPhotoZoom.range.upperBound)
                .background { shiftedPlusKey }
        }
        .buttonStyle(.plain)
        .font(.callout.weight(.semibold))
        .padding(.horizontal, 6)
        .background(.regularMaterial, in: Capsule())
        .environment(\.colorScheme, .dark)
    }

    private func zoomIn() { zoom = zoom.zoomed(to: zoom.scale * VaultPhotoZoom.step) }

    /// "+" is a shifted key on most keyboards, so ⌘+ arrives as "=" or "+" depending on whether Shift is held.
    private var shiftedPlusKey: some View {
        Button("", action: zoomIn).keyboardShortcut("+", modifiers: .command).opacity(0).allowsHitTesting(false).accessibilityHidden(true)
    }

    private func button(_ symbol: String, help: String, key: KeyEquivalent, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).frame(width: 28, height: 28).contentShape(Rectangle()) }
            .keyboardShortcut(key, modifiers: .command)
            .help(help)
            .accessibilityLabel(help)
    }
}

/// Hosts an `AVPlayerView` so the vault can remove and deallocate it synchronously when locking (including during Quit,
/// before SwiftUI dismantles the view): macOS's `AVPlayerView` keeps the video file open until the view itself is gone.
final class VaultPlayerHostView: NSView {
    private var playerView: AVPlayerView?
    private var tornDown = false

    func attach(_ player: AVPlayer) {
        guard !tornDown else { return }
        if let playerView {
            if playerView.player !== player { playerView.player = player }
            return
        }
        let view = AVPlayerView(frame: bounds)
        view.autoresizingMask = [.width, .height]
        view.controlsStyle = .floating
        view.player = player
        addSubview(view)
        playerView = view
    }

    func tearDown() {
        tornDown = true
        guard let view = playerView else { return }
        autoreleasepool {
            if let window = view.window, (window.firstResponder as? NSView)?.isDescendant(of: view) == true {
                window.makeFirstResponder(nil)
            }
            view.player?.currentItem?.asset.cancelLoading()
            view.player?.pause()
            view.player?.replaceCurrentItem(with: nil)
            view.player = nil
            view.removeFromSuperview()
            playerView = nil
        }
    }
}

private struct PlayerView: NSViewRepresentable {
    let player: AVPlayer
    let vault: VaultModel

    func makeNSView(context: Context) -> VaultPlayerHostView {
        let host = VaultPlayerHostView()
        host.attach(player)
        vault.releasePlayerView = { [weak host] in host?.tearDown() }
        return host
    }

    func updateNSView(_ host: VaultPlayerHostView, context: Context) { host.attach(player) }

    static func dismantleNSView(_ host: VaultPlayerHostView, coordinator: ()) { host.tearDown() }
}
