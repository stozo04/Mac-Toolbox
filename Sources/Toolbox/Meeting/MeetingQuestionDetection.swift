import Foundation

extension MeetingQuestion {
    // Determine whether a reply is needed independently of the practice library.
    static func route(_ question: String, name: String, others: [String], group: Bool, remote: Bool, overlap: Bool) -> Route {
        guard remote, !overlap else { return .skip }
        let text = MeetingTopic.normalized(question)
        let words = text.split(separator: " ").map(String.init)
        let short = ["why", "how", "when", "where", "who"].contains(text) && question.contains("?")
        guard words.count >= 2 || short, !isRedirected(text) else { return .skip }
        let me = MeetingTopic.normalized(name).split(separator: " ").first.map(String.init)
        guard recipientAllows(question, name: name, others: others, requireName: group) else { return .skip }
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

    static func recipientAllows(_ question: String, name: String, others: [String], requireName: Bool) -> Bool {
        let me = MeetingTopic.normalized(name).split(separator: " ").first.map(String.init)
        let guests = others.map { MeetingTopic.normalized($0).split(separator: " ").map(String.init) }.filter { !$0.isEmpty && $0.first != me }
        guard requireName || !guests.isEmpty else { return true }
        let words = MeetingTopic.normalized(question).split(separator: " ").map(String.init)
        let prompt = MeetingTopic.normalized(substantivePart(question, name: name)).split(separator: " ").map(String.init)
        let addresses = question.components(separatedBy: CharacterSet(charactersIn: ",.!?")).map { MeetingTopic.normalized($0) }
        let lead = prompt.drop { leadIns.contains($0) }.first
        func mentions(_ name: [String]) -> Bool {
            guard let first = name.first else { return false }
            if first == lead || first == words.first || addresses.contains(first) || addresses.contains(name.joined(separator: " ")) { return true }
            // Dictation can omit punctuation. A name at the end may be a vocative,
            // but “what did you hear from Alex?” usually refers to Alex.
            let length = words.last == first ? 1 : name.count
            guard length == 1 ? words.last == first : words.suffix(length).elementsEqual(name) else { return false }
            let before = words.dropLast(length).last ?? ""
            return !["about", "from", "for", "of", "to", "by", "with", "is"].contains(before)
        }
        guard !guests.contains(where: mentions) else { return false }
        return !requireName || mentions(MeetingTopic.normalized(name).split(separator: " ").map(String.init))
    }

    private static func isRedirected(_ text: String) -> Bool {
        let padded = " " + text + " "
        // A third party can be the subject of a question directed at you. Keep
        // explicit invitations, transfers and questions for the rest of the group out.
        for person in ["other person", "anyone else", "someone else"] where padded.contains(" " + person + " ") {
            let subject = padded.replacingOccurrences(of: " the other person ", with: " other person ")
            let lead = subject.split(separator: " ").drop { leadIns.contains(String($0)) }.joined(separator: " ")
            if (lead + " ").hasPrefix(person + " ") { return true }
            if ["can", "could", "would", "will", "is", "should", "let", "have", "for"].contains(where: {
                subject.contains(" " + $0 + " " + person + " ")
            }) { return true }
            if subject.contains(" ask " + person + " "), !subject.contains(" you ask " + person + " ") { return true }
            // In “Does anyone else want to explain…”, explain belongs to the invitation.
            // Look for an instruction to the listener before the third party is mentioned.
            let prefix = subject.components(separatedBy: " " + person + " ").first ?? ""
            let direct = ["you", "tell me", "describe", "explain", "walk me", "give me"].contains {
                (prefix + " ").contains(" " + $0 + " ")
            }
            if !direct { return true }
        }
        return ["everyone else", "everybody", "the whole team", "never mind",
                "ignore that", "do not need", "you all", "don t ask", "do not ask", "skip the question",
                "they asked", "she asked", "he asked", "they said", "she said", "he said", "i said", "i asked", "someone said",
                "she told me", "he told me", "just ignore"].contains { padded.contains(" " + $0 + " ") }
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
        let words = " " + MeetingTopic.normalized(text) + " "
        guard !isRedirected(words), !text.contains("?") else { return false }
        return ["no one owns", "nobody owns", "still need an owner", "haven t decided", "have not decided", "no deadline",
                "to be determined", "still unclear", "still a blocker", "we re blocked", "we are blocked", "no decision yet",
                "we don t know who", "we don t know when", "we need to decide"].contains {
            words.contains(" " + $0 + " ")
        }
    }
}
