import CryptoKit
import Foundation

struct MeetingSpeechAsset: Sendable {
    let model: String
    let revision: String
    let bytes: Int
    let sha256: String
    var name: String { model + ".q8_0.gguf" }

    static let required = [
        Self(model: "nemotron-3.5-asr-streaming-0.6b", revision: "1c8deaecc64b91f034d73e08dd8b64625eb3395d",
             bytes: 741_548_352, sha256: "a5c435f294eea8f88ce68dd27b8c3bfea7f777cb2fbba04fcd30eaa555f429ae"),
        Self(model: "parakeet-tdt-0.6b-v3", revision: "541d1f99c6b0c3cd0b11a95167540bb8edefd82b",
             bytes: 713_975_456, sha256: "e3880d0aaaaf2c308ea2c35016b2b895c423eb3fda924c1b463d1c19b7f4d32e"),
        Self(model: "Nemotron-3-Diarization", revision: "f667ed73aee57d40cc39428eb768b4fd87a0a29e",
             bytes: 107_012_128, sha256: "08456d9e22cd9a323c0364d98375f3746d6e68507ebb705cd46438c534c7a3a1")
    ]

    func matchesSize(at url: URL) -> Bool {
        guard let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]) else { return false }
        return info.isRegularFile == true && info.isSymbolicLink != true && info.fileSize == bytes
    }

    func verify(_ url: URL) throws {
        guard matchesSize(at: url) else { throw MeetingFailure("Missing or incomplete speech model. Install the NVIDIA models in Settings.") }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var hash = SHA256()
        while let data = try file.read(upToCount: 2_097_152), !data.isEmpty {
            try Task.checkCancellation()
            hash.update(data: data)
        }
        guard hash.finalize().map({ String(format: "%02x", $0) }).joined() == sha256 else {
            throw MeetingFailure("A speech model failed verification. Reinstall the NVIDIA models from Settings.")
        }
    }

    private final class ModelDownload: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            let host = request.url?.host?.lowercased() ?? ""
            let valid = host == "huggingface.co" || host.hasSuffix(".huggingface.co") || host.hasSuffix(".hf.co")
            completionHandler(valid && request.url?.scheme == "https" ? request : nil)
        }
    }

    func install(in folder: URL, from source: URL?) async throws {
        try MeetingFiles.create(folder)
        let target = folder.appendingPathComponent(name)
        if (try? verify(target)) != nil { return }
        try Task.checkCancellation()
        let fm = FileManager.default
        let tmp = folder.appendingPathComponent(".speech-model-\(UUID())")
        defer { try? fm.removeItem(at: tmp) }
        if let source {
            let from = source.appendingPathComponent(name)
            guard matchesSize(at: from) else { throw MeetingFailure("Select the folder with all three NVIDIA .gguf files.") }
            try fm.copyItem(at: from, to: tmp)
        } else {
            let url = try MeetingHTTP.url("https://huggingface.co/nvidia/\(model)/resolve/\(revision)/\(name)")
            let config = URLSessionConfiguration.ephemeral
            config.urlCredentialStorage = nil
            config.httpShouldSetCookies = false
            config.urlCache = nil
            config.timeoutIntervalForResource = 3_600
            let session = URLSession(configuration: config, delegate: ModelDownload(), delegateQueue: nil)
            defer { session.invalidateAndCancel() }
            let (file, response) = try await session.download(from: url)
            defer { try? fm.removeItem(at: file) }
            try MeetingHTTP.check(response)
            try fm.moveItem(at: file, to: tmp)
        }
        try verify(tmp)
        try Task.checkCancellation()
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tmp.path)
        guard rename(tmp.path, target.path) == 0 else { throw MeetingFailure("Couldn’t install the verified local model.") }
    }
}

@MainActor @Observable
final class MeetingSpeechAssets {
    private let directory: URL
    private let performance: MeetingPerformance
    private(set) var ready = false
    private(set) var step: String?
    private(set) var error: String?
    private var installer: Task<Void, Never>?

    init(directory: URL, performance: MeetingPerformance) {
        self.directory = directory
        self.performance = performance
    }

    func check() {
        ready = MeetingSpeechAsset.required.allSatisfy { $0.matchesSize(at: directory.appendingPathComponent($0.name)) }
    }

    func install(from folder: URL? = nil) {
        guard installer == nil else { return }
        error = nil
        step = "Checking models…"
        installer = Task {
            let start = MeetingMetrics.now
            defer { installer = nil; step = nil; check() }
            do {
                for (i, model) in MeetingSpeechAsset.required.enumerated() {
                    try Task.checkCancellation()
                    step = "Installing \(i + 1) of 3 · \(model.model)"
                    try await model.install(in: directory, from: folder)
                    performance.metrics.event("Verified speech asset", ["index": i, "size_mb": model.bytes / 1_000_000], stage: .modelLoad)
                }
                performance.metrics.event("Installed local speech models", ["elapsed_ms": MeetingMetrics.elapsed(start)], stage: .modelLoad)
            } catch {
                if Task.isCancelled { return }
                self.error = (error as? MeetingFailure)?.message ?? "Couldn’t install speech models. Check free space and your connection."
                performance.metrics.event("Model installation failed", stage: .modelLoad, level: .error, error: error)
            }
        }
    }

    func cancel() { installer?.cancel() }
}
