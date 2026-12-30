import Foundation

/// Keep data from the meeting out of both local logs and the recent-event trail.
/// Use system uptime for elapsed time, independent of date or clock corrections.
struct MeetingMetrics: Sendable {
    let run = String(UUID().uuidString.prefix(8))
    static var now: Double { ProcessInfo.processInfo.systemUptime * 1_000 }

    static func elapsed(_ start: Double) -> Int { max(0, Int((now - start).rounded())) }

    enum Stage: String, CaseIterable {
        case documents, preparation, capture, draft, preview, endpoint, transcription, speaker, matching, practiceImport, references, referenceEndToEnd
        case localOpening, localCompletion, localEndToEnd, cloudEndToEnd, cloudFinished, modelLoad, audioQueue, startup
        case liveFirstDelta, liveAfterDelta
        case local, headers, firstText, opening, completion, saving, calendar, auth, resume, notes
    }

    struct Distribution {
        private var readings = [Int]()
        private(set) var count = 0
        private(set) var worst = 0
        mutating func add(_ duration: Int) {
            guard duration >= 0 else { return }
            if readings.count < 256 { readings.append(duration) } else { readings[count % 256] = duration }
            count += 1
            worst = max(worst, duration)
        }

        var summary: [String: Int] {
            guard !readings.isEmpty else { return [:] }
            let sorted = readings.sorted()
            let middle = (sorted[(sorted.count - 1) / 2] + sorted[sorted.count / 2]) / 2
            return ["samples": count, "window": sorted.count, "median_ms": middle,
                    "p95_ms": sorted[(sorted.count * 95 + 99) / 100 - 1], "worst_ms": worst]
        }
    }

    static func safeDetails(_ error: Error) -> [String: String] {
        // An NSError from a file, URL or recognition service can include the entire input.
        let ns = error as NSError
        let known = [NSCocoaErrorDomain, NSURLErrorDomain, NSPOSIXErrorDomain, NSOSStatusErrorDomain, "AVFoundationErrorDomain",
                     "SCStreamErrorDomain", "com.apple.ScreenCaptureKit.SCStreamErrorDomain", "EKErrorDomain"]
        let failure = error as? MeetingFailure
        let audio = error as? MeetingTapFailure
        let domain = failure?.httpStatus != nil ? "MeetingHTTP" : known.contains(ns.domain) ? ns.domain : "Meeting"
        let redacted = NSError(domain: audio == nil ? domain : NSOSStatusErrorDomain, code: audio.map { Int($0.status) } ?? failure?.httpStatus ?? ns.code,
                               userInfo: [NSLocalizedDescriptionKey: "Meeting operation failed"])
        var details = Log.details(redacted)
        if let audio { details["audio_step"] = audio.operation.rawValue }
        if let issue = failure?.reply { details["response_issue"] = issue.rawValue }
        if let issue = failure?.calendar { details["calendar_issue"] = issue.rawValue }
        return details
    }

    func event(_ message: StaticString, _ counts: [String: Int] = [:], stage: Stage? = nil,
               level: LogLevel = .info, error: Error? = nil) {
        var details = counts.mapValues(String.init)
        details["run"] = run
        if let stage { details["stage"] = stage.rawValue }
        if let error { details.merge(Self.safeDetails(error)) { current, _ in current } }
        Log.write(level, String(describing: message), "meeting", details)
    }
}

@MainActor @Observable
final class MeetingPerformance {
    private(set) var metrics = MeetingMetrics()
    private(set) var stats: [MeetingMetrics.Stage: MeetingMetrics.Distribution] = [:]
    private(set) var cancelled = 0
    private(set) var dropped = 0
    private(set) var lostPreviews = 0
    private(set) var liveAnswers = (under800: 0, timed: 0)
    private(set) var processing = MeetingProcessingCounts()
    private var lastWarning = [MeetingMetrics.Stage: Double]()
    private var lastSummary = MeetingMetrics.now

    func begin() {
        metrics = MeetingMetrics()
        stats = [:]
        cancelled = 0
        dropped = 0
        lostPreviews = 0
        liveAnswers = (0, 0)
        clearProcessing()
        lastWarning = [:]
        lastSummary = MeetingMetrics.now
    }

    // A live run has no grading key. Count only accepted answers with a
    // speech-end estimate, separately from practice, silent checks and cues.
    func recordLiveAnswer(_ duration: Int) {
        guard duration >= 0 else { return }
        liveAnswers.timed += 1
        if duration < 800 { liveAnswers.under800 += 1 }
    }

    func clearProcessing() {
        processing = MeetingProcessingCounts()
    }

    func recordProcessing(_ tier: MeetingStream.Processing, fastRequested: Bool, request: Int) {
        processing.record(tier, fastRequested: fastRequested)
        if fastRequested {
            metrics.event("Completed a live Fast mode request", ["request": request, "fast": tier == .fast ? 1 : 0,
                "standard": tier == .standard ? 1 : 0, "unreported": tier == .unreported ? 1 : 0], stage: .completion)
        }
    }

    func record(_ stage: MeetingMetrics.Stage, _ duration: Int, warnAbove: Int? = nil) {
        stats[stage, default: .init()].add(duration)
        let now = MeetingMetrics.now
        if let warnAbove, duration > warnAbove, now - (lastWarning[stage] ?? -.infinity) > 60_000 {
            lastWarning[stage] = now
            metrics.event("A meeting stage exceeded its time budget", ["elapsed_ms": duration, "budget_ms": warnAbove], stage: stage, level: .warning)
        }
        if now - lastSummary >= 60_000 { summarize() }
    }

    func recordFinal(_ turn: MeetingUtterance, number: Int, short: Bool, lastDraft: Double?, tentative: String?) {
        if let ms = turn.recognitionMS { record(.transcription, ms, warnAbove: 300) }
        if let ms = turn.speakerMS { record(.speaker, ms) }
        if let end = turn.speechEnd { record(.endpoint, MeetingMetrics.elapsed(end), warnAbove: 800) }
        let same = tentative.map { $0 == MeetingTopic.detect(turn.text)?.rawValue }
        metrics.event("Final transcript turn", [
            "turn": number, "mic": turn.track == .microphone ? 1 : 0, "label": turn.speaker == nil ? 0 : 1,
            "words": turn.text.split(whereSeparator: \.isWhitespace).count, "short_reply": short ? 1 : 0,
            "overlap": turn.overlap ? 1 : 0, "forced_cut": turn.forced ? 1 : 0, "quiet_ms": turn.quietMS ?? -1,
            "asr_ms": turn.recognitionMS ?? -1, "speaker_ms": turn.speakerMS ?? -1,
            "draft_to_final_ms": lastDraft.map(MeetingMetrics.elapsed) ?? -1,
            "from_speech_ms": turn.speechEnd.map(MeetingMetrics.elapsed) ?? -1, "topic_stable": same.map { $0 ? 1 : 0 } ?? -1
        ], stage: .transcription)
    }

    func cancelledReply() {
        cancelled += 1
        metrics.event("Stopped a pending coaching reply", ["cancelled": cancelled])
    }

    func lostPreview(_ error: URLError, request: Int) {
        lostPreviews += 1
        metrics.event("Lost a provisional HTTP lookup", ["request": request, "total": lostPreviews], stage: .completion, level: .warning, error: error)
    }

    func missed(_ count: Int) {
        dropped += count
        if count > 0 { metrics.event("Audio queue dropped input", ["dropped": count, "total": dropped], stage: .capture, level: .warning) }
    }

    func summarize() {
        lastSummary = MeetingMetrics.now
        for stage in MeetingMetrics.Stage.allCases {
            guard let values = stats[stage] else { continue }
            metrics.event("Meeting latency summary", values.summary, stage: stage)
        }
    }
}

struct MeetingFailure: LocalizedError, Equatable {
    enum Reply: String { case failed, incomplete, empty, interrupted, malformed }
    enum Capture: Int {
        case other, micPermission, micUnavailable, micConfiguration, micStart, micDisconnected, micInterrupted, audioFormat, displayUnavailable
        case systemPermission, systemStart, systemOverrun, systemTimeout
    }
    enum Calendar: String {
        case unsignedApp, accessOff, calendarMissing, clientFile, signInDeclined, wrongScope, notConnected, revokeFailed, tooManyEvents
    }
    let message: String
    let httpStatus: Int?
    let reply: Reply?
    let calendar: Calendar?
    static func requiresReview(_ status: Int) -> Bool { [401, 403, 429, 503].contains(status) }
    var requiresReview: Bool { httpStatus.map(Self.requiresReview) ?? false }
    let diagnosticCode: Int
    init(_ message: String, httpStatus: Int? = nil, capture: Capture = .other, reply: Reply? = nil, calendar: Calendar? = nil) {
        self.message = message
        self.httpStatus = httpStatus
        self.reply = reply
        self.calendar = calendar
        diagnosticCode = capture.rawValue
    }
    var errorDescription: String? { message }
}
