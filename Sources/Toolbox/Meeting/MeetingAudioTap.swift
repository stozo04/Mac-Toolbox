import AudioToolbox
import CoreAudio
import Foundation

/// Keep the failed step and OSStatus for diagnostics without device names or audio.
struct MeetingTapFailure: Error {
    enum Operation: String {
        case process, createTap, createDevice, readFormat, installCallback, start, stop, removeCallback, destroyDevice, destroyTap
    }
    let operation: Operation
    let status: OSStatus

    var permissionDenied: Bool {
        status == kAudioDevicePermissionsError || status == kAudioUnitErr_Unauthorized
    }

    static func check(_ status: OSStatus, _ operation: Operation) throws {
        guard status != noErr else { return }
        throw Self(operation: operation, status: status)
    }
}

/// Unlike display enumeration, an audio tap requests only the sound of other apps.
/// The caller owns one tap per run and stops it outside the serial callback queue.
@available(macOS 14.2, *)
final class MeetingAudioTap {
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var callback: AudioDeviceIOProcID?
    private var running = false

    static func description(excluding process: AudioObjectID, bundle: String?) throws -> CATapDescription {
        if process == kAudioObjectUnknown {
            guard #available(macOS 26, *), let bundle, !bundle.isEmpty else {
                throw MeetingTapFailure(operation: .process, status: kAudioHardwareBadObjectError)
            }
        }
        let description = CATapDescription(stereoGlobalTapButExcludeProcesses: process == kAudioObjectUnknown ? [] : [process])
        if #available(macOS 26, *), let bundle { description.bundleIDs = [bundle] }
        description.name = "Toolbox Meeting"
        description.isPrivate = true
        description.muteBehavior = .unmuted
        return description
    }

    static func aggregate(_ uuid: UUID) -> [String: Any] {
        // Never add an output device, change the default route or wait for an app to play.
        [
            kAudioAggregateDeviceNameKey: "Toolbox Meeting",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapAutoStartKey: false,
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: uuid.uuidString]]
        ]
    }

    func start(queue: DispatchQueue, receive: @escaping @Sendable (MeetingTapBuffer) -> Void,
               fail: @escaping @Sendable (MeetingFailure) -> Void) throws -> MeetingTapFormat {
        var process = AudioObjectID(kAudioObjectUnknown)
        var pid = ProcessInfo.processInfo.processIdentifier
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(MemoryLayout.size(ofValue: process))
        let system = AudioObjectID(kAudioObjectSystemObject)
        let status = AudioObjectGetPropertyData(system, &address, UInt32(MemoryLayout<pid_t>.size), &pid, &size, &process)
        try MeetingTapFailure.check(status, .process)
        let description = try Self.description(excluding: process, bundle: Bundle.main.bundleIdentifier)
        try MeetingTapFailure.check(AudioHardwareCreateProcessTap(description, &tap), .createTap)
        do {
            try Task.checkCancellation()
            let aggregate = Self.aggregate(description.uuid) as CFDictionary
            try MeetingTapFailure.check(AudioHardwareCreateAggregateDevice(aggregate, &device), .createDevice)
            var audio = AudioStreamBasicDescription()
            address.mSelector = kAudioTapPropertyFormat
            size = UInt32(MemoryLayout.size(ofValue: audio))
            try MeetingTapFailure.check(AudioObjectGetPropertyData(tap, &address, 0, nil, &size, &audio), .readFormat)
            let format = try MeetingTapFormat(audio)
            let delivery = MeetingTapQueue(queue: queue, receive: receive, fail: fail)
            let result = AudioDeviceCreateIOProcIDWithBlock(&callback, device, nil) { _, input, time, _, _ in
                delivery.submit(input, at: time.pointee)
            }
            try MeetingTapFailure.check(result, .installCallback)
            guard let callback else { throw MeetingFailure("Couldn’t prepare system audio.", capture: .systemStart) }
            try Task.checkCancellation()
            try MeetingTapFailure.check(AudioDeviceStart(device, callback), .start)
            running = true
            return format
        } catch {
            stop()
            throw error
        }
    }

    func stop() {
        if let callback {
            if running { report(AudioDeviceStop(device, callback), .stop) }
            running = false
            report(AudioDeviceDestroyIOProcID(device, callback), .removeCallback)
            self.callback = nil
        }
        if device != kAudioObjectUnknown {
            report(AudioHardwareDestroyAggregateDevice(device), .destroyDevice)
            device = AudioObjectID(kAudioObjectUnknown)
        }
        if tap != kAudioObjectUnknown {
            report(AudioHardwareDestroyProcessTap(tap), .destroyTap)
            tap = AudioObjectID(kAudioObjectUnknown)
        }
    }

    private func report(_ status: OSStatus, _ operation: MeetingTapFailure.Operation) {
        guard status != noErr else { return }
        let error = MeetingTapFailure(operation: operation, status: status)
        Log.warning("Couldn’t release a system audio resource", category: "meeting", MeetingMetrics.safeDetails(error))
    }

    deinit { stop() }
}
