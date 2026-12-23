import XCTest
@testable import Toolbox

final class MeetingReferenceTests: XCTestCase {
    private var sample: MeetingReference {
        MeetingReference(title: "A rehearsal", question: "How do you handle competing priorities?",
                         alternatives: ["How do you resolve priority conflicts?"],
                         text: "Unverified practice example 9F17. Do not make this a claim.", source: "Practice notes")
    }

    func testLookupUsesQuestionsAndRespectsSelectedPackAndAmbiguity() {
        var other = sample
        other.id = UUID()
        other.alternatives = []
        other.text = "Another idea"
        let item = sample
        let index = MeetingReferenceIndex([item, other])
        XCTAssertEqual(index.match("How do you resolve priority conflicts", items: [item, other], prep: .hr), item.id)
        XCTAssertEqual(index.match("Could you explain how you handle competing priorities?", items: [item], prep: .hr), item.id)
        XCTAssertNil(index.match(item.question, items: [item, other], prep: .both))
        XCTAssertNil(index.match(item.question, items: [item], prep: .coding))
        XCTAssertNil(index.match(item.question, items: [item], prep: .none))
        XCTAssertNil(index.match(item.text, items: [item], prep: .both))
        XCTAssertNil(index.match("What’s the exact salary for competing priorities?", items: [item], prep: .both))
        XCTAssertNil(index.match("Can you tell me about the product launch?", items: [item], prep: .both))
    }

    func testSpokenTechnologyTermsMatchOnlyEquivalentSpellings() {
        let saved = MeetingReference(title: "Technology", question: "Can you tell me which front end frameworks you used with dot net?",
                                     text: "A saved answer", source: "Fixture", coding: true)
        let index = MeetingReferenceIndex([saved])
        for question in ["Can you tell me which front-end frameworks you used with .NET?",
                         "Tell me which frontend frameworks you used with dotnet?"] {
            XCTAssertEqual(index.match(question, items: [saved], prep: .coding), saved.id)
            XCTAssertNil(index.match(question, items: [saved], prep: .hr))
        }
        for change in ["back-end frameworks", "front-end frameworks you never", "front-end frameworks in C#"] {
            let other = "Tell me which \(change) you used with .NET"
            XCTAssertNil(index.match(other, items: [saved], prep: .both))
        }
        XCTAssertNotEqual(MeetingReferenceIndex.key("What is example.net?"), MeetingReferenceIndex.key("What is example dot net?"))
    }

    func testHomophoneInDelayQuestionNeedsAnOtherwiseExactMatch() {
        let question = "What caused the wait in the ticket sync and how did you fix it?"
        let saved = MeetingReference(title: "Delay", question: question, text: "A saved example", source: "Fixture", company: "Birch")
        let heard = question.replacingOccurrences(of: "wait", with: "weight")
        let index = MeetingReferenceIndex([saved])
        let group = MeetingContext(.interview, "Birch")
        XCTAssertEqual(index.match(heard, items: [saved], prep: .both, context: group), saved.id)
        XCTAssertNil(index.match(heard, items: [saved], prep: .both, context: .interview))
        XCTAssertNil(index.match(heard, items: [saved], prep: .both, context: .init(.work, "Birch")))
        XCTAssertNil(index.match(heard.replacingOccurrences(of: "did you", with: "did you not"), items: [saved], prep: .both, context: group))
        XCTAssertNil(index.match(heard.replacingOccurrences(of: "ticket", with: "unrelated"), items: [saved], prep: .both, context: group))
        var literal = MeetingReference(title: "Actual weight", question: heard, text: "Other meaning", source: "Fixture", company: "Birch")
        XCTAssertEqual(MeetingReferenceIndex([saved, literal]).match(heard, items: [saved, literal], prep: .both, context: group), literal.id)
        literal.question = question
        XCTAssertNil(MeetingReferenceIndex([saved, literal]).match(heard, items: [saved, literal], prep: .both, context: group))
    }

    func testModelWeightsAreNotDelays() {
        let original = "How did you choose the wait for the model in the ticket sync?"
        let saved = MeetingReference(title: "Timing", question: original, text: "A saved example", source: "Fixture")
        XCTAssertNil(MeetingReferenceIndex([saved]).match(original.replacingOccurrences(of: "wait", with: "weight"), items: [saved], prep: .hr))
    }

    func testScreenshotImportReadsEachDistinctFileOnceAndLeavesOriginalsUntouched() throws {
        let root = try meetingFiles().root
        let a = root.appendingPathComponent("first.png")
        let b = root.appendingPathComponent("duplicate.png")
        let c = root.appendingPathComponent("empty.png")
        let unreadable = root.appendingPathComponent("link.png")
        let bytes = Data("Fictional image fixture".utf8)
        try bytes.write(to: a)
        try bytes.write(to: b)
        try Data().write(to: c)
        try FileManager.default.createSymbolicLink(at: unreadable, withDestinationURL: a)
        var calls = [URL]()
        let result = try MeetingReferenceImport.load([a, b, c, unreadable]) { url in
            calls.append(url)
            return url == a ? self.sample.text : ""
        }
        XCTAssertEqual(calls, [a, c])
        XCTAssertEqual(result.screenshots, 2)
        XCTAssertEqual(result.duplicates, 1)
        XCTAssertEqual(result.unreadable, 2)
        XCTAssertEqual(result.items.count, 1)
        let item = try XCTUnwrap(result.items.first)
        XCTAssertEqual(item.source, a.lastPathComponent)
        XCTAssertEqual(item.question, "")
        XCTAssertEqual(item.text, sample.text)
        XCTAssertEqual(try Data(contentsOf: a), bytes)
        XCTAssertEqual(try Data(contentsOf: b), bytes)
        XCTAssertThrowsError(try MeetingReferenceImport.load(Array(repeating: a, count: 41)))
    }

    @MainActor func testReviewAndRestartKeepPracticeSeparateFromShareableFacts() async throws {
        let files = try meetingFiles()
        let item = sample
        let pack = MeetingReferencePack(items: [item])
        let path = files.root.appendingPathComponent("sample.json")
        let bytes = try JSONEncoder().encode(pack)
        try bytes.write(to: path)
        XCTAssertThrowsError(try MeetingSourceImport.load(path))
        let model = MeetingModel(files: files)
        await model.open(registerQuit: false)
        let library = model.references
        await library.preview([path])
        XCTAssertEqual(library.pending, [item])
        XCTAssertEqual(model.performance.stats[.practiceImport]?.count, 1)
        XCTAssertNil(model.performance.stats[.references])
        XCTAssertTrue(library.items.isEmpty)
        XCTAssertNil(library.match(item.question, prep: .both))
        library.dismissPreview()
        XCTAssertTrue(library.items.isEmpty)
        await library.preview([path])
        library.addAll()
        XCTAssertTrue(library.pending.isEmpty)
        XCTAssertEqual(library.items, [item])
        await library.preview([path])
        XCTAssertTrue(library.pending.isEmpty)
        let second = MeetingModel(files: files)
        await second.open(registerQuit: false)
        XCTAssertEqual(second.references.items, [item])
        XCTAssertTrue(second.sources.facts.isEmpty)
        XCTAssertTrue(second.coach.shared.isEmpty)
        XCTAssertEqual(second.cards.count, 12)
        let saved = files.root.appendingPathComponent("interview-practice.json")
        let attrs = try FileManager.default.attributesOfItem(atPath: saved.path)
        XCTAssertEqual(attrs[.posixPermissions] as? Int, 0o600)
        XCTAssertEqual(try Data(contentsOf: path), bytes)
    }

    @MainActor func testLocalExcerptNeverEntersCloudContextOrTheReuseField() async throws {
        let model = MeetingModel(files: try meetingFiles())
        await model.open(registerQuit: false)
        let entry = sample
        model.references.save(entry)
        let coach = model.coach
        let heard = "How do you resolve priority conflicts"
        for mode in [MeetingMode.local, .both, .chatGPT] {
            coach.mode = mode
            coach.ask(heard, profile: model.sources.facts)
            XCTAssertEqual(coach.reference, entry)
            XCTAssertEqual(coach.last, heard)
            XCTAssertEqual(coach.input, "")
            XCTAssertNil(coach.local)
            XCTAssertEqual(coach.online?.failed, mode.onlineEnabled ? true : nil)
            let question = MeetingQuestion(heard, prep: .both, profile: model.sources.facts)
            let context = try MeetingResponses.context(question.text, facts: question.facts)
            XCTAssertFalse(context.contains("9F17"))
            XCTAssertFalse(context.contains(entry.source))
            XCTAssertFalse(context.contains(entry.question))
        }
        coach.mode = .local
        coach.ask(heard, profile: [])
        XCTAssertEqual(coach.reference?.id, entry.id)
        model.setAssistant(false)
        XCTAssertNil(coach.reference)
        model.setAssistant(true)
        XCTAssertNil(coach.reference)
        coach.ask(heard, profile: [])
        model.references.remove(entry)
        XCTAssertNil(coach.reference)
    }

    @MainActor func testLivePracticeShowsOnlyOnDirectedFinalSpeechAfterEnabling() async throws {
        let model = MeetingModel(files: try meetingFiles())
        await model.open(registerQuit: false)
        let entry = sample
        model.references.save(entry)
        let coach = model.coach
        coach.automatic = true
        var turn = MeetingTurn(text: entry.question, final: false, offset: 0, sequence: 0, track: .system)
        func offer(_ speech: MeetingTurn, before: Double = 0) {
            coach.autoSuggest(speech, name: "", invite: nil, profile: [], speechEnd: nil, started: coach.enabledAt - before)
        }
        offer(turn)
        XCTAssertNil(coach.reference)
        turn.final = true
        offer(turn, before: 100)
        XCTAssertNil(coach.reference)
        turn.overlap = true
        offer(turn)
        XCTAssertNil(coach.reference)
        turn.overlap = false
        offer(turn)
        XCTAssertEqual(coach.reference, entry)
        coach.mode = .both
        XCTAssertNil(coach.reference)
        XCTAssertFalse(coach.automatic)
    }

    @MainActor func testShortWhyQuestionMatchesOnlySavedPracticeAndNeverStartsAReply() async throws {
        let model = MeetingModel(files: try meetingFiles())
        await model.open(registerQuit: false)
        var entry = sample
        entry.question = "Why Harbor and why move now?"
        entry.alternatives = ["Why Harbor?"]
        model.references.save(entry)
        let coach = model.coach
        let fact = MeetingFact(topic: "Move", fact: "Fictional shared example", origin: "Test", question: entry.question)
        coach.shared = [fact.id]
        coach.mode = .both
        coach.automatic = true
        for text in [entry.question, "Why Harbor"] {
            let turn = MeetingTurn(text: text, final: true, offset: 0, sequence: 1, track: .system)
            coach.autoSuggest(turn, name: "", invite: nil, profile: [fact], speechEnd: MeetingMetrics.now - 50, started: coach.enabledAt)
            XCTAssertEqual(coach.reference, entry)
            XCTAssertTrue(coach.last.isEmpty)
            XCTAssertNil(coach.local)
            XCTAssertNil(coach.online)
            XCTAssertNil(coach.pausedCloud)
        }
        XCTAssertEqual(model.performance.stats[.referenceEndToEnd]?.count, 2)
        XCTAssertNil(model.performance.stats[.localOpening])
        XCTAssertNil(model.performance.stats[.auth])
        XCTAssertEqual(coach.withheld, 0)
    }

    @MainActor func testShortWhyQuestionCannotBypassRecipientConsentOrAmbiguityChecks() async throws {
        let model = MeetingModel(files: try meetingFiles())
        await model.open(registerQuit: false)
        var entry = sample
        entry.question = "Why this role?"
        entry.alternatives = ["Why Sam?", "Why everyone else?", "Why anyone else?"]
        model.references.save(entry)
        let coach = model.coach
        let invite = MeetingInvite(id: "1", title: "Example", start: Date(), end: Date(), guests: ["Sam Reed"])
        func offer(_ text: String, group: Bool = false, overlap: Bool = false, before: Double = 0) {
            let turn = MeetingTurn(text: text, final: true, offset: 0, sequence: 1, track: .system, overlap: overlap)
            coach.autoSuggest(turn, name: "Jo", invite: invite, profile: [], speechEnd: nil, started: coach.enabledAt - before, group: group)
            XCTAssertNil(coach.reference)
            XCTAssertNil(coach.local)
            XCTAssertNil(coach.online)
        }
        offer(entry.question)
        coach.automatic = true
        offer(entry.question, group: true)
        offer(entry.question, overlap: true)
        offer(entry.question, before: 50)
        offer("Why Sam?")
        offer("Why anyone else?")
        offer("Why everyone else?")
        offer("Why the other role?")
        coach.mode = .chatGPT
        coach.automatic = true
        offer(entry.question, group: true)
        coach.mode = .local
        coach.automatic = true
        coach.prep = .coding
        offer(entry.question)
        coach.prep = .both
        var second = entry
        second.id = UUID()
        second.text = "Different answer to the same question"
        model.references.save(second)
        offer(entry.question)
        XCTAssertNil(model.performance.stats[.referenceEndToEnd])
    }

    @MainActor func testSpeechToReferenceMeasuresOnlySuccessfulSpokenMatches() async throws {
        let model = MeetingModel(files: try meetingFiles())
        await model.open(registerQuit: false)
        let entry = sample
        model.references.save(entry)
        let coach = model.coach
        coach.ask(entry.question, profile: [])
        XCTAssertEqual(coach.reference, entry)
        XCTAssertNil(model.performance.stats[.referenceEndToEnd])
        coach.ask("How would you merge overlapping intervals?", profile: [], speechEnd: MeetingMetrics.now - 100, automatic: true)
        XCTAssertNil(coach.reference)
        XCTAssertNil(model.performance.stats[.referenceEndToEnd])
        let end = MeetingMetrics.now - 280
        coach.enableAtStart(end - 1_000)
        let speech = MeetingTurn(text: entry.question, final: true, offset: 0, sequence: 1, track: .system)
        coach.autoSuggest(speech, name: "", invite: nil, profile: [], speechEnd: end, started: coach.enabledAt)
        let stats = try XCTUnwrap(model.performance.stats[.referenceEndToEnd])
        XCTAssertEqual(stats.count, 1)
        XCTAssertGreaterThanOrEqual(stats.worst, 280)
        XCTAssertLessThanOrEqual(stats.worst, MeetingMetrics.elapsed(end))
        XCTAssertEqual(model.performance.stats[.references]?.count, 3)
        model.performance.begin()
        XCTAssertNil(model.performance.stats[.referenceEndToEnd])
    }

    @MainActor func testEditsClearOldPhrasingsAndUnreadableSaveIsPreserved() async throws {
        let files = try meetingFiles()
        let model = MeetingModel(files: files)
        await model.open(registerQuit: false)
        var first = sample
        model.references.save(first)
        let alternative = try XCTUnwrap(first.alternatives.first)
        XCTAssertEqual(model.references.match(alternative, prep: .hr), first.id)
        first.question = "What did you think of the workshop?"
        model.references.save(first)
        XCTAssertNil(model.references.match(alternative, prep: .hr))
        XCTAssertEqual(model.references.match(first.question, prep: .hr), first.id)
        let path = files.root.appendingPathComponent("interview-practice.json")
        let invalid = Data("Unreadable practice file".utf8)
        try invalid.write(to: path)
        let second = MeetingModel(files: files)
        await second.open(registerQuit: false)
        XCTAssertFalse(second.references.loaded)
        second.references.save(sample)
        XCTAssertEqual(try Data(contentsOf: path), invalid)
    }

    func testOppositeMeaningsAndDifferentCodeSymbolsNeverMatch() {
        for (original, changed) in [("Migrate from Java to Swift", "Migrate from Swift to Java"),
                                    ("Sort a list in ascending order", "Sort a list in descending order"),
                                    ("Can you implement this in C++?", "Can you implement this in C#?"),
                                    ("Do you use version 1.0?", "Do you use version 10?"),
                                    ("Do you support logging?", "Do you not support logging?")] {
            var item = sample
            item.question = original
            let index = MeetingReferenceIndex([item])
            XCTAssertNil(index.match(changed, items: [item], prep: .both))
            XCTAssertEqual(index.match("Alex, " + original, items: [item], prep: .both, name: "Alex"), item.id)
        }
    }

    func testImportSkipsAllConflictingVersionsAndKeepsNewIndependentItems() {
        var old = sample
        old.text = "Older example"
        var changed = old
        changed.text = "Newer example"
        let other = sample
        for incoming in [[old, changed, other], [changed, old, other]] {
            var batch = MeetingReferenceImport(items: incoming)
            batch.compare(to: [])
            XCTAssertEqual(batch.conflicts, 1)
            XCTAssertEqual(batch.items, [other])
        }
        var fromDisk = MeetingReferenceImport(items: [changed, other, other])
        fromDisk.compare(to: [old])
        XCTAssertEqual(fromDisk.conflicts, 1)
        XCTAssertEqual(fromDisk.duplicates, 1)
        XCTAssertEqual(fromDisk.items, [other])
    }

    @MainActor func testChangedAndReimportedReferencesNeverReplaceAShownAnswer() async throws {
        let model = MeetingModel(files: try meetingFiles())
        await model.open(registerQuit: false)
        var entry = sample
        model.references.save(entry)
        model.coach.ask(entry.question, profile: [])
        XCTAssertEqual(model.coach.reference, entry)
        entry.question = "How would you solve a different problem?"
        entry.text = "Different private draft."
        model.references.save(entry)
        XCTAssertNil(model.coach.reference)
        model.coach.ask(entry.question, profile: [])
        XCTAssertEqual(model.coach.reference?.text, entry.text)
        model.references.remove(entry)
        model.references.save(entry)
        XCTAssertNil(model.coach.reference)
    }

    @MainActor func testActualRequestBodyIncludesOnlyTheAskedQuestionAndSharedEvidence() async throws {
        let model = MeetingModel(files: try meetingFiles())
        await model.open(registerQuit: false)
        let entry = sample
        model.references.save(entry)
        let heard = "How do you resolve priority conflicts?"
        let publicFact = MeetingFact(topic: "TOPIC_ONLY_738", fact: "Shared evidence 915", origin: "SOURCE_ONLY_231", question: heard)
        let privateFact = MeetingFact(topic: "Local", fact: "Never transmit 261", origin: "Other", question: heard)
        let question = MeetingQuestion(heard, prep: .hr, profile: [publicFact, privateFact])
        XCTAssertEqual(question.facts.count, 2)
        XCTAssertEqual(model.references.match(heard, prep: .hr), entry.id)
        let input = MeetingCloudInput(question, sharing: [publicFact.id, entry.id])
        let request = try input.request(model: "sample", token: "synthetic")
        let encoded = try XCTUnwrap(request.httpBody)
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        let messages = try XCTUnwrap(payload["input"] as? [[String: String]])
        let sent = try XCTUnwrap(messages.first?["content"])
        let data = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(sent.utf8)) as? [String: Any])
        XCTAssertEqual(data["question"] as? String, heard)
        XCTAssertEqual(data["facts"] as? [[String: String]], [["id": "F1", "fact": publicFact.fact]])
        let body = try XCTUnwrap(String(data: encoded, encoding: .utf8))
        for hidden in [entry.question, entry.title, entry.text, entry.source, "9F17", privateFact.fact, publicFact.topic, publicFact.origin] {
            XCTAssertFalse(body.contains(hidden))
        }
    }

    func testValidationRejectsAmbiguousOrOversizedPacks() throws {
        let item = sample
        XCTAssertThrowsError(try MeetingReferencePack(items: [item, item]).validated())
        XCTAssertThrowsError(try MeetingReferencePack(format: "untrusted", items: [item]).validated())
        var tooLong = item
        tooLong.text = String(repeating: "a", count: 8_001)
        XCTAssertThrowsError(try tooLong.checked())
        var tooMany = item
        tooMany.alternatives = Array(repeating: "phrase", count: 13)
        XCTAssertThrowsError(try tooMany.checked())
    }
}
