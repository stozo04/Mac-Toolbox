import Foundation

/// The name is scoped by kind. A project and an employer with the same name never share sources.
struct MeetingContext: Codable, Hashable, Sendable {
    enum Kind: String, CaseIterable, Identifiable, Codable, Sendable {
        case interview = "Interview", work = "Work", general = "No sources"
        var id: Self { self }
    }

    let kind: Kind
    let name: String

    init(_ kind: Kind, _ name: String = "") {
        self.kind = kind
        self.name = kind == .general ? "" : Self.clean(name)
    }

    static func clean(_ name: String?) -> String {
        (name ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    static let general = Self(.general)
    static let interview = Self(.interview)
    static let work = Self(.work)

    var scopeKey: Self { Self(kind, name.folding(options: .caseInsensitive, locale: nil)) }

    var reviewName: String {
        if name.isEmpty { return kind == .interview ? "Shared" : "Choose project" }
        if kind == .interview, name.caseInsensitiveCompare("Shared") == .orderedSame { return name + " (company)" }
        return name
    }

    var label: String {
        if !name.isEmpty { return kind.rawValue + " · " + reviewName }
        return kind == .interview ? "Interview · Shared" : (kind == .general ? "Personal" : kind.rawValue)
    }

    func includes(company: String?) -> Bool {
        let company = Self.clean(company)
        return kind == .interview && (company.isEmpty || company.caseInsensitiveCompare(name) == .orderedSame)
    }

    func includes(round: Self) -> Bool {
        !name.isEmpty && kind != .general && kind == round.kind && name.caseInsensitiveCompare(round.name) == .orderedSame
    }

    /// Only suggest a known, unambiguous name. The user sees the exact scope before any sharing.
    static func suggestion(_ title: String, groups: [Self]) -> Self {
        let words = " " + MeetingTopic.normalized(title) + " "
        let matching = groups.filter { !$0.name.isEmpty && words.contains(" " + MeetingTopic.normalized($0.name) + " ") }
        func contains(_ terms: [String]) -> Bool { terms.contains { words.contains(" " + $0 + " ") } }
        // Keep personal appointments and ambiguous names out of both libraries.
        if contains(["personal", "dentist", "doctor", "birthday", "family", "dinner", "appointment", "therapy", "vacation"]) { return .general }
        let job = contains(["interview", "interviews", "recruiter", "screening", "behavioral", "hr screen", "phone screen", "hiring manager", "coding round"])
        let work = contains(["work", "project", "standup", "stand up", "sprint", "retro", "retrospective", "roadmap", "deployment", "team sync",
                             "design review", "release planning", "weekly sync", "status update", "backlog", "project review"])
        if matching.count == 1, let group = matching.first {
            if job && group.kind == .work { return .interview }
            if !job && work && group.kind == .interview { return .work }
            return group
        }
        if job { return .interview }
        if work { return .work }
        return .general
    }
}

/// Membership belongs to this Mac and an exact saved version. Imported recordings cannot assign
/// themselves to a project. Replacing a file outside Toolbox drops its membership automatically.
@MainActor @Observable
final class MeetingGroups {
    private let files: MeetingFiles
    private let performance: MeetingPerformance
    private static let filename = "meeting-groups.json"
    private static let namesFile = "meeting-group-names.json"
    private var entries = [String: MeetingContext]()
    private(set) var created = [MeetingContext]()
    private var namesLoaded = false
    private(set) var loaded = false
    private(set) var error: String?
    private(set) var revision = 0

    init(_ files: MeetingFiles, performance: MeetingPerformance) {
        self.files = files
        self.performance = performance
    }

    func load() {
        do {
            created = try files.read(Self.namesFile, fallback: [MeetingContext]())
            namesLoaded = true
        } catch {
            self.error = "Couldn’t read custom groups. Existing meeting assignments are unchanged."
            performance.metrics.event("Couldn’t read custom group names", stage: .saving, level: .error, error: error)
        }
        do {
            entries = try files.read(Self.filename, fallback: [String: MeetingContext]())
            loaded = true
        } catch {
            self.error = "Couldn’t read meeting groups. Previous meetings are excluded."
            performance.metrics.event("Couldn’t open meeting groups", stage: .saving, level: .error, error: error)
        }
    }

    /// Save an explicitly created group even when no meeting has been assigned to it yet.
    func create(_ group: MeetingContext) -> Bool {
        guard loaded, namesLoaded, group.kind != .general, (1...80).contains(group.name.count) else { return false }
        if created.contains(where: group.includes(round:)) { return true }
        do {
            let updated = created + [group]
            try files.store(updated, in: Self.namesFile)
            created = updated
            revision += 1
            error = nil
            performance.metrics.event("Created a meeting group", ["total": created.count], stage: .saving)
            return true
        } catch {
            self.error = "Couldn’t save this group. Check available space and try again."
            performance.metrics.event("Couldn’t create a meeting group", stage: .saving, level: .error, error: error)
            return false
        }
    }

    func context(_ version: MeetingVersion?) -> MeetingContext {
        guard let version else { return .general }
        return entries[version.digest.base64EncodedString()] ?? .general
    }

    func assign(_ group: MeetingContext, to version: MeetingVersion, replacing old: MeetingVersion? = nil) {
        guard loaded, group.name.count <= 80 else { return }
        var changed = entries
        if let old { changed[old.digest.base64EncodedString()] = nil }
        changed[version.digest.base64EncodedString()] = group.name.isEmpty || group.kind == .general ? nil : group
        guard changed != entries else { return }
        do {
            try files.store(changed, in: Self.filename)
            entries = changed
            revision += 1
            error = nil
            performance.metrics.event("Saved meeting group assignment", ["assigned": group.kind == .general ? 0 : 1], stage: .saving)
        } catch {
            self.error = "Couldn’t save the meeting group. Check the selection before sharing."
            performance.metrics.event("Couldn’t save a meeting group", stage: .saving, level: .error, error: error)
        }
    }
}

extension MeetingModel {
    var groups: [MeetingContext] { groups(including: []) }

    // A folder discovered during review must never assign a meeting,
    // influence calendar suggestions or extend the scope of work history.
    var reviewGroups: [MeetingContext] { groups(including: review.companies) }

    private func groups(including folders: [MeetingContext]) -> [MeetingContext] {
        let companies = (references.items.compactMap(\.company) + sources.facts.compactMap(\.company)).map { MeetingContext(.interview, $0) }
        let all = library.groups.created + companies + library.history.map { library.context(for: $0) } + [coach.context] + folders
        var distinct = Set<MeetingContext>()
        return all.filter { group in
            !group.name.isEmpty && distinct.insert(group.scopeKey).inserted
        }.sorted { $0.label.localizedStandardCompare($1.label) == .orderedAscending }
    }

    var groupLocked: Bool { running && !library.currentContext.name.isEmpty }
    var activeFacts: [MeetingFact] { sources.facts.filter { coach.context.includes(company: $0.company) } }
    var activePractice: [MeetingReference] { references.items.filter { coach.includes($0) } }
    var cards: [MeetingCard] { coach.context.kind == .interview ? MeetingCard.prepared(for: coach.prep, facts: activeFacts) : [] }

    func prepareMaterials(sharing: Bool) {
        let rounds = library.rounds(in: coach.context)
        let share = sharing && coach.mode.onlineEnabled && coach.context.kind != .general
        coach.use(MeetingMaterials(context: coach.context, revision: references.revision, facts: activeFacts, hasRounds: !rounds.isEmpty,
                                  rounds: library.checkedRoundIndex(in: coach.context), share: share))
        performance.metrics.event("Prepared Assistant sources", ["rounds": rounds.count, "practice": activePractice.count,
            "facts": activeFacts.count, "sharing": share ? 1 : 0], stage: .matching)
    }

    func selectContext(_ context: MeetingContext) {
        guard !running, !finished, context != coach.context else { return }
        coach.context = context
        _ = library.roundIndex(in: context)
        if context.kind == .interview && coach.prep == .none { coach.prep = .both }
    }
}
