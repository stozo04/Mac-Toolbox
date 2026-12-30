import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

struct MeetingAudioInputs: View {
    @Environment(MeetingModel.self) private var model
    @State private var devices = MeetingCapture.devices

    var body: some View {
        @Bindable var store = model.library
        let disconnected = !store.settings.microphoneID.isEmpty && !devices.contains { $0.uniqueID == store.settings.microphoneID && $0.isConnected }
        MeetingPanel {
            HStack {
                MeetingLabel("Audio input", "mic")
                Spacer()
                if !model.running { Text("5-second checks").font(.caption).foregroundStyle(.secondary) }
            }
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) {
                    Picker("Microphone", selection: $store.settings.microphoneID) {
                        Text("Default microphone").tag("")
                        if disconnected {
                            Text("Mic disconnected").tag(store.settings.microphoneID)
                        }
                        ForEach(devices.filter(\.isConnected), id: \.uniqueID) { device in
                            Text(device.localizedName).tag(device.uniqueID)
                        }
                    }.labelsHidden().disabled(!store.settings.microphone)
                    Spacer(minLength: 0)
                    Button { model.start(test: .microphone) } label: { Label("Check mic", systemImage: "mic") }
                        .disabled(!model.ready || disconnected).help("Speak into this microphone for five seconds.")
                    Toggle("Use microphone", isOn: $store.settings.microphone).labelsHidden().toggleStyle(ToolboxSwitchStyle())
                }.disabled(model.running || model.finished)
                if disconnected && store.settings.microphone && !model.running {
                    HStack {
                        Label("Reconnect your microphone or choose another input.", systemImage: "exclamationmark.circle.fill").meetingHint(Theme.error)
                        Spacer(minLength: 0)
                        if devices.contains(where: \.isConnected) {
                            Button("Use Default") { store.settings.microphoneID = "" }.disabled(model.finished)
                        }
                    }
                } else {
                    MeetingInputStatus(track: .microphone)
                }
                Divider()
                HStack(spacing: 8) {
                    Text("Include system audio").fontWeight(.medium)
                    Spacer(minLength: 0)
                    Button { model.start(test: .system) } label: { Label("Check audio", systemImage: "speaker.wave.2") }
                        .disabled(!model.ready).help("Play sound in another app for five seconds. This check ignores the microphone.")
                    Toggle("Include system audio", isOn: $store.settings.system).labelsHidden().toggleStyle(ToolboxSwitchStyle())
                }.disabled(model.running || model.finished)
                MeetingInputStatus(track: .system)
                if model.running && !model.checking { MeetingLevels() }
            }.meetingInset()
            if model.running && !model.checking { Text("Stop the meeting to change audio inputs.").meetingHint() }
        }
        .task { await MeetingCapture.watchInputs(metrics: model.performance.metrics, refresh: refreshInputs) }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refreshInputs() }
        .onChange(of: model.checkResults[.microphone]) { _, _ in validateInput() }
    }

    private func refreshInputs() {
        devices = MeetingCapture.devices
        validateInput()
    }

    private func validateInput() {
        guard model.checkResults[.microphone] != nil || model.notice?.missingMicrophone == true else { return }
        let device = MeetingCapture.microphone(model.library.settings.microphoneID)
        model.validateMicrophone(device?.isConnected == true ? device?.uniqueID : nil)
    }
}

private struct MeetingInputStatus: View {
    @Environment(MeetingModel.self) private var model
    let track: MeetingTrack
    private var mic: Bool { track == .microphone }

    @ViewBuilder var body: some View {
        if model.checkTrack == track && model.phase != .checking {
            Text(model.status).meetingHint()
        } else if model.checkTrack == track {
            HStack(spacing: 10) {
                Text(mic ? "Speak now" : "Play audio in another app").font(.callout)
                ProgressView(value: MeetingAudioLevels.meter(mic ? model.micLevel : model.callLevel))
                    .controlSize(.small).tint(Theme.info)
                    .accessibilityLabel(mic ? "Microphone level" : "System audio level")
            }
        } else if !model.running || model.checking {
            if let levels = model.checkResults[track] {
                result(levels)
            } else {
                Text(mic ? "Speak into your mic during the check." : "Play sound in another app. This check ignores your mic.").meetingHint()
            }
        }
    }

    @ViewBuilder private func result(_ levels: MeetingAudioLevels) -> some View {
        switch levels.result {
        case .detected where levels.brief:
            Text(mic ? "Brief mic sound. Try speaking for a few seconds." : "Brief sound from another app. Try a longer clip.").meetingHint(Theme.caution)
        case .detected:
            HStack(spacing: 6) {
                SuccessLabel(mic ? "Mic picked up sound" : "System audio detected")
                Spacer()
                Text("Peak \(levels.peakDB) dBFS").monospacedDigit().foregroundStyle(.secondary)
            }.font(.callout).accessibilityElement(children: .combine)
        case .low:
            Text(mic ? "Very low mic level. Speak closer or check input volume." : "Very low system audio. Check the volume in the other app.").meetingHint(Theme.caution)
        case .silent:
            Text(mic ? "Mic was silent. Check mute and speak while testing." : "Play audio in another app. If it’s already playing, check Screen & System Audio Recording.").meetingHint(Theme.caution)
        case .noFrames:
            Text(mic ? "No mic data. Reconnect your mic or choose another input." : "No system audio data. Check macOS audio recording permissions.").meetingHint(Theme.error)
        }
    }
}

struct MeetingLevels: View {
    @Environment(MeetingModel.self) private var model
    var body: some View {
        HStack {
            if !model.practice && model.library.settings.microphone {
                Label("Mic", systemImage: "mic").font(.caption)
                ProgressView(value: MeetingAudioLevels.meter(model.micLevel)).accessibilityLabel("Microphone level")
            }
            if model.usingCall {
                Label("Call", systemImage: "speaker.wave.2").font(.caption)
                ProgressView(value: MeetingAudioLevels.meter(model.callLevel)).accessibilityLabel("System audio level")
            }
        }.controlSize(.small)
    }
}

struct MeetingSpeechOptions: View {
    @Environment(MeetingModel.self) private var model
    var small = false

    var body: some View {
        @Bindable var store = model.library
        MeetingPanel(small ? 12 : 16) {
            HStack {
                MeetingLabel("On-device transcription", "waveform")
                Spacer()
                if model.warming { ProgressView().controlSize(.small) }
            }
            HStack {
                ToolboxTabs(title: "Speech engine", selection: $store.settings.nvidia, choices: [false, true]) { nvidia in
                    if nvidia { Label("NVIDIA", systemImage: "star.fill") } else { Text("Apple Speech") }
                }.frame(maxWidth: 300)
                Spacer()
                if store.settings.nvidia && model.assets.ready {
                    MeetingWarmupAction(status: model.warmupStatus) { model.prepareSpeech() }
                }
            }.disabled(model.running || model.warming)
            if store.settings.nvidia {
                MeetingWarmupHint(status: model.warmupStatus, last: store.settings.lastWarmup)
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "star.fill").font(.caption).foregroundStyle(Theme.attention)
                Text("**NVIDIA recommended** for interviews and calls. It made fewer word errors in our tests and supports speaker labels.")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            if store.settings.nvidia {
                Toggle(store.settings.system ? "Label speakers on the call" : "Separate voices on a shared microphone", isOn: $store.settings.labelSpeakers)
                    .toggleStyle(ToolboxSwitchStyle()).disabled(model.running || model.warming)
                Text("Speaker numbers are estimates. You can name a speaker in the transcript.").meetingHint()
            } else {
                Text("Apple Speech starts automatically. No warm-up needed.").meetingHint()
            }
        }
    }
}

struct MeetingNotes: View {
    @Environment(MeetingModel.self) private var model
    var padding: CGFloat = 16

    var body: some View {
        @Bindable var library = model.library
        MeetingPanel(padding) {
            HStack {
                MeetingLabel("Notes", "square.and.pencil")
                Spacer()
                MeetingSaveStatus()
            }
            ZStack(alignment: .topLeading) {
                if library.draft.notes.isEmpty && !model.finished {
                    Text("Jot down a question, a decision or a follow-up…")
                        .foregroundStyle(.tertiary).padding(.leading, 5).padding(.top, 1).allowsHitTesting(false)
                }
                if model.finished {
                    ScrollView {
                        Text(library.draft.notes.isEmpty ? "No notes for this meeting." : library.draft.notes)
                            .font(.system(size: 14)).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                    }
                } else {
                    TextEditor(text: $library.draft.notes)
                        .scrollContentBackground(.hidden).font(.system(size: 14))
                        .disabled(model.phase == .stopping || !library.prepared || library.readError)
                        .accessibilityLabel("Meeting notes")
                }
            }.frame(maxHeight: .infinity)
        }
    }

}

struct MeetingSaveStatus: View {
    @Environment(MeetingModel.self) private var model

    var body: some View {
        let library = model.library
        if library.critical || library.readError {
            Label(status, systemImage: "exclamationmark.circle").font(.caption).foregroundStyle(Theme.error)
        } else if library.recovering {
            Label(status, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(Theme.caution)
        } else if library.saved {
            SuccessLabel(status).font(.caption)
        } else {
            Text(status).font(.caption).foregroundStyle(Theme.caution)
        }
    }

    private var status: String {
        let store = model.library
        if store.critical || store.readError { return "Check storage" }
        if store.recovering { return "In recovery" }
        if !store.saved { return "Saving…" }
        if store.record == nil { return "Draft saved on Mac" }
        return store.settings.folder == nil ? "Saved on Mac" : "Saved in Meetings folder"
    }
}
