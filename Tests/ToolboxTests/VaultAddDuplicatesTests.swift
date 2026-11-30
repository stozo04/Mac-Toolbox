import XCTest
@testable import Toolbox

/// An add that meets copies already in the vault, on a real encrypted vault in a temporary folder.
@MainActor
final class VaultAddDuplicatesTests: XCTestCase {
    private var dir: URL!
    private var source: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("vault-add-duplicates-\(UUID())")
        source = dir.appendingPathComponent("source")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    func testKeepingTheVaultCopyLeavesTheNewFileExactlyWhereItWas() async throws {
        let model = try await openVault()
        try await addAndSettle(model, [VaultTestMedia.uniquePhoto(at: source.appendingPathComponent("a.png"))])
        let twin = try copy(of: "a.png", from: model.root, as: "twin.png")
        let before = try fingerprint(twin)

        let review = try await addAndShowReview(model, [twin])
        review.toggle(try XCTUnwrap(review.group?.copies.first { !$0.isIncoming }).id)
        review.confirm()
        try await waitUntilDone(model)

        XCTAssertEqual(try fingerprint(twin), before, "the new file was touched")
        XCTAssertEqual(model.items.map(\.name), ["a.png"])
        XCTAssertTrue(model.trash.isEmpty)
        XCTAssertEqual(model.notice, "0 added, 0 replaced with a better copy, 1 kept as they were, 0 kept both")
    }

    func testKeepingAllAddsTheFileAndTheSetIsNeverSuggestedAgain() async throws {
        let model = try await openVault()
        try await addAndSettle(model, [VaultTestMedia.uniquePhoto(at: source.appendingPathComponent("a.png"))])
        let twin = try copy(of: "a.png", from: model.root, in: "again")

        let review = try await addAndShowReview(model, [twin])
        review.keepAll()
        review.confirm()
        try await waitUntilDone(model)

        XCTAssertEqual(Set(model.items.map(\.name)), ["a.png", "a 2.png"])
        XCTAssertEqual(model.notice, "0 added, 0 replaced with a better copy, 0 kept as they were, 1 kept both")
        model.mode = .duplicates
        try await waitUntil(timeout: .seconds(30), "duplicates have been looked for") { model.duplicateGroups != nil }
        XCTAssertEqual(model.duplicateGroups, [], "a set kept whole was suggested again")
    }

    func testANewFileWithNoMatchGoesInWithoutAsking() async throws {
        let model = try await openVault()
        try await addAndSettle(model, [VaultTestMedia.uniquePhoto(at: source.appendingPathComponent("a.png"))])
        let other = try VaultTestMedia.uniquePhoto(at: source.appendingPathComponent("b.png"))

        model.add([other])
        try await waitUntilDone(model)

        XCTAssertNil(model.comparison)
        XCTAssertEqual(Set(model.items.map(\.name)), ["a.png", "b.png"])
        XCTAssertNil(model.notice, "a plain add has no duplicates summary")
    }

    func testKeepingOnlyTheNewFileReplacesEveryVaultCopyWithIt() async throws {
        let model = try await openVault()
        let original = try VaultTestMedia.uniquePhoto(at: source.appendingPathComponent("a.png"))
        try FileManager.default.copyItem(at: original, to: model.root.appendingPathComponent("a.png"))
        try FileManager.default.copyItem(at: original, to: model.root.appendingPathComponent("a copy.png"))
        model.reload()
        let third = try copy(of: "a.png", from: source, in: "new")

        let review = try await addAndShowReview(model, [third])
        XCTAssertEqual(review.group?.copies.count, 3, "every copy in the vault is shown")
        review.toggle(try XCTUnwrap(review.group?.copies.first(where: \.isIncoming)).id)
        review.confirm()
        try await waitUntilDone(model)

        XCTAssertFalse(FileManager.default.fileExists(atPath: third.path))
        XCTAssertEqual(model.items.count, 1)
        XCTAssertEqual(model.trash.count, 2)
        XCTAssertEqual(model.notice, "0 added, 1 replaced with a better copy, 0 kept as they were, 0 kept both")
    }

    func testFilesInOneAddThatMatchEachOtherAreComparedTogether() async throws {
        let model = try await openVault()
        let first = try VaultTestMedia.uniquePhoto(at: source.appendingPathComponent("a.png"))
        let second = try copy(of: "a.png", from: source, as: "b.png")

        let review = try await addAndShowReview(model, [first, second])
        XCTAssertEqual(review.group?.copies.map(\.isIncoming), [true, true])
        review.toggle(try XCTUnwrap(review.group?.copies.first).id)
        review.confirm()
        try await waitUntilDone(model)

        XCTAssertEqual(model.items.count, 1)
        XCTAssertEqual(model.notice, "1 added, 0 replaced with a better copy, 1 kept as they were, 0 kept both")
    }

    func testIdenticalFilesTheVaultCannotOpenAreRefusedWithoutBeingCompared() async throws {
        let model = try await openVault()
        let first = try VaultTestMedia.sound(at: source.appendingPathComponent("a.mp4"))
        let second = try copy(of: "a.mp4", from: source, as: "b.mp4")

        try await addAndSettle(model, [first, second])

        XCTAssertNil(model.notice, "files that cannot go in were offered as copies of each other")
        XCTAssertEqual(model.moveFailures.map(\.name), ["a.mp4", "b.mp4"])
        XCTAssertEqual(Set(model.moveFailures.map(\.reason)), [VaultMoveError.holdsOnlySound(named: "mp4").localizedDescription])
        XCTAssertTrue(model.items.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.path) && FileManager.default.fileExists(atPath: second.path))
    }

    func testCancellingLeavesEveryFileNotReachedWhereItWasWithoutCallingItAFailure() async throws {
        let model = try await openVault()
        try await addAndSettle(model, [VaultTestMedia.uniquePhoto(at: source.appendingPathComponent("a.png"))])
        let twin = try copy(of: "a.png", from: model.root, as: "twin.png")
        let fresh = try VaultTestMedia.uniquePhoto(at: source.appendingPathComponent("fresh.png"))

        let review = try await addAndShowReview(model, [twin, fresh])
        review.cancel()
        try await waitUntilDone(model)

        XCTAssertTrue(FileManager.default.fileExists(atPath: twin.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: fresh.path), "the file with no match went in first")
        XCTAssertTrue(model.moveFailures.isEmpty)
    }

    func testAVaultCopyThatChangedBeforeTheChoiceIsLeftAlone() async throws {
        let model = try await openVault()
        try await addAndSettle(model, [VaultTestMedia.uniquePhoto(at: source.appendingPathComponent("a.png"))])
        let twin = try copy(of: "a.png", from: model.root, as: "twin.png")

        let review = try await addAndShowReview(model, [twin])
        try Data("changed".utf8).write(to: model.root.appendingPathComponent("a.png"))
        review.toggle(try XCTUnwrap(review.group?.copies.first(where: \.isIncoming)).id)
        review.confirm()
        try await waitUntilDone(model)

        XCTAssertTrue(FileManager.default.fileExists(atPath: twin.path))
        XCTAssertTrue(model.trash.isEmpty)
        XCTAssertNotNil(model.message)
    }

    func testLockingDuringTheReviewEndsItAndReportsNothingAsNotMoved() async throws {
        let model = try await openVault(lockedByTest: true)
        try await addAndSettle(model, [VaultTestMedia.uniquePhoto(at: source.appendingPathComponent("a.png"))])
        let twin = try copy(of: "a.png", from: model.root, as: "twin.png")
        let review = try await addAndShowReview(model, [twin])

        await model.lock()

        XCTAssertNil(model.comparison)
        XCTAssertNil(review.group)
        XCTAssertTrue(review.playback.players.isEmpty)
        XCTAssertTrue(model.moveFailures.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: twin.path))
        XCTAssertEqual(model.phase, .locked)
    }

    func testADownloadAddedWithoutAskingIsComparedTheNextTimeTheVaultOpens() async throws {
        let model = try await openVault()
        try await addAndSettle(model, [VaultTestMedia.uniquePhoto(at: source.appendingPathComponent("a.png"))])
        let downloaded = model.root.appendingPathComponent("downloaded.png")
        try FileManager.default.copyItem(at: model.root.appendingPathComponent("a.png"), to: downloaded)
        model.reload()
        await model.queueDuplicateCheck(of: downloaded)
        await model.lock()

        await model.unlock(password: "dupes-pass")
        model.finishOpening()
        try await waitUntil(timeout: .seconds(30), "the queued download was checked") { model.downloadMatches.count == 1 }
        let shown = try XCTUnwrap(model.downloadMatches.first?.group)
        XCTAssertEqual(shown.copies.map(\.place), [.vault, .downloaded])
        model.reviewDownloads()
        try await waitUntil(timeout: .seconds(30), "the download is shown for a choice") { model.comparison?.group != nil }
        let review = try XCTUnwrap(model.comparison)
        review.toggle(try XCTUnwrap(shown.copies.first).id)
        review.confirm()
        try await waitUntil(timeout: .seconds(30), "the choice is carried out") { model.comparison == nil && model.trash.count == 1 }

        XCTAssertEqual(model.items.map(\.name), ["a.png"])
        let store = try XCTUnwrap(model.duplicatesStore)
        try await waitUntil("the download is no longer queued") { (try? store.pendingReviews().isEmpty) == true }
    }

    func testCancellingTheDownloadComparisonKeepsEveryDownloadNotReachedQueued() async throws {
        let model = try await openVault()
        try await addAndSettle(model, [VaultTestMedia.uniquePhoto(at: source.appendingPathComponent("a.png")),
                                       VaultTestMedia.uniquePhoto(at: source.appendingPathComponent("b.png"))])
        for name in ["a.png", "b.png"] {
            let downloaded = model.root.appendingPathComponent("downloaded \(name)")
            try FileManager.default.copyItem(at: model.root.appendingPathComponent(name), to: downloaded)
            model.reload()
            await model.queueDuplicateCheck(of: downloaded)
        }
        await model.lock()
        await model.unlock(password: "dupes-pass")
        model.finishOpening()
        try await waitUntil(timeout: .seconds(30), "both downloads were checked") { model.downloadMatches.count == 2 }

        model.reviewDownloads()
        try await waitUntil(timeout: .seconds(30), "the first download is shown") { model.comparison?.group != nil }
        try XCTUnwrap(model.comparison).cancel()
        try await waitUntil(timeout: .seconds(30), "the comparison closed") { model.comparison == nil }

        XCTAssertEqual(model.downloadMatches.count, 2, "downloads never compared were dropped")
        let store = try XCTUnwrap(model.duplicatesStore)
        XCTAssertEqual(try store.pendingReviews().count, 2)
        XCTAssertTrue(model.trash.isEmpty)
    }

    func testDownloadVideoFindsAnExactCopyBesideASameSizedFileThatDiffers() async throws {
        let model = try await openVault()
        try await addAndSettle(model, [VaultTestMedia.uniquePhoto(at: source.appendingPathComponent("a.png"))])
        var altered = try Data(contentsOf: model.root.appendingPathComponent("a.png"))
        altered[altered.count - 1] ^= 0xFF
        try altered.write(to: model.root.appendingPathComponent("same size.png"))
        model.reload()
        let download = try copy(of: "a.png", from: model.root, as: "download.png")
        let other = try copy(of: "same size.png", from: model.root, as: "other.png")
        try Data("not the same at all".utf8).write(to: other)

        let holdsDownload = await model.holdsExactCopy(of: download)
        let holdsOther = await model.holdsExactCopy(of: other)

        XCTAssertTrue(holdsDownload)
        XCTAssertFalse(holdsOther)
    }

    func testARenamedDownloadIsStillComparedTheNextTimeTheVaultOpens() async throws {
        let model = try await openVault()
        try await addAndSettle(model, [VaultTestMedia.uniquePhoto(at: source.appendingPathComponent("a.png"))])
        let downloaded = model.root.appendingPathComponent("downloaded.png")
        try FileManager.default.copyItem(at: model.root.appendingPathComponent("a.png"), to: downloaded)
        model.reload()
        await model.queueDuplicateCheck(of: downloaded)
        let item = try XCTUnwrap(model.items.first { $0.name == "downloaded.png" })
        _ = try await model.rename(item, to: "beach")
        await model.lock()

        await model.unlock(password: "dupes-pass")
        model.finishOpening()

        try await waitUntil(timeout: .seconds(30), "the renamed download was checked") { model.downloadMatches.count == 1 }
        XCTAssertEqual(model.downloadMatches.first?.group.copies.first { $0.place == .downloaded }?.item.name, "beach.png")
    }

    func testADownloadChoiceThatCouldNotBeCarriedOutStaysQueued() async throws {
        let model = try await openVault()
        try await addAndSettle(model, [VaultTestMedia.uniquePhoto(at: source.appendingPathComponent("a.png"))])
        let downloaded = model.root.appendingPathComponent("downloaded.png")
        try FileManager.default.copyItem(at: model.root.appendingPathComponent("a.png"), to: downloaded)
        model.reload()
        await model.queueDuplicateCheck(of: downloaded)
        await model.lock()
        await model.unlock(password: "dupes-pass")
        model.finishOpening()
        try await waitUntil(timeout: .seconds(30), "the download was checked") { model.downloadMatches.count == 1 }

        model.reviewDownloads()
        try await waitUntil(timeout: .seconds(30), "the download is shown") { model.comparison?.group != nil }
        try Data("changed meanwhile".utf8).write(to: downloaded)
        let review = try XCTUnwrap(model.comparison)
        review.toggle(try XCTUnwrap(review.group?.copies.first).id)
        review.confirm()
        try await waitUntil(timeout: .seconds(30), "the comparison closed") { model.comparison == nil }

        XCTAssertEqual(model.downloadMatches.count, 1, "a choice that wasn't carried out was dropped")
        XCTAssertEqual(try XCTUnwrap(model.duplicatesStore).pendingReviews().count, 1)
        XCTAssertTrue(model.trash.isEmpty)
    }

    func testADuplicatesReviewBlocksAddsAndALockWaitsForItAndEndsIt() async throws {
        let model = try await openVault(lockedByTest: true)
        let original = try VaultTestMedia.uniquePhoto(at: source.appendingPathComponent("a.png"))
        try FileManager.default.copyItem(at: original, to: model.root.appendingPathComponent("a.png"))
        try FileManager.default.copyItem(at: original, to: model.root.appendingPathComponent("a copy.png"))
        model.reload()
        model.mode = .duplicates
        try await waitUntil(timeout: .seconds(30), "the set is found") { model.duplicateGroups?.count == 1 }
        model.review(try XCTUnwrap(model.duplicateGroups))
        try await waitUntil(timeout: .seconds(30), "the set is shown") { model.comparison?.group != nil }
        let other = try VaultTestMedia.uniquePhoto(at: source.appendingPathComponent("other.png"))

        model.add([other])

        XCTAssertEqual(model.message, VaultMoveError.busy.localizedDescription)
        XCTAssertTrue(FileManager.default.fileExists(atPath: other.path))
        await model.lock()
        XCTAssertNil(model.comparison)
        XCTAssertNil(model.notice)
        XCTAssertEqual(model.phase, .locked)
    }

    func testTwoDownloadsOfOneFileAreOneSetAndBothMarkedAsDownloads() async throws {
        let model = try await openVault()
        try await addAndSettle(model, [VaultTestMedia.uniquePhoto(at: source.appendingPathComponent("a.png"))])
        for name in ["first download.png", "second download.png"] {
            let downloaded = model.root.appendingPathComponent(name)
            try FileManager.default.copyItem(at: model.root.appendingPathComponent("a.png"), to: downloaded)
            model.reload()
            await model.queueDuplicateCheck(of: downloaded)
        }
        await model.lock()
        await model.unlock(password: "dupes-pass")
        model.finishOpening()

        try await waitUntil(timeout: .seconds(30), "the downloads were checked") { !model.downloadMatches.isEmpty }
        XCTAssertEqual(model.downloadMatches.count, 1, "one set was offered twice")
        let match = try XCTUnwrap(model.downloadMatches.first)
        XCTAssertEqual(match.group.copies.filter { $0.place == .downloaded }.count, 2, "a queued download was shown as a vault copy")
        XCTAssertEqual(match.queuedPaths.count, 2)
    }

    func testAGoneDownloadLeavesAnIdenticalOneQueued() async throws {
        let model = try await openVault()
        try await addAndSettle(model, [VaultTestMedia.uniquePhoto(at: source.appendingPathComponent("a.png"))])
        for name in ["first download.png", "second download.png"] {
            let downloaded = model.root.appendingPathComponent(name)
            try FileManager.default.copyItem(at: model.root.appendingPathComponent("a.png"), to: downloaded)
            model.reload()
            await model.queueDuplicateCheck(of: downloaded)
        }
        try FileManager.default.removeItem(at: model.root.appendingPathComponent("first download.png"))
        await model.lock()
        await model.unlock(password: "dupes-pass")
        model.finishOpening()

        try await waitUntil(timeout: .seconds(30), "the downloads were checked") { !model.downloadMatches.isEmpty }
        let store = try XCTUnwrap(model.duplicatesStore)
        XCTAssertEqual(try store.pendingReviews(), ["second download.png"], "the gone download took its identical twin off the queue")
        XCTAssertEqual(model.downloadMatches.first?.queuedPaths, ["second download.png"])
    }

    func testADownloadRenamedAfterTheCheckIsStillClosedByItsReview() async throws {
        let model = try await openVault()
        try await addAndSettle(model, [VaultTestMedia.uniquePhoto(at: source.appendingPathComponent("a.png"))])
        let downloaded = model.root.appendingPathComponent("downloaded.png")
        try FileManager.default.copyItem(at: model.root.appendingPathComponent("a.png"), to: downloaded)
        model.reload()
        await model.queueDuplicateCheck(of: downloaded)
        await model.lock()
        await model.unlock(password: "dupes-pass")
        model.finishOpening()
        try await waitUntil(timeout: .seconds(30), "the download was checked") { model.downloadMatches.count == 1 }
        let item = try XCTUnwrap(model.items.first { $0.name == "downloaded.png" })
        _ = try await model.rename(item, to: "beach")

        XCTAssertEqual(model.downloadMatches.first?.queuedPaths, ["beach.png"])
        model.reviewDownloads()
        try await waitUntil(timeout: .seconds(30), "the download is shown") { model.comparison?.group?.copies.count == 2 }
        let review = try XCTUnwrap(model.comparison)
        review.keepAll()
        review.confirm()
        try await waitUntil(timeout: .seconds(30), "the review is done") { model.comparison == nil }

        XCTAssertEqual(try XCTUnwrap(model.duplicatesStore).pendingReviews(), [], "the renamed download stayed queued")
    }

    func testLockingWhileCheckingQueuedDownloadsStopsReadsAndWaitsForTheCheck() async throws {
        let block = Locked(false)
        let reading = Locked(false)
        let lockStarted = Locked(false)
        let readsAfterLock = Locked(0)
        let mayFinish = DispatchSemaphore(value: 0)
        let model = try await openVault(lockedByTest: true) { item in
            if lockStarted.value { readsAfterLock.update { $0 += 1 } }
            if block.value && !reading.value {
                reading.set(true)
                mayFinish.wait()
            }
            return try VaultMover.sha256(item.url)
        }
        try await addAndSettle(model, [VaultTestMedia.uniquePhoto(at: source.appendingPathComponent("a.png"))])
        for name in ["d1.png", "d2.png"] {
            let downloaded = model.root.appendingPathComponent(name)
            try FileManager.default.copyItem(at: model.root.appendingPathComponent("a.png"), to: downloaded)
            model.reload()
            await model.queueDuplicateCheck(of: downloaded)
        }
        await model.lock()

        block.set(true)
        await model.unlock(password: "dupes-pass")
        model.finishOpening()
        try await waitUntil(timeout: .seconds(30), "download check entered digest") { reading.value }

        lockStarted.set(true)
        let locking = model.lockImmediately()
        try await pause(for: .milliseconds(100), because: "lock must wait for the blocked download check before ejecting")
        XCTAssertTrue(model.isLocking, "lock finished while the download check was still reading")
        mayFinish.signal()
        await locking.value

        XCTAssertEqual(model.phase, .locked)
        XCTAssertEqual(readsAfterLock.value, 0, "download check started another file read after lock began")
    }

    func testLockingDuringCarryOutDoesNotStartAnotherMove() async throws {
        let model = try await openVault(lockedByTest: true)
        let first = try VaultTestMedia.uniquePhoto(at: source.appendingPathComponent("a.png"))
        let second = try copy(of: "a.png", from: source, as: "b.png")
        let moveCalls = Locked(0)
        let enteredFirst = Locked(false)
        let gate = AsyncGate()
        model.moveFile = { file, root in
            var call = 0
            moveCalls.update {
                $0 += 1
                call = $0
            }
            if call == 1 {
                enteredFirst.set(true)
                await gate.wait()
            }
            return try await VaultMover.move(file, into: root)
        }

        let review = try await addAndShowReview(model, [first, second])
        review.keepAll()
        review.confirm()
        try await waitUntil(timeout: .seconds(30), "first move started") { enteredFirst.value }

        let locking = model.lockImmediately()
        gate.open()
        await locking.value

        XCTAssertEqual(moveCalls.value, 1, "carryOut started a second move after lock began")
        XCTAssertEqual(model.phase, .locked)
    }

    func testAFailedLockReopensTheVaultWithItsDuplicatesStoreWorking() async throws {
        let stand = DoorStandIn()
        let model = try await openVault(tool: stand.tool)
        try await addAndSettle(model, [VaultTestMedia.uniquePhoto(at: source.appendingPathComponent("a.png"))])
        stand.play("eject", as: .fails("busy"))
        stand.play("detach", as: .fails("hdiutil: couldn't unmount \"disk9\" - Resource busy"))

        await model.lock()

        XCTAssertEqual(model.phase, .open)
        XCTAssertNotNil(model.duplicatesStore, "failed lock reopened without its duplicates store")
        let twin = try copy(of: "a.png", from: model.root, in: "again")
        let review = try await addAndShowReview(model, [twin])
        review.keepAll()
        review.confirm()
        try await waitUntilDone(model)

        stand.play("eject", as: .real)
        stand.play("detach", as: .real)
        await model.lock()
        await model.unlock(password: "dupes-pass")
        model.finishOpening()
        model.mode = .duplicates
        try await waitUntil(timeout: .seconds(30), "duplicates checked") { model.duplicateGroups != nil }

        XCTAssertEqual(model.duplicateGroups, [], "Keep All after a failed lock was not remembered")
    }

    func testLockingDuringRememberKeptTogetherLeavesNoErrorMessageOrFailureLog() async throws {
        let sink = MemorySink(minimumLevel: .warning)
        Log.configure(sinks: [sink])
        defer { Log.configure(sinks: []) }
        let block = Locked(false)
        let entered = Locked(false)
        let release = DispatchSemaphore(value: 0)
        let model = try await openVault(lockedByTest: true) { item in
            if block.value && !entered.value {
                entered.set(true)
                release.wait()
            }
            return try VaultMover.sha256(item.url)
        }
        let id = "7468015357786148128"
        let first = try await VaultTestMedia.video(at: source.appendingPathComponent("first [\(id)].mp4"), seconds: 1)
        try await addAndSettle(model, [first])
        let second = try await VaultTestMedia.video(at: source.appendingPathComponent("second [\(id)].mp4"), seconds: 2)
        // Two different sizes with the same post ID (within 2 s) form a likely set whose digests are not cached yet.
        let review = try await addAndShowReview(model, [second])
        block.set(true)
        review.keepAll()
        review.confirm()
        try await waitUntil(timeout: .seconds(30), "rememberKeptTogether entered digest") { entered.value }

        let locking = model.lockImmediately()
        release.signal()
        await locking.value

        XCTAssertEqual(model.phase, .locked)
        XCTAssertNil(model.message, "locking during rememberKeptTogether showed an error on the lock screen")
        XCTAssertEqual(sink.events.filter { $0.category == VaultLog.category && $0.message.contains("duplicates") }.map(\.message), [])
    }

    func testLockingDuringCarryOutTrashDoesNotRefillItemsOrReload() async throws {
        let model = try await openVault(lockedByTest: true)
        let original = try VaultTestMedia.uniquePhoto(at: source.appendingPathComponent("a.png"))
        try FileManager.default.copyItem(at: original, to: model.root.appendingPathComponent("a.png"))
        try FileManager.default.copyItem(at: original, to: model.root.appendingPathComponent("a copy.png"))
        model.reload()
        let incoming = try copy(of: "a.png", from: source, in: "new")
        let entered = Locked(false)
        let gate = AsyncGate()
        model.moveFile = { file, root in
            entered.set(true)
            await gate.wait()
            return try await VaultMover.move(file, into: root)
        }

        let review = try await addAndShowReview(model, [incoming])
        let shown = try XCTUnwrap(review.group)
        review.toggle(try XCTUnwrap(shown.copies.first { !$0.isIncoming }).id)
        review.toggle(try XCTUnwrap(shown.copies.first(where: \.isIncoming)).id)
        review.confirm()
        try await waitUntil(timeout: .seconds(30), "move started") { entered.value }

        let locking = model.lockImmediately()
        let reloadsAtLock = model.libraryReloads
        gate.open()
        await locking.value

        XCTAssertEqual(model.phase, .locked)
        XCTAssertTrue(model.items.isEmpty, "items refilled during lock")
        XCTAssertEqual(model.libraryReloads, reloadsAtLock, "reload ran after lock began")
    }

    func testDeletingRememberedCopiesLowersTheCountSoAddingAgainAsks() async throws {
        let model = try await openVault()
        let original = try VaultTestMedia.uniquePhoto(at: source.appendingPathComponent("a.png"))
        try FileManager.default.copyItem(at: original, to: model.root.appendingPathComponent("a.png"))
        try FileManager.default.copyItem(at: original, to: model.root.appendingPathComponent("a 2.png"))
        model.reload()
        let third = try copy(of: "a.png", from: source, as: "a 3.png")
        let review = try await addAndShowReview(model, [third])
        review.keepAll()
        review.confirm()
        try await waitUntilDone(model)

        let toDelete = Set(model.items.filter { $0.name != "a.png" }.map(\.id))
        await model.delete(toDelete)
        XCTAssertEqual(model.items.map(\.name), ["a.png"])

        let fourth = try copy(of: "a.png", from: source, as: "fourth.png")
        let again = try await addAndShowReview(model, [fourth])
        XCTAssertEqual(again.group?.copies.count, 2, "deleted copies kept the count at 3 and hid the new duplicate")
        again.cancel()
        try await waitUntilDone(model)
    }

    func testPuttingBackTrashedKeptCopiesCountsThemAsKeptAgain() async throws {
        let model = try await openVault()
        let original = try VaultTestMedia.uniquePhoto(at: source.appendingPathComponent("a.png"))
        try FileManager.default.copyItem(at: original, to: model.root.appendingPathComponent("a.png"))
        try FileManager.default.copyItem(at: original, to: model.root.appendingPathComponent("a 2.png"))
        model.reload()
        let third = try copy(of: "a.png", from: source, as: "a 3.png")
        let review = try await addAndShowReview(model, [third])
        review.keepAll()
        review.confirm()
        try await waitUntilDone(model)
        let hex = try VaultMover.sha256(original).hexString
        XCTAssertEqual(model.duplicatesStore?.remembered.copies[hex], 3)

        await model.moveToTrash(model.items.filter { $0.name != "a.png" })
        XCTAssertEqual(model.duplicatesStore?.remembered.copies[hex], 1)
        model.putBackTrash()

        XCTAssertEqual(model.items.count, 3)
        XCTAssertEqual(model.duplicatesStore?.remembered.copies[hex], 3, "put back copies were not counted as kept again")
    }

    func testKeepAllRemembersOnlyTheCopiesThatWentIn() async throws {
        let model = try await openVault()
        try await addAndSettle(model, [VaultTestMedia.uniquePhoto(at: source.appendingPathComponent("a.png"))])
        let arriving = try copy(of: "a.png", from: model.root, as: "arriving.png")
        let refused = try copy(of: "a.png", from: model.root, as: "refused.png")
        model.moveFile = { file, root in
            if file.lastPathComponent == "refused.png" { throw CocoaError(.fileWriteNoPermission) }
            return try await VaultMover.move(file, into: root)
        }

        let review = try await addAndShowReview(model, [arriving, refused])
        review.keepAll()
        review.confirm()
        try await waitUntilDone(model)

        XCTAssertTrue(FileManager.default.fileExists(atPath: refused.path))
        let hex = try VaultMover.sha256(model.root.appendingPathComponent("a.png")).hexString
        XCTAssertEqual(model.duplicatesStore?.remembered.copies[hex], 2, "a copy that never went in was counted as kept")
    }

    func testADownloadQueuedDuringAnAddReviewIsCheckedOnceTheAddIsDone() async throws {
        let model = try await openVault()
        try await addAndSettle(model, [VaultTestMedia.uniquePhoto(at: source.appendingPathComponent("a.png")),
                                       VaultTestMedia.uniquePhoto(at: source.appendingPathComponent("b.png"), red: 40)])
        let twin = try copy(of: "a.png", from: model.root, as: "twin.png")
        let review = try await addAndShowReview(model, [twin])

        let downloaded = model.root.appendingPathComponent("downloaded.png")
        try FileManager.default.copyItem(at: model.root.appendingPathComponent("b.png"), to: downloaded)
        await model.queueDuplicateCheck(of: downloaded)
        XCTAssertTrue(model.downloadMatches.isEmpty, "a download check ran while the add review was on screen")

        review.cancel()
        try await waitUntilDone(model)
        try await waitUntil(timeout: .seconds(30), "the held download check ran after the add") { model.downloadMatches.count == 1 }
    }

    func testADownloadQueuedDuringADownloadReviewIsCheckedOnlyAfterIt() async throws {
        let model = try await openVault()
        try await addAndSettle(model, [VaultTestMedia.uniquePhoto(at: source.appendingPathComponent("a.png")),
                                       VaultTestMedia.uniquePhoto(at: source.appendingPathComponent("b.png"), red: 40)])
        let first = model.root.appendingPathComponent("first.png")
        try FileManager.default.copyItem(at: model.root.appendingPathComponent("a.png"), to: first)
        model.reload()
        await model.queueDuplicateCheck(of: first)
        try await waitUntil(timeout: .seconds(30), "the first download was checked") { model.downloadMatches.count == 1 }
        model.reviewDownloads()
        try await waitUntil(timeout: .seconds(30), "the first download is shown") { model.comparison?.group != nil }
        let review = try XCTUnwrap(model.comparison)

        let second = model.root.appendingPathComponent("second.png")
        try FileManager.default.copyItem(at: model.root.appendingPathComponent("b.png"), to: second)
        model.reload()
        await model.queueDuplicateCheck(of: second)
        try await pause(for: .milliseconds(500), because: "a check that ran during the review would have filled the matches by now")
        XCTAssertTrue(model.downloadMatches.isEmpty, "a download check ran while the review was on screen")

        let shown = try XCTUnwrap(review.group)
        review.toggle(try XCTUnwrap(shown.copies.first { $0.place == .vault }).id)
        review.confirm()
        try await waitUntil(timeout: .seconds(30), "the second download is offered after the review") {
            model.comparison == nil && model.downloadMatches.count == 1
        }
        let offered = try XCTUnwrap(model.downloadMatches.first)
        XCTAssertEqual(offered.queuedPaths, ["second.png"], "the reviewed download came back, or the new one was lost")
    }

    func testQueueingADownloadOnAnAlreadyOpenVaultChecksItWithoutRelocking() async throws {
        let model = try await openVault()
        try await addAndSettle(model, [VaultTestMedia.uniquePhoto(at: source.appendingPathComponent("a.png"))])
        let downloaded = model.root.appendingPathComponent("downloaded.png")
        try FileManager.default.copyItem(at: model.root.appendingPathComponent("a.png"), to: downloaded)
        model.reload()

        await model.queueDuplicateCheck(of: downloaded)

        try await waitUntil(timeout: .seconds(30), "queued download was checked while vault stayed open") {
            model.downloadMatches.count == 1
        }
    }

    func testHoldsExactCopyLogsWhenReadingFails() async throws {
        let sink = MemorySink(minimumLevel: .warning)
        Log.configure(sinks: [sink])
        defer { Log.configure(sinks: []) }
        let model = try await openVault { _ in throw CocoaError(.fileReadUnknown) }
        try await addAndSettle(model, [VaultTestMedia.uniquePhoto(at: source.appendingPathComponent("a.png"))])
        let candidate = try copy(of: "a.png", from: model.root, as: "same-size.png")

        let holds = await model.holdsExactCopy(of: candidate)

        XCTAssertFalse(holds)
        XCTAssertTrue(sink.events.contains { $0.category == VaultLog.category && $0.message == "Vault duplicate check failed" })
    }
}

extension VaultAddDuplicatesTests {
    func testCancellingLengthsMidOwnReadDoesNotMarkVideoUnreadable() async throws {
        let model = try await openVault()
        let first = try await VaultTestMedia.video(at: source.appendingPathComponent("v1.mp4"), seconds: 1)
        let second = try await VaultTestMedia.video(at: source.appendingPathComponent("v2.mp4"), seconds: 2)
        let firstGate = AsyncGate()
        let secondGate = AsyncGate()
        let ownReadEntered = Locked(false)
        let calls = Locked(0)
        model.readDurations = { videos in
            var call = 0
            calls.update {
                $0 += 1
                call = $0
            }
            if call == 1 {
                await firstGate.wait()
                return await VaultBrowse.durations(of: videos)
            }
            if call == 2 {
                await secondGate.wait()
                return await VaultBrowse.durations(of: videos)
            }
            if call == 3 {
                ownReadEntered.set(true)
                await AsyncGate.waitUntilCancelled()
                return [:]
            }
            return await VaultBrowse.durations(of: videos)
        }
        try FileManager.default.copyItem(at: first, to: model.root.appendingPathComponent("v1.mp4"))
        model.reload()
        try await waitUntil(timeout: .seconds(30), "initial loadDurations started") { calls.value == 1 }

        let v2URL = model.root.appendingPathComponent("v2.mp4")
        try FileManager.default.copyItem(at: second, to: v2URL)
        let v2 = try XCTUnwrap(VaultLibrary.items(in: model.root).first { $0.name == "v2.mp4" })
        let cancelledRead = Task { await model.lengths(of: model.items + [v2]) }
        try await pause(for: .milliseconds(50), because: "lengths(of:) suspends awaiting call 1 before reload adds v2")

        model.reload()
        try await waitUntil(timeout: .seconds(30), "reload started call 2 for v2") { calls.value == 2 }
        firstGate.open()
        try await waitUntil(timeout: .seconds(30), "lengths(of:) entered its own read for v2") { ownReadEntered.value }

        cancelledRead.cancel()
        _ = await cancelledRead.value

        let vaultV2 = try XCTUnwrap(model.items.first { $0.name == "v2.mp4" })
        XCTAssertFalse(model.unreadableLengths.contains(vaultV2), "a cancelled lengths(of:) read marked the video unreadable")

        secondGate.open()
        model.findDuplicates()
        try await waitUntil(timeout: .seconds(30), "every video got its length") {
            model.duplicateGroups != nil && model.durations.count == 2
        }
        XCTAssertEqual(model.durations.count, 2)
    }

    func testDeletingAFileWhoseSizeMatchesNoRememberedCopyNeverHashesIt() async throws {
        let digestCalls = Locked(0)
        let model = try await openVault { item in
            digestCalls.update { $0 += 1 }
            return try VaultMover.sha256(item.url)
        }
        let original = try VaultTestMedia.uniquePhoto(at: source.appendingPathComponent("a.png"))
        try FileManager.default.copyItem(at: original, to: model.root.appendingPathComponent("a.png"))
        model.reload()
        let twin = try copy(of: "a.png", from: source, as: "a 2.png")
        let review = try await addAndShowReview(model, [twin])
        review.keepAll()
        review.confirm()
        try await waitUntilDone(model)

        let video = try await VaultTestMedia.video(at: source.appendingPathComponent("other.mp4"), seconds: 1)
        try await addAndSettle(model, [video])
        await model.lock()
        await model.unlock(password: "dupes-pass")
        model.finishOpening()

        let other = try XCTUnwrap(model.items.first { $0.name == "other.mp4" })
        XCTAssertNotEqual(other.bytes, try XCTUnwrap(model.items.first { $0.name == "a.png" }).bytes)
        digestCalls.set(0)

        await model.delete([other.id])

        XCTAssertEqual(digestCalls.value, 0, "deleting a file whose size matches no remembered copy hashed it")
        XCTAssertEqual(Set(model.items.map(\.name)), ["a.png", "a 2.png"])
    }

    func testDeletingAndTrashingFilesRemovesTheirCachedLooks() async throws {
        let model = try await openVault()
        try await addAndSettle(model, [
            VaultTestMedia.uniquePhoto(at: source.appendingPathComponent("a.png")),
            VaultTestMedia.uniquePhoto(at: source.appendingPathComponent("b.png")),
        ])
        let store = try XCTUnwrap(model.duplicatesStore)
        _ = await model.matchCache.groups(in: model.items, lengths: [:], remembered: store, vaultRoot: model.root)
        XCTAssertEqual(Set(try store.loadLooks().keys), ["a.png", "b.png"])

        let first = try XCTUnwrap(model.items.first { $0.name == "a.png" })
        await model.delete([first.id])
        XCTAssertEqual(Set(try store.loadLooks().keys), ["b.png"], "deleted file kept its cached look")

        let second = try XCTUnwrap(model.items.first { $0.name == "b.png" })
        await model.moveToTrash([second])
        XCTAssertTrue(try store.loadLooks().isEmpty, "trashed file kept its cached look")
    }

    fileprivate func openVault(lockedByTest: Bool = false, tool: VaultTool = .system,
                               digest: @escaping @Sendable (VaultItem) throws -> Data = { try VaultMover.sha256($0.url) }) async throws -> VaultModel {
        let model = VaultModel(location: VaultLocation(folder: dir.appendingPathComponent("vault")), watchesSystem: false,
                               tool: tool, digest: digest)
        await model.create(password: "dupes-pass", confirmation: "dupes-pass")
        model.finishOpening()
        if !lockedByTest { addTeardownBlock { @MainActor in await model.lock() } }
        XCTAssertEqual(model.phase, .open)
        return model
    }

    fileprivate func addAndSettle(_ model: VaultModel, _ files: [URL]) async throws {
        model.add(files)
        try await waitUntilDone(model)
    }

    fileprivate func addAndShowReview(_ model: VaultModel, _ files: [URL]) async throws -> VaultComparison {
        model.add(files)
        try await waitUntil(timeout: .seconds(30), "the copies are shown for a choice") { model.comparison?.group != nil }
        return try XCTUnwrap(model.comparison)
    }

    fileprivate func waitUntilDone(_ model: VaultModel) async throws {
        try await waitUntil(timeout: .seconds(30), "the add is done") { model.moveProgress == nil && model.comparison == nil }
    }

    fileprivate func copy(of name: String, from origin: URL, as newName: String? = nil, in folder: String? = nil) throws -> URL {
        let base: URL = source
        let target = folder.map { base.appendingPathComponent($0) } ?? base
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        let destination = target.appendingPathComponent(newName ?? name)
        try FileManager.default.copyItem(at: origin.appendingPathComponent(name), to: destination)
        return destination
    }

    fileprivate func fingerprint(_ url: URL) throws -> [String] {
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        return [url.path, String(values.fileSize ?? -1), String(values.contentModificationDate?.timeIntervalSince1970 ?? 0),
                try VaultMover.sha256(url).base64EncodedString()]
    }
}
