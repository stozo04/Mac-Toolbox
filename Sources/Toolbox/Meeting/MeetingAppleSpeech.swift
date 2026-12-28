import AVFoundation
import Speech

typealias MeetingSpeechSink = MeetingRun.Output

protocol MeetingAppleInput: AnyObject {
    func push(_ frame: MeetingAudioFrame) async throws
    func finish() async throws
    func cancel() async
}

enum MeetingAppleSpeech {
    static func make(track: MeetingTrack, sink: @escaping MeetingSpeechSink,
                     failed: @escaping @Sendable (Error) -> Void) async throws -> MeetingAppleInput {
        #if compiler(>=6.2)
        if #available(macOS 26, *), Speech.SpeechTranscriber.isAvailable,
           let locale = await Speech.SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "en-US")),
           await Speech.SpeechTranscriber.installedLocales.contains(locale) {
            return try await MeetingAppleAnalyzer(locale: locale, track: track, sink: sink, failed: failed)
        }
        #endif
        guard SpeechTranscriber.canAskForPermission() else {
            throw MeetingFailure("Open the signed Toolbox app to allow speech recognition.")
        }
        let status = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        guard status == .authorized else {
            throw MeetingFailure("Allow Speech Recognition in System Settings or use the NVIDIA speech models.")
        }
        return try await MeetingAppleLegacy(track: track, sink: sink, failed: failed)
    }

    static func pcm(_ frame: MeetingAudioFrame, format: AVAudioFormat) throws -> AVAudioPCMBuffer {
        guard frame.samples.count == 320,
              let audio = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 320),
              let values = audio.int16ChannelData?.pointee else { throw MeetingFailure("Couldn’t prepare Apple Speech audio.") }
        audio.frameLength = 320
        for (i, value) in frame.samples.enumerated() {
            values[i] = Int16(max(-1, min(1, value)) * 32_767)
        }
        return audio
    }
}

#if compiler(>=6.2)
@available(macOS 26, *)
private final class MeetingAppleAnalyzer: MeetingAppleInput {
    private let analyzer: SpeechAnalyzer
    private let feed: AsyncStream<AnalyzerInput>.Continuation
    private let format: AVAudioFormat
    private let reader: Task<Void, Error>

    init(locale: Locale, track: MeetingTrack, sink: @escaping MeetingSpeechSink,
         failed: @escaping @Sendable (Error) -> Void) async throws {
        let transcriber = Speech.SpeechTranscriber(locale: locale, preset: .timeIndexedProgressiveTranscription)
        // Let Apple's local detector disambiguate a long quiet gap. Without
        // it a final can wait for the next utterance on the same track.
        let detector = SpeechDetector(detectionOptions: .init(sensitivityLevel: .medium), reportResults: false)
        let modules: [any SpeechModule] = [transcriber, detector]
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: modules),
              format.sampleRate == 16_000, format.channelCount == 1, format.commonFormat == .pcmFormatInt16 else {
            throw MeetingFailure("The English Apple Speech model is unavailable. Choose another speech engine.")
        }
        let analyzer = SpeechAnalyzer(modules: modules)
        try await analyzer.prepareToAnalyze(in: format)
        let (stream, feed) = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .bufferingNewest(150))
        try await analyzer.start(inputSequence: stream)
        self.analyzer = analyzer
        self.feed = feed
        self.format = format
        reader = Task {
            do {
                for try await result in transcriber.results {
                    try Task.checkCancellation()
                    let text = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
                    let offset = result.range.start.seconds
                    guard offset.isFinite else { continue }
                    // Apple may finalize an entire quiet interval at the next
                    // utterance. Only the spoken words belong to this answer.
                    let lastWord = result.isFinal ? result.text.runs.compactMap(\.audioTimeRange).last?.end.seconds : nil
                    let end = lastWord.flatMap { $0.isFinite && $0 >= offset ? $0 : nil } ?? result.range.end.seconds
                    await sink(.text(.init(track: track, text: text, final: result.isFinal, offset: max(0, offset),
                                           endOffset: end.isFinite ? end : nil, revisesStart: true)))
                }
            } catch {
                if !Task.isCancelled { failed(error) }
                throw error
            }
        }
    }

    func push(_ frame: MeetingAudioFrame) async throws {
        let buffer = try MeetingAppleSpeech.pcm(frame, format: format)
        switch feed.yield(AnalyzerInput(buffer: buffer)) {
        case .enqueued: break
        case .dropped: throw MeetingFailure("Apple Speech fell behind the call. Try NVIDIA or use one input.")
        default: throw MeetingFailure("Apple Speech stopped accepting audio.")
        }
    }

    func finish() async throws {
        feed.finish()
        try await analyzer.finalizeAndFinishThroughEndOfInput()
        try await reader.value
    }

    func cancel() async {
        feed.finish()
        reader.cancel()
        await analyzer.cancelAndFinishNow()
    }
}
#endif

/// Legacy Apple requests can finalize in either order across their 45-second
/// limit. Keep the cut and its next acoustic event with the request they belong
/// to. Drafts still arrive immediately and only completed rows wait for order.
struct MeetingAppleSegments {
    static let quietFrames = 24
    private struct Part {
        let id: UUID
        let offset: Double
        var done = false
        var result: MeetingUtterance?
        var quietAtCut: Int?
        var voicedEnd: Double?
        var activity: MeetingSignal.Activity?
    }

    private var parts = [Part]()
    private var waiting: UUID?

    mutating func start(_ id: UUID, offset: Double) { parts.append(Part(id: id, offset: offset)) }

    mutating func cut(_ id: UUID, frame: Int, quiet: Int) {
        guard let index = parts.firstIndex(where: { $0.id == id }) else { return }
        parts[index].quietAtCut = quiet * 20
        parts[index].voicedEnd = Double(frame - quiet) / 50
        waiting = id
    }

    mutating func activity(quiet: Int) -> MeetingSignal.Activity? {
        guard let id = waiting, quiet == 0 || quiet >= Self.quietFrames else { return nil }
        waiting = nil
        let event: MeetingSignal.Activity = quiet == 0 ? .continuing : .quiet
        guard let index = parts.firstIndex(where: { $0.id == id }) else { return event }
        parts[index].activity = event
        return nil
    }

    mutating func finish(_ id: UUID, track: MeetingTrack, result: MeetingUtterance?) -> [MeetingSignal] {
        guard let index = parts.firstIndex(where: { $0.id == id }) else { return [] }
        parts[index].result = result
        parts[index].done = true
        var signals = [MeetingSignal]()
        while let next = parts.first, next.done {
            parts.removeFirst()
            guard var turn = next.result, !turn.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                // An empty final and a no-speech result both retract only this
                // request's provisional row. Quiet also settles an earlier cut.
                signals.append(.text(.init(track: track, text: "", final: true, offset: next.offset)))
                signals.append(.speech(track, .quiet))
                continue
            }
            if let quiet = next.quietAtCut {
                turn.forced = true
                turn.quietMS = quiet
                turn.endOffset = next.voicedEnd
            }
            signals.append(.text(turn))
            if let activity = next.activity { signals.append(.speech(track, activity)) }
        }
        return signals
    }
}

/// Older systems must explicitly support offline recognition. No automatic switch to Apple's servers.
@MainActor
private final class MeetingAppleLegacy: MeetingAppleInput {
    private let recognizer: SFSpeechRecognizer
    private let track: MeetingTrack
    private let format: AVAudioFormat
    private let sink: MeetingSpeechSink
    private let failed: @Sendable (Error) -> Void
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var running: [UUID: SFSpeechRecognitionTask] = [:]
    private var finishing = false
    private var failure: Error?
    private var first = 0
    private var quiet = 0
    private var segments = MeetingAppleSegments()
    private var active: UUID?
    private var waiter: CheckedContinuation<Void, Never>?

    init(track: MeetingTrack, sink: @escaping MeetingSpeechSink, failed: @escaping @Sendable (Error) -> Void) throws {
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US")), recognizer.supportsOnDeviceRecognition,
              let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: false) else {
            throw MeetingFailure("Install English on-device speech or choose the NVIDIA models.")
        }
        self.recognizer = recognizer
        self.track = track
        self.sink = sink
        self.format = format
        self.failed = failed
    }

    func push(_ frame: MeetingAudioFrame) async throws {
        guard !finishing else { return }
        quiet = frame.level < 0.002 ? quiet + 1 : 0
        if let activity = segments.activity(quiet: quiet) { await sink(.speech(track, activity)) }
        if request == nil {
            guard quiet == 0 else { return }
            start(frame.number)
        }
        request?.append(try MeetingAppleSpeech.pcm(frame, format: format))
        if quiet >= MeetingAppleSegments.quietFrames || frame.number - first >= 2_250 {
            if quiet < MeetingAppleSegments.quietFrames, let active { segments.cut(active, frame: frame.number, quiet: quiet) }
            request?.endAudio()
            request = nil
            active = nil
        }
    }

    private func start(_ number: Int) {
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        let id = UUID()
        first = number
        active = id
        let offset = Double(number - 1) / 50
        segments.start(id, offset: offset)
        self.request = request
        running[id] = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let final = result?.isFinal == true
            let text = result?.bestTranscription.formattedString
            let duration = result?.bestTranscription.segments.last.map { $0.timestamp + $0.duration }
            Task { @MainActor in
                guard let self, self.running[id] != nil else { return }
                let turn = text.map { MeetingUtterance(track: self.track, text: $0, final: final, offset: offset, endOffset: duration.map { offset + $0 }) }
                if final || error != nil {
                    let signals = self.segments.finish(id, track: self.track, result: final ? turn : nil)
                    for signal in signals { await self.sink(signal) }
                } else if let turn, self.active == id {
                    await self.sink(.text(turn))
                }
                if let error, (error as NSError).code != 1110 {
                    self.failure = error
                    if !self.finishing { self.failed(error) }
                }
                if final || error != nil {
                    self.running[id] = nil
                    if self.active == id { self.request = nil; self.active = nil }
                    if self.running.isEmpty { self.waiter?.resume(); self.waiter = nil }
                }
            }
        }
    }

    func finish() async throws {
        finishing = true
        request?.endAudio()
        if let failure { throw failure }
        guard !running.isEmpty else { return }
        let timeout = Task {
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            self.failure = MeetingFailure("Apple Speech timed out while finishing. The last turn may be incomplete.")
            await cancel()
        }
        await withCheckedContinuation { waiter = $0 }
        timeout.cancel()
        if let failure { throw failure }
    }

    func cancel() async {
        finishing = true
        for task in running.values { task.cancel() }
        running.removeAll()
        waiter?.resume()
        waiter = nil
    }
}
