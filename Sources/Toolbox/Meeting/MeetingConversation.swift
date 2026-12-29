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
    @State private var allLines = false
    let turn: MeetingTurn

    var body: some View {
        let display = model.library.record?.name(for: turn) ?? turn.label
        let key = model.library.record?.speakerKey(for: turn)
        HStack(spacing: 7) {
            Button {
                name = model.library.record?.assignedName(for: turn) ?? ""
                allLines = false
                editing = true
            } label: {
                HStack(spacing: 5) {
                    Text(verbatim: display).fontWeight(.semibold).lineLimit(1)
                    if turn.track == .microphone { Image(systemName: "mic.fill").font(.caption2) }
                    if turn.final && key != nil { Image(systemName: "chevron.down").font(.system(size: 9)) }
                }
            }.buttonStyle(.plain)
                .foregroundStyle(turn.track == .microphone ? Theme.info : .primary)
                .disabled(!turn.final || key == nil || model.library.blocked || model.phase == .stopping)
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
            if model.library.record?.speakerKey(for: turn) == "mic" {
                Text("Applies to your microphone for this meeting.").meetingHint()
            } else if let speaker = turn.speaker, turn.track == .microphone, model.library.record?.sharedMicrophone == true {
                Toggle("Apply to all lines from speaker \(speaker)", isOn: $allLines)
                Text(allLines ? "Other lines you named individually keep their names." : "Only this line will change. Two voices can share a number.").meetingHint()
            } else if let speaker = turn.speaker {
                Text("Applies to every line from speaker \(speaker). Speaker numbers are estimates.").meetingHint()
            } else {
                Text("Only this line will change. No speaker number was detected.").meetingHint()
            }
            HStack {
                Button("Reset") { name = ""; save() }
                Spacer()
                Button("Cancel") { editing = false }.keyboardShortcut(.cancelAction)
                Button("Save", action: save).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }.frame(width: 282).padding(15)
    }

    private func save() {
        model.library.name(turn, as: name, allLines: allLines)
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
                if cue.kind != .hint || cue.label != cue.kind.rawValue {
                    Text(verbatim: cue.label).font(.caption.weight(.semibold)).lineLimit(1).help(cue.label)
                }
                let content = Text(verbatim: cue.kind == .hint ? MeetingTalkingPoints.display(cue.text) : cue.text)
                    .font(.system(size: 14)).lineSpacing(2).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityLabel(Text(verbatim: cue.text)).accessibilityHint(Text(verbatim: cue.label))
                ViewThatFits(in: .vertical) {
                    content
                    ScrollView { content.padding(.trailing, 8) }.scrollIndicatorsFlash(onAppear: true)
                }.frame(maxHeight: 78).fixedSize(horizontal: false, vertical: true).help(cue.text)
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

/// Presentation only. Deliver each new word immediately, preserving the original
/// answer for validation, attribution and the first-six-words measurement.
enum MeetingTalkingPoints {
    static func display(_ text: String) -> String {
        var lines = [String]()
        var start = text.startIndex
        func append(until end: String.Index) {
            let point = text[start..<end].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !point.isEmpty else { return }
            lines.append(point.hasPrefix("•") ? point : "• " + point)
            start = end
        }
        text.enumerateSubstrings(in: text.startIndex..., options: [.bySentences, .substringNotRequired]) { _, range, _, stop in
            let end = range.lowerBound
            // Foundation can report a sentence break inside a name such as .NET.
            guard end > start, text[text.index(before: end)] != "." else { return }
            append(until: end)
            if lines.count == 2 { stop = true }
        }
        append(until: text.endIndex)
        return lines.joined(separator: "\n")
    }
}

/// The live answer leads. Its question and attribution stay available without
/// putting two extra lines between the listener and the first talking point.
private struct MeetingAnswerControls: View {
    @Environment(MeetingModel.self) private var model
    @State private var showingDetails = false
    let pin: MeetingAnswerPin
    let advice: MeetingCoach.Advice

    var body: some View {
        HStack(spacing: 4) {
            Button { showingDetails.toggle() } label: {
                Image(systemName: "info.circle").frame(width: 23, height: 23)
            }
            .accessibilityLabel("Show answer details").help("Question and sources")
            .popover(isPresented: $showingDetails) {
                let content = VStack(alignment: .leading, spacing: 7) {
                    Text(verbatim: pin.question).font(.headline)
                    if let reference = advice.reference { Text("Saved practice · \(reference.source)") }
                    if let local = advice.local { details(local) }
                    if let online = advice.online { details(online) }
                }
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(.primary).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                ViewThatFits(in: .vertical) {
                    content
                    ScrollView { content.padding(.trailing, 8) }
                }
                .frame(width: 290).frame(maxHeight: 320).fixedSize(horizontal: false, vertical: true).padding()
            }
            Button { model.coach.dismissPin(pin.id) } label: {
                Image(systemName: "xmark.circle").frame(width: 23, height: 23)
            }.accessibilityLabel("Dismiss answer").help("Dismiss answer")
        }.font(.system(size: 16)).buttonStyle(.plain).foregroundStyle(Theme.assistantText)
    }

    @ViewBuilder private func details(_ answer: MeetingSuggestion) -> some View {
        Text(verbatim: answer.origin).font(.callout.weight(.medium))
        if let evidence = answer.evidence {
            Text(verbatim: evidence.fact)
            Text(evidence.origin + " · " + evidence.date.formatted(date: .abbreviated, time: .omitted)).meetingHint()
        }
        if let first = answer.firstMS { Text("First readable text in \(first) ms").meetingHint() }
        if let elapsed = answer.elapsedMS, elapsed != answer.firstMS { Text("Complete in \(elapsed) ms").meetingHint() }
    }
}

/// A single stationary card. The transcript and each long answer scroll independently.
struct MeetingPinnedAnswer: View {
    let pin: MeetingAnswerPin
    let advice: MeetingCoach.Advice
    var compact = false

    var body: some View {
        let layout = compact ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                             : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        HStack(alignment: .top, spacing: compact ? 5 : 12) {
            layout {
                if let online = advice.online { suggestion(online, live: true) }
                if let reference = advice.reference {
                    column("Saved practice · \(reference.source)", text: reference.text)
                } else if let local = advice.local {
                    suggestion(local)
                }
            }
            MeetingAnswerControls(pin: pin, advice: advice)
        }
        .foregroundStyle(Theme.assistantText)
        .padding(.horizontal, compact ? 8 : 14).padding(.vertical, compact ? 6 : 10)
        .background(Theme.assistant.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .contain)
    }

    private func suggestion(_ value: MeetingSuggestion, live: Bool = false) -> some View {
        column(value.origin, text: value.text.isEmpty && value.pending ? "Thinking…" : value.text,
               showSource: !live, points: live && !value.text.isEmpty && !value.failed && !value.abstained)
    }

    private func column(_ title: String, text: String, showSource: Bool = true, points: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if showSource { Text(verbatim: title).font(.caption.weight(.semibold)).lineLimit(1).help(title) }
            let display = points ? MeetingTalkingPoints.display(text) : text
            let answer = Text(verbatim: display).font(.system(size: compact ? 14 : 15, weight: .medium)).lineSpacing(compact ? 2 : 4).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityLabel(Text(verbatim: text)).accessibilityHint(Text(verbatim: title))
            ViewThatFits(in: .vertical) {
                answer
                VStack(alignment: .leading, spacing: 4) {
                    ScrollView { answer.padding(.trailing, 8) }.scrollIndicatorsFlash(onAppear: true)
                    Label("Scroll for more", systemImage: "arrow.up.and.down").font(.caption2)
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
            if drafted, let online = advice.online { answer(online, points: true) }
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

    @ViewBuilder private func answer(_ value: MeetingSuggestion, points: Bool = false) -> some View {
        if value.text.isEmpty && value.pending {
            Text("Thinking…").font(.callout)
        } else {
            Text(verbatim: points ? MeetingTalkingPoints.display(value.text) : value.text).textSelection(.enabled)
            Text(verbatim: value.origin).font(.caption).fontWeight(.medium)
        }
    }
}
