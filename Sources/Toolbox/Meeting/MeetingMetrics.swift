import Foundation

/// Keep data from the meeting out of both local logs and the recent-event trail.
/// Use system uptime for elapsed time, independent of date or clock corrections.
struct MeetingMetrics: Sendable {
    let run = String(UUID().uuidString.prefix(8))
    static var now: Double { ProcessInfo.processInfo.systemUptime * 1_000 }

    static func elapsed(_ start: Double) -> Int { max(0, Int((now - start).rounded())) }

    enum Stage: String, CaseIterable {
        case documents, preparation, capture, draft, endpoint, transcription, speaker, matching, practiceImport, references, referenceEndToEnd
        case localOpening, localCompletion, localEndToEnd, cloudEndToEnd, modelLoad, audioQueue, startup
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
                     "SCStreamErrorDomain", "com.apple.ScreenCaptureKit.SCStreamErrorDomain"]
        let failure = error as? MeetingFailure
        let audio = error as? MeetingTapFailure
        let domain = failure?.httpStatus != nil ? "MeetingHTTP" : known.contains(ns.domain) ? ns.domain : "Meeting"
        let redacted = NSError(domain: audio == nil ? domain : NSOSStatusErrorDomain, code: audio.map { Int($0.status) } ?? failure?.httpStatus ?? ns.code,
                               userInfo: [NSLocalizedDescriptionKey: "Meeting operation failed"])
        var details = Log.details(redacted)
        if let audio { details["audio_step"] = audio.operation.rawValue }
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
    private var lastWarning = [MeetingMetrics.Stage: Double]()
    private var lastSummary = MeetingMetrics.now

    func begin() {
        metrics = MeetingMetrics()
        stats = [:]
        cancelled = 0
        dropped = 0
        lastWarning = [:]
        lastSummary = MeetingMetrics.now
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

    func cancelledReply() {
        cancelled += 1
        metrics.event("Stopped a pending coaching reply", ["cancelled": cancelled])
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
    enum Capture: Int {
        case other, micPermission, micUnavailable, micConfiguration, micStart, micDisconnected, micInterrupted, audioFormat, displayUnavailable
        case systemPermission, systemStart, systemOverrun, systemTimeout
    }
    let message: String
    let httpStatus: Int?
    let diagnosticCode: Int
    init(_ message: String, httpStatus: Int? = nil, capture: Capture = .other) {
        self.message = message
        self.httpStatus = httpStatus
        diagnosticCode = capture.rawValue
    }
    var errorDescription: String? { message }
}
