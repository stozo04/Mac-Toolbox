import AVFoundation
import Speech

typealias MeetingSpeechSink = @Sendable (MeetingUtterance) async -> Void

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
        let transcriber = Speech.SpeechTranscriber(locale: locale, preset: .progressiveTranscription)
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]),
              format.sampleRate == 16_000, format.channelCount == 1, format.commonFormat == .pcmFormatInt16 else {
            throw MeetingFailure("The English Apple Speech model is unavailable. Choose another speech engine.")
        }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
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
                    let end = result.range.end.seconds
                    await sink(MeetingUtterance(track: track, text: text, final: result.isFinal, offset: max(0, offset),
                                                 endOffset: end.isFinite ? end : nil, revisesStart: true))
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
        if request == nil {
            guard quiet == 0 else { return }
            start(frame.number)
        }
        request?.append(try MeetingAppleSpeech.pcm(frame, format: format))
        if quiet >= 24 || frame.number - first >= 2_250 {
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
        self.request = request
        running[id] = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let final = result?.isFinal == true
            let text = result?.bestTranscription.formattedString
            let duration = result?.bestTranscription.segments.last.map { $0.timestamp + $0.duration }
            Task { @MainActor in
                guard let self, self.running[id] != nil else { return }
                if let text, final || self.active == id {
                    let offset = Double(number - 1) / 50
                    await self.sink(.init(track: self.track, text: text, final: final, offset: offset, endOffset: duration.map { offset + $0 }))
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
