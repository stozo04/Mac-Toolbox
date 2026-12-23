import AVFoundation
import CoreAudio
import ScreenCaptureKit
import XCTest
@testable import Toolbox

/// Reproduce the failed start and exercise the audio conversion without opening a device.
final class MeetingAudioAccessTests: XCTestCase {
    private actor Denied: MeetingRunning {
        func run(from frame: Int) async throws {
            throw NSError(domain: SCStreamErrorDomain, code: -3801, userInfo: [NSLocalizedDescriptionKey: "private fixture"])
        }
        func stop() async {}
    }

    @MainActor func testSystemDenialStopsBeforeSavingOrSharingAndLeavesTheInputsIntact() async throws {
        let model = MeetingModel(files: try meetingFiles()) { _, _, _, _, _, _ in Denied() }
        await model.open(registerQuit: false)
        model.library.settings.microphone = true
        model.library.settings.system = true
        let settings = model.library.settings
        model.start()
        try await waitUntil("startup returned to idle") { !model.running && model.notice != nil }
        let issue = try XCTUnwrap(model.notice)
        XCTAssertTrue(issue.isError)
        XCTAssertEqual(issue.recovery, .systemAudio)
        XCTAssertTrue(issue.message.contains("Screen & System Audio Recording"))
        XCTAssertFalse(issue.message.contains("private fixture"))
        XCTAssertEqual(model.library.settings, settings)
        XCTAssertNil(model.library.record)
        XCTAssertTrue(model.library.history.isEmpty)
        XCTAssertFalse(model.coach.automatic)
        XCTAssertEqual(model.phase, .idle)

        model.start(test: .system)
        try await waitUntil("level check returned to idle") { !model.running }
        XCTAssertNil(model.checkResults[.system])
        XCTAssertEqual(model.notice, issue)
    }

    func testDisconnectedHeadsetIsDistinctFromPermissionDenialAndNeverFallsBackSilently() {
        for selected in ["saved-headset", ""] {
            XCTAssertThrowsError(try MeetingCapture.requireMicrophone(selected, resolve: { id in
                XCTAssertEqual(id, selected)
                return nil
            })) { error in
                let issue = MeetingIssue.failure(error, storage: false, practice: false)
                XCTAssertEqual(issue.reason, MeetingFailure.Capture.micUnavailable.rawValue)
                XCTAssertEqual(issue.recovery, .inputs)
                XCTAssertEqual(issue.message.contains("Default microphone"), !selected.isEmpty)
            }
        }
    }

    @MainActor func testReconnectedMicrophoneClearsOnlyTheMissingDeviceError() throws {
        let model = MeetingModel(files: try meetingFiles())
        model.notice = MeetingIssue.failure(MeetingFailure("Unplugged", capture: .micUnavailable), storage: false, practice: false)
        model.validateMicrophone(nil)
        XCTAssertTrue(model.notice?.missingMicrophone == true)
        model.validateMicrophone("headset")
        XCTAssertNil(model.notice)
        model.notice = MeetingIssue.failure(MeetingFailure("Denied", capture: .systemPermission), storage: false, practice: false)
        model.validateMicrophone("headset")
        XCTAssertEqual(model.notice?.recovery, .systemAudio)
    }

    func testSystemAudioTimeoutDoesNotBlameTheOutputDeviceOrClaimAccessWasDenied() {
        let failure = MeetingTapFailure(operation: .start, status: 268_451_843)
        let issue = MeetingIssue.failure(failure, storage: false, practice: false)
        XCTAssertTrue(issue.isError)
        XCTAssertTrue(issue.message.contains("timed out"))
        XCTAssertEqual(issue.recovery, .systemAudio)
        XCTAssertEqual(issue.reason, MeetingFailure.Capture.systemTimeout.rawValue)
        XCTAssertFalse(issue.message.contains("access is off"))
    }

    @MainActor func testWaitingForMacOSShowsAWarningOnlyUntilTheInputStarts() async throws {
        let feed = MeetingFixture.Feed.makeStream()
        let model = MeetingModel(files: try meetingFiles()) { _, _, _, _, _, output in
            MeetingFixture(feed, output: output)
        }
        await model.open(registerQuit: false)
        model.start(test: .system)
        feed.continuation.yield(.waitingForAudio)
        try await waitUntil("macOS prompt guidance appeared") { model.notice == .waitingForAudio }
        XCTAssertFalse(try XCTUnwrap(model.notice).isError)
        XCTAssertTrue(model.library.history.isEmpty)
        feed.continuation.yield(.ready(MeetingMetrics.now))
        try await waitUntil("check started") { model.phase == .checking }
        XCTAssertNil(model.notice)
        feed.continuation.finish()
        try await waitUntil("check ended") { !model.running }
        XCTAssertNil(model.notice)
    }

    func testOnlyPermissionFailuresSendYouToPrivacySettings() {
        func issue(_ error: Error) -> MeetingIssue { MeetingIssue.failure(error, storage: false, practice: false) }
        let mic = NSError(domain: AVFoundationErrorDomain, code: AVError.applicationIsNotAuthorizedToUseDevice.rawValue)
        XCTAssertEqual(issue(mic).recovery, .microphone)
        XCTAssertEqual(issue(MeetingFailure("Denied", capture: .micPermission)).recovery, .microphone)
        XCTAssertEqual(issue(MeetingTapFailure(operation: .start, status: kAudioUnitErr_Unauthorized)).recovery, .systemAudio)
        XCTAssertEqual(issue(MeetingTapFailure(operation: .createDevice, status: kAudioHardwareBadDeviceError)).recovery, .inputs)
        let other = NSError(domain: "other", code: -3801)
        XCTAssertTrue(issue(other).isError)
        XCTAssertEqual(issue(other).recovery, .inputs)
        XCTAssertNil(MeetingIssue.failure(other, storage: false, practice: true).recovery)
        XCTAssertNil(MeetingIssue.failure(other, storage: true, practice: false).recovery)
    }

    func testAudioDiagnosticsKeepTheCodeAndStageWithoutPrivateDetails() {
        let error = NSError(domain: SCStreamErrorDomain, code: -3801, userInfo: [NSLocalizedDescriptionKey: "private fixture"])
        let info = MeetingMetrics.safeDetails(error)
        XCTAssertTrue(info.values.contains(SCStreamErrorDomain))
        XCTAssertTrue(info.values.contains("-3801"))
        XCTAssertFalse(info.values.joined().contains("private fixture"))
        let tap = MeetingMetrics.safeDetails(MeetingTapFailure(operation: .createTap, status: -123))
        XCTAssertEqual(tap["audio_step"], "createTap")
        XCTAssertTrue(tap.values.contains("-123"))
        XCTAssertTrue(tap.values.contains(NSOSStatusErrorDomain))
    }

    func testBackReplacesCancelOnlyOnSetupSourceReview() {
        XCTAssertNil(MeetingSheet.startAssistant.dismissLabel)
        for sheet in [MeetingSheet.setup, .transcriptOnly, .consent, .generateNotes] {
            XCTAssertEqual(sheet.dismissLabel, "Cancel")
        }
    }

    func testTapIsPrivateAndDoesNotRouteOrMutePlayback() throws {
        guard #available(macOS 14.2, *) else { throw XCTSkip("Requires Core Audio taps") }
        XCTAssertThrowsError(try MeetingAudioTap.description(excluding: 0, bundle: nil))
        let tap = try MeetingAudioTap.description(excluding: 42, bundle: "test.toolbox")
        XCTAssertTrue(tap.isPrivate)
        XCTAssertTrue(tap.isExclusive)
        XCTAssertTrue(tap.isMixdown)
        XCTAssertFalse(tap.isMono)
        XCTAssertEqual(tap.muteBehavior, .unmuted)
        let settings = MeetingAudioTap.aggregate(tap.uuid)
        XCTAssertEqual(settings[kAudioAggregateDeviceIsPrivateKey] as? Bool, true)
        XCTAssertNil(settings[kAudioAggregateDeviceSubDeviceListKey])
        let sources = try XCTUnwrap(settings[kAudioAggregateDeviceTapListKey] as? [[String: String]])
        XCTAssertEqual(sources, [[kAudioSubTapUIDKey: tap.uuid.uuidString]])
    }

    func testPlanarInterleavedAndMonoStreamsFeedTheSameMeetingFrames() throws {
        for (rate, channels, interleaved) in [(48_000, 2, true), (44_100, 2, false), (16_000, 1, false)] {
            let audio = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(rate),
                                                    channels: AVAudioChannelCount(channels), interleaved: interleaved))
            var format = try MeetingTapFormat(audio.streamDescription.pointee)
            let length = AVAudioFrameCount(rate / 50)
            let pcm = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: audio, frameCapacity: length))
            pcm.frameLength = length
            for (plane, buffer) in UnsafeMutableAudioBufferListPointer(pcm.mutableAudioBufferList).enumerated() {
                let data = try XCTUnwrap(buffer.mData).assumingMemoryBound(to: Float.self)
                for index in 0..<(Int(buffer.mDataByteSize) / MemoryLayout<Float>.size) {
                    let side = interleaved ? index % 2 : plane
                    data[index] = channels == 1 ? 0.5 : (side == 0 ? 0.25 : 0.75)
                }
            }
            let buffer = MeetingTapBuffer()
            XCTAssertTrue(buffer.copy(pcm.audioBufferList, at: timestamp))
            XCTAssertNil(format.convert(buffer, since: 1_001), "A delayed callback may contain audio acquired before both devices started.")
            XCTAssertNil(format.convert(buffer, since: 999, through: 1_019), "Audio beyond Stop must be discarded.")
            let converted = try XCTUnwrap(format.convert(buffer, since: 999, through: 1_021))
            XCTAssertEqual(converted.end, 1_020, accuracy: 0.001)
            let stereo = converted.samples
            XCTAssertEqual(stereo.count, 1_920)
            var frames = MeetingFrameBuffer()
            let output = frames.stereo48k(stereo, track: .system, at: 20)
            XCTAssertEqual(output.count, 1)
            let frame = try XCTUnwrap(output.first)
            XCTAssertEqual(frame.source, .system)
            XCTAssertEqual(frame.level, 0.5, accuracy: 0.001)
        }
    }

    private var timestamp: AudioTimeStamp {
        var result = AudioTimeStamp()
        result.mFlags = [.hostTimeValid]
        result.mHostTime = AVAudioTime.hostTime(forSeconds: 1)
        return result
    }

    func testResamplingPreservesFractionalFramesAcrossCallbacks() throws {
        let audio = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2))
        var format = try MeetingTapFormat(audio.streamDescription.pointee)
        let pcm = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: audio, frameCapacity: 128))
        pcm.frameLength = 128
        let buffer = MeetingTapBuffer()
        XCTAssertTrue(buffer.copy(pcm.audioBufferList, at: timestamp))
        var count = 0
        for _ in 0..<441 {
            count += try XCTUnwrap(format.convert(buffer, since: 0)).samples.count
        }
        XCTAssertEqual(count, 128 * 480 * 2)
    }

    @MainActor func testQueuedPacketsOwnTheirSamplesAndReportBackpressureOnce() async throws {
        let audio = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
        let pcm = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: audio, frameCapacity: 1))
        pcm.frameLength = 1
        let samples = try XCTUnwrap(pcm.floatChannelData).pointee
        let destination = DispatchQueue(label: "meeting.audio.test")
        let values = Locked([Float]())
        let failures = Locked([Int]())
        let packets = MeetingTapQueue(queue: destination) { buffer in
            values.update { $0.append(contentsOf: buffer.stereo()) }
        } fail: { error in
            failures.update { $0.append(error.diagnosticCode) }
        }
        destination.suspend()
        for index in 0..<20 {
            samples.pointee = Float(index)
            packets.submit(pcm.audioBufferList, at: timestamp)
        }
        samples.pointee = -1
        destination.resume()
        try await waitUntil("bounded copies drained") { !failures.value.isEmpty && values.value.count == 32 }
        withExtendedLifetime(packets) {
            XCTAssertEqual(values.value, (0..<16).flatMap { [Float($0), Float($0)] })
            XCTAssertEqual(failures.value, [MeetingFailure.Capture.systemOverrun.rawValue])
        }
    }

    @MainActor func testImmediateProducerTeardownDrainsTheFullQueueAndReleasesItsOwner() async throws {
        let audio = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
        let pcm = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: audio, frameCapacity: 1))
        pcm.frameLength = 1
        let destination = DispatchQueue(label: "meeting.stop.test")
        let delivered = Locked(0)
        let errorCode = Locked(0)
        var producer: MeetingTapQueue? = MeetingTapQueue(queue: destination) { buffer in
            delivered.update { $0 += buffer.frames }
        } fail: { error in
            errorCode.set(error.diagnosticCode)
        }
        let released = { [weak producer] in producer == nil }
        destination.suspend()
        for _ in 0..<16 { producer?.submit(pcm.audioBufferList, at: timestamp) }
        producer = nil
        XCTAssertFalse(released())
        destination.resume()
        try await waitUntil("last packet released after immediate stop") { delivered.value == 16 && released() }
        XCTAssertEqual(errorCode.value, 0)
    }

    func testInvalidAudioFormatsAndIncompleteBuffersAreRejected() throws {
        let audio = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        var asbd = audio.streamDescription.pointee
        let buffer = MeetingTapBuffer()
        asbd.mBitsPerChannel = 16
        XCTAssertThrowsError(try MeetingTapFormat(asbd))
        var list = AudioBufferList(mNumberBuffers: 1, mBuffers: .init(mNumberChannels: 2, mDataByteSize: 8, mData: nil))
        XCTAssertFalse(buffer.copy(&list, at: timestamp))
        var data: [Float] = [0.5, 0.5, 0.25]
        data.withUnsafeMutableBytes { bytes in
            list.mBuffers.mDataByteSize = UInt32(bytes.count)
            list.mBuffers.mData = bytes.baseAddress
            XCTAssertFalse(buffer.copy(&list, at: timestamp))
        }
    }
}
