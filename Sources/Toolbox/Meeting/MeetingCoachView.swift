import SwiftUI

/// A detented slider. All three positions are also directly clickable and keyboard accessible.
struct MeetingModeSlider: View {
    @Binding var mode: MeetingMode
    @GestureState private var dragged: Double?

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width / 3
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 9).fill(Theme.inset.opacity(0.8))
                RoundedRectangle(cornerRadius: 7)
                    .fill(Theme.selectionFill)
                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Theme.tint.opacity(0.09)))
                    .padding(3).frame(width: width)
                    .offset(x: width * (dragged ?? Double(mode.rawValue)))
                    .animation(.easeOut(duration: 0.15), value: mode)
                HStack(spacing: 0) {
                    ForEach(MeetingMode.allCases) { choice in
                        Button {
                            mode = choice
                        } label: {
                            HStack(spacing: 3) {
                                if choice == .both { Image(systemName: "star.fill").font(.system(size: 9)).foregroundStyle(Theme.attention) }
                                Text(choice.title).font(.system(size: 12, weight: mode == choice ? .semibold : .regular)).lineLimit(1).minimumScaleFactor(0.8)
                            }
                            .foregroundStyle(mode == choice ? Theme.prominentText : Color.primary)
                            .frame(width: width, height: 32).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                            .accessibilityAddTraits(mode == choice ? .isSelected : [])
                    }
                }
            }
            .simultaneousGesture(DragGesture(minimumDistance: 4, coordinateSpace: .local)
                .updating($dragged) { value, state, _ in state = min(2, max(0, value.location.x / max(1, width) - 0.5)) }
                .onEnded { value in
                    let next = Int(min(2, max(0, value.location.x / max(1, width))))
                    if let position = MeetingMode(rawValue: next) { mode = position }
                })
        }
        .frame(height: 32)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Assistant mode")
        .accessibilityValue(mode.title)
        .accessibilityAdjustableAction { direction in
            let index = mode.rawValue + (direction == .increment ? 1 : -1)
            if let next = MeetingMode(rawValue: index) { mode = next }
        }
        .help("Drag or click to compare. Changing mode turns off automatic answers.")
    }
}

struct MeetingCoachView: View {
    @Environment(MeetingModel.self) private var model
    var small = false
    var compact = false
    @FocusState private var focused: Bool
    private var together: Bool { compact && model.coach.cue != nil && model.coach.pin?.visible == true }
    private var livePin: MeetingAnswerPin? {
        guard compact, model.running, let pin = model.coach.pin, pin.visible, model.coach.advice(for: pin.id) != nil else { return nil }
        return pin
    }

    var body: some View {
        @Bindable var coach = model.coach
        VStack(alignment: .leading, spacing: together ? 4 : small ? 7 : 10) {
            if livePin == nil {
                HStack {
                    MeetingLabel(compact ? "Meeting Assistant" : "Practice", "sparkles", color: Theme.assistant)
                    Spacer()
                    if coach.pin == nil && (coach.local != nil || coach.online != nil || coach.reference != nil) {
                        Button { coach.clear() } label: { Image(systemName: "xmark.circle") }.buttonStyle(.plain).help("Clear answer")
                    }
                    if model.running { assistantControls }
                }
            }
            if !model.running && !model.finished && !compact {
                MeetingModeSlider(mode: Binding(get: { coach.mode }, set: {
                    if model.canSelectMode { coach.mode = $0 }
                })).disabled(!model.canSelectMode)
            }
            if !model.running && !model.finished && !compact {
                HStack(spacing: 6) {
                    Text("Sources").font(.callout).foregroundStyle(.secondary)
                    MeetingContextButton()
                    Spacer()
                    let rounds = model.library.rounds(in: coach.context)
                    if !rounds.isEmpty { Text(meetingCount(rounds.count, "meeting")).font(.caption).foregroundStyle(.secondary) }
                }
            }
            if let reason = model.assistantIssue, model.phase == .live {
                HStack {
                    Text((coach.mode.localEnabled ? "Using Local only. " : "ChatGPT paused. ") + reason).meetingHint()
                    Spacer()
                    Button("Review") {
                        model.sheet = .consent
                        if compact { model.compact?.expand() }
                    }
                }
            } else if coach.local == nil && coach.online == nil && coach.reference == nil && !compact && !small && model.assistantOn && !model.finished {
                HStack(spacing: 5) {
                    Image(systemName: "checkmark.circle.fill").font(.caption2).foregroundStyle(Theme.info)
                    Text("\(coach.mode.title) selected").fontWeight(.semibold)
                    Text("· " + coach.mode.explanation).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }.font(.caption)
            }
            if model.finished {
                VStack(spacing: 10) {
                    Spacer()
                    Image(systemName: "clock.arrow.circlepath").font(.title).foregroundStyle(.secondary)
                    Text("Meeting ended").font(.headline)
                    Text(model.library.critical ? "Copy your notes and transcript or retry the save." :
                            "Open History to review your notes and transcript.")
                        .meetingHint().multilineTextAlignment(.center)
                    Spacer()
                }.frame(maxWidth: .infinity)
            } else if compact && !model.assistantOn {
                VStack(spacing: 10) {
                    Spacer()
                    Image(systemName: "sparkles").font(.title).foregroundStyle(.secondary)
                    Text("Assistant is off").font(.headline)
                    Text(model.running ? "Transcription and notes continue. Turn Assistant on for new questions." :
                            "Start a meeting to save a transcript and notes. You can turn Assistant on at any time.")
                        .meetingHint().multilineTextAlignment(.center).frame(maxWidth: 300)
                    Spacer()
                }.frame(maxWidth: .infinity)
            } else {
                answers
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(together ? 8 : small ? 12 : 16).cardBackground(corner: 17)
    }

    @ViewBuilder private var assistantControls: some View {
        MeetingAssistantStatus()
        Toggle("Assistant", isOn: Binding(get: { model.assistantOn }, set: { value in
            model.setAssistant(value)
            if compact, model.sheet == .consent { model.compact?.expand() }
        }))
        .labelsHidden().toggleStyle(ToolboxSwitchStyle())
        .disabled(!model.canToggleAssistant)
        .help("Turn answers on or off without interrupting the transcript or notes.")
    }

    private var answers: some View {
        @Bindable var coach = model.coach
        @Bindable var model = model
        return VStack(alignment: .leading, spacing: together ? 4 : small ? 7 : 10) {
            if coach.automatic && model.missingName && livePin == nil {
                Button {
                    model.tab = .settings
                    if compact { model.compact?.expand() }
                } label: {
                    Label("Add your first name in Settings to recognize questions for you.", systemImage: "person.wave.2")
                        .font(.callout).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }.buttonStyle(.borderless)
            }
            if let pin = livePin, let advice = coach.advice(for: pin.id) {
                // The pin scrolls its own long content. Keep the next point
                // directly under it even when the Compact window is tall.
                MeetingPinnedAnswer(pin: pin, advice: advice, compact: true).id(pin.id)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        if let pin = coach.pin, !pin.visible {
                            Button { coach.restorePin(pin.id) } label: { Label("Show answer", systemImage: "pin") }
                                .buttonStyle(.plain).foregroundStyle(Theme.assistantText)
                        } else if coach.local == nil && coach.online == nil && coach.reference == nil {
                            coachIntro
                        } else {
                            if !coach.last.isEmpty {
                                Text(coach.last).font(.callout).foregroundStyle(.secondary).lineLimit(2).textSelection(.enabled)
                            }
                            if let local = coach.local { MeetingAnswerView(answer: local, cloud: false) }
                            if let reference = coach.reference { MeetingPracticeExcerpt(item: reference).id(reference.id) }
                            if let online = coach.online, !online.failed || coach.pausedCloud == nil { MeetingAnswerView(answer: online, cloud: true) }
                        }
                    }.frame(maxWidth: .infinity, alignment: .topLeading)
                }.scrollBounceBehavior(.basedOnSize)
            }
            if let cue = coach.cue { MeetingCoachingLine(cue: cue) }
            if !compact && !model.running && coach.context.kind == .interview {
                HStack {
                    Button { model.sheet = .prep } label: { Label("Interview prep", systemImage: "book.closed") }
                        .buttonStyle(.borderless)
                    Spacer()
                    let saved = model.activePractice.filter(\.canMatch).count
                    let count = model.cards.count + saved
                    if count > 0 { Text("\(count) ready").foregroundStyle(.secondary) }
                }.font(.callout)
            }
            if livePin != nil {
                Spacer(minLength: 0)
                HStack {
                    if coach.mode.onlineEnabled && model.plan.ready { MeetingUsageLink().font(.caption) }
                    Spacer()
                    assistantControls
                }
            } else if coach.mode.onlineEnabled && model.plan.ready && coach.pausedCloud == nil {
                HStack(spacing: 6) {
                    Text("Using ChatGPT plan").fontWeight(.medium)
                    if !model.running && coach.context.kind != .general {
                        Toggle("Use sources", isOn: $model.sharePractice).toggleStyle(ToolboxSwitchStyle())
                            .help("Include relevant facts, practice and previous meeting excerpts from this group when you press Ask.")
                    } else if coach.materials?.share == true { Text("· Matching sources").foregroundStyle(.secondary) }
                    Spacer()
                    MeetingUsageLink()
                }.font(.caption)
            }
            if !model.running && !compact {
                HStack(spacing: 7) {
                    TextField("Ask a question…", text: $coach.input)
                        .textFieldStyle(.roundedBorder).focused($focused)
                        .onSubmit { if !disabled { ask() } }
                        .accessibilityLabel("Practice question")
                    if !coach.last.isEmpty {
                        Button { coach.input = coach.last; focused = true } label: { Image(systemName: "arrow.counterclockwise") }
                            .help("Use the same question again").accessibilityLabel("Reuse question")
                    }
                    Button("Ask") { ask() }.disabled(disabled).buttonStyle(.borderedProminent)
                }.controlSize(.regular)
            }
        }
    }

    private var disabled: Bool {
        model.coach.input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.phase == .stopping ||
        model.coach.input.count > 1_600
    }

    private func ask() {
        let coach = model.coach
        model.prepareMaterials(sharing: model.sharePractice)
        coach.ask(coach.input, profile: model.activeFacts)
        coach.input = ""
    }

    @ViewBuilder private var coachIntro: some View {
        if compact && model.running {
            Text("Listening for questions and details worth clarifying.").meetingHint()
        } else if model.coach.input.count > 1_600 {
            Text("Shorten the question to 1,600 characters.").foregroundStyle(Theme.caution)
        } else if model.coach.pausedCloud != nil {
            Text("Review to resume ChatGPT answers.").meetingHint()
        } else if model.coach.mode.onlineEnabled && (!model.plan.ready || model.plan.welcome) {
            Text(model.coach.mode == .both ? "Local answers are ready. Connect ChatGPT for a second answer." : "Connect your ChatGPT plan to ask a question.")
                .meetingHint()
            Button("Open ChatGPT settings") {
                model.tab = .settings
                if compact { model.compact?.expand() }
            }.buttonStyle(.borderless)
        } else if model.coach.mode.onlineEnabled {
            if model.coach.context.kind == .general {
                Text("Ask sends only your question to ChatGPT.").meetingHint()
            } else {
                Text(model.sharePractice ? "Ask sends your question and matching excerpts from the selected sources to ChatGPT." :
                     "Ask sends your question and individually shared facts to ChatGPT.").meetingHint()
            }
        } else if model.coach.automatic && model.missingName {
            Text("You can still ask a question below.").meetingHint()
        } else if model.coach.automatic {
            Text(model.usingCall ? "Listening for questions directed to you." :
                    "Listening on the microphone only. Enable system audio in Settings before your next call to hear other apps.").meetingHint()
        } else if !model.running && !compact, let card = model.cards.first(where: { $0.id == "webhook" }) ?? model.cards.first {
            VStack(alignment: .leading, spacing: 10) {
                Text("Practice question").font(.callout).foregroundStyle(.secondary)
                Text(card.question).font(.system(size: 16, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                Text(card.hint).font(.system(size: 14)).lineSpacing(2).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                Button { model.coach.input = card.question; focused = true } label: {
                    Label("Try this question", systemImage: "arrow.up.forward")
                }.buttonStyle(.borderless)
            }.padding(small ? 10 : 14).frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.assistant.opacity(0.11), in: RoundedRectangle(cornerRadius: 12))
        } else {
            Text(MeetingResponses.localAvailable ? "Ask Apple Intelligence on this Mac." : "Use prepared questions and reviewed facts on this Mac.")
                .meetingHint()
        }
    }
}

struct MeetingAnswerView: View {
    let answer: MeetingSuggestion
    let cloud: Bool
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: cloud ? "cloud" : "desktopcomputer")
                Text(answer.origin).lineLimit(1)
                Spacer()
                if answer.pending { ProgressView().controlSize(.mini) }
                if let first = answer.firstMS { Text(first == 0 ? "<1 ms" : "\(first) ms").monospacedDigit().help("First readable text") }
            }.font(.caption.weight(.medium)).foregroundStyle(cloud ? Theme.assistantText : Theme.info)
            if !answer.text.isEmpty {
                Text(answer.text).font(.system(size: 14, weight: .medium)).lineSpacing(2)
                    .foregroundStyle(answer.failed ? .secondary : .primary)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            if let evidence = answer.evidence {
                Button { expanded.toggle() } label: {
                    HStack {
                        Image(systemName: "book.closed")
                        Text(evidence.topic).lineLimit(1)
                        Image(systemName: expanded ? "chevron.down" : "chevron.right")
                    }.font(.callout.weight(.medium))
                }.buttonStyle(.borderless)
                if expanded {
                    Text(evidence.fact).textSelection(.enabled)
                    Text(evidence.origin + " · " + evidence.date.formatted(date: .abbreviated, time: .omitted)).meetingHint()
                }
            }
            if let elapsed = answer.elapsedMS, elapsed != answer.firstMS {
                Text("Complete in \(elapsed) ms").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(11).background((cloud ? Theme.assistant : Theme.info).opacity(0.11), in: RoundedRectangle(cornerRadius: 12))
    }
}

struct MeetingUsageLink: View {
    var body: some View {
        if let url = URL(string: "https://chatgpt.com/settings/usage") { Link("Manage usage", destination: url) }
    }
}
