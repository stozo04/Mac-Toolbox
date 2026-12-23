import XCTest
@testable import Toolbox

final class MeetingDeletionTests: XCTestCase {
    private func example(_ date: String, notes: String) -> MeetingRecord {
        MeetingRecord(title: "Untitled meeting", notes: notes, startedAt: "2026-01-\(date)T12:00:00Z",
                      status: "complete", input: "Call", model: "Sample")
    }

    private func move(into root: URL) -> MeetingArchive.MoveToTrash {
        { url in try FileManager.default.moveItem(at: url, to: root.appendingPathComponent("trashed-" + url.lastPathComponent)) }
    }

    @MainActor func testRowAndDetailDeletionRespectSearchSelectionAndDraft() async throws {
        let files = try meetingFiles()
        let records = [example("03", notes: "visible first"), example("02", notes: "hidden"), example("01", notes: "visible last")]
        let archive = MeetingArchive(files, settings: .init())
        try await archive.importRecords(records)
        let model = MeetingModel(files: files)
        await model.open(registerQuit: false)
        let store = model.library
        store.draft.notes = "Unsaved discussion points"
        await store.flush()
        let first = try XCTUnwrap(records.first)
        let second = try records.element(at: 1)
        let last = try XCTUnwrap(records.last)
        store.selection = second
        store.query = "visible"
        XCTAssertEqual(store.selected(in: store.filteredHistory), first)
        let target = try XCTUnwrap(store.snapshot(for: first))
        store.selection = last // The confirmation still targets the row that was clicked.
        await model.trash(target, move: move(into: files.root))
        XCTAssertEqual(store.selection, last)
        XCTAssertEqual(store.history, [second, last])
        XCTAssertEqual(store.draft.notes, "Unsaved discussion points")
        XCTAssertEqual(store.filteredHistory, [last])
        XCTAssertNil(store.snapshot(for: first))
        let bytes = try Data(contentsOf: files.root.appendingPathComponent("trashed-\(first.id).json"))
        XCTAssertEqual(try JSONDecoder().decode(MeetingRecord.self, from: bytes), first)
        store.query = ""
        await model.trash(try XCTUnwrap(store.snapshot(for: last)), move: move(into: files.root))
        XCTAssertEqual(store.selection, second)
        await model.trash(try XCTUnwrap(store.snapshot(for: second)), move: move(into: files.root))
        XCTAssertNil(store.selection)
        XCTAssertTrue(store.history.isEmpty)
        await store.reload(recover: true)
        XCTAssertTrue(store.history.isEmpty)
        XCTAssertEqual(store.draft.notes, "Unsaved discussion points")
    }

    @MainActor func testOnlyEndedAndFullySavedMeetingCanBeRemovedAndDoesNotReturn() async throws {
        let files = try meetingFiles()
        let model = MeetingModel(files: files)
        await model.open(registerQuit: false)
        let store = model.library
        store.draft.notes = "Typed note"
        store.begin(invite: nil, replay: false)
        store.receive(.init(track: .system, text: "Completed turn.", final: true, offset: 1))
        await store.flush()
        XCTAssertNil(store.snapshot(for: try XCTUnwrap(store.record)))
        store.setPaused(true)
        await store.flush()
        XCTAssertNil(store.snapshot(for: try XCTUnwrap(store.record)))
        await store.finish(failed: false)
        let ended = try XCTUnwrap(store.record)
        let before = try XCTUnwrap(store.snapshot(for: ended))
        store.saveNotes(.init(text: "Generated note", turns: 1, source: nil), for: ended.id)
        await store.flush()
        await model.trash(before, move: move(into: files.root))
        XCTAssertNotNil(store.removalError)
        XCTAssertEqual(store.history.count, 1)
        let updated = try XCTUnwrap(store.record)
        await model.trash(try XCTUnwrap(store.snapshot(for: updated)), move: move(into: files.root))
        XCTAssertNil(store.removalError)
        XCTAssertFalse(model.focused)
        XCTAssertNil(store.record)
        XCTAssertEqual(store.draft.notes, "")
        let bytes = try Data(contentsOf: files.root.appendingPathComponent("trashed-\(updated.id).json"))
        XCTAssertEqual(try JSONDecoder().decode(MeetingRecord.self, from: bytes), updated)
        await store.flush()
        let next = MeetingLibrary(files, performance: MeetingPerformance())
        await next.open()
        XCTAssertTrue(next.history.isEmpty)
        XCTAssertEqual(next.draft.notes, "")
        XCTAssertEqual(next.pending, 0)
    }

    @MainActor func testChangedFileSymlinkPendingRecoveryAndTrashFailurePreserveHistory() async throws {
        let files = try meetingFiles()
        let item = example("03", notes: "Keep this")
        let archive = MeetingArchive(files, settings: .init())
        try await archive.importRecords([item])
        let model = MeetingModel(files: files)
        await model.open(registerQuit: false)
        let store = model.library
        let target = try XCTUnwrap(store.snapshot(for: item))
        let url = files.fallback.appendingPathComponent(item.id + ".json")
        let original = try Data(contentsOf: url)
        await model.trash(target) { _ in throw CocoaError(.fileWriteNoPermission) }
        XCTAssertNotNil(store.removalError)
        XCTAssertEqual(try Data(contentsOf: url), original)
        let pending = files.recovery.appendingPathComponent(item.id + ".json")
        try original.write(to: pending)
        let never: MeetingArchive.MoveToTrash = { _ in XCTFail("Must reject before sending a file to Trash") }
        await model.trash(target, move: never)
        try FileManager.default.removeItem(at: pending)
        let changed = original + Data(" ".utf8)
        try changed.write(to: url)
        await model.trash(target, move: never)
        XCTAssertEqual(try Data(contentsOf: url), changed)
        let external = files.root.appendingPathComponent("other.json")
        try original.write(to: external)
        try FileManager.default.removeItem(at: url)
        try FileManager.default.createSymbolicLink(at: url, withDestinationURL: external)
        await model.trash(target, move: never)
        XCTAssertEqual(try Data(contentsOf: external), original)
        XCTAssertEqual(store.history, [item])
        XCTAssertFalse(store.busy)
    }

    @MainActor func testStaleConfirmationCannotDeleteAnIdenticalCopyInAnotherFolder() async throws {
        let files = try meetingFiles()
        let archive = MeetingArchive(files, settings: .init())
        let item = example("04", notes: "Check both copies")
        try await archive.importRecords([item])
        let model = MeetingModel(files: files)
        await model.open(registerQuit: false)
        let target = try XCTUnwrap(model.library.snapshot(for: item))
        let new = files.root.appendingPathComponent("other", isDirectory: true)
        try MeetingFiles.create(new)
        await model.library.changeFolder(new)
        await model.trash(target) { _ in XCTFail("Old folder confirmation reused") }
        XCTAssertEqual(model.library.history, [item])
        XCTAssertNotNil(model.library.removalError)
        XCTAssertEqual(try Data(contentsOf: new.appendingPathComponent(item.id + ".json")),
                       try Data(contentsOf: files.fallback.appendingPathComponent(item.id + ".json")))
    }
}
