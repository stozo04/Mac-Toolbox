import Foundation

/// Precompute the terms once. A spoken question only scores saved questions in the chosen group.
/// Keep technical terms, numbers and direction changes out of approximate matches.
struct MeetingLookup: Sendable {
    private static let fillers: Set<String> = [
        "about", "after", "also", "answer", "anything", "asked", "back", "based", "been", "being", "briefly", "could", "most", "much", "then",
        "describe", "example", "experience", "explain", "first", "from", "give", "have", "into", "just", "know",
        "like", "more", "other", "please", "question", "really", "share", "something", "someone", "talk", "tell",
        "that", "their", "them", "there", "these", "they", "thing", "think", "this", "through", "time", "walk",
        "were", "what", "when", "where", "which", "will", "with", "would", "your", "yourself", "last"
    ]

    private static let equivalents = [
        "projects": "project", "outcome": "result", "results": "result", "impact": "result",
        "went": "go", "failed": "failure", "mistake": "failure", "setback": "failure",
        "problems": "issue", "problem": "issue", "issues": "issue", "incident": "issue", "challenging": "difficult",
        "tough": "difficult", "resolved": "solved", "fixed": "solved", "solve": "solved",
        "choice": "decision", "decisions": "decision", "customers": "customer", "users": "user",
        "changed": "change", "planned": "plan", "planning": "plan", "decided": "decision", "decide": "decision"
    ]

    static func terms(_ question: String) -> Set<String> {
        let words = MeetingTopic.normalized(question).split(separator: " ")
        return Set(words.compactMap { word -> String? in
            guard word.count > 3 || ["ai", "api", "rag", "rds", "sdk", "sql", "aws", "ui"].contains(word) else { return nil }
            let value = String(word)
            return fillers.contains(value) ? nil : (equivalents[value] ?? value)
        })
    }

    private static func canApproximate(_ key: String) -> Bool {
        let tokens = MeetingTopic.normalized(key).split(separator: " ")
        guard let first = tokens.first,
              ["what", "how", "when", "why", "which", "where", "tell", "describe", "walk", "give", "explain", "share", "have", "did", "do"].contains(first) else { return false }
        let words = Set(tokens)
        let sensitive: Set<Substring> = ["no", "not", "never", "without", "except", "instead", "avoid", "t", "from", "versus", "vs",
                                         "before", "after", "opposite", "least", "most", "percentage", "exact", "salary", "ignore", "asked", "told", "said", "quote"]
        return words.isDisjoint(with: sensitive) && !key.contains(where: { $0.isNumber || "+#/<>=".contains($0) })
    }

    let id: UUID
    let terms: Set<String>
    init?(_ key: String, id: UUID) {
        guard Self.canApproximate(key) else { return nil }
        let terms = Self.terms(key)
        guard terms.count >= 2 else { return nil }
        self.terms = terms
        self.id = id
    }

    static func nearest(_ key: String, among entries: [Self], allowed: Set<UUID>) -> UUID? {
        guard canApproximate(key) else { return nil }
        let asked = terms(key)
        guard asked.count >= 2 else { return nil }
        var scores = [UUID: Double]()
        for entry in entries where allowed.contains(entry.id) {
            let common = asked.intersection(entry.terms).count
            // Extra subject words can turn a broad saved question into a different one.
            // Leave that case to the opt-in rewrite, where the full question stays visible.
            guard common >= 2, common == asked.count else { continue }
            let score = 2 * Double(common) / Double(asked.count + entry.terms.count)
            scores[entry.id] = max(score, scores[entry.id, default: 0])
        }
        let sorted = scores.sorted { $0.value > $1.value }
        guard let best = sorted.first, best.value >= 0.78, best.value - (sorted.dropFirst().first?.value ?? 0) >= 0.12 else { return nil }
        return best.key
    }
}

struct MeetingExcerpt: Equatable, Sendable {
    enum Kind: String, Sendable { case fact, practice, notes, summary, transcript, document, conversation }
    let kind: Kind
    let label: String // Display only. Never send file names, meeting titles or account metadata.
    let text: String
    var speech: SpokenSource?

    struct SpokenSource: Equatable, Sendable {
        let segmentIDs: [String]
        let speaker: String
        let offset: Double
        let user: Bool
    }
}

/// Select a time range before matching topics. An unmatched topic (even a short one
/// like HR) must never fall back to sending a general recap.
private struct MeetingRecap {
    private static let singular: Set<Substring> = ["round", "interview", "meeting", "call", "conversation"]
    private static let plural: Set<Substring> = ["rounds", "interviews", "meetings", "calls", "conversations"]
    private static let earlier: Set<Substring> = ["last", "previous", "prior", "past", "earlier", "recent"]
    private static let counts: [Substring: Int] = [
        "one": 1, "two": 2, "both": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10
    ]
    private static let ordinal: [Substring: Int] = [
        "first": 1, "second": 2, "third": 3, "fourth": 4, "fifth": 5, "sixth": 6, "seventh": 7, "eighth": 8, "ninth": 9, "tenth": 10
    ]
    private static let framing = Set("""
        a an about across again agree agreed all and are at be can could cover covered decide decided decisions did discuss discussed do far few for from give
        happened have how i in came learn learned me my of on or our over please recap review share so summarize talk talked tell the these through
        time to up us was we were what where which with would you your
        """.split(whereSeparator: \.isWhitespace))

    let range: Range<Int>
    let overview: Bool
    let topics: Set<String>

    init?(_ question: String, total: Int) {
        let tokens = question.split(separator: " ")
        let words = Set(tokens)
        let plural = !words.isDisjoint(with: Self.plural)
        let earlier = !words.isDisjoint(with: Self.earlier)
        let positions = words.compactMap { Self.ordinal[$0] }
        let amounts = words.compactMap { Self.counts[$0] ?? Int($0) }
        let numbered = zip(tokens, tokens.dropFirst()).contains { Self.singular.contains($0) && (Self.counts[$1] != nil || Int($1) != nil) }
        let several = plural && (earlier || !positions.isEmpty || !amounts.isEmpty || !words.isDisjoint(with: ["our", "all", "across", "recap"]))
        guard several || question.contains("last time") ||
                (!words.isDisjoint(with: Self.singular) && (earlier || !positions.isEmpty || numbered)) else { return nil }
        range = Self.window(total: total, multiple: plural, latest: earlier, positions: positions, amounts: amounts)
        let rest = words.subtracting(Self.singular).subtracting(Self.plural).subtracting(Self.earlier)
            .subtracting(Self.framing).subtracting(Self.ordinal.keys).subtracting(Self.counts.keys).filter { Int($0) == nil }
        overview = rest.isEmpty
        topics = MeetingLookup.terms(rest.joined(separator: " "))
    }

    /// The index is newest first. Ambiguous ranges cannot authorize extra records.
    private static func window(total: Int, multiple: Bool, latest: Bool, positions: [Int], amounts: [Int]) -> Range<Int> {
        guard amounts.count <= 1, positions.count <= 1, !latest || positions.isEmpty else { return 0..<0 }
        if !multiple {
            guard positions.isEmpty || amounts.isEmpty else { return 0..<0 }
            if latest { return amounts.isEmpty ? 0..<min(1, total) : 0..<0 }
            guard let n = positions.first ?? amounts.first, n > 0, n <= total else { return 0..<0 }
            return (total - n)..<(total - n + 1)
        }
        let count = min(amounts.first ?? total, total)
        guard count > 0 else { return 0..<0 }
        if let position = positions.first { return position == 1 ? (total - count)..<total : 0..<0 }
        return 0..<count
    }
}

/// Build this on a worker before the call. Index final speech and notes only, in the selected group.
struct MeetingRoundIndex: Sendable {
    private struct Passage: Sendable {
        let record: Int
        let excerpt: MeetingExcerpt
    }
    private var roundCount = 0
    private var highlights = [Int]()
    private var passages = [Passage]()
    private var postings = [String: [Int]]()

    init(_ rounds: [MeetingRecord] = []) {
        for record in MeetingRecord.newestFirst(rounds) where !record.isUnfinished {
            if Task.isCancelled { return }
            let first = passages.count
            append(record.notes, kind: .notes, record: record)
            if let summary = record.generatedNotes, summary.matches(record) {
                append(summary.text, kind: .summary, record: record)
            }
            var block = ""
            for turn in record.segments where turn.final {
                if Task.isCancelled { return }
                if block.count + turn.text.count > 750 {
                    append(block, kind: .transcript, record: record)
                    block = ""
                }
                block += (block.isEmpty ? "" : "\n") + turn.text
            }
            append(block, kind: .transcript, record: record)
            if first < passages.count { highlights.append(first) }
            roundCount += 1
        }
    }

    private mutating func append(_ text: String, kind: MeetingExcerpt.Kind, record: MeetingRecord) {
        var remaining = text.trimmingCharacters(in: .whitespacesAndNewlines)[...]
        while !remaining.isEmpty && !Task.isCancelled {
            let chunk = remaining.prefix(850)
            let body = String(chunk)
            remaining = remaining[chunk.endIndex...]
            let terms = MeetingLookup.terms(body)
            guard !terms.isEmpty else { continue }
            let date = String(record.startedAt.prefix(10))
            let excerpt = MeetingExcerpt(kind: kind, label: "\(record.title) · \(date)", text: body)
            for word in terms { postings[word, default: []].append(passages.count) }
            passages.append(Passage(record: roundCount, excerpt: excerpt))
        }
    }

    func matching(_ question: String, limit: Int = 3) -> [MeetingExcerpt] {
        let normalized = MeetingTopic.normalized(question)
        let recap = MeetingRecap(normalized, total: roundCount)
        let eligible = recap?.range ?? 0..<roundCount
        guard !eligible.isEmpty else { return [] }
        if recap?.overview == true {
            return highlights.lazy.filter { eligible.contains(passages[$0].record) }
                .prefix(limit).map { passages[$0].excerpt }
        }
        let terms = (recap?.topics ?? MeetingLookup.terms(question)).subtracting([
            "meeting", "meetings", "previous", "recap", "round", "call", "prior", "interview",
            "responsible", "owns", "summary", "summarize", "discuss", "talked", "remember"
        ])
        let weak: Set<String> = ["plan", "change", "decision", "next", "project", "team", "result", "issue", "update", "status", "action", "items", "work", "date"]
        var anchors = Set<Int>()
        var scores = [Int: Double]()
        var hits = [Int: Int]()
        for word in terms {
            guard let matches = postings[word] else { continue }
            let weight = 1 + log(Double(passages.count + 1) / Double(matches.count + 1))
            for index in matches where eligible.contains(passages[index].record) {
                scores[index, default: 0] += weight
                hits[index, default: 0] += 1
                if !weak.contains(word) { anchors.insert(index) }
            }
        }
        let needed = terms.subtracting(weak).count <= 1 && !terms.isDisjoint(with: weak) ? 1 : min(2, terms.count)
        // Generic words alone are not evidence of relevance. Prefer silence over disclosing a different subject.
        scores = scores.filter { index, _ in
            guard hits[index, default: 0] >= needed else { return false }
            return anchors.contains(index)
        }
        var best = [Int: (index: Int, score: Double)]()
        for (index, score) in scores {
            let record = passages[index].record
            if let other = best[record], other.score > score || (other.score == score && other.index < index) { continue }
            best[record] = (index, score)
        }
        let ranked = best.values.sorted { $0.score == $1.score ? $0.index < $1.index : $0.score > $1.score }
        return ranked.prefix(limit).sorted { $0.index < $1.index }.map { passages[$0.index].excerpt }
    }
}

/// A related example can ground a rewrite even when the exact answer would be too
/// specific to display directly. Rank only questions, alternate phrasings and titles.
/// The answer text is never used to manufacture a connection to an unrelated subject.
struct MeetingPracticeTopics: Sendable {
    let id: UUID
    private let phrases: [Set<String>]
    private let vocabulary: Set<String>
    private static let generic: Set<String> = [
        "work", "team", "issue", "project", "used", "using", "technical", "manage", "situation", "job", "company", "handle", "handled",
        "many", "much", "long", "years", "months", "weeks", "days", "hours", "another", "helped", "grow", "want", "sort",
        "current", "personal", "outside", "delivery", "position", "employer", "manager", "looking", "next", "opportunity", "find",
        "approach", "worked", "working", "build", "built", "role", "biggest", "take", "problem", "need", "new", "change",
        "difficult", "hardest", "challenge", "example", "decision", "engineering", "software", "engineer", "result", "solved", "look", "your", "designer"
    ]

    init(_ item: MeetingReference) {
        id = item.id
        phrases = ([item.question, item.title] + item.alternatives).map(Self.topics)
        vocabulary = phrases.reduce(into: Set<String>()) { $0.formUnion($1) }
    }

    static func asksAboutRole(_ question: String) -> Bool {
        let endings = [" right now", " now", " today"]
        var key = MeetingTopic.normalized(question)
        if let ending = endings.first(where: key.hasSuffix) { key.removeLast(ending.count) }
        return ["what brings you to this role", "what brings you here", "why this role", "what drew you to this role",
                "what interests you about this role", "what made you apply", "why you applied", "why you re interested in this role",
                "why do you want this role", "why do you want to work here", "why are you interested in this position"].contains(key)
    }

    private static func topics(_ text: String) -> Set<String> {
        let normalized = " " + MeetingTopic.normalized(text) + " "
        var terms = MeetingLookup.terms(text)
        for (key, alternatives) in synonyms where alternatives.contains(where: { normalized.contains(" " + $0 + " ") }) {
            terms.insert(key)
        }
        if !terms.isDisjoint(with: ["moved", "migrate", "migrated", "migrating", "migrations"]) ||
            (terms.contains("database") && terms.contains("move")) { terms.insert("migration") }
        if !terms.isDisjoint(with: ["grow", "develop", "guide", "support"]),
           !terms.isDisjoint(with: ["developer", "developers", "engineer", "engineers", "colleague", "colleagues"]) {
            terms.insert("mentoring")
        }
        let job = normalized.contains(" job ") || !terms.isDisjoint(with: ["role", "opportunity", "position", "jobs"])
        if asksAboutRole(text) || (job && !terms.isDisjoint(with: ["looking", "hope", "hoping", "seeking", "scope", "ideal"])) {
            terms.insert("motivation")
        }
        if terms.contains("motivation") { terms.subtract(["career", "background"]) }
        return terms
    }

    private static let synonyms = [
        "setback": ["unexpected turn", "off track", "sideways", "got wrong", "turn out", "didn t go", "did not go", "setback", "missed the mark", "went wrong", "failure", "fell short"],
        "delivery": ["built", "launched", "shipped", "released"],
        "latency": ["slow", "slowdown", "bottleneck", "delay", "wait", "latency", "performance"],
        "privacy": ["privacy", "sensitive", "pii", "personal information", "confidential", "personal data"],
        "background": ["background", "career", "resume", "introduce yourself", "tell me about yourself", "professional journey", "path into", "career path"],
        "voice": ["voice", "voice agents", "voice assistant", "conversational ai"],
        "leadership": ["lead", "leadership", "led", "leading", "managed"],
        "reconsider": ["back down", "different approach", "changed your mind", "changed your opinion", "didn t go your way", "reconsidered"],
        "duties": ["main responsibilities", "responsibilities at", "responsibilities today", "typical day", "normal day", "day to day", "do in your current role", "working on now"],
        "motivation": ["hoping to find", "looking so soon", "why leave", "leave your current", "leaving your current",
                       "moving on from", "why move", "next step in your career"],
        "concurrency": ["stale data", "overwriting", "overwrite", "newer edits", "conflicting edits"],
        "discovery": ["watching", "shadowing", "user research", "feedback", "people using", "usability"],
        "influence": ["convince", "convinced", "influenced", "influence", "skeptical", "persuade", "persuaded", "buy in"],
        "closing": ["questions for us", "questions for me", "to ask us", "to ask me"],
        "disagreement": ["disagreement", "disagreed", "disagree", "pushback", "pushed back", "back down", "changed your mind"],
        "design": ["architecture", "architectural", "design", "designed"],
        "customer": ["customer", "customers", "user", "users", "user research"],
        "frontend": ["frontend", "front end"],
        "backend": ["backend", "back end"],
        "mentoring": ["mentorship", "mentor", "engineers grow", "mentored", "mentoring", "coached"]
    ]

    // Broad words help rank a candidate but cannot select a source on their own.
    private static let strongTopics: Set<String> = [
        "concurrency", "motivation", "duties", "reconsider", "mentoring", "closing", "frontend", "backend"
    ]
    private static let intents: Set<String> = [
        "reconsider", "motivation", "discovery", "setback", "background", "duties", "migration", "concurrency", "mentoring", "closing"
    ]

    static func related(to text: String, among candidates: [Self], allowed: Set<UUID>) -> [UUID] {
        guard !allowed.isEmpty, !MeetingQuestion.unknownNumber(text) else { return [] }
        let query = topics(text)
        guard !query.subtracting(generic).isEmpty else { return [] }
        var matches = [(UUID, Double)]()
        for candidate in candidates where allowed.contains(candidate.id) {
            // Combine clues across alternate phrasings of one eligible answer only.
            // A job title or a length of time alone is too broad to identify an example.
            let clues = query.intersection(candidate.vocabulary)
            let aligned = clues.subtracting(generic).count >= 2 || (clues.count >= 3 && !clues.isDisjoint(with: ["delivery", "project"]))
            var best = 0.0
            for words in candidate.phrases {
                let overlap = words.intersection(query)
                let specific = overlap.subtracting(generic)
                let intent = specific.intersection(intents).count
                let strong = !specific.isDisjoint(with: strongTopics)
                guard !specific.isEmpty, overlap.count >= 2 || strong || aligned else { continue }
                let score = Double(specific.count * 2 + overlap.count + 4 * intent) / sqrt(Double(max(1, words.count)))
                best = max(best, score)
            }
            if best > 0 { matches.append((candidate.id, best)) }
        }
        guard let peak = matches.map(\.1).max() else { return [] }
        return matches.filter { $0.1 >= peak * 0.85 }.sorted { $0.1 > $1.1 }.prefix(2).map(\.0)
    }
}
