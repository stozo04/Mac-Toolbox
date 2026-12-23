import XCTest
@testable import Toolbox

final class MeetingBriefTests: XCTestCase {
    private let interview = MeetingContext(.interview, "Acorn")
    private let work = MeetingContext(.work, "Acorn")
    private let other = MeetingContext(.work, "Birch")

    private func folder(in root: URL, named name: String) throws -> URL {
        let folder = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        return folder
    }

    @discardableResult private func write(_ text: String, to folder: URL, as name: String) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    @MainActor func testExpandedRowsCannotAffectTheNextGroupOrReopenedReview() throws {
        let review = MeetingSourceReview(try meetingFiles(), performance: MeetingPerformance())
        let practice = (1...44).map { MeetingReference(title: "Story \($0)", question: "Question \($0)?", text: "Answer \($0)", source: "Practice") }
        review.open(.interview, facts: [], practice: practice, history: [])
        let visibleRows = review.items
        let first = try XCTUnwrap(visibleRows.first)
        XCTAssertEqual(visibleRows.count, 44)
        review.open(work, facts: [], practice: [], history: [])
        for row in visibleRows { review.select(row, false) }
        XCTAssertTrue(review.excluded.isEmpty)
        XCTAssertEqual(review.count, 0)
        review.open(.interview, facts: [], practice: practice, history: [])
        let replacement = try XCTUnwrap(review.items.first)
        XCTAssertEqual(first.source, replacement.source)
        XCTAssertNotEqual(first.id, replacement.id)
        review.select(replacement, false)
        review.select(first, true)
        XCTAssertTrue(review.excluded.contains(replacement.id))
        XCTAssertEqual(review.count, 43)
    }

    @MainActor func testReviewLoadsEveryMatchingRoundIncludingFinalSpeechAndCurrentNotesOnly() async throws {
        let files = try meetingFiles()
        let model = MeetingModel(files: files)
        await model.open(registerQuit: false)
        let archive = MeetingArchive(files, settings: .init())
        let groups = [work, work, work, work, other, interview, .general]
        let records = groups.indices.map { index in
            var entry = MeetingRecord(title: "Hidden title", notes: "Decision \(index)",
                startedAt: "2026-01-0\(index + 1)T10:00:00Z", status: "complete",
                segments: [.init(text: "Spoken \(index)", final: true, offset: 1, sequence: 1, track: .system),
                           .init(text: "Draft", final: false, offset: 2, sequence: 2, track: .microphone)],
                input: "Device", model: "Engine")
            let source = MeetingNoteReview(record: entry, destination: nil)?.source
            entry.generatedNotes = .init(text: "Summary \(index)", turns: 1, source: index == 1 ? nil : source)
            return entry
        }
        try await archive.importRecords(records)
        await model.library.reload()
        for (entry, group) in zip(records, groups) {
            model.library.assign(group, to: try XCTUnwrap(model.library.snapshot(for: entry)))
        }
        let practice = ["", "Acorn", "Birch"].map {
            MeetingReference(title: "Example", question: "Why here?", text: "Practice \($0.isEmpty ? "shared" : $0)", source: "Hidden file", company: $0)
        }
        let fact = MeetingFact(topic: "Topic", fact: "Career", origin: "Hidden file", question: "Question")
        for selection in [work, interview, other, .general, .interview] {
            model.review.open(selection, facts: [fact], practice: practice, history: model.library.rounds(in: selection))
            let payload = try model.review.chosen.prefix()
            for (index, group) in groups.enumerated() {
                let included = selection.includes(round: group)
                XCTAssertEqual(payload.contains("Decision \(index)"), included)
                XCTAssertEqual(payload.contains("Spoken \(index)"), included)
                XCTAssertEqual(payload.contains("Summary \(index)"), included && index != 1)
            }
            for phrase in ["Career", "Practice shared"] { XCTAssertEqual(payload.contains(phrase), selection.kind == .interview) }
            XCTAssertEqual(payload.contains("Practice Acorn"), selection == interview)
            for omitted in ["Draft", "Hidden", "Practice Birch", "Device", "Engine"] { XCTAssertFalse(payload.contains(omitted)) }
        }
    }

    @MainActor func testReviewIsFrozenAndFilesAreOneMeetingOnlyWhileFolderIsProjectOnly() async throws {
        let files = try meetingFiles()
        let review = MeetingSourceReview(files, performance: MeetingPerformance())
        review.projects.load()
        let directory = try folder(in: files.root, named: "My Project")
        let document = try write("Original material", to: directory, as: "Planning.md")
        let otherFile = try write("One meeting", to: files.root, as: "Notes.txt")
        review.open(work, facts: [], practice: [], history: [])
        review.add([otherFile])
        try await waitUntil("attached file read") { !review.reading }
        XCTAssertEqual(review.count, 1)
        review.select(try XCTUnwrap(review.items.first), false)
        review.changeFolder(directory)
        try await waitUntil("read selected project") { !review.reading }
        XCTAssertEqual(review.chosen.items.map(\.text), ["Original material"])
        guard let last = review.items.last else { return XCTFail("Folder document missing") }
        review.select(last, false)
        review.add([document])
        try await waitUntil("duplicate file read") { !review.reading }
        XCTAssertEqual(review.count, 0, "A duplicate must not silently reinstate an excluded item")
        review.select(last, true)
        let snapshot = review.chosen
        try write("Revised material", to: directory, as: "Planning.md")
        XCTAssertTrue(try snapshot.prefix().contains("Original material"))
        XCTAssertFalse(try snapshot.prefix().contains("Revised material"))
        XCTAssertFalse(try snapshot.prefix().contains("Planning.md"))
        XCTAssertFalse(try snapshot.prefix().contains("One meeting"))
        XCTAssertFalse(review.projects.set(directory, for: other))
        XCTAssertNil(review.projects.folder(for: interview))
        XCTAssertNil(review.projects.folder(for: other))
        let next = MeetingSourceReview(files, performance: MeetingPerformance())
        next.projects.load()
        next.open(work, facts: [], practice: [], history: [])
        try await waitUntil("previous project folder reopened") { !next.reading }
        XCTAssertEqual(next.chosen.items.map(\.text), ["Revised material"])
        next.add([otherFile], includeExisting: false)
        try await waitUntil("one-off file after turning off sources") { !next.reading }
        XCTAssertEqual(next.chosen.items.map(\.text), ["One meeting"])
        next.changeFolder(nil)
        XCTAssertEqual(next.chosen.items.map(\.text), ["One meeting"])
        XCTAssertNil(next.projects.folder(for: work))
        XCTAssertEqual(try String(contentsOf: document, encoding: .utf8), "Revised material")
        XCTAssertEqual(try String(contentsOf: otherFile, encoding: .utf8), "One meeting")
    }

    @MainActor func testRescanningProjectNeverSilentlyIncludesAnExcludedFile() async throws {
        let files = try meetingFiles()
        let review = MeetingSourceReview(files, performance: MeetingPerformance())
        review.projects.load()
        let directory = try folder(in: files.root, named: "Project")
        try write("Team", to: directory, as: "Team.txt")
        try write("Private", to: directory, as: "Private.txt")
        review.open(work, facts: [], practice: [], history: [])
        review.changeFolder(directory)
        try await waitUntil("read project files") { !review.reading }
        review.select(try XCTUnwrap(review.items.first { $0.source.label == "Private.txt" }), false)
        try write("Revised", to: directory, as: "Private.txt")
        try write("Additional", to: directory, as: "Added.md")
        review.changeFolder(directory)
        try await waitUntil("refreshed file selection") { !review.reading }
        XCTAssertEqual(review.items.count, 3)
        XCTAssertEqual(Set(review.chosen.items.map(\.text)), ["Team", "Additional"])
        review.changeFolder(nil)
        review.changeFolder(directory)
        try await waitUntil("relinked folder") { !review.reading }
        XCTAssertEqual(review.count, 2)
        review.select(try XCTUnwrap(review.items.first { $0.source.label == "Private.txt" }), true)
        XCTAssertEqual(review.count, 3)
    }

    @MainActor func testSwitchingGroupsDuringReadDiscardsFilesAndReplacedFolderCannotSubstituteItsContent() async throws {
        let files = try meetingFiles()
        let review = MeetingSourceReview(files, performance: MeetingPerformance())
        review.projects.load()
        let directory = try folder(in: files.root, named: "Work")
        let original = try write("Original", to: directory, as: "Meeting.md")
        review.open(work, facts: [], practice: [], history: [])
        review.changeFolder(directory)
        XCTAssertTrue(review.reading)
        review.open(interview, facts: [], practice: [], history: [])
        review.add([original])
        review.open(other, facts: [], practice: [], history: [])
        XCTAssertFalse(review.reading)
        XCTAssertEqual(review.count, 0)
        try FileManager.default.moveItem(at: directory, to: files.root.appendingPathComponent("Old"))
        let replacement = try folder(in: files.root, named: "Work")
        try write("Wrong project", to: replacement, as: "Meeting.md")
        review.open(work, facts: [], practice: [], history: [])
        try await waitUntil("folder identity checked") { !review.reading }
        XCTAssertNotNil(review.warning)
        XCTAssertTrue(review.items.isEmpty)
    }

    func testFolderScanSkipsLinksHiddenFilesCredentialsSubfoldersAndInvalidDocuments() throws {
        let files = try meetingFiles()
        let directory = try folder(in: files.root, named: "Only here")
        let otherFile = try write("Different project", to: files.root, as: "Elsewhere.md")
        try FileManager.default.createSymbolicLink(at: directory.appendingPathComponent("Link.md"), withDestinationURL: otherFile)
        try FileManager.default.linkItem(at: otherFile, to: directory.appendingPathComponent("Hard link.md"))
        try write("Hidden", to: directory, as: ".Hidden.md")
        try write("Nested", to: folder(in: directory, named: "Subfolder"), as: "Private.md")
        try write("Not supported", to: directory, as: "Notes.html")
        try write("Test material", to: directory, as: "Credentials.md")
        try write("password=synthetic", to: directory, as: "Risky.txt")
        try write(String(repeating: "a", count: 500_001), to: directory, as: "Large.md")
        try write("binary\u{0}data", to: directory, as: "Binary.md")
        try write("Actual text", to: directory, as: "Project.MD")
        let id = try MeetingFolderScan.identity(directory)
        let scan = try MeetingFolderScan.read(at: directory, device: id.device, inode: id.inode)
        XCTAssertEqual(scan.items.map(\.text), ["Actual text"])
        XCTAssertEqual(scan.restricted, 2)
        XCTAssertGreaterThanOrEqual(scan.unreadable, 2)
        XCTAssertGreaterThanOrEqual(scan.skipped, 2)
    }

    @MainActor func testSizeLimitChecksEscapedUTF8AndNeverSilentlyTruncates() throws {
        let files = try meetingFiles()
        let review = MeetingSourceReview(files, performance: MeetingPerformance())
        let text = String(repeating: "é\n", count: 110_000)
        let long = MeetingReference(title: "Large", question: "What?", text: text, source: "Stored")
        review.open(.interview, facts: [], practice: [long], history: [])
        XCTAssertTrue(review.tooLarge)
        XCTAssertThrowsError(try review.chosen.prefix())
        review.select(try XCTUnwrap(review.items.first), false)
        XCTAssertFalse(review.tooLarge)
        XCTAssertTrue(review.chosen.items.isEmpty)
        let empty = MeetingBrief(group: work, items: [])
        XCTAssertFalse(try empty.prefix().contains(work.name))
    }
}
