import SwiftUI

struct MeetingHistoryView: View {
    @Environment(MeetingModel.self) private var model

    var body: some View {
        @Bindable var library = model.library
        let list = library.filteredHistory
        let selected = library.selected(in: list)
        HStack(alignment: .top, spacing: 14) {
            MeetingPanel {
                HStack {
                    MeetingLabel("Saved meetings", "clock.arrow.circlepath")
                    Spacer()
                    if library.busy { ProgressView().controlSize(.small) }
                    Button("Import…") {
                        if let folder = MeetingChoose.file("Choose a Meeting Helper folder", folder: true) {
                            Task {
                                await library.inspect(folder)
                                if library.preview != nil { model.sheet = .importHistory }
                            }
                        }
                    }.disabled(model.running || library.blocked || library.historyUnavailable)
                }
                TextField("Search meetings, groups and notes", text: $library.query).textFieldStyle(.roundedBorder).disabled(library.historyUnavailable)
                if library.unreadable > 0 { Text(meetingCount(library.unreadable, "file") + " couldn’t be read. No files were changed.").foregroundStyle(Theme.caution) }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 7) {
                        ForEach(list) { item in
                            HStack(spacing: 4) {
                                Button { library.selection = item } label: {
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(item.title).font(.headline).lineLimit(1)
                                        let group = library.context(for: item)
                                        if group.kind != .general { Text(verbatim: group.label).font(.caption).foregroundStyle(Theme.info).lineLimit(1) }
                                        Text(MeetingRecord.date(item.startedAt)?.formatted() ?? item.startedAt).font(.callout).foregroundStyle(.secondary)
                                        if item.status == "interrupted" || item.status == "error" {
                                            Label("Interrupted", systemImage: "exclamationmark.circle").foregroundStyle(Theme.caution)
                                        } else if item.segments.contains(where: { !$0.final }) {
                                            Label("Includes draft speech", systemImage: "text.bubble").font(.caption).foregroundStyle(Theme.caution)
                                        } else { Text(meetingCount(item.segments.count, "turn")).font(.caption).foregroundStyle(.secondary) }
                                    }
                                    .padding(11).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                MeetingTrashButton(item: item).padding(.trailing, 8)
                            }
                            .background(selected?.id == item.id ? Theme.info.opacity(0.16) : Theme.inset.opacity(0.55),
                                        in: RoundedRectangle(cornerRadius: 10))
                        }
                    }
                }
                HStack {
                    if library.historyUnavailable {
                        Label("Folder unavailable", systemImage: "exclamationmark.circle.fill").foregroundStyle(Theme.error)
                    } else { Text(meetingCount(list.count, "meeting")).foregroundStyle(.secondary) }
                    Spacer()
                    RevealButton { NSWorkspace.shared.activateFileViewerSelecting([library.folder]) }.disabled(library.historyUnavailable)
                }
            }.frame(minWidth: 280, idealWidth: 325, maxWidth: 370)
            MeetingPanel {
                if let item = selected {
                    HStack {
                        MeetingSavedTitle(item: item).id(item.id)
                        Spacer()
                        if model.finished, model.library.record?.id == item.id {
                            Button("Review") { model.tab = .current }
                                .help("Return to this transcript to edit speakers or generate notes")
                        }
                        MeetingTrashButton(item: item)
                        RevealButton {
                            NSWorkspace.shared.activateFileViewerSelecting([library.folder.appendingPathComponent(item.id + ".json")])
                        }
                    }
                    HStack {
                        Text(item.input + " · " + item.model).lineLimit(1).meetingHint()
                        Spacer(minLength: 5)
                        MeetingContextButton(saved: item).layoutPriority(1)
                    }
                    Divider()
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 13) {
                            if let invite = item.invite { MeetingInviteDetails(event: invite); Divider() }
                            if let summary = item.generatedNotes {
                                MeetingSummaryText(summary: summary, item: item)
                                Divider()
                            }
                            MeetingLabel("My notes", "square.and.pencil")
                            Text(item.notes.isEmpty ? "No notes" : item.notes).textSelection(.enabled)
                            Divider()
                            MeetingLabel("Transcript", "list.bullet")
                            ForEach(item.segments) { turn in
                                VStack(alignment: .leading, spacing: 5) {
                                    Text("\(meetingClock(turn.offset)) · \(item.name(for: turn))" + (turn.final ? "" : " · Draft"))
                                        .font(.caption).foregroundStyle(.secondary)
                                    Text(turn.text).textSelection(.enabled)
                                }
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.id(item.id)
                } else if library.historyUnavailable {
                    VStack(spacing: 12) {
                        Spacer()
                        Label("Can’t open saved meetings", systemImage: "folder.badge.questionmark")
                            .font(.title3.bold()).foregroundStyle(Theme.error)
                        Text("Reconnect the folder or choose another in Meeting Settings.").meetingHint()
                        Button("Meeting Settings") { model.tab = .settings }.buttonStyle(.borderedProminent)
                        Spacer()
                    }.frame(maxWidth: .infinity)
                } else {
                    VStack(spacing: 12) {
                        Spacer()
                        Image(systemName: "clock.arrow.circlepath").font(.largeTitle).foregroundStyle(Theme.info)
                        Text(library.query.isEmpty ? "Your meetings will appear here" : "No matching meeting").font(.title3.bold())
                        Text("Import the original Meeting Helper folder to preview existing transcripts and recovery copies. Originals are preserved.")
                            .meetingHint().multilineTextAlignment(.center).frame(maxWidth: 330)
                        Spacer()
                    }.frame(maxWidth: .infinity)
                }
            }
        }
    }
}

struct MeetingTrashButton: View {
    @Environment(MeetingModel.self) private var model
    @State private var target: MeetingSnapshot?
    let item: MeetingRecord

    private func description(_ record: MeetingRecord) -> String {
        let date = MeetingRecord.date(record.startedAt)?.formatted(date: .abbreviated, time: .standard) ?? record.startedAt
        return "“\(record.title)” · \(date) · \(meetingCount(record.segments.count, "turn"))"
    }

    var body: some View {
        Button(role: .destructive) {
            target = model.library.snapshot(for: item)
        } label: {
            Image(systemName: "trash").font(.system(size: 14, weight: .medium))
                .foregroundStyle(Theme.error).frame(width: 26, height: 26).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(model.running || model.noteMaker.busy || model.library.snapshot(for: item) == nil)
        .help("Move saved meeting to Trash")
        .accessibilityLabel("Delete meeting " + description(item))
        .alert("Move meeting to Trash?", isPresented: Binding(get: { target != nil }, set: { if !$0 { target = nil } }), presenting: target) { chosen in
            Button("Cancel", role: .cancel) {}
            Button("Move to Trash", role: .destructive) { Task { await model.trash(chosen) } }
        } message: { chosen in
            Text(verbatim: description(chosen.meeting) + "\n\nThe transcript and all notes are in one file. You can put it back from Trash.")
        }
    }
}

extension MeetingModel {
    func trash(_ target: MeetingSnapshot, move: @escaping MeetingArchive.MoveToTrash = MeetingArchive.systemTrash) async {
        guard !running, !noteMaker.busy, sheet == nil else { return }
        guard await library.trash(target, move: move) else { return }
        if library.record?.id == target.meeting.id {
            let next = library.selection
            let page = tab
            newMeeting()
            library.selection = next
            tab = page
        }
    }
}
