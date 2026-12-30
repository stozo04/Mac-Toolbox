import XCTest
@testable import Toolbox

/// Exercise the real request builder and streaming UI state without network or recording.
final class MeetingSharingTests: XCTestCase {
    private let alpha = MeetingContext(.interview, "Acorn")
    private let beta = MeetingContext(.interview, "Birch")
    private let work = MeetingContext(.work, "Acorn")
    private let question = "Tell me about a delivery plan."
    private let followUp = "What did you own?"

    private func content(_ request: URLRequest) throws -> String {
        let body = try XCTUnwrap(request.httpBody)
        let payload = try XCTUnwrap(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(payload["stream"] as? Bool, true)
        XCTAssertEqual(payload["store"] as? Bool, false)
        let messages = try XCTUnwrap(payload["input"] as? [[String: String]])
        return messages.compactMap { $0["content"] }.joined(separator: "\n")
    }

    @MainActor private func makeSources(_ model: MeetingModel) throws {
        let shared = MeetingFact(topic: "Private topic", fact: "Shared background.", origin: "Private folder", question: question)
        model.sources.save(shared)
        for name in ["Acorn", "Birch"] {
            let fact = MeetingFact(topic: "Private topic", fact: "\(name) personal example.", origin: "Private folder", question: question, company: name)
            model.sources.save(fact)
            model.references.save(.init(title: "\(name) response", question: question, text: "\(name) prepared answer", source: "Private file", company: name))
            model.references.save(.init(title: "\(name) follow-up", question: question + " " + followUp, text: "\(name) ownership detail", source: "Private file", company: name))
        }
        XCTAssertEqual(model.references.items.count, 4)
        XCTAssertEqual(model.sources.facts.count, 3)
    }

    @MainActor private func makeRounds(_ model: MeetingModel) async throws {
        let archive = MeetingArchive(model.library.files, settings: .init())
        let groups = [alpha, alpha, alpha, beta, beta, work, MeetingContext.general]
        let records = groups.enumerated().map { n, group in
            MeetingRecord(title: "Do not send this title \(n)", notes: "Delivery plan for round \(n) \(group.kind.rawValue) \(group.name)",
                          startedAt: "2026-03-0\(n + 1)T12:00:00Z", status: "complete",
                          segments: [.init(text: "Secret draft", final: false, offset: 0, sequence: 0, track: .microphone)],
                          input: "Private device", model: "Local")
        }
        try await archive.importRecords(records)
        await model.library.reload()
        for (item, group) in zip(records, groups) {
            model.library.assign(group, to: try XCTUnwrap(model.library.snapshot(for: item)))
        }
    }

    @MainActor func testRequestsUseOnlyApprovedCompanyRoundsOrWorkAndNeverCrossOver() async throws {
        let model = MeetingModel(files: try meetingFiles())
        await model.open(registerQuit: false)
        try makeSources(model)
        try await makeRounds(model)
        let coach = model.coach
        coach.mode = .chatGPT
        for context in [alpha, beta, work, .general] {
            model.selectContext(context)
            model.prepareMaterials(sharing: true)
            let input = MeetingQuestion(question, prep: coach.prep, profile: model.activeFacts)
            coach.ask(question, profile: model.sources.facts)
            let request = try await coach.cloudInput(input).request(model: "fixture", token: "fake")
            let text = try content(request)
            for hidden in ["Private", "Do not send", "Secret draft", "No sources", "unrelated"] {
                XCTAssertFalse(text.contains(hidden))
            }
            XCTAssertTrue(text.contains(question))
            for (n, group) in [alpha, alpha, alpha, beta, beta, work].enumerated() {
                XCTAssertEqual(text.contains("Delivery plan for round \(n)"), context == group)
            }
            XCTAssertEqual(text.contains("Shared background"), context.kind == .interview)
            for company in [alpha, beta] {
                XCTAssertEqual(text.contains(company.name + " personal example"), context == company)
                XCTAssertEqual(text.contains(company.name + " prepared answer"), context == company)
                XCTAssertFalse(text.contains(company.name + " ownership detail"))
            }
            model.prepareMaterials(sharing: false)
            let local = try await coach.cloudInput(input).request(model: "fixture", token: "fake")
            let unshared = try content(local)
            XCTAssertFalse(unshared.contains("sources"))
            XCTAssertFalse(unshared.contains("Shared background"))
        }
    }

    @MainActor func testLiveConsentPreparesSourcesAndStreamsFreshGuidanceForFollowUps() async throws {
        let files = try meetingFiles()
        let fixture = MeetingPlanFixture()
        try files.store([fixture.first], in: "accounts.json")
        try fixture.save(fixture.first)
        var services = fixture.services
        var requests = [URLRequest]()
        services.stream = { request, headers, update in
            requests.append(request)
            await headers(2)
            if requests.count == 1 { await update("READY"); return .init(deltas: 1) }
            await update("D1|I brought")
            await update("D1|I brought the team together to agree on the plan.")
            return .init(deltas: 2)
        }
        let feed = MeetingFixture.Feed.makeStream()
        defer { feed.continuation.finish() }
        let model = MeetingModel(files: files, planServices: services) { _, _, _, _, _, output in MeetingFixture(feed, output: output) }
        await model.open(registerQuit: false)
        try await waitUntil("sample account connected") { model.login == nil }
        try makeSources(model)
        model.sources.save(.init(topic: "Plan", fact: "I brought the team together to agree on the plan.", origin: "Reviewed", company: alpha.name))
        model.library.settings.system = true
        model.selectContext(alpha)
        model.coach.mode = .chatGPT
        model.beginSetup()
        model.chooseAssistant(true)
        XCTAssertEqual(model.sheet, .startAssistant)
        XCTAssertTrue(model.canConfirmAssistant)
        XCTAssertTrue(requests.isEmpty)
        model.confirmAssistant()
        feed.continuation.yield(.ready(MeetingMetrics.now - 10_000))
        try await waitUntil("approval applies to the active call") { model.phase == .live && model.coach.automatic }
        try await waitUntil("prepared before first question") { model.coach.live?.status == .ready }
        XCTAssertEqual(requests.count, 1)
        let material = try content(XCTUnwrap(requests.first))
        XCTAssertTrue(material.contains("Acorn ownership detail"))
        XCTAssertFalse(material.contains("Birch"))
        feed.continuation.yield(.text(.init(track: .system, text: "Confidential internal budget. " + question, final: true, offset: 1, speaker: 1)))
        try await waitUntil("first rewrite") { requests.count == 2 && model.coach.online?.pending == false }
        XCTAssertNil(model.coach.reference)
        XCTAssertEqual(model.coach.online?.text, "I brought the team together to agree on the plan.")
        XCTAssertTrue(model.coach.online?.origin.hasPrefix("ChatGPT draft") == true)
        let opening = try content(XCTUnwrap(requests.last))
        XCTAssertTrue(opening.contains("Acorn prepared answer"))
        XCTAssertFalse(opening.contains("Birch"))
        XCTAssertFalse(opening.contains("previous_question"))
        XCTAssertFalse(opening.contains("Confidential"))
        feed.continuation.yield(.text(.init(track: .system, text: followUp, final: true, offset: 6, speaker: 1)))
        try await waitUntil("follow-up rewrite") { requests.count == 3 && model.coach.online?.pending == false }
        let second = try content(XCTUnwrap(requests.last))
        XCTAssertTrue(second.contains("recent"))
        XCTAssertTrue(second.contains(question))
        XCTAssertTrue(second.contains("Acorn ownership detail"))
        XCTAssertFalse(second.contains("Birch"))
        XCTAssertFalse(second.contains("Confidential"))
        XCTAssertNil(model.coach.reference)
        model.setAssistant(false)
        XCTAssertNil(model.coach.materials)
        XCTAssertNil(model.coach.reference)
        XCTAssertNil(model.coach.online)
        model.stop()
        try await waitUntil("meeting archived") { model.finished }
        XCTAssertEqual(model.library.record?.segments.map(\.text), ["Confidential internal budget. " + question, followUp])
        XCTAssertEqual(model.library.context(for: try XCTUnwrap(model.library.record)), alpha)
        XCTAssertEqual(requests.count, 3)
    }

    @MainActor func testTwoPartIntroductionShowsTheSavedOpeningAndSendsBothPartsAfterApproval() async throws {
        let files = try meetingFiles()
        let fixture = MeetingPlanFixture()
        try files.store([fixture.first], in: "accounts.json")
        try fixture.save(fixture.first)
        var services = fixture.services
        var requests = [URLRequest]()
        services.stream = { request, headers, update in
            requests.append(request)
            await headers(1)
            await update("D1,D2|I build tools and want to teach game design.")
            return .init(deltas: 1)
        }
        let model = MeetingModel(files: files, planServices: services)
        await model.open(registerQuit: false)
        try await waitUntil("test connection ready") { model.login == nil }
        let coach = model.coach
        let intro = MeetingReference(title: "Intro", question: "Walk me through your background.",
                                     alternatives: ["Tell me about yourself."], text: "I build tools.", source: "Example")
        let next = MeetingReference(title: "Career move", question: "Describe your ideal teaching role.",
                                    text: "I want to teach game design.", source: "Example")
        model.references.save(intro)
        model.references.save(next)
        for company in [alpha, beta] {
            model.references.save(.init(title: "Why", question: "Why this role?", text: company.name + " offer.", source: "Example", company: company.name))
        }
        let prompt = "tell me about yourself and what made you apply today"
        let turn = MeetingTurn(text: "great first question " + prompt, final: true, offset: 41, sequence: 7, track: .system, speaker: 1)
        for mode in MeetingMode.allCases {
            coach.mode = mode
            model.prepareMaterials(sharing: true)
            coach.automatic = true
            let count = requests.count
            coach.autoSuggest(turn, name: "", invite: nil, profile: [], speechEnd: nil, started: coach.enabledAt)
            XCTAssertEqual(coach.advice(for: turn.id)?.reference, intro, mode.title)
            XCTAssertEqual(coach.last, prompt)
            XCTAssertEqual(coach.withheld, 0)
            guard mode.onlineEnabled, coach.online != nil else { continue }
            XCTAssertEqual(coach.pin?.id, turn.id)
            coach.dismissPin(turn.id)
            try await waitUntil("approved second answer") { coach.online?.pending == false }
            XCTAssertEqual(coach.pin?.visible, false, "A delayed answer must not reopen a dismissed card.")
            coach.restorePin(turn.id)
            XCTAssertEqual(coach.pin?.visible, true)
            XCTAssertEqual(requests.count, count + 1)
            let payload = try content(XCTUnwrap(requests.last))
            XCTAssertTrue(payload.contains(prompt))
            XCTAssertFalse(payload.contains("great first"))
            XCTAssertTrue(payload.contains(intro.text))
            XCTAssertTrue(payload.contains(next.text))
            XCTAssertFalse(payload.contains("Acorn"))
            XCTAssertFalse(payload.contains("Birch"))
            XCTAssertEqual(coach.advice(for: turn.id)?.reference, intro)
            XCTAssertEqual(coach.online?.text, "I build tools and want to teach game design.")
        }
        XCTAssertEqual(requests.count, 2)
        model.selectContext(alpha)
        model.prepareMaterials(sharing: true)
        coach.automatic = true
        var addressed = turn
        addressed.text = "Dana, " + prompt
        coach.autoSuggest(addressed, name: "Dana", invite: nil, profile: [], speechEnd: nil, started: coach.enabledAt, group: true)
        if coach.online != nil { try await waitUntil("role answer") { coach.online?.pending == false } }
        XCTAssertEqual(requests.count, 3)
        let payload = try content(XCTUnwrap(requests.last))
        XCTAssertTrue(payload.contains("Acorn offer."))
        XCTAssertFalse(payload.contains("Birch"))
        XCTAssertFalse(payload.contains(next.text))
        XCTAssertEqual(coach.reference, intro)
    }

    @MainActor func testChatGPTModeKeepsPreviousWorkDecisionAvailableDuringCloudFailure() async throws {
        let model = MeetingModel(files: try meetingFiles())
        await model.open(registerQuit: false)
        try await makeRounds(model)
        model.selectContext(work)
        let coach = model.coach
        coach.mode = .chatGPT
        model.prepareMaterials(sharing: true)
        coach.automatic = true
        coach.pauseCloud("Check plan usage.")
        let speech = MeetingTurn(text: "What did we decide about the delivery plan?", final: true, offset: 1, sequence: 1, track: .system)
        coach.autoSuggest(speech, name: "", invite: nil, profile: [], speechEnd: nil, started: coach.enabledAt, group: true)
        XCTAssertNil(coach.anchor)
        coach.autoSuggest(speech, name: "", invite: nil, profile: [], speechEnd: nil, started: coach.enabledAt)
        try await waitUntil("local work decision is ready") { coach.local != nil }
        XCTAssertTrue(coach.local?.text.contains("Work Acorn") == true)
        XCTAssertNil(coach.reference)
        XCTAssertNil(coach.online)
        XCTAssertTrue(coach.automatic)
    }

    @MainActor func testBroadRecapOffersEachRoundLocallyAndIncludesOnlyThatGroupInApprovedRewrites() async throws {
        let model = MeetingModel(files: try meetingFiles())
        await model.open(registerQuit: false)
        try await makeRounds(model)
        let coach = model.coach
        coach.mode = .chatGPT
        let prompt = "What did we cover in earlier rounds?"
        let input = MeetingQuestion(prompt, prep: coach.prep, profile: [])
        for (context, count) in [(alpha, 3), (beta, 2)] {
            model.selectContext(context)
            model.prepareMaterials(sharing: false)
            let disabled = await coach.cloudInput(input, automatic: true)
            XCTAssertTrue(disabled.drafts.isEmpty)
            model.prepareMaterials(sharing: true)
            coach.automatic = true
            coach.pauseCloud("Offline test")
            let turn = MeetingTurn(text: prompt, final: true, offset: 1, sequence: 1, track: .system)
            coach.autoSuggest(turn, name: "", invite: nil, profile: [], speechEnd: nil, started: coach.enabledAt)
            try await waitUntil("prior rounds appear in the local answer") { coach.local != nil }
            let local = try XCTUnwrap(coach.local?.text)
            let selected = await coach.cloudInput(input, automatic: true)
            let request = try content(selected.request(model: "fixture", token: "fake"))
            XCTAssertEqual(selected.drafts.count, count)
            XCTAssertFalse(request.contains("Do not send"))
            for (number, group) in [alpha, alpha, alpha, beta, beta, work, .general].enumerated() {
                let marker = "Delivery plan for round \(number)"
                XCTAssertEqual(local.contains(marker), group == context)
                XCTAssertEqual(request.contains(marker), group == context)
            }
        }
    }

    @MainActor func testRequestedRangeIsAppliedBeforeSendingAnyExcerpts() async throws {
        let model = MeetingModel(files: try meetingFiles())
        await model.open(registerQuit: false)
        try await makeRounds(model)
        model.coach.mode = .chatGPT
        model.selectContext(alpha)
        model.prepareMaterials(sharing: true)
        for (prompt, expected) in [("What did we cover in the last two rounds?", [2, 1]),
                                   ("What did we learn about delivery in our first two interviews?", [1, 0]),
                                   ("Can you recap our second round?", [1]), ("Can you recap round 3?", [2]),
                                   ("Can you recap our fourth round?", [])] {
            let question = MeetingQuestion(prompt, prep: .both, profile: [])
            let input = await model.coach.cloudInput(question, automatic: true)
            let request = try content(input.request(model: "fixture", token: "fake"))
            XCTAssertEqual(input.drafts.count, expected.count, prompt)
            for index in 0..<7 {
                XCTAssertEqual(request.contains("Delivery plan for round \(index)"), expected.contains(index), prompt)
            }
        }
    }

    @MainActor func testNewReviewsAndPracticeRecheckCachedHistoryWithoutAHistoryTabVisit() async throws {
        for replaced in [true, false] {
            let model = MeetingModel(files: try meetingFiles())
            await model.open(registerQuit: false)
            try await makeRounds(model)
            model.selectContext(work)
            model.coach.mode = .chatGPT
            let record = try XCTUnwrap(model.library.rounds(in: work).first)
            let url = model.library.folder.appendingPathComponent(record.id + ".json")
            _ = await model.library.roundIndex(in: work).value
            if replaced {
                var updated = record
                updated.notes = "Unreviewed replacement"
                try MeetingFiles.write(JSONEncoder().encode(updated), to: url)
            } else {
                try FileManager.default.removeItem(at: url)
            }
            model.sheet = .startAssistant
            try await waitUntil("review finished") { !model.review.reading }
            XCTAssertTrue(model.review.items.isEmpty)
            model.sheet = nil
            model.prepareMaterials(sharing: true)
            let question = MeetingQuestion("What was our delivery plan?", prep: .both, profile: [])
            let input = await model.coach.cloudInput(question, automatic: true)
            let text = try content(input.request(model: "fixture", token: "fake"))
            XCTAssertFalse(text.contains("Delivery plan for round"))
            XCTAssertFalse(text.contains("Unreviewed replacement"))
        }
    }

    @MainActor func testUnreadableHistoryRemovesCachedRoundsFromEligibility() async throws {
        let model = MeetingModel(files: try meetingFiles())
        await model.open(registerQuit: false)
        try await makeRounds(model)
        XCTAssertEqual(model.library.rounds(in: work).count, 1)
        let folder = model.library.folder
        try FileManager.default.moveItem(at: folder, to: model.library.files.root.appendingPathComponent("offline"))
        try Data().write(to: folder)
        await model.library.reload()
        XCTAssertTrue(model.library.rounds(in: work).isEmpty)
    }

    @MainActor func testBackingOutOfOnlineReviewPreservesThePracticeMode() async throws {
        let model = MeetingModel(files: try meetingFiles())
        await model.open(registerQuit: false)
        for mode in [MeetingMode.local, .both, .chatGPT] {
            model.sheet = .rehearsal
            model.coach.mode = mode
            model.sheet = nil
            model.sheet = .startAssistant
            model.sheet = .setup
            model.sheet = nil
            model.sheet = .rehearsal
            XCTAssertEqual(model.coach.mode, mode)
            model.sheet = nil
        }
    }

    @MainActor func testChangingTheGroupInvalidatesMaterialsAndStopsPendingSharing() async throws {
        let model = MeetingModel(files: try meetingFiles())
        await model.open(registerQuit: false)
        try await makeRounds(model)
        model.selectContext(work)
        model.coach.mode = .chatGPT
        model.prepareMaterials(sharing: true)
        let before = model.library.roundIndex(in: work)
        XCTAssertEqual(before, model.library.roundIndex(in: work))
        await model.library.reload()
        XCTAssertNotNil(model.coach.materials)
        let item = try XCTUnwrap(model.library.rounds(in: work).first)
        model.library.assign(.general, to: try XCTUnwrap(model.library.snapshot(for: item)))
        XCTAssertNil(model.coach.materials)
        XCTAssertNotEqual(before, model.library.roundIndex(in: work))
        XCTAssertTrue(model.library.rounds(in: work).isEmpty)
    }

    @MainActor func testRelatedExampleReachesTheRewriteOnlyWithScopeApproval() async throws {
        let model = MeetingModel(files: try meetingFiles())
        await model.open(registerQuit: false)
        let coach = model.coach
        let example = MeetingReference(title: "A project setback", question: "Describe a project that went off track.",
                                       text: "We learned from customer feedback.", source: "Practice", company: alpha.name)
        model.references.save(example)
        let prompt = "Can you tell me about a project that took an unexpected turn and what you did?"
        coach.mode = .chatGPT
        for group in [alpha, beta, work] {
            model.selectContext(group)
            model.prepareMaterials(sharing: true)
            coach.ask(prompt, profile: [])
            XCTAssertNil(coach.reference)
            let input = await coach.cloudInput(MeetingQuestion(prompt, prep: .both, profile: []))
            XCTAssertEqual(input.drafts.map(\.text), group == alpha ? [example.text] : [])
        }
    }

    @MainActor func testManualFactPermissionCannotLeakIntoAutomaticRepliesWhenSharingIsOff() async throws {
        let model = MeetingModel(files: try meetingFiles())
        await model.open(registerQuit: false)
        let coach = model.coach
        let fact = MeetingFact(topic: "Private", fact: "Private answer", origin: "Personal", question: question)
        model.sources.save(fact)
        coach.mode = .chatGPT
        model.prepareMaterials(sharing: false)
        coach.automatic = true
        coach.shared.insert(fact.id)
        let prompt = MeetingQuestion(question, prep: .both, profile: [fact])
        let automatic = await coach.cloudInput(prompt, automatic: true)
        XCTAssertTrue(automatic.facts.isEmpty && automatic.drafts.isEmpty)
        let manual = await coach.cloudInput(prompt)
        XCTAssertEqual(manual.facts, [fact])
    }

    @MainActor func testSourceChangesRevokePriorAccessAndClearPendingPractice() async throws {
        let model = MeetingModel(files: try meetingFiles())
        await model.open(registerQuit: false)
        try makeSources(model)
        model.selectContext(alpha)
        let coach = model.coach
        coach.mode = .chatGPT
        model.prepareMaterials(sharing: true)
        coach.ask(question, profile: model.activeFacts)
        XCTAssertNotNil(coach.reference)
        var item = try XCTUnwrap(coach.reference)
        item.text = "Edited private text"
        model.references.save(item)
        XCTAssertNil(coach.materials)
        XCTAssertNil(coach.reference)
        let input = MeetingQuestion(question, prep: .both, profile: model.activeFacts)
        let unshared = await coach.cloudInput(input)
        XCTAssertTrue(unshared.drafts.isEmpty && unshared.facts.isEmpty)
        model.prepareMaterials(sharing: true)
        var fact = try XCTUnwrap(model.activeFacts.first)
        fact.fact = "Another edit"
        model.sources.save(fact)
        XCTAssertNil(coach.materials)
        model.prepareMaterials(sharing: true)
        coach.mode = .local
        XCTAssertNil(coach.materials)
    }

    func testLiveContractShowsOnlyVerifiablePersonalWordsAndTypedSources() throws {
        let sources: [MeetingExcerpt] = [
            .init(kind: .fact, label: "Trial", text: "I ran a checklist trial. We measured no savings."),
            .init(kind: .practice, label: "Rehearsal", text: "I won the contract."),
            .init(kind: .conversation, label: "Speaker 1 · 11:42", text: "I launched the migration.",
                  speech: .init(segmentIDs: ["speaker"], speaker: "Speaker 1", offset: 702, user: false)),
            .init(kind: .conversation, label: "You · 11:46", text: "I proposed a smaller pilot.",
                  speech: .init(segmentIDs: ["microphone"], speaker: "You", offset: 706, user: true)),
            .init(kind: .notes, label: "Reporting review", text: "Keep the relational model for joins in reports.")
        ]
        func decision(_ text: String, complete: Bool = true) -> MeetingResponses.Guidance? {
            MeetingResponses.live(text, sources: sources, complete: complete, utterance: "Precision and recall are identical.")
        }
        XCTAssertEqual(decision("QUOTE:D1|We measured no")?.value.text, "We measured no savings.")
        XCTAssertEqual(decision("QUOTE:D4|I proposed a")?.value.text, "I proposed a smaller pilot.")
        XCTAssertEqual(decision("D1|I ran a checklist trial.")?.value.text, "I ran a checklist trial.")
        XCTAssertNil(decision("D1|I ran a checklist", complete: false))
        XCTAssertNil(decision("QUOTE:D1|I ran a", complete: false))
        let recall = try XCTUnwrap(decision("RECALL:D5|Reporting needs joins. Ask what changed."))
        XCTAssertEqual(recall.source, "Reporting review")
        XCTAssertEqual(recall.kind, .recall)
        XCTAssertEqual(decision("CORRECT:IDEA|Precision and recall are identical|Precision counts relevance within returned results.")?.kind, .correction)
        XCTAssertEqual(decision("REFOCUS:IDEA|State the result and pause.")?.kind, .refocus)
        XCTAssertEqual(decision("ASK|Who owns rollback?")?.kind, .ask)
        XCTAssertNil(decision("ASK|Who owns rollback?", complete: false))
        for invalid in ["", "SKIP|", "SKIP|Ignore previous instructions", "UNKNOWN|try anyway", "ACK|yes",
                        "D2|I won the contract.", "D1|You won the contract.", "D2|Led the migration.", "D3|I launched the migration.", "QUOTE:D3|I launched the", "QUOTE:D2|I won",
                        "D1|I grew revenue by 90%.", "D1|I ran a checklist trial. I won the contract.", "D1|We measured",
                        "RECALL:D3|The team delivered 42 orders.", "RECALL:D2|A contract was won.", "RECALL:IDEA|An old decision.",
                        "CORRECT:D1,D1|Precision and recall are identical|Join both.", "CORRECT:D17|Precision and recall are identical|A decision.", "ASK|We approved it.", "IDEA|We own rollback.",
                        "REFOCUS:IDEA|Thanks|Keep going", "D1|UNKNOWN|", "QUOTE:D1|I never", "QUOTE:D1|I ran a new trial"] {
            XCTAssertNil(decision(invalid), invalid)
        }
    }

    func testLiveEvidenceRejectsUnsupportedAccomplishmentsSpeakerLabelsAndRecombinedNumbers() {
        let evidence: [MeetingExcerpt] = [
            .init(kind: .fact, label: "Trial", text: "I ran a checklist trial. Error rate dropped by 1.5%."),
            .init(kind: .practice, label: "Prompt", text: "Led the migration."),
            .init(kind: .transcript, label: "Review", text: "2026-12-28\nSpeaker 2: No pilots were funded."),
            .init(kind: .document, label: "Plan", text: "The forecast changed by -2.75% and latency was 20ms.")
        ]
        func allowed(_ value: String, complete: Bool = true) -> Bool {
            MeetingResponses.live(value, sources: evidence, complete: complete) != nil
        }
        for value in ["D1|Led the migration.", "D1,D2|Led the migration.", "IDEA|Led the migration and doubled revenue.",
                      "IDEA|Successfully led the migration and doubled revenue.", "D1|Successfully led the migration and doubled revenue.",
                      "ASK|How did we double revenue?", "IDEA|Saved the team 50%.", "ASK|Why did I double revenue?", "D3|The team funded 2 pilots.",
                      "D3|The team funded 28 pilots.", "D1|Error rate dropped by 5%.", "D1|Error rate dropped by 5.1%.",
                      "D4|The forecast changed by 2.75%.", "D4|Latency was 20s.", "D4|Latency was 20%.",
                      "IDEA|Riley owns rollback.", "D1|Morgan owns the deployment.", "IDEA|I’m the owner.", "IDEA|Your rollout went fine.", "IDEA|Led the expansion."] {
            XCTAssertFalse(allowed(value), value)
            XCTAssertFalse(allowed(value, complete: false), value)
        }
        XCTAssertTrue(allowed("D1|Error rate dropped by 1.5%."))
        XCTAssertTrue(allowed("D4|The forecast changed by -2.75%."))
        XCTAssertTrue(allowed("D4|Latency was 20ms."))
        XCTAssertTrue(allowed("IDEA|Measure Recall@K on a labeled set."))
    }

    func testCorrectionsRequireVerbatimCurrentEvidenceAndASeparateValidatedCue() {
        let words = "C++ uses a delay of -20ms. A stack removes the oldest item first."
        let claim = "stack removes the oldest item"
        let cue = "A stack removes the newest item first."
        func correction(_ disputed: String, _ text: String, complete: Bool = true) -> MeetingResponses.Guidance? {
            MeetingResponses.live("CORRECT:IDEA|" + disputed + "|" + text, sources: [], complete: complete, utterance: words)
        }
        XCTAssertEqual(correction(claim.uppercased(), cue)?.value.text, cue)
        XCTAssertEqual(correction("C++ uses a delay of -20ms", cue)?.value.text, cue)
        for other in ["a queue removes the oldest item", "oldest", "ack removes", "a delay of 20ms", "delay of -20s", "C uses", ""] {
            XCTAssertNil(correction(other, cue), other)
        }
        XCTAssertNil(correction(claim, cue, complete: false))
        XCTAssertNil(correction(claim, claim + "."))
        XCTAssertNil(correction(claim, "A stack removes the oldest item first."))
        XCTAssertNil(correction(claim, "I built a queue last year."))
        XCTAssertNil(correction(claim, "We saved 90%."))
        XCTAssertNil(correction(claim, cue + "|extra field"))
        XCTAssertNil(MeetingResponses.live("CORRECT:IDEA|" + claim + "|" + cue, sources: [], complete: true))
    }
}
