import XCTest
@testable import Toolbox

@MainActor
final class VaultMatchCacheTests: XCTestCase {
    private var root: URL!
    private let reads = Locked(0)

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("vault-duplicate-finder-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try write("MOVIE-BYTES", to: "a.mp4")
        try write("MOVIE-BYTES", to: "b.mp4")
        try write("OTHER-BYTES", to: "c.mp4")
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: root) }

    private func write(_ text: String, to name: String) throws {
        try Data(text.utf8).write(to: root.appendingPathComponent(name))
    }

    private func countingFinder() -> VaultMatchCache {
        VaultMatchCache { [reads] item in
            reads.update { $0 += 1 }
            return try VaultMover.sha256(item.url)
        }
    }

    private func names(_ groups: [VaultDuplicates.Group]?) -> [[String]]? {
        groups?.map { $0.copies.map(\.name).sorted() }
    }

    func testIdenticalFilesAreFoundAndASecondPassReadsNoFileAgain() async throws {
        let finder = countingFinder()
        let items = VaultLibrary.items(in: root)

        let first = await finder.groups(in: items, lengths: [:])

        XCTAssertEqual(names(first), [["a.mp4", "b.mp4"]])
        XCTAssertEqual(reads.value, 3)

        let second = await finder.groups(in: items, lengths: [:])

        XCTAssertEqual(names(second), [["a.mp4", "b.mp4"]])
        XCTAssertEqual(reads.value, 3, "files already read were read again")
    }

    func testARenamedFileIsNotReadAgain() async throws {
        let finder = countingFinder()
        let items = VaultLibrary.items(in: root)
        _ = await finder.groups(in: items, lengths: [:])
        let old = try XCTUnwrap(items.first { $0.name == "b.mp4" })
        let target = root.appendingPathComponent("renamed.mp4")
        try FileManager.default.moveItem(at: old.url, to: target)
        let renamed = VaultItem(url: target, kind: old.kind, added: old.added, bytes: old.bytes)

        finder.carry(from: old, to: renamed)
        let groups = await finder.groups(in: items.map { $0 == old ? renamed : $0 }, lengths: [:])

        XCTAssertEqual(names(groups), [["a.mp4", "renamed.mp4"]])
        XCTAssertEqual(reads.value, 3, "the renamed file was read again")
    }

    func testForgettingMeansEveryFileIsReadAfresh() async throws {
        let finder = countingFinder()
        let items = VaultLibrary.items(in: root)
        _ = await finder.groups(in: items, lengths: [:])

        finder.forget()
        let groups = await finder.groups(in: items, lengths: [:])

        XCTAssertEqual(names(groups), [["a.mp4", "b.mp4"]])
        XCTAssertEqual(reads.value, 6, "digests from before the vault locked were still used")
    }

    func testACancelledPassGivesNoAnswer() async throws {
        let finder = countingFinder()
        let items = VaultLibrary.items(in: root)

        let pass = Task { await finder.groups(in: items, lengths: [:]) }
        pass.cancel()
        let groups = await pass.value

        XCTAssertNil(groups)
    }

    func testAPassThatWasReadingWhenTheVaultLockedGivesNoAnswerAndLeavesNothingRemembered() async throws {
        let reading = Locked(false)
        let mayFinish = DispatchSemaphore(value: 0)
        let finder = VaultMatchCache { [reads] item in
            reads.update { $0 += 1 }
            if !reading.value {
                reading.set(true)
                mayFinish.wait()
            }
            return try VaultMover.sha256(item.url)
        }
        let items = VaultLibrary.items(in: root)
        let pass = Task { await finder.groups(in: items, lengths: [:]) }
        try await waitUntil("the pass is reading a file") { reading.value }

        finder.forget()
        mayFinish.signal()
        let groups = await pass.value

        XCTAssertNil(groups, "duplicates found in a vault that has since locked were shown")
        let readsBefore = reads.value
        _ = await finder.groups(in: items, lengths: [:])
        XCTAssertEqual(reads.value - readsBefore, 3, "digests read across a lock were remembered")
    }

    func testAnAddOnlyReadsTheFilesThatCouldMatchIt() async throws {
        let finder = countingFinder()
        let vault = VaultLibrary.items(in: root)
        let outside = root.appendingPathComponent("outside")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try Data("MOVIE-BYTES".utf8).write(to: outside.appendingPathComponent("new.mp4"))
        try Data("short".utf8).write(to: outside.appendingPathComponent("unique.mp4"))
        let incoming = try [XCTUnwrap(VaultLibrary.item(at: outside.appendingPathComponent("new.mp4"))),
                            XCTUnwrap(VaultLibrary.item(at: outside.appendingPathComponent("unique.mp4")))]

        let groups = await finder.matches(for: incoming, in: vault, lengths: [:])

        XCTAssertEqual(names(groups), [["a.mp4", "b.mp4", "new.mp4"]])
        XCTAssertEqual(reads.value, 4, "a file of a size nothing incoming has was read")
    }

    func testASetKeptWholeIsNeverSuggestedAgainEvenAfterARename() async throws {
        let store = try VaultDistinctPairs(privateFolder: root.appendingPathComponent(".toolbox"))
        defer { store.close() }
        let finder = countingFinder()
        let items = VaultLibrary.items(in: root)
        let found = await finder.groups(in: items, lengths: [:])
        let pair = try XCTUnwrap(found?.first)

        try store.keepTogether(try await finder.digests(of: pair.copies))
        let old = try XCTUnwrap(items.first { $0.name == "b.mp4" })
        let target = root.appendingPathComponent("renamed.mp4")
        try FileManager.default.moveItem(at: old.url, to: target)
        let renamed = try XCTUnwrap(VaultLibrary.item(at: target))

        let after = await countingFinder().groups(in: items.map { $0 == old ? renamed : $0 }, lengths: [:], remembered: store)

        XCTAssertEqual(names(after), [])
        let reopened = try VaultDistinctPairs(privateFolder: root.appendingPathComponent(".toolbox"))
        defer { reopened.close() }
        XCTAssertEqual(reopened.remembered, store.remembered, "the choice was not saved")
    }

    func testOneMoreIdenticalCopyThanWasKeptIsSuggestedAgain() async throws {
        let store = try VaultDistinctPairs(privateFolder: root.appendingPathComponent(".toolbox"))
        defer { store.close() }
        let finder = countingFinder()
        let items = VaultLibrary.items(in: root)
        try store.keepTogether(try await finder.digests(of: items.filter { $0.name != "c.mp4" }))
        let before = await finder.groups(in: items, lengths: [:], remembered: store)
        XCTAssertEqual(names(before), [])

        try write("MOVIE-BYTES", to: "d.mp4")
        let more = VaultLibrary.items(in: root)
        let groups = await finder.groups(in: more, lengths: [:], remembered: store)

        XCTAssertEqual(names(groups), [["a.mp4", "b.mp4", "d.mp4"]], "a third identical copy was hidden by a choice about two")
    }

    func testAFileChangedInPlaceIsReadAgainEvenAtTheSameSize() async throws {
        let finder = countingFinder()
        let items = VaultLibrary.items(in: root)
        _ = await finder.groups(in: items, lengths: [:])
        let b = root.appendingPathComponent("b.mp4")
        try Data("MOVIE-BYTEZ".utf8).write(to: b)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: 60)], ofItemAtPath: b.path)
        let readsBefore = reads.value

        let groups = await finder.groups(in: items, lengths: [:])

        XCTAssertEqual(names(groups), [], "a stale digest still called the changed file a copy")
        XCTAssertGreaterThan(reads.value, readsBefore)
    }

    func testAnAddFindsAVaultCopyThatMatchesOnlyThroughAnotherVaultCopy() async throws {
        let outside = root.appendingPathComponent("outside")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        let id = "7468015357786148128"
        try Data("one".utf8).write(to: root.appendingPathComponent("first [\(id)].mp4"))
        try Data("three".utf8).write(to: root.appendingPathComponent("third [\(id)].mp4"))
        try Data("new-one".utf8).write(to: outside.appendingPathComponent("new [\(id)].mp4"))
        let vault = VaultLibrary.items(in: root).filter { $0.name.contains(id) && !$0.url.path.contains("/outside/") }
        let incoming = try XCTUnwrap(VaultLibrary.item(at: outside.appendingPathComponent("new [\(id)].mp4")))
        let first = try XCTUnwrap(vault.first { $0.name.hasPrefix("first") })
        let third = try XCTUnwrap(vault.first { $0.name.hasPrefix("third") })
        let lengths = [incoming: 10.0, first: 11.5, third: 13.0]

        let groups = await countingFinder().matches(for: [incoming], in: vault, lengths: lengths)

        XCTAssertEqual(names(groups), [["first [\(id)].mp4", "new [\(id)].mp4", "third [\(id)].mp4"]],
                       "the vault copy 3 s from the new one is the same set through the copy between them")
    }

    func testAddingOneImageComparesLinearlyNotQuadratically() async throws {
        let imagesRoot = root.appendingPathComponent("photos")
        let outside = root.appendingPathComponent("outside-photos")
        try FileManager.default.createDirectory(at: imagesRoot, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        for index in 1...20 {
            _ = try VaultTestMedia.uniquePhoto(at: imagesRoot.appendingPathComponent("p\(index).png"))
        }
        let addedURL = try VaultTestMedia.uniquePhoto(at: outside.appendingPathComponent("new.png"))
        let vault = VaultLibrary.items(in: imagesRoot)
        let incoming = try XCTUnwrap(VaultLibrary.item(at: addedURL))
        let comparisons = Locked(0)
        let finder = VaultMatchCache(resembles: { a, b in
            comparisons.update { $0 += 1 }
            return a.resembles(b)
        })
        _ = await finder.groups(in: vault, lengths: [:])
        comparisons.set(0)

        _ = await finder.matches(for: [incoming], in: vault, lengths: [:])

        XCTAssertEqual(comparisons.value, vault.count, "adding one image compared vault pairs against each other")
    }

    func testLooksArePersistedInDuplicatesStoreAcrossUnlocks() async throws {
        let imagesRoot = root.appendingPathComponent("persisted")
        try FileManager.default.createDirectory(at: imagesRoot, withIntermediateDirectories: true)
        _ = try VaultTestMedia.uniquePhoto(at: imagesRoot.appendingPathComponent("p1.png"))
        _ = try VaultTestMedia.uniquePhoto(at: imagesRoot.appendingPathComponent("p2.png"))
        let items = VaultLibrary.items(in: imagesRoot)
        let store = try VaultDistinctPairs(privateFolder: imagesRoot.appendingPathComponent(".toolbox"))
        _ = await VaultMatchCache().groups(in: items, lengths: [:], remembered: store, vaultRoot: imagesRoot)
        let saved = try store.loadLooks()
        store.close()

        XCTAssertEqual(Set(saved.keys), ["p1.png", "p2.png"])
        let reopened = try VaultDistinctPairs(privateFolder: imagesRoot.appendingPathComponent(".toolbox"))
        defer { reopened.close() }
        XCTAssertEqual(try reopened.loadLooks(), saved)
    }

    func testLoweringKeptCopiesKeepsACountOfOneAndDropsAtZero() throws {
        let store = try VaultDistinctPairs(privateFolder: root.appendingPathComponent(".toolbox"))
        let digest = Data([1, 2, 3, 4])
        let hex = digest.hexString
        try store.keepTogether([digest, digest, digest])
        XCTAssertEqual(store.remembered.copies[hex], 3)

        try store.lowerKeptCopies(by: [hex: 2])
        XCTAssertEqual(store.remembered.copies[hex], 1)
        XCTAssertFalse(store.remembered.hides(digest, digest, count: 2), "a count of one hid a new identical copy")
        store.close()

        let reopened = try VaultDistinctPairs(privateFolder: root.appendingPathComponent(".toolbox"))
        XCTAssertEqual(reopened.remembered.copies[hex], 1)
        try reopened.lowerKeptCopies(by: [hex: 1])
        XCTAssertNil(reopened.remembered.copies[hex], "row should be dropped once no copy remains")
        reopened.close()

        let final = try VaultDistinctPairs(privateFolder: root.appendingPathComponent(".toolbox"))
        defer { final.close() }
        XCTAssertNil(final.remembered.copies[hex])
    }

    func testCopiesPutBackFromTheTrashCountAsKeptAgainAndEmptiedOnesAreForgotten() throws {
        let store = try VaultDistinctPairs(privateFolder: root.appendingPathComponent(".toolbox"))
        defer { store.close() }
        let digest = Data([5, 6, 7, 8])
        let hex = digest.hexString
        try store.keepTogether([digest, digest])
        try store.lowerKeptCopies(by: [hex: 2])
        try store.noteTrashed(["a.png": hex, "b.png": hex])
        XCTAssertNil(store.remembered.copies[hex])

        try store.settleTrashed(names: ["a.png", "b.png"], putBack: true)
        XCTAssertEqual(store.remembered.copies[hex], 2)

        try store.lowerKeptCopies(by: [hex: 1])
        try store.noteTrashed(["a.png": hex])
        try store.settleTrashed(names: ["a.png"], putBack: false)
        try store.settleTrashed(names: ["a.png"], putBack: true)
        XCTAssertEqual(store.remembered.copies[hex], 1, "an emptied copy was counted again")
    }

    func testRenamingOntoTheNameOfAGoneFileReplacesItsStaleLook() async throws {
        let imagesRoot = root.appendingPathComponent("renamed-looks")
        try FileManager.default.createDirectory(at: imagesRoot, withIntermediateDirectories: true)
        _ = try VaultTestMedia.uniquePhoto(at: imagesRoot.appendingPathComponent("p1.png"))
        _ = try VaultTestMedia.uniquePhoto(at: imagesRoot.appendingPathComponent("p2.png"))
        let store = try VaultDistinctPairs(privateFolder: imagesRoot.appendingPathComponent(".toolbox"))
        defer { store.close() }
        _ = await VaultMatchCache().groups(in: VaultLibrary.items(in: imagesRoot), lengths: [:], remembered: store, vaultRoot: imagesRoot)
        let saved = try store.loadLooks()
        let moved = try XCTUnwrap(saved["p1.png"])

        try store.moveCachedLook(from: "p1.png", to: "p2.png")

        let after = try store.loadLooks()
        XCTAssertEqual(Set(after.keys), ["p2.png"])
        XCTAssertEqual(after["p2.png"], moved, "the renamed file kept the gone file's look")
    }

    func testKeptCopySizePersistsAcrossReopenAndPutBack() throws {
        let store = try VaultDistinctPairs(privateFolder: root.appendingPathComponent(".toolbox"))
        let digest = Data([9, 8, 7, 6])
        let hex = digest.hexString
        try store.keepTogether([digest, digest], sizes: [1234, 1234])
        XCTAssertTrue(store.remembered.couldMatchKeptCopy(bytes: 1234))
        XCTAssertFalse(store.remembered.couldMatchKeptCopy(bytes: 9999))
        store.close()

        let reopened = try VaultDistinctPairs(privateFolder: root.appendingPathComponent(".toolbox"))
        XCTAssertTrue(reopened.remembered.couldMatchKeptCopy(bytes: 1234))
        XCTAssertFalse(reopened.remembered.couldMatchKeptCopy(bytes: 9999))
        try reopened.lowerKeptCopies(by: [hex: 2])
        try reopened.noteTrashed(["a.png": hex, "b.png": hex], sizesByName: ["a.png": 1234, "b.png": 1234])
        try reopened.settleTrashed(names: ["a.png", "b.png"], putBack: true)
        XCTAssertTrue(reopened.remembered.couldMatchKeptCopy(bytes: 1234))
        XCTAssertFalse(reopened.remembered.couldMatchKeptCopy(bytes: 9999))
        reopened.close()
    }
}
