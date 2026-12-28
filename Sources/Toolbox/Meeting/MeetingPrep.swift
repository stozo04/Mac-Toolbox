import Foundation

struct MeetingCard: Identifiable, Sendable, Equatable {
    var id: String
    var question: String
    var hint: String
    var fact: MeetingFact?

    static let hr: [Self] = [
        .init(id: "intro", question: "Tell me about yourself.", hint: "Start with your current work. Pick one relevant result and link it to this role."),
        .init(id: "experience", question: "How long have you worked in software engineering?", hint: "Give an approximate duration only if you can verify it. Name one relevant project."),
        .init(id: "impact", question: "What measurable impact did you have?", hint: "Describe the starting point, your contribution and the result you can substantiate."),
        .init(id: "privacy", question: "How did you address a stakeholder’s concerns?", hint: "State the concern in their words, how you reduced the risk and how they responded."),
        .init(id: "delay", question: "How did you isolate a bottleneck?", hint: "Walk through your evidence, the cause, one change and how you checked the outcome."),
        .init(id: "review", question: "How do you review AI-generated code?", hint: "Describe what you check yourself, the tests you run and who approves a change.")
    ]

    static let coding: [Self] = [
        .init(id: "pairs", question: "How would you solve two sum?",
              hint: "I’d check for the complement in a hash map before storing each index. That handles duplicates in expected O(n) time and O(n) space."),
        .init(id: "webhook", question: "How would you handle duplicate webhook requests?",
              hint: "I’d insert the event ID under a unique constraint and apply the update in the same transaction only if the insert succeeds."),
        .init(id: "merge", question: "How would you merge overlapping intervals?",
              hint: "I’d sort by start time and extend the last range whenever the next interval overlaps. Sorting costs O(n log n). Check whether touching ranges count."),
        .init(id: "cache", question: "How would you implement an LRU cache?",
              hint: "I’d pair a hash map with a doubly linked list. Move hits to the front and evict the tail for expected O(1) gets and puts."),
        .init(id: "limit", question: "How would you rate limit requests?", hint: "I’d ask about sustained rate and burst size, then use a token bucket with an atomic update per client."),
        .init(id: "profile", question: "How would you diagnose a slow endpoint?",
              hint: "I’d compare request traces for slow and typical calls, isolate the slowest dependency, then retest under the same load.")
    ]

    static func prepared(for prep: MeetingPrep, facts: [MeetingFact]) -> [Self] {
        let templates = (prep.includesHR ? hr : []) + (prep.includesCode ? coding : [])
        let custom = facts.filter { fact in
            guard !fact.question.isEmpty, prep != .none else { return false }
            let topic = MeetingTopic.detect(fact.question)
            let code = coding.contains { $0.id == topic?.rawValue }
            return code ? prep.includesCode : prep.includesHR
        }.map {
            Self(id: $0.id.uuidString, question: $0.question, hint: $0.fact, fact: $0)
        }
        return custom + templates
    }
}

enum MeetingTopic: String {
    case experience, stack, impact, privacy, delay, correction, review, webhook, pairs, merge, cache, limit, profile, intro

    static func detect(_ question: String) -> Self? {
        let text = " " + normalized(question) + " "
        func any(_ keys: String...) -> Bool { keys.contains { text.contains(" " + $0 + " ") } }
        var choices = Set<Self>()
        if any("software", "engineering", "developer", "coding", "programming") && any("how long", "how many years", "years of experience") {
            choices.insert(.experience)
        }
        if any("framework", "frameworks", "stack", "front end", "frontend") && any("server", "back end", "backend", "net", "stack", "used", "use") {
            choices.insert(.stack)
        }
        if any("turnaround", "productivity", "throughput", "business") && any("impact", "reduce", "improve", "change", "results", "time") {
            choices.insert(.impact)
        }
        if any("manager", "stakeholder", "approval") && any("privacy", "customer data", "personal information", "customer documents", "pii") {
            choices.insert(.privacy)
        }
        if any("delay", "wait", "slow", "weight", "bottleneck", "latency") && any("document", "workflow", "sync", "synchronization") {
            choices.insert(.delay)
        }
        if any("nosql", "two databases", "document database", "dynamodb", "dynamo db") && any("relational", "keep", "kept", "database", "databases") {
            choices.insert(.correction)
        }
        if any("ai", "artificial intelligence") && any("review", "oversight", "checks", "check") && any("pull request", "code", "pr") {
            choices.insert(.review)
        }
        if any("webhook", "web hook", "event id", "event identifier") && any("retries", "processing both", "duplicate", "twice", "unique constraint") && !any("http", "status code", "response code") {
            choices.insert(.webhook)
        }
        if any("two numbers", "two indices", "two distinct indices", "two sum", "pair") && any("target", "sum", "add up") { choices.insert(.pairs) }
        if any("merge", "combine") && any("intervals", "ranges") { choices.insert(.merge) }
        if any("lru cache", "least recently used") { choices.insert(.cache) }
        if any("rate limit", "rate limiter", "rate limiting") { choices.insert(.limit) }
        if any("slow endpoint", "slow api", "api latency") { choices.insert(.profile) }
        if any("tell me about yourself", "introduce yourself") || MeetingReferenceIndex.isIntroduction(normalized(question)) { choices.insert(.intro) }
        return choices.count == 1 ? choices.first : nil
    }

    static func normalized(_ value: String) -> String {
        value.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
    }
}

struct MeetingQuestion: Sendable {
    let text: String
    let cards: [MeetingCard]
    let facts: [MeetingFact]
    private static let stopWords = Set(
        "that this from with have what where which their there were your they about when work how would could tell should some into then these".split(separator: " ").map(String.init)
    )

    enum Route { case assistant, practiceOnly, skip }

    static func isRecap(_ question: String) -> Bool {
        let text = MeetingTopic.normalized(question)
        return ["what did we", "what have we", "what was decided", "where did we", "what is the status",
                "what are the next steps", "what are our", "who owns", "who is responsible", "when did we",
                "what was the decision", "what happened last", "how did we", "what is our", "what were the action items",
                "what happened in our", "what came up in our", "what topics did we"].contains {
            text == $0 || text.hasPrefix($0 + " ")
        }
    }

    static func unknownNumber(_ question: String) -> Bool {
        let value = MeetingTopic.normalized(question)
        return ["how many people", "how many engineers", "how much money", "how much annual",
                "milliseconds", "payroll", "exact salary", "what percentage", "how many reports"].contains(where: value.contains)
    }

    static func words(_ text: String) -> Set<String> {
        Set(MeetingTopic.normalized(text).split(separator: " ").map(String.init).filter { $0.count > 3 }).subtracting(stopWords)
    }

    init(_ text: String, prep: MeetingPrep, profile: [MeetingFact]) {
        self.text = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1_600))
        let normalized = MeetingTopic.normalized(self.text)
        let topic = MeetingTopic.detect(self.text)
        let exact = profile.filter { !$0.question.isEmpty && MeetingTopic.normalized($0.question) == normalized }
        if !exact.isEmpty {
            facts = Array(exact.prefix(3))
            cards = MeetingCard.prepared(for: prep, facts: exact).filter { $0.fact != nil }
            return
        }
        let tokens = Self.words(self.text)
        let ranked = profile.map { fact -> (MeetingFact, Int) in
            let anchor = MeetingTopic.detect(fact.question)
            let common = tokens.intersection(Self.words(fact.topic + " " + fact.question + " " + fact.fact))
            return (fact, common.count + ((anchor != nil && anchor == topic) ? 10 : 0))
        }.filter { $0.1 >= 2 }.sorted { $0.1 > $1.1 }
        if Self.unknownNumber(self.text) { facts = [] }
        else { facts = ranked.prefix(3).map(\.0) }
        let library = MeetingCard.prepared(for: prep, facts: profile)
        cards = library.filter { card in
            if MeetingTopic.normalized(card.question) == normalized { return true }
            guard let topic, !Self.unknownNumber(text) else { return false }
            if let fact = card.fact { return MeetingTopic.detect(fact.question) == topic }
            return card.id == topic.rawValue
        }
    }

    var instant: MeetingSuggestion? {
        let direct = cards.filter { $0.fact != nil }
        if let card = direct.first, direct.count == 1, let fact = card.fact {
            return .init(text: fact.fact, origin: "Reviewed fact", evidence: fact)
        }
        if let card = cards.first(where: { $0.fact == nil }) {
            return .init(text: card.hint, origin: "Prepared cue")
        }
        return nil
    }
}

struct MeetingSuggestion: Equatable, Sendable {
    var text: String
    var origin: String
    var evidence: MeetingFact?
    var firstMS: Int?
    var elapsedMS: Int?
    var pending = false
    var failed = false
    var abstained = false
    var openingMS: Int?
    /// Row IDs of cited speech, so a late echo can revoke its attribution.
    var citedTurns = [String]()

    static func unverified(_ engine: String) -> Self {
        .init(text: "No verified detail for this question. Ask for clarification or add a source.", origin: engine, abstained: true)
    }
}
