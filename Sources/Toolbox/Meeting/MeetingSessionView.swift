import SwiftUI

/// The meeting itself replaces setup and navigation. The back button leaves audio running.
struct MeetingSessionView: View {
    @Environment(MeetingModel.self) private var model
    @Environment(AppState.self) private var state
    @State private var notes = false
    let small: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: small ? 12 : 16) {
            HStack(spacing: 12) {
                Button {
                    model.library.selection = model.library.record
                    model.tab = .history
                } label: {
                    Image(systemName: "chevron.left").frame(width: 26, height: 26).contentShape(Rectangle())
                }.buttonStyle(.plain).foregroundStyle(.secondary)
                    .help("Back to meeting history").accessibilityLabel("Back to meeting history")
                MeetingTitle(small: small).layoutPriority(1)
                Spacer(minLength: 8)
                MeetingLiveStatus()
                if model.finished, let item = model.library.record { MeetingTrashButton(item: item) }
                options
            }
            HStack(spacing: small ? 9 : 13) {
                MeetingContentTabs(notes: $notes).frame(width: small ? 176 : 202)
                Spacer(minLength: 4)
                if !model.finished {
                    HStack(spacing: 7) {
                        VStack(alignment: .trailing, spacing: 0) {
                            Text("Assistant").font(.callout.weight(.medium))
                            MeetingAssistantStatus()
                        }.fixedSize()
                        Toggle("Assistant", isOn: Binding(get: { model.assistantOn }, set: model.setAssistant))
                            .labelsHidden().toggleStyle(ToolboxSwitchStyle()).controlSize(.regular).fixedSize()
                            .disabled(!model.canToggleAssistant)
                            .help(model.serviceAvailable ? "Turn ChatGPT guidance on or off while transcription continues." : model.serviceMessage)
                    }
                }
                MeetingGenerateButton()
                if model.finished {
                    Button("New Meeting") { model.newMeeting() }
                        .disabled(model.library.blocked || !model.library.saved || model.noteMaker.busy)
                } else {
                    MeetingPauseButton()
                    MeetingEndButton()
                }
            }
            .controlSize(.large)
            Divider()
            MeetingNotice()
            if let error = model.noteMaker.error {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.error).textSelection(.enabled)
            }
            if notes {
                MeetingNotebook()
            } else {
                MeetingConversation()
            }
        }
        .frame(maxWidth: 960, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, small ? 4 : 16).padding(.top, small ? 20 : 25).padding(.bottom, 12)
        .frame(maxWidth: .infinity)
        .onChange(of: model.noteMaker.busy) { _, busy in if busy { notes = true } }
    }

    private var options: some View {
        Menu {
            if !model.finished {
                Button {
                    if model.compact == nil { model.compact = MeetingCompact() }
                    model.compact?.show(model, state: state)
                } label: { Label("Compact view", systemImage: "pip") }
            }
            Button { model.sheet = .metrics } label: { Label("Metrics", systemImage: "chart.xyaxis.line") }
            Button { model.tab = .settings } label: { Label("Meeting Settings", systemImage: "slider.horizontal.3") }
            Button { state.isDark.toggle() } label: {
                Label(state.isDark ? "Light mode" : "Dark mode", systemImage: state.isDark ? "sun.max" : "moon")
            }
        } label: {
            Image(systemName: "ellipsis.circle").font(.title3).frame(width: 26, height: 26)
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help("Meeting options").accessibilityLabel("Meeting options")
    }
}

struct MeetingContentTabs: View {
    @Binding var notes: Bool

    var body: some View {
        ToolboxTabs(title: "Meeting content", selection: $notes, choices: [false, true], height: 26) {
            Text($0 ? "Notes" : "Transcript")
        }
    }
}

private struct MeetingLiveStatus: View {
    @Environment(MeetingModel.self) private var model
    var body: some View {
        HStack(spacing: 8) {
            if model.phase == .live {
                MeetingWaveform()
                Text(model.practice ? "Practice" : "Live").fontWeight(.medium).foregroundStyle(Theme.success)
            } else if model.finished {
                if model.library.saved {
                    SuccessLabel("Saved")
                } else {
                    Text("Saving…").foregroundStyle(Theme.caution)
                }
            } else if model.phase == .paused {
                Label("Paused", systemImage: "pause.circle.fill").foregroundStyle(Theme.caution)
            } else {
                ProgressView().controlSize(.small)
                Text(model.status)
            }
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                Text(meetingClock(model.elapsed)).monospacedDigit()
            }
        }.font(.callout).foregroundStyle(.secondary).fixedSize()
            .accessibilityElement(children: .combine)
            .help(model.phase == .live ? model.input : model.status)
    }
}

private struct MeetingWaveform: View {
    @Environment(MeetingModel.self) private var model
    @State private var samples = Array(repeating: 0.0, count: 9)
    var body: some View {
        HStack(spacing: 2) {
            ForEach(samples.indices, id: \.self) { index in
                Capsule().fill(Theme.info).frame(width: 2, height: 3 + 17 * samples[index])
            }
        }.frame(height: 20).accessibilityHidden(true)
            .onChange(of: max(model.micLevel, model.callLevel)) { _, value in
                samples.removeFirst()
                samples.append(MeetingAudioLevels.meter(value))
            }
    }
}

struct MeetingPauseButton: View {
    @Environment(MeetingModel.self) private var model
    var body: some View {
        if model.phase == .paused {
            Button { model.resume() } label: { Label("Resume", systemImage: "play.fill") }
                .disabled(model.library.blocked || !model.library.saved)
                .help("Continue the same meeting and restart audio")
        } else {
            Button { model.pause() } label: { Label("Pause", systemImage: "pause.fill") }
                .disabled(model.phase != .live)
                .help("Stop listening until you resume. Notes stay available.")
        }
    }
}

struct MeetingEndButton: View {
    @Environment(MeetingModel.self) private var model
    var body: some View {
        Button { model.stop() } label: {
            Label(model.phase == .starting && model.library.record == nil ? "Cancel" : "End Meeting", systemImage: "stop.fill")
        }
        .buttonStyle(.borderedProminent).tint(Theme.warning).disabled(model.phase == .stopping)
    }
}
