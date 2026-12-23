import AVFoundation
import ScreenCaptureKit

/// Every result gets a new identity, including two identical actions in quick succession.
struct MeetingUpdate: Identifiable, Sendable {
    enum Kind: Sendable { case success, failure, folderUnavailable, removalFailed, blocked }
    let id = UUID()
    let kind: Kind
    let text: String

    init(_ kind: Kind, _ text: String) {
        self.kind = kind
        self.text = text
    }

    var duration: Duration? {
        switch kind {
        case .success: .seconds(4)
        case .failure, .folderUnavailable, .removalFailed: .seconds(10)
        case .blocked: nil
        }
    }
}

/// Keep actionable capture errors separate from library updates.
/// Only text written by Toolbox is safe to display. Framework errors can include paths or device names.
struct MeetingIssue: Equatable {
    enum Recovery: Equatable { case microphone, systemAudio, inputs }

    private static let app = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Toolbox"
    static let waitingForAudio = Self("Waiting for audio. Check for a macOS permission request for \(app).", isError: false)

    let message: String
    let isError: Bool
    let recovery: Recovery?
    let reason: Int
    var missingMicrophone: Bool { reason == MeetingFailure.Capture.micUnavailable.rawValue }

    init(_ message: String, isError: Bool = true, recovery: Recovery? = nil, reason: Int = 0) {
        self.message = message
        self.isError = isError
        self.recovery = recovery
        self.reason = reason
    }

    static func failure(_ error: Error, storage: Bool, practice: Bool) -> Self {
        let failure = error as? MeetingFailure
        if storage { return Self(failure?.message ?? "Check that the meeting folder is connected and writable.") }
        if let speech = error as? MeetingSpeechError { return Self(speech.errorDescription ?? "Speech recognition failed. Check the transcription engine in Settings.") }
        if practice { return Self(failure?.message ?? "Couldn’t read this recording. Choose a different audio file.") }

        let ns = error as NSError
        let capture = failure.flatMap { MeetingFailure.Capture(rawValue: $0.diagnosticCode) }
        if capture == .micPermission || (ns.domain == AVFoundationErrorDomain && ns.code == AVError.applicationIsNotAuthorizedToUseDevice.rawValue) {
            return Self("Microphone access is off. Allow \(app) in Privacy & Security → Microphone, then try again.",
                        recovery: .microphone, reason: MeetingFailure.Capture.micPermission.rawValue)
        }
        let screenDenied = (ns.domain == SCStreamErrorDomain || ns.domain == "SCStreamErrorDomain") && ns.code == SCStreamError.Code.userDeclined.rawValue
        let tap = error as? MeetingTapFailure
        if let tap, tap.status == MACH_RCV_TIMED_OUT || tap.status == MACH_SEND_TIMED_OUT {
            return Self("macOS timed out opening system audio. Check for a permission request for \(app) or open Screen & System Audio Recording, then try again.",
                        recovery: .systemAudio, reason: MeetingFailure.Capture.systemTimeout.rawValue)
        }
        if screenDenied || capture == .systemPermission || tap?.permissionDenied == true {
            return Self("System audio access is off. Allow \(app) in Privacy & Security → Screen & System Audio Recording, then try again.",
                        recovery: .systemAudio, reason: MeetingFailure.Capture.systemPermission.rawValue)
        }
        if let failure {
            return Self(failure.message, recovery: capture == .other ? nil : .inputs, reason: failure.diagnosticCode)
        }
        if tap != nil || ns.domain == SCStreamErrorDomain {
            return Self("Couldn’t start system audio. Check your Mac’s sound output and try Check audio in Settings.",
                        recovery: .inputs, reason: MeetingFailure.Capture.systemStart.rawValue)
        }
        return Self("Couldn’t use this audio input. Check your microphone and system audio separately in Settings.", recovery: .inputs)
    }
}
