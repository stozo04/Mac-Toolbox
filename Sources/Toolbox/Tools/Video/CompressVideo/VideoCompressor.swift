import AVFoundation
import VideoToolbox

enum VideoCompressError: LocalizedError, CustomNSError {
    case noVideo
    case cannotRead(String = "", underlying: NSError? = nil)
    case cannotWrite(String = "", underlying: NSError? = nil)

    static func cannotRead(_ error: Error?) -> VideoCompressError {
        .cannotRead(error?.localizedDescription ?? "", underlying: error as NSError?)
    }

    static func cannotWrite(_ error: Error?) -> VideoCompressError {
        .cannotWrite(error?.localizedDescription ?? "", underlying: error as NSError?)
    }

    var errorDescription: String? {
        switch self {
        case .noVideo: "This file has no video that can be read."
        case .cannotRead(let why, _): why.isEmpty ? "The video could not be read." : "The video could not be read. \(why)"
        case .cannotWrite(let why, _): why.isEmpty ? "The smaller video could not be saved." : "The smaller video could not be saved. \(why)"
        }
    }

    var failureReason: String? {
        if let reason = underlyingError?.localizedFailureReason { return reason }
        if let nested = underlyingError?.userInfo[NSUnderlyingErrorKey] as? NSError {
            return "\(nested.domain) \(nested.code): \(nested.localizedDescription)"
        }
        return nil
    }

    var errorUserInfo: [String: Any] {
        guard let underlyingError else { return [:] }
        var info: [String: Any] = [NSUnderlyingErrorKey: underlyingError]
        if let reason = failureReason { info[NSLocalizedFailureReasonErrorKey] = reason }
        return info
    }

    var underlyingError: NSError? {
        switch self {
        case .noVideo: nil
        case .cannotRead(_, let error), .cannotWrite(_, let error): error
        }
    }
}

struct VideoCompressResult: Equatable {
    let url: URL
    let originalBytes: Int64
    let newBytes: Int64
    let size: CGSize

    var savedBytes: Int64 { max(originalBytes - newBytes, 0) }
    /// 0...1
    var savedFraction: Double { originalBytes > 0 ? Double(savedBytes) / Double(originalBytes) : 0 }
}

enum VideoCompressOutcome: Equatable {
    case compressed(VideoCompressResult)
    /// The new file was not smaller, so it was thrown away and the original is all there is.
    case notSmaller(originalBytes: Int64, newBytes: Int64)
}

/// Saves a smaller copy of a video. The original is never touched.
enum VideoCompressor {
    enum ReadStage: String {
        case reload, start, read
    }

    /// The writer would not start; a plainer try may still work.
    struct StartFailure: Error { let underlying: VideoCompressError }

    /// The reader failed at start or mid-stream; transient ones can be retried on a fresh asset.
    struct ReadFailure: Error {
        let stage: ReadStage
        let error: VideoCompressError
        var isRetryable: Bool { VideoCompressor.isTransientReadError(error.underlyingError) }
    }

    static let readerRetryDelays: [Duration] = [.milliseconds(200), .milliseconds(500)]

    static func outputBase(for source: URL) -> String {
        source.deletingPathExtension().lastPathComponent + " (Compressed)"
    }

    /// AVFoundation read errors that can come from a busy decoder/compositor or media-service hiccup rather than a bad file.
    static func isTransientReadError(_ error: NSError?) -> Bool {
        guard let error else { return true }
        guard error.domain == AVFoundationErrorDomain else { return false }
        switch error.code {
        case AVError.unknown.rawValue,
             AVError.outOfMemory.rawValue,
             AVError.decoderTemporarilyUnavailable.rawValue,
             AVError.encoderTemporarilyUnavailable.rawValue,
             AVError.failedToLoadMediaData.rawValue,
             AVError.videoCompositorFailed.rawValue,
             AVError.failedToLoadSampleData.rawValue:
            return true
        default:
            return false
        }
    }

    static func compress(source: URL, settings: VideoCompressSettings, into folder: URL,
                         progress: @escaping @Sendable (Double) -> Void) async throws -> VideoCompressOutcome {
        var loaded = try await loadSource(source, settings: settings)
        let display = loaded.natural.applying(loaded.transform)
        let size = VideoCompressPlan.outputSize(source: CGSize(width: abs(display.width), height: abs(display.height)),
                                                maxShortSide: settings.maxSize.shortSide)
        // The picture is only re-rendered when it changes size; otherwise it is read as stored and turned by the file's own flag.
        let resized = size != CGSize(width: abs(display.width), height: abs(display.height))
        let bitrate = VideoCompressPlan.videoBitrate(size: size, frameRate: loaded.fps, settings: settings, sourceBitrate: loaded.dataRate)
        let originalBytes = fileSize(source)
        let output = BatchFiles.uniqueURL(in: folder, name: outputBase(for: source), ext: "mp4")

        return try await runAttempts(source: source, output: output) { plain, reloadAsset in
            try Task.checkCancellation()
            if reloadAsset {
                progress(0)
                do {
                    loaded = try await loadSource(source, settings: settings)
                } catch is CancellationError {
                    throw CancellationError()
                } catch let error as VideoCompressError {
                    throw error
                } catch {
                    throw ReadFailure(stage: .reload, error: .cannotRead(error))
                }
            }
            let job = try Job(source: loaded, size: size, resized: resized, bitrate: bitrate,
                              settings: settings, plain: plain, output: output)
            try await job.run(progress: progress)
            let newBytes = fileSize(output)
            if newBytes >= originalBytes {
                discard(output)
                return .notSmaller(originalBytes: originalBytes, newBytes: newBytes)
            }
            return .compressed(VideoCompressResult(url: output, originalBytes: originalBytes, newBytes: newBytes, size: size))
        }
    }

    /// Runs `attempt(plain, reloadAsset)`: falls back once to `plain = true` when the writer refuses to start,
    /// and retries transient reader failures on a fresh asset up to `retryDelays.count` times.
    static func runAttempts<Output>(
        source: URL,
        output: URL,
        retryDelays: [Duration] = readerRetryDelays,
        sleep: (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        attempt: (_ plain: Bool, _ reloadAsset: Bool) async throws -> Output
    ) async throws -> Output {
        var plain = false
        var reloadAsset = false
        var readRetries = 0
        while true {
            do {
                return try await attempt(plain, reloadAsset)
            } catch is CancellationError {
                discard(output)
                throw CancellationError()
            } catch let failure as StartFailure {
                discard(output)
                guard !plain else { throw failure.underlying }
                plain = true
                reloadAsset = false
            } catch let failure as ReadFailure {
                discard(output)
                guard failure.isRetryable, readRetries < retryDelays.count else { throw failure.error }
                let delay = retryDelays[readRetries]
                readRetries += 1
                Log.info("Video reader failed; retrying", category: "compress",
                         Log.details(failure.error, file: source, [
                             "attempt": String(readRetries),
                             "stage": failure.stage.rawValue,
                         ]))
                do {
                    try await sleep(delay)
                } catch {
                    discard(output)
                    throw error
                }
                discard(output)
                reloadAsset = true
            } catch {
                discard(output)
                throw error
            }
        }
    }

    private struct Source {
        let asset: AVURLAsset
        let track: AVAssetTrack
        let audioTracks: [AVAssetTrack]
        let audioFormat: (channels: Int, sampleRate: Double, bitrate: Int)
        let natural: CGSize
        let transform: CGAffineTransform
        let assetDuration: CMTime
        let duration: Double
        let fps: Double
        let dataRate: Double
        let isHDR: Bool
        let metadata: [AVMetadataItem]
    }

    private static func loadSource(_ source: URL, settings: VideoCompressSettings) async throws -> Source {
        let asset = AVURLAsset(url: source)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw VideoCompressError.noVideo }
        let assetDuration = try await asset.load(.duration)
        let duration = assetDuration.seconds
        let natural = try await track.load(.naturalSize)
        let transform = try await track.load(.preferredTransform)
        let fps = Double(try await track.load(.nominalFrameRate))
        let dataRate = Double(try await track.load(.estimatedDataRate))
        let formats = try await track.load(.formatDescriptions)
        let metadata = (try? await asset.load(.metadata)) ?? []
        let audioTracks = settings.removeAudio ? [] : try await asset.loadTracks(withMediaType: .audio)
        var audioChannels = 2
        var audioRate = 48_000.0
        if let first = audioTracks.first, let any = try await first.load(.formatDescriptions).first,
           let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(any)?.pointee {
            audioChannels = Int(asbd.mChannelsPerFrame)
            audioRate = asbd.mSampleRate
        }
        let audioFormat = VideoCompressPlan.audioFormat(channels: audioChannels, sampleRate: audioRate, quality: settings.quality)
        return Source(asset: asset, track: track, audioTracks: audioTracks, audioFormat: audioFormat,
                      natural: natural, transform: transform, assetDuration: assetDuration, duration: duration,
                      fps: fps, dataRate: dataRate, isHDR: formats.contains(where: isHDR), metadata: metadata)
    }

    static func discard(_ output: URL) {
        let manager = FileManager.default
        try? manager.removeItem(at: output)
        let folder = output.deletingLastPathComponent()
        let scratchPrefix = output.lastPathComponent + ".sb-"
        for name in (try? manager.contentsOfDirectory(atPath: folder.path)) ?? [] where name.hasPrefix(scratchPrefix) {
            try? manager.removeItem(at: folder.appendingPathComponent(name))
        }
    }

    private static func fileSize(_ url: URL) -> Int64 {
        Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
    }

    /// HLG and PQ video holds more brightness than a normal screen shows; it is turned into standard video so it looks right everywhere.
    private static func isHDR(_ description: CMFormatDescription) -> Bool {
        guard let transfer = CMFormatDescriptionGetExtension(description, extensionKey: kCMFormatDescriptionExtension_TransferFunction) as? String
        else { return false }
        return transfer == kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String
            || transfer == kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ as String
    }

    /// One reader-to-writer pass over a file.
    private final class Job: @unchecked Sendable {
        private struct Lane {
            let output: AVAssetReaderOutput
            let input: AVAssetWriterInput
        }

        private let reader: AVAssetReader
        private let writer: AVAssetWriter
        private let video: Lane
        private let audio: Lane?
        private let duration: Double
        private let lock = NSLock()
        private var gates: [Gate] = []
        private var isCancelled = false
        private let settled = Gate()

        /// Lets a waiting pump be released from outside: a cancelled writer never asks for more samples, so it can't release itself.
        private final class Gate: @unchecked Sendable {
            private let lock = NSLock()
            private var continuation: CheckedContinuation<Void, Never>?
            private var opened = false
            func hold(_ continuation: CheckedContinuation<Void, Never>) {
                lock.lock()
                if opened { lock.unlock(); continuation.resume() } else { self.continuation = continuation; lock.unlock() }
            }
            func open() {
                lock.lock()
                opened = true
                let waiting = continuation
                continuation = nil
                lock.unlock()
                waiting?.resume()
            }
        }

        private func cancel() {
            lock.lock()
            let first = !isCancelled
            isCancelled = true
            let waiting = gates
            if first {
                reader.cancelReading()
                writer.cancelWriting()
            }
            lock.unlock()
            guard first else { return }
            waiting.forEach { $0.open() }
            settled.open()
        }

        private func finishCancelling() async {
            cancel()
            await withCheckedContinuation { settled.hold($0) }
        }

        init(source: Source, size: CGSize, resized: Bool, bitrate: Int,
             settings: VideoCompressSettings, plain: Bool, output: URL) throws {
            self.duration = source.duration
            do {
                reader = try AVAssetReader(asset: source.asset)
            } catch {
                throw ReadFailure(stage: .start, error: .cannotRead(error))
            }

            var readSettings: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
            if source.isHDR {
                readSettings[AVVideoColorPropertiesKey] = [
                    AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                    AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                    AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
                ]
            }
            let videoOutput: AVAssetReaderOutput
            if resized {
                // Some files turn the picture without moving it back into view (no translation in the matrix); put its corner at the origin.
                let shown = CGRect(origin: .zero, size: source.natural).applying(source.transform)
                let upright = source.transform.concatenating(CGAffineTransform(translationX: -shown.minX, y: -shown.minY))
                let sx = size.width / max(shown.width, 1), sy = size.height / max(shown.height, 1)
                let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: source.track)
                layer.setTransform(upright.concatenating(CGAffineTransform(scaleX: sx, y: sy)), at: .zero)
                let instruction = AVMutableVideoCompositionInstruction()
                instruction.timeRange = CMTimeRange(start: .zero, duration: source.assetDuration)
                instruction.layerInstructions = [layer]
                let composition = AVMutableVideoComposition()
                composition.renderSize = size
                composition.frameDuration = CMTime(value: 1, timescale: source.fps > 1 ? CMTimeScale(source.fps.rounded()) : 30)
                composition.instructions = [instruction]
                let composed = AVAssetReaderVideoCompositionOutput(videoTracks: [source.track], videoSettings: readSettings)
                composed.videoComposition = composition
                videoOutput = composed
            } else {
                videoOutput = AVAssetReaderTrackOutput(track: source.track, outputSettings: readSettings)
            }
            videoOutput.alwaysCopiesSampleData = false
            guard reader.canAdd(videoOutput) else { throw VideoCompressError.cannotRead() }
            reader.add(videoOutput)

            writer = try AVAssetWriter(outputURL: output, fileType: .mp4)
            writer.shouldOptimizeForNetworkUse = true
            writer.metadata = plain ? [] : source.metadata

            // Re-rendered video is already turned upright; otherwise the frames stay as stored and the file's own rotation flag is kept.
            let encoded = resized ? size : CGSize(width: abs(source.natural.width), height: abs(source.natural.height))
            var compression: [String: Any] = [
                AVVideoAverageBitRateKey: bitrate,
                AVVideoMaxKeyFrameIntervalDurationKey: 2,
            ]
            if source.fps > 1 { compression[AVVideoExpectedSourceFrameRateKey] = source.fps }
            if settings.codec == .h264 { compression[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel }
            var videoSettings: [String: Any] = [
                AVVideoCodecKey: settings.codec == .hevc ? AVVideoCodecType.hevc : AVVideoCodecType.h264,
                AVVideoWidthKey: Int(encoded.width),
                AVVideoHeightKey: Int(encoded.height),
                AVVideoCompressionPropertiesKey: compression,
            ]
            if !plain {
                videoSettings[AVVideoEncoderSpecificationKey] =
                    [kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder as String: settings.hardwareEncoder]
            }
            let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
            videoInput.expectsMediaDataInRealTime = false
            videoInput.transform = resized ? .identity : source.transform
            guard writer.canAdd(videoInput) else { throw VideoCompressError.cannotWrite() }
            writer.add(videoInput)
            video = Lane(output: videoOutput, input: videoInput)

            if source.audioTracks.isEmpty {
                audio = nil
            } else {
                let format = source.audioFormat
                let audioOutput = AVAssetReaderAudioMixOutput(audioTracks: source.audioTracks, audioSettings: [
                    AVFormatIDKey: kAudioFormatLinearPCM,
                    AVSampleRateKey: format.sampleRate,
                    AVNumberOfChannelsKey: format.channels,
                    AVLinearPCMBitDepthKey: 16,
                    AVLinearPCMIsFloatKey: false,
                    AVLinearPCMIsBigEndianKey: false,
                    AVLinearPCMIsNonInterleaved: false,
                ])
                audioOutput.alwaysCopiesSampleData = false
                let audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC,
                    AVSampleRateKey: format.sampleRate,
                    AVNumberOfChannelsKey: format.channels,
                    AVEncoderBitRateKey: format.bitrate,
                ])
                audioInput.expectsMediaDataInRealTime = false
                if reader.canAdd(audioOutput), writer.canAdd(audioInput) {
                    reader.add(audioOutput)
                    writer.add(audioInput)
                    audio = Lane(output: audioOutput, input: audioInput)
                } else {
                    audio = nil
                }
            }
        }

        func run(progress: @escaping @Sendable (Double) -> Void) async throws {
            try Task.checkCancellation()
            guard writer.startWriting() else { throw StartFailure(underlying: .cannotWrite(writer.error)) }
            guard reader.startReading() else {
                writer.cancelWriting()
                throw ReadFailure(stage: .start, error: .cannotRead(reader.error))
            }
            writer.startSession(atSourceTime: .zero)

            let videoQueue = DispatchQueue(label: "compress.video")
            let audioQueue = DispatchQueue(label: "compress.audio")
            await withTaskCancellationHandler {
                async let pictureDone: Void = pump(video, queue: videoQueue, progress: progress)
                async let soundDone: Void = pumpSound(queue: audioQueue)
                _ = await (pictureDone, soundDone)
            } onCancel: {
                cancel()
            }

            if Task.isCancelled || writer.status == .cancelled {
                await finishCancelling()
                await drain(videoQueue)
                if audio != nil { await drain(audioQueue) }
                throw CancellationError()
            }
            if reader.status == .failed {
                writer.cancelWriting()
                throw ReadFailure(stage: .read, error: .cannotRead(reader.error))
            }
            guard writer.status == .writing else { throw VideoCompressError.cannotWrite(writer.error) }
            await writer.finishWriting()
            guard writer.status == .completed else { throw VideoCompressError.cannotWrite(writer.error) }
            progress(1)
        }

        private func drain(_ queue: DispatchQueue) async {
            await withCheckedContinuation { continuation in
                queue.async { continuation.resume() }
            }
        }

        private func pumpSound(queue: DispatchQueue) async {
            guard let audio else { return }
            await pump(audio, queue: queue, progress: nil)
        }

        /// Moves samples from reader to writer until the reader runs dry or something stops.
        private func pump(_ lane: Lane, queue: DispatchQueue, progress: (@Sendable (Double) -> Void)?) async {
            var reported = 0.0
            let gate = Gate()
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                // Hold the lock across requestMediaDataWhenReady so cancel() cannot put the input into a terminal state first.
                lock.lock()
                if isCancelled || writer.status != .writing {
                    lock.unlock()
                    done.resume()
                    return
                }
                gates.append(gate)
                gate.hold(done)
                var finished = false
                lane.input.requestMediaDataWhenReady(on: queue) { [writer, duration] in
                    while lane.input.isReadyForMoreMediaData, !finished {
                        guard writer.status == .writing, let sample = lane.output.copyNextSampleBuffer(), lane.input.append(sample) else {
                            finished = true
                            if writer.status == .writing { lane.input.markAsFinished() }
                            gate.open()
                            return
                        }
                        if let progress, duration > 0 {
                            let p = min(CMSampleBufferGetPresentationTimeStamp(sample).seconds / duration, 1)
                            if p - reported >= 0.01 { reported = p; progress(p) }
                        }
                    }
                }
                lock.unlock()
            }
        }
    }
}
