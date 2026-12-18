import SwiftUI

struct WindowsManagerView: View {
    @ObservedObject private var model = WindowsManagerModel.shared

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            MacCard {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        HStack {
                            Text("Window Controls").font(.headline)
                            Spacer()
                            if model.working { ProgressView().controlSize(.small) }
                            Button(model.paused ? "Resume" : "Pause") { model.togglePause() }
                                .disabled(model.working)
                        }
                        selectors
                        commands
                        InfoNote(text: model.paused ? "Resume to arrange windows again." : model.guide)
                            .font(.callout)
                        Divider()
                        layouts
                    }.padding(3)
                }
            }
            MacCard {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        options
                        Divider()
                        Label("Keep Finder in reach", systemImage: "macwindow.on.rectangle").font(.headline)
                        Text("Fill Desktop keeps the Dock and menu bar available. Click Finder in the Dock to bring files in front. To stay in native Full Screen, use Drag over Full Screen.")
                            .font(.callout).foregroundStyle(.secondary)
                    }.padding(3)
                }
            }.frame(width: 272)
        }
        .onAppear { model.refreshControls() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification)) { _ in
            model.refreshControls()
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)) { _ in
            model.refreshControls()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshControls()
        }
    }

    private var selectors: some View {
        InsetGroup {
            OptionRow(title: "App") {
                Picker("App", selection: Binding(get: { model.selectedApp }, set: model.choose)) {
                    Text("Choose an app…").tag(nil as WindowOwner?)
                    Divider()
                    ForEach(model.apps, id: \.self) { owner in
                        Text(owner.name).tag(Optional(owner))
                    }
                }.labelsHidden().frame(maxWidth: 360)
            }
            if model.screens.frames.count > 1 {
                Divider()
                OptionRow(title: "Display") {
                    Picker("Display", selection: $model.displayIndex) {
                        Text("Current Display").tag(nil as Int?)
                        ForEach(Array(model.screens.orderedDisplays.enumerated()), id: \.offset) { index, frame in
                            Text(model.screens.label(for: frame)).tag(Optional(index))
                        }
                    }.labelsHidden().frame(maxWidth: 360)
                    .onChange(of: model.displayIndex) { _, _ in
                        WindowOperation(.settings).log("Changed layout destination")
                    }
                }
            }
        }
        .disabled(model.working)
    }

    private var commands: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 2), spacing: 12) {
            ForEach(WindowCommand.controls, id: \.title) { command in
                Button {
                    model.run(command)
                } label: {
                    Label(command.title, systemImage: command.icon)
                        .frame(maxWidth: .infinity, minHeight: 35)
                }
                .buttonStyle(.bordered)
                .disabled(model.working || model.paused || (model.selectedApp == nil && command != .undo))
            }
        }
    }

    private var layouts: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("More Layouts").font(.headline)
            ForEach(WindowLayout.groups, id: \.self) { group in
                HStack(spacing: 8) {
                    ForEach(group, id: \.self) { layout in
                        Button {
                            model.run(.place(layout))
                        } label: {
                            VStack(spacing: 4) {
                                Image(nsImage: layout.menuIcon)
                                Text(layout.rawValue).font(.caption).multilineTextAlignment(.center).lineLimit(2)
                            }.frame(maxWidth: .infinity, minHeight: 48)
                        }
                        .buttonStyle(.bordered)
                        .accessibilityLabel(layout.rawValue)
                        .help(layout.rawValue)
                    }
                }
            }
        }
        .disabled(model.working || model.paused || model.selectedApp == nil)
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Options", systemImage: "slider.horizontal.3").font(.headline)
            InsetGroup {
                OptionRow(title: "Show in menu bar") {
                    Toggle("Show in menu bar", isOn: Binding(get: { model.inMenuBar }, set: model.setMenuBar))
                        .labelsHidden()
                }
                Divider()
                OptionRow(title: "Snap windows to edges") {
                    Toggle("Snap windows to edges", isOn: $model.edgeSnapping).labelsHidden()
                }
            }.toggleStyle(.switch).controlSize(.small)
            Text("Drag to either edge. Pause between displays. Release on blue to snap or move away to cancel. Pick another window or click outside. Other apps need Accessibility access.")
                .font(.caption).foregroundStyle(.secondary)
            InsetGroup {
                OptionRow(title: "Minimize in Full Screen") {
                    Toggle("Minimize in Full Screen", isOn: Binding(get: { model.minimizeFullScreen }, set: model.setMinimizeFullScreen))
                        .labelsHidden()
                }
            }.toggleStyle(.switch).controlSize(.small)
            Text("Click the yellow middle button to minimize to the Dock. Reopen to return to Full Screen. Allow Toolbox in Privacy & Security → Accessibility to use this in other apps.")
                .font(.caption).foregroundStyle(.secondary)
            InsetGroup {
                OptionRow(title: "Drag over Full Screen") {
                    Toggle("Drag over Full Screen", isOn: Binding(get: { model.dragOverFullScreen }, set: model.setDragOverFullScreen))
                        .labelsHidden()
                }
            }.toggleStyle(.switch).controlSize(.small)
            Text("Drag a title bar onto a full-screen app on another display. Click any live view to bring it to the front. Drag it back or click Return to put it where it started.")
                .font(.caption).foregroundStyle(.secondary)
            Text("Allow Toolbox in Privacy & Security → Accessibility and Screen Recording. Nothing is saved.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
