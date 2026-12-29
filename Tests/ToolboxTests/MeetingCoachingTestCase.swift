import XCTest
@testable import Toolbox

/// Drive real review, transcript, decision, parsing, pin and cue paths on a synthetic clock.
@MainActor
class MeetingCoachingTestCase: XCTestCase {
    final class Requests {
        struct Input: Decodable {
            let utterance: String
            let speaker: String
            let draft: Bool
            let recent: [[String: String]]
            let recipient: String?
            let handled: [String: String]?
            let activeQuestion: String?
            let existingCue: String?
            let throughWords: Int?
        }
        var sent = [Input]()
        var active = 0
        var peak = 0
        var stream: ((Input, @Sendable (String) async -> Void) async throws -> Int)?
        var prefixes = [String]()
        var instructions = [String]()
        var beforeReady: (() async throws -> Void)?
        var channel: MeetingSocketFixture?
        var respond: (Input) async throws -> String = { _ in "SKIP|" }

        func send(_ request: URLRequest, update: @Sendable (String) async -> Void) async throws -> Int {
            let body = try XCTUnwrap(request.httpBody)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
            let input = try XCTUnwrap(json["input"] as? [[String: String]])
            prefixes.append(try XCTUnwrap(input.first { $0["role"] == "user" }?["content"]))
            let message = try XCTUnwrap(input.last?["content"])
            if message.contains(#""task":"prepare""#) {
                try await beforeReady?()
                await update("READY")
                return 1
            }
            let turn = try JSONDecoder().decode(Input.self, from: Data(message.utf8))
            instructions.append(try XCTUnwrap(json["instructions"] as? String))
            sent.append(turn)
            active += 1
            peak = max(peak, active)
            defer { active -= 1 }
            if let stream { return try await stream(turn, update) }
            await update(try await respond(turn))
            return 1
        }
    }

    let feed = MeetingFixture.Feed.makeStream()
    let requests = Requests()
    let answer = "Use labeled queries and check ranking separately."
    let question = "How would you evaluate retrieval?"
    let start = MeetingMetrics.now - 60_000

    func meeting(both: Bool = true, approve: Bool = true, sources: ((MeetingModel) async throws -> Void)? = nil) async throws -> MeetingModel {
        let files = try meetingFiles()
        let plan = MeetingPlanFixture()
        try plan.save(plan.first)
        try files.store([plan.first], in: "accounts.json")
        var services = plan.services
        if let channel = requests.channel { services.socket = { _ in channel.socket } }
        services.stream = { [requests] request, _, update in .init(deltas: try await requests.send(request, update: update)) }
        let model = MeetingModel(files: files, planServices: services) { [feed] _, _, _, _, _, output in MeetingFixture(feed, output: output) }
        await model.open(registerQuit: false)
        try await waitUntil("online fixture") { model.login == nil }
        model.library.settings.system = true
        model.library.settings.microphone = both
        try await sources?(model)
        model.beginSetup()
        model.chooseAssistant(approve)
        if approve {
            try await waitUntil("review ready") { model.canConfirmAssistant }
            model.shareSources = sources != nil
            model.confirmAssistant()
        } else { model.startTranscript() }
        feed.continuation.yield(.ready(start))
        let expected: MeetingLiveAssistant.Status = requests.beforeReady == nil ? .ready : .preparing
        try await waitUntil("audio and review") { model.phase == .live && (!approve || model.coach.live?.status == expected) }
        addTeardownBlock { @MainActor in
            model.stop()
            try await waitUntil("closed fixture") { !model.running }
        }
        return model
    }

    func speak(_ text: String, at offset: Double, end: Double? = nil, cut: Bool = false, mic: Bool = false,
               speaker: Int? = 1, overlap: Bool = false, draft: Bool = false, revised: Bool = false) {
        feed.continuation.yield(.text(.init(track: mic ? .microphone : .system, text: text, final: !draft, offset: offset,
            speaker: mic ? nil : speaker, overlap: overlap, forced: cut, quietMS: cut ? 0 : nil, endOffset: end, revisesStart: revised)))
    }

    func preview(_ text: String, at offset: Double, mic: Bool = false) {
        feed.continuation.yield(.text(.init(track: mic ? .microphone : .system, text: text, final: false, offset: offset,
                                            speaker: mic ? nil : 1, preview: true)))
    }
}
