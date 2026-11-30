import AVFoundation
import VaultSearch
import XCTest
@testable import Toolbox

final class VaultPlayableTests: XCTestCase {
    private var root: URL!
    private var privateFolder: URL { root.appendingPathComponent(VaultLibrary.privateFolderName) }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("vault-playable-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    func testProbeOutputGivesTheFirstSoundCodec() {
        XCTAssertEqual(VaultPlayable.firstCodec(inProbeOutput: "mp3\n"), "mp3")
        XCTAssertEqual(VaultPlayable.firstCodec(inProbeOutput: "aac,\naac\n"), "aac")
        XCTAssertNil(VaultPlayable.firstCodec(inProbeOutput: "\n"))
    }

    func testTheCopyKeepsTheStreamsAsTheyAre() {
        let arguments = VaultPlayable.remuxArguments(from: URL(fileURLWithPath: "/v/in.mp4"), to: URL(fileURLWithPath: "/v/out.mov"))
        XCTAssertTrue(arguments.contains("copy"))
        XCTAssertFalse(arguments.contains { $0.hasPrefix("lib") })
        XCTAssertEqual(Array(arguments.suffix(3)), ["-f", "mov", "/v/out.mov"])
    }

    func testHiddenMP3SoundGetsAPlayableCopyAndTheOriginalIsUntouched() async throws {
        let tools = try Self.tools()
        let item = try placeFixture()
        let before = try VaultMover.sha256(item.url)
        let avFoundationHearsTheOriginal = await VaultPlayable.avFoundationHearsSound(item.url)
        XCTAssertEqual(avFoundationHearsTheOriginal, false, "The fixture should reproduce the silent-video bug")
        XCTAssertTrue(VaultPlayable.needsLook(item, privateFolder: privateFolder))

        let playable = await VaultPlayable.url(for: item, privateFolder: privateFolder, tools: tools, requiresMountedVolume: false)

        XCTAssertEqual(playable, VaultPlayable.copyURL(for: item, privateFolder: privateFolder))
        let hearsTheCopy = await VaultPlayable.avFoundationHearsSound(playable)
        XCTAssertEqual(hearsTheCopy, true)
        XCTAssertEqual(try VaultMover.sha256(item.url), before)
        XCTAssertFalse(VaultPlayable.needsLook(item, privateFolder: privateFolder))
        let again = await VaultPlayable.url(for: item, privateFolder: privateFolder, tools: tools, requiresMountedVolume: false)
        XCTAssertEqual(again, playable)
    }

    func testSearchCanReadTheSoundThroughTheCopy() async throws {
        let tools = try Self.tools()
        let item = try placeFixture()
        let work = root.appendingPathComponent("work")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)

        let fromOriginal = try await MediaPieces.soundtrack(of: item.url, to: work)
        let playable = await VaultPlayable.url(for: item, privateFolder: privateFolder, tools: tools, requiresMountedVolume: false)
        let fromCopy = try await MediaPieces.soundtrack(of: playable, to: work)

        XCTAssertTrue(fromOriginal.isEmpty)
        XCTAssertFalse(fromCopy.isEmpty)
    }

    func testVideosWithoutSoundAreLeftAlone() async throws {
        let tools = try Self.tools()
        _ = try await VaultTestMedia.video(at: root.appendingPathComponent("quiet.mov"), seconds: 1)
        let item = try XCTUnwrap(VaultLibrary.items(in: root).first)

        let playable = await VaultPlayable.url(for: item, privateFolder: privateFolder, tools: tools, requiresMountedVolume: false)

        XCTAssertEqual(playable, item.url)
        XCTAssertFalse(FileManager.default.fileExists(atPath: VaultPlayable.copyURL(for: item, privateFolder: privateFolder).path))
        XCTAssertFalse(VaultPlayable.needsLook(item, privateFolder: privateFolder), "A silent video is only probed once")
    }

    func testAFailedCopyIsRememberedSoItIsNotRetriedEveryTime() async throws {
        let real = try Self.tools()
        let broken = MediaTools(ffmpeg: URL(fileURLWithPath: "/usr/bin/false"), ffprobe: real.ffprobe)
        let item = try placeFixture()

        let first = await VaultPlayable.resolve(item, privateFolder: privateFolder, tools: broken, requiresMountedVolume: false)
        XCTAssertEqual(first, .original)
        XCTAssertFalse(VaultPlayable.needsLook(item, privateFolder: privateFolder))

        let second = await VaultPlayable.resolve(item, privateFolder: privateFolder, tools: real, requiresMountedVolume: false)
        XCTAssertEqual(second, .original)
        XCTAssertFalse(FileManager.default.fileExists(atPath: VaultPlayable.copyURL(for: item, privateFolder: privateFolder).path))
    }

    func testACancelledLookLeavesNoRecordAndNoCopy() async throws {
        let tools = try Self.tools()
        let item = try placeFixture()
        let folder = privateFolder

        let outcome = await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await VaultPlayable.resolve(item, privateFolder: folder, tools: tools, requiresMountedVolume: false)
        }.value

        XCTAssertEqual(outcome, .original)
        XCTAssertTrue(VaultPlayable.needsLook(item, privateFolder: folder), "Cancelling must not be remembered as a result")
    }

    func testTwoLooksAtOnceBothGetTheCopy() async throws {
        let tools = try Self.tools()
        let item = try placeFixture()
        let folder = privateFolder

        async let first = VaultPlayable.resolve(item, privateFolder: folder, tools: tools, requiresMountedVolume: false)
        async let second = VaultPlayable.resolve(item, privateFolder: folder, tools: tools, requiresMountedVolume: false)
        let copy = VaultPlayable.copyURL(for: item, privateFolder: folder)

        let outcomes = await [first, second]
        XCTAssertEqual(outcomes, [.copy(copy), .copy(copy)])
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: VaultPlayable.folder(in: folder).path)
        XCTAssertEqual(leftovers, [copy.lastPathComponent])
    }

    func testASoundReadFromTheCopyIsTriedOnceEvenWhenItFails() async throws {
        let tools = try Self.tools()
        let item = try placeFixture()
        _ = await VaultPlayable.url(for: item, privateFolder: privateFolder, tools: tools, requiresMountedVolume: false)
        XCTAssertTrue(VaultPlayable.needsSoundRead(item, privateFolder: privateFolder))

        do {
            let _: [Int] = try await VaultPlayable.readSound(of: item, privateFolder: privateFolder, tools: tools,
                                                             requiresMountedVolume: false) { _ in
                throw CocoaError(.fileReadCorruptFile)
            }
            XCTFail("The read error should come through")
        } catch {
            XCTAssertEqual((error as? CocoaError)?.code, .fileReadCorruptFile)
        }

        XCTAssertFalse(VaultPlayable.needsSoundRead(item, privateFolder: privateFolder), "A failed read must not re-index forever")
    }

    func testACancelledSoundReadIsTriedAgain() async throws {
        let tools = try Self.tools()
        let item = try placeFixture()
        _ = await VaultPlayable.url(for: item, privateFolder: privateFolder, tools: tools, requiresMountedVolume: false)

        let _: [Int]? = try? await VaultPlayable.readSound(of: item, privateFolder: privateFolder, tools: tools,
                                                           requiresMountedVolume: false) { _ in
            throw CancellationError()
        }

        XCTAssertTrue(VaultPlayable.needsSoundRead(item, privateFolder: privateFolder))
    }

    func testNothingIsWrittenWhenTheVaultIsNotMounted() async throws {
        let tools = try Self.tools()
        let item = try placeFixture()

        let outcome = await VaultPlayable.resolve(item, privateFolder: privateFolder, tools: tools)

        XCTAssertEqual(outcome, .original)
        XCTAssertFalse(FileManager.default.fileExists(atPath: privateFolder.path))
    }

    func testClosedWriteGatePreventsPlayableWrites() async throws {
        let tools = try Self.tools()
        let item = try placeFixture()
        let gate = VaultWriteGate()
        gate.close()

        let outcome = await VaultPlayable.resolve(item, privateFolder: privateFolder, tools: tools,
                                                  requiresMountedVolume: false, gate: gate)

        XCTAssertEqual(outcome, .original)
        XCTAssertFalse(FileManager.default.fileExists(atPath: privateFolder.path))
    }

    func testAnOpenWriteGateLetsThePlayableCopyBeMade() async throws {
        let tools = try Self.tools()
        let item = try placeFixture()
        let folder = privateFolder
        let gate = VaultWriteGate()
        let outcome = Locked<VaultPlayable.Outcome?>(nil)

        Task.detached {
            outcome.set(await VaultPlayable.resolve(item, privateFolder: folder, tools: tools, requiresMountedVolume: false, gate: gate))
        }

        try await waitUntil(timeout: .seconds(60), "the look through an open gate finished") { outcome.value != nil }
        XCTAssertEqual(outcome.value, .copy(VaultPlayable.copyURL(for: item, privateFolder: folder)))
        XCTAssertFalse(VaultPlayable.needsLook(item, privateFolder: folder))
        XCTAssertFalse(gate.isClosed)
    }

    func testAnOpenWriteGateLetsAFailedCopyBeRemembered() async throws {
        let real = try Self.tools()
        let broken = MediaTools(ffmpeg: URL(fileURLWithPath: "/usr/bin/false"), ffprobe: real.ffprobe)
        let item = try placeFixture()
        let folder = privateFolder
        let gate = VaultWriteGate()
        let outcome = Locked<VaultPlayable.Outcome?>(nil)

        Task.detached {
            outcome.set(await VaultPlayable.resolve(item, privateFolder: folder, tools: broken, requiresMountedVolume: false, gate: gate))
        }

        try await waitUntil(timeout: .seconds(60), "the failed look through an open gate finished") { outcome.value != nil }
        XCTAssertEqual(outcome.value, .original)
        XCTAssertFalse(VaultPlayable.needsLook(item, privateFolder: folder), "the failure is recorded, so the marker was written")
    }

    func testCopiesOfRemovedVideosArePruned() throws {
        let kept = try placeFixture()
        let folder = VaultPlayable.folder(in: privateFolder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let keptCopy = VaultPlayable.copyURL(for: kept, privateFolder: privateFolder)
        let orphan = folder.appendingPathComponent("orphan.mov")
        for file in [keptCopy, orphan] { try Data("x".utf8).write(to: file) }

        VaultPlayable.prune(keeping: [kept], privateFolder: privateFolder)

        XCTAssertTrue(FileManager.default.fileExists(atPath: keptCopy.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: orphan.path))
    }

    func testUnfinishedCopiesSurvivePruningButAreClearedWhenTheVaultOpens() throws {
        let folder = VaultPlayable.folder(in: privateFolder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let partial = folder.appendingPathComponent(".partial-1234.mov")
        try Data("x".utf8).write(to: partial)

        VaultPlayable.prune(keeping: [], privateFolder: privateFolder)
        XCTAssertTrue(FileManager.default.fileExists(atPath: partial.path))

        VaultPlayable.removeUnfinishedCopies(privateFolder: privateFolder)
        XCTAssertFalse(FileManager.default.fileExists(atPath: partial.path))
    }

    private func placeFixture() throws -> VaultItem {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/hevc-mp3-sound.mp4")
        try FileManager.default.copyItem(at: fixture, to: root.appendingPathComponent("clip.mp4"))
        return try XCTUnwrap(VaultLibrary.items(in: root).first { $0.name == "clip.mp4" })
    }

    /// The app's own ffmpeg build (scripts/fetch-tools.sh, as CI does) or Homebrew's.
    static func tools() throws -> MediaTools {
        if let found = MediaTools.find() { return found }
        let built = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../build/tools").standardizedFileURL
        let tools = MediaTools(ffmpeg: built.appendingPathComponent("ffmpeg"), ffprobe: built.appendingPathComponent("ffprobe"))
        guard FileManager.default.isExecutableFile(atPath: tools.ffmpeg.path),
              FileManager.default.isExecutableFile(atPath: tools.ffprobe.path) else {
            throw missingTools("ffmpeg not found: run scripts/fetch-tools.sh or brew install ffmpeg")
        }
        return tools
    }
}
