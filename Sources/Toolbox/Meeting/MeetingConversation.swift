import SwiftUI

struct MeetingConversation: View {
    @Environment(MeetingModel.self) private var model
    @State private var follow = true
    private let bottom = "meeting-live-edge"

    var body: some View {
        GeometryReader { space in
            VStack(spacing: 8) {
                MeetingAssistantNotice()
                if let pin = model.coach.pin, pin.visible, let advice = model.coach.advice(for: pin.id) {
                    MeetingPinnedAnswer(pin: pin, advice: advice)
                        .frame(maxHeight: max(120, space.size.height * 0.48), alignment: .top)
                        .fixedSize(horizontal: false, vertical: true)
                        .id(pin.id)
                }
                if let cue = model.coach.cue { MeetingCoachingLine(cue: cue) }
                MeetingTranscriptActions()
                transcript
            }
        }
    }

    private var transcript: some View {
        let turns = model.library.displayedTurns
        return ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(turns) { turn in
                        MeetingSpeechRow(turn: turn)
                    }
                    Color.clear.frame(height: 1).id(bottom).accessibilityHidden(true)
                }.padding(.top, 4).padding(.trailing, 16)
            }
            .modifier(MeetingScrollTracking(follow: $follow))
            .overlay {
                if turns.isEmpty { empty }
            }
            .overlay(alignment: .bottom) {
                if !follow && !model.finished {
                    Button {
                        follow = true
                        reader.scrollTo(bottom, anchor: .bottom)
                    } label: {
                        Label("Jump to latest", systemImage: "arrow.down").padding(.horizontal, 12).padding(.vertical, 7)
                            .background(.regularMaterial, in: Capsule()).overlay(Capsule().stroke(Theme.stroke))
                    }.buttonStyle(.plain).padding(.bottom, 8)
                }
            }
            .onAppear { if !model.finished { reader.scrollTo(bottom, anchor: .bottom) } }
            .onChange(of: model.library.transcriptRevision) { _, _ in
                if follow { reader.scrollTo(bottom, anchor: .bottom) }
            }
            .onChange(of: model.library.transcript.showAll) { _, _ in
                if follow { reader.scrollTo(bottom, anchor: .bottom) }
            }
            .onChange(of: model.coach.cue?.id) { _, _ in
                if follow { reader.scrollTo(bottom, anchor: .bottom) }
            }
            .onChange(of: model.coach.pin?.visible) { _, _ in
                if follow { reader.scrollTo(bottom, anchor: .bottom) }
            }
        }
    }

    private var empty: some View {
        VStack(spacing: 10) {
            Image(systemName: model.phase == .paused ? "pause.circle" : "waveform").font(.largeTitle).foregroundStyle(Theme.info)
            Text(model.finished ? "No speech detected" : model.phase == .live ? "Listening for speech…" : model.status).font(.headline)
            if model.phase == .paused { Text("Audio is off until you resume.").meetingHint() }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct MeetingScrollTracking: ViewModifier {
    @Binding var follow: Bool
    @State private var manual = false

    @ViewBuilder func body(content: Content) -> some View {
        if #available(macOS 15, *) {
            content
                .onScrollPhaseChange { _, phase, context in
                    if phase == .interacting || phase == .tracking {
                        manual = true
                        follow = false
                    } else if phase == .idle && manual {
                        manual = false
                        follow = context.geometry.contentSize.height - context.geometry.visibleRect.maxY < 40
                    }
                }
        } else {
            VStack(alignment: .trailing) {
                Toggle("Follow transcript", isOn: $follow).toggleStyle(.button).controlSize(.small)
                content
            }
        }
    }
}

private struct MeetingSpeechRow: View {
    @Environment(MeetingModel.self) private var model
    let turn: MeetingTurn

    var body: some View {
        let microphone = turn.track == .microphone
        let color = microphone ? Theme.info : Color.secondary
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Text(turn.spokenAt?.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute().second()) ?? meetingClock(turn.offset))
                    .monospacedDigit().font(.callout).foregroundStyle(.secondary)
                    .frame(width: 68, alignment: .trailing).help("Elapsed " + meetingClock(turn.offset))
                VStack(alignment: .leading, spacing: 6) {
                    MeetingSpeaker(turn: turn)
                    Text(verbatim: turn.text)
                        .font(.system(size: 15)).lineSpacing(3).textSelection(.enabled)
                        .foregroundStyle(turn.final ? .primary : .secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 11).padding(.vertical, 7)
                        .background(color.opacity(microphone ? 0.13 : 0.10), in: RoundedRectangle(cornerRadius: 11))
                }
            }
            if model.coach.pin?.id != turn.id, let advice = model.coach.advice(for: turn.id) {
                DisclosureGroup {
                    MeetingAssistantMessage(advice: advice)
                } label: {
                    Label("Assistant answer", systemImage: "sparkles").font(.callout.weight(.medium))
                }.foregroundStyle(Theme.assistantText).padding(.leading, 82)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct MeetingSpeaker: View {
    @Environment(MeetingModel.self) private var model
    @State private var editing = false
    @State private var name = ""
    let turn: MeetingTurn

    var body: some View {
        let display = model.library.record?.name(for: turn) ?? turn.label
        HStack(spacing: 7) {
            Button {
                name = turn.speakerKey.flatMap { model.library.record?.speakerNames?[$0] } ?? ""
                editing = true
            } label: {
                HStack(spacing: 5) {
                    Text(verbatim: display).fontWeight(.semibold).lineLimit(1)
                    if turn.track == .microphone { Image(systemName: "mic.fill").font(.caption2) }
                    if turn.final && turn.speakerKey != nil { Image(systemName: "chevron.down").font(.system(size: 9)) }
                }
            }.buttonStyle(.plain)
                .foregroundStyle(turn.track == .microphone ? Theme.info : .primary)
                .disabled(!turn.final || turn.speakerKey == nil || model.library.blocked || model.phase == .stopping)
                .help("Set speaker name").accessibilityHint("Edit the name displayed for this speaker")
                .popover(isPresented: $editing, arrowEdge: .bottom) { nameEditor }
            if !turn.final {
                let speaking = model.phase == .live && turn.sequence >= model.library.partStartIndex
                Text(speaking ? "Speaking…" : "Draft").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var nameEditor: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Speaker name").font(.headline)
            TextField("Name", text: $name).textFieldStyle(.roundedBorder).onSubmit(save)
            Text(turn.track == .microphone ? "Applies to your microphone for this meeting." :
                    turn.speaker == nil ? "Only this line will change. No speaker number was detected." :
                    "Applies to every \(turn.label) line. Speaker numbers are estimates.").meetingHint()
            HStack {
                Button("Reset") { name = ""; save() }
                Spacer()
                Button("Cancel") { editing = false }.keyboardShortcut(.cancelAction)
                Button("Save", action: save).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }.frame(width: 282).padding(15)
    }

    private func save() {
        model.library.name(turn, as: name)
        editing = false
    }
}

private struct MeetingAssistantNotice: View {
    @Environment(MeetingModel.self) private var model

    var body: some View {
        if model.running {
            if let reason = model.assistantIssue {
                HStack {
                    Label("Assistant", systemImage: "sparkles").fontWeight(.semibold)
                    Text(reason)
                    Spacer()
                    if model.serviceAvailable {
                        Button("Review") { model.setAssistant(true) }
                    } else { Button("Settings") { model.tab = .settings } }
                }.foregroundStyle(Theme.caution)
            } else if model.coach.automatic && model.missingName {
                Button {
                    model.tab = .settings
                } label: {
                    Label("Assistant · Add your first name in Settings so I can recognize questions for you.", systemImage: "sparkles")
                }.buttonStyle(.plain).foregroundStyle(Theme.assistantText)
            }
        }
    }
}

/// A cue has its own lifetime. Closing it never hides or reopens the answer.
struct MeetingCoachingLine: View {
    @Environment(MeetingModel.self) private var model
    let cue: MeetingGuidance.Cue

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "sparkles").accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: cue.label).font(.caption.weight(.semibold)).lineLimit(1).help(cue.label)
                Text(verbatim: cue.text).font(.system(size: 14)).textSelection(.enabled)
                    .lineLimit(4).help(cue.text).fixedSize(horizontal: false, vertical: true)
            }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
            Button {
                model.coach.live?.guidance.dismissCue(cue.id)
            } label: {
                Image(systemName: "xmark.circle").font(.system(size: 16)).frame(width: 23, height: 23)
            }.buttonStyle(.plain).help("Dismiss cue").accessibilityLabel("Dismiss cue")
        }
        .foregroundStyle(Theme.assistantText)
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(Theme.assistant.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
    }
}

/// A single stationary card. The transcript and each long answer scroll independently.
private struct MeetingPinnedAnswer: View {
    @Environment(MeetingModel.self) private var model
    let pin: MeetingAnswerPin
    let advice: MeetingCoach.Advice

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 10) {
                Label("Assistant", systemImage: "pin.fill").font(.system(size: 14, weight: .semibold)).fixedSize()
                Text(verbatim: pin.question).font(.callout).lineLimit(1).truncationMode(.tail).help(pin.question)
                Spacer(minLength: 0)
                Button {
                    model.coach.dismissPin(pin.id)
                } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 17)).frame(width: 23, height: 23)
                }.buttonStyle(.plain).accessibilityLabel("Dismiss answer").help("Dismiss answer")
            }.fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: 20) {
                if let reference = advice.reference {
                    column("Saved practice · \(reference.source)", text: reference.text)
                } else if let local = advice.local {
                    suggestion(local)
                }
                if let online = advice.online {
                    suggestion(online)
                }
            }
        }
        .foregroundStyle(Theme.assistantText)
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(Theme.assistant.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .contain)
    }

    private func suggestion(_ value: MeetingSuggestion) -> some View {
        column(value.origin, text: value.text.isEmpty && value.pending ? "Thinking…" : value.text)
    }

    private func column(_ title: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            let heading = Text(verbatim: title).font(.caption.weight(.semibold)).lineLimit(1).help(title)
            let answer = Text(verbatim: text).font(.system(size: 15)).lineSpacing(3).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            ViewThatFits(in: .vertical) {
                VStack(alignment: .leading, spacing: 4) { heading; answer }
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        heading
                        Spacer()
                        Label("Scroll for more", systemImage: "arrow.up.and.down").font(.caption2)
                    }
                    ScrollView { answer.padding(.trailing, 8) }.scrollIndicatorsFlash(onAppear: true)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Restoring the answer never re-sends the question. The filter changes the live view only.
private struct MeetingTranscriptActions: View {
    @Environment(MeetingModel.self) private var model

    var body: some View {
        let transcript = model.library.transcript
        let pin = model.coach.pin
        let canRestore = pin.map { !$0.visible && model.coach.advice(for: $0.id) != nil } ?? false
        if canRestore || transcript.shortCount > 0 {
            HStack(spacing: 8) {
                if canRestore, let pin {
                    Button {
                        model.coach.restorePin(pin.id)
                    } label: {
                        Label("Show answer", systemImage: "pin")
                    }.foregroundStyle(Theme.assistantText)
                }
                Spacer()
                if transcript.shortCount > 0 {
                    if !transcript.showAll {
                        Text(transcript.shortCount == 1 ? "1 short reply hidden" : "\(transcript.shortCount) short replies hidden")
                            .foregroundStyle(.secondary)
                    }
                    Button(transcript.showAll ? "Hide short replies" : "Show all") {
                        model.library.transcript.showAll.toggle()
                    }.foregroundStyle(Theme.info)
                        .help("Short replies are always included in your saved transcript.")
                }
            }.buttonStyle(.plain).font(.callout.weight(.medium))
        }
    }
}

private struct MeetingAssistantMessage: View {
    let advice: MeetingCoach.Advice
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Label("Assistant", systemImage: "sparkles").font(.system(size: 14, weight: .semibold))
            let drafted = advice.online.map { !$0.text.isEmpty && !$0.abstained && !$0.failed } ?? false
            if drafted, let online = advice.online { answer(online) }
            if let local = advice.local { answer(local) }
            if let reference = advice.reference {
                Text(verbatim: reference.text).lineLimit(expanded || reference.text.count <= 250 ? nil : (drafted ? 2 : 6)).textSelection(.enabled)
                HStack {
                    Text("Saved practice · \(reference.source)").lineLimit(1)
                    if reference.text.count > 250 {
                        Button(expanded ? "Show less" : "Read more") { expanded.toggle() }.buttonStyle(.plain).fontWeight(.semibold)
                    }
                }.font(.caption)
            }
            if !drafted, let online = advice.online, !online.abstained || (advice.reference == nil && advice.local == nil) { answer(online) }
        }
        .font(.system(size: 15)).lineSpacing(3).foregroundStyle(Theme.assistantText)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 10).padding(.horizontal, 13)
        .background(Theme.assistant.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private func answer(_ value: MeetingSuggestion) -> some View {
        if value.text.isEmpty && value.pending {
            Text("Thinking…").font(.callout)
        } else {
            Text(verbatim: value.text).textSelection(.enabled)
            Text(verbatim: value.origin).font(.caption).fontWeight(.medium)
        }
    }
}
