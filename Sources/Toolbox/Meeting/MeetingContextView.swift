import SwiftUI

struct MeetingContextButton: View {
    @Environment(MeetingModel.self) private var model
    var saved: MeetingRecord?
    @State private var showing = false

    private var selection: MeetingContext {
        if let saved { return model.library.context(for: saved) }
        return model.coach.context
    }

    var body: some View {
        let label = saved != nil && selection.kind == .general ? "Assign group" : selection.label
        Button {
            showing = true
        } label: {
            HStack(spacing: 5) {
                Image(systemName: selection.kind == .work ? "briefcase" : "folder")
                Text(verbatim: label).lineLimit(1).truncationMode(.middle)
                Image(systemName: "chevron.up.chevron.down").font(.caption2)
            }
            .foregroundStyle(Theme.info).font(.callout.weight(.medium))
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(saved == nil ? "Assistant sources" : "Meeting group")
        .accessibilityValue(label)
        .help(saved == nil ? "Choose the company or work project for this meeting" : "Choose where this meeting can be used as a source")
        .disabled(model.running || (saved != nil && (!model.library.groups.loaded || !model.library.saved || model.library.blocked)))
        .popover(isPresented: $showing) {
            MeetingContextPicker(group: selection, record: saved).environment(model)
        }
    }
}

struct MeetingContextPicker: View {
    @Environment(MeetingModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var kind: MeetingContext.Kind
    @State private var name: String
    @State private var creating = false
    @State private var issue: String?
    @FocusState private var typing: Bool
    let record: MeetingRecord?

    init(group: MeetingContext, record: MeetingRecord?) {
        _kind = State(initialValue: group.kind)
        _name = State(initialValue: group.name)
        self.record = record
    }

    private var proposed: MeetingContext { .init(kind, name) }
    private var matching: [MeetingContext] { model.groups.filter { $0.kind == kind } }

    private var existing: MeetingContext? { matching.first(where: proposed.includes(round:)) }
    private var isNew: Bool { !proposed.name.isEmpty && existing == nil }

    private var actionTitle: String {
        if isNew || (creating && proposed.name.isEmpty) { return record == nil ? "Create & use" : "Create & assign" }
        return record == nil ? "Use sources" : "Save group"
    }

    private var canApply: Bool {
        guard !model.running, proposed.name.count <= 80, !creating || !proposed.name.isEmpty else { return false }
        return !proposed.name.isEmpty || kind == .general || (kind == .interview && record == nil)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                MeetingLabel(record == nil ? "Assistant sources" : "Meeting group", "folder")
                Spacer()
                Button {
                    if kind == .general { kind = .interview }
                    name = ""
                    creating = true
                    issue = nil
                    typing = true
                } label: {
                    Label("New group", systemImage: "plus")
                }.buttonStyle(.borderless).foregroundStyle(Theme.info)
            }
            ToolboxTabs(title: "Meeting type", selection: $kind, choices: MeetingContext.Kind.allCases) { item in
                Text(item == .general ? (record == nil ? "Personal" : "Ungrouped") : item.rawValue)
            }
            .onChange(of: kind) { _, _ in
                name = ""
                issue = nil
                if kind == .general { creating = false }
                typing = creating
            }
            if kind != .general {
                TextField(kind == .interview ? "Company name" : "Project or team", text: $name)
                    .textFieldStyle(.roundedBorder).focused($typing).onSubmit(apply)
                    .onChange(of: name) { _, _ in issue = nil }
                    .onAppear { if creating { typing = true } }
                if !matching.isEmpty {
                    ScrollView(.vertical) {
                        LazyVStack(alignment: .leading, spacing: 3) {
                            ForEach(matching, id: \.self) { item in
                                Button {
                                    creating = false
                                    name = item.name
                                } label: {
                                    HStack {
                                        Text(verbatim: item.name).lineLimit(1)
                                        Spacer()
                                        Text(meetingCount(model.library.rounds(in: item).count, "meeting")).font(.caption)
                                    }
                                    .padding(.horizontal, 10).frame(height: 28)
                                    .tabSelection(proposed.includes(round: item), in: RoundedRectangle(cornerRadius: 7))
                                }.buttonStyle(.plain)
                            }
                        }
                    }.frame(height: min(118, CGFloat(matching.count) * 31))
                }
            }
            if let issue {
                Text(issue).meetingHint(Theme.error)
            } else {
                Text(explanation).meetingHint().fixedSize(horizontal: false, vertical: true)
            }
            if proposed.name.count > 80 { Text("Use up to 80 characters.").meetingHint(Theme.error) }
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(actionTitle, action: apply)
                    .buttonStyle(.borderedProminent).disabled(!canApply)
            }
        }.frame(width: 342).padding(17)
    }

    private var explanation: String {
        if creating && proposed.name.isEmpty {
            return kind == .interview ? "Enter a company name for the new interview group." : "Enter a project or team name for the new work group."
        }
        if let record {
            if proposed.name.isEmpty && kind != .general { return "Choose a company or project to group this meeting." }
            return kind == .general ? "Exclude “\(record.title)” from future answers." :
                "Only meetings in “\(proposed.label)” can use this transcript and its notes. Assigning a group keeps the file on this Mac."
        }
        switch kind {
        case .general: return "Use the current question without personal sources or past meetings."
        case .interview:
            return proposed.name.isEmpty ? "Use shared interview prep only. Choose a company to include its practice answers and previous rounds." :
                "Use shared interview prep, this company’s answers and all its saved rounds. Other companies stay out."
        case .work: return "Use previous transcripts and notes in this work group. Interview materials stay out."
        }
    }

    private func apply() {
        guard canApply else { return }
        let group = existing ?? proposed
        let library = model.library
        let target = record.flatMap { library.snapshot(for: $0) }
        guard record == nil || target != nil else {
            issue = "This meeting changed. Reopen History and try again."
            return
        }
        guard !isNew || library.groups.create(group) else {
            issue = library.groups.error ?? "Couldn’t create this group. Try again."
            return
        }
        if let target {
            guard library.assign(group, to: target) else {
                issue = library.groups.error ?? "Couldn’t save the group. Reopen History and try again."
                return
            }
            library.update = MeetingUpdate(.success, "Meeting group updated.")
        } else { model.selectContext(group) }
        dismiss()
    }
}

struct MeetingCompanyField: View {
    @Binding var company: String?

    var body: some View {
        TextField("Company (leave blank for all interviews)", text: Binding(get: { company ?? "" }, set: { company = $0 }))
            .accessibilityLabel("Interview company")
    }
}

struct MeetingSourceSummary: View {
    @Environment(MeetingModel.self) private var model
    let context: MeetingContext

    var body: some View {
        let rounds = model.library.rounds(in: context)
        VStack(alignment: .leading, spacing: 6) {
            Label(context.label, systemImage: context.kind == .work ? "briefcase" : "book.closed").font(.headline)
            if context.kind == .interview {
                let practice = model.activePractice.filter(\.canMatch)
                let shared = practice.filter { MeetingContext.clean($0.company).isEmpty }.count
                let answers = meetingCount(shared, "shared answer")
                let specific = context.name.isEmpty ? "" : " · " + meetingCount(practice.count - shared, "company answer")
                let facts = meetingCount(model.activeFacts.count, "fact")
                Text(answers + specific + " · " + facts + " · " + meetingCount(rounds.count, "previous meeting"))
                    .meetingHint().fixedSize(horizontal: false, vertical: true)
            } else {
                Text(meetingCount(rounds.count, "previous meeting") + " · No interview material").meetingHint()
            }
            if !rounds.isEmpty {
                DisclosureGroup("Included meetings") {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 5) {
                            ForEach(rounds) { item in
                                Text(verbatim: "\(String(item.startedAt.prefix(10))) · \(item.title)").lineLimit(1)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.frame(maxHeight: 86)
                }.font(.callout)
            }
        }
    }
}
