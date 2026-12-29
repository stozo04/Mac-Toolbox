import SwiftUI

extension MeetingModel {
    var canStartDraft: Bool {
        !running && !noteMaker.busy && sheet == nil && !library.editingSaved && !library.critical && !library.recovering &&
            (library.record == nil || (library.saved && library.record?.isUnfinished == false))
    }

    /// The transcript stays open after Stop. A deliberate return through the tab
    /// starts a fresh draft only after the recording and its notes are safe.
    func selectTab(_ destination: MeetingTab) {
        if destination == .current, finished, canStartDraft { newMeeting() }
        else { tab = destination }
    }
}

struct MeetingCurrentView: View {
    @Environment(MeetingModel.self) private var model
    let small: Bool

    var body: some View {
        if model.focused {
            MeetingSessionView(small: small)
        } else {
            MeetingEventStrip(small: small)
            if !model.checking {
                Button(action: model.beginSetup) {
                    Label("Start Meeting", systemImage: "waveform")
                        .font(.system(size: 17, weight: .semibold))
                        .padding(.vertical, 4).padding(.horizontal, 16)
                }
                .buttonStyle(.borderedProminent).controlSize(.large)
                .disabled(!model.ready)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

struct MeetingTitle: View {
    @Environment(MeetingModel.self) private var model
    @State private var editing = false
    @FocusState private var focus: Bool
    let small: Bool

    @ViewBuilder var body: some View {
        if model.finished, let record = model.library.record {
            MeetingSavedTitle(item: record, size: small ? 23 : 27)
        } else if editing {
            TextField("Meeting title", text: Binding(get: { model.library.draft.title }, set: {
                model.library.draft.edited = true
                model.library.draft.title = String($0.prefix(240))
            })).textFieldStyle(.plain).font(.title2.bold()).focused($focus)
                .onAppear { focus = true }.onSubmit { editing = false }
                .onChange(of: focus) { _, active in if !active { editing = false } }
        } else {
            Button { editing = true } label: {
                HStack(spacing: 8) {
                    Text(model.library.draft.title.isEmpty && !model.running && !model.finished ? "New meeting" : model.library.title)
                        .font(.system(size: model.focused ? (small ? 23 : 27) : (small ? 19 : 22), weight: .semibold)).lineLimit(1)
                    Image(systemName: "pencil").foregroundStyle(Theme.info)
                }
            }.buttonStyle(.plain).disabled(model.finished || model.phase == .stopping || model.library.readError)
                .help("Edit meeting title").accessibilityLabel("Edit meeting title").accessibilityValue(model.library.title)
        }
    }
}

struct MeetingSavedTitle: View {
    @Environment(MeetingModel.self) private var model
    let item: MeetingRecord
    var size: CGFloat?
    @State private var target: MeetingSnapshot?

    var body: some View {
        Button { target = model.library.snapshot(for: item) } label: {
            HStack(spacing: 8) {
                if let size {
                    Text(verbatim: item.title).font(.system(size: size, weight: .semibold)).lineLimit(1)
                } else {
                    MeetingLabel(item.title, "text.document")
                }
                Image(systemName: "pencil").foregroundStyle(Theme.info)
            }.contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Rename meeting").accessibilityLabel("Rename meeting").accessibilityValue(item.title)
        .disabled(model.running || model.noteMaker.busy || !model.library.groups.loaded || model.library.snapshot(for: item) == nil)
        .popover(item: $target) { chosen in
            MeetingRenameView(target: chosen).environment(model)
        }
    }
}

private struct MeetingRenameView: View {
    @Environment(MeetingModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let target: MeetingSnapshot
    @State private var value: String
    @State private var saving = false
    @State private var issue: String?
    @FocusState private var typing: Bool

    init(target: MeetingSnapshot) {
        self.target = target
        _value = State(initialValue: target.meeting.title)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            MeetingLabel("Rename meeting", "pencil")
            TextField("Meeting title", text: $value).textFieldStyle(.roundedBorder)
                .focused($typing).onSubmit(save).disabled(saving)
                .onAppear { typing = true }
                .onChange(of: value) { _, _ in issue = nil }
            if let issue {
                Text(issue).meetingHint(Theme.error)
            } else if value.count > 240 {
                Text("Use up to 240 characters.").meetingHint(Theme.caution)
            }
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).disabled(saving)
                Spacer()
                if saving { ProgressView().controlSize(.small) }
                Button("Save", action: save).buttonStyle(.borderedProminent)
                    .disabled(saving || target.newTitle(value) == nil)
            }
        }.frame(width: 320).padding(17)
    }

    private func save() {
        guard !saving, !model.running, !model.noteMaker.busy, let title = target.newTitle(value) else { return }
        saving = true
        Task {
            defer { saving = false }
            do {
                try await model.library.rename(target, to: title)
                dismiss()
            } catch {
                issue = (error as? MeetingFailure)?.message ?? "Couldn’t rename this meeting. Check the folder and try again."
            }
        }
    }
}

private struct MeetingEventStrip: View {
    @Environment(MeetingModel.self) private var model
    let small: Bool

    var body: some View {
        HStack(spacing: small ? 12 : 16) {
            if !small && !model.running && !model.finished { dateTile }
            if model.running { MeetingTimer() }
            VStack(alignment: .leading, spacing: 4) {
                if model.checking {
                    Text(model.status).foregroundStyle(.secondary).lineLimit(1)
                } else if let invite = model.invite {
                    TimelineView(.periodic(from: .now, by: 30)) { moment in
                        Button { model.sheet = .invite } label: {
                            Text(when(invite, now: moment.date)).foregroundStyle(Theme.info).lineLimit(1)
                        }.buttonStyle(.plain)
                    }
                } else {
                    Button {
                        model.tab = .calendar
                    } label: {
                        Label(calendarAction, systemImage: "calendar").foregroundStyle(Theme.info)
                    }.buttonStyle(.plain)
                }
                MeetingTitle(small: small)
                if let event = model.invite, !event.guests.isEmpty, !model.running {
                    Button { model.sheet = .invite } label: {
                        HStack(spacing: 8) {
                            HStack(spacing: -3) {
                                ForEach(Array(event.guests.prefix(3).enumerated()), id: \.offset) { index, name in
                                    Text(initials(name)).font(.system(size: 10, weight: .semibold))
                                        .frame(width: 21, height: 21).foregroundStyle(index == 1 ? Color.purple : Theme.info)
                                        .background((index == 1 ? Color.purple : Theme.info).opacity(0.18), in: Circle())
                                }
                            }
                            Text(event.guests.joined(separator: ", ")).lineLimit(1).foregroundStyle(.secondary)
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                        }
                    }.buttonStyle(.plain).help("View invitation")
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            if model.checking {
                Button { model.stop() } label: {
                    Label("Stop check", systemImage: "stop.fill")
                }.buttonStyle(.borderedProminent).tint(Theme.warning).disabled(model.phase == .stopping)
            } else if model.invite != nil {
                Button { model.tab = .calendar } label: {
                    HStack(spacing: 5) { Text("Change"); Image(systemName: "chevron.right").font(.caption) }
                }.buttonStyle(.borderless).accessibilityLabel("Change calendar event")
            }
        }
        .padding(.horizontal, small ? 12 : 16).padding(.vertical, small ? 10 : 14).cardBackground(corner: 16)
    }

    private var calendarAction: String {
        if model.library.settings.calendarID == nil { return "Connect a calendar" }
        return model.calendar.error == nil ? "Choose a calendar event" : "Check calendar access"
    }

    private var dateTile: some View {
        let date = model.invite?.start ?? Date()
        return VStack(spacing: 1) {
            Text(date.formatted(.dateTime.month(.abbreviated))).textCase(.uppercase).font(.caption.bold()).foregroundStyle(Theme.info)
            Text(date.formatted(.dateTime.day())).font(.title.bold())
        }.frame(width: 50, height: 52).background(Theme.inset.opacity(0.75), in: RoundedRectangle(cornerRadius: 10))
    }

    private func when(_ event: MeetingInvite, now: Date) -> String {
        let minutes = Int(ceil(event.start.timeIntervalSince(now) / 60))
        if event.end < now { return "Ended · " + event.time }
        if minutes <= 0 { return "In progress · " + event.time }
        if minutes <= 60 { return "Starts in \(minutes) min · " + event.time }
        return event.time
    }

    private func initials(_ name: String) -> String {
        name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased()
    }
}
