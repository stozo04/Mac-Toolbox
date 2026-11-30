import XCTest
@testable import Toolbox

final class AIModelsHardeningTests: XCTestCase {
    private var home: URL!
    private var central: URL { home.appendingPathComponent("Library/Application Support/Toolbox/AI Models") }
    private var support: URL { home.appendingPathComponent("Library/Application Support") }

    override func setUpWithError() throws {
        let made = FileManager.default.temporaryDirectory.appendingPathComponent("ai-hardening-\(UUID())")
        try FileManager.default.createDirectory(at: made, withIntermediateDirectories: true)
        home = made.resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: home) }

    func testCrossDiskMoveVerifiesHashAndMovesBackSafely() throws {
        let original = support.appendingPathComponent("DigUp/Models/embeddinggemma-2-Q8_0.gguf")
        try makeGGUF(original, payload: "cross-disk-payload")
        let model = try XCTUnwrap(ModelScanner(home: home, central: central).scan().first { $0.url == original })
        let mover = ModelMover(central: central, sameDiskCheck: { _, _ in false })

        let target = try mover.move(model)
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: original.path), target.path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: target.path))

        let moved = try XCTUnwrap(ModelScanner(home: home, central: central).scan().first { $0.url == target })
        try mover.moveBack(moved)
        XCTAssertNil(try? FileManager.default.destinationOfSymbolicLink(atPath: original.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
        XCTAssertEqual(try Data(contentsOf: original).prefix(4), Data("GGUF".utf8))
    }

    func testFailedLinkCreationKeepsExistingFileAndReportsWhereModelLives() throws {
        let original = support.appendingPathComponent("DigUp/Models/embeddinggemma-2-Q8_0.gguf")
        try makeGGUF(original, payload: "original-model")
        let model = try XCTUnwrap(ModelScanner(home: home, central: central).scan().first { $0.url == original })
        let sentinel = Data("unrelated-new-file".utf8)
        let mover = ModelMover(central: central, createLink: { link, _ in
            try sentinel.write(to: link)
            throw CocoaError(.fileWriteFileExists)
        })

        XCTAssertThrowsError(try mover.move(model)) { error in
            let message = error.localizedDescription
            XCTAssertTrue(message.contains("still safe"), message)
        }
        XCTAssertEqual(try Data(contentsOf: original), sentinel, "an unrelated file at the original path must not be deleted")
        XCTAssertTrue(FileManager.default.fileExists(atPath: mover.destination(for: model).path))
    }

    func testGGUFParserRejectsDeeplyNestedArraysWithoutCrashing() {
        func u32(_ value: UInt32) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
        func u64(_ value: UInt64) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
        func string(_ text: String) -> Data { u64(UInt64(text.utf8.count)) + Data(text.utf8) }

        var data = Data("GGUF".utf8) + u32(3) + u64(1) + u64(2)
        data += string("nested.array") + u32(9)
        for _ in 0..<20 {
            data += u32(9) + u64(1)
        }
        data += u32(4) + u64(1) + u32(42)
        data += string("general.architecture") + u32(8) + string("llama")

        let info = GGUFInfo.parse(data)
        XCTAssertNotNil(info)
        XCTAssertNil(info?.architecture, "parsing must stop cleanly at the nesting limit")
    }

    @MainActor func testFileWatcherDeallocatesSafelyAfterStop() async throws {
        let folder = home.appendingPathComponent("watch-teardown")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let seen = Locked(0)
        var watcher: FileWatcher? = FileWatcher(paths: [folder.path], latency: 0.05) { _ in
            seen.update { $0 += 1 }
        }
        XCTAssertTrue(try XCTUnwrap(watcher).start())
        FileManager.default.createFile(atPath: folder.appendingPathComponent("a.gguf").path, contents: Data("x".utf8))
        watcher?.stop()
        watcher = nil
        let countAfterStop = seen.value
        FileManager.default.createFile(atPath: folder.appendingPathComponent("b.gguf").path, contents: Data("y".utf8))
        try await pause(for: .milliseconds(250), because: "give FSEvents time to settle after teardown")
        XCTAssertEqual(seen.value, countAfterStop)
    }

    private func makeGGUF(_ url: URL, payload: String) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        func u32(_ value: UInt32) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
        func u64(_ value: UInt64) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
        func string(_ text: String) -> Data { u64(UInt64(text.utf8.count)) + Data(text.utf8) }
        var data = Data("GGUF".utf8) + u32(3) + u64(1) + u64(1)
        data += string("general.architecture") + u32(8) + string(payload)
        try data.write(to: url)
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: 2 << 20)
        try handle.close()
    }
}
