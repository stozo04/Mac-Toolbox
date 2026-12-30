import SwiftUI
import XCTest
@testable import Toolbox

final class MeetingLayoutTests: XCTestCase {
    @MainActor func testCalendarSetupAndConnectedCalendarFitBothWindowSizes() async throws {
        let synced = MeetingCalendarTests.Synced()
        let model = MeetingModel(files: try meetingFiles(), calendarAccess: synced)
        await model.open(registerQuit: false)
        model.selectTab(.calendar)
        await model.calendar.loadChoices()
        for connected in [false, true] {
            if connected {
                synced.items = [MeetingInvite(id: "one", title: "Acorn engineering interview", start: .now, end: Date().addingTimeInterval(1_800),
                                               guests: ["Robin", "Taylor"], organizer: "Robin", place: "Phone")]
                await model.chooseCalendar("work")
            }
            let title = connected ? "Calendar-events" : "Calendar-connect"
            try render(model, dark: true, size: CGSize(width: 1_200, height: 760), name: title)
            try render(model, dark: false, size: CGSize(width: 900, height: 600), name: title)
        }
        await model.library.flush()
    }

    @MainActor func testCurrentFitsSmallAndDefaultWindowsWithAndWithoutInvite() async throws {
        let model = MeetingModel(files: try meetingFiles())
        await model.open(registerQuit: false)
        model.select(MeetingInvite(id: "preview", title: "Engineering Interview", start: Date().addingTimeInterval(300),
                                   end: Date().addingTimeInterval(3_000), guests: ["Alex Park", "Mia Chen"]))
        model.library.draft.notes = "Ask about the first project and how the team measures success.\n\nLeave time for questions."
        await model.library.flush()
        XCTAssertTrue(model.ready)
        for withInvite in [true, false] {
            if !withInvite { model.select(nil) }
            XCTAssertEqual(model.invite != nil, withInvite)
            XCTAssertFalse(model.assistantOn)
            try render(model, dark: true, size: CGSize(width: 1_200, height: 760), name: withInvite ? "Calendar-start" : "Ad-hoc")
            try render(model, dark: false, size: CGSize(width: 900, height: 600), name: withInvite ? "Calendar-start" : "Ad-hoc")
        }
        model.tab = .settings
        try render(model, dark: true, size: CGSize(width: 900, height: 600))
    }

    @MainActor func testAudioErrorsAreRedAtMinimumWindowSizeInBothThemes() async throws {
        let model = MeetingModel(files: try meetingFiles())
        await model.open(registerQuit: false)
        for (name, domain) in [("Audio-denied", "com.apple.ScreenCaptureKit.SCStreamErrorDomain"), ("Audio-error", "other")] {
            model.notice = MeetingIssue.failure(NSError(domain: domain, code: -3801), storage: false, practice: false)
            for dark in [true, false] {
                try render(model, dark: dark, size: CGSize(width: 900, height: 600), name: name + (dark ? "-dark" : "-light"))
            }
        }
    }

    @MainActor func testFolderAlertsAndConfirmationsAreDistinctInBothAppearances() async throws {
        let model = MeetingModel(files: try meetingFiles())
        await model.open(registerQuit: false)
        for dark in [true, false] {
            let suffix = dark ? "-dark" : "-light"
            let size = CGSize(width: 900, height: 600)
            model.library.showUnavailableFolder()
            try render(model, dark: dark, size: size, name: "Folder-error" + suffix)
            model.library.update = MeetingUpdate(.success, "Meeting folder changed. Copies verified.")
            try render(model, dark: dark, size: size, name: "Folder-success" + suffix)
        }
    }

    @MainActor func testDisconnectedHistoryDoesNotShowAnEmptyLibrary() async throws {
        let files = try meetingFiles()
        let missing = files.root.appendingPathComponent("offline", isDirectory: true)
        try files.store(MeetingSettings(folder: missing.path), in: "settings.json")
        let model = MeetingModel(files: files)
        await model.open(registerQuit: false)
        model.tab = .history
        model.library.dismiss(try XCTUnwrap(model.library.update))
        XCTAssertTrue(model.library.historyUnavailable)
        for dark in [true, false] {
            try render(model, dark: dark, size: CGSize(width: 900, height: 600), name: "History-offline" + (dark ? "-dark" : "-light"))
        }
    }

    @MainActor func testHistoryFitsWithGroupAndTrashButtons() async throws {
        let files = try meetingFiles()
        let archive = MeetingArchive(files, settings: .init())
        let recent = MeetingRecord(title: "Design review", notes: "Follow up on the light theme and keyboard navigation.",
                                   startedAt: "2026-12-18T15:00:00Z", status: "complete",
                                   segments: [.init(text: "Can we test this at the smaller window size?", final: true, offset: 3, sequence: 0, track: .system, speaker: 1),
                                              .init(text: "Yes, I’ll check both themes.", final: true, offset: 10, sequence: 1, track: .microphone)],
                                   input: "Microphone + system audio", model: "Apple Speech")
        let others = ["Architecture interview", "Untitled meeting", "Untitled meeting", "A long project release review with follow-up items for the whole team"]
        let older = others.enumerated().map {
            MeetingRecord(title: $0.element, notes: "", startedAt: "2026-12-\(17 - $0.offset)T13:00:00Z", status: "complete", input: "Microphone", model: "Local")
        }
        try await archive.importRecords([recent] + older)
        let model = MeetingModel(files: files)
        await model.open(registerQuit: false)
        let library = model.library
        library.assign(.init(.work, "Product design"), to: try XCTUnwrap(library.snapshot(for: recent)))
        library.assign(.init(.interview, "Acorn"), to: try XCTUnwrap(library.snapshot(for: XCTUnwrap(older.first))))
        model.tab = .history
        try render(model, dark: true, size: CGSize(width: 1_200, height: 760))
        try render(model, dark: false, size: CGSize(width: 900, height: 600))
        library.selection = older.last
        try render(model, dark: true, size: CGSize(width: 900, height: 600), name: "LongHistory")
    }

    @MainActor func testSettingsFitsBothThemesWithAllSwitchesOn() async throws {
        let model = MeetingModel(files: try meetingFiles())
        await model.open(registerQuit: false)
        model.tab = .settings
        model.library.settings = MeetingSettings(microphone: true, system: true, includeInvite: true, hideCompact: true,
                                                 nvidia: true, labelSpeakers: true, requireName: true)
        try render(model, dark: true, size: CGSize(width: 1_200, height: 1_040), name: "SettingsDark")
        try render(model, dark: false, size: CGSize(width: 900, height: 1_080), name: "SettingsLight")
    }

    @MainActor func testDisconnectedInputAndTimeoutFitTogetherInSettings() async throws {
        let model = MeetingModel(files: try meetingFiles())
        await model.open(registerQuit: false)
        model.tab = .settings
        model.library.settings.microphoneID = "unplugged-fixture"
        model.library.settings.microphone = true
        model.library.settings.system = true
        model.notice = MeetingIssue.failure(MeetingTapFailure(operation: .start, status: 268_451_843), storage: false, practice: false)
        try render(model, dark: true, size: CGSize(width: 1_200, height: 1_040), name: "Audio-recovery")
        try render(model, dark: false, size: CGSize(width: 900, height: 1_080), name: "Audio-recovery")
        await model.library.flush()
    }

    @MainActor func testSettingsSwitchRemainsBlueWhenOnAndNeutralWhenOffInAnInactiveWindow() throws {
        for dark in [true, false] {
            for on in [true, false] {
                for locked in [true, false] {
                    let view = Toggle("Microphone", isOn: .constant(on))
                        .labelsHidden().toggleStyle(ToolboxSwitchStyle()).disabled(locked)
                        .padding(4).background(Theme.card)
                        .environment(\.colorScheme, dark ? .dark : .light)
                        .environment(\.controlActiveState, .inactive)
                    let host = NSHostingView(rootView: view)
                    let window = NSWindow(contentRect: CGRect(origin: .zero, size: host.fittingSize), styleMask: [.titled], backing: .buffered, defer: false)
                    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                    window.contentView = host
                    defer { window.contentView = nil }
                    host.layoutSubtreeIfNeeded()
                    let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                    host.cacheDisplay(in: host.bounds, to: bitmap)
                    let pixels = try RGBAPixels(XCTUnwrap(bitmap.cgImage), alpha: .premultipliedLast)
                    var blue = 0
                    for y in 0..<pixels.height {
                        for x in 0..<pixels.width {
                            let color = try pixels.components(x, y)
                            if Int(color.b) - Int(color.r) > 65, color.b > color.g { blue += 1 }
                        }
                    }
                    XCTAssertEqual(blue > pixels.width * pixels.height / 20, on, "Dark \(dark), locked \(locked), blue pixels \(blue)")
                }
            }
        }
    }

    @MainActor func testOnlyTheSelectedMeetingTabIsBlueEvenWhenAnotherWindowHasFocus() throws {
        for dark in [true, false] {
            for notes in [false, true] {
                let view = MeetingContentTabs(notes: .constant(notes)).frame(width: 176)
                    .environment(\.colorScheme, dark ? .dark : .light)
                    .environment(\.controlActiveState, .inactive)
                let host = NSHostingView(rootView: view)
                let window = NSWindow(contentRect: CGRect(origin: .zero, size: host.fittingSize), styleMask: [.titled], backing: .buffered, defer: false)
                window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                window.contentView = host
                defer { window.contentView = nil }
                host.layoutSubtreeIfNeeded()
                let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: bitmap)
                let pixels = try RGBAPixels(XCTUnwrap(bitmap.cgImage), alpha: .premultipliedLast)
                var left = 0, right = 0
                for y in 0..<pixels.height {
                    for x in 0..<pixels.width {
                        let pixel = try pixels.components(x, y)
                        guard Int(pixel.b) - Int(pixel.r) > 65, pixel.b > pixel.g else { continue }
                        if x < pixels.width / 2 { left += 1 } else { right += 1 }
                    }
                }
                let area = pixels.width * pixels.height
                XCTAssertGreaterThan(notes ? right : left, area / 4)
                XCTAssertLessThan(notes ? left : right, area / 20)
            }
        }
    }

    @MainActor func testGlobalAndMeetingTabHighlightsFollowSelectionInBothThemes() throws {
        let model = MeetingModel(files: try meetingFiles())
        for dark in [true, false] {
            let state = AppState(arguments: [])
            state.isDark = dark
            let width: CGFloat = dark ? 1_200 : 900
            var previous = 0.0
            for page in TopBar.pages {
                state.page = page
                let center = try blueCenter(TopBar().frame(width: width).environment(state), dark: dark)
                XCTAssertGreaterThan(center, previous, page.logName)
                previous = center
            }
            previous = 0
            for tab in MeetingTab.allCases {
                model.tab = tab
                let view = MeetingHeading(small: !dark).frame(width: width - 40).environment(model)
                let center = try blueCenter(view, dark: dark, start: 0.35)
                XCTAssertGreaterThan(center, previous, tab.rawValue)
                previous = center
            }
        }
    }

    @MainActor func testAssistantModesAndSegmentedChoicesStayBlueInAnInactiveWindow() throws {
        for dark in [true, false] {
            for mode in MeetingMode.allCases {
                let view = MeetingModeSlider(mode: .constant(mode)).frame(width: 384)
                XCTAssertEqual(try blueCenter(view, dark: dark), (Double(mode.rawValue) + 0.5) / 3, accuracy: 0.04)
            }
            for nvidia in [false, true] {
                let view = ToolboxTabs(title: "Speech engine", selection: .constant(nvidia), choices: [false, true]) { selected in
                    if selected { Label("NVIDIA", systemImage: "star.fill") } else { Text("Apple Speech") }
                }.frame(width: 300)
                XCTAssertEqual(try blueCenter(view, dark: dark), nvidia ? 0.75 : 0.25, accuracy: 0.04)
            }
            for (index, pack) in MeetingPrep.allCases.enumerated() {
                let view = ToolboxTabs(title: "Question packs", selection: .constant(pack), choices: MeetingPrep.allCases) {
                    Text($0.rawValue)
                }.frame(width: 400)
                XCTAssertEqual(try blueCenter(view, dark: dark), (Double(index) + 0.5) / Double(MeetingPrep.allCases.count), accuracy: 0.04)
            }
        }
    }

    /// Look for one solid blue region, ignoring the waveform icon on the left of Meeting.
    @MainActor private func blueCenter<Content: View>(_ content: Content, dark: Bool, start: Double = 0) throws -> Double {
        let view = content.background(Theme.background).environment(\.colorScheme, dark ? .dark : .light).environment(\.controlActiveState, .inactive)
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: host.fittingSize), styleMask: [.titled], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        defer { window.contentView = nil }
        host.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let pixels = try RGBAPixels(XCTUnwrap(bitmap.cgImage), alpha: .premultipliedLast)
        var blue = [Int]()
        for x in Int(Double(pixels.width) * start)..<pixels.width {
            var count = 0
            for y in 0..<pixels.height {
                let pixel = try pixels.components(x, y)
                if Int(pixel.b) - Int(pixel.r) > 65 && pixel.b > pixel.g { count += 1 }
            }
            if count > pixels.height / 5 { blue.append(x) }
        }
        let first = try XCTUnwrap(blue.first)
        let last = try XCTUnwrap(blue.last)
        XCTAssertGreaterThan(blue.count, Int(20 * window.backingScaleFactor))
        XCTAssertGreaterThan(Double(blue.count) / Double(last - first + 1), 0.9)
        return Double(first + last) / (2 * Double(pixels.width))
    }

    @MainActor func testSettingsLayoutWithOneConnectedAccountOrAReconnectAction() async throws {
        let fixture = MeetingPlanFixture()
        let files = try meetingFiles()
        try files.store([fixture.first], in: "accounts.json")
        let model = MeetingModel(files: files, planServices: fixture.services)
        await model.open(registerQuit: false)
        try await waitUntil("the saved account needs a reconnect") { model.login == nil }
        model.tab = .settings
        try render(model, dark: false, size: CGSize(width: 900, height: 600), name: "Reconnect")
        try fixture.save(fixture.first)
        model.connect(fixture.first)
        try await waitUntil("the saved account connects") { model.login == nil }
        XCTAssertTrue(model.canUsePlan)
        try render(model, dark: true, size: CGSize(width: 1_200, height: 780), name: "Connected")
    }

    @MainActor func testEvalsAndEffortFitWithoutSendingAPrompt() async throws {
        let fixture = MeetingPlanFixture()
        let files = try meetingFiles()
        let model = MeetingModel(files: files, planServices: fixture.services)
        await model.open(registerQuit: false)
        model.tab = .evals
        try render(model, dark: true, size: CGSize(width: 1_200, height: 872), name: "Live-calls", evaluation: .calls)
        try render(model, dark: false, size: CGSize(width: 900, height: 600), name: "Live-calls", state: .inactive, evaluation: .calls)
        try render(model, dark: true, size: CGSize(width: 1_200, height: 780), name: "Evals", evaluation: .models)
        try render(model, dark: false, size: CGSize(width: 900, height: 600), name: "Evals", evaluation: .models)
        try render(model, dark: true, size: CGSize(width: 1_200, height: 900), name: "Corrections", evaluation: .corrections)
        try render(model, dark: false, size: CGSize(width: 900, height: 600), name: "Corrections", state: .inactive, evaluation: .corrections)
        try render(model, dark: true, size: CGSize(width: 1_200, height: 872), name: "Interview", evaluation: .interview)
        try render(model, dark: false, size: CGSize(width: 900, height: 600), name: "Interview", state: .inactive, evaluation: .interview)
        try render(model, dark: true, size: CGSize(width: 1_200, height: 872), name: "Fast-mode", evaluation: .fast)
        try render(model, dark: false, size: CGSize(width: 900, height: 600), name: "Fast-mode", state: .inactive, evaluation: .fast)
        model.performance.record(.liveFirstDelta, 542)
        model.performance.record(.liveAfterDelta, 173)
        model.performance.record(.cloudEndToEnd, 865)
        model.performance.recordLiveAnswer(865)
        model.performance.record(.liveFirstDelta, 521)
        model.performance.record(.liveAfterDelta, 146)
        model.performance.record(.cloudEndToEnd, 790)
        model.performance.recordLiveAnswer(790)
        model.performance.recordProcessing(.standard, fastRequested: true, request: 1)
        model.performance.recordProcessing(.fast, fastRequested: true, request: 2)
        model.sheet = .metrics
        try renderDialog(model, name: "Live-timing")
        model.sheet = nil
        XCTAssertTrue(fixture.requests.isEmpty)
        try files.store([fixture.first], in: "accounts.json")
        try fixture.save(fixture.first)
        fixture.testModels = MeetingPlanFixture.effortCatalog
        let connected = MeetingModel(files: files, planServices: fixture.services)
        await connected.open(registerQuit: false)
        try await waitUntil("the test catalog is ready") { connected.login == nil }
        connected.tab = .settings
        connected.selectLiveEffort(.medium)
        connected.selectFastMode(true)
        try render(connected, dark: true, size: CGSize(width: 1_200, height: 780), name: "Astra")
        connected.selectChatModel("gpt-6-luna")
        try render(connected, dark: false, size: CGSize(width: 900, height: 600), name: "Luna")
        XCTAssertEqual(fixture.requests.count, 1)
        XCTAssertTrue(fixture.requests.allSatisfy { $0.httpMethod == "GET" })
    }

    @MainActor func testPracticeReviewAndMatchedExcerptFitMinimumWindow() async throws {
        let model = MeetingModel(files: try meetingFiles())
        await model.open(registerQuit: false)
        let sample = MeetingReference(title: "Leadership example", question: "How do you support a teammate?",
                                      alternatives: ["How do you help a teammate get started?"],
                                      text: "Ask where they feel stuck. Pair on a small task, then check in after their first review.",
                                      source: "Example practice session")
        let url = model.library.files.root.appendingPathComponent("fixture.json")
        try JSONEncoder().encode(MeetingReferencePack(items: [sample])).write(to: url)
        await model.references.preview([url])
        model.tab = .sources
        let size = CGSize(width: 900, height: 600)
        try render(model, dark: true, size: size, name: "Review")
        model.references.addAll()
        model.tab = .current
        model.coach.ask(sample.question, profile: [])
        XCTAssertEqual(model.coach.reference, sample)
        try render(model, dark: false, size: size, name: "Excerpt")
    }

    @MainActor func testLiveMeetingFitsBothWindowsWithPinnedAdviceAndPausedControls() async throws {
        let feed = MeetingFixture.Feed.makeStream()
        defer { feed.continuation.finish() }
        let model = MeetingModel(files: try meetingFiles()) { _, _, _, _, _, output in MeetingFixture(feed, output: output) }
        await model.open(registerQuit: false)
        model.library.settings.system = true
        model.library.settings.name = "Taylor"
        model.library.draft.title = "Platform engineering interview"
        model.start(assistant: true)
        feed.continuation.yield(.ready(MeetingMetrics.now - 65_000))
        try await waitUntil("session opened") { model.phase == .live }
        feed.continuation.yield(.text(.init(track: .microphone, text: "Thanks for making the time. I’m ready to walk through the exercise.", final: true, offset: 2)))
        feed.continuation.yield(.text(.init(track: .system, text: "How would you find two numbers in an array that add up to a target?", final: true, offset: 9, speaker: 1)))
        try await waitUntil("pinned cue") { model.coach.local?.origin == "Prepared cue" }
        let turn = try XCTUnwrap(model.library.record?.segments.last)
        model.library.name(turn, as: "Morgan Lee")
        feed.continuation.yield(.text(.init(track: .microphone, text: "I’d keep a map of the numbers I’ve already seen and check for the complement as I go.", final: true, offset: 22)))
        feed.continuation.yield(.text(.init(track: .system, text: "Let’s talk about what happens if the same number appears twice.", final: false, offset: 41, speaker: 1)))
        try await waitUntil("streaming line") { model.library.record?.segments.count == 4 }
        let id = try XCTUnwrap(model.library.record?.id)
        XCTAssertTrue(model.focused)
        XCTAssertEqual(model.coach.advice(for: turn.id)?.local?.origin, "Prepared cue")
        try render(model, dark: true, size: CGSize(width: 1_200, height: 760), name: "Live")
        try render(model, dark: false, size: CGSize(width: 900, height: 600), name: "Live")
        feed.continuation.yield(.text(.init(track: .system, text: "Let’s talk about what happens if the same number appears twice.", final: true, offset: 41, speaker: 1)))
        model.pause()
        try await waitUntil("session paused") { model.phase == .paused }
        XCTAssertEqual(model.library.record?.id, id)
        try render(model, dark: true, size: CGSize(width: 900, height: 600), name: "Paused")
        model.stop()
        try await waitUntil("session ended") { model.finished }
        try render(model, dark: false, size: CGSize(width: 1_200, height: 760), name: "Ended")
    }

    @MainActor func testOnlyLiveGuidanceIsPinnedInBothWindowSizes() async throws {
        let files = try meetingFiles()
        let fixture = MeetingPlanFixture()
        try files.store([fixture.first], in: "accounts.json")
        try fixture.save(fixture.first)
        var services = fixture.services
        let reply = "I build scheduling software for teams that need to coordinate shifts. " +
            "In my last project, I worked directly with the people handling schedule changes. " +
            "We made coverage easier to see and let coordinators resolve conflicts without switching tools. " +
            "I’d like to bring that mix of technical work and time with customers to this role."
        let reminder = "Explain why the customer work led to applying for this particular role."
        let checkout = "Check payment status. Reuse the original key. Avoid a duplicate charge."
        let nextStep = "Find the payment by order ID. Reconcile any pending charge before retrying."
        let decisions = MeetingCoachingTestCase.Requests()
        decisions.respond = { input in
            if input.utterance.hasPrefix("How would you retry") { return "IDEA|" + checkout }
            if input.utterance.hasPrefix("I am stuck") { return "HINT:IDEA|" + nextStep }
            if input.speaker != "You" { return "D1|" + reply }
            return input.utterance.hasPrefix("I worked directly") ? "REFOCUS:IDEA|" + reminder : "SKIP|"
        }
        services.stream = { request, headers, update in
            await headers(1)
            return .init(deltas: try await decisions.send(request, update: update))
        }
        let feed = MeetingFixture.Feed.makeStream()
        defer { feed.continuation.finish() }
        let model = MeetingModel(files: files, planServices: services) { _, _, _, _, _, output in MeetingFixture(feed, output: output) }
        await model.open(registerQuit: false)
        try await waitUntil("fixture account loaded") { model.login == nil }
        let reference = "I build software that helps teams coordinate shifts. I started by writing tools for a single scheduling desk. " +
            "Then I worked with the managers and coordinators who handled last-minute coverage changes. " +
            "They needed to see who was available and resolve conflicts in one place. " +
            "We kept the first version simple and watched people use it during a shift change. " +
            "I still try to spend time with the people doing the work before I decide what to put on a screen."
        model.sources.save(.init(topic: "Verified background", fact: reply, origin: "Reviewed"))
        model.references.save(.init(title: "Background", question: "Tell me about yourself.", text: reference, source: "Interview practice"))
        model.library.settings.system = true
        model.library.draft.title = "Product Engineering Interview"
        model.beginSetup()
        model.chooseAssistant(true)
        model.confirmAssistant()
        feed.continuation.yield(.ready(MeetingMetrics.now - 65_000))
        try await waitUntil("two inputs started") { model.phase == .live }
        let question = "Tell me about yourself and what made you apply today?"
        feed.continuation.yield(.text(.init(track: .system, text: question, final: true, offset: 8, speaker: 1)))
        try await waitUntil("live guidance appeared") { model.coach.online?.pending == false }
        XCTAssertNil(model.coach.reference)
        XCTAssertNil(model.coach.local)
        XCTAssertEqual(model.coach.online?.text, reply)
        let pin = try XCTUnwrap(model.coach.pin)
        let first = try XCTUnwrap(model.library.record?.segments.first)
        model.library.name(first, as: "Morgan Lee")
        feed.continuation.yield(.text(.init(track: .microphone, text: "I build scheduling software for teams that need to coordinate shifts.", final: true, offset: 16)))
        feed.continuation.yield(.text(.init(track: .system, text: "Mm-hmm.", final: true, offset: 20, speaker: 1)))
        feed.continuation.yield(.text(.init(track: .system, text: "Okay.", final: true, offset: 24, speaker: 1)))
        feed.continuation.yield(.text(.init(track: .system, text: "Right.", final: true, offset: 28, speaker: 1)))
        feed.continuation.yield(.text(.init(track: .microphone, text: "I worked directly with the people handling schedule changes.", final: false, offset: 26)))
        try await waitUntil("filtered transcript") { model.library.record?.segments.count == 6 }
        XCTAssertEqual(model.library.displayedTurns.count, 3)
        XCTAssertNil(model.coach.cue)
        XCTAssertEqual(model.coach.pin?.visible, true)
        try render(model, dark: true, size: CGSize(width: 1_200, height: 760), name: "Pinned")
        try render(model, dark: false, size: CGSize(width: 900, height: 600), name: "Pinned")
        feed.continuation.yield(.text(.init(track: .microphone, text: "I worked directly with the people handling schedule changes.", final: true, offset: 26)))
        try await waitUntil("independent refocus line") { model.coach.cue?.text == reminder }
        XCTAssertEqual(model.coach.pin?.id, pin.id)
        XCTAssertEqual(model.coach.pin?.visible, true)
        XCTAssertEqual(model.coach.online?.text, reply)
        for dark in [true, false] {
            let state: ControlActiveState = dark ? .key : .inactive
            try render(model, dark: dark, size: CGSize(width: dark ? 1_200 : 900, height: dark ? 760 : 600), name: "Cue", state: state)
            try render(model, dark: dark, size: CGSize(width: dark ? 425 : 370, height: dark ? 470 : 365), name: "Compact", state: state, compact: true)
        }
        model.coach.live?.guidance.dismissCue(try XCTUnwrap(model.coach.cue?.id))
        XCTAssertNil(model.coach.cue)
        XCTAssertEqual(model.coach.pin?.visible, true)
        model.coach.dismissPin(pin.id)
        model.library.transcript.showAll = true
        try render(model, dark: true, size: CGSize(width: 900, height: 600), name: "AllReplies")
        let retry = "How would you retry checkout if the payment timed out?"
        feed.continuation.yield(.text(.init(track: .system, text: retry, final: true, offset: 40, speaker: 1)))
        try await waitUntil("three talking points") { model.coach.online?.text == checkout }
        let replyStart = "I am stuck on how to tell if the customer paid."
        feed.continuation.yield(.text(.init(track: .microphone, text: replyStart, final: true, offset: 48)))
        try await waitUntil("extra hint") { model.coach.cue?.text == nextStep }
        XCTAssertEqual(model.coach.pin?.question, retry)
        XCTAssertEqual(model.coach.online?.text, checkout)
        XCTAssertEqual(model.library.record?.segments.last?.text, replyStart)
        for dark in [true, false] {
            try render(model, dark: dark, size: CGSize(width: dark ? 1_200 : 900, height: dark ? 760 : 600), name: "Points")
            try render(model, dark: dark, size: CGSize(width: dark ? 425 : 370, height: dark ? 470 : 365), name: "CompactPoints", compact: true)
        }
        model.stop()
        try await waitUntil("test call ended") { model.finished }
    }

    @MainActor func testSetupDialogsFitAndRequireAnExplicitStartOnEitherPath() async throws {
        let files = try meetingFiles()
        let model = MeetingModel(files: files)
        await model.open(registerQuit: false)
        model.beginSetup()
        XCTAssertFalse(model.serviceAvailable)
        try renderDialog(model, name: "Disconnected")
        model.chooseAssistant(false)
        XCTAssertEqual(model.sheet, .transcriptOnly)
        try renderDialog(model, name: "Transcript-only")
        model.sheet = nil
        XCTAssertFalse(model.running)
        await model.library.flush()

        let account = MeetingPlanFixture()
        try files.store([account.first], in: "accounts.json")
        try account.save(account.first)
        let connected = MeetingModel(files: files, planServices: account.services)
        await connected.open(registerQuit: false)
        try await waitUntil("test service connected") { connected.login == nil }
        connected.library.settings.system = true
        connected.references.save(.init(title: "Background", question: "Tell me about yourself.", text: "I design software.", source: "Practice"))
        connected.select(.init(id: "sample", title: "Acorn Interview", start: .now, end: .now.addingTimeInterval(3_600), guests: ["Jamie Cole"]))
        connected.selectContext(.init(.interview, "Acorn"))
        connected.beginSetup()
        XCTAssertTrue(connected.serviceAvailable)
        try renderDialog(connected, name: "Assistant-choice")
        connected.chooseAssistant(true)
        XCTAssertEqual(connected.sheet, .startAssistant)
        XCTAssertEqual(connected.review.count, 1)
        try renderDialog(connected, name: "Review")
        let folder = files.root.appendingPathComponent("Interview", isDirectory: true)
        let company = folder.appendingPathComponent("Acorn", isDirectory: true)
        try MeetingFiles.create(company)
        try "Software engineer".write(to: folder.appendingPathComponent("Résumé.md"), atomically: true, encoding: .utf8)
        try "Engineering position".write(to: company.appendingPathComponent("Position.txt"), atomically: true, encoding: .utf8)
        connected.review.changeFolder(folder)
        XCTAssertFalse(connected.canConfirmAssistant)
        try await waitUntil("both scopes offered for review") { connected.canConfirmAssistant }
        XCTAssertEqual(connected.review.count, 3)
        try renderDialog(connected, name: "Interview-folder", active: .inactive)
        let extra = files.root.appendingPathComponent("Extra.txt")
        try "Bring a question about the role.".write(to: extra, atomically: true, encoding: .utf8)
        connected.review.add([extra])
        try await waitUntil("one more document") { connected.canConfirmAssistant }
        XCTAssertEqual(connected.review.count, 4)
        try renderDialog(connected, name: "Interview-files")
        connected.library.settings.system = false
        connected.library.settings.requireName = true
        connected.review.add([files.root.appendingPathComponent("Unsupported.bin")])
        try await waitUntil("unsupported file notice") { !connected.review.reading && connected.review.warning != nil }
        try renderDialog(connected, name: "Interview-notices")
        connected.library.settings.system = true
        connected.library.settings.requireName = false
        connected.offerSources(MeetingContext(.work, "Checkout"))
        XCTAssertTrue(connected.review.items.isEmpty)
        try renderDialog(connected, name: "Work-review")
        connected.sheet = nil
        XCTAssertFalse(connected.running)
        XCTAssertNil(connected.coach.live)
        await connected.library.flush()
    }

    func testOneTurnAndOneImportedMeetingUseSingularLabels() {
        XCTAssertEqual(meetingCount(1, "turn"), "1 turn")
        XCTAssertEqual(meetingCount(1, "meeting"), "1 meeting")
        XCTAssertEqual(meetingCount(0, "turn"), "0 turns")
        XCTAssertEqual(meetingCount(2, "meeting"), "2 meetings")
    }
}

extension MeetingLayoutTests {
    @MainActor private func renderDialog(_ model: MeetingModel, name: String, active: ControlActiveState = .key) throws {
        for dark in [true, false] {
            let state = AppState(arguments: ["--page", "Meeting"])
            state.isDark = dark
            let view = MeetingDialog().background(Theme.background).tint(Theme.selection)
                .environment(state).environment(model)
                .environment(\.colorScheme, dark ? .dark : .light)
                .environment(\.controlActiveState, active)
            let host = NSHostingView(rootView: view)
            let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 600, height: 550), styleMask: [.titled], backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            window.contentView = host
            defer { window.contentView = nil }
            host.layoutSubtreeIfNeeded()
            let size = host.fittingSize
            if model.sheet == .metrics {
                XCTAssertEqual(size.width, 615 + 44)
            } else {
                XCTAssertLessThanOrEqual(size.width, 600)
            }
            XCTAssertLessThanOrEqual(size.height, 545)
            XCTAssertGreaterThan(size.height, 90)
            window.setContentSize(size)
            host.layoutSubtreeIfNeeded()
            if let path = ProcessInfo.processInfo.environment["MEETING_SNAPSHOT_DIR"] {
                let directory = URL(fileURLWithPath: path, isDirectory: true)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: bitmap)
                let filename = "Meeting-\(name)-\(dark ? "dark" : "light").png"
                try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: directory.appendingPathComponent(filename))
            }
        }
    }

    @MainActor private func render(_ model: MeetingModel, dark: Bool, size: CGSize, name: String? = nil, state active: ControlActiveState = .key,
                                   compact: Bool = false, evaluation: MeetingEvalsView.Page = .interview) throws {
        model.evaluationPage = evaluation
        let state = AppState(arguments: ["--page", "Meeting"])
        state.isDark = dark
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let view = VStack(spacing: 0) {
            if !model.focused { TopBar() }
            if compact { MeetingCompactBody() } else { MeetingView() }
            if !model.focused {
                HStack { Spacer(); VersionBadge() }.padding(.horizontal, 12).padding(.bottom, 6)
            }
        }
        .background(Theme.background)
        .environment(state).environment(model)
        .environment(\.colorScheme, dark ? .dark : .light)
        .environment(\.controlActiveState, active)
        let host = NSHostingView(rootView: view)
        host.frame = CGRect(origin: .zero, size: size)
        window.contentView = host
        defer { window.contentView = nil }
        host.layoutSubtreeIfNeeded()
        XCTAssertLessThanOrEqual(host.fittingSize.width, size.width)
        XCTAssertLessThanOrEqual(host.fittingSize.height, size.height)
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        XCTAssertEqual(bitmap.pixelsWide, Int(size.width * window.backingScaleFactor))
        XCTAssertEqual(bitmap.pixelsHigh, Int(size.height * window.backingScaleFactor))
        if model.notice?.isError == true || model.library.update != nil {
            let success = model.library.update?.kind == .success
            let pixels = try RGBAPixels(XCTUnwrap(bitmap.cgImage), alpha: .premultipliedLast)
            var colored = 0
            for y in 0..<pixels.height {
                for x in 0..<pixels.width {
                    let pixel = try pixels.components(x, y)
                    let contrast = success ? Int(pixel.g) - Int(max(pixel.r, pixel.b)) : Int(pixel.r) - Int(max(pixel.g, pixel.b))
                    if contrast > 55 { colored += 1 }
                }
            }
            XCTAssertGreaterThan(colored, 300, "Check the visible text, icon and outline in both appearances.")
        }
        if let path = ProcessInfo.processInfo.environment["MEETING_SNAPSHOT_DIR"] {
            let directory = URL(fileURLWithPath: path, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let name = "Meeting-\(name ?? model.tab.rawValue)-\(model.assistantOn ? "on" : "off")-\(Int(size.width)).png"
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: directory.appendingPathComponent(name))
        }
    }
}
