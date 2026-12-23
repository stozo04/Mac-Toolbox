import SwiftUI

struct MeetingSourcesView: View {
    @Environment(MeetingModel.self) private var model
    @State private var practice = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                ToolboxTabs(title: "Source type", selection: $practice, choices: [false, true]) {
                    Text($0 ? "Interview practice" : "Personal facts")
                }.frame(maxWidth: 310)
                Spacer()
                if practice {
                    Label("Saved on this Mac", systemImage: "lock").foregroundStyle(.secondary)
                }
            }
            if practice { MeetingReferencesView() } else { MeetingFactsView() }
        }.onAppear {
            if !model.references.pending.isEmpty { practice = true }
        }
    }
}

private struct MeetingFactsView: View {
    @Environment(MeetingModel.self) private var model
    @State private var remove: MeetingFact?

    var body: some View {
        @Bindable var sources = model.sources
        HStack(alignment: .top, spacing: 14) {
            MeetingPanel {
                HStack {
                    MeetingLabel("Reviewed facts", "checkmark.seal")
                    Spacer()
                    Text("\(sources.facts.count)").foregroundStyle(.secondary)
                    Button("Add fact") {
                        sources.edit = MeetingFact(topic: "", fact: "", origin: "Personal notes")
                        model.sheet = .fact
                    }.disabled(sources.busy)
                }
                Text("Choose individual facts for practice questions. For a live meeting, you can approve matching sources together.").meetingHint()
                Divider()
                if sources.facts.isEmpty {
                    VStack(spacing: 10) {
                        Spacer()
                        Image(systemName: "books.vertical").font(.largeTitle).foregroundStyle(Theme.info)
                        Text("Start with one detail you trust").font(.headline)
                        Text("Add an example from your own experience and a question it can answer. It stays local until you share it.")
                            .multilineTextAlignment(.center).meetingHint().frame(maxWidth: 315)
                        Spacer()
                    }.frame(maxWidth: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 10) {
                            ForEach(sources.facts) { fact in
                                VStack(alignment: .leading, spacing: 8) {
                                    HStack {
                                        Text(fact.topic).font(.headline)
                                        Spacer()
                                        Button("Edit") { sources.edit = fact; model.sheet = .fact }
                                        Button { remove = fact } label: { Image(systemName: "trash") }.help("Remove this fact")
                                    }
                                    if !fact.question.isEmpty { Text(fact.question).fontWeight(.medium) }
                                    Text(fact.fact).textSelection(.enabled)
                                    Text(verbatim: fact.company ?? "All interviews").font(.caption).foregroundStyle(Theme.info)
                                    Text(fact.origin + " · " + fact.date.formatted(date: .abbreviated, time: .omitted)).meetingHint()
                                    Toggle("Share this fact for practice questions", isOn: Binding(get: { model.coach.shared.contains(fact.id) }, set: { enabled in
                                        if enabled { model.coach.shared.insert(fact.id) } else { model.coach.shared.remove(fact.id) }
                                    })).toggleStyle(ToolboxSwitchStyle()).disabled(model.running || !model.plan.ready || model.plan.welcome)
                                }.meetingInset()
                            }
                        }
                    }
                }
            }
            MeetingPanel {
                HStack {
                    MeetingLabel("ChatGPT history", "bubble.left.and.text.bubble.right")
                    Spacer()
                    if sources.busy { ProgressView().controlSize(.small) }
                    Button("Review file…") {
                        if let url = MeetingChoose.file("Select conversations.json, a profile or text", types: [.json, .plainText, .text]) {
                            Task { await sources.preview(url) }
                        }
                    }.disabled(sources.busy)
                }
                Text("Sign-in gives access to your ChatGPT plan. To use past conversations, select an unzipped conversations.json file and review your own messages here.").meetingHint()
                if let message = sources.error { Text(message).foregroundStyle(Theme.error) }
                if sources.candidates.isEmpty {
                    VStack(alignment: .leading, spacing: 9) {
                        Label("Only the details you approve are saved.", systemImage: "checkmark.circle")
                        Label("Your full export stays on this Mac.", systemImage: "lock")
                        Label("You can also review a profile JSON or a plain text file.", systemImage: "doc")
                    }.frame(maxWidth: .infinity, alignment: .leading).meetingInset()
                    Spacer()
                    if !model.plan.ready {
                        Button("Open ChatGPT settings") { model.tab = .settings }
                    } else {
                        Text("Using ChatGPT plan · " + meetingCount(model.coach.shared.count, "shared fact")).font(.callout)
                    }
                } else {
                    TextField("Search this preview", text: $sources.search).textFieldStyle(.roundedBorder)
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 9) {
                            ForEach(sources.candidates.filter { sources.search.isEmpty || ($0.topic + " " + $0.fact).localizedCaseInsensitiveContains(sources.search) }) { item in
                                Button {
                                    sources.edit = item
                                    model.sheet = .fact
                                } label: {
                                    VStack(alignment: .leading, spacing: 7) {
                                        Text(item.topic).fontWeight(.semibold).lineLimit(1)
                                        Text(item.fact).lineLimit(3).foregroundStyle(.secondary)
                                        Text("Review…").foregroundStyle(Theme.info)
                                    }.frame(maxWidth: .infinity, alignment: .leading).meetingInset()
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                    HStack {
                        Text("Up to 500 entries · 8,000 characters each").meetingHint()
                        Spacer()
                        Button("Close preview") { sources.dismiss() }
                    }
                }
            }
        }
        .alert("Remove this fact from Meeting?", isPresented: Binding(get: { remove != nil }, set: { if !$0 { remove = nil } })) {
            Button("Remove", role: .destructive) { if let remove { sources.remove(remove) } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("The original source remains unchanged. Pending answers will be cancelled.") }
    }
}
