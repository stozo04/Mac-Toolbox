import Foundation

enum MeetingSignal: Sendable {
    case waitingForAudio
    case ready(Double, microphoneID: String? = nil)
    case text(MeetingUtterance)
    case speech(MeetingTrack, Activity)
    case previewFailed(Int)
    enum Activity { case continuing, quiet }
    case levels(Float, Float)
    case health(Health)
    case waitForModel(Int)
    case missing(Int)

    struct Health: Sendable {
        var levels = MeetingAudioLevels()
        var frames: Int { levels.frames }
        var microphone = 0
        var call = 0
        var peakQueue = 0
        var sumQueue = 0
        var peakProcessing = 0
        var clipped = 0

        var counts: [String: Int] {
            ["frames": frames, "mic_frames": microphone, "call_frames": call, "peak_queue_ms": peakQueue, "mean_queue_ms": sumQueue / max(1, frames),
             "peak_processing_ms": peakProcessing, "quiet": frames - levels.active, "clipped": clipped, "peak_dbfs": levels.peakDB]
        }
    }
}

protocol MeetingRunning: Actor {
    func run(from frame: Int) async throws
    func stop() async
}

/// Owns one input pipeline. Capture never waits for recognition or the coach. Stop closes capture first, then drains queued work.
actor MeetingRun: MeetingRunning {
    typealias Output = @Sendable (MeetingSignal) async -> Void
    private let capture = MeetingCapture()
    private let settings: MeetingSettings
    private let file: MeetingReplay?
    private let warmup: MeetingWarmup
    private let folder: URL
    private let output: Output
    private let checkLevels: Bool
    private var replay: Task<Void, Never>?
    private var closing: Task<Void, Never>?
    private var apple = [MeetingTrack: MeetingAppleInput]()
    private var nvidia: MeetingNVIDIA?
    private var started = 0.0
    private var numbers = [MeetingTrack: Int]()
    private var health = MeetingSignal.Health()
    private var lastHealth = 0.0
    private var lastLevel = 0.0
    private var micPeak: Float = 0
    private var callPeak: Float = 0
    private var input: MeetingFrameStream.Continuation?

    init(settings: MeetingSettings, file: MeetingReplay?, warmup: MeetingWarmup, folder: URL,
         checkLevels: Bool = false, output: @escaping Output) {
        self.settings = settings
        self.file = file
        self.warmup = warmup
        self.folder = folder
        self.checkLevels = checkLevels
        self.output = output
    }

    private func prepare() async throws {
        guard !checkLevels else { return }
        let before = MeetingMetrics.now
        if settings.nvidia {
            nvidia = try await warmup.take(folder: folder, speakers: settings.labelSpeakers, remote: settings.system || file != nil)
        } else {
            let tracks: [MeetingTrack] = file != nil ? [.system] : [MeetingTrack.microphone, .system].filter {
                $0 == .microphone ? settings.microphone : settings.system
            }
            let output = output
            for track in tracks {
                try Task.checkCancellation()
                apple[track] = try await MeetingAppleSpeech.make(track: track, sink: { turn in
                    await output(.text(turn))
                }, failed: { [weak self] error in
                    Task { await self?.interrupt(error) }
                })
            }
        }
        await output(.waitForModel(MeetingMetrics.elapsed(before)))
    }

    func run(from frame: Int) async throws {
        // Release the model on success, cancellation and failure even if another task still retains the runner.
        defer { nvidia = nil }
        do {
            try await prepare()
            try Task.checkCancellation()
            guard closing == nil else { throw CancellationError() }
            let frames: MeetingFrameStream
            if let file {
                try await file.prepare(from: frame)
                try Task.checkCancellation()
                let (stream, feed) = MeetingFrameStream.makeStream(bufferingPolicy: .bufferingNewest(150))
                input = feed
                frames = stream
                replay = Task {
                    do { try await file.feed(to: feed) }
                    catch is CancellationError { feed.finish() }
                    catch { feed.finish(throwing: error) }
                }
            } else {
                // A macOS privacy dialog can pause device setup for several minutes.
                // The five-second meter and sharing start only after access is granted.
                let reminder = Task { [output] in
                    do { try await Task.sleep(for: .seconds(2)) } catch { return }
                    await output(.waitingForAudio)
                }
                defer { reminder.cancel() }
                started = try await capture.start(settings)
                frames = capture.frames
            }
            try Task.checkCancellation()
            if file != nil { started = MeetingMetrics.now }
            lastHealth = started
            await output(.ready(started, microphoneID: checkLevels ? capture.activeMicrophoneID : nil))
            let checkDeadline = checkLevels ? Task {
                do { try await Task.sleep(for: .seconds(5)) } catch { return }
                await self.stop()
            } : nil
            defer { checkDeadline?.cancel() }
            for try await frame in frames {
                try Task.checkCancellation()
                try await receive(frame)
            }
            await stop()
            if let nvidia {
                for turn in try await nvidia.drain() { await output(.text(turn)) }
            }
            for reader in apple.values { try await reader.finish() }
            if health.frames > 0 { await output(.health(health)) }
        } catch {
            await stop()
            for reader in apple.values { await reader.cancel() }
            if health.frames > 0 { await output(.health(health)) }
            throw error
        }
    }

    private func receive(_ frame: MeetingAudioFrame) async throws {
        let now = MeetingMetrics.now
        let skipped = frame.number - (numbers[frame.source] ?? 0) - 1
        numbers[frame.source] = frame.number
        if skipped > 0 { await output(.missing(skipped)) }
        let queue = MeetingMetrics.elapsed(frame.end)
        health.peakQueue = max(health.peakQueue, queue)
        health.sumQueue += queue
        let rms = frame.level
        health.levels.add(rms)
        if frame.samples.contains(where: { abs($0) >= 0.999 }) { health.clipped += 1 }
        if frame.source == .microphone {
            health.microphone += 1
            micPeak = max(micPeak, rms)
        } else {
            health.call += 1
            callPeak = max(callPeak, rms)
        }
        if now - lastLevel >= 100 {
            await output(.levels(micPeak, callPeak))
            micPeak = 0
            callPeak = 0
            lastLevel = now
        }
        if let nvidia {
            if let signal = try await nvidia.consume(frame, started: started) { await output(signal) }
        } else if let reader = apple[frame.source] { try await reader.push(frame) }
        health.peakProcessing = max(health.peakProcessing, MeetingMetrics.elapsed(now))
        if now - lastHealth >= 10_000 {
            await output(.health(health))
            lastHealth = now
            health = MeetingSignal.Health()
        }
    }

    private func interrupt(_ error: Error) {
        guard closing == nil else { return }
        if let input { input.finish(throwing: error) } else { capture.interrupt(error) }
    }

    func stop() async {
        // User stop and end-of-stream can race. Both must await hardware teardown before
        // the workspace can start a second recording or show the meeting as finished.
        if let closing { await closing.value; return }
        let shutdown = Task { [capture, replay, input] in
            if let input {
                input.finish()
                replay?.cancel()
                await replay?.value
            } else {
                await capture.stop()
            }
        }
        closing = shutdown
        await shutdown.value
    }
}
