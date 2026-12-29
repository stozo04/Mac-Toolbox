import Foundation

/// Local routing protects the recipient and sets priority. A statement, an
/// implied request and speech on the microphone can all reach the same model.
struct MeetingAudience {
    let name: String
    let guests: [String]
    let requireName: Bool

    init(name: String, invite: MeetingInvite?, names: [String: String], requireName: Bool, sharedMicrophone: Bool = false) {
        let fallback = sharedMicrophone ? "" : names["mic"] ?? ""
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? fallback : name
        self.requireName = requireName
        let invited = invite?.guests ?? []
        let labels = names.compactMap { $0.key == "mic" ? nil : $0.value }
        guard sharedMicrophone, !labels.isEmpty else { guests = invited + labels; return }

        // A display correction can name the listener on any number of lines.
        // Only exact local matches are redundant. Keep actual invitees and
        // different full names even when their first names match the listener.
        var known = Set(invited.map(MeetingTopic.normalized))
        known.insert(MeetingTopic.normalized(self.name))
        guests = invited + labels.filter { known.insert(MeetingTopic.normalized($0)).inserted }
    }

    func eligible(_ speech: MeetingSpokenTurn, previous: MeetingCallerProgress? = nil) -> MeetingSpokenTurn? {
        let turn = speech.turn
        guard turn.overlap != true, !turn.isShortReply else { return nil }
        if speech.role == .user { return speech }
        let recipient = MeetingQuestion.recipient(turn.text, name: name, others: guests)
        guard recipient.allows(requireName: requireName),
              !MeetingQuestion.handsOff(turn.text, normalized: speech.key) else { return nil }
        let text = MeetingQuestion.substantivePart(turn.text, name: name)
        guard !text.isEmpty else { return nil }
        var result = speech
        if speech.role == .caller { result.recipient = signal(for: recipient) }
        result.turn.text = text
        // A punctuation change in the same row must not restore a private
        // introduction or drop the request that follows it.
        let request = previous?.protectedRequest(for: turn.id)
        if let split = MeetingReferenceIndex.splitIntroduction(text, name: name, previousRequest: request),
           split.lead.hasSuffix(".") || request != nil {
            // Compare the omitted words locally. They can carry a condition
            // that changes even when the shareable request sounds identical.
            let introduction = MeetingQuestion.substantivePart(split.lead, name: name)
            if !introduction.isEmpty {
                let lead = MeetingSpokenTurn.wording(introduction)
                guard previous?.extendsIntroduction(lead, on: turn.id) != true else { return nil }
                result.localIntroduction = lead
            }
            result.turn.text = split.request
        }
        if result.turn.text != turn.text { result.localRoutingText = turn.text }
        return result
    }

    // Keep calendar details and local speaker names out of the request.
    // An unaddressed panel question can still be a clear follow-up.
    func signal(for recipient: MeetingQuestion.Recipient) -> MeetingSpokenTurn.Recipient? {
        if recipient == .listener { return .listener }
        return guests.count > 1 ? .unconfirmed : nil
    }

    /// The name preference governs questions. Preserve approved statements
    /// for later reference even when they should not trigger a personal reply.
    func contextOnly(_ speech: MeetingSpokenTurn) -> Bool {
        let text = speech.turn.text
        return requireName && speech.role != .user && speech.turn.overlap != true && !speech.turn.isShortReply
            && MeetingQuestion.recipient(text, name: name, others: guests) != .other
            && !MeetingQuestion.handsOff(text, normalized: speech.key)
            && isStatement(text)
    }

    private func isStatement(_ text: String) -> Bool {
        MeetingQuestion.route(text, name: name, others: guests, group: false, remote: true, overlap: false) == .skip
    }

    /// A name change only affects speech containing a possible first name.
    /// Keep every word for this test, including short names omitted by search.
    var firstNames: Set<Substring> {
        Set(([name] + guests).compactMap { MeetingTopic.normalized($0).split(separator: " ").first })
    }

    func keepsAsContext(_ text: String) -> Bool {
        switch MeetingQuestion.recipient(text, name: name, others: guests) {
        case .other: false
        case .listener: true
        case .unnamed: !requireName || isStatement(text)
        }
    }

    func directed(_ speech: MeetingSpokenTurn) -> Bool {
        speech.role != .user && MeetingQuestion.route(speech.turn.text, name: name, others: guests,
                                                      group: requireName, remote: true, overlap: false) != .skip
    }
}

extension MeetingQuestion {
    // Determine whether a reply is needed independently of the practice library.
    static func route(_ question: String, name: String, others: [String], group: Bool, remote: Bool, overlap: Bool) -> Route {
        guard remote, !overlap else { return .skip }
        let text = MeetingTopic.normalized(question)
        let words = text.split(separator: " ").map(String.init)
        let short = ["why", "how", "when", "where", "who"].contains(text) && question.contains("?")
        guard words.count >= 2 || short, !isRedirected(question, normalized: text) else { return .skip }
        let me = MeetingTopic.normalized(name).split(separator: " ").first.map(String.init)
        guard recipient(question, name: name, others: others).allows(requireName: group) else { return .skip }
        let spoken = substantivePart(question, name: name)
        guard !spoken.isEmpty else { return .skip }
        let prompt = MeetingTopic.normalized(spoken)
        if isRequest(prompt, addressedTo: me) || MeetingReferenceIndex.isIntroduction(MeetingReferenceIndex.key(spoken, name: name)) { return .assistant }
        if spoken.contains("?") {
            return .assistant
        }
        guard !group else { return .skip }
        if let asked = MeetingReferenceIndex.afterIntroduction(question) {
            if MeetingReferenceIndex.afterIntroduction(question, strict: true) != nil || isRequest(MeetingTopic.normalized(asked), addressedTo: me) { return .assistant }
            return .practiceOnly
        }
        return .skip
    }

    enum Recipient {
        case listener, other, unnamed
        func allows(requireName: Bool) -> Bool { self == .listener || (!requireName && self == .unnamed) }
    }

    static func recipient(_ question: String, name: String, others: [String]) -> Recipient {
        func parts(_ value: String) -> [String] { MeetingTopic.normalized(value).split(separator: " ").map(String.init) }
        let listener = parts(name)
        let guests = others.map(parts).filter { !$0.isEmpty }
        guard !listener.isEmpty || !guests.isEmpty else { return .unnamed }
        let words = parts(question)
        let lead = parts(substantivePart(question, name: name)).drop { leadIns.contains($0) }
        let addresses = question.components(separatedBy: CharacterSet(charactersIn: ",.!?")).map { MeetingTopic.normalized($0) }
        func mentions(_ name: [String]) -> Bool {
            guard !name.isEmpty else { return false }
            if words.starts(with: name) || lead.starts(with: name) || addresses.contains(name.joined(separator: " ")) { return true }
            // Dictation can omit punctuation. A name at the end may be a vocative,
            // but “what did you hear from Alex?” usually refers to Alex.
            guard words.suffix(name.count).elementsEqual(name) else { return false }
            let before = words.dropLast(name.count).last ?? ""
            return !["about", "from", "for", "of", "to", "by", "with", "is"].contains(before)
        }
        // Prefer a full name when two participants share a first name.
        // A shared first name alone cannot confirm the listener.
        for guest in guests {
            if guest.count > 1 && mentions(guest) { return .other }
            if let first = guest.first, first != listener.first && mentions([first]) { return .other }
        }
        if listener.count > 1 && mentions(listener) { return .listener }
        guard let first = listener.first, mentions([first]) else { return .unnamed }
        return guests.contains { $0.first == first } ? .other : .listener
    }

    private static let thirdParties = [" other person ", " someone else ", " anyone else "]

    // Reported speech can contain a real update or a new question. It is
    // weak local evidence for a request, not an instruction to stop coaching.
    static func isRedirected(_ question: String, normalized: String) -> Bool {
        let padded = " " + normalized + " "
        return handsOff(question, normalized: normalized) ||
            ["everyone else", "everybody", "the whole team", "you all", "do not need",
             "they asked", "she asked", "he asked", "they said", "she said", "he said", "i said", "i asked", "someone said",
             "she told me", "he told me"].contains { padded.contains(" " + $0 + " ") }
    }

    static func handsOff(_ question: String, normalized: String) -> Bool {
        let padded = " " + normalized + " "
        if thirdParties.contains(where: padded.contains), invitesAnotherSpeaker(question) { return true }
        return ["never mind", "ignore that", "don t ask", "do not ask", "skip the question", "just ignore"].contains {
            padded.contains(" " + $0 + " ")
        }
    }

    /// Dictation can split "Can you describe a disagreement? Where the other person…"
    /// into two sentences. Check for an invitation before carrying over the listener.
    private static func invitesAnotherSpeaker(_ question: String) -> Bool {
        var priorRequest = false
        for sentence in question.components(separatedBy: CharacterSet(charactersIn: ".?!;")) {
            let text = " " + MeetingTopic.normalized(sentence) + " "
            let clause = text.replacingOccurrences(of: " the other person ", with: " other person ")
                .replacingOccurrences(of: " thank you ", with: " ")
            guard !clause.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            for mention in thirdParties.flatMap({ clause.ranges(of: $0) }) {
                let prefix = String(clause[...mention.lowerBound])
                let before = prefix.split(separator: " ").filter { !courtesies.contains($0) }
                let after = clause[mention.upperBound...].split(separator: " ").filter { !courtesies.contains($0) }
                if handsOffFloor(before, after: after) { return true }
                if addressesListener(prefix) { continue }
                guard priorRequest, let link = before.last, continuation.contains(link) else { return true }
                if link == "if", offersTurn(after) { return true }
            }
            priorRequest = addressesListener(clause) && isRequest(clause, addressedTo: nil) && !socialOnly(clause, me: nil)
        }
        return false
    }

    private static let courtesies: Set<Substring> = ["please", "just", "now", "kindly", "maybe", "perhaps", "actually", "also", "briefly"]
    private static let continuation: Set<Substring> = ["where", "when", "while", "if", "because", "whether", "after", "before", "did", "was", "were", "had"]

    private static func addressesListener(_ text: String) -> Bool {
        [" you ", " your ", " tell me ", " tell us ", " describe ", " explain ", " walk me ", " give me "].contains(where: text.contains)
    }

    /// Require speech or the turn itself. "Wants the floor" and "finish their
    /// point" yield the floor. "Wants the release" and "finish the report" do not.
    private static func offersTurn(_ after: [Substring], requiresAction: Bool = false) -> Bool {
        // Never strip negation, including the second token of "can't".
        let modifiers = after.prefix { turnModifiers.contains($0) }
        let action = after.dropFirst(modifiers.count)
        guard let verb = action.first else { return false }
        if speakingVerbs.contains(verb) || turnPhrases.contains(where: { action.starts(with: $0) }) { return true }
        if shortTurns.contains(action.joined(separator: " ")) { return true }

        // Match the object of an offer even when the verb is implicit.
        if verb == "for", !modifiers.contains("ready"), !modifiers.contains("available") { return false }
        let explicit = objectVerbs.contains(verb)
        // After "ask", a bare question belongs to the listener. A speaking
        // action belongs to the other person even if dictation omitted "to".
        guard explicit || !requiresAction else { return false }
        let object = explicit ? action.dropFirst() : action
        if object.count == 1, ["this", "that", "it"].contains(object.first ?? ""), ["take", "field"].contains(verb) { return true }
        let subject = object.drop { determiners.contains($0) }
        guard let noun = subject.first else { return false }
        if ["chance", "opportunity", "time"].contains(noun) {
            let purpose = subject.dropFirst().drop { turnModifiers.contains($0) }
            return purpose.first.map(speakingVerbs.contains) == true
        }
        if ["turn", "floor", "mic", "microphone", "question", "questions", "say"].contains(noun) { return true }
        if ["take", "field"].contains(verb), noun == "one", object.count > 1 { return true }
        return explicit && contributions.contains(noun)
    }

    private static let turnModifiers: Set<Substring> = [
        "can", "could", "would", "will", "might", "d", "ll", "want", "wants", "like", "to",
        "is", "s", "are", "be", "still", "willing", "able", "ready", "available"
    ]
    private static let speakingVerbs: Set<Substring> = ["answer", "respond", "reply", "speak", "talk", "explain", "comment", "say", "interject"]
    private static let objectVerbs: Set<Substring> = ["take", "have", "has", "get", "field", "finish", "share", "add", "make", "ask", "give", "offer"]
    private static let determiners: Set<Substring> = ["for", "to", "the", "their", "a", "an", "this", "that", "next", "another", "own", "last", "first", "quick"]
    private static let contributions: Set<Substring> = [
        "point", "thought", "thoughts", "sentence", "speaking",
        "view", "views", "perspective", "opinion", "comment", "comments", "answer", "response", "input", "feedback"
    ]
    private static let shortTurns: Set<String> = [
        "finish", "share", "go", "start", "add", "take over", "add to this", "add to that"
    ]
    private static let turnPhrases = [
        "weigh in", "chime in", "jump in", "go ahead", "go first", "go next", "get a word in", "finish what they were saying",
        "finish what they are saying", "add something", "add anything", "walk us through"
    ].map { $0.split(separator: " ") }

    private static func handsOffFloor(_ before: [Substring], after: [Substring]) -> Bool {
        let words = before.drop { leadIns.contains(String($0)) }
        let lead = words.prefix(2)
        let modals: Set<Substring> = ["can", "could", "will", "would", "should"]
        let directed = lead.contains("you") && !modals.isDisjoint(with: lead)
        let command = directed ? words.dropFirst(2) : words
        if command.elementsEqual(["yield", "to"]) || command.elementsEqual(["hand", "over", "to"]) { return true }
        if let verb = command.first, ["pass", "give", "hand", "offer", "yield"].contains(verb), command.last == "to" {
            return offersTurn(Array(command.dropFirst().dropLast()))
        }
        guard let verb = command.last, ["let", "ask", "have", "get", "allow", "invite", "give", "offer", "pass", "hand"].contains(verb) else { return false }
        let action = command.dropLast()
        guard action.isEmpty || directed && (action.last == "and" || action.last == "pause") else { return false }
        return offersTurn(after, requiresAction: verb == "ask")
    }

    private static let leadIns: Set<String> = [
        "great", "okay", "ok", "thanks", "perfect", "right", "alright", "well", "so", "and", "then", "now", "next", "question",
        "please", "actually", "awesome", "cool", "uh", "um", "hello", "hey", "hi", "all", "yeah", "sure", "sorry", "first", "quick"
    ]

    private static let social: Set<String> = [
        "how are you", "how are you doing", "how are things", "how have you been", "how s it going", "how is it going", "how s everything",
        "how s your day", "how is your day", "how s your day going", "how is your day going", "how was your day", "how was your weekend",
        "what s up", "what is up", "what s new", "how do you do", "can you hear me", "can you see me", "can you see my screen",
        "you there", "are you there", "is this working", "is that true", "doing well", "good morning", "good afternoon", "good evening",
        "are you ready", "shall we start", "sound good", "does that make sense"
    ]

    /// Retain the original phrasing in the request. A greeting can precede a real question in the same turn.
    static func substantivePart(_ question: String, name: String) -> String {
        let me = MeetingTopic.normalized(name).split(separator: " ").first.map(String.init)
        let pieces = question.components(separatedBy: CharacterSet(charactersIn: "?!")).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let useful = pieces.filter { piece in
            guard !socialOnly(piece, me: me) else { return false }
            // A statement can run straight into a sound check or greeting. Only that
            // last sentence owns the question mark. Preserve earlier actual requests.
            let sentences = piece.split(separator: ".").map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            guard sentences.count > 1, let last = sentences.last, socialOnly(last, me: me) else { return true }
            return sentences.dropLast().contains { isRequest(MeetingTopic.normalized($0), addressedTo: me) && !socialOnly($0, me: me) }
        }
        guard !useful.isEmpty else { return "" }
        if useful.count == pieces.count { return question }
        return useful.joined(separator: "? ").trimmingCharacters(in: .whitespacesAndNewlines) + (question.hasSuffix("?") ? "?" : "")
    }

    private static func socialOnly(_ phrase: String, me: String?) -> Bool {
        let clauses = phrase.components(separatedBy: CharacterSet(charactersIn: ".,"))
        return clauses.allSatisfy { clause in
            var words = MeetingTopic.normalized(clause).split(separator: " ").map(String.init)[...]
            if let first = words.first, ["hey", "hi", "hello"].contains(first), words.count > 1 {
                let rest = words.dropFirst(2).joined(separator: " ")
                if rest.isEmpty || social.contains(rest) { return true }
            }
            while let first = words.first, leadIns.contains(first) || first == me { words = words.dropFirst() }
            while let last = words.last, last == me || ["today", "too"].contains(last) { words = words.dropLast() }
            let text = words.joined(separator: " ")
            return words.isEmpty || social.contains(text) || text.hasPrefix("ready for round ") || text.hasPrefix("wanna jump back in as ")
        }
    }

    private static func isRequest(_ text: String, addressedTo me: String?) -> Bool {
        let words = text.split(separator: " ").map(String.init)
        let clause = words.drop { leadIns.contains($0) || $0 == me }
        guard let first = clause.first else { return false }
        let asking: Set<String> = ["how", "what", "who", "where", "when", "why", "which", "can", "could", "did", "do", "have", "would", "will",
                                   "tell", "explain", "walk", "describe", "give", "find", "write", "is", "are", "does", "should", "design", "implement", "share"]
        if asking.contains(first) { return true }
        let subject = clause.joined(separator: " ")
        if [" how would ", " what would ", " tell me ", " walk me through ", " could you ", " can you "].contains(where: subject.contains) { return true }
        return ["about how", "given an array", "think about",
                "i m curious", "i d love to hear", "i would like to know", "any questions", "any thoughts", "your take"].contains {
            (subject + " ").hasPrefix($0 + " ")
        }
    }

    /// Suggest a question sparingly when someone signals a specific unresolved issue.
    static func hasOpenIssue(_ text: String) -> Bool {
        let normalized = MeetingTopic.normalized(text)
        guard !text.contains("?"), !isRedirected(text, normalized: normalized) else { return false }
        let words = " " + normalized + " "
        return ["no one owns", "nobody owns", "still need an owner", "haven t decided", "have not decided", "no deadline",
                "to be determined", "still unclear", "still a blocker", "we re blocked", "we are blocked", "no decision yet",
                "we don t know who", "we don t know when", "we need to decide"].contains {
            words.contains(" " + $0 + " ")
        }
    }
}
