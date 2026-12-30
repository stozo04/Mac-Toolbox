import Foundation
import Observation
import XCTest
@testable import Toolbox

extension XCTestCase {
    func meetingFiles() throws -> MeetingFiles {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("meeting-test-\(UUID())", isDirectory: true)
        try MeetingFiles.create(root)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return MeetingFiles(root: root)
    }
}

final class MeetingStorageTests: XCTestCase {
    @MainActor func testChangingTheMeetingFolderKeepsNewerSettings() async throws {
        let files = try meetingFiles()
        let library = MeetingLibrary(files, performance: MeetingPerformance())
        await library.open()
        let next = files.root.appendingPathComponent("next", isDirectory: true)
        try MeetingFiles.create(next)
        library.settings.fastOptIn = .init(accountID: "alpha", models: ["demo"])
        withObservationTracking {
            _ = library.busy
        } onChange: {
            Task { @MainActor in
                XCTAssertTrue(library.busy)
                library.settings.fastOptIn = nil
                library.settings.requireName = true
            }
        }
        await library.changeFolder(next)
        XCTAssertTrue(library.settings.requireName == true)
        XCTAssertNil(library.settings.fastOptIn)
        let saved = try files.read("settings.json", fallback: MeetingSettings())
        XCTAssertEqual(saved.folder, next.path)
        XCTAssertEqual(saved, library.settings)
    }

    @MainActor func testTitleSurvivesLivePauseFinishAndRenameWithSpeakerTranscriptNotesAndMembership() async throws {
        let files = try meetingFiles()
        let model = MeetingModel(files: files)
        await model.open(registerQuit: false)
        let store = model.library
        let group = MeetingContext(.interview, "Acorn")
        store.update = MeetingUpdate(.success, "Earlier import")
        store.draft.notes = "A note."
        store.begin(invite: nil, replay: false, context: group)
        XCTAssertNil(store.update)
        store.draft.edited = true
        store.draft.title = "Round one"
        let turn = try XCTUnwrap(store.receive(.init(track: .system, text: "Where are we?", final: true, offset: 1, speaker: 1)))
        store.name(turn, as: "Interviewer")
        await store.flush()
        XCTAssertEqual(store.record?.title, "Round one")
        store.setPaused(true)
        store.draft.title = "Round two"
        await store.flush()
        XCTAssertEqual(store.record?.title, "Round two")
        XCTAssertNil(store.snapshot(for: try XCTUnwrap(store.record)))
        await store.finish(failed: false)
        let id = try XCTUnwrap(store.record?.id)
        store.saveNotes(.init(text: "A summary.", turns: 1, source: nil), for: id)
        await store.flush()
        var item = try XCTUnwrap(store.record)
        store.selection = item
        store.query = "Round two"
        let target = try XCTUnwrap(store.snapshot(for: item))
        XCTAssertNil(target.newTitle("  \n "))
        XCTAssertNil(target.newTitle("Round two "))
        XCTAssertNil(target.newTitle(String(repeating: "x", count: 241)))
        try await store.rename(target, to: "  Interview / Friday  ")
        item.title = "Interview / Friday"
        XCTAssertEqual(store.record, item)
        XCTAssertEqual(store.title, item.title)
        XCTAssertEqual(store.query, "")
        XCTAssertEqual(store.selection, item)
        XCTAssertEqual(store.history, [item])
        XCTAssertEqual(store.context(for: item), group)
        XCTAssertNotEqual(store.snapshot(for: item)?.version, target.version)
        do {
            try await store.rename(target, to: "Stale")
            XCTFail("An old editor must not overwrite a new title.")
        } catch { XCTAssertTrue(error is MeetingFailure) }
        store.saveNotes(.init(text: "Updated.", turns: 1, source: nil), for: id)
        await store.flush()
        XCTAssertFalse(store.recovering)
        item = try XCTUnwrap(store.record)
        XCTAssertEqual(item.title, "Interview / Friday")
        XCTAssertEqual(item.name(for: turn), "Interviewer")
        model.newMeeting()
        await store.flush()
        XCTAssertEqual(store.draft, MeetingDraft())
        let next = MeetingModel(files: files)
        await next.open(registerQuit: false)
        XCTAssertEqual(next.library.history, [item])
        XCTAssertEqual(next.library.rounds(in: group), [item])
        XCTAssertEqual(next.library.draft, MeetingDraft())
    }

    @MainActor func testHistoryRenameKeepsLegacyFieldsOtherRecordsAndAnUnrelatedDraft() async throws {
        let files = try meetingFiles()
        try MeetingFiles.create(files.fallback)
        var item = MeetingRecord(title: "Untitled meeting", notes: "Saved notes", status: "complete", input: "Call", model: "Fixture")
        let other = MeetingRecord(title: item.title, notes: item.notes, status: "complete", input: item.input, model: item.model)
        let archive = MeetingArchive(files, settings: .init())
        try await archive.importRecords([other])
        let url = files.fallback.appendingPathComponent(item.id + ".json")
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(item)) as? [String: Any])
        legacy["otherMetadata"] = ["keep": "verbatim"]
        try MeetingFiles.write(JSONSerialization.data(withJSONObject: legacy), to: url)
        let model = MeetingModel(files: files)
        await model.open(registerQuit: false)
        let store = model.library
        store.draft = MeetingDraft(title: "Tomorrow", notes: "Ready", edited: true)
        await store.flush()
        let draft = store.draft
        let group = MeetingContext(.work, "Product")
        let first = try XCTUnwrap(store.snapshot(for: item))
        XCTAssertTrue(store.assign(group, to: first))
        store.selection = item
        try await store.rename(first, to: "Friday check-in")
        item.title = "Friday check-in"
        XCTAssertEqual(store.selection, item)
        XCTAssertEqual(store.rounds(in: group), [item])
        XCTAssertEqual(store.draft, draft)
        XCTAssertTrue(store.history.contains(other))
        let bytes = try MeetingFiles.data(at: url)
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        XCTAssertEqual(fields["otherMetadata"] as? [String: String], ["keep": "verbatim"])
        XCTAssertEqual(try JSONDecoder().decode(MeetingRecord.self, from: bytes), item)
        let current = try XCTUnwrap(store.snapshot(for: item))
        var changed = item
        changed.notes = "Updated externally"
        let external = try JSONEncoder().encode(changed)
        try MeetingFiles.write(external, to: url)
        do {
            try await store.rename(current, to: "Wrong version")
            XCTFail("A newer file must win.")
        } catch { XCTAssertTrue(error is MeetingFailure) }
        XCTAssertEqual(try MeetingFiles.data(at: url), external)
        await store.reload()
        XCTAssertTrue(store.history.contains(changed))
        XCTAssertTrue(store.rounds(in: group).isEmpty)
        XCTAssertEqual(store.draft, draft)
    }

    @MainActor func testAnUnfinishedFileFromAnotherWriterIsReadOnlyInHistory() async throws {
        let files = try meetingFiles()
        let archive = MeetingArchive(files, settings: .init())
        try await archive.prepare()
        let item = MeetingRecord(title: "In progress", notes: "", status: "paused", input: "Call", model: "Fixture")
        _ = try await archive.save(item)
        let model = MeetingModel(files: files)
        await model.open(registerQuit: false)
        let displayed = try XCTUnwrap(model.library.history.first)
        XCTAssertEqual(displayed.status, "interrupted")
        XCTAssertNil(model.library.snapshot(for: displayed))
    }

    @MainActor func testFolderMessageClearsOnReconnectAndDoesNotReappearOnEveryReload() async throws {
        let files = try meetingFiles()
        let missing = files.root.appendingPathComponent("unavailable", isDirectory: true)
        try files.store(MeetingSettings(folder: missing.path), in: "settings.json")
        let library = MeetingLibrary(files, performance: MeetingPerformance())
        await library.open()
        let first = try XCTUnwrap(library.update)
        XCTAssertEqual(first.kind, .folderUnavailable)
        XCTAssertEqual(first.duration, .seconds(10))
        library.dismiss(first)
        await library.reload()
        XCTAssertNil(library.update)
        XCTAssertTrue(library.historyUnavailable)
        library.showUnavailableFolder()
        try MeetingFiles.create(missing)
        await library.checkForReconnection()
        XCTAssertNil(library.update)
        XCTAssertFalse(library.historyUnavailable)
    }

    @MainActor func testFolderSuccessExpiresAndAnOlderDismissalLeavesTheLatestUpdateAlone() async throws {
        let files = try meetingFiles()
        let library = MeetingLibrary(files, performance: MeetingPerformance())
        await library.open()
        let next = files.root.appendingPathComponent("next", isDirectory: true)
        try MeetingFiles.create(next)
        library.showUnavailableFolder()
        let previous = try XCTUnwrap(library.update)
        await library.changeFolder(next)
        library.dismiss(previous)
        let confirmed = try XCTUnwrap(library.update)
        XCTAssertEqual(confirmed.kind, .success)
        XCTAssertEqual(confirmed.duration, .seconds(4))
        try await waitUntil("success cleared") { library.update == nil }
        XCTAssertNil(MeetingUpdate(.blocked, "Recovery required").duration)
    }

    @MainActor func testMissingDestinationStopsBeforeAudioThenRetryUsesTheSameDraft() async throws {
        let files = try meetingFiles()
        let folder = files.root.appendingPathComponent("selected", isDirectory: true)
        let offline = files.root.appendingPathComponent("disconnected", isDirectory: true)
        try MeetingFiles.create(folder)
        try files.store(MeetingSettings(folder: folder.path), in: "settings.json")
        let feed = MeetingFixture.Feed.makeStream()
        defer { feed.continuation.finish() }
        let model = MeetingModel(files: files) { _, _, _, _, _, output in MeetingFixture(feed, output: output) }
        await model.open(registerQuit: false)
        model.library.draft.notes = "Check the release date."
        await model.library.flush()
        try FileManager.default.moveItem(at: folder, to: offline)
        model.start()
        try await waitUntil("folder check failed before opening audio") { !model.running }
        XCTAssertNil(model.library.record)
        XCTAssertEqual(model.library.update?.kind, .folderUnavailable)
        XCTAssertTrue(try XCTUnwrap(model.library.update).text.contains("meeting folder is unavailable"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        try FileManager.default.moveItem(at: offline, to: folder)
        model.start()
        feed.continuation.yield(.ready(MeetingMetrics.now))
        try await waitUntil("successful retry") { model.phase == .live }
        XCTAssertNil(model.notice)
        XCTAssertEqual(model.library.record?.notes, "Check the release date.")
        model.stop()
        try await waitUntil("only the successful retry was saved") { model.finished && model.library.saved }
        XCTAssertEqual(model.library.history.count, 1)
    }

    @MainActor func testEndedMeetingCanStartFreshAfterRecoveryOrKeepingSeparateCopy() async throws {
        for reconnect in [true, false] {
            let files = try meetingFiles()
            let disk = files.root.appendingPathComponent("external", isDirectory: true)
            let unplugged = files.root.appendingPathComponent("disconnected", isDirectory: true)
            try MeetingFiles.create(disk)
            try files.store(MeetingSettings(folder: disk.path), in: "settings.json")
            let model = MeetingModel(files: files)
            await model.open(registerQuit: false)
            let library = model.library
            library.begin(invite: nil, replay: false)
            await library.flush()
            try FileManager.default.moveItem(at: disk, to: unplugged)
            library.receive(.init(track: .system, text: "The final line.", final: true, offset: 1))
            await library.finish(failed: false)
            XCTAssertTrue(library.recovering)
            XCTAssertFalse(library.saved)
            XCTAssertEqual(library.pending, 1)
            if reconnect {
                try FileManager.default.moveItem(at: unplugged, to: disk)
                await library.retrySave()
                XCTAssertEqual(library.history.first?.segments.last?.text, "The final line.")
            } else {
                await library.keepLocally()
                let kept = try FileManager.default.contentsOfDirectory(atPath: files.kept.path)
                XCTAssertFalse(kept.isEmpty)
                let next = files.root.appendingPathComponent("new", isDirectory: true)
                try MeetingFiles.create(next)
                await library.changeFolder(next, copyExisting: false)
                XCTAssertEqual(library.settings.folder, disk.path, "An open record must not follow a future-only folder change.")
                model.newMeeting()
                await library.flush()
                await library.changeFolder(next, copyExisting: false)
                XCTAssertEqual(library.settings.folder, next.path)
                XCTAssertTrue(library.history.isEmpty)
                XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: unplugged.path).isEmpty)
            }
            XCTAssertTrue(library.saved)
            XCTAssertFalse(library.blocked)
            model.newMeeting()
            XCTAssertNil(library.record)
            await library.flush()
            try await library.preflight()
        }
    }

    func example() -> MeetingRecord {
        MeetingRecord(id: "d34d-89ef", title: "Demo", notes: "Original notes", startedAt: "2026-01-05T12:00:00.147Z",
                      endedAt: "2026-01-05T12:11:00.247Z", status: "complete", segments: [
                        .init(id: "a", text: "One", final: true, offset: 0.15, sequence: 0),
                        .init(id: "b", text: "Two", final: false, offset: 4.3, sequence: 1)
                      ], input: "Microphone", model: "previous")
    }

    func testLegacyFixtureAndPendingEnvelopeAreCopiedWithoutOverwriting() async throws {
        let files = try meetingFiles()
        let legacy = files.root.appendingPathComponent("legacy")
        let originals = legacy.appendingPathComponent("meetings")
        let pending = legacy.appendingPathComponent("pending-transcripts")
        try MeetingFiles.create(originals)
        try MeetingFiles.create(pending)
        let source = originals.appendingPathComponent("d34d-89ef.json")
        let old = example()
        let data = try JSONEncoder().encode(old)
        try data.write(to: source)
        let partial: [String: Any] = [
            "id": "eeee", "title": "Pending", "notes": "partial notes", "startedAt": old.startedAt, "status": "listening",
            "input": "Microphone + system audio", "model": "previous", "error": "",
            "segments": [["id": "turn-1", "text": "Just started", "final": false, "offset": 2.75, "sequence": 1] as [String: Any]]
        ]
        let envelope = try JSONSerialization.data(withJSONObject: ["meeting": partial, "directory": "../../other"] as [String: Any])
        try envelope.write(to: pending.appendingPathComponent("pending.json"))
        try Data("invalid".utf8).write(to: legacy.appendingPathComponent("bad.json"))
        let archive = MeetingArchive(files, settings: .init())
        try await archive.prepare()
        let checked = try await archive.preview(legacy)
        XCTAssertEqual(checked.records.count, 2)
        XCTAssertEqual(checked.unreadable, 1)
        XCTAssertEqual(checked.records.first(where: { $0.id == "eeee" })?.status, "interrupted")
        try await archive.importRecords(checked.records)
        let copy = try await archive.history()
        XCTAssertEqual(copy.records.count, 2)
        XCTAssertEqual(copy.records.first(where: { $0.id == old.id }), old)
        XCTAssertEqual(try Data(contentsOf: source), data)
        let repeatCheck = try await archive.preview(legacy)
        XCTAssertEqual(repeatCheck.records, [])
        XCTAssertEqual(repeatCheck.duplicates, 2)
        var changed = old
        changed.title = "New version"
        try JSONEncoder().encode(changed).write(to: source)
        let third = try await archive.preview(legacy)
        XCTAssertEqual(third.conflicts, 1)
        let unchanged = try await archive.history()
        XCTAssertTrue(unchanged.records.contains(old))
        XCTAssertFalse(FileManager.default.fileExists(atPath: files.root.appendingPathComponent("other").path))
    }

    func testInvalidIdentityTimesAndDuplicateTurnsAreRejected() throws {
        var record = example()
        for id in ["", "../d", "A123", "bad/name", String(repeating: "f", count: 65)] {
            record.id = id
            XCTAssertThrowsError(try record.validated())
        }
        record = example()
        record.segments.append(try XCTUnwrap(record.segments.first))
        XCTAssertThrowsError(try record.validated())
        record = example()
        record.segments.append(.init(text: "bad", final: false, offset: -.infinity, sequence: 0))
        XCTAssertThrowsError(try record.validated())
        record = example()
        record.startedAt = "invalid"
        XCTAssertThrowsError(try record.validated())
    }

    func testRecoveryRequiresTheSameDirectoryEvenBeforeTheFirstSave() async throws {
        let files = try meetingFiles()
        let disk = files.root.appendingPathComponent("external", isDirectory: true)
        let original = files.root.appendingPathComponent("offline", isDirectory: true)
        let fm = FileManager.default
        try MeetingFiles.create(disk)
        let settings = MeetingSettings(folder: disk.path)
        let archive = MeetingArchive(files, settings: settings)
        try await archive.prepare()
        try fm.moveItem(at: disk, to: original)
        try MeetingFiles.create(disk)
        let result = try await archive.save(example())
        XCTAssertNil(result)
        let restarted = MeetingArchive(files, settings: settings)
        let report = try await restarted.history(recover: true)
        XCTAssertEqual(report.conflicts, 1)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: disk.path), [])
        try fm.moveItem(at: disk, to: files.root.appendingPathComponent("other"))
        try fm.moveItem(at: original, to: disk)
        let restored = try await restarted.history(recover: true)
        XCTAssertEqual(restored.pending, 0)
        XCTAssertEqual(restored.records, [example()])
    }

    func testRecoveryDoesNotRecreateAPreviouslySavedFileRemovedOutsideToolbox() async throws {
        let files = try meetingFiles()
        let archive = MeetingArchive(files, settings: .init())
        try await archive.prepare()
        var item = example()
        _ = try await archive.save(item)
        let target = files.fallback.appendingPathComponent(item.id + ".json")
        try FileManager.default.removeItem(at: target)
        item.notes = "Later edits"
        let changed = try await archive.save(item)
        XCTAssertNil(changed)
        let report = try await archive.history()
        XCTAssertEqual(report.conflicts, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
    }

    func testLocalJournalSurvivesDisconnectAndRestoresAfterReopen() async throws {
        let files = try meetingFiles()
        var settings = MeetingSettings()
        let disk = files.root.appendingPathComponent("external", isDirectory: true)
        settings.folder = disk.path
        try MeetingFiles.create(disk)
        let archive = MeetingArchive(files, settings: settings)
        try await archive.prepare()
        var record = example()
        record.status = "listening"
        let original = try await archive.save(record)
        XCTAssertNotNil(original)
        let unplugged = files.root.appendingPathComponent("unplugged")
        try FileManager.default.moveItem(at: disk, to: unplugged)
        record.notes = "Changed after unplugging"
        let pending = try await archive.save(record)
        XCTAssertNil(pending)
        let offline = try await archive.history()
        XCTAssertEqual(offline.pending, 1)
        XCTAssertEqual(offline.conflicts, 0)
        XCTAssertEqual(offline.records.first?.notes, record.notes)
        try FileManager.default.moveItem(at: unplugged, to: disk)
        let reopened = MeetingArchive(files, settings: settings)
        let restored = try await reopened.history(recover: true)
        XCTAssertEqual(restored.pending, 0)
        XCTAssertEqual(restored.records.first?.status, "interrupted")
        XCTAssertEqual(restored.records.first?.notes, record.notes)
        let final = try await reopened.history()
        XCTAssertEqual(final.records, restored.records)
        let permissions = try FileManager.default.attributesOfItem(atPath: disk.appendingPathComponent(record.id + ".json").path)
        XCTAssertEqual(permissions[.posixPermissions] as? Int, 0o600)
    }

    func testExternalModificationPreservedAndFolderChangeBlockedWithPendingRecovery() async throws {
        let files = try meetingFiles()
        let archive = MeetingArchive(files, settings: .init())
        try await archive.prepare()
        var record = example()
        _ = try await archive.save(record)
        let file = files.fallback.appendingPathComponent(record.id + ".json")
        let other = Data("modified elsewhere".utf8)
        try other.write(to: file)
        record.notes = "keep locally"
        let ok = try await archive.save(record)
        XCTAssertNil(ok)
        XCTAssertEqual(try Data(contentsOf: file), other)
        let otherDir = files.root.appendingPathComponent("second")
        try MeetingFiles.create(otherDir)
        do {
            try await archive.change(to: otherDir)
            XCTFail("Did not protect recovery")
        } catch { XCTAssertTrue(error is MeetingFailure) }
        let reopened = try await archive.history(recover: true)
        XCTAssertEqual(reopened.pending, 1)
        XCTAssertEqual(reopened.conflicts, 1)
        XCTAssertEqual(reopened.records.first?.notes, "keep locally")
        XCTAssertEqual(try Data(contentsOf: file), other)
    }

    @MainActor func testKeepLocallyUnblocksRecoveryAndPreservesBothVersionsAndInvalidFiles() async throws {
        let files = try meetingFiles()
        let archive = MeetingArchive(files, settings: .init())
        try await archive.prepare()
        var record = example()
        _ = try await archive.save(record)
        let file = files.fallback.appendingPathComponent(record.id + ".json")
        let external = try JSONEncoder().encode(record)
        var changed = record
        changed.notes = "Edited by another program"
        let other = try JSONEncoder().encode(changed)
        try other.write(to: file)
        record.notes = "Latest local version"
        let ok = try await archive.save(record)
        XCTAssertNil(ok)
        let journal = files.recovery.appendingPathComponent(record.id + ".json")
        let pending = try Data(contentsOf: journal)
        let malformed = files.recovery.appendingPathComponent("bad.json")
        try external.prefix(3).write(to: malformed)
        let model = MeetingModel(files: files)
        await model.open(registerQuit: false)
        XCTAssertEqual(model.library.conflicts, 2)
        XCTAssertFalse(model.ready)
        await model.library.keepLocally()
        XCTAssertEqual(model.library.pending, 0)
        XCTAssertTrue(model.ready)
        let kept = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: files.kept, includingPropertiesForKeys: nil).first)
        XCTAssertEqual(try Data(contentsOf: file), other)
        XCTAssertEqual(try Data(contentsOf: kept.appendingPathComponent(journal.lastPathComponent)), pending)
        XCTAssertEqual(try Data(contentsOf: kept.appendingPathComponent(malformed.lastPathComponent)), external.prefix(3))
        let next = try await archive.history()
        XCTAssertEqual(next.records.first?.notes, changed.notes)
        XCTAssertEqual(next.pending, 0)
    }

    func testSwitchRequiresVerifiedCopiesAndLeavesOriginals() async throws {
        let files = try meetingFiles()
        let archive = MeetingArchive(files, settings: .init())
        try await archive.prepare()
        let record = example()
        _ = try await archive.save(record)
        let directory = files.root.appendingPathComponent("new")
        try MeetingFiles.create(directory)
        try await archive.change(to: directory)
        let name = record.id + ".json"
        XCTAssertEqual(try Data(contentsOf: files.fallback.appendingPathComponent(name)), try Data(contentsOf: directory.appendingPathComponent(name)))
        let contents = try await archive.history()
        XCTAssertEqual(contents.records, [record])
        var edited = record
        edited.notes = "Edited after copying"
        let version = try await archive.save(edited)
        XCTAssertNotNil(version)
        let afterEdit = try await archive.history()
        XCTAssertEqual(afterEdit.records, [edited])
        XCTAssertEqual(afterEdit.pending, 0)
        let bad = files.root.appendingPathComponent("conflict")
        try MeetingFiles.create(bad)
        let sentinel = Data("unrelated".utf8)
        try sentinel.write(to: bad.appendingPathComponent(name))
        do {
            try await archive.change(to: bad)
            XCTFail("Conflicting file should block switch")
        } catch { XCTAssertTrue(error is MeetingFailure) }
        XCTAssertEqual(try Data(contentsOf: bad.appendingPathComponent(name)), sentinel)
    }

    @MainActor func testAutosaveCoalescesDraftAndReconcilesTurnsBeforeClosing() async throws {
        let files = try meetingFiles()
        let library = MeetingLibrary(files, performance: MeetingPerformance())
        await library.open()
        library.draft.edited = true
        library.draft.title = "Demo"
        library.draft.notes = "First"
        library.draft.notes = "Final"
        await library.flush()
        let saved = try files.read("draft.json", fallback: MeetingDraft())
        XCTAssertEqual(saved, library.draft)
        try await library.preflight()
        library.begin(invite: nil, replay: true)
        library.receive(.init(track: .system, text: "wha", final: false, offset: 0))
        library.receive(.init(track: .microphone, text: "hello", final: true, offset: 2))
        library.receive(.init(track: .system, text: "what?", final: true, offset: 0, speaker: 2))
        library.draft.notes = "Updated"
        await library.finish(failed: false)
        XCTAssertTrue(library.saved)
        let reopened = MeetingLibrary(files, performance: MeetingPerformance())
        await reopened.open()
        XCTAssertEqual(reopened.draft, .init())
        let record = try XCTUnwrap(reopened.history.first)
        XCTAssertEqual(record.notes, "Updated")
        XCTAssertEqual(record.segments.map(\.text), ["what?", "hello"])
        XCTAssertEqual(record.segments.first?.speaker, 2)
        XCTAssertEqual(record.status, "complete")
    }

    @MainActor func testNotesSavedDuringTheFolderCommitReachTheNewArchive() async throws {
        let files = try meetingFiles()
        let archive = MeetingArchive(files, settings: .init())
        try await archive.prepare()
        let folder = files.root.appendingPathComponent("New destination", isDirectory: true)
        try MeetingFiles.create(folder)
        var record = MeetingRecord(title: "Interview", notes: "", status: "complete", input: "Call", model: "Fixture")
        let original = try await archive.save(record)
        XCTAssertNotNil(original)
        record.generatedNotes = .init(text: "Schedule a follow-up.", turns: 1, source: nil)
        let withNotes = record
        let write = Locked<Task<MeetingVersion?, Error>?>(nil)
        try await archive.change(to: folder) { identity in
            write.set(Task.detached { try await archive.save(withNotes) })
            // Simulate a slow preferences write during the actor's MainActor hop.
            var preferences = MeetingSettings(folder: folder.path, folderID: identity)
            preferences.preferredLiveEfforts = ["synthetic": String(repeating: "a", count: 500_000)]
            try files.store(preferences, in: "settings.json")
        }
        let save = try XCTUnwrap(write.value)
        let version = try await save.value
        XCTAssertEqual(version?.folder, folder.resolvingSymlinksInPath())
        let history = try await archive.history()
        XCTAssertEqual(history.records.first?.generatedNotes?.text, withNotes.generatedNotes?.text)
        record.notes = "A later edit"
        let next = try await archive.save(record)
        XCTAssertNotNil(next)
        let after = try await archive.history()
        XCTAssertEqual(after.conflicts, 0)
    }

    @MainActor func testSaveDuringFailedFolderCommitUsesOriginalFolder() async throws {
        let files = try meetingFiles()
        let archive = MeetingArchive(files, settings: .init())
        try await archive.prepare()
        let folder = files.root.appendingPathComponent("New destination", isDirectory: true)
        try MeetingFiles.create(folder)
        let record = MeetingRecord(title: "Interview", notes: "Updated notes", status: "complete", input: "Call", model: "Fixture")
        let write = Locked<Task<MeetingVersion?, Error>?>(nil)
        do {
            try await archive.change(to: folder) { _ in
                write.set(Task.detached { try await archive.save(record) })
                throw CocoaError(.fileWriteNoPermission)
            }
            XCTFail("The failed preferences write must prevent the switch")
        } catch let error as CocoaError {
            XCTAssertEqual(error.code, .fileWriteNoPermission)
        }
        let save = try XCTUnwrap(write.value)
        let version = try await save.value
        XCTAssertEqual(version?.folder, files.fallback.resolvingSymlinksInPath())
        let history = try await archive.history()
        XCTAssertEqual(history.records.first?.notes, record.notes)
        XCTAssertEqual(history.conflicts, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent(record.id + ".json").path))
    }
}
