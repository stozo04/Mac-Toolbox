import SwiftUI
import UniformTypeIdentifiers

struct AnnotateScreenshotView: View {
    @Environment(AnnotateScreenshotModel.self) private var model
    @State private var monitor: Any?
    @State private var targeted = false
    @FocusState private var effectFocused: Bool

    var body: some View {
        Group {
            if model.hasDocument { editor } else { empty }
        }
        .onAppear {
            installKeys()
            clearSearchFocus()
        }
        .task(id: model.notice) {
            guard model.notice != nil else { return }
            try? await Task.sleep(for: .seconds(7))
            if !Task.isCancelled { model.clearNotice() }
        }
        .onChange(of: model.hasDocument) { _, _ in
            clearSearchFocus()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { note in
            if let window = note.object as? NSWindow, window === model.focusMode.window { model.canvas?.spaceDown = false }
        }
        .onDisappear {
            model.canvas?.spaceDown = false
            model.commitEditing()
            model.focusMode.exit()
            removeKeys()
        }
    }

    // MARK: Empty state

    private var empty: some View {
        HStack(alignment: .top, spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(Theme.inset)
                VStack(spacing: 12) {
                    Image(systemName: "photo").font(.system(size: 24))
                        .frame(width: 52, height: 52)
                        .background(Theme.inset, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    VStack(spacing: 4) {
                        Text("Start with an image or a blank canvas").font(.headline)
                        Text("Drop an image or press ⌘V to paste · PNG, JPG, JPEG, HEIC, WebP")
                            .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                    HStack(spacing: 8) {
                        Button { chooseFile() } label: { Label("Upload", systemImage: "tray.and.arrow.up") }
                            .buttonStyle(.borderedProminent)
                        Button { model.capture() } label: { Label("Capture Area", systemImage: "viewfinder") }
                        Button { model.startCanvas() } label: { Label("Blank Canvas", systemImage: "square.and.pencil") }
                    }
                    .disabled(model.isCapturing)
                    Button("Open Saved Canvas…") { chooseFile(canvasOnly: true) }
                        .buttonStyle(.link).font(.callout).disabled(model.isCapturing)
                    if let notice = model.notice {
                        StatusBanner(tone: .error, text: notice, dismiss: model.clearNotice) { }
                    }
                    Label("Processed on this Mac. Originals stay untouched.", systemImage: "lock.fill")
                        .font(.caption2).foregroundStyle(.secondary).padding(.top, 2)
                }
                .padding(.horizontal, 28).padding(.vertical, 32)
                .frame(maxWidth: 460)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(targeted ? Theme.accent : Theme.tint.opacity(0.22), style: StrokeStyle(lineWidth: 1.75, dash: [6, 4]))
                )
                .padding(24)
            }
            .fileDrop(isTargeted: $targeted) { if let url = $0.first { model.open(url: url) } }
            shortcuts.frame(width: 240)
        }
    }

    private var shortcuts: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Tools").font(.headline)
            Text("Pick one from the toolbar, or press its key.").font(.caption).foregroundStyle(.secondary)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Array(AnnotationTool.allCases.filter { $0.available(onCanvas: false) }.enumerated()), id: \.element) { index, tool in
                        if index > 0 { Divider() }
                        HStack(spacing: 10) {
                            AnnotationToolIcon(tool: tool).frame(width: 20).foregroundStyle(.secondary)
                            Text(tool.label).font(.callout)
                            Spacer()
                            Text(String(tool.key).uppercased())
                                .font(.caption.monospaced()).foregroundStyle(.secondary)
                                .frame(width: 22, height: 20)
                                .background(Theme.card, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                        }
                        .frame(height: 30)
                        .help(tool.help)
                    }
                }
                .padding(.horizontal, 10)
                .background(Theme.inset, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .scrollIndicators(.hidden)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(16).cardBackground(corner: 24)
    }

    // MARK: Editor

    private var editor: some View {
        @Bindable var model = model
        return HStack(alignment: .top, spacing: 14) {
            VStack(spacing: 12) {
                toolbar.zIndex(1)
                canvas
            }
            if !model.focusMode.isActive || model.focusMode.showsInspector {
                inspector.frame(width: 240)
            }
        }
        .quitClosableSheet(isPresented: $model.showExport) { AnnotateExportSheet(model: model) }
        .alert(model.isCanvas ? "Clear this canvas?" : "Clear current image?", isPresented: $model.confirmClear) {
            Button("Cancel", role: .cancel) {}
            if model.isCanvas {
                Button("Clear Canvas", role: .destructive) { model.close() }
            } else {
                Button("Clear Image") { model.close() }.keyboardShortcut(.defaultAction)
            }
        } message: {
            Text(model.isCanvas ? "Unsaved changes will be lost. Use Save Canvas to keep an editable copy."
                 : "This removes the current screenshot and its annotations so you can start fresh. Unsaved changes will be lost.")
        }
    }

    private var toolbar: some View {
        ViewThatFits(in: .horizontal) {
            toolbarButtons(compact: false)
            toolbarButtons(compact: true)
        }
        .padding(6)
        .cardBackground(corner: 16)
    }

    private func toolbarButtons(compact: Bool) -> some View {
        HStack(spacing: compact ? 0 : 2) {
            ForEach(AnnotationTool.allCases.filter { $0.available(onCanvas: model.isCanvas) }) { tool in
                ToolIconButton(tool: tool, selected: model.tool == tool, titleBelow: model.focusMode.isActive) { model.setTool(tool) }
                if tool == .rectSelect || tool == .crop || (model.isCanvas && (tool == .select || tool == .eraser)) { toolbarDivider }
            }
            Spacer(minLength: 8)
            IconButton(symbol: "arrow.uturn.backward", help: "Undo (⌘Z) — Revert the last change", enabled: model.canUndo) { model.undo() }
            IconButton(symbol: "arrow.uturn.forward", help: "Redo (⇧⌘Z) — Reapply the last undone change", enabled: model.canRedo) { model.redo() }
            toolbarDivider
            IconButton(symbol: "doc.badge.plus", help: "New / Clear (⌘N) — Return to the start of Annotate Screenshot") { model.requestClear() }
            IconButton(symbol: "trash", help: "Delete (⌫) — Delete the selected annotation or erase the selected region",
                       enabled: model.selected != nil || model.hasPixelSelection, role: .destructive) { model.deleteSelectionOrAnnotation() }
            IconButton(symbol: "doc.on.doc", help: model.hasPixelSelection ? "Copy selection to clipboard (⌘C)" : "Copy image to clipboard (⌘C)",
                       enabled: model.canExport) { model.copy() }
            Button { model.requestExport() } label: { Label("Export", systemImage: "square.and.arrow.up").fixedSize() }
                .buttonStyle(.borderedProminent).tint(Theme.selectionFill)
                .disabled(!model.canExport)
                .help(model.isCanvas ? "Export the entire drawing (⇧⌘S)" : "Export the annotated image (⌘S)")
            if model.focusMode.isActive {
                toolbarDivider
                IconButton(symbol: "sidebar.right", help: model.focusMode.showsInspector ? "Hide right panel" : "Show right panel", selected: model.focusMode.showsInspector) {
                    model.focusMode.showsInspector.toggle()
                }
            }
        }
        .controlSize(compact ? .small : .regular)
    }

    private var toolbarDivider: some View {
        Rectangle().fill(Theme.stroke).frame(width: 1, height: 18).padding(.horizontal, 5)
    }

    private var canvas: some View {
        @Bindable var model = model
        return VStack(spacing: 0) {
            AnnotateCanvas(model: model, revision: model.revision, viewport: model.canvas?.viewport, spaceDown: model.canvas?.spaceDown == true)
                .background {
                    if let session = model.canvas {
                        GeometryReader { proxy in
                            Color.clear.onChange(of: proxy.size, initial: true) { _, size in session.resize(to: size, marks: model.annotations) }
                        }
                        .id(ObjectIdentifier(session))
                    }
                }
                .overlay {
                    if model.showsPreview, model.canExport, let session = model.canvas {
                        AnnotatePreview(model: model).id(ObjectIdentifier(session))
                    }
                }
                .overlay { if model.isCapturing { ProgressView().controlSize(.small) } }
                .overlay(alignment: .top) {
                    fileStatus.frame(maxWidth: 390).background(Theme.card, in: RoundedRectangle(cornerRadius: 10)).padding(12)
                }
            if let session = model.canvas {
                BlankCanvasControls(canvas: session, showsPreview: $model.showsPreview, focus: model.focusMode, fit: model.fitCanvas)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.inset)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Theme.stroke))
    }

    // MARK: Inspector

    /// Keep the document actions visible while a long list of tool settings scrolls independently.
    private var inspector: some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollView {
                Group {
                    if model.tool == .crop {
                        cropSection
                    } else if model.tool == .eraser {
                        eraserSection
                    } else if model.tool.isPixelSelect || model.hasPixelSelection {
                        pixelSelectionSection
                    } else {
                        styleSection
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14).padding(.top, 14).padding(.bottom, 2)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicatorsFlash(trigger: focus)
            .id(focus)
            VStack(alignment: .leading, spacing: 10) {
                Divider()
                if model.isCanvas {
                    canvasSection
                } else {
                    imageSection
                    AnnotatePreview(model: model)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 14).padding(.bottom, 14)
        }
        .cardBackground(corner: 24)
    }

    /// What the controls apply to: the selected mark, or else the tool.
    private var focus: AnnotationTool { model.selected?.kind ?? model.tool }

    private var styleTitle: String {
        if let mark = model.selected { return mark.kind == .image ? "Selected Image" : "Selected \(mark.kind.label)" }
        return focus == .select ? "Style" : focus.label
    }

    private var styleSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(styleTitle).font(.headline)
                Spacer()
            }
            if focus == .select {
                Text(model.isCanvas ? "Drag a mark to move it or empty space to pan. Drop or paste an image to add it." : "Click a mark to move it or change how it looks.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                if focus != .blur && focus != .image { colorControls }
                VStack(spacing: 0) {
                    if focus == .arrow {
                        row("Direction") {
                            Picker("Direction", selection: styleBinding(\.direction)) {
                                ForEach(ArrowDirection.allCases, id: \.self) { direction in
                                    Text(direction.rawValue).tag(direction)
                                }
                            }
                            .pickerStyle(.menu).labelsHidden().fixedSize()
                        }
                    }
                    if [.arrow, .line, .rectangle, .ellipse, .pen, .step].contains(focus) {
                        sliderRow(focus == .step ? "Size" : "Width", value: styleBinding(\.width), range: 1...12, label: "\(Int(model.style.width))")
                    }
                    if focus == .text || (model.isCanvas && focus.supportsLabel && (model.editingID != nil || model.selected?.text.isEmpty == false)) {
                        sliderRow("Text size", value: styleBinding(\.textSize), range: 10...90, label: "\(Int(model.style.textSize))")
                    }
                    if focus == .blur {
                        row("Effect") {
                            ToolboxTabs(title: "Effect", selection: styleBinding(\.blurStyle), choices: BlurStyle.allCases) {
                                Text($0.rawValue)
                            }.focused($effectFocused).fixedSize()
                        }
                        sliderRow("Amount", value: styleBinding(\.blurAmount), range: 1...8, label: "\(Int(model.style.blurAmount))")
                    }
                    if focus.supportsLabel {
                        HStack {
                            Toggle("Fill", isOn: styleBinding(\.filled))
                            Spacer()
                            Toggle("Shadow", isOn: styleBinding(\.shadow))
                        }
                        .toggleStyle(ToolboxSwitchStyle()).controlSize(.small).frame(height: 32)
                    } else if ![.highlight, .blur].contains(focus) {
                        row("Shadow") { Toggle("Shadow", isOn: styleBinding(\.shadow)).labelsHidden().toggleStyle(ToolboxSwitchStyle()).controlSize(.small) }
                    }
                }
                .padding(.horizontal, 10)
                .background(Theme.inset, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                if model.selected != nil { selectionActions }
                if focus == .blur {
                    Text("Blur hides the screenshot underneath, never your other marks.").font(.caption2).foregroundStyle(.secondary)
                }
                if focus == .text {
                    Text(model.editingID == nil ? "Click to type. Press Return to finish." : "Press Return to finish, Shift-Return for a new line.")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                if focus == .step {
                    Text("Each click adds the next number.").font(.caption2).foregroundStyle(.secondary)
                }
                if focus == .image {
                    Text("Drag a corner to resize proportionally, or a side to stretch.").font(.caption).foregroundStyle(.secondary)
                } else if model.isCanvas && focus.supportsLabel {
                    Text(model.editingID == nil ? "Double-click to label a shape. Shift-drag for a square or circle." : "Return finishes the label. Shift-Return adds a line.")
                        .font(.caption).foregroundStyle(.secondary)
                } else if model.isCanvas && focus == .arrow {
                    Text("Drag from one shape to another to connect them. Drag an end away to detach it.").font(.caption).foregroundStyle(.secondary)
                } else if focus.isLine || focus.isBox {
                    Text("Hold Shift to keep it straight or square.").font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var colorControls: some View {
        HStack(spacing: 1) {
            ForEach(AnnotationColor.palette, id: \.self) { swatch in
                Button { model.restyle { $0.color = swatch } } label: {
                    Circle().fill(swatch.color)
                        .overlay(Circle().strokeBorder(Theme.tint.opacity(0.25), lineWidth: 1))
                        .frame(width: 16, height: 16).padding(2)
                        .overlay(Circle().strokeBorder(Theme.accent, lineWidth: model.style.color == swatch ? 2 : 0))
                }
                .buttonStyle(.plain)
                .help(swatch.paletteName)
                .accessibilityLabel(swatch.paletteName)
                .accessibilityAddTraits(swatch == model.style.color ? .isSelected : [])
            }
            Spacer(minLength: 1)
            ColorPicker("Custom color", selection: Binding(get: { model.style.color.color }, set: { c in model.restyle { $0.color = AnnotationColor(c) } }),
                        supportsOpacity: false).labelsHidden().controlSize(.small).help("Custom color")
        }
    }

    private var selectionActions: some View {
        HStack(spacing: 6) {
            IconButton(symbol: "plus.square.on.square", help: "Duplicate (⌘D)", bordered: true) { model.duplicateSelected() }
            IconButton(symbol: "square.3.layers.3d.top.filled", help: "Bring to Front", bordered: true) { model.bringToFront() }
            IconButton(symbol: "square.3.layers.3d.bottom.filled", help: "Send to Back", bordered: true) { model.sendToBack() }
            IconButton(symbol: "trash", help: "Delete (⌫)", bordered: true, role: .destructive) { model.deleteSelected() }
        }
    }

    private var eraserSection: some View {
        @Bindable var model = model
        return VStack(alignment: .leading, spacing: 9) {
            Text(AnnotationTool.eraser.label).font(.headline)
            sliderRow("Size", value: $model.eraserSize, range: 4...60, label: "\(Int(model.eraserSize))")
                .padding(.horizontal, 10)
                .background(Theme.inset, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            Text("Hover to preview. Start on a mark to erase just that mark, or start in empty space to erase across several.")
                .font(.caption).foregroundStyle(.secondary)
            Text("Images and blur regions stay protected.")
                .font(.caption2).foregroundStyle(.secondary)
        }
    }

    private var pixelSelectionSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(model.tool.isPixelSelect ? model.tool.label : "Selection").font(.headline)
            if let sel = model.pixelSelection {
                let bounds = sel.currentBounds
                Text("\(Int(bounds.width.rounded())) × \(Int(bounds.height.rounded())) px").font(.callout).monospacedDigit()
                HStack(spacing: 6) {
                    IconButton(symbol: "scissors", help: "Cut selection (⌘X) — Copy and fill area with white", bordered: true) { model.cutPixelSelection() }
                    IconButton(symbol: "doc.on.doc", help: "Copy selection (⌘C) — Copy selected pixels to clipboard", bordered: true) { model.copy() }
                    IconButton(symbol: "trash", help: "Delete selection (⌫) — Erase selected area to white", bordered: true, role: .destructive) { model.deletePixelSelection() }
                }
                Button("Done") { model.commitPixelSelection() }
                    .controlSize(.small)
                Text("Drag inside to move. Press ⌘C, then ⌘N to clear and ⌘V to work on just this area.")
                    .font(.caption2).foregroundStyle(.secondary)
            } else {
                Text(model.tool == .freeformSelect
                     ? "Draw a freehand outline around the area you want to cut, copy, move, or erase."
                     : "Drag a rectangle around the area you want to cut, copy, move, or erase.")
                    .font(.caption).foregroundStyle(.secondary)
                if model.tool == .rectSelect {
                    Text("Hold Shift to select a square.").font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var cropSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Crop").font(.headline)
            Text("Drag the edges or corners to choose what to keep. Your marks move with the picture.").font(.caption).foregroundStyle(.secondary)
            if let crop = model.cropRect {
                Text("\(Int(crop.width.rounded())) × \(Int(crop.height.rounded())) px").font(.callout).monospacedDigit()
            }
            HStack {
                Button("Cancel") { model.cancelCrop() }
                Button("Apply Crop") { model.applyCrop() }
                    .buttonStyle(.borderedProminent)
                    .disabled(!model.cropChanged)
            }
            Text("Press Return to apply, Esc to cancel.").font(.caption2).foregroundStyle(.secondary)
        }
    }

    // MARK: Files

    private var canvasSection: some View {
        HStack {
            Button("Open…") { chooseFile(canvasOnly: true) }
                .help("Open an editable Toolbox canvas")
            Button { model.saveCanvas() } label: {
                Label("Save Canvas", systemImage: "square.and.arrow.down").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent).tint(Theme.selectionFill)
            .help("Save an editable copy in Downloads (⌘S)")
        }
    }

    private var imageSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Image").font(.headline)
                Spacer()
                Text("\(Int(model.pixelSize.width)) × \(Int(model.pixelSize.height))").font(.caption).monospacedDigit().foregroundStyle(.secondary)
            }
            HStack(spacing: 6) {
                Button("Open…") { chooseFile() }
                Button { model.capture() } label: { Label("Capture", systemImage: "viewfinder") }
                    .disabled(model.isCapturing)
                    .help("Select part of the screen to annotate")
                Spacer(minLength: 0)
                Button { model.requestClear() } label: { Image(systemName: "xmark") }
                    .help("New / Clear (⌘N) — Remove the current image and return to the upload screen")
            }
            .controlSize(.small)
            Text("Press ⌘V to paste another picture.").font(.caption2).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var fileStatus: some View {
        if let notice = model.notice {
            StatusBanner(tone: .error, text: notice, dismiss: model.clearNotice) { }
        } else if model.copied {
            StatusBanner(tone: .success, text: "Copied to clipboard") { }
        } else if let url = model.savedURL {
            StatusBanner(tone: .success, text: url.pathExtension == CanvasFile.ext ? "Canvas saved to Downloads" : "Image exported to Downloads", dismiss: model.clearSaved) {
                RevealButton { model.reveal(url) }
            }
            .task(id: url) {
                try? await Task.sleep(for: .seconds(4))
                if !Task.isCancelled { model.clearSaved() }
            }
        }
    }

    // MARK: Pieces

    private func row<Content: View>(_ title: String, @ViewBuilder _ control: () -> Content) -> some View {
        HStack { Text(title).font(.callout).fixedSize(); Spacer(minLength: 4); control() }.frame(height: 32)
    }

    private func sliderRow(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, label: String) -> some View {
        HStack(spacing: 6) {
            Text(title).font(.callout).fixedSize()
            Spacer(minLength: 4)
            Slider(value: value, in: range, step: 1).frame(width: 84).accessibilityLabel(title)
            Text(label).font(.caption).foregroundStyle(.secondary).monospacedDigit().frame(width: 24, alignment: .trailing)
        }
        .frame(height: 32)
    }

    private func styleBinding<Value>(_ keyPath: WritableKeyPath<AnnotationStyle, Value>) -> Binding<Value> {
        Binding(get: { model.style[keyPath: keyPath] }, set: { new in model.restyle { $0[keyPath: keyPath] = new } })
    }

    // MARK: Actions

    private func chooseFile(canvasOnly: Bool = false) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = canvasOnly ? CanvasFile.types : AnnotateScreenshot.supportedContentTypes
        if canvasOnly {
            panel.title = "Open Canvas"
            panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        }
        if panel.runModal() == .OK, let url = panel.url { model.open(url: url) }
    }

    // MARK: Keys

    /// Tool keys, ⌘Z, ⌘V and the rest work whenever this tool is on screen and nothing is being typed.
    private func installKeys() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { event in
            guard let window = event.window, window === model.focusMode.window else { return event }
            if event.type == .keyUp {
                if event.keyCode == 49, model.canvas?.spaceDown == true {
                    model.canvas?.spaceDown = false
                    if let view = window.contentView { window.invalidateCursorRects(for: view) }
                }
                return event
            }
            guard !model.showExport, window.attachedSheet == nil else { return event }
            // Let a focused option group handle arrows before the canvas can nudge the selection.
            if effectFocused, (123...126).contains(event.keyCode) { return event }
            if window.firstResponder is NSText {
                if event.keyCode == 53, model.focusMode.isActive {
                    model.commitEditing()
                    model.focusMode.exit()
                    return nil
                }
                // If the top-bar Search field has focus, ⌘V with an image on the clipboard still pastes into Annotate Screenshot.
                let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                let isPasteImage = flags == .command && event.charactersIgnoringModifiers?.lowercased() == "v"
                    && !(window.firstResponder is AnnotateTextView)
                    && AnnotateScreenshot.image(from: .general) != nil
                let isCanvasSave = model.isCanvas && window.firstResponder is AnnotateTextView && flags.contains(.command) && event.charactersIgnoringModifiers?.lowercased() == "s"
                guard isPasteImage || isCanvasSave else { return event }
            } else if event.keyCode == 49, !effectFocused, let canvas = model.canvas, event.modifierFlags.isDisjoint(with: [.command, .control, .option]) {
                canvas.spaceDown = true
                NSCursor.openHand.set()
                return nil
            }
            let used = MainActor.assumeIsolated { model.handle(event) }
            return used ? nil : event
        }
    }

    private func clearSearchFocus() {
        DispatchQueue.main.async {
            if let window = model.focusMode.window, window.firstResponder is NSText, !(window.firstResponder is AnnotateTextView) {
                window.makeFirstResponder(nil)
            }
        }
    }

    private func removeKeys() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

/// Renders an annotation tool icon, using classic MS Paint dashed star and dashed rectangle shapes for pixel selectors.
private struct AnnotationToolIcon: View {
    let tool: AnnotationTool

    var body: some View {
        switch tool {
        case .freeformSelect:
            DashedStarShape()
                .stroke(style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round, dash: [2.2, 2.0]))
                .frame(width: 15, height: 15)
        case .rectSelect:
            RoundedRectangle(cornerRadius: 1.5)
                .stroke(style: StrokeStyle(lineWidth: 1.4, lineCap: .butt, dash: [2.8, 2.0]))
                .frame(width: 15, height: 12)
        default:
            Image(systemName: tool.symbol)
                .font(.system(size: 14, weight: .medium))
        }
    }
}

/// Classic 5-point MS Paint free-form selection star.
private struct DashedStarShape: Shape {
    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let outer = min(rect.width, rect.height) / 2
        let inner = outer * 0.44
        var path = Path()
        for i in 0..<10 {
            let angle = (Double(i) * .pi / 5) - .pi / 2
            let radius = i.isMultiple(of: 2) ? outer : inner
            let point = CGPoint(x: center.x + CGFloat(cos(angle)) * radius, y: center.y + CGFloat(sin(angle)) * radius)
            if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closeSubpath()
        return path
    }
}

/// Show the name immediately, including on the selected tool. Full screen has no header above the toolbar.
private struct ToolIconButton: View {
    let tool: AnnotationTool
    var selected = false
    let titleBelow: Bool
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.controlSize) private var size

    var body: some View {
        Button(action: action) {
            AnnotationToolIcon(tool: tool)
                .frame(width: size == .small ? 24 : 32, height: 30)
                .foregroundStyle(selected ? Theme.prominentText : Color.primary)
                .background(selected ? Theme.selectionFill : (hovering ? Theme.tint.opacity(0.10) : .clear),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .overlay(alignment: tool == .select || tool == .freeformSelect ? .leading : .center) {
            if hovering {
                HStack(spacing: 6) {
                    Text(tool.label).font(.callout.weight(.medium))
                    Text(tool.key.uppercased()).font(.caption.monospaced()).foregroundStyle(.secondary)
                        .padding(.horizontal, 4).padding(.vertical, 1)
                        .background(Theme.inset, in: RoundedRectangle(cornerRadius: 4))
                }
                .fixedSize()
                .padding(.horizontal, 8).padding(.vertical, 3)
                .cardBackground(corner: 7)
                .shadow(color: Color(nsColor: .shadowColor).opacity(0.24), radius: 4, y: 2)
                .offset(y: titleBelow ? 32 : -27)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .accessibilityLabel(tool.label)
        .accessibilityHint(tool.help)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A small toolbar button that lights up under the pointer.
private struct IconButton: View {
    let symbol: String
    let help: String
    var selected = false
    var enabled = true
    var bordered = false
    var role: ButtonRole?
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.controlSize) private var size

    var body: some View {
        ZStack {
            Button(role: role, action: action) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .medium))
                    .frame(width: bordered ? nil : (size == .small ? 26 : 32), height: bordered ? 28 : 30)
                    .frame(maxWidth: bordered ? .infinity : nil)
                    .foregroundStyle(selected ? Theme.prominentText : (role == .destructive ? Theme.error : Color.primary))
                    .background(background, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)
            .opacity(enabled ? 1 : 0.35)
            .disabled(!enabled)
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityLabel(help)
    }

    private var background: Color {
        if selected { return Theme.selectionFill }
        if bordered { return hovering && enabled ? Theme.tint.opacity(0.14) : Theme.inset }
        return hovering && enabled ? Theme.tint.opacity(0.10) : .clear
    }
}
