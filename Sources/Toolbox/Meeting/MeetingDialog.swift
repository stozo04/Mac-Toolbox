import SwiftUI

enum MeetingSheet: Equatable {
    case setup, transcriptOnly, rehearsal, welcome, prep, metrics, importHistory, invite, fact, reference, consent, startAssistant, generateNotes

    var dismissLabel: String? {
        switch self {
        case .startAssistant: nil
        case .fact, .reference, .setup, .transcriptOnly, .consent, .importHistory, .generateNotes: "Cancel"
        case .rehearsal, .welcome, .prep, .metrics, .invite: "Close"
        }
    }
}

struct MeetingDialog: View {
    @Environment(MeetingModel.self) private var model
    @Environment(AppState.self) private var state

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            switch model.sheet {
            case .metrics: metrics
            case .generateNotes:
                if let review = model.noteMaker.review { MeetingNotesConsent(review: review) }
            case .prep: preparation
            case .welcome: welcome
            case .rehearsal: MeetingCoachView().frame(height: 395)
            case .setup: MeetingAssistantChoice()
            case .transcriptOnly: MeetingTranscriptChoice()
            case .consent, .startAssistant: MeetingSourceSelection()
            case .importHistory: history
            case .invite: if let invite = model.invite { MeetingInviteDetails(event: invite) }
            case .reference: if let item = model.references.edit { MeetingReferenceEditor(item: item) }
            case .fact: if let fact = model.sources.edit { MeetingFactEditor(item: fact) }
            case nil: EmptyView()
            }
            HStack {
                if model.sheet == .metrics {
                    Button("Open Logs") {
                        model.performance.summarize()
                        model.sheet = nil
                        state.search = ""
                        state.page = .logs
                    }
                }
                if model.sheet == .invite && !model.running && !model.finished {
                    Button("Change meeting") { model.tab = .calendar; model.sheet = nil }
                }
                if model.sheet == .startAssistant {
                    Button("Back") { model.sheet = .setup }.keyboardShortcut(.cancelAction)
                } else if model.sheet == .transcriptOnly {
                    Button("Back") { model.sheet = .setup }
                }
                Spacer()
                if let label = model.sheet?.dismissLabel {
                    Button(label) {
                        if model.sheet == .reference { model.references.edit = nil }
                        if model.sheet == .importHistory { model.library.preview = nil }
                        model.sheet = nil
                    }.keyboardShortcut(.cancelAction)
                }
                if model.sheet == .transcriptOnly {
                    Button("Start Meeting", action: model.startTranscript)
                        .buttonStyle(.borderedProminent).disabled(!model.ready)
                }
                if model.sheet == .consent || model.sheet == .startAssistant {
                    Button(model.sheet == .startAssistant ? "Share & Start Meeting" : "Share & Enable Assistant") {
                        model.confirmAssistant()
                    }
                    .disabled(!model.canConfirmAssistant)
                    .buttonStyle(.borderedProminent)
                }
                if model.sheet == .generateNotes, let review = model.noteMaker.review {
                    if review.destination == nil {
                        Button("Open Settings") {
                            model.sheet = nil
                            model.tab = .settings
                        }.buttonStyle(.borderedProminent)
                    } else {
                        Button("Share & Generate Notes") {
                            model.noteMaker.approve(review.id)
                            model.sheet = nil
                        }
                        .disabled(!model.noteMaker.canApprove(review.id))
                        .buttonStyle(.borderedProminent)
                    }
                }
                if model.sheet == .welcome {
                    Button("Continue") { model.reviewUsage() }.buttonStyle(.borderedProminent)
                }
                if model.sheet == .importHistory, let items = model.library.preview, !items.records.isEmpty {
                    Button("Import " + meetingCount(items.records.count, "meeting")) {
                        model.sheet = nil
                        Task { await model.library.importMeetings() }
                    }.buttonStyle(.borderedProminent)
                }
            }
        }
        .frame(width: model.sheet == .metrics ? 615 : 530)
        .padding(22)
    }

    private var preparation: some View {
        @Bindable var coach = model.coach
        return Group {
            MeetingLabel("Interview prep", "book.closed")
            ToolboxTabs(title: "Question packs", selection: $coach.prep, choices: MeetingPrep.allCases) {
                Text($0.rawValue)
            }
            Text("Prepared on this Mac. Choose a question to put it in Meeting Assistant, then press Ask when you’re ready.").meetingHint()
            if coach.prep != .none {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(model.activePractice) { note in
                            DisclosureGroup {
                                Text(verbatim: note.text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                                Text(verbatim: note.source).meetingHint()
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(verbatim: note.question.isEmpty ? note.title : note.question).font(.headline)
                                    Label("Practice · " + (note.company ?? "All interviews"), systemImage: "book.closed").meetingHint()
                                }
                            }.meetingInset()
                        }
                        ForEach(model.cards) { card in
                            VStack(alignment: .leading, spacing: 5) {
                                HStack {
                                    Text(card.question).font(.headline)
                                    Spacer()
                                    Button("Try") { coach.input = card.question; model.tab = .current; model.sheet = nil }
                                }
                                Text(card.hint).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                                if let fact = card.fact { Label(fact.origin, systemImage: "book.closed").meetingHint() }
                            }.meetingInset()
                        }
                    }
                }.frame(height: 290)
            }
        }
    }

    private var metrics: some View {
        let report = model.performance
        return Group {
            HStack {
                MeetingLabel("Meeting performance", "chart.xyaxis.line")
                Spacer()
                Text("Run " + report.metrics.run).font(.callout.monospaced()).foregroundStyle(.secondary)
            }
            Text("Times are in milliseconds. Median and 95th percentile cover the latest 256 samples per stage. Worst covers the entire run.").meetingHint()
            if report.processing.total > 0 {
                Text("Live checks  ·  \(report.processing.summary)").font(.callout.weight(.medium)).monospacedDigit()
                    .help("ChatGPT’s reported speed for completed checks, including silent decisions. Fast requested for \(report.processing.requested) of \(report.processing.total).")
            }
            if report.liveAnswers.timed > 0 {
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(report.liveAnswers.under800) of \(report.liveAnswers.timed) live answers ready in under 800 ms")
                        .font(.callout.weight(.semibold)).monospacedDigit()
                    Text("Timing at delivery for answers with a speech-end estimate. Evals grades separate test calls.").meetingHint()
                }
            }
            ScrollView {
                Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 8) {
                    GridRow {
                        Text("Stage").frame(maxWidth: .infinity, alignment: .leading)
                        Text("Count")
                        Text("Median")
                        Text("95th")
                        Text("Worst")
                    }.fontWeight(.semibold)
                    Divider()
                    ForEach(MeetingMetrics.Stage.allCases, id: \.self) { stage in
                        if let stats = report.stats[stage] {
                            let values = stats.summary
                            GridRow {
                                Text(stage.title)
                                Text("\(stats.count)")
                                Text("\(values["median_ms"] ?? 0)")
                                Text("\(values["p95_ms"] ?? 0)")
                                Text("\(stats.worst)")
                            }.monospacedDigit()
                        }
                    }
                }
                if report.stats.isEmpty {
                    Text("Ask a question or start a meeting to collect timings.").foregroundStyle(.secondary).padding(.vertical, 34)
                }
            }.frame(height: (report.stats.isEmpty ? 130 : report.liveAnswers.timed > 0 ? 212 : 278) - (report.processing.total > 0 ? 28 : 0))
            Text("Frames dropped  \(report.dropped)   ·   Replies cancelled  \(report.cancelled)   ·   Questions held back  \(model.coach.withheld)")
                .font(.callout).monospacedDigit()
            Text("We time six stable words or a shorter complete answer before drawing. NVIDIA estimates speech end. Logs contain durations and counts, never meeting text.").meetingHint()
        }
    }

    private var welcome: some View {
        Group {
            MeetingLabel("Using ChatGPT plan", "checkmark.circle", color: Theme.success)
            Text("Toolbox can use your ChatGPT plan for text answers. Requests count toward your plan limits and may use credits according to your ChatGPT settings.")
            Text("Audio stays on your Mac. Choose which facts to share in Sources. Signing in gives Toolbox no access to ChatGPT memories or past conversations.").meetingHint()
            MeetingUsageLink()
        }
    }

    @ViewBuilder private var history: some View {
        if let preview = model.library.preview {
            MeetingLabel("Import Meeting Helper history", "square.and.arrow.down")
            Text(preview.summary).font(.headline)
            Text("Only new meetings are copied. Conflicting IDs, unreadable files and identical meetings are skipped. A pending recording will appear as interrupted.").meetingHint()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(preview.records) { item in
                        HStack {
                            Text(item.title).lineLimit(1)
                            Spacer()
                            Text(meetingCount(item.segments.count, "turn")).foregroundStyle(.secondary)
                        }
                    }
                }
            }.frame(maxHeight: 245)
        }
    }
}

private struct MeetingFactEditor: View {
    @Environment(MeetingModel.self) private var model
    @State var item: MeetingFact
    var body: some View {
        Group {
            MeetingLabel("Review a personal fact", "checkmark.seal")
            TextField("Topic", text: $item.topic)
            MeetingCompanyField(company: $item.company)
            TextField("Question this answers (optional)", text: $item.question)
            TextEditor(text: $item.fact).font(.body).frame(height: 125).meetingInset()
            HStack {
                TextField("Source", text: $item.origin)
                DatePicker("Date", selection: $item.date, displayedComponents: .date).labelsHidden()
            }
            Text("Keep only details you can verify. Use up to 1,200 characters. Leave the company blank for all interviews. Approve sharing separately.").meetingHint()
            if let error = model.sources.error { Text(error).foregroundStyle(Theme.error) }
            HStack {
                Text("\(item.fact.count) / 1,200").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Approve on this Mac") {
                    model.sources.save(item)
                    if model.sources.edit == nil { model.sheet = nil }
                }.buttonStyle(.borderedProminent)
            }
        }
    }
}

extension MeetingMetrics.Stage {
    var title: String {
        switch self {
        case .startup: "Start to input ready"
        case .resume: "Resume to input ready"
        case .notes: "Generate notes"
        case .modelLoad: "Speech model setup"
        case .capture: "Peak frame processing"
        case .audioQueue: "Peak queue delay"
        case .draft: "Speech start to first draft"
        case .preview: "Speech pause to full-context draft"
        case .endpoint: "Speech end to transcript"
        case .transcription: "Final speech recognition"
        case .speaker: "Speaker processing per turn"
        case .matching: "Recognize questions"
        case .documents: "Read project files"
        case .preparation: "Prepare ChatGPT"
        case .practiceImport: "Preview practice files"
        case .references: "Find practice reference"
        case .referenceEndToEnd: "Speech end to practice reference"
        case .local: "Local first text"
        case .localOpening: "Local opening"
        case .localCompletion: "Local complete"
        case .localEndToEnd: "Speech end to local opening"
        case .auth: "ChatGPT connection"
        case .headers: "ChatGPT response headers"
        case .firstText: "ChatGPT first text"
        case .opening: "ChatGPT opening"
        case .completion: "ChatGPT response received"
        case .cloudEndToEnd: "Speech end to ChatGPT opening"
        case .cloudFinished: "Speech end to complete guidance"
        case .liveFirstDelta: "Live request to first response text"
        case .liveAfterDelta: "First response text to live opening"
        case .saving: "Save and verify"
        case .calendar: "Calendar operation"
        }
    }
}
