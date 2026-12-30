import AVFoundation
import CoreMedia
import XCTest
@testable import Toolbox

final class RecordScreenTests: XCTestCase {
    func testNativeKeepsSizeButMakesItEven() {
        let s = RecordingGeometry.outputSize(nativePixels: CGSize(width: 3009, height: 1693), resolution: .native)
        XCTAssertEqual(s.width, 3008)
        XCTAssertEqual(s.height, 1692)
    }

    func testScalesDownToHeightKeepingAspect() {
        let s = RecordingGeometry.outputSize(nativePixels: CGSize(width: 3840, height: 2160), resolution: .p1080)
        XCTAssertEqual(s.width, 1920)
        XCTAssertEqual(s.height, 1080)
        let narrow = RecordingGeometry.outputSize(nativePixels: CGSize(width: 3008, height: 1692), resolution: .p720)
        XCTAssertEqual(narrow.height, 720)
        XCTAssertEqual(narrow.width % 2, 0)
    }

    func testNeverScalesUp() {
        let s = RecordingGeometry.outputSize(nativePixels: CGSize(width: 800, height: 600), resolution: .p1440)
        XCTAssertEqual(s.width, 800)
        XCTAssertEqual(s.height, 600)
    }

    func testBitrateIsClamped() {
        XCTAssertEqual(RecordingGeometry.bitrate(width: 100, height: 100, frameRate: 30), 1_000_000)
        XCTAssertEqual(RecordingGeometry.bitrate(width: 7680, height: 4320, frameRate: 60), 40_000_000)
        let hd = RecordingGeometry.bitrate(width: 1920, height: 1080, frameRate: 30)
        XCTAssertTrue((5_000_000...8_000_000).contains(hd))
    }

    func testFileNameAndClock() {
        let name = RecordingGeometry.fileName(date: Date(timeIntervalSince1970: 0), format: .mp4)
        XCTAssertTrue(name.hasPrefix("Toolbox Screen Recording "))
        XCTAssertTrue(name.hasSuffix(".mp4"))
        XCTAssertEqual(RecordingGeometry.clock(0), "0:00")
        XCTAssertEqual(RecordingGeometry.clock(65.9), "1:05")
        XCTAssertEqual(RecordingGeometry.clock(3723), "1:02:03")
    }

    func testSingleSourcePassesThrough() {
        var mixer = AudioMixer(usesSystem: true, usesMicrophone: false)
        XCTAssertEqual(mixer.push([0.1, 0.2], from: .system), [0.1, 0.2])
    }

    func testMixesMicrophoneIntoSystemChunks() {
        var mixer = AudioMixer(usesSystem: true, usesMicrophone: true)
        XCTAssertTrue(mixer.push([0.25, 0.25, 0.25, 0.25], from: .microphone).isEmpty)
        XCTAssertEqual(mixer.push([0.5, 0.5], from: .system), [0.75, 0.75])
        // The rest of the microphone audio is used by the next chunk; missing samples count as silence.
        XCTAssertEqual(mixer.push([0.5, 0.5, 0.5, 0.5], from: .system), [0.75, 0.75, 0.5, 0.5])
    }

    func testMixClampsToFullScale() {
        var mixer = AudioMixer(usesSystem: true, usesMicrophone: true)
        _ = mixer.push([0.9, -0.9], from: .microphone)
        XCTAssertEqual(mixer.push([0.9, -0.9], from: .system), [1, -1])
    }

    func testMicrophonePassesThroughWhenSystemAudioIsQuiet() {
        var mixer = AudioMixer(usesSystem: true, usesMicrophone: true)
        XCTAssertEqual(mixer.push([0.3, 0.3], from: .microphone, systemIsLive: false), [0.3, 0.3])
    }

    func testBufferRoundTrip() {
        let samples: [Float] = [0.1, -0.1, 0.2, -0.2, 0.3, -0.3]
        let buffer = AudioSamples.makeBuffer(samples, at: CMTime(value: 0, timescale: 48_000))
        XCTAssertEqual(buffer.map(CMSampleBufferGetNumSamples), 3)
        XCTAssertEqual(buffer.flatMap(AudioSamples.stereo48k(from:)), samples)
    }

    func testResampleChangesLength() {
        let stereo = [Float](repeating: 0.5, count: 4_410 * 2)
        let out = AudioSamples.resample(stereo, from: 44_100)
        XCTAssertEqual(out.count / 2, 4_800, accuracy: 2)
    }

    func testSelectWindowsDropsChromeFullscreenOverlays() {
        let candidates = [
            WindowCandidate(id: 3385, pid: 686, app: "Google Chrome", title: "", layer: 0, isOnScreen: true, frame: CGRect(x: 1920, y: -47, width: 1920, height: 41)),
            WindowCandidate(id: 3384, pid: 686, app: "Google Chrome", title: "", layer: 0, isOnScreen: true, frame: CGRect(x: 1920, y: -6, width: 1920, height: 81)),
            WindowCandidate(id: 3387, pid: 686, app: "Google Chrome", title: "   ", layer: 0, isOnScreen: true, frame: CGRect(x: 1920, y: -47, width: 1920, height: 158)),
            WindowCandidate(id: 3383, pid: 686, app: "Google Chrome", title: "The bitter lesson", layer: 0, isOnScreen: true, frame: CGRect(x: 1920, y: 75, width: 1920, height: 958)),
            WindowCandidate(id: 183, pid: 210, app: "Messages", title: "Chat", layer: 0, isOnScreen: true, frame: CGRect(x: 448, y: 102, width: 1024, height: 768)),
        ]
        let selected = CaptureSources.selectWindows(from: candidates, ownPID: 999)
        XCTAssertEqual(selected.map(\.id), [3383, 183])
    }

    func testSelectWindowsDropsUntitledHelpersButKeepsStandaloneUntitledWindow() {
        let candidates = [
            // Strip-like untitled windows with no titled sibling: dropped.
            WindowCandidate(id: 1, pid: 10, app: "OverlayA", title: "", layer: 0, isOnScreen: true, frame: CGRect(x: 0, y: 0, width: 1920, height: 158)),
            WindowCandidate(id: 2, pid: 11, app: "OverlayB", title: "", layer: 0, isOnScreen: true, frame: CGRect(x: 0, y: 0, width: 1600, height: 220)),
            // Real standalone borderless app window with no title: kept.
            WindowCandidate(id: 3, pid: 12, app: "CanvasApp", title: "", layer: 0, isOnScreen: true, frame: CGRect(x: 0, y: 0, width: 900, height: 600)),
            // Untitled sibling of a titled window from the same app: dropped.
            WindowCandidate(id: 4, pid: 13, app: "Browser", title: "", layer: 0, isOnScreen: true, frame: CGRect(x: 0, y: 0, width: 800, height: 600)),
            WindowCandidate(id: 5, pid: 13, app: "Browser", title: "Main Tab", layer: 0, isOnScreen: true, frame: CGRect(x: 0, y: 0, width: 1200, height: 800)),
            // Own process, off-screen, wrong layer, empty app name: dropped.
            WindowCandidate(id: 6, pid: 999, app: "Toolbox", title: "Record Screen", layer: 0, isOnScreen: true, frame: CGRect(x: 0, y: 0, width: 1200, height: 800)),
            WindowCandidate(id: 7, pid: 14, app: "Hidden", title: "Off", layer: 0, isOnScreen: false, frame: CGRect(x: 0, y: 0, width: 800, height: 600)),
            WindowCandidate(id: 8, pid: 15, app: "Floating", title: "HUD", layer: 3, isOnScreen: true, frame: CGRect(x: 0, y: 0, width: 800, height: 600)),
            WindowCandidate(id: 9, pid: 16, app: "", title: "Nameless", layer: 0, isOnScreen: true, frame: CGRect(x: 0, y: 0, width: 800, height: 600)),
        ]
        let selected = CaptureSources.selectWindows(from: candidates, ownPID: 999)
        XCTAssertEqual(selected.map(\.id), [5, 3])
    }

    func testSelectWindowsSortsTitledBeforeUntitledDeterministically() {
        let candidates = [
            WindowCandidate(id: 20, pid: 1, app: "Finder", title: "Downloads", layer: 0, isOnScreen: true, frame: CGRect(x: 0, y: 0, width: 800, height: 600)),
            WindowCandidate(id: 10, pid: 1, app: "Finder", title: "Downloads", layer: 0, isOnScreen: true, frame: CGRect(x: 0, y: 0, width: 800, height: 600)),
            WindowCandidate(id: 30, pid: 2, app: "Finder", title: "", layer: 0, isOnScreen: true, frame: CGRect(x: 0, y: 0, width: 800, height: 600)),
            WindowCandidate(id: 40, pid: 1, app: "Finder", title: "alpha", layer: 0, isOnScreen: true, frame: CGRect(x: 0, y: 0, width: 800, height: 600)),
        ]
        let selected = CaptureSources.selectWindows(from: candidates, ownPID: 999)
        XCTAssertEqual(selected.map(\.id), [40, 10, 20, 30])
    }

    func testWindowCaptureSizePrefersNonEmptyContentRect() {
        let full = CaptureSources.windowCaptureSize(
            contentRect: CGRect(x: 0, y: 0, width: 1920, height: 1080),
            fallback: CGRect(x: 1920, y: 75, width: 1920, height: 958)
        )
        XCTAssertEqual(full, CGSize(width: 1920, height: 1080))

        let fallback = CaptureSources.windowCaptureSize(
            contentRect: .zero,
            fallback: CGRect(x: 0, y: 0, width: 800, height: 600)
        )
        XCTAssertEqual(fallback, CGSize(width: 800, height: 600))
    }

    func testAdjustedWindowRectExtendsUpwardForFullscreenToolbar() {
        let contentBounds = CGRect(x: 1920, y: 47, width: 1920, height: 958)
        let expanded = CaptureSources.adjustedWindowRect(contentBounds, extraSize: CGSize(width: 0, height: 122))
        XCTAssertEqual(expanded, CGRect(x: 1920, y: 47, width: 1920, height: 1080))
        XCTAssertEqual(CaptureSources.adjustedWindowRect(contentBounds, extraSize: .zero), contentBounds)
    }

    // MARK: Stopping

    func testStopLetsGoOfTheClickHighlighterAndMicrophoneOnlyBehindTheBuffersAlreadyQueued() async throws {
        let queue = DispatchQueue(label: "toolbox.record-screen.test")
        let (recorder, highlighter, microphone) = Self.recorderWithCaptureHelpers(on: queue)
        let bufferBeingHandled = DispatchSemaphore(value: 0)
        queue.async { bufferBeingHandled.wait() }

        let stopping = Task { try await recorder.stop() }
        try await pause(for: .milliseconds(300), because: "stop reaches its wait for the capture queue")

        XCTAssertNotNil(highlighter.object, "a buffer still being handled on the capture queue draws with the click highlighter")
        XCTAssertNotNil(microphone.object, "a buffer still being handled on the capture queue reads the microphone session's clock")

        bufferBeingHandled.signal()
        let result = await stopping.result

        XCTAssertThrowsError(try result.get()) {
            XCTAssertEqual($0.localizedDescription, RecorderError.noFrames.localizedDescription)
        }
        XCTAssertNil(highlighter.object, "stop lets go of the click highlighter once the capture queue is drained")
        XCTAssertNil(microphone.object, "stop lets go of the microphone session once the capture queue is drained")
    }

    private static func recorderWithCaptureHelpers(on queue: DispatchQueue)
        -> (ScreenRecorder, Watched<ClickHighlighter>, Watched<AVCaptureSession>) {
        let highlighter = ClickHighlighter { nil }
        let microphone = AVCaptureSession()
        let recorder = ScreenRecorder(queue: queue, highlighter: highlighter, micSession: microphone)
        return (recorder, Watched(highlighter), Watched(microphone))
    }

}

private final class Watched<Object: AnyObject> {
    weak var object: Object?

    init(_ object: Object) { self.object = object }
}
