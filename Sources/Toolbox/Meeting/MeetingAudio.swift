import AVFoundation
import CoreAudio
import ScreenCaptureKit

/// All recognition runs on 16 kHz mono frames. Keep track identity through downmixing and buffering.
struct MeetingAudioFrame: Sendable {
    let source: MeetingTrack
    let samples: [Float]
    let end: Double
    let number: Int
    var level: Float { (samples.reduce(0) { $0 + $1 * $1 } / Float(max(1, samples.count))).squareRoot() }
}

/// Measure every 20 ms frame even when the visible meter refreshes less frequently.
/// The two diagnostics each open just one input. Level summaries never contain audio.
struct MeetingAudioLevels: Sendable, Equatable {
    enum Result { case noFrames, silent, low, detected }
    static let threshold: Float = 0.00175
    private(set) var frames = 0
    private(set) var active = 0
    private(set) var peak: Float = 0

    mutating func add(_ rms: Float) {
        frames += 1
        guard rms.isFinite, rms > 0 else { return }
        peak = max(peak, rms)
        if rms >= Self.threshold { active += 1 }
    }

    mutating func merge(_ other: Self) {
        frames += other.frames
        active += other.active
        peak = max(peak, other.peak)
    }

    var result: Result {
        if frames == 0 { return .noFrames }
        if peak == 0 { return .silent }
        return active > 0 ? .detected : .low
    }

    // A click or a short rustle can cross the threshold without demonstrating sustained sound.
    var brief: Bool { active > 0 && active < 10 } // under 200 ms
    var peakDB: Int { Int(Self.decibels(peak).rounded()) }

    private static func decibels(_ rms: Float) -> Double {
        guard rms.isFinite, rms > 0 else { return -120 }
        return max(-120, min(0, 20 * log10(Double(rms))))
    }

    // Map -72...0 dBFS to the meter. A quiet voice can be almost invisible on a linear scale.
    static func meter(_ rms: Float) -> Double { max(0, 1 + decibels(rms) / 72) }
}

struct MeetingFrameBuffer {
    private var samples: [Float] = []
    private var number = 0
    private var remainder = [Float]()

    mutating func stereo48k(_ stereo: [Float], track: MeetingTrack, at time: Double, since start: Double = -.infinity) -> [MeetingAudioFrame] {
        // Two channels × 48 samples/ms. Reject the whole callback, including its
        // fractional frame, if it straddles the shared recording boundary.
        guard time - Double(stereo.count) / 96 >= start else { return [] }
        let data = remainder + stereo
        let used = data.count - data.count % 6
        remainder = Array(data.dropFirst(used))
        var mono: [Float] = []
        mono.reserveCapacity(used / 6)
        for index in stride(from: 0, to: used, by: 6) {
            var sum: Float = 0
            for offset in 0..<6 { sum += data[index + offset] }
            mono.append(sum.isFinite ? min(1, max(-1, sum / 6)) : 0)
        }
        return append(mono, track: track, at: time)
    }

    mutating func append(_ mono: [Float], track: MeetingTrack, at time: Double, flush: Bool = false) -> [MeetingAudioFrame] {
        samples.append(contentsOf: mono)
        if flush && !samples.count.isMultiple(of: 320) { samples += Array(repeating: 0, count: 320 - samples.count % 320) }
        var output: [MeetingAudioFrame] = []
        var used = 0
        while samples.count - used >= 320 {
            let chunk = Array(samples[used..<(used + 320)])
            used += 320
            number += 1
            output.append(.init(source: track, samples: chunk, end: time - Double(samples.count - used) / 16, number: number))
        }
        samples.removeFirst(used)
        return output
    }
}

typealias MeetingFrameStream = AsyncThrowingStream<MeetingAudioFrame, Error>

/// No screen output is registered. The stream exposes just system audio, independently of the microphone.
final class MeetingCapture: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.toolbox.meeting.capture", qos: .userInitiated)
    private let feed: MeetingFrameStream.Continuation
    let frames: MeetingFrameStream
    private var mic = MeetingFrameBuffer()
    private var call = MeetingFrameBuffer()
    private(set) var activeMicrophoneID: String?
    private var session: AVCaptureSession?
    private var stream: SCStream?
    private var tapFormat: MeetingTapFormat?
    private var stopTap: (() -> Void)?
    private var observer: NSObjectProtocol?
    private var runtime: NSObjectProtocol?
    private var stopped = false
    private var acceptingSince = Double.infinity
    private var acceptingUntil = Double.infinity

    override init() {
        (frames, feed) = MeetingFrameStream.makeStream(bufferingPolicy: .bufferingNewest(150))
        super.init()
    }

    static var usesAudioTap: Bool {
        if #available(macOS 14.2, *) { return true }
        return false
    }

    static var devices: [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified).devices
    }

    static func microphone(_ id: String) -> AVCaptureDevice? {
        id.isEmpty ? AVCaptureDevice.default(for: .audio) : devices.first { $0.uniqueID == id }
    }

    static func requireMicrophone(_ id: String, resolve: (String) -> AVCaptureDevice? = microphone) throws -> AVCaptureDevice {
        guard let device = resolve(id), device.isConnected else {
            let message = id.isEmpty ? "No microphone is available. Connect one or turn off Use microphone in Settings."
                : "The selected microphone is disconnected. Reconnect it or choose Default microphone in Settings."
            throw MeetingFailure(message, capture: .micUnavailable)
        }
        return device
    }

    /// The default can change even when both microphones stay connected. Observe only while Settings is visible.
    @MainActor static func watchInputs(metrics: MeetingMetrics, refresh: () -> Void) async {
        let system = AudioObjectID(kAudioObjectSystemObject)
        let (updates, signal) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let listener: AudioObjectPropertyListenerBlock = { _, _ in signal.yield(()) }
        var registered: [AudioObjectPropertyAddress] = []
        for selector in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultInputDevice] {
            var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            let status = AudioObjectAddPropertyListenerBlock(system, &address, .main, listener)
            if status == noErr { registered.append(address) }
            else {
                metrics.event("Couldn’t watch audio input changes", stage: .capture, level: .warning, error: NSError(domain: NSOSStatusErrorDomain, code: Int(status)))
            }
        }
        defer {
            signal.finish()
            for var address in registered {
                let status = AudioObjectRemovePropertyListenerBlock(system, &address, .main, listener)
                if status != noErr {
                    metrics.event("Couldn’t stop watching audio input changes", stage: .capture, level: .warning, error: NSError(domain: NSOSStatusErrorDomain, code: Int(status)))
                }
            }
        }
        refresh()
        for await _ in updates {
            if Task.isCancelled { break }
            refresh()
        }
    }

    func start(_ settings: MeetingSettings) async throws -> Double {
        guard settings.microphone || settings.system else { throw MeetingFailure("Choose at least one audio input in Settings.") }
        var microphone: AVCaptureDevice?
        if settings.microphone {
            guard Bundle.main.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") != nil else {
                throw MeetingFailure("Open the signed Toolbox app to use the microphone.")
            }
            guard await AVCaptureDevice.requestAccess(for: .audio) else {
                throw MeetingFailure("Allow Microphone in System Settings or switch to system audio only.", capture: .micPermission)
            }
            // A missing headset should not open the system audio path or silently select a different mic.
            microphone = try Self.requireMicrophone(settings.microphoneID)
        }
        if settings.system {
            guard Bundle.main.object(forInfoDictionaryKey: "NSAudioCaptureUsageDescription") != nil else {
                throw MeetingFailure("Open the signed Toolbox app to use system audio.")
            }
            try Task.checkCancellation()
            if #available(macOS 14.2, *) {
                let tap = MeetingAudioTap()
                let format = try tap.start(queue: queue) { [weak self] buffer in
                    guard let self, !stopped, let converted = tapFormat?.convert(buffer, since: acceptingSince, through: acceptingUntil) else { return }
                    for frame in call.stereo48k(converted.samples, track: .system, at: converted.end) { feed.yield(frame) }
                } fail: { [weak self] error in
                    self?.feed.finish(throwing: error)
                }
                queue.sync { tapFormat = format }
                stopTap = { tap.stop() }
            } else {
                try await startLegacySystemAudio()
            }
        }
        try Task.checkCancellation()
        if let microphone { try startMic(microphone) }
        // System audio may already have produced audio during mic startup.
        // Arm both inputs on their serial callback queue before numbering frames.
        return queue.sync {
            acceptingSince = MeetingMetrics.now
            return acceptingSince
        }
    }

    /// macOS 14.0–14.1 lack Core Audio taps. Register audio only on those versions.
    private func startLegacySystemAudio() async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        guard let display = content.displays.first else { throw MeetingFailure("No display is available for system audio.", capture: .displayUnavailable) }
        let config = SCStreamConfiguration()
        config.capturesAudio = true
        config.sampleRate = 48_000
        config.channelCount = 2
        config.excludesCurrentProcessAudio = true
        config.width = 2
        config.height = 2
        config.minimumFrameInterval = CMTime(value: 1, timescale: 1)
        let filter = SCContentFilter(display: display, excludingWindows: [])
        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
        self.stream = stream
        try Task.checkCancellation()
        try await stream.startCapture()
    }

    private func startMic(_ device: AVCaptureDevice) throws {
        let session = AVCaptureSession()
        let input = try AVCaptureDeviceInput(device: device)
        let output = AVCaptureAudioDataOutput()
        output.audioSettings = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2,
                                AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false]
        guard session.canAddInput(input), session.canAddOutput(output) else { throw MeetingFailure("Couldn’t configure this microphone.", capture: .micConfiguration) }
        session.addInput(input)
        session.addOutput(output)
        output.setSampleBufferDelegate(self, queue: queue)
        let center = NotificationCenter.default
        observer = center.addObserver(forName: AVCaptureDevice.wasDisconnectedNotification, object: device, queue: nil) { [weak self] _ in
            self?.feed.finish(throwing: MeetingFailure("The microphone disconnected. Check the input in Settings.", capture: .micDisconnected))
        }
        runtime = center.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil) { [weak self] _ in
            self?.feed.finish(throwing: MeetingFailure("Microphone capture was interrupted. Check the input in Settings.", capture: .micInterrupted))
        }
        self.session = session
        session.startRunning()
        guard session.isRunning else { throw MeetingFailure("Couldn’t start this microphone.", capture: .micStart) }
        activeMicrophoneID = device.uniqueID
    }

    func interrupt(_ error: Error) { feed.finish(throwing: error) }

    func stop() async {
        // Mark the recording boundary first. Stop the device outside the callback
        // queue, then drain its last owned buffers before closing the stream.
        let end = MeetingMetrics.now
        queue.sync { acceptingUntil = end }
        stopTap?()
        stopTap = nil
        queue.sync {
            stopped = true
            for f in mic.append([], track: .microphone, at: end, flush: true) + call.append([], track: .system, at: end, flush: true) {
                feed.yield(f)
            }
            feed.finish()
        }
        if let observer { NotificationCenter.default.removeObserver(observer) }
        if let runtime { NotificationCenter.default.removeObserver(runtime) }
        session?.stopRunning()
        session = nil
        if let stream {
            try? await stream.stopCapture()
            try? stream.removeStreamOutput(self, type: .audio)
            self.stream = nil
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        handle(buffer, source: .microphone)
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        if type == .audio { handle(buffer, source: .system) }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        feed.finish(throwing: error)
    }

    private func handle(_ buffer: CMSampleBuffer, source: MeetingTrack) {
        guard !stopped, acceptingSince.isFinite, buffer.isValid, buffer.numSamples > 0 else { return }
        let captured = MeetingMetrics.now
        guard captured <= acceptingUntil else { return }
        guard let stereo = AudioSamples.stereo48k(from: buffer) else {
            feed.finish(throwing: MeetingFailure("Unsupported audio input format. Check your device.", capture: .audioFormat)); return
        }
        let frames = source == .microphone
            ? mic.stereo48k(stereo, track: source, at: captured, since: acceptingSince)
            : call.stereo48k(stereo, track: source, at: captured, since: acceptingSince)
        for frame in frames { feed.yield(frame) }
    }
}
