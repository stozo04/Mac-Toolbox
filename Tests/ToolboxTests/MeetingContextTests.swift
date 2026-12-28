import XCTest
@testable import Toolbox

final class MeetingContextTests: XCTestCase {
    private let alpha = MeetingContext(.interview, "Acorn")
    private let beta = MeetingContext(.interview, "Birch")
    private let project = MeetingContext(.work, "Acorn")

    @MainActor func testUserCreatedGroupsSurviveWithoutMeetingsAndStaySeparateByType() async throws {
        let files = try meetingFiles()
        let model = MeetingModel(files: files)
        await model.open(registerQuit: false)
        let groups = model.library.groups
        XCTAssertFalse(groups.create(.general))
        XCTAssertFalse(groups.create(.init(.interview, "  ")))
        XCTAssertFalse(groups.create(.init(.work, String(repeating: "a", count: 81))))
        XCTAssertTrue(groups.create(alpha))
        XCTAssertTrue(groups.create(.init(.interview, "   acorn ")))
        XCTAssertTrue(groups.create(project))
        XCTAssertTrue(groups.create(beta))
        XCTAssertEqual(groups.created, [alpha, project, beta])
        XCTAssertTrue(model.library.history.isEmpty)
        let next = MeetingModel(files: files)
        await next.open(registerQuit: false)
        XCTAssertEqual(Set(next.groups), [alpha, project, beta])
        XCTAssertEqual(next.groups.count, 3)
        XCTAssertEqual(MeetingContext.suggestion("Acorn", groups: next.groups), .general)
        XCTAssertTrue(next.sharePractice)
        next.sharePractice = false
        next.selectContext(beta)
        next.selectContext(project)
        XCTAssertFalse(next.sharePractice)
        XCTAssertTrue(next.shareSources)
        XCTAssertNil(next.coach.materials)
    }

    @MainActor func testWhenOnlyTheSecondHalfIsSavedItCanStillGroundAnApprovedRewrite() async throws {
        let model = MeetingModel(files: try meetingFiles())
        await model.open(registerQuit: false)
        let reason = MeetingReference(title: "Motivation", question: "Why this role?", text: "A broader focus.", source: "Practice", company: alpha.name)
        model.references.save(reason)
        let prompt = "Tell me about yourself and what made you apply today?"
        func matches(_ group: MeetingContext) -> [MeetingReference] {
            model.references.examples(for: prompt, first: nil, prep: .hr, context: group)
        }
        XCTAssertEqual(matches(alpha), [reason])
        XCTAssertTrue(matches(.interview).isEmpty)
        XCTAssertTrue(matches(beta).isEmpty)
        XCTAssertTrue(matches(project).isEmpty)
    }

    @MainActor func testNaturalIntroductionsHaveASavedAnswerWithoutBypassingSpeakerOrGroupChecks() async throws {
        let model = MeetingModel(files: try meetingFiles())
        await model.open(registerQuit: false)
        let saved = MeetingReference(title: "Introduction", question: "Tell me about yourself.", text: "I build apps.", source: "Practice")
        model.references.save(saved)
        let coach = model.coach
        coach.mode = .both
        coach.automatic = true
        let followUp = "tell me about yourself and what drew you to this role"
        func offer(_ prompt: String, group: Bool = false, overlap: Bool = false) {
            coach.clear()
            let turn = MeetingTurn(text: prompt, final: true, offset: 1, sequence: 1, track: .system, speaker: 1, overlap: overlap)
            coach.autoSuggest(turn, name: "Sam", invite: nil, profile: [], speechEnd: nil, started: coach.enabledAt, group: group)
        }
        for prompt in ["Okay, tell me a little bit about yourself and why this role?", "Introduce yourself and why this role?",
                       "First HR question. Could you tell us about yourself and what brings you here?", "Great. " + followUp,
                       "Tell me about yourself. What attracted you to this position?", "Walk me through your background and why this role?"] {
            offer(prompt)
            XCTAssertEqual(coach.reference, saved, prompt)
            XCTAssertNil(coach.online, "A saved answer without approved sources remains local.")
        }
        for prefix in ["They asked ", "Someone said ", "Never mind ", "Don't ask ", "Skip the question "] {
            offer(prefix + followUp)
            XCTAssertNil(coach.reference, prefix)
            XCTAssertNil(coach.online, prefix)
        }
        offer("First HR question " + followUp, group: true)
        XCTAssertNil(coach.anchor)
        offer(followUp, overlap: true)
        XCTAssertNil(coach.anchor)
        XCTAssertEqual(MeetingQuestion.route("First question, Alex, " + followUp, name: "Sam", others: ["Alex"],
                                             group: false, remote: true, overlap: false), .skip)
        let index = MeetingReferenceIndex([saved])
        XCTAssertNil(index.match(followUp, items: [saved], prep: .coding))
        XCTAssertNil(index.match(followUp, items: [saved], prep: .both, context: project))
        XCTAssertNil(index.match("Tell me about yourself without using that example.", items: [saved], prep: .both))
        XCTAssertNil(index.match("Tell me about yourself and then skip the last part.", items: [saved], prep: .both))
    }

    private func practice(_ group: String?, text: String) -> MeetingReference {
        MeetingReference(title: "Motivation", question: "Why this role?", text: text, source: "Private file name", company: group)
    }

    func testMatchingIsScopedBeforeRankingAndDoesNotGuessFromAnAmbiguousCompany() {
        let a = practice("Acorn", text: "First")
        let b = practice("Birch", text: "Second")
        let shared = practice(nil, text: "Shared")
        let items = [a, b, shared]
        let index = MeetingReferenceIndex(items)
        func find(_ context: MeetingContext) -> UUID? {
            index.match("Why this role?", items: items, prep: .hr, context: context)
        }
        XCTAssertEqual(find(alpha), a.id)
        XCTAssertEqual(find(.init(.interview, "  ACORN  ")), a.id)
        XCTAssertEqual(find(beta), b.id)
        XCTAssertEqual(find(.interview), shared.id)
        XCTAssertNil(find(project))
        XCTAssertNil(find(.general))
        let groups = [alpha, beta, project]
        XCTAssertEqual(MeetingContext.suggestion("Birch · interview round two", groups: groups), beta)
        XCTAssertEqual(MeetingContext.suggestion("Acorn interview", groups: groups), .interview)
        XCTAssertEqual(MeetingContext.suggestion("Birchwood planning", groups: groups), .general)
        XCTAssertEqual(MeetingContext.suggestion("Birch or Acorn", groups: groups), .general)
    }

    @MainActor func testCompanyCaseVariantsProduceOneSourceChoiceAndOneCalendarMatch() async throws {
        let model = MeetingModel(files: try meetingFiles())
        await model.open(registerQuit: false)
        model.references.save(practice("Acorn", text: "Answer"))
        model.sources.save(.init(topic: "Situation", fact: "Reviewed", origin: "Test", question: "Which role?", company: "ACORN"))
        model.selectContext(.init(.interview, "acorn"))
        XCTAssertEqual(model.groups, [alpha])
        XCTAssertEqual(MeetingContext.suggestion("Acorn · next round", groups: model.groups), alpha)
    }

    func testWantingToMoveIsSeparateFromJobDutiesAndUnsupportedEmploymentQuestions() {
        let duties = MeetingReference(title: "Current work", question: "Describe your main responsibilities.",
                                      alternatives: ["Tell me about your current job."], text: "I teach.", source: "Example")
        let change = MeetingReference(title: "Opportunity", question: "Why leave the school?",
                                      alternatives: ["What do you hope to find next?"], text: "I hope to coach.", source: "Example")
        let items = [duties, change]
        let index = MeetingReferenceIndex(items)
        func candidates(_ text: String) -> [UUID] {
            index.related(text, items: items, prep: .both, context: .interview).map(\.id)
        }
        XCTAssertEqual(candidates("What are you hoping to find that your current employer can’t offer?"), [change.id])
        XCTAssertEqual(candidates("What fills a normal day at your current job?"), [duties.id])
        for prompt in ["Who is your manager at your current employer?", "What is the salary band for your current position?",
                       "What compensation do you need in the next role?", "What is your availability to start a new role?",
                       "When are you leaving your house?"] {
            XCTAssertTrue(candidates(prompt).isEmpty, prompt)
            XCTAssertNil(index.match(prompt, items: items, prep: .both), prompt)
        }
    }

    func testDurationWordsAloneDoNotQualifyAnUnrelatedSource() {
        let years = MeetingReference(title: "Experience", question: "How many years have you taught music?",
                                     text: "I have been developing products for years.", source: "Fixture")
        let index = MeetingReferenceIndex([years])
        let question = "How many years have you lived in this city?"
        XCTAssertTrue(index.related(question, items: [years], prep: .both, context: .interview).isEmpty)
        XCTAssertNil(index.match(question, items: [years], prep: .both, context: .interview))
        XCTAssertEqual(index.match(years.question, items: [years], prep: .both, context: .interview), years.id)
    }

    func testTwoCluesMayComeFromDifferentPhrasingsOfTheSameEligibleAnswer() {
        let education = MeetingReference(title: "School", question: "Where did you go to college?",
                                         alternatives: ["What did you study?"], text: "I studied physics.", source: "Fixture")
        var other = education
        other.company = beta.name
        let prompt = "Which subject did you study at college?"
        let index = MeetingReferenceIndex([education])
        XCTAssertNil(index.match(prompt, items: [education], prep: .both))
        XCTAssertEqual(index.related(prompt, items: [education], prep: .both, context: alpha), [education])
        XCTAssertTrue(MeetingReferenceIndex([other]).related(prompt, items: [other], prep: .both, context: alpha).isEmpty)

        let first = MeetingReference(title: "School", question: education.question, text: "One", source: "Fixture")
        let second = MeetingReference(title: "Major", question: "What did you study?", text: "Two", source: "Fixture")
        let separate = [first, second]
        XCTAssertTrue(MeetingReferenceIndex(separate).related(prompt, items: separate, prep: .both, context: alpha).isEmpty)
    }

    func testHelpingAnEngineerGrowDoesNotSelectATeamExpansionExample() {
        let coaching = MeetingReference(title: "Mentoring", question: "How have you mentored engineers?",
                                        text: "We paired.", source: "Fixture")
        let hiring = MeetingReference(title: "Hiring", question: "Describe a team you helped grow.",
                                      text: "We recruited a designer.", source: "Fixture")
        let items = [coaching, hiring]
        let index = MeetingReferenceIndex(items)
        let prompt = "When have you helped another engineer grow as a developer?"
        XCTAssertEqual(index.related(prompt, items: items, prep: .both, context: alpha), [coaching])
        XCTAssertTrue(index.related(prompt, items: items, prep: .both, context: .work).isEmpty)
    }

    func testAddedSubjectIsNotLostWhenLookingUpAGeneralQuestion() {
        let general = MeetingReference(title: "Personal projects", question: "What do you build outside of work?",
                                       text: "I built a clock.", source: "Test")
        let project = MeetingReference(title: "Garden", question: "Tell me about your garden planner.",
                                       alternatives: ["What is a personal project you built?"], text: "I built a garden planner.", source: "Test")
        let items = [general, project]
        let index = MeetingReferenceIndex(items)
        let question = "Could you tell us about the garden you built outside of work?"
        XCTAssertNil(index.match(question, items: items, prep: .both))
        XCTAssertEqual(index.related(question, items: items, prep: .both, context: .interview), [project])
        XCTAssertTrue(index.related(question, items: items, prep: .both, context: .work).isEmpty)
    }

    func testPreambleParaphrasesAndNegativeCases() {
        let example = MeetingReference(title: "Debugging", question: "Tell me about a difficult kiosk problem you solved.",
                                       text: "I traced a stale image.", source: "Rehearsal")
        let index = MeetingReferenceIndex([example])
        func matches(_ text: String) -> Bool { index.match(text, items: [example], prep: .both) == example.id }
        XCTAssertTrue(matches("Okay, first round quick answers. Tell me about a difficult kiosk problem you solved."))
        XCTAssertTrue(matches("Could you describe a challenging kiosk issue you resolved?"))
        XCTAssertFalse(matches("Tell me about a difficult kiosk problem you did not solve."))
        XCTAssertFalse(matches("Tell me about a difficult kiosk issue involving 20 servers."))
        XCTAssertFalse(matches("Tell me about a deadline."))
        for prefix in ["They asked", "Never mind", "Don't ask", "I said", "Just ignore", "She told me"] {
            XCTAssertFalse(matches(prefix + " " + example.question), prefix)
        }
    }

    @MainActor func testSharedPracticeShowsInAllModesAndOnlyLinksConsecutiveSameSpeakerQuestions() async throws {
        let model = MeetingModel(files: try meetingFiles())
        await model.open(registerQuit: false)
        let entry = MeetingReference(title: "Example", question: "Tell me about a project that fell behind.",
                                     text: "A dependency arrived late.", source: "Practice")
        let detail = MeetingReference(title: "Follow-up", question: entry.question + " What did you own?",
                                      text: "I coordinated the release.", source: "Practice")
        model.references.save(entry)
        model.references.save(detail)
        let coach = model.coach
        let first = MeetingTurn(text: "Quick round first question tell me about a project that fell behind",
                                final: true, offset: 2, sequence: 7, track: .system, speaker: 1)
        let second = MeetingTurn(text: "What did you own?", final: true, offset: 6, sequence: 8, track: .system, speaker: 1)
        func offer(_ turn: MeetingTurn, group: Bool = false) {
            coach.autoSuggest(turn, name: "Dana", invite: nil, profile: [], speechEnd: nil, started: coach.enabledAt, group: group)
        }
        for mode in MeetingMode.allCases {
            coach.mode = mode
            coach.automatic = true
            offer(first)
            XCTAssertEqual(coach.reference, entry)
            offer(second)
            XCTAssertEqual(coach.reference, detail)
            XCTAssertEqual(coach.advice(for: first.id)?.reference, entry)
            XCTAssertNil(coach.online)
            XCTAssertNil(coach.local)
            coach.clear()
        }
        for change in ["speaker", "pause", "gap", "expired", "group", "edited", "different", "overlap"] {
            var turn = second
            coach.automatic = true
            offer(first)
            switch change {
            case "speaker": turn.speaker = 2
            case "pause": coach.cancel()
            case "gap": turn.sequence += 1
            case "expired": turn.offset = 40
            case "edited": model.references.save(practice("Another", text: "Different note"))
            case "different": turn.text = "What are your salary expectations?"
            case "overlap": turn.overlap = true
            default: break
            }
            offer(turn, group: change == "group")
            XCTAssertNil(coach.advice(for: turn.id)?.reference, change)
            coach.clear()
        }
    }

    @MainActor func testHistoryGroupsRecoverAcrossRelaunchAndNewWritesWithoutEditingImportedFiles() async throws {
        let files = try meetingFiles()
        let archive = MeetingArchive(files, settings: .init())
        let records = (1...6).map { n in
            MeetingRecord(title: "Round \(n)", notes: "Discussed delivery slot \(n)", status: "complete", input: "Demo", model: "Demo")
        }
        try await archive.importRecords(records)
        let library = MeetingLibrary(files, performance: .init())
        await library.open()
        let first = try XCTUnwrap(records.first)
        let url = files.fallback.appendingPathComponent(first.id + ".json")
        let bytes = try Data(contentsOf: url)
        for (record, context) in zip(records, [alpha, alpha, alpha, beta, beta, project]) {
            library.assign(context, to: try XCTUnwrap(library.snapshot(for: record)))
        }
        XCTAssertEqual(try Data(contentsOf: url), bytes)
        let relaunched = MeetingLibrary(files, performance: .init())
        await relaunched.open()
        XCTAssertEqual(relaunched.rounds(in: alpha).count, 3)
        XCTAssertEqual(relaunched.rounds(in: beta).count, 2)
        XCTAssertEqual(relaunched.rounds(in: project).count, 1)
        XCTAssertTrue(relaunched.rounds(in: .general).isEmpty)
        XCTAssertTrue(relaunched.rounds(in: .interview).isEmpty)
        try (bytes + Data(" ".utf8)).write(to: url)
        await relaunched.reload()
        XCTAssertEqual(relaunched.rounds(in: alpha).count, 2)
        relaunched.begin(invite: nil, replay: false, context: project)
        await relaunched.finish(failed: false)
        let item = try XCTUnwrap(relaunched.record)
        relaunched.saveNotes(.init(text: "New notes", turns: 0, source: nil), for: item.id)
        await relaunched.flush()
        relaunched.newDraft()
        await relaunched.flush()
        let final = MeetingLibrary(files, performance: .init())
        await final.open()
        XCTAssertEqual(final.rounds(in: project).count, 2)
        XCTAssertEqual(final.rounds(in: beta).count, 2)
    }

    func testRecapsPreferTheMostRecentRoundAndIgnoreUnrelatedNotesWithGenericTerms() {
        let latest = MeetingRecord(title: "New", notes: "Ship Friday", startedAt: "2026-03-04T12:00:00Z", status: "complete", input: "Mic", model: "Fixture")
        let older = MeetingRecord(title: "Old", notes: "Meeting about a private compensation plan", startedAt: "2026-03-03T12:00:00Z",
                                  status: "complete", input: "Mic", model: "Fixture")
        let index = MeetingRoundIndex([older, latest])
        XCTAssertEqual(index.matching("Can you recap our last meeting?").map(\.text), ["Ship Friday"])
        XCTAssertTrue(index.matching("Do you have a delivery plan?").isEmpty)
        XCTAssertTrue(index.matching("What did we discuss about compensation in the previous meeting?").isEmpty)
        XCTAssertEqual(index.matching("Did we agree on a compensation plan?").map(\.text), [older.notes])
        XCTAssertFalse(MeetingContext.interview.includes(round: .interview))
        XCTAssertFalse(MeetingContext.work.includes(round: .work))
        for prompt in ["Are these projects live?", "Is this in production?", "Any questions?", "Who owns the release?"] {
            XCTAssertEqual(MeetingQuestion.route(prompt, name: "", others: [], group: false, remote: true, overlap: false), .assistant)
        }
    }

    func testRecallAcrossRoundsUsesNewestFirstAndDoesNotGuessMissingTopics() {
        let first = MeetingRecord(title: "First", notes: "Release schedule and onboarding", startedAt: "2026-03-01T12:00:00Z",
                                  status: "complete", input: "Mic", model: "Test")
        let second = MeetingRecord(title: "Second", notes: "Regional support rotation", startedAt: "2026-03-02T12:00:00Z",
                                   status: "complete", input: "Mic", model: "Test")
        let third = MeetingRecord(title: "Third", notes: "Release plan clarification", startedAt: "2026-03-03T12:00:00Z",
                                  status: "complete", input: "Mic", model: "Test")
        let rounds = MeetingRoundIndex([second, first, third])
        func lookup(_ prompt: String) -> [String] { rounds.matching(prompt).map(\.text) }
        for prompt in ["What did we cover in earlier rounds?", "What have we discussed in previous interviews?",
                       "Can you recap all three rounds?", "What have you learned from our past interviews?",
                       "What came up in our 3 previous meetings?"] {
            XCTAssertEqual(lookup(prompt), [third.notes, second.notes, first.notes], prompt)
        }
        XCTAssertEqual(lookup("Can you recap the last round?"), [third.notes])
        XCTAssertEqual(lookup("Can you recap the last two rounds?"), [third.notes, second.notes])
        XCTAssertEqual(lookup("Can you recap the first 2 rounds?"), [second.notes, first.notes])
        XCTAssertEqual(lookup("What did we cover in our first interview?"), [first.notes])
        XCTAssertTrue(lookup("What did we discuss about onboarding in the last two rounds?").isEmpty)
        XCTAssertTrue(lookup("What did we discuss about onboarding in round three?").isEmpty)
        XCTAssertTrue(lookup("What did we cover in the second and third rounds?").isEmpty)
        XCTAssertEqual(lookup("What did we decide about onboarding in previous rounds?"), [first.notes])
        XCTAssertEqual(lookup("What did we agree about support in the second round?"), [second.notes])
        XCTAssertTrue(lookup("What did we agree about support in the last round?").isEmpty)
        XCTAssertEqual(lookup("What did we cover about the release in our earlier meetings?"), [third.notes, first.notes])
        for prompt in ["What did we decide about onboarding in the last round?", "What did we discuss about salaries in previous rounds?",
                       "What did we cover in previous meetings about HR?", "What did we discuss about overtime last time?"] {
            XCTAssertTrue(lookup(prompt).isEmpty, prompt)
        }
    }

    @MainActor func testHistoryAndRecapsCompareInstantsAcrossTimeZones() async throws {
        let earlier = MeetingRecord(title: "Morning", notes: "Reviewed the roadmap", startedAt: "2026-04-01T13:00:00+02:00",
                                    status: "complete", input: "Mic", model: "Test")
        let later = MeetingRecord(title: "Noon", notes: "Approved the roadmap", startedAt: "2026-04-01T12:00:00Z",
                                  status: "complete", input: "Mic", model: "Test")
        let archive = MeetingArchive(try meetingFiles(), settings: .init())
        try await archive.importRecords([earlier, later])
        let records = try await archive.history().records
        XCTAssertEqual(records.map(\.id), [later.id, earlier.id])
        let index = MeetingRoundIndex([earlier, later])
        XCTAssertEqual(index.matching("Can you recap the last meeting?").map(\.text), [later.notes])
        XCTAssertEqual(index.matching("What did we discuss in the first meeting?").map(\.text), [earlier.notes])
    }

    @MainActor func testInterruptedDestinationKeepsTheChosenProjectAfterRecoveryAndRestart() async throws {
        let files = try meetingFiles()
        let live = files.root.appendingPathComponent("external", isDirectory: true)
        let unplugged = files.root.appendingPathComponent("unplugged", isDirectory: true)
        try MeetingFiles.create(live)
        try files.store(MeetingSettings(folder: live.path), in: "settings.json")
        let library = MeetingLibrary(files, performance: .init())
        await library.open()
        library.begin(invite: nil, replay: false, context: project)
        await library.flush()
        try FileManager.default.moveItem(at: live, to: unplugged)
        library.receive(.init(track: .system, text: "Shipping next week.", final: true, offset: 2))
        await library.finish(failed: false)
        XCTAssertEqual(library.pending, 1)
        XCTAssertTrue(library.rounds(in: project).isEmpty)
        try FileManager.default.moveItem(at: unplugged, to: live)
        await library.retrySave()
        XCTAssertTrue(library.saved)
        let reopened = MeetingLibrary(files, performance: .init())
        await reopened.open()
        XCTAssertEqual(reopened.rounds(in: project).count, 1)
        XCTAssertTrue(reopened.rounds(in: alpha).isEmpty)
    }

    func testWithheldReplySaysWhichCheckFailed() {
        let source = MeetingExcerpt(kind: .practice, label: "Example", text: "I designed a small proof of concept for 3 teams.")
        let replies: [(String, MeetingResponses.Rejection)] = [
            ("I designed it.", .noLabel), ("D1|", .emptyAnswer), ("D1|I did it.|Another response", .secondLabel),
            ("IDEA|Explain your goal.", .personalIdea), ("D1,D1|I designed it.", .sourceList), ("D2|I designed it.", .unknownSource),
            ("F1|I designed it.", .unknownSource), ("D1|" + String(repeating: "a", count: 1_501), .tooLong),
            ("D1|I designed it for 12 teams.", .unsupportedNumber)
        ]
        for (reply, reason) in replies {
            XCTAssertThrowsError(try MeetingResponses.review(reply, facts: [], engine: "ChatGPT", drafts: [source])) {
                XCTAssertEqual($0 as? MeetingResponses.Rejection, reason)
            }
        }
    }

    func testDraftKeepsAdaptedTextButRejectsMissingSourcesAndInventedNumbers() {
        let source = MeetingExcerpt(kind: .practice, label: "Example", text: "I designed a small proof of concept for 3 teams.")
        func parse(_ answer: String) -> MeetingSuggestion? {
            MeetingResponses.parse(answer, facts: [], engine: "ChatGPT", drafts: [source])
        }
        let answer = parse("D1|I designed a prototype for 3 teams.")
        XCTAssertEqual(answer?.text, "I designed a prototype for 3 teams.")
        XCTAssertEqual(answer?.origin, "ChatGPT draft · Example")
        XCTAssertNil(answer?.evidence)
        XCTAssertNil(parse("D2|I designed a prototype."))
        XCTAssertNil(parse("D1|I designed a prototype for 12 teams."))
        XCTAssertNil(parse("D1|I did it.|Another response"))
        XCTAssertNil(MeetingResponses.parse("D1|Invented", facts: [], engine: "ChatGPT"))
        XCTAssertEqual(parse("UNKNOWN|Unknown outcome")?.abstained, true)
    }
}
