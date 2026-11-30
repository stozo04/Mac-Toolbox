import XCTest
@testable import Toolbox

/// Files with a photo or video name that the vault cannot hold, refused before anything is copied.
final class VaultMoveRefusalTests: XCTestCase {
    private var dir: URL!
    private var source: URL!
    private var vault: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("vault-refusal-\(UUID())")
        source = dir.appendingPathComponent("source")
        vault = dir.appendingPathComponent("vault")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: vault, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    func testSoundNamedAsAVideoIsRefusedBeforeAnythingIsCopied() async throws {
        let sound = try VaultTestMedia.sound(at: source.appendingPathComponent("clip.MP4"))
        await assertMoveFails(sound, with: .holdsOnlySound(named: "mp4"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: sound.path))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: vault.path), [])
        XCTAssertEqual(VaultMoveError.holdsOnlySound(named: "mp4").localizedDescription,
                       "It's named .mp4 but holds only sound, not a photo or video, so it wasn't added.")
    }

    func testACancelledMoveIsNotReportedAsAFileThatCannotBeOpened() async throws {
        let sound = try VaultTestMedia.sound(at: source.appendingPathComponent("clip.mp4"))
        let vault = try XCTUnwrap(vault)
        let move = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await VaultMover.move(sound, into: vault, requiresMountedVolume: false)
        }
        do {
            _ = try await move.value
            XCTFail("A cancelled move finished")
        } catch {
            XCTAssertEqual(error as? VaultMoveError, .interrupted)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: sound.path))
    }

    func testAFileThatIsNoPhotoVideoOrSoundIsRefusedBeforeAnythingIsCopied() async throws {
        let scrambled = source.appendingPathComponent("scrambled.mov")
        try Data((0..<4096).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ 7) }).write(to: scrambled)
        await assertMoveFails(scrambled, with: .notOpenable)
        XCTAssertTrue(FileManager.default.fileExists(atPath: scrambled.path))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: vault.path), [])
    }

    func testACopyThatDoesNotOpenIsNotTakenForTheOriginal() async throws {
        let photo = try VaultTestMedia.uniquePhoto(at: source.appendingPathComponent("whole.png"))
        let whole = try Data(contentsOf: photo)
        let copy = vault.appendingPathComponent("whole.png")
        try whole.prefix(whole.count / 2).write(to: copy)
        do {
            try await VaultMover.verify(copy: copy, of: photo)
            XCTFail("A copy that does not open passed the check")
        } catch {
            XCTAssertEqual(error as? VaultMoveError, .unreadable)
        }
    }

    private func assertMoveFails(_ url: URL, with expected: VaultMoveError, line: UInt = #line) async {
        do {
            _ = try await VaultMover.move(url, into: vault, requiresMountedVolume: false)
            XCTFail("Move should have failed", line: line)
        } catch {
            XCTAssertEqual(error as? VaultMoveError, expected, line: line)
        }
    }
}
