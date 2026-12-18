import AVFoundation
import ScreenCaptureKit

/// One desktop-independent window only. Frames go straight to a display layer.
final class LiveWindowStream: NSObject, SCStreamOutput, SCStreamDelegate {
    private(set) var video: AVSampleBufferDisplayLayer?
    private var capture: SCStream?
    private var started = false
    private var stopRequested = false
    var ready: Bool { video != nil }
    var stopped: ((Error?) -> Void)?

    @MainActor func start(_ source: DesktopWindow) async throws -> Bool {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
        guard !Task.isCancelled, !stopRequested, let window = content.windows.first(where: {
            $0.windowID == source.id && $0.owningApplication?.processID == source.pid && $0.windowLayer == 0
        }) else { return false }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let config = SCStreamConfiguration()
        config.width = Int(source.frame.width * CGFloat(filter.pointPixelScale))
        config.height = Int(source.frame.height * CGFloat(filter.pointPixelScale))
        config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        config.capturesAudio = false
        config.queueDepth = 3
        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: .main)
        capture = stream
        do {
            try await stream.startCapture()
        } catch {
            capture = nil
            throw error
        }
        started = true
        if stopRequested || Task.isCancelled { stop(); return false }
        // Wait for a real frame before displaying anything or accepting clicks.
        for _ in 0..<60 {
            if ready || capture == nil || Task.isCancelled { break }
            try? await Task.sleep(for: .milliseconds(16))
        }
        return ready && capture != nil && !Task.isCancelled
    }

    @MainActor func stop() {
        stopRequested = true
        stopped = nil
        video?.sampleBufferRenderer.flush()
        video = nil
        guard started, let stream = capture else { return }
        capture = nil
        #if compiler(>=6.4)
        if #available(macOS 27.0, *), !stream.isCapturing { return }
        #endif
        stream.stopCapture { _ in }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard stream === capture, type == .screen,
              let info = (CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
              let raw = info[.status] as? Int, let status = SCFrameStatus(rawValue: raw) else { return }
        switch status {
        case .idle, .started: return
        case .complete: break
        case .stopped:
            capture = nil
            stopped?(nil)
            return
        case .suspended, .blank: stopped?(nil); return
        @unknown default: stopped?(nil); return
        }
        guard !stopRequested, CMSampleBufferGetImageBuffer(buffer) != nil else { return }
        // A gesture can end before capture produces anything. Tearing down
        // an unused display layer makes CoreMedia invalidate an empty queue.
        let layer = video ?? AVSampleBufferDisplayLayer()
        let renderer = layer.sampleBufferRenderer
        if renderer.status == .failed { stopped?(renderer.error); return }
        if renderer.requiresFlushToResumeDecoding { renderer.flush() }
        guard renderer.isReadyForMoreMediaData else { return }
        renderer.enqueue(buffer)
        if video == nil { video = layer }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async { [weak self] in
            guard let self, stream === self.capture else { return }
            self.capture = nil
            self.stopped?((error as? SCStreamError)?.code == .userStopped ? nil : error)
        }
    }
}
