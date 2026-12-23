import SwiftUI
import UniformTypeIdentifiers

struct MeetingReferencesView: View {
    @Environment(MeetingModel.self) private var model
    @State private var search = ""
    @State private var removal: MeetingReference?
    @State private var targeted = false
    private var store: MeetingReferences { model.references }
    private var reviewing: Bool { !store.pending.isEmpty }

    var body: some View {
        let references = reviewing ? store.pending : store.items
        let results = references.filter { item in
            search.isEmpty || [item.title, item.question, item.text, item.source, item.company ?? "All interviews"].contains { $0.localizedCaseInsensitiveContains(search) }
        }
        let selection = results.first { $0.id == store.selected } ?? results.first
        HStack(alignment: .top, spacing: 14) {
            MeetingPanel {
                header
                if let message = store.message { Text(message).meetingHint() }
                if let error = store.error { Text(error).meetingHint(Theme.error) }
                if references.isEmpty {
                    VStack(spacing: 10) {
                        Spacer()
                        Image(systemName: "text.viewfinder").font(.largeTitle).foregroundStyle(Theme.info)
                        Text("Drop screenshots or practice notes here").font(.headline)
                        Text("Review the text before saving. Toolbox reads screenshots on this Mac.").meetingHint()
                        Spacer()
                    }.multilineTextAlignment(.center).frame(maxWidth: .infinity)
                } else {
                    TextField("Search practice", text: $search).textFieldStyle(.roundedBorder)
                    ScrollView {
                        LazyVStack(spacing: 7) {
                            ForEach(results) { item in
                                Button {
                                    store.selected = item.id
                                } label: {
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(verbatim: item.title).font(.headline).lineLimit(1)
                                        if let company = item.company { Text(verbatim: company).font(.caption).foregroundStyle(Theme.info) }
                                        Text(verbatim: item.question.isEmpty ? "Browse only" : item.question)
                                            .lineLimit(2).foregroundStyle(.secondary)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(10)
                                    .background(selection?.id == item.id ? Theme.info.opacity(0.16) : Theme.inset.opacity(0.55),
                                                in: RoundedRectangle(cornerRadius: 10))
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                    HStack {
                        Text(meetingCount(results.count, "reference")).foregroundStyle(.secondary)
                        Spacer()
                        if store.pending.count > 1 && search.isEmpty {
                            Button("Add all on this Mac") { store.addAll() }.buttonStyle(.borderedProminent)
                        }
                    }
                }
            }
            .frame(minWidth: 320, idealWidth: 365, maxWidth: 425)
            .overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(Theme.info.opacity(targeted ? 1 : 0), lineWidth: 2))
            .fileDrop(isTargeted: $targeted) { urls in open(urls) }
            MeetingPanel {
                if let selection { details(selection).disabled(store.busy) }
                else {
                    MeetingLabel("Local practice", "lock")
                    Text("Practice answers stay separate from reviewed facts. You choose whether to share matching excerpts with ChatGPT.").meetingHint()
                    Divider()
                    if !search.isEmpty {
                        Text("No matching reference").foregroundStyle(.secondary)
                    } else {
                        Label("Import a practice file, text or screenshots.", systemImage: "square.and.arrow.down")
                        Label("Add a question to match during a meeting.", systemImage: "questionmark.bubble")
                        Label("Matching answers appear in every Assistant mode.", systemImage: "desktopcomputer")
                    }
                    Spacer()
                }
            }
        }
        .onChange(of: reviewing) { _, _ in search = "" }
        .alert("Remove this practice reference?", isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } })) {
            Button("Remove", role: .destructive) { if let removal { store.remove(removal) } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("The original source file stays on your Mac.") }
    }

    private var header: some View {
        HStack {
            MeetingLabel(reviewing ? "Review import" : "References", "book.closed")
            Spacer()
            if store.busy { ProgressView().controlSize(.small) }
            if reviewing {
                Button("Cancel") { store.dismissPreview() }
            } else {
                Button("Add") {
                    edit(MeetingReference(title: "", text: "", source: "Practice notes"))
                }
                Button("Import…") {
                    open(MeetingChoose.files("Choose screenshots, text or a practice pack", types: [.png, .jpeg, .heic, .json, .plainText, .text]))
                }
            }
        }.disabled(store.busy || !store.loaded)
    }

    @ViewBuilder private func details(_ item: MeetingReference) -> some View {
        HStack {
            MeetingLabel(item.title, "book.closed")
            Spacer()
            Button(reviewing ? "Edit and add…" : "Edit") { edit(item) }
            if reviewing {
                Button("Skip") { store.skip(item) }
            } else {
                Button { removal = item } label: { Image(systemName: "trash") }.help("Remove this practice reference")
            }
        }
        Text("Check practice wording against your experience. ChatGPT can adapt matching excerpts when you approve sharing.").meetingHint()
        Divider()
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if item.question.isEmpty {
                    Text("Add a question to match this excerpt during a meeting.").meetingHint()
                } else {
                    Text(verbatim: item.question).font(.headline).textSelection(.enabled)
                }
                Text(verbatim: item.text).font(.system(size: 14)).lineSpacing(3).textSelection(.enabled)
                Text(verbatim: item.source).meetingHint()
                if !item.alternatives.isEmpty {
                    DisclosureGroup("Other ways to ask") {
                        ForEach(Array(item.alternatives.enumerated()), id: \.offset) { _, prompt in
                            Text(verbatim: prompt).frame(maxWidth: .infinity, alignment: .leading).meetingHint()
                        }
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.id(item.id)
        HStack {
            Label(item.coding ? "Coding" : "HR", systemImage: "book.closed").meetingHint()
            Text(verbatim: item.company ?? "All interviews").lineLimit(1).foregroundStyle(Theme.info).font(.callout)
            Spacer()
            if reviewing {
                if store.pending.count == 1 {
                    Button("Add on this Mac") { store.save(item) }.buttonStyle(.borderedProminent)
                } else {
                    Button("Add this reference") { store.save(item) }
                }
            }
        }
    }

    private func open(_ urls: [URL]) {
        guard !urls.isEmpty, !reviewing else { return }
        search = ""
        Task { await store.preview(urls) }
    }

    private func edit(_ item: MeetingReference) {
        store.edit = item
        model.sheet = .reference
    }
}

struct MeetingReferenceEditor: View {
    @Environment(MeetingModel.self) private var model
    @State var item: MeetingReference

    var body: some View {
        Group {
            MeetingLabel("Interview practice", "lock")
            HStack {
                TextField("Title", text: $item.title)
                ToolboxTabs(title: "Pack", selection: $item.coding, choices: [false, true]) {
                    Text($0 ? "Coding" : "HR")
                }.frame(width: 148)
            }
            MeetingCompanyField(company: $item.company)
            TextField("Question to match (optional)", text: $item.question)
            if !item.alternatives.isEmpty {
                Text("Changing the question clears its other phrasings.").meetingHint()
            }
            TextEditor(text: $item.text).font(.body).frame(height: 126).meetingInset().accessibilityLabel("Practice excerpt")
            TextField("Source", text: $item.source)
            Text("Leave the company blank to use this example for any interview. Review the wording before sharing.").meetingHint()
            if let error = model.references.error { Text(error).meetingHint(Theme.error) }
            HStack {
                Text("\(item.text.count) / 8,000").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Save on this Mac") {
                    model.references.save(item)
                    if model.references.edit == nil { model.sheet = nil }
                }.buttonStyle(.borderedProminent)
            }
        }
    }
}

struct MeetingPracticeExcerpt: View {
    let item: MeetingReference
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Saved practice · " + (item.company ?? "All interviews"), systemImage: "book.closed").font(.caption.weight(.semibold)).foregroundStyle(Theme.info)
            Text(verbatim: item.text).font(.system(size: 14)).lineSpacing(2).lineLimit(expanded ? nil : 4)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            Button {
                expanded.toggle()
            } label: {
                HStack {
                    Text(verbatim: item.title).lineLimit(1)
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                }
            }.buttonStyle(.borderless).help("Show or hide the full excerpt and source")
            if expanded {
                Text(verbatim: item.source).meetingHint()
                Text("Check this wording against your experience before using it.").meetingHint()
            }
        }.frame(maxWidth: .infinity, alignment: .leading).meetingInset()
    }
}
