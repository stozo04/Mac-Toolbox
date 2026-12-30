import SwiftUI

/// Closed drawings stay in memory until quit. Reopening a window takes the last one back,
/// even if a second window stayed open. New windows reuse closed sessions before making more.
@MainActor
final class AnnotateWindowSession {
    private static var closed: [AnnotateScreenshotModel] = []

    // SwiftUI may construct many RootView values for one window. Only the installed state
    // should take the document left by the previous window.
    lazy var model = Self.closed.popLast() ?? AnnotateScreenshotModel()

    func closing(_ window: NSWindow) {
        guard window === model.focusMode.window else { return }
        model.focusMode.detach()
        guard model.hasDocument else { return }
        model.commitEditing()
        Self.closed.append(model)
    }
}

/// Bind the session to its window for the entire lifetime of the workspace.
struct AnnotateWindow: NSViewRepresentable {
    let focus: CanvasFocus

    final class Reader: NSView {
        weak var focus: CanvasFocus?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { focus?.window = window }
        }
    }

    func makeNSView(context: Context) -> Reader {
        let view = Reader()
        view.focus = focus
        return view
    }

    func updateNSView(_ view: Reader, context: Context) {}
}

/// The drawing and camera stay in the same window. Leave native full screen on exit only if
/// this control entered it, so an already full-screen Toolbox stays that way.
@MainActor @Observable
final class CanvasFocus {
    @ObservationIgnored weak var window: NSWindow?
    private(set) var isActive = false
    var showsInspector = false
    private enum FullScreen { case idle, entering, entered, exiting }
    private var fullScreen = FullScreen.idle

    func toggle() {
        if isActive { exit(); return }
        guard let window, fullScreen != .exiting else { return }
        isActive = true
        showsInspector = false
        guard fullScreen == .idle, !window.styleMask.contains(.fullScreen) else { return }
        fullScreen = .entering
        window.toggleFullScreen(nil)
    }

    func exit() {
        isActive = false
        guard fullScreen == .entered, let window else { return }
        fullScreen = .exiting
        window.toggleFullScreen(nil)
    }

    func windowEntered(_ notification: Notification) {
        guard let sender = notification.object as? NSWindow, window === sender, fullScreen == .entering else { return }
        // AppKit ignores a second toggle inside didEnter. Finish the transition on the next turn
        // and honor an Escape or navigation that arrived while the window was still animating.
        DispatchQueue.main.async { [weak self, weak sender] in
            guard let self, let sender, window === sender, fullScreen == .entering else { return }
            fullScreen = .entered
            if !isActive { exit() }
        }
    }

    func windowExited(_ notification: Notification) {
        guard let sender = notification.object as? NSWindow, window === sender else { return }
        reset()
    }

    func detach() {
        window = nil
        reset()
    }

    private func reset() {
        isActive = false
        fullScreen = .idle
    }
}

/// Navigation stays outside the drawing so even a corner of the viewport can be used for a mark.
struct BlankCanvasControls: View {
    @Bindable var canvas: CanvasSession
    @Binding var showsPreview: Bool
    let focus: CanvasFocus
    let fit: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Toggle(isOn: $canvas.viewport.showsGrid) { Text("Dot grid").padding(.trailing, 4) }
                .toggleStyle(ToolboxSwitchStyle()).controlSize(.small).fixedSize()
                .help("Show guide dots on the canvas. Exports always use plain white.")
            Toggle("Preview", isOn: $showsPreview)
                .toggleStyle(.checkbox).font(.callout).tint(Theme.selection).fixedSize()
                .help("Show a movable preview of the entire drawing")
            // The hint only gets leftover space. It should never wrap or displace a control.
            Spacer(minLength: 4).overlay {
                ViewThatFits(in: .horizontal) {
                    Text("Space-drag to pan · Pinch to zoom").fixedSize()
                    Text("Space-drag to pan").fixedSize()
                    Color.clear.frame(width: 0, height: 0)
                }
                .font(.caption).foregroundStyle(.secondary)
            }
            HStack(spacing: 2) {
                Button { canvas.viewport.zoom(by: 0.8) } label: {
                    Image(systemName: "minus").frame(width: 24, height: 24).contentShape(Rectangle())
                }
                .accessibilityLabel("Zoom out").help("Zoom out (⌘−)")
                .disabled(canvas.viewport.zoom <= 0.05)
                Button { canvas.viewport.actualSize() } label: {
                    Text(canvas.viewport.zoom < 0.01 ? "<1%" : "\(Int((canvas.viewport.zoom * 100).rounded()))%")
                        .monospacedDigit().frame(minWidth: 44, minHeight: 24).contentShape(Rectangle())
                }
                .help("Actual size (⌘1)")
                Button { canvas.viewport.zoom(by: 1.25) } label: {
                    Image(systemName: "plus").frame(width: 24, height: 24).contentShape(Rectangle())
                }
                .accessibilityLabel("Zoom in").help("Zoom in (⌘+)")
                .disabled(canvas.viewport.zoom >= 8)
            }
            .buttonStyle(.plain).font(.callout)
            .background(Theme.inset, in: RoundedRectangle(cornerRadius: 7))
            Button(action: fit) { Label("Fit", systemImage: "viewfinder") }
                .controlSize(.small).help("Fit the whole drawing in view (⌘0)")
            Button(action: focus.toggle) {
                Label(focus.isActive ? "Exit" : "Full Screen", systemImage: focus.isActive ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
            }
            .fixedSize().controlSize(.small)
            .help(focus.isActive ? "Return to Annotate Screenshot (Esc)" : "Focus on the canvas in full screen")
        }
        .padding(.horizontal, 14).padding(.vertical, 7)
        .background(Theme.card)
    }
}
