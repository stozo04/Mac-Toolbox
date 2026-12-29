import SwiftUI

struct MeetingGenerateButton: View {
    @Environment(MeetingModel.self) private var model
    var body: some View {
        if model.noteMaker.busy {
            Button { model.noteMaker.cancel() } label: {
                HStack { ProgressView().controlSize(.small); Text("Cancel notes") }
            }.help("Cancel this request and keep your previous notes")
        } else {
            Button {
                model.noteMaker.prepare()
                if model.noteMaker.review != nil { model.sheet = .generateNotes }
            } label: {
                Label("Generate Notes", systemImage: "sparkles")
            }
            .buttonStyle(.borderedProminent)
            .disabled(model.library.record?.segments.contains(where: \.final) != true ||
                      model.library.blocked || model.phase == .stopping || model.phase == .pausing)
            .help("Review the finished transcript before sharing it with ChatGPT")
        }
    }
}

struct MeetingNotesConsent: View {
    @Environment(MeetingModel.self) private var model
    let review: MeetingNoteReview

    var body: some View {
        MeetingLabel("Generate Notes with ChatGPT", "sparkles", color: Theme.assistant)
        if let destination = review.destination {
            Text("Send a copy of the transcript below to ChatGPT once. It includes \(meetingCount(review.turns, "finished turn")), speaker names and timestamps. Later speech won’t be included.")
            Text(verbatim: destination.label + " · " + destination.model).font(.callout).foregroundStyle(.secondary).lineLimit(2)
        } else {
            Text("Connect ChatGPT in Settings. Then return to the meeting and choose Generate Notes to review the transcript again.")
        }
        ScrollView {
            Text(verbatim: review.transcript).lineSpacing(4).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
        }.frame(height: 205).meetingInset()
        if model.library.record?.sharedMicrophone == true {
            Text("A microphone may pick up several people. Review speaker names and any lines containing both voices.").meetingHint()
        }
        Text("Audio, draft speech, typed notes and Assistant suggestions stay out of this request. Make sure everyone agrees to share the transcript.").meetingHint()
        if model.library.record?.generatedNotes != nil {
            Text("New notes replace the last generated summary only after the new one is ready.").meetingHint()
        }
        HStack { Text("ChatGPT plan limits and enabled credits apply.").meetingHint(); Spacer(); MeetingUsageLink() }
    }
}

struct MeetingNotebook: View {
    @Environment(MeetingModel.self) private var model
    var body: some View {
        @Bindable var library = model.library
        VStack(alignment: .leading, spacing: 14) {
            if model.noteMaker.busy || library.record?.generatedNotes != nil {
                ScrollView {
                    if model.noteMaker.busy {
                        VStack(alignment: .leading, spacing: 10) {
                            MeetingLabel("Generating notes…", "sparkles", color: Theme.assistant)
                            Text(verbatim: model.noteMaker.partial).textSelection(.enabled).lineSpacing(4)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    } else if let item = library.record, let summary = item.generatedNotes {
                        MeetingSummaryText(summary: summary, item: item)
                    }
                }.frame(maxHeight: .infinity)
                Divider()
            }
            HStack {
                MeetingLabel("My notes", "square.and.pencil")
                Spacer()
                MeetingSaveStatus()
            }
            if model.finished {
                ScrollView {
                    Text(verbatim: library.draft.notes.isEmpty ? "No typed notes." : library.draft.notes)
                        .font(.system(size: 15)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                TextEditor(text: $library.draft.notes)
                    .font(.system(size: 15)).scrollContentBackground(.hidden).accessibilityLabel("Meeting notes")
                    .disabled(model.phase == .stopping || library.readError)
                    .overlay(alignment: .topLeading) {
                        if library.draft.notes.isEmpty {
                            Text("Jot down a decision or a follow-up…").foregroundStyle(.tertiary)
                                .padding(.leading, 5).allowsHitTesting(false)
                        }
                    }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct MeetingSummaryText: View {
    let summary: MeetingGeneratedNotes
    let item: MeetingRecord
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            MeetingLabel("Generated notes", "sparkles", color: Theme.assistant)
            Text("ChatGPT · \(meetingCount(summary.turns, "turn")) · \(summary.createdAt.formatted(date: .abbreviated, time: .shortened))")
                .font(.caption).foregroundStyle(.secondary)
            if summary.source == nil {
                Label("These notes were saved before Toolbox could check for changes to the transcript.", systemImage: "info.circle").meetingHint()
            } else if !summary.matches(item) {
                Label("The transcript or speaker names have changed since you shared this version.", systemImage: "exclamationmark.triangle").meetingHint()
            }
            Text(verbatim: summary.text).textSelection(.enabled).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
