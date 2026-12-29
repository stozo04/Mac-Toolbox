import SwiftUI
import UniformTypeIdentifiers

extension MeetingModel {
    func selectChatModel(_ slug: String) {
        guard serviceAvailable, !running, plan.selected != slug, plan.models.contains(where: { $0.slug == slug }) else { return }
        coach.automatic = false
        coach.clear()
        plan.selected = slug
        library.settings.preferredChatModel = slug
        performance.metrics.event("Changed the selected ChatGPT model", stage: .auth)
    }

    func beginSetup() {
        guard ready, sheet == nil else { return }
        sheet = .setup
    }

    var canSelectMode: Bool { phase == .idle && (sheet == nil || sheet == .rehearsal) }
    var canUsePlan: Bool { plan.ready && !plan.welcome }
    var needsPlan: Bool { coach.mode.onlineEnabled && !canUsePlan }
    var requiresName: Bool { library.settings.requireName == true }
    var missingName: Bool {
        requiresName && MeetingTopic.normalized(library.settings.name).isEmpty && MeetingTopic.normalized(library.record?.speakerNames?["mic"] ?? "").isEmpty
    }

    func chooseAssistant(_ use: Bool) {
        guard sheet == .setup, ready else { return }
        if !use { sheet = .transcriptOnly; return }
        guard canUsePlan, login == nil else { return }
        shareSources = true
        sheet = .startAssistant
    }

    func startTranscript() {
        guard sheet == .transcriptOnly, ready else { return }
        sheet = nil
        assistantForNext = false
        coach.context = .general
        start()
    }

    var serviceAvailable: Bool { canUsePlan && login == nil && !practice }
    var serviceMessage: String {
        if login != nil || plan.busy { return "Connecting to ChatGPT…" }
        if plan.welcome { return "Review ChatGPT usage in Settings first." }
        if practice { return "Assistant is unavailable for practice audio." }
        return "No assistant connected. Connect ChatGPT in Settings."
    }

    var assistantIssue: String? {
        if let reason = coach.pausedCloud { return reason }
        if case .failed(let message) = coach.live?.status { return message }
        if let live = coach.live, !live.connected { return "ChatGPT disconnected. Check Settings." }
        return nil
    }

    var canToggleAssistant: Bool {
        (phase == .live || phase == .paused) && (assistantOn || serviceAvailable)
    }
}

struct MeetingAssistantChoice: View {
    @Environment(MeetingModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text("Meeting · " + model.library.title).font(.callout).foregroundStyle(Theme.info).lineLimit(1)
            Text("Use Meeting Assistant?").font(.title2.bold()).padding(.bottom, 4)
            option(true, title: "Yes", message: model.serviceAvailable ? "Review live coaching and sources before sharing with ChatGPT." : model.serviceMessage)
            option(false, title: "No", message: "Transcribe and save on this Mac.")
            if !model.serviceAvailable && model.login == nil {
                Button("Open Settings") { model.sheet = nil; model.tab = .settings }
                    .buttonStyle(.borderless).foregroundStyle(Theme.info)
            }
        }
    }

    private func option(_ assistant: Bool, title: String, message: String) -> some View {
        let disabled = assistant && !model.serviceAvailable
        let preferred = assistant && model.serviceAvailable
        return Button { model.chooseAssistant(assistant) } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(title).font(.headline)
                    Text(verbatim: message).meetingHint(disabled ? Theme.caution : Color.secondary)
                }
                Spacer()
                if !disabled {
                    Image(systemName: "chevron.right").foregroundStyle(preferred ? Theme.info : Color.secondary)
                }
            }
            .padding(13).frame(maxWidth: .infinity, alignment: .leading)
            .background(preferred ? Theme.info.opacity(0.14) : Theme.inset.opacity(0.65), in: RoundedRectangle(cornerRadius: 11))
            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(preferred ? Theme.info : Theme.stroke))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(disabled || !model.ready)
        .accessibilityLabel(title).accessibilityHint(message)
    }
}

struct MeetingTranscriptChoice: View {
    @Environment(MeetingModel.self) private var model

    var body: some View {
        Text("Assistant off").font(.callout).foregroundStyle(Theme.info)
        Text("Transcript and notes").font(.title2.bold())
        Text("Transcription and notes stay on this Mac.").meetingHint()
        if model.serviceAvailable {
            Text("You can turn on Assistant during the meeting.").meetingHint()
        }
    }
}

struct MeetingSourceSelection: View {
    @Environment(MeetingModel.self) private var model
    @State private var choosing = false
    private var review: MeetingSourceReview { model.review }
    private var group: MeetingContext { review.group }
    private var isWork: Bool { group.kind == .work }

    var body: some View {
        VStack(alignment: .leading, spacing: review.expanded ? 9 : 12) {
            let modelName = model.plan.selectedModel?.label ?? "ChatGPT"
            let effort = model.plan.liveEffort.map { " · " + $0.title } ?? ""
            let speed = model.plan.liveTier == nil ? "" : " · Fast requested"
            Text((model.sheet == .startAssistant ? "Step 2 of 2 · ChatGPT · " : "Meeting Assistant · ChatGPT · ") + modelName + effort + speed)
                .font(.callout).foregroundStyle(Theme.info).lineLimit(2)
            Text("Review sources").font(.title2.bold())
            ToolboxTabs(title: "Meeting type", selection: Binding(get: { group.kind }, set: { kind in
                if group.kind != kind { choose(MeetingContext(kind)) }
            }), choices: MeetingContext.Kind.allCases) { kind in
                Text(kind == .general ? "Personal" : kind.rawValue)
            }
            .disabled(model.groupLocked)
            if group.kind != .general {
                HStack {
                    Text(isWork ? "Project" : "Company").font(.headline)
                    Spacer()
                    Button { choosing = true } label: {
                        HStack(spacing: 6) {
                            Text(group.reviewName).lineLimit(1)
                            Image(systemName: "chevron.right").font(.caption)
                        }.foregroundStyle(Theme.info)
                    }.buttonStyle(.borderless).disabled(model.groupLocked)
                        .popover(isPresented: $choosing) {
                            MeetingGroupSearch(group: group, choose: choose).environment(model)
                        }
                }.padding(.vertical, 3)
            }
            if model.sheet == .consent && !model.groupLocked {
                Text("This choice is for guidance only. The meeting’s group in History stays unchanged.").meetingHint()
            }
            sourceList
            if group.kind == .interview || (isWork && !group.name.isEmpty) { folder }
            if review.reading {
                HStack { ProgressView().controlSize(.small); Text("Reading files on this Mac…").meetingHint() }
            } else if let warning = review.warning { Text(warning).meetingHint(Theme.caution) }
            if model.shareSources && review.tooLarge {
                Text("Over 400 KB of text. Deselect sources before sharing. Nothing will be cut off.").meetingHint(Theme.caution)
            }
            if !model.serviceAvailable {
                Text(model.serviceMessage).meetingHint(Theme.caution)
            } else if !model.canConfirmAssistant && !review.reading && !(model.shareSources && review.tooLarge) {
                Text("Settings or sources changed. Reopen this step to review the new selection.").meetingHint(Theme.caution)
            }
            if model.missingName {
                Text("You require your name for questions. Add it in Settings to receive guidance.").meetingHint(Theme.caution)
            }
            if !model.library.settings.system {
                Text("Microphone only. Enable system audio in Settings to hear people in other apps.").meetingHint(Theme.caution)
            }
            Text(disclosure).meetingHint()
            HStack {
                Text("ChatGPT plan limits and enabled credits apply.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                MeetingUsageLink()
            }
        }
        // Leave the approval controls visible in the smallest window. The
        // source list can scroll when more than one setup warning is present.
        .frame(maxHeight: 455)
    }

    private var disclosure: String {
        let included = model.shareSources && review.count > 0
        let start = included ? "ChatGPT receives the selected text and may receive it again." : "No saved sources will be shared."
        return start + " Throughout the call, ChatGPT can receive text from both sides, including statements, stable drafts and earlier remarks. " +
            "It can see if you were addressed. This can increase plan usage. Audio stays on this Mac."
    }

    private func choose(_ selection: MeetingContext) {
        guard selection != group else { return }
        model.offerSources(selection)
    }

    private var sourceList: some View {
        @Bindable var model = model
        @Bindable var review = model.review
        let rows = review.visibleRows
        let practice = review.practiceCount
        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 10) {
                Button { review.expanded.toggle() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: review.expanded ? "chevron.down" : "chevron.right").font(.caption.bold()).frame(width: 10)
                        Text("Sources · \(model.shareSources ? review.count : 0) selected").fontWeight(.semibold)
                    }
                }.buttonStyle(.borderless).foregroundStyle(Theme.info).accessibilityValue(review.expanded ? "Expanded" : "Collapsed")
                Spacer()
                Button {
                    let files = MeetingChoose.files("Add files for this meeting", types: [.plainText, .pdf, UTType(filenameExtension: "md") ?? .text,
                                                                                       UTType(filenameExtension: "markdown") ?? .text])
                    guard !files.isEmpty else { return }
                    review.add(files, includeExisting: model.shareSources)
                    model.shareSources = true
                } label: {
                    Label("Add Files…", systemImage: "plus")
                }.buttonStyle(.borderless).disabled(review.reading).help("Add files for this meeting only")
            }
            if review.expanded {
                HStack {
                    Toggle("Use sources", isOn: $model.shareSources).toggleStyle(ToolboxSwitchStyle())
                        .accessibilityLabel("Use sources")
                    Spacer()
                    if practice > 0 {
                        Toggle("Include practice (\(practice))", isOn: $review.includePractice)
                            .toggleStyle(ToolboxSwitchStyle()).disabled(!model.shareSources)
                            .accessibilityLabel("Include practice (\(practice))")
                            .help("Include saved practice examples in this review. Your library stays unchanged.")
                    }
                }
                if rows.isEmpty {
                    Text("No sources selected. Add files or choose a group.").meetingHint()
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 5) {
                            ForEach(rows) { row in
                                MeetingReviewItem(row: row, included: Binding(
                                    get: { !review.excluded.contains(row.id) }, set: { review.select(row, $0) }
                                ))
                            }
                        }
                    }
                    .frame(minHeight: 28, maxHeight: CGFloat(min(rows.count, 4) * 33 - 5))
                    .scrollIndicatorsFlash(onAppear: true)
                    .layoutPriority(-1)
                    .disabled(!model.shareSources)
                }
            } else {
                Text("Add files for this meeting only.").font(.caption).foregroundStyle(.secondary)
            }
        }.meetingInset()
    }

    @ViewBuilder private var folder: some View {
        let projects = review.projects
        let folder = projects.folder(for: group)
        let title = isWork ? "Link Project Folder…" : "Link Interview Folder…"
        let prompt = isWork ? "Choose this project’s folder" : "Choose the shared folder for all interviews"
        HStack {
            Button {
                guard let url = MeetingChoose.file(prompt, folder: true) else { return }
                review.changeFolder(url)
            } label: {
                Label(folder?.lastPathComponent ?? title, systemImage: "folder").lineLimit(1)
            }.buttonStyle(.borderless)
            Spacer()
            if folder != nil {
                Button("Unlink") {
                    review.changeFolder(nil)
                }.buttonStyle(.borderless).foregroundStyle(Theme.error)
            }
        }.disabled(review.reading)
        if let error = projects.error { Text(error).meetingHint(Theme.error) }
        else if !isWork {
            if folder != nil && !group.name.isEmpty && !review.reading && !review.companies.contains(where: group.includes(round:)) {
                Text("Files here apply to all interviews. No subfolder matches this company.").meetingHint()
            } else {
                Text("Files here apply to all interviews. Name each subfolder for its company.").meetingHint()
            }
        } else if folder != nil {
            Text("This project reuses top-level text, Markdown and PDF files. Subfolders are excluded.").meetingHint()
        }
    }
}

private struct MeetingReviewItem: View {
    let row: MeetingSourceReview.Row
    @Binding var included: Bool
    @State private var preview = false

    var body: some View {
        HStack {
            Toggle(row.label, isOn: $included).labelsHidden().toggleStyle(.checkbox)
            Button { preview = true } label: {
                HStack {
                    Text(verbatim: row.label).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Text(row.source.kind.rawValue.capitalized).font(.caption).foregroundStyle(.secondary)
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(Theme.info)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).help("Review the text that will be shared")
                .popover(isPresented: $preview) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(verbatim: row.label).font(.headline).lineLimit(2)
                        ScrollView { Text(verbatim: row.source.text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                    }.frame(width: 375, height: 245).padding()
                }
        }.frame(height: 28)
    }
}

private struct MeetingGroupSearch: View {
    @Environment(MeetingModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    let group: MeetingContext
    let choose: (MeetingContext) -> Void

    private var proposal: MeetingContext { MeetingContext(group.kind, query) }
    private var groups: [MeetingContext] {
        model.reviewGroups.filter { $0.kind == group.kind && (proposal.name.isEmpty || $0.name.localizedCaseInsensitiveContains(proposal.name)) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            TextField(group.kind == .work ? "Find or create a project" : "Find or create a company", text: $query)
                .textFieldStyle(.roundedBorder)
            if !proposal.name.isEmpty, !groups.contains(where: proposal.includes(round:)) {
                Button {
                    if model.library.groups.create(proposal) { pick(proposal) }
                } label: {
                    Label("Create “\(proposal.name)”", systemImage: "plus").lineLimit(1)
                }.buttonStyle(.borderless).disabled(proposal.name.count > 80)
            }
            if let error = model.library.groups.error { Text(error).meetingHint(Theme.error) }
            ScrollView {
                LazyVStack(spacing: 4) {
                    if group.kind == .interview, query.isEmpty { row(.interview) }
                    ForEach(groups, id: \.self) { row($0) }
                }
            }.frame(maxHeight: 200)
        }.frame(width: 288).padding(14)
    }

    private func pick(_ item: MeetingContext) { choose(item); dismiss() }

    private func row(_ item: MeetingContext) -> some View {
        Button { pick(item) } label: {
            HStack {
                Text(item.reviewName).lineLimit(1)
                Spacer()
                if item == group { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.info) }
            }
            .padding(8).background(item == group ? Theme.info.opacity(0.2) : Theme.inset.opacity(0.55), in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

struct MeetingAssistantStatus: View {
    @Environment(MeetingModel.self) private var model

    var body: some View {
        Group {
            if model.assistantIssue != nil { Text("Unavailable").foregroundStyle(Theme.error) }
            else if model.login != nil { Text("Connecting…").foregroundStyle(Theme.caution) }
            else if !model.serviceAvailable { Text(model.practice ? "Practice audio" : "Not connected").foregroundStyle(Theme.caution) }
            else if model.assistantOn {
                switch model.coach.live?.status {
                case .preparing, nil: Text("Preparing…").foregroundStyle(Theme.caution)
                case .ready: Text("ChatGPT ready").foregroundStyle(Theme.success)
                case .paused: Text("Paused").foregroundStyle(Theme.caution)
                case .failed, .closed: Text("Unavailable").foregroundStyle(Theme.error)
                }
            }
        }.font(.caption2).lineLimit(1)
    }
}
