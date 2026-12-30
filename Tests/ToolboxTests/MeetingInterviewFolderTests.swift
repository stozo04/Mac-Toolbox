import XCTest
@testable import Toolbox

@MainActor
final class MeetingInterviewFolderTests: MeetingCoachingTestCase {
    private let first = MeetingContext(.interview, "Acorn")
    private let second = MeetingContext(.interview, "Birch")
    private let project = MeetingContext(.work, "Acorn")

    private func fixture(_ files: MeetingFiles) throws -> URL {
        let folder = files.root.appendingPathComponent("Interview", isDirectory: true)
        try MeetingFiles.create(folder)
        for (name, text) in [
            ("Background.md", "Shared experience"),
            ("Acorn/Background.md", "First job description"),
            ("Acorn/Older/Archive.md", "Earlier role"),
            ("Birch/Requirements.txt", "Second job description"),
            ("Acorn Studio/Description.txt", "Another employer"),
            (".Private/Notes.txt", "Hidden employer")
        ] {
            let file = folder.appendingPathComponent(name)
            try MeetingFiles.create(file.deletingLastPathComponent())
            try text.write(to: file, atomically: true, encoding: .utf8)
        }
        return folder
    }

    func testOneInterviewFolderSupportsSharedAndNamedReviewsAcrossLaunches() async throws {
        let files = try meetingFiles()
        let folder = try fixture(files)
        let picker = MeetingSourceReview(files, performance: MeetingPerformance())
        picker.projects.load()
        picker.open(.interview, facts: [], practice: [], history: [])
        picker.changeFolder(folder)
        try await waitUntil("shared folder") { !picker.reading }
        XCTAssertEqual(picker.chosen.items.map(\.text), ["Shared experience"])
        let review = MeetingSourceReview(files, performance: MeetingPerformance())
        review.projects.load()
        let shared = ["Shared experience"]
        let contexts: [(MeetingContext, [String])] = [
            (first, shared + ["First job description"]), (second, shared + ["Second job description"]),
            (.init(.interview, "ACORN"), shared + ["First job description"]),
            (.interview, shared), (.init(.interview, "Ac"), shared), (.init(.interview, "Acorn/Older"), shared),
            (.init(.interview, "../Birch"), shared), (project, []), (.work, []), (.general, [])
        ]
        for (group, expected) in contexts {
            review.open(group, facts: [], practice: [], history: [])
            try await waitUntil("review \(group.label)") { !review.reading }
            XCTAssertEqual(review.chosen.items.map(\.text), expected, group.label)
            let serialized = try review.chosen.prefix()
            for privateName in ["Background.md", "Requirements.txt", "Archive.md", files.root.path] {
                XCTAssertFalse(serialized.contains(privateName))
            }
        }
    }

    func testNoWorkFolderCanBeSharedWithAnInterviewIncludingThroughASubfolder() async throws {
        let files = try meetingFiles()
        let folder = try fixture(files)
        let child = folder.appendingPathComponent("Acorn", isDirectory: true)
        let links = MeetingProjectFiles(files, performance: MeetingPerformance())
        links.load()
        XCTAssertTrue(links.set(child, for: project))
        XCTAssertFalse(links.set(folder, for: .interview))
        XCTAssertTrue(links.set(nil, for: project))
        XCTAssertTrue(links.set(folder, for: .interview))
        XCTAssertFalse(links.set(folder, for: project))
        XCTAssertFalse(links.set(child, for: project))
        XCTAssertNil(links.folder(for: project))
        XCTAssertFalse(links.set(folder, for: .general))
        XCTAssertEqual(links.folder(for: second)?.path, folder.resolvingSymlinksInPath().path)
    }

    func testChangingCompaniesDoesNotLeakAReadAndSharingFreezesOnlyTheApprovedSnapshot() async throws {
        let files = try meetingFiles()
        let folder = try fixture(files)
        let review = MeetingSourceReview(files, performance: MeetingPerformance())
        review.projects.load()
        review.open(first, facts: [], practice: [], history: [])
        review.changeFolder(folder)
        XCTAssertTrue(review.reading)
        review.open(second, facts: [], practice: [], history: [])
        try await waitUntil("second company") { !review.reading }
        let approved = review.chosen
        XCTAssertEqual(approved.items.map(\.text), ["Shared experience", "Second job description"])
        try "New shared file".write(to: folder.appendingPathComponent("Talk.txt"), atomically: true, encoding: .utf8)
        review.open(first, facts: [], practice: [], history: [])
        try await waitUntil("first company") { !review.reading }
        XCTAssertEqual(review.chosen.items.map(\.text), ["Shared experience", "New shared file", "First job description"])
        XCTAssertFalse(try approved.prefix().contains("New shared file"))
        review.changeFolder(nil)
        XCTAssertTrue(review.items.isEmpty)
        XCTAssertNil(review.projects.folder(for: second))
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.path))
    }

    func testOnlyApprovedSharedAndCompanyDocumentsReachTheLiveRequest() async throws {
        _ = try await meeting { model in
            let folder = try self.fixture(model.library.files)
            XCTAssertTrue(model.review.projects.set(folder, for: .interview))
            model.selectContext(self.first)
        }
        speak("What does this position involve?", at: 1)
        try await waitUntil("live question") { self.requests.sent.count == 1 }
        let prefix = try XCTUnwrap(requests.prefixes.last)
        XCTAssertTrue(prefix.contains("Shared experience"))
        XCTAssertTrue(prefix.contains("First job description"))
        for excluded in ["Second job description", "Another employer", "Hidden employer", "Earlier role", "Background.md", "Birch"] {
            XCTAssertFalse(prefix.contains(excluded))
        }
        XCTAssertTrue(requests.prefixes.allSatisfy { $0 == prefix })
    }

    func testExcludingSharedFileSurvivesCompanyChoiceAndSameNamedFilesStayIndependent() async throws {
        let files = try meetingFiles()
        let folder = try fixture(files)
        let review = MeetingSourceReview(files, performance: MeetingPerformance())
        review.projects.load()
        review.open(.interview, facts: [], practice: [], history: [])
        review.changeFolder(folder)
        try await waitUntil("all interviews") { !review.reading }
        review.select(try XCTUnwrap(review.items.first), false)
        review.open(first, facts: [], practice: [], history: [])
        try await waitUntil("company files") { !review.reading }
        XCTAssertEqual(review.chosen.items.map(\.text), ["First job description"])
        review.select(try XCTUnwrap(review.items.first), false)
        review.changeFolder(folder)
        try await waitUntil("reopened folder") { !review.reading }
        XCTAssertEqual(review.chosen.items.map(\.text), ["First job description"])
        review.add([folder.appendingPathComponent("Background.md")])
        try await waitUntil("duplicate file") { !review.reading }
        XCTAssertEqual(review.chosen.items.map(\.text), ["First job description"])
        review.open(second, facts: [], practice: [], history: [])
        try await waitUntil("other employer") { !review.reading }
        XCTAssertEqual(review.chosen.items.map(\.text), ["Second job description"])
        review.clear()
        review.open(first, facts: [], practice: [], history: [])
        try await waitUntil("independent review") { !review.reading }
        XCTAssertEqual(review.count, 2)
    }

    func testUnrelatedLinksAndMovedWorkFoldersNeverIntroduceCompanyFiles() async throws {
        let files = try meetingFiles()
        let folder = try fixture(files)
        let elsewhere = files.root.appendingPathComponent("Elsewhere", isDirectory: true)
        try MeetingFiles.create(elsewhere)
        try "Work only".write(to: elsewhere.appendingPathComponent("Plan.md"), atomically: true, encoding: .utf8)
        let links = MeetingProjectFiles(files, performance: MeetingPerformance())
        links.load()
        XCTAssertTrue(links.set(elsewhere, for: project))
        XCTAssertTrue(links.set(folder, for: .interview))
        let alias = folder.appendingPathComponent("Cedar")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: elsewhere)
        let linked = try await links.scan(for: MeetingContext(.interview, "Cedar"))
        XCTAssertEqual(linked.items.map(\.text), ["Shared experience"])
        try FileManager.default.moveItem(at: elsewhere, to: folder.appendingPathComponent("Spruce"))
        let moved = try await links.scan(for: MeetingContext(.interview, "Spruce"))
        XCTAssertEqual(moved.items.map(\.text), ["Shared experience"])
    }

    func testCompanyMenuUsesDiscoveredNamesOnlyDuringReviewAndNeverChangesCalendarSuggestions() async throws {
        let files = try meetingFiles()
        let folder = try fixture(files)
        let model = MeetingModel(files: files)
        await model.open(registerQuit: false)
        XCTAssertTrue(model.library.groups.create(MeetingContext(.interview, "ACORN")))
        let known = model.groups
        model.review.open(.interview, facts: [], practice: [], history: [])
        model.review.changeFolder(folder)
        try await waitUntil("folder names") { !model.review.reading }
        XCTAssertEqual(model.reviewGroups.map(\.name), ["ACORN", "Acorn Studio", "Birch"])
        XCTAssertEqual(model.groups, known)
        XCTAssertEqual(MeetingContext.suggestion("Birch interview", groups: model.groups), .interview)
        XCTAssertNil(model.coach.live)
        model.review.open(project, facts: [], practice: [], history: [])
        XCTAssertEqual(model.reviewGroups, known)
        XCTAssertTrue(model.review.items.isEmpty)
    }

    func testSharedAndCompanyFilesHaveDistinctLocalLabelsAndDoNotBypassDocumentChecks() async throws {
        let files = try meetingFiles()
        let folder = try fixture(files)
        let child = folder.appendingPathComponent("Acorn", isDirectory: true)
        try "Skipped".write(to: child.appendingPathComponent("Credentials.txt"), atomically: true, encoding: .utf8)
        let link = child.appendingPathComponent("Other.md")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: folder.appendingPathComponent("Birch/Requirements.txt"))
        let review = MeetingSourceReview(files, performance: MeetingPerformance())
        review.projects.load()
        review.open(first, facts: [], practice: [], history: [])
        review.changeFolder(folder)
        try await waitUntil("checked files") { !review.reading }
        XCTAssertEqual(review.items.map(\.label), ["Shared / Background.md", "Acorn / Background.md"])
        XCTAssertTrue(try XCTUnwrap(review.warning).contains("credentials"))
        XCTAssertEqual(review.chosen.items.map(\.text), ["Shared experience", "First job description"])
        let once = files.root.appendingPathComponent("One meeting.md")
        try "Include once".write(to: once, atomically: true, encoding: .utf8)
        review.add([once], includeExisting: false)
        try await waitUntil("one-off attachment after sources off") { !review.reading }
        XCTAssertEqual(review.chosen.items.map(\.text), ["Include once"])
        review.changeFolder(nil)
        XCTAssertEqual(review.chosen.items.map(\.text), ["Include once"])
        XCTAssertTrue(review.companies.isEmpty)
    }

    func testCaseChangesDoNotReenableExcludedFilesOrSharedResumeEntries() async throws {
        let files = try meetingFiles()
        let folder = try fixture(files)
        let review = MeetingSourceReview(files, performance: MeetingPerformance())
        let fact = MeetingFact(topic: "Career", fact: "Private background", origin: "Test")
        let practice = MeetingReference(title: "Past discussion", text: "Private practice", source: "Notes")
        review.projects.load()
        XCTAssertTrue(review.projects.set(folder, for: .interview))
        review.open(first, facts: [fact], practice: [practice], history: [])
        try await waitUntil("initial selection") { !review.reading }
        for item in review.items where item.source.text != "Shared experience" { review.select(item, false) }
        review.open(.interview, facts: [fact], practice: [practice], history: [])
        try await waitUntil("shared selection") { !review.reading }
        XCTAssertEqual(review.chosen.items.map(\.text), ["Shared experience"])
        review.open(.init(.interview, "ACORN"), facts: [fact], practice: [practice], history: [])
        try await waitUntil("alternate company spelling") { !review.reading }
        XCTAssertEqual(review.chosen.items.map(\.text), ["Shared experience"])
        XCTAssertEqual(review.items.count, 4)
    }

    func testCompanyCalledSharedDoesNotMasqueradeAsAllInterviews() async throws {
        let files = try meetingFiles()
        let folder = try fixture(files)
        let company = folder.appendingPathComponent("Shared", isDirectory: true)
        try MeetingFiles.create(company)
        try "Only for this company".write(to: company.appendingPathComponent("Background.md"), atomically: true, encoding: .utf8)
        let review = MeetingSourceReview(files, performance: MeetingPerformance())
        review.projects.load()
        XCTAssertTrue(review.projects.set(folder, for: .interview))
        review.open(.init(.interview, "Shared"), facts: [], practice: [], history: [])
        try await waitUntil("company-specific selection") { !review.reading }
        XCTAssertEqual(review.items.count, 2)
        XCTAssertEqual(Set(review.items.map(\.label)).count, 2)
        review.open(.interview, facts: [], practice: [], history: [])
        try await waitUntil("no company") { !review.reading }
        XCTAssertEqual(review.chosen.items.map(\.text), ["Shared experience"])
    }

    func testOmitPracticeKeepsSharedAndRoleFilesAndNeverReselectsAnUncheckedExample() async throws {
        let files = try meetingFiles()
        let folder = try fixture(files)
        let review = MeetingSourceReview(files, performance: MeetingPerformance())
        review.projects.load()
        XCTAssertTrue(review.projects.set(folder, for: .interview))
        let practice = (1...44).map { MeetingReference(title: "Topic \($0)", text: "Rehearsal \($0)", source: "Practice") }
        review.open(.interview, facts: [], practice: practice, history: [])
        try await waitUntil("initial practice selection") { !review.reading }
        XCTAssertEqual(review.practiceCount, 44)
        XCTAssertEqual(review.count, 45)
        let individual = try XCTUnwrap(review.items.first { $0.source.kind == .practice })
        review.select(individual, false)
        review.includePractice = false
        review.select(individual, true)
        XCTAssertEqual(review.count, 1)
        review.open(first, facts: [], practice: practice, history: [])
        try await waitUntil("company after omitting practice") { !review.reading }
        XCTAssertEqual(review.count, 2)
        XCTAssertEqual(review.visibleRows.count, 2)
        let selection = review.chosen
        XCTAssertEqual(selection.items.map(\.text), ["Shared experience", "First job description"])
        XCTAssertFalse(try selection.prefix().contains("Rehearsal"))
        XCTAssertEqual(review.size, try selection.prefix().utf8.count)
        review.includePractice = true
        XCTAssertEqual(review.count, 45)
        XCTAssertFalse(review.chosen.items.contains(individual.source))
        review.clear()
        XCTAssertTrue(review.includePractice)
        XCTAssertTrue(review.visibleRows.isEmpty)
    }

    func testAttachingThenLinkingPreservesTheExclusionAcrossCompanies() async throws {
        let files = try meetingFiles()
        let folder = files.root.appendingPathComponent("Interview", isDirectory: true)
        let company = folder.appendingPathComponent("Acorn", isDirectory: true)
        try MeetingFiles.create(company)
        let file = folder.appendingPathComponent("Resume.md")
        try "Private resume".write(to: file, atomically: true, encoding: .utf8)
        try "Description".write(to: company.appendingPathComponent("Job.md"), atomically: true, encoding: .utf8)
        let review = MeetingSourceReview(files, performance: MeetingPerformance())
        review.projects.load()
        review.open(.interview, facts: [], practice: [], history: [])
        review.add([file])
        try await waitUntil("attachment") { !review.reading }
        review.changeFolder(folder)
        try await waitUntil("shared files") { !review.reading }
        XCTAssertEqual(review.items.count, 1)
        review.select(try XCTUnwrap(review.items.first), false)
        XCTAssertEqual(review.count, 0)
        review.open(.init(.interview, "Acorn"), facts: [], practice: [], history: [])
        try await waitUntil("Acorn files") { !review.reading }
        XCTAssertEqual(review.chosen.items.map(\.text), ["Description"])
    }

    func testCompanySwitchDuringFirstFolderScanCannotRestoreAnExcludedAttachment() async throws {
        let files = try meetingFiles()
        let folder = try fixture(files)
        let review = MeetingSourceReview(files, performance: MeetingPerformance())
        review.projects.load()
        review.open(.interview, facts: [], practice: [], history: [])
        review.add([folder.appendingPathComponent("Background.md")])
        try await waitUntil("attachment") { !review.reading }
        review.select(try XCTUnwrap(review.items.first), false)
        review.changeFolder(folder)
        XCTAssertTrue(review.reading)
        review.open(first, facts: [], practice: [], history: [])
        try await waitUntil("company files") { !review.reading }
        XCTAssertEqual(review.chosen.items.map(\.text), ["First job description"])
        XCTAssertFalse(try review.chosen.prefix().contains("Shared experience"))
    }

    func testLinkingAnExcludedAttachmentPreservesItsChoiceUntilAnExplicitOptIn() async throws {
        let files = try meetingFiles()
        let folder = try fixture(files)
        let review = MeetingSourceReview(files, performance: MeetingPerformance())
        review.projects.load()
        review.open(.interview, facts: [], practice: [], history: [])
        review.add([folder.appendingPathComponent("Background.md")])
        try await waitUntil("attachment") { !review.reading }
        let attached = try XCTUnwrap(review.items.first)
        review.select(attached, false)
        review.changeFolder(folder)
        try await waitUntil("linked folder") { !review.reading }
        XCTAssertEqual(review.items.count, 1)
        XCTAssertEqual(review.count, 0)
        review.changeFolder(nil)
        XCTAssertEqual(review.items.first?.id, attached.id)
        XCTAssertEqual(review.count, 0)
        review.changeFolder(folder)
        try await waitUntil("relinked") { !review.reading }
        review.select(attached, true)
        review.select(attached, false)
        review.open(first, facts: [], practice: [], history: [])
        try await waitUntil("company files") { !review.reading }
        XCTAssertEqual(review.chosen.items.map(\.text), ["First job description"])
        review.select(try XCTUnwrap(review.items.first), true)
        review.open(second, facts: [], practice: [], history: [])
        try await waitUntil("second company") { !review.reading }
        XCTAssertEqual(review.chosen.items.map(\.text), ["Shared experience", "Second job description"])
    }

    func testAnExcludedCompanyCopyCannotBeRestoredByAnIdenticalSharedRow() async throws {
        let files = try meetingFiles()
        let folder = try fixture(files)
        let review = MeetingSourceReview(files, performance: MeetingPerformance())
        review.projects.load()
        review.open(first, facts: [], practice: [], history: [])
        review.changeFolder(folder)
        try await waitUntil("linked folder") { !review.reading }
        review.select(try XCTUnwrap(review.items.last), false)
        try "First job description".write(to: folder.appendingPathComponent("Background.md"), atomically: true, encoding: .utf8)
        review.open(first, facts: [], practice: [], history: [])
        try await waitUntil("duplicate copies") { !review.reading }
        XCTAssertEqual(review.items.count, 1)
        XCTAssertTrue(review.chosen.items.isEmpty)
        review.open(second, facts: [], practice: [], history: [])
        try await waitUntil("other company") { !review.reading }
        XCTAssertEqual(review.chosen.items.map(\.text), ["Second job description"])
    }

    func testRecheckingAnUnlinkedAttachmentSurvivesRelinkingItsFolder() async throws {
        try await checkRelink(useCopy: false)
    }

    func testRecheckingAnUnlinkedCopyClearsTheLinkedDocumentExclusion() async throws {
        try await checkRelink(useCopy: true)
    }

    func testAddingTheOriginalWhileItsRecheckedCopyIsSelectedPreservesTheOptIn() async throws {
        try await checkRelink(useCopy: true, addOriginal: true)
    }

    private func checkRelink(useCopy: Bool, addOriginal: Bool = false) async throws {
        let files = try meetingFiles()
        let folder = try fixture(files)
        let original = folder.appendingPathComponent("Background.md")
        let copy = files.root.appendingPathComponent("Background.md")
        if useCopy { try FileManager.default.copyItem(at: original, to: copy) }
        let review = MeetingSourceReview(files, performance: MeetingPerformance())
        review.projects.load()
        review.open(first, facts: [], practice: [], history: [])
        review.add([useCopy ? copy : original])
        try await waitUntil("attachment") { !review.reading }
        let attachment = try XCTUnwrap(review.items.first)
        review.changeFolder(folder)
        try await waitUntil("linked files") { !review.reading }
        XCTAssertEqual(review.items.count, 2)
        review.select(attachment, false)
        review.select(try XCTUnwrap(review.items.last), false)
        review.changeFolder(nil)
        XCTAssertEqual(review.items.map(\.label), ["Background.md"])
        XCTAssertTrue(review.chosen.items.isEmpty)
        review.select(attachment, true)
        XCTAssertEqual(review.chosen.items.map(\.text), ["Shared experience"])
        if addOriginal {
            review.add([original])
            try await waitUntil("add original") { !review.reading }
            XCTAssertEqual(review.chosen.items.map(\.text), ["Shared experience"])
        }
        review.changeFolder(folder)
        try await waitUntil("relinked files") { !review.reading }
        XCTAssertEqual(review.chosen.items.map(\.text), ["Shared experience"])
        review.open(first, facts: [], practice: [], history: [])
        try await waitUntil("reopened company") { !review.reading }
        XCTAssertEqual(review.chosen.items.map(\.text), ["Shared experience"])
    }

    func testRecheckingTheAttachmentDoesNotApproveChangedContentsInTheFolder() async throws {
        let files = try meetingFiles()
        let folder = try fixture(files)
        let original = folder.appendingPathComponent("Background.md")
        let review = MeetingSourceReview(files, performance: MeetingPerformance())
        review.projects.load()
        review.open(.interview, facts: [], practice: [], history: [])
        review.add([original])
        try await waitUntil("original") { !review.reading }
        let attachment = try XCTUnwrap(review.items.first)
        review.changeFolder(folder)
        try await waitUntil("shared file") { !review.reading }
        review.select(attachment, false)
        review.changeFolder(nil)
        try "Changed private background".write(to: original, atomically: true, encoding: .utf8)
        review.select(attachment, true)
        review.changeFolder(folder)
        try await waitUntil("changed file") { !review.reading }
        XCTAssertEqual(review.items.count, 2)
        XCTAssertEqual(review.chosen.items.map(\.text), ["Shared experience"])
        XCTAssertFalse(try review.chosen.prefix().contains("Changed private background"))
    }

    func testRecheckedAttachmentSurvivesACompanyChangeDuringRelink() async throws {
        let files = try meetingFiles()
        let folder = try fixture(files)
        let review = MeetingSourceReview(files, performance: MeetingPerformance())
        review.projects.load()
        review.open(.interview, facts: [], practice: [], history: [])
        review.add([folder.appendingPathComponent("Background.md")])
        try await waitUntil("attachment") { !review.reading }
        let attachment = try XCTUnwrap(review.items.first)
        review.changeFolder(folder)
        try await waitUntil("first link") { !review.reading }
        review.select(attachment, false)
        review.changeFolder(nil)
        review.select(attachment, true)
        review.changeFolder(folder)
        XCTAssertTrue(review.reading)
        review.open(first, facts: [], practice: [], history: [])
        try await waitUntil("company immediately after relinking") { !review.reading }
        XCTAssertEqual(review.chosen.items.map(\.text), ["Shared experience", "First job description"])
    }

    func testRecheckingAnAttachmentCannotApproveAChangedCompanyFileAsShared() async throws {
        let files = try meetingFiles()
        let folder = try fixture(files)
        let company = folder.appendingPathComponent("Acorn", isDirectory: true)
        let file = company.appendingPathComponent("Background.md")
        let review = MeetingSourceReview(files, performance: MeetingPerformance())
        review.projects.load()
        review.open(first, facts: [], practice: [], history: [])
        review.add([file])
        try await waitUntil("attached job") { !review.reading }
        let attachment = try XCTUnwrap(review.items.first)
        review.changeFolder(folder)
        try await waitUntil("company file") { !review.reading }
        review.select(attachment, false)
        review.changeFolder(nil)
        try "Private revision".write(to: file, atomically: true, encoding: .utf8)
        review.select(attachment, true)
        review.changeFolder(company)
        try await waitUntil("shared folder") { !review.reading }
        XCTAssertEqual(review.items.count, 2)
        XCTAssertEqual(review.chosen.items.map(\.text), ["First job description"])
        XCTAssertFalse(try review.chosen.prefix().contains("Private revision"))
    }

    func testANewerExclusionCancelsARecheckBeforeTheFolderReturns() async throws {
        let files = try meetingFiles()
        let folder = try fixture(files)
        let file = folder.appendingPathComponent("Background.md")
        let review = MeetingSourceReview(files, performance: MeetingPerformance())
        review.projects.load()
        review.open(.interview, facts: [], practice: [], history: [])
        review.add([file])
        try await waitUntil("attachment") { !review.reading }
        let attachment = try XCTUnwrap(review.items.first)
        review.changeFolder(folder)
        try await waitUntil("linked") { !review.reading }
        review.select(attachment, false)
        review.changeFolder(nil)
        review.select(attachment, true)
        review.open(first, facts: [], practice: [], history: [])
        review.add([file])
        try await waitUntil("new attachment") { !review.reading }
        review.select(try XCTUnwrap(review.items.first), false)
        review.changeFolder(folder)
        review.open(second, facts: [], practice: [], history: [])
        try await waitUntil("another company") { !review.reading }
        XCTAssertEqual(review.chosen.items.map(\.text), ["Second job description"])
    }
}
