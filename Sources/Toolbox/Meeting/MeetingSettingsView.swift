import SwiftUI
import UniformTypeIdentifiers

struct MeetingSettingsView: View {
    @Environment(MeetingModel.self) private var model
    @Environment(AppState.self) private var state

    var body: some View {
        @Bindable var store = model.library
        ScrollView {
            HStack(alignment: .top, spacing: 14) {
                VStack(spacing: 14) {
                    MeetingPanel {
                        MeetingLabel("Practice and diagnostics", "chart.xyaxis.line")
                        HStack {
                            Button {
                                if let url = MeetingChoose.file("Practice with an audio file", types: [.audio, .wav, .mp3, .mpeg4Audio]) {
                                    model.start(file: url)
                                }
                            } label: { Label("Practice audio…", systemImage: "play.circle") }.disabled(!model.ready)
                            Button("Practice questions…") { model.sheet = .rehearsal }.disabled(!model.ready)
                            Button("Metrics") { model.sheet = .metrics }
                        }
                        Text("Practice audio runs on this Mac. Compare saved, local and ChatGPT answers in Practice questions.").meetingHint()
                    }
                    MeetingAudioInputs()
                    MeetingSpeechOptions()
                    MeetingPanel {
                        HStack {
                            MeetingLabel("NVIDIA models", "cpu")
                            Spacer()
                            if model.assets.ready { SuccessLabel("Installed") }
                        }
                        Text("Nemotron 3.5 drafts speech, Parakeet V3 checks the words and Nemotron 3 estimates who spoke. English · 1.56 GB.").meetingHint()
                        if let step = model.assets.step {
                            HStack {
                                ProgressView().controlSize(.small)
                                Text(step).lineLimit(1)
                                Spacer()
                                Button("Cancel") { model.assets.cancel() }
                            }
                        } else {
                            HStack {
                                Button(model.assets.ready ? "Verify and repair" : "Download models") { model.assets.install() }
                                Button("Use local files…") {
                                    if let folder = MeetingChoose.file("Folder with the three NVIDIA models", folder: true) { model.assets.install(from: folder) }
                                }
                            }.disabled(model.running || model.warming)
                            Text("Downloads come from NVIDIA on Hugging Face. Toolbox verifies each model before use.").meetingHint()
                        }
                        if let error = model.assets.error { Text(error).foregroundStyle(Theme.error) }
                    }
                }
                VStack(spacing: 14) {
                    MeetingPlanSettings()
                    MeetingPanel {
                        MeetingLabel("Directed questions", "person.wave.2")
                        TextField("Your first name", text: $store.settings.name).textFieldStyle(.roundedBorder)
                        Toggle("Require my name for every question", isOn: Binding(get: { store.settings.requireName == true }, set: { store.settings.requireName = $0 }))
                            .toggleStyle(ToolboxSwitchStyle())
                        Text("Leave this off to get help with unnamed questions in panel interviews and team calls. Assistant skips questions addressed to another known guest.").meetingHint()
                    }
                    MeetingPanel {
                        HStack {
                            MeetingLabel("Meeting folder", "folder")
                            Spacer()
                            Button("Choose folder…") {
                                let copy = !store.historyUnavailable
                                let prompt = copy ? "Copy and verify your meetings in this folder" : "Save future meetings here without copying previous meetings"
                                if let url = MeetingChoose.file(prompt, folder: true) {
                                    Task { await store.changeFolder(url, copyExisting: copy) }
                                }
                            }.disabled(model.running || store.blocked || (store.historyUnavailable && store.record != nil))
                        }
                        HStack {
                            Text(store.folder.path(percentEncoded: false)).lineLimit(2).truncationMode(.middle)
                            Spacer()
                            RevealButton { NSWorkspace.shared.activateFileViewerSelecting([store.folder]) }
                        }.meetingInset()
                        if FileManager.default.fileExists(atPath: store.files.kept.path) {
                            HStack {
                                Text("Recovery files kept on this Mac")
                                Spacer()
                                RevealButton { NSWorkspace.shared.activateFileViewerSelecting([store.files.kept]) }
                            }
                        }
                        if store.historyUnavailable {
                            HStack {
                                Label("Meeting folder unavailable", systemImage: "exclamationmark.circle.fill").foregroundStyle(Theme.error)
                                Spacer()
                                Button("Retry") { Task { await store.reload() } }.disabled(store.busy || model.running)
                            }
                        }
                        if store.historyUnavailable && store.record != nil {
                            Text("Return to History before choosing a new folder. Your previous meetings will stay in the original folder.").meetingHint(Theme.caution)
                        } else if store.historyUnavailable {
                            Text("The previous folder is unavailable. Choosing another folder leaves previous meetings where they are.").meetingHint(Theme.caution)
                        } else {
                            Text("A new folder gets a verified copy of your meetings.").meetingHint()
                        }
                        Text("Notes and transcripts are readable JSON. A synced folder may upload its contents.").meetingHint()
                        Toggle("Include invite details in history", isOn: $store.settings.includeInvite).toggleStyle(ToolboxSwitchStyle()).disabled(model.running)
                    }
                    MeetingPanel {
                        HStack {
                            MeetingLabel("Compact view", "pip")
                            Spacer()
                            Button("Preview") {
                                if model.compact == nil { model.compact = MeetingCompact() }
                                model.compact?.show(model, state: state)
                            }
                        }
                        Toggle("Hide answers in compact view", isOn: $store.settings.hideCompact).toggleStyle(ToolboxSwitchStyle())
                        Text("Other people may see the panel if you share your screen.").meetingHint()
                    }
                }
            }
        }.scrollBounceBehavior(.basedOnSize)
    }
}

struct MeetingPlanSettings: View {
    @Environment(MeetingModel.self) private var model

    var body: some View {
        let plan = model.plan
        MeetingPanel {
            HStack {
                MeetingLabel("ChatGPT", "bubble.left.and.text.bubble.right")
                Spacer()
                if model.login != nil { ProgressView().controlSize(.small) }
                MeetingUsageLink()
            }
            if model.disconnecting {
                Text("Disconnecting…").foregroundStyle(.secondary)
            } else if let account = plan.account {
                accountRow(account, connected: true)
                Picker("Model", selection: Binding(get: { plan.selected }, set: model.selectChatModel)) {
                    ForEach(plan.models) { choice in Text(choice.label).tag(choice.slug) }
                }.disabled(!model.serviceAvailable || model.running)
                if model.canUsePlan, let choice = plan.selectedModel {
                    if let effort = plan.liveEffort { MeetingEffortPicker(choice: choice, effort: effort) }
                    MeetingFastModePicker(available: choice.fastTier != nil)
                }
                if plan.welcome { Button("Review usage before asking") { model.sheet = .welcome } }
                Text("Review sources before each call. Assistant shares questions and recent conversation. Generate Notes requires separate approval.").meetingHint()
            } else {
                savedAccounts
            }
            if let issue = model.connectionIssue {
                Text(issue).foregroundStyle(Theme.caution).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder private var savedAccounts: some View {
        switch model.plan.registrations {
        case .loading:
            Text("Checking for a saved account…").meetingHint()
        case .unavailable:
            Text("Couldn’t read your saved account. Sign-in is paused to prevent a second connection.").meetingHint(Theme.error)
            Button("Try again") { model.loadAccounts() }
        case .signedOut:
            Text("Use your ChatGPT plan for suggestions and notes. You review the transcript before sharing it for notes. Audio stays local. Sign-in excludes chat history.").meetingHint()
            if model.login != nil {
                Button("Cancel sign-in") { model.login?.cancel() }
            } else {
                Button("Continue with ChatGPT") { model.connect(nil) }.controlSize(.large)
            }
            Text("Plan limits and enabled credits apply. No API key required.").meetingHint()
        case .saved(let account):
            accountRow(account, connected: false)
            Text("Meeting reconnects automatically when it opens. To switch accounts, disconnect this one first.").meetingHint()
        case .multiple(let accounts):
            Text("Keep one saved sign-in. Disconnect the others before reconnecting.").meetingHint(Theme.caution)
            ForEach(accounts) { account in
                HStack {
                    Text(verbatim: account.title).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    DisconnectButton { model.connect(account, disconnect: true) }
                        .accessibilityLabel("Disconnect " + account.title)
                }.disabled(model.login != nil)
            }
        }
    }

    private func accountRow(_ account: MeetingAccount, connected: Bool) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: account.label).lineLimit(1).truncationMode(.middle)
                if connected {
                    SuccessLabel("Connected").font(.callout.weight(.medium))
                } else {
                    Text(model.login == nil ? "Saved on this Mac" : "Reconnecting…").font(.callout).foregroundStyle(model.login == nil ? .secondary : Theme.caution)
                }
            }
            Spacer()
            if !connected && model.login != nil {
                Button("Cancel") { model.login?.cancel() }
            } else {
                if !connected { Button("Reconnect") { model.connect(account) } }
                DisconnectButton { model.connect(account, disconnect: true) }
            }
        }
    }
}

private struct MeetingFastModePicker: View {
    @Environment(MeetingModel.self) private var model
    let available: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Toggle("Fast mode", isOn: Binding(get: { model.plan.liveTier != nil }, set: model.selectFastMode))
                    .toggleStyle(ToolboxSwitchStyle())
                    .accessibilityLabel("Fast mode")
                    .disabled(!available || !model.serviceAvailable || model.running || model.library.readError)
                Spacer()
                Button("View Fast mode Evals") {
                    model.evaluationPage = .fast
                    model.tab = .evals
                }
                .buttonStyle(.link).font(.callout)
            }
            if available {
                Text("Request faster live guidance. May use more of your plan. ChatGPT can still use Standard speed.").meetingHint()
            } else {
                Text("Fast mode isn’t offered for this model on your plan.").meetingHint()
            }
            if model.performance.processing.requested > 0 {
                Text("Last run  ·  \(model.performance.processing.summary)").meetingHint()
            }
        }
    }
}

private struct MeetingEffortPicker: View {
    @Environment(MeetingModel.self) private var model
    let choice: MeetingModelChoice
    let effort: MeetingEffort

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("Live effort").font(.callout.weight(.semibold))
                Spacer()
                Button("Compare in Evals") {
                    model.evaluationPage = .interview
                    model.tab = .evals
                }
                    .buttonStyle(.link).font(.callout)
            }
            if choice.efforts.count > 1 {
                ToolboxTabs(title: "Live effort", selection: Binding(get: { effort }, set: model.selectLiveEffort), choices: choice.efforts) { value in
                    Text(value == .xhigh ? "X-High" : value.title)
                        .accessibilityLabel(value.title).help(value.hint)
                }
                .controlSize(choice.efforts.count > 5 ? .small : .regular)
                .disabled(!model.serviceAvailable || model.running)
            } else {
                Text(effort.title).font(.callout.weight(.medium)).foregroundStyle(Theme.info)
            }
            if model.running {
                Text("End the meeting to change the model, effort or speed.").meetingHint(Theme.caution)
            } else {
                Text(effort.hint).meetingHint([.high, .xhigh, .max].contains(effort) ? Theme.caution : Theme.info)
            }
        }
    }
}
