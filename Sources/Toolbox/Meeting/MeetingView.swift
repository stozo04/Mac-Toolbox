import SwiftUI
import UniformTypeIdentifiers

struct MeetingView: View {
    @Environment(MeetingModel.self) private var model
    @Environment(AppState.self) private var state
    @Environment(\.scenePhase) private var scene

    var body: some View {
        GeometryReader { proxy in
            let small = proxy.size.height < 585 || proxy.size.width < 1_010
            VStack(alignment: .leading, spacing: small ? 9 : 14) {
                if model.tab != .current || !model.focused {
                    MeetingHeading(small: small)
                    MeetingNotice()
                }
                switch model.tab {
                case .current: MeetingCurrentView(small: small)
                case .calendar: MeetingCalendarView()
                case .history: MeetingHistoryView()
                case .sources: MeetingSourcesView()
                case .settings: MeetingSettingsView()
                }
                if model.running && model.tab != .current { MeetingFooter(small: small) }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .padding(.horizontal, 20).padding(.vertical, 8)
        .task {
            await model.open()
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(30)) } catch { break }
                await model.refreshIfNeeded()
            }
        }
        .onChange(of: scene) { _, phase in
            if phase == .active { Task { await model.refreshIfNeeded() } }
        }
        .onChange(of: model.tab) { _, tab in
            if tab == .calendar { Task { await model.refreshIfNeeded(force: true) } }
            if tab == .history && !model.running { Task { await model.library.reload() } }
        }
        .onChange(of: model.library.settings.autofill) { _, _ in Task { await model.refreshIfNeeded() } }
        .onChange(of: model.library.settings.microphoneID) { _, _ in model.resetMicrophoneCheck() }
        .onChange(of: model.library.settings.nvidia) { _, _ in model.clearWarmup() }
        .onChange(of: model.library.settings.labelSpeakers) { _, _ in model.clearWarmup() }
        .quitClosableSheet(isPresented: Binding(get: { model.sheet != nil }, set: { if !$0 { model.sheet = nil; model.library.preview = nil } })) {
            MeetingDialog().environment(model).environment(state)
        }
    }
}

struct MeetingPanel<Content: View>: View {
    var padding: CGFloat
    let content: Content

    init(_ padding: CGFloat = 16, @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) { content }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .padding(padding).cardBackground(corner: 17)
    }
}

struct MeetingLabel: View {
    let title: String
    let icon: String
    var color: Color = Theme.info

    init(_ title: String, _ icon: String, color: Color = Theme.info) {
        self.title = title
        self.icon = icon
        self.color = color
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon).foregroundStyle(color).frame(width: 17)
            Text(title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
        }
    }
}

extension View {
    func meetingHint(_ color: Color = .secondary) -> some View { font(.callout).foregroundStyle(color).fixedSize(horizontal: false, vertical: true) }
    func meetingInset() -> some View { padding(12).background(Theme.inset.opacity(0.65), in: RoundedRectangle(cornerRadius: 11)) }
}

@MainActor
enum MeetingChoose {
    static func file(_ title: String, types: [UTType] = [], folder: Bool = false) -> URL? {
        select(title, types: types, folder: folder, multiple: false).first
    }

    static func files(_ title: String, types: [UTType]) -> [URL] {
        select(title, types: types, folder: false, multiple: true)
    }

    private static func select(_ title: String, types: [UTType], folder: Bool, multiple: Bool) -> [URL] {
        let dialog = NSOpenPanel()
        dialog.title = title
        dialog.canChooseDirectories = folder
        dialog.canChooseFiles = !folder
        dialog.allowsMultipleSelection = multiple
        if !types.isEmpty { dialog.allowedContentTypes = types }
        return dialog.runModal() == .OK ? dialog.urls : []
    }
}

struct MeetingHeading: View {
    @Environment(MeetingModel.self) private var model
    let small: Bool

    private var subtitle: String {
        switch model.tab {
        case .current: Date().formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        case .calendar: "Upcoming invitations"
        case .history: "Saved on this Mac"
        case .sources: "Reviewed details"
        case .settings: "Audio and Storage"
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "waveform")
                .font(.system(size: small ? 22 : 28, weight: .medium)).foregroundStyle(.linearGradient(colors: [.cyan, .blue, .purple], startPoint: .leading, endPoint: .trailing))
                .frame(width: small ? 40 : 50, height: small ? 40 : 50)
                .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(Theme.stroke))
            VStack(alignment: .leading, spacing: 2) {
                Text("Meeting  ·  " + subtitle).font(.callout).foregroundStyle(.secondary)
                Text(model.tab == .settings ? "Meeting Settings" : model.tab.rawValue)
                    .font(.system(size: small ? 23 : 30, weight: .bold)).lineLimit(1)
            }.frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 1) {
                ForEach(MeetingTab.allCases) { tab in
                    Button {
                        model.tab = tab
                    } label: {
                        HStack(spacing: 6) {
                            if !small { Image(systemName: tab.symbol) }
                            Text(tab.rawValue)
                        }
                        .padding(.horizontal, small ? 9 : 11).frame(height: 29)
                        .tabSelection(model.tab == tab, in: RoundedRectangle(cornerRadius: 7))
                    }.buttonStyle(.plain)
                        .accessibilityAddTraits(model.tab == tab ? .isSelected : [])
                }
            }
            .padding(3).cardBackground(corner: 10).fixedSize()
            .accessibilityElement(children: .contain).accessibilityLabel("Meeting views")
        }
    }
}

struct MeetingNotice: View {
    @Environment(MeetingModel.self) private var model

    var body: some View {
        let store = model.library
        if store.critical || store.recovering || store.pending > 0 {
            HStack {
                Label(message(store), systemImage: "exclamationmark.triangle").foregroundStyle(Theme.caution)
                Spacer()
                if !store.critical && !model.running && store.pending > 0 {
                    RevealButton { NSWorkspace.shared.activateFileViewerSelecting([store.files.recovery]) }
                    Button("Keep separately") { Task { await store.keepLocally() } }
                        .help("Move all pending copies to a private folder on this Mac and stop retrying them. Existing meetings stay unchanged.")
                        .disabled(store.busy)
                }
                Button("Retry now") { Task { await store.retrySave() } }.disabled(store.busy)
            }.padding(9).cardBackground(corner: 10)
        } else if let error = store.groups.error {
            Label(error, systemImage: "exclamationmark.circle").foregroundStyle(Theme.error)
        } else if let error = store.removalError {
            HStack {
                Label(error, systemImage: "exclamationmark.circle").foregroundStyle(Theme.error)
                Spacer()
                Button { store.removalError = nil } label: { Image(systemName: "xmark") }.buttonStyle(.plain).help("Dismiss")
            }.padding(9).cardBackground(corner: 10)
        } else if let issue = model.notice {
            HStack(spacing: 10) {
                Label {
                    Text(verbatim: issue.message).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: issue.isError ? "exclamationmark.circle.fill" : "exclamationmark.triangle.fill")
                        .accessibilityLabel(issue.isError ? "Error" : "Warning")
                }.foregroundStyle(issue.isError ? Theme.error : Theme.caution)
                Spacer(minLength: 0)
                switch issue.recovery {
                case .microphone, .systemAudio:
                    Link("Open System Settings", destination: issue.recovery == .microphone ? RecordScreenModel.microphoneSettingsURL : RecordScreenModel.screenSettingsURL)
                        .fixedSize()
                case .inputs where model.tab != .settings && !model.running && !model.finished:
                    Button("Audio Settings") { model.tab = .settings }.fixedSize()
                default: EmptyView()
                }
                Button { model.notice = nil } label: { Image(systemName: "xmark") }.buttonStyle(.plain).help("Dismiss")
            }
            .padding(9).cardBackground(corner: 10)
        } else if let message = store.message {
            HStack {
                Image(systemName: "info.circle").foregroundStyle(Theme.info)
                Text(message).lineLimit(3).textSelection(.enabled)
                Spacer()
                Button { store.message = nil } label: { Image(systemName: "xmark") }.buttonStyle(.plain).help("Dismiss")
            }.padding(9).cardBackground(corner: 10)
        }
    }

    private func message(_ store: MeetingLibrary) -> String {
        if store.critical { return "Save failed. Copy your text before closing." }
        if store.conflicts > 0 { return "Recovery files need review. Keep them separately on this Mac to continue." }
        return "Recovery copy on this Mac. Retrying the Meetings folder…"
    }
}

struct MeetingTimer: View {
    @Environment(MeetingModel.self) private var model
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            HStack(spacing: 8) {
                Circle().fill(model.phase == .live || model.phase == .checking ? .red : .secondary).frame(width: 9, height: 9)
                Text(meetingClock(model.elapsed))
                    .monospacedDigit().font(.title3.bold())
            }
        }
    }
}

struct MeetingFooter: View {
    @Environment(MeetingModel.self) private var model
    @Environment(AppState.self) private var state
    var small: Bool

    var body: some View {
        HStack(spacing: small ? 9 : 14) {
            if model.running {
                MeetingTimer()
                Divider().frame(height: 28)
            } else {
                Image(systemName: model.finished ? "checkmark.circle" : "mic.slash")
                    .font(.title3).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(model.running && model.phase == .live ? model.input : model.finished ? "Meeting ended" : model.running ? model.status : "Microphone off")
                    .fontWeight(.semibold).lineLimit(1)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            if model.focused {
                Button("Back to Meeting") { model.tab = .current }
            }
            Button { model.sheet = .metrics } label: {
                Label("Metrics", systemImage: "chart.xyaxis.line")
            }.help("View latency and audio quality")
            Button {
                if model.compact == nil { model.compact = MeetingCompact() }
                model.compact?.show(model, state: state)
            } label: { Label("Compact", systemImage: "pip") }
            if model.running {
                if model.checking {
                    Button("Stop check") { model.stop() }.buttonStyle(.borderedProminent).tint(Theme.warning).disabled(model.phase == .stopping)
                } else { MeetingEndButton() }
            } else if model.finished {
                Button("New meeting") { model.newMeeting() }.buttonStyle(.borderedProminent)
                    .disabled(model.library.critical || model.library.recovering)
            } else {
                Button { model.start() } label: { Label("Start transcription", systemImage: "waveform") }
                    .buttonStyle(.borderedProminent).disabled(!model.ready)
            }
        }
        .controlSize(.large)
        .padding(.horizontal, 16).padding(.vertical, small ? 9 : 14).cardBackground(corner: 17)
    }

    private var detail: String {
        if model.finished { return model.library.saved ? "Notes and transcript saved" : "Saving locally…" }
        if model.phase == .live {
            return model.library.settings.engine + " · " + (model.coach.automatic ? model.coach.mode.title + " assistant" : "Assistant off")
        }
        if model.checking { return "Audio only · No transcript saved" }
        if model.phase == .paused { return "Audio is paused. Return to the meeting to resume." }
        if model.running { return model.input }
        return "Audio stays on this Mac. Ask everyone before you start."
    }
}

struct MeetingIndicator: View {
    @Environment(MeetingModel.self) private var model
    @Environment(AppState.self) private var state
    var body: some View {
        if model.running && (state.page != .meeting || !state.search.isEmpty) {
            Button {
                state.search = ""
                state.page = .meeting
                model.tab = .current
            } label: {
                HStack { MeetingTimer(); Text("Meeting · " + model.status); Image(systemName: "arrow.up.right") }
            }.buttonStyle(.plain)
            Button(model.checking ? "Stop check" : "End Meeting") { model.stop() }.controlSize(.small).disabled(model.phase == .stopping)
        }
    }
}
