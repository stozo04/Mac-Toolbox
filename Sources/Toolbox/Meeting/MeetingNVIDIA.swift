import Foundation

struct MeetingUtterance: Sendable {
    let track: MeetingTrack
    let text: String
    let final: Bool
    var offset: Double
    var speechEnd: Double?
    var speaker: Int?
    var overlap = false
    var forced = false
    var recognitionMS: Int?
    var speakerMS: Int?
    var quietMS: Int?
    var endOffset: Double?
    var revisesStart = false
    var preview = false
}

/// Resolve the private bridge from the app bundle. Model files never supply library paths.
final class MeetingNVIDIABridge: @unchecked Sendable {
    typealias Open = @convention(c) (UnsafePointer<CChar>, UnsafePointer<CChar>, UnsafePointer<CChar>?, UnsafeMutablePointer<Int32>) -> UnsafeMutableRawPointer?
    typealias Push = @convention(c) (UnsafeMutableRawPointer, Int32, UnsafePointer<Float>?, UnsafeMutablePointer<Int64>, Int32) -> UnsafePointer<CChar>?
    typealias Close = @convention(c) (UnsafeMutableRawPointer) -> Void
    let open: Open
    let push: Push
    let close: Close

    static let instance = bundled(in: .main)

    static func bundled(in bundle: Bundle) -> MeetingNVIDIABridge? {
        guard let path = bundle.privateFrameworksURL?.appendingPathComponent("MeetingSpeech.dylib").path,
              let handle = dlopen(path, RTLD_LOCAL | RTLD_NOW | RTLD_FIRST) else { return nil }
        guard let initFn = dlsym(handle, "meeting_open"), let feedFn = dlsym(handle, "meeting_push"), let closeFn = dlsym(handle, "meeting_close") else {
            dlclose(handle)
            return nil
        }
        return MeetingNVIDIABridge(open: unsafeBitCast(initFn, to: Open.self),
                                   push: unsafeBitCast(feedFn, to: Push.self), close: unsafeBitCast(closeFn, to: Close.self))
    }

    private init(open: @escaping Open, push: @escaping Push, close: @escaping Close) {
        self.open = open
        self.push = push
        self.close = close
    }
}

struct MeetingSpeechError: LocalizedError, CustomNSError {
    var errorCode: Int
    var errorDescription: String? { "The NVIDIA speech engine could not process this audio. Check the models or choose Apple Speech." }
}

/// Each warmed engine can be handed to one meeting. Never reuse a diarization stream across meetings.
actor MeetingNVIDIA {
    private let bridge: MeetingNVIDIABridge
    private let handle: UnsafeMutableRawPointer
    private var origin = [MeetingTrack: Double]()
    private var last = [MeetingTrack: Double]()
    private var speakerUS = 0

    init(folder: URL, speakers: Bool, bridge library: MeetingNVIDIABridge? = .instance) throws {
        guard let library else {
            throw MeetingFailure("Open the packaged Toolbox app for NVIDIA speech. Apple Speech also works in a development build.")
        }
        let files = MeetingSpeechAsset.required
        let urls = files.map { folder.appendingPathComponent($0.name) }
        for (asset, url) in zip(files, urls).prefix(speakers ? 3 : 2) { try asset.verify(url) }
        try Task.checkCancellation()
        var status: Int32 = 0
        let object = speakers ? library.open(urls[0].path, urls[1].path, urls[2].path, &status) : library.open(urls[0].path, urls[1].path, nil, &status)
        guard let object else { throw MeetingSpeechError(errorCode: Int(status)) }
        handle = object
        bridge = library
    }

    deinit { bridge.close(handle) }

    func consume(_ frame: MeetingAudioFrame, started: Double) throws -> MeetingSignal? {
        guard frame.samples.count == 320 else { throw MeetingFailure("Unexpected audio frame length.") }
        let track = frame.source
        if origin[track] == nil { origin[track] = max(0, frame.end - 20 - started) }
        last[track] = frame.end
        return try frame.samples.withUnsafeBufferPointer { try push($0.baseAddress, track: track) }
    }

    func drain() throws -> [MeetingUtterance] {
        try [MeetingTrack.microphone, .system].filter { last[$0] != nil }.compactMap { track -> MeetingUtterance? in
            guard case .text(let turn) = try push(nil, track: track) else { return nil }
            return turn
        }
    }

    private func push(_ input: UnsafePointer<Float>?, track: MeetingTrack) throws -> MeetingSignal? {
        var stats = [Int64](repeating: 0, count: 8)
        let canPreview = last[track].map { MeetingMetrics.elapsed($0) < 250 } ?? false
        let response = bridge.push(handle, track == .microphone ? 0 : 1, input, &stats, canPreview ? 1 : 0)
        guard stats[0] >= 0 else { throw MeetingSpeechError(errorCode: Int(stats[0])) }
        speakerUS += Int(stats[6])
        switch stats[0] {
        case 3: return .speech(track, .continuing)
        case 4: return .speech(track, .quiet)
        case 6: return .previewFailed(Int(stats[5]))
        default: break
        }
        guard let response else { return nil }
        let text = String(cString: response).trimmingCharacters(in: .whitespacesAndNewlines)
        let offset = ((origin[track] ?? 0) + Double(stats[1]) / 16) / 1_000
        let quiet = Int(stats[2] / 16)
        let final = stats[0] == 2 && stats[7] != 2
        let end = (last[track] ?? MeetingMetrics.now) - Double(quiet)
        defer { if final && track == .system { speakerUS = 0 } }
        return .text(MeetingUtterance(track: track, text: text, final: final, offset: offset, speechEnd: end,
                                speaker: stats[3] > 0 ? Int(stats[3]) : nil, overlap: stats[4] != 0, forced: stats[7] != 0,
                                recognitionMS: final || stats[0] == 5 ? Int(stats[5] / 1_000) : nil, speakerMS: final && track == .system && speakerUS > 0 ? speakerUS / 1_000 : nil,
                                quietMS: final ? quiet : nil, preview: stats[0] == 5))
    }
}

actor MeetingWarmup {
    private var engine: MeetingNVIDIA?
    private var labels = false

    func load(folder: URL, speakers: Bool) throws {
        if engine != nil && labels == speakers { return }
        engine = nil
        let loaded = try MeetingNVIDIA(folder: folder, speakers: speakers)
        try Task.checkCancellation()
        engine = loaded
        labels = speakers
    }

    func take(folder: URL, speakers: Bool, remote: Bool) throws -> MeetingNVIDIA {
        // Either warmed model can handle a mic alone. For remote speech the speaker preference must match exactly.
        if remote || engine == nil { try load(folder: folder, speakers: speakers && remote) }
        guard let engine else { throw MeetingFailure("Couldn’t prepare NVIDIA speech.") }
        self.engine = nil
        return engine
    }

    func release() { engine = nil }
}
