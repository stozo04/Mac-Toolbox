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
                        permissions
                        Divider()
                        options
                        Divider()
                        Label("Keep Finder in reach", systemImage: "macwindow.on.rectangle").font(.headline)
                        Text("Fill Desktop keeps the Dock and menu bar available. Click Finder in the Dock to bring files in front. In Full Screen? Exit it first.")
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

    private var permissions: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Label("Permissions", systemImage: "hand.raised.fill").font(.headline)
                Spacer()
                if model.selectedApp != nil {
                    Pill(text: model.trusted ? "Allowed" : "Needs access", color: model.trusted ? .green : .orange)
                }
            }
            if let app = model.selectedApp {
                Text(model.trusted ? "Toolbox can arrange windows in \(app.name)." : "Allow Toolbox to move and resize windows in \(app.name).")
                    .font(.callout)
                if !model.trusted {
                    Text(WindowAccess.instructions).font(.caption).foregroundStyle(.secondary)
                }
                HStack {
                    Button(model.trusted ? "Open Settings" : "Request Access") { model.requestAccess() }
                    Button("Recheck") { model.refreshAccess() }
                }
                if !model.accessNote.isEmpty { Text(model.accessNote).font(.caption) }
            } else {
                Text("Choose an app to check whether Toolbox can move its windows.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }.disabled(model.working)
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
                OptionRow(title: "Snap Toolbox to edges") {
                    Toggle("Snap Toolbox to edges", isOn: $model.edgeSnapping).labelsHidden()
                }
            }.toggleStyle(.switch).controlSize(.small)
            Text("Drag Toolbox to a side for half or to the top to fill. Pause at the join to use an inside half. This trial turns off when you quit.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
