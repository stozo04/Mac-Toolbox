import CryptoKit
import Foundation

/// Practice wording may be an AI suggestion. Keep it separate from approved facts, including in a shared request.
struct MeetingReference: Identifiable, Codable, Equatable, Sendable {
    var id = UUID()
    var title: String
    var question = ""
    var alternatives = [String]()
    var text: String
    var source: String
    var coding = false
    var company: String?

    var canMatch: Bool { !MeetingReferenceIndex.key(question).isEmpty }

    func belongs(to prep: MeetingPrep) -> Bool { coding ? prep.includesCode : prep.includesHR }

    func checked() throws -> Self {
        var item = self
        item.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        item.question = question.trimmingCharacters(in: .whitespacesAndNewlines)
        item.text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        item.source = source.trimmingCharacters(in: .whitespacesAndNewlines)
        let group = MeetingContext.clean(company)
        guard group.count <= 80 else { throw MeetingFailure("Use up to 80 characters for the company.") }
        item.company = group.isEmpty ? nil : group
        guard (1...120).contains(item.title.count), (1...8_000).contains(item.text.count), (1...250).contains(item.source.count),
              item.question.count <= 512, alternatives.count <= 12, alternatives.allSatisfy({ $0.count <= 512 }) else {
            throw MeetingFailure("Add a title, source and excerpt. Use up to 120 characters for the title, 512 for the question and 8,000 for the excerpt.")
        }
        return item
    }
}

struct MeetingReferencePack: Codable, Equatable, Sendable {
    static let version = "toolbox.interview-practice.v1"
    var format = Self.version
    var items: [MeetingReference]

    func validated() throws -> [MeetingReference] {
        guard format == Self.version, items.count <= 200, Set(items.map(\.id)).count == items.count else {
            throw MeetingFailure("Choose a Toolbox practice file with up to 200 distinct references.")
        }
        return try items.map { try $0.checked() }
    }
}

/// Compare questions only. A term buried in a rehearsed answer is never a reason to show that answer.
struct MeetingReferenceIndex: Sendable {
    private var phrases = [String: Set<UUID>]()
    private var phrasings = [MeetingLookup]()
    private var topics = [MeetingPracticeTopics]()

    init(_ items: [MeetingReference] = []) {
        for item in items where item.canMatch {
            topics.append(MeetingPracticeTopics(item))
            for phrase in [item.question] + item.alternatives {
                let key = Self.key(phrase)
                if !key.isEmpty { phrases[key, default: []].insert(item.id) }
                if !item.coding, let entry = MeetingLookup(key, id: item.id) { phrasings.append(entry) }
            }
        }
    }

    func related(_ question: String, items: [MeetingReference], prep: MeetingPrep, context: MeetingContext) -> [MeetingReference] {
        let eligible = items.filter { $0.belongs(to: prep) && context.includes(company: $0.company) }
        let ids = MeetingPracticeTopics.related(to: question, among: topics, allowed: Set(eligible.map(\.id)))
        return ids.compactMap { id in eligible.first { $0.id == id } }
    }

    // Whole tokens only. A framework's spoken spelling must not rewrite a domain, version or identifier.
    private static let spokenTerms: [Substring: Substring] = [
        ".net": "dot net", "dotnet": "dot net", "front-end": "front end", "frontend": "front end",
        "back-end": "back end", "backend": "back end"
    ]

    // Only strip common spoken introductions. Preserve order, negation, numbers and code symbols.
    static func key(_ value: String, name: String = "") -> String {
        let punctuation = CharacterSet(charactersIn: ".?!…“”\"").union(.whitespacesAndNewlines)
        let lower = value.lowercased().trimmingCharacters(in: punctuation)
            .replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: ". ", with: " ")
            .replacingOccurrences(of: "c++", with: "c plus plus")
            .replacingOccurrences(of: "c#", with: "c sharp")
        var words = lower.split { $0.isWhitespace || ",;:?!…“”\"".contains($0) }.map { spokenTerms[$0] ?? $0 }[...]
        if let first = words.first, ["um", "uh", "okay", "so", "hey"].contains(first) { words = words.dropFirst() }
        if let firstName = name.lowercased().split(separator: " ").first, words.first == firstName { words = words.dropFirst() }
        if words.first == "please" { words = words.dropFirst() }
        if let first = words.first, ["can", "could", "would"].contains(first), words.dropFirst().first == "you" {
            words = words.dropFirst(2)
            if words.first == "please" { words = words.dropFirst() }
            if words.starts(with: ["explain", "how"]) { words = words.dropFirst() }
        }
        if words.starts(with: ["how", "do", "you"]) { return "how " + words.dropFirst(2).joined(separator: " ") }
        return words.joined(separator: " ")
    }

    private static let openings = [
        "tell me about yourself", "tell us about yourself", "tell me a bit about yourself", "tell us a bit about yourself",
        "tell me a little about yourself", "tell us a little about yourself", "tell me a little bit about yourself",
        "tell us a little bit about yourself", "introduce yourself",
        "walk me through your background", "walk me through your resume", "tell me about your background"
    ]

    static func isIntroduction(_ prompt: String) -> Bool {
        openings.contains(prompt) || introduction(in: prompt) != nil
    }

    /// Speech recognition often returns both questions without punctuation. Only use a complete
    /// introduction as a standalone match. Keep the full prompt for the rewrite.
    static func introduction(in key: String) -> (opening: String, followUp: String)? {
        let text = MeetingTopic.normalized(key)
        guard let opening = openings.first(where: { text.hasPrefix($0 + " ") }) else { return nil }
        var tail = text.dropFirst(opening.count).split(separator: " ")[...]
        if tail.first == "and" { tail = tail.dropFirst() }
        if tail.first == "then" || tail.first == "also" { tail = tail.dropFirst() }
        guard let first = tail.first, ["what", "why", "how", "where", "which"].contains(first), tail.count >= 3,
              Set(tail).isDisjoint(with: ["instead", "ignore", "skip", "except", "never"]) else { return nil }
        return (opening, tail.joined(separator: " "))
    }

    /// A short preface can precede a complete question. Reject reported, withdrawn and
    /// redirected speech. The caller still checks the track, speaker, consent and invitees.
    static func afterIntroduction(_ question: String, name: String = "", strict: Bool = false) -> String? {
        splitIntroduction(question, name: name, strict: strict)?.request
    }

    static func splitIntroduction(_ question: String, name: String, strict: Bool = false, previousRequest: String? = nil) -> (lead: String, request: String)? {
        let words = question.split(whereSeparator: \.isWhitespace)
        let blocked: Set<Substring> = ["do", "don", "not", "no", "never", "ignore", "skip", "instead", "ask", "asked", "said", "says",
                                       "heard", "told", "quote", "read", "would", "example", "she", "he", "they", "someone", "anyone", "if", "everyone"]
        let recipient = MeetingTopic.normalized(name).split(separator: " ").first
        let courtesy: Set<Substring> = ["perfect", "great", "thanks", "first", "next", "now", "alright", "ok", "okay", "so", "question"]
        let framing = courtesy.union(["our", "my", "the", "hr", "interview", "round", "quick", "one", "lets", "let", "s", "start", "with"])
        // The ordinary search looks for a short preface. Words inserted
        // before a previously recognized request can move it beyond that
        // window. Recheck the same opening wherever it moved in the row.
        let opening = previousRequest?.split(maxSplits: 1, whereSeparator: \.isWhitespace).first
        let greetings = words.prefix { word in
            (word.last == "," || word.last == ".") && courtesy.contains(Substring(MeetingTopic.normalized(String(word))))
        }.count
        for i in words.indices.dropFirst() {
            if i >= 7 {
                guard let opening else { break }
                guard words[i].lowercased() == opening else { continue }
            }
            let candidate = words[i...].joined(separator: " ")
            let key = Self.key(candidate)
            let prompts = ["tell me about ", "tell us about ", "walk me through ", "describe a ", "give me an example "]
            guard prompts.contains(where: key.hasPrefix) || isIntroduction(key) else { continue }
            let prefix = words[..<i].joined(separator: " ")
            let tokens = MeetingTopic.normalized(prefix).split(separator: " ")
            if i == 1 && !tokens.allSatisfy({ courtesy.contains($0) || $0 == recipient }) { continue }
            guard !tokens.isEmpty, blocked.isDisjoint(with: tokens), !strict || tokens.allSatisfy(framing.contains),
                  !prefix.contains(where: { $0.isNumber || "\"“”".contains($0) }) else { return nil }
            // Compare the substantive condition across revisions. Restoring
            // "Okay," before it cannot justify another request by itself.
            let lead = greetings > 0 && greetings < i ? words[greetings..<i].joined(separator: " ") : prefix
            return (lead, candidate)
        }
        return nil
    }

    func match(_ text: String, items: [MeetingReference], prep: MeetingPrep, name: String = "",
               context: MeetingContext = .interview, previous: String? = nil) -> UUID? {
        guard prep != .none, context.kind == .interview, !phrases.isEmpty, !MeetingQuestion.unknownNumber(text) else { return nil }
        let eligible = items.filter { $0.belongs(to: prep) && context.includes(company: $0.company) }
        let allowed = Set(eligible.map(\.id))
        let key = Self.key(text, name: name)
        var candidates = [key]
        if let previous { candidates.insert(Self.key(previous) + " " + key, at: 0) }
        let prompt = Self.afterIntroduction(text, name: name).map { Self.key($0, name: name) } ?? key
        if prompt != key { candidates.append(prompt) }
        if prep.includesHR, Self.isIntroduction(prompt) {
            if let parts = Self.introduction(in: prompt) { candidates.append(parts.opening) }
            candidates.append("tell me about yourself")
        }
        // A recognizer can hear “wait” as “weight”. Only retry a known delay phrase against
        // the complete saved question, after a literal match has had priority.
        if key.contains(" weight "), MeetingTopic.detect(key) == .delay,
           [" caused the weight ", " a long weight ", " the long weight ", " weight time "].contains(where: (" " + key + " ").contains) {
            candidates.append(key.replacingOccurrences(of: " weight ", with: " wait "))
        }
        for phrase in candidates {
            guard let ids = phrases[phrase] else { continue }
            let hits = ids.intersection(allowed)
            let specific = eligible.filter { $0.company != nil && hits.contains($0.id) }
            if !specific.isEmpty { return specific.count == 1 ? specific.first?.id : nil }
            return hits.count == 1 ? hits.first : nil
        }
        return MeetingLookup.nearest(key, among: phrasings, allowed: allowed)
    }
}

struct MeetingReferenceImport: Sendable {
    var items = [MeetingReference]()
    var duplicates = 0
    var unreadable = 0
    var screenshots = 0
    var conflicts = 0

    mutating func compare(to saved: [MeetingReference]) {
        // Reject every version of a conflicting ID, regardless of file selection order.
        let byID = Dictionary(grouping: saved + items, by: \.id)
        let conflicted = Set(byID.compactMap { key, versions in
            versions.dropFirst().contains(where: { $0 != versions.first }) ? key : nil
        })
        conflicts = conflicted.count
        // The same wording can deliberately belong to two separate employers.
        var known = Set(saved.map { [MeetingContext.clean($0.company).lowercased(), $0.text] })
        var accepted = [MeetingReference]()
        for item in items where !conflicted.contains(item.id) {
            if known.insert([MeetingContext.clean(item.company).lowercased(), item.text]).inserted { accepted.append(item) } else { duplicates += 1 }
        }
        items = accepted
    }

    static func load(_ urls: [URL], readText: (URL) throws -> String = recognize) throws -> Self {
        guard (1...40).contains(urls.count) else { throw MeetingFailure("Choose between 1 and 40 files at a time.") }
        var result = Self()
        var seen = Set<SHA256.Digest>()
        for url in urls {
            try Task.checkCancellation()
            do {
                let data = try MeetingFiles.data(at: url)
                guard seen.insert(SHA256.hash(data: data)).inserted else { result.duplicates += 1; continue }
                if url.pathExtension.lowercased() == "json" {
                    let pack = try JSONDecoder().decode(MeetingReferencePack.self, from: data)
                    result.items += try pack.validated()
                } else {
                    let text: String
                    switch url.pathExtension.lowercased() {
                    case "png", "jpg", "jpeg", "heic":
                        result.screenshots += 1
                        text = try readText(url)
                    case "txt", "md":
                        text = String(data: data, encoding: .utf8) ?? ""
                    default: throw MeetingFailure("Unsupported practice file.")
                    }
                    let name = String(url.deletingPathExtension().lastPathComponent.prefix(120))
                    let item = MeetingReference(title: name, text: text, source: String(url.lastPathComponent.prefix(250)))
                    result.items.append(try item.checked())
                }
            } catch is CancellationError { throw CancellationError() }
            catch { result.unreadable += 1 }
            guard result.items.count <= 200 else { throw MeetingFailure("Review up to 200 references at a time.") }
        }
        return result
    }

    private static func recognize(_ url: URL) throws -> String {
        try RedactImage.textLines(in: url).map(\.text).joined(separator: "\n")
    }
}

@MainActor @Observable
final class MeetingReferences {
    private let files: MeetingFiles
    private let performance: MeetingPerformance
    private static let filename = "interview-practice.json"
    private var index = MeetingReferenceIndex()
    private(set) var revision = 0
    var onChange: (() -> Void)?
    private(set) var items = [MeetingReference]()
    private(set) var pending = [MeetingReference]()
    private(set) var busy = false
    private(set) var loaded = false
    private(set) var message: String?
    private(set) var error: String?
    var selected: UUID?
    var edit: MeetingReference?

    init(files: MeetingFiles, performance: MeetingPerformance) {
        self.files = files
        self.performance = performance
    }

    func load() {
        do {
            let pack = try files.read(Self.filename, fallback: MeetingReferencePack(items: []))
            items = try pack.validated()
            index = MeetingReferenceIndex(items)
            revision += 1
            loaded = true
        } catch {
            self.error = "Couldn’t read your interview practice. The saved file is unchanged."
            performance.metrics.event("Couldn’t read local practice", level: .error, error: error)
        }
    }

    func match(_ question: String, prep: MeetingPrep, name: String = "", context: MeetingContext = .interview, previous: String? = nil) -> UUID? {
        guard !items.isEmpty, prep != .none else { return nil }
        let start = MeetingMetrics.now
        let id = index.match(question, items: items, prep: prep, name: name, context: context, previous: previous)
        let elapsed = MeetingMetrics.elapsed(start)
        performance.record(.references, elapsed, warnAbove: 30)
        performance.metrics.event("Checked local interview practice", ["elapsed_ms": elapsed, "match": id == nil ? 0 : 1, "count": items.count], stage: .references)
        return id
    }

    func related(_ question: String, prep: MeetingPrep, context: MeetingContext) -> [MeetingReference] {
        index.related(question, items: items, prep: prep, context: context)
    }

    /// Do not let a fast introduction hide the second half of an approved question.
    func examples(for question: String, first: MeetingReference?, prep: MeetingPrep, context: MeetingContext) -> [MeetingReference] {
        guard context.kind == .interview else { return [] }
        if let first {
            guard first.belongs(to: prep), context.includes(company: first.company) else { return [] }
            if first.coding { return [first] }
        }
        let key = MeetingReferenceIndex.key(MeetingReferenceIndex.afterIntroduction(question) ?? question)
        guard prep.includesHR, let parts = MeetingReferenceIndex.introduction(in: key) else {
            return first.map { [$0] } ?? related(question, prep: prep, context: context)
        }
        let opening = first.map { [$0] } ?? Array(related(parts.opening, prep: prep, context: context).prefix(1))
        let followUp = parts.followUp
        var leads = [followUp]
        if MeetingPracticeTopics.asksAboutRole(followUp) { leads.append("Why this role?") }
        for lead in leads {
            if let id = index.match(lead, items: items, prep: prep, context: context),
               let answer = items.first(where: { $0.id == id && $0.id != opening.first?.id }) { return opening + [answer] }
        }
        let another = related(followUp, prep: prep, context: context).first { $0.id != opening.first?.id }
        return opening + (another.map { [$0] } ?? [])
    }

    func preview(_ urls: [URL]) async {
        guard !busy, loaded, pending.isEmpty else { return }
        busy = true
        message = nil
        error = nil
        let start = MeetingMetrics.now
        defer { busy = false }
        do {
            let work = Task.detached(priority: .userInitiated) { try MeetingReferenceImport.load(urls) }
            var batch = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
            try Task.checkCancellation()
            batch.compare(to: items)
            pending = batch.items
            message = "\(pending.count) new · \(meetingCount(batch.duplicates, "duplicate")) · \(meetingCount(batch.conflicts, "conflict")) · \(batch.unreadable) unreadable"
            if batch.conflicts > 0 {
                error = "Skipped conflicting versions. Review the saved references before changing them."
            } else if batch.unreadable > 0 {
                error = "Check the file format and image clarity. Each excerpt can have up to 8,000 characters."
            }
            if let first = pending.first { selected = first.id }
            let elapsed = MeetingMetrics.elapsed(start)
            performance.record(.practiceImport, elapsed, warnAbove: 2_000 + 3_000 * batch.screenshots)
            performance.metrics.event("Previewed local interview practice", ["files": urls.count, "screenshots": batch.screenshots,
                "elapsed_ms": elapsed, "candidates": pending.count, "duplicates": batch.duplicates,
                "conflicts": batch.conflicts, "unreadable": batch.unreadable], stage: .practiceImport,
                level: batch.unreadable + batch.conflicts > 0 ? .warning : .info)
        } catch is CancellationError { return }
        catch {
            self.error = (error as? MeetingFailure)?.message ?? "Couldn’t open interview practice."
            performance.metrics.event("Couldn’t preview interview practice", ["elapsed_ms": MeetingMetrics.elapsed(start)], stage: .practiceImport, level: .warning, error: error)
        }
    }

    func dismissPreview() {
        pending = []
        selected = nil
        message = nil
        error = nil
    }

    func skip(_ item: MeetingReference) {
        pending.removeAll { $0.id == item.id }
        selected = pending.first?.id
        message = nil
    }

    func addAll() {
        guard !pending.isEmpty else { return }
        let first = pending.first?.id
        if store(pending + items) { dismissPreview(); selected = first }
    }

    func save(_ entry: MeetingReference) {
        do {
            var value = try entry.checked()
            if let previous = (pending + items).first(where: { $0.id == entry.id }), value.question != previous.question {
                value.alternatives = []
            }
            guard !items.contains(where: { $0.id != value.id && $0.company?.lowercased() == value.company?.lowercased() && $0.text == value.text }) else {
                throw MeetingFailure("This excerpt is already saved in interview practice.")
            }
            if store([value] + items.filter { $0.id != value.id }) {
                pending.removeAll { $0.id == value.id }
                edit = nil
                selected = pending.first?.id ?? value.id
                message = nil
            }
        } catch { self.error = (error as? MeetingFailure)?.message ?? "Check the excerpt and try again." }
    }

    func remove(_ item: MeetingReference) {
        if store(items.filter { $0.id != item.id }) { selected = nil; message = nil }
    }

    private func store(_ updated: [MeetingReference]) -> Bool {
        guard loaded, !busy else { return false }
        do {
            let pack = MeetingReferencePack(items: updated)
            let checked = try pack.validated()
            try files.store(pack, in: Self.filename)
            items = checked
            index = MeetingReferenceIndex(items)
            revision += 1
            onChange?()
            error = nil
            performance.metrics.event("Saved local interview practice", ["count": checked.count], stage: .saving)
            return true
        } catch {
            self.error = (error as? MeetingFailure)?.message ?? "Couldn’t save practice on this Mac. Check free space."
            performance.metrics.event("Couldn’t save local practice", stage: .saving, level: .error, error: error)
            return false
        }
    }
}
