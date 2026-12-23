import AVFoundation

/// Keep the chosen recording open across pauses. Never adopt a replacement file at the same path.
actor MeetingReplay {
    private struct Identity: Equatable {
        let device: UInt64
        let inode: UInt64
        let bytes: UInt64
        let modification: Date

        init(_ url: URL) throws {
            let values = try FileManager.default.attributesOfItem(atPath: url.path)
            guard let device = values[.systemNumber] as? NSNumber, let inode = values[.systemFileNumber] as? NSNumber,
                  let bytes = values[.size] as? NSNumber, let modification = values[.modificationDate] as? Date else {
                throw MeetingFailure("Can’t verify this recording. Choose another file.")
            }
            self.device = device.uint64Value
            self.inode = inode.uint64Value
            self.bytes = bytes.uint64Value
            self.modification = modification
        }
    }

    private let url: URL
    private var source: AVAudioFile?
    private var identity: Identity?
    private var fraction = 0.0

    init(_ url: URL) { self.url = url.resolvingSymlinksInPath() }

    func prepare(from frame: Int) throws {
        guard let current = try? Identity(url), identity == nil || identity == current else {
            throw MeetingFailure("The practice recording is unavailable or changed. Restore it to resume, or end the meeting.")
        }
        let file = try source ?? AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        let format = file.processingFormat
        guard file.length > 0, (8_000...192_000).contains(format.sampleRate), format.channelCount > 0,
              try Identity(url) == current else { throw MeetingFailure("Choose a readable audio recording.") }
        let position = min(Double(file.length), Double(frame) * 320 * (format.sampleRate / 16_000))
        file.framePosition = AVAudioFramePosition(position)
        guard file.framePosition == AVAudioFramePosition(position) else { throw MeetingFailure("Couldn’t resume the practice recording here.") }
        fraction = position - Double(file.framePosition)
        identity = current
        source = file
    }

    func feed(to stream: MeetingFrameStream.Continuation) async throws {
        guard let file = source, let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 4_096) else {
            throw MeetingFailure("Choose a readable audio recording.")
        }
        let format = file.processingFormat
        let ratio = format.sampleRate / 16_000
        var inputPosition = fraction
        var frames = MeetingFrameBuffer()
        var processed = 0
        let epoch = MeetingMetrics.now
        let clock = ContinuousClock()
        let origin = clock.now
        while file.framePosition < file.length {
            try Task.checkCancellation()
            try file.read(into: buffer)
            guard let channels = buffer.floatChannelData, buffer.frameLength > 0 else { break }
            var samples: [Float] = []
            while inputPosition < Double(buffer.frameLength) {
                var sample: Float = 0
                for channel in 0..<Int(format.channelCount) { sample += channels[channel][Int(inputPosition)] }
                samples.append(sample.isFinite ? max(-1, min(1, sample / Float(format.channelCount))) : 0)
                inputPosition += ratio
            }
            inputPosition -= Double(buffer.frameLength)
            processed += samples.count
            let chunks = frames.append(samples, track: .system, at: epoch + Double(processed) / 16, flush: file.framePosition >= file.length)
            for frame in chunks {
                try await clock.sleep(until: origin + .milliseconds(frame.number * 20))
                if case .terminated = stream.yield(frame) { return }
            }
        }
        stream.finish()
    }
}
