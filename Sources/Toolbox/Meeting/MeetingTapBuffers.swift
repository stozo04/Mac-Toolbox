import AVFoundation

/// Core Audio owns its input only for the duration of the callback. Each slot owns
/// a bounded copy. The capture queue alone interleaves, resamples and yields frames.
final class MeetingTapBuffer {
    private var data = [Float](repeating: 0, count: 16_384)
    private var planar = false
    private var channels = 0
    private(set) var frames = 0
    private(set) var hostTime: UInt64 = 0

    func copy(_ list: UnsafePointer<AudioBufferList>, at stamp: AudioTimeStamp) -> Bool {
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: list))
        guard (1...2).contains(buffers.count), let first = buffers.first,
              (1...2).contains(first.mNumberChannels), stamp.mFlags.contains(.hostTimeValid) else { return false }
        planar = buffers.count == 2
        let bytes = Int(first.mDataByteSize)
        let stride = Int(first.mNumberChannels) * MemoryLayout<Float>.stride
        guard bytes.isMultiple(of: stride), bytes * buffers.count <= data.count * MemoryLayout<Float>.stride else { return false }
        frames = bytes / stride
        channels = planar ? 2 : Int(first.mNumberChannels)
        hostTime = stamp.mHostTime
        if frames == 0 { return true }
        guard let source = first.mData else { return false }
        return data.withUnsafeMutableBytes { destination in
            guard let base = destination.baseAddress else { return false }
            base.copyMemory(from: source, byteCount: bytes)
            if planar {
                guard first.mNumberChannels == 1, let last = buffers.last, last.mNumberChannels == 1,
                      last.mDataByteSize == first.mDataByteSize, let right = last.mData else { return false }
                base.advanced(by: bytes).copyMemory(from: right, byteCount: bytes)
            }
            return true
        }
    }

    func stereo() -> [Float] {
        if !planar && channels == 2 { return Array(data.prefix(frames * 2)) }
        var output = [Float]()
        output.reserveCapacity(frames * 2)
        for index in 0..<frames {
            output.append(data[index])
            output.append(data[planar ? frames + index : index])
        }
        return output
    }
}

struct MeetingTapFormat {
    let rate: Double
    private var position = 0.0

    init(_ format: AudioStreamBasicDescription) throws {
        guard format.mFormatID == kAudioFormatLinearPCM, format.mBitsPerChannel == 32,
              format.mFormatFlags & kAudioFormatFlagIsFloat != 0, format.mFormatFlags & kAudioFormatFlagIsBigEndian == 0,
              (1...2).contains(format.mChannelsPerFrame), (8_000...384_000).contains(format.mSampleRate) else {
            throw MeetingFailure("Unsupported system audio format. Check the output device.", capture: .audioFormat)
        }
        rate = format.mSampleRate
    }

    mutating func convert(_ buffer: MeetingTapBuffer, since start: Double, through cutoff: Double = .infinity) -> (samples: [Float], end: Double)? {
        // The first sample's hardware timestamp uses the host uptime clock. A late delivery
        // must never admit samples from before both inputs were armed.
        let first = AVAudioTime.seconds(forHostTime: buffer.hostTime) * 1_000
        guard first >= start, buffer.frames > 0 else { return nil }
        let end = first + Double(buffer.frames) * 1_000 / rate
        guard end <= cutoff else { return nil }
        let samples = buffer.stereo()
        let target = AudioMixer.sampleRate
        if rate == target { return (samples, end) }

        // Carry fractional frames across callbacks. Rounding each 44.1 kHz buffer
        // independently would move the transcript several seconds per hour.
        let limit = Double(buffer.frames) * target
        var output = [Float]()
        output.reserveCapacity(Int(ceil(limit / rate)) * 2)
        while position < limit {
            let index = Int(position / target)
            let next = min(index + 1, buffer.frames - 1)
            let fraction = Float(position / target - Double(index))
            for channel in 0..<2 {
                output.append(samples[2 * index + channel] * (1 - fraction) + samples[2 * next + channel] * fraction)
            }
            position += rate
        }
        position -= limit
        return (output, end)
    }
}

/// A single producer (the device) and a single consumer (the serial capture queue).
/// The producer never waits for conversion, microphone callbacks or speech recognition.
final class MeetingTapQueue: @unchecked Sendable {
    private static let capacity = 16
    private let slots = (0..<capacity).map { _ in MeetingTapBuffer() }
    private let free = DispatchSemaphore(value: capacity)
    private let receive: @Sendable (MeetingTapBuffer) -> Void
    private let queue: DispatchQueue
    private let fail: @Sendable (MeetingFailure) -> Void
    private var writer = 0
    private var failed = false

    init(queue: DispatchQueue, receive: @escaping @Sendable (MeetingTapBuffer) -> Void,
         fail: @escaping @Sendable (MeetingFailure) -> Void) {
        self.queue = queue
        self.fail = fail
        self.receive = receive
    }

    func submit(_ input: UnsafePointer<AudioBufferList>, at stamp: AudioTimeStamp) {
        guard !failed, input.pointee.mNumberBuffers > 0, input.pointee.mBuffers.mDataByteSize > 0 else { return }
        guard free.wait(timeout: .now()) == .success else {
            failed = true
            queue.async { [fail] in fail(MeetingFailure("System audio fell behind. Close busy apps and try again.", capture: .systemOverrun)) }
            return
        }
        let index = writer
        guard slots[index].copy(input, at: stamp) else {
            free.signal()
            failed = true
            queue.async { [fail] in fail(MeetingFailure("Unsupported system audio format. Check the output device.", capture: .audioFormat)) }
            return
        }
        writer = (writer + 1) % slots.count
        // Each admitted block owns its slot and semaphore permit until it drains,
        // even if stopping the device releases the producer immediately.
        queue.async { [self] in
            receive(slots[index])
            free.signal()
        }
    }
}
