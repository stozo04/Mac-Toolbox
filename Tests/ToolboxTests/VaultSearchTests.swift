import AVFoundation
import ImageIO
import UniformTypeIdentifiers
import VaultSearch
import XCTest
@testable import Toolbox

final class VaultSearchTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try makeVaultTestFolder("search")
    }

    func testMeaningMatchesStandOutAndNamesAlwaysCount() {
        var vectors = VaultVectors()
        let paths = ["dog.jpg"] + (1...24).map { "other\($0).jpg" }
        for path in paths {
            vectors.paths.append(path)
            vectors.modalities.append(.image)
        }
        let scores: [Float] = [0.9] + (1...24).map { 0.30 + Float($0 % 5) * 0.01 }
        let names = Dictionary(uniqueKeysWithValues: (paths + ["birthday party.mov"]).map { ($0, $0) })

        let byMeaning = VaultRanking.rank(query: "a dog", vectors: vectors, scores: scores, names: names)
        XCTAssertEqual(byMeaning.clearCount, 1)
        XCTAssertEqual(byMeaning.hits.map(\.path), ["dog.jpg"])

        let byName = VaultRanking.rank(query: "birthday", vectors: vectors, scores: scores, names: names)
        XCTAssertEqual(byName.hits.first?.path, "dog.jpg")
        XCTAssertTrue(byName.hits.contains { $0.path == "birthday party.mov" })
    }

    func testWhenManyPhotosMatchTheyAllShow() {
        var vectors = VaultVectors()
        var scores: [Float] = []
        for index in 0..<40 {
            vectors.paths.append("photo\(index).jpg")
            vectors.modalities.append(.image)
            let matches = index < 13
            scores.append((matches ? 0.30 : 0.20) + Float(index % 4) * 0.004)
        }
        let result = VaultRanking.rank(query: "cell phone", vectors: vectors, scores: scores, names: [:])
        XCTAssertEqual(Set(result.hits.map(\.path)), Set((0..<13).map { "photo\($0).jpg" }))
        XCTAssertFalse(result.isFallback)
    }

    func testNothingStrongShowsTheClosestFewAsWeakMatches() {
        var vectors = VaultVectors()
        for index in 0..<10 {
            vectors.paths.append("photo\(index).jpg")
            vectors.modalities.append(.image)
        }
        let scores = [Float](repeating: 0.3, count: 10)
        let result = VaultRanking.rank(query: "volcano", vectors: vectors, scores: scores, names: [:])
        XCTAssertTrue(result.isFallback)
        XCTAssertEqual(result.clearCount, 0)
        XCTAssertEqual(result.hits.count, VaultRanking.closestCount)
    }

    func testAVideoRanksByItsBestMoment() {
        var vectors = VaultVectors()
        vectors.paths = ["clip.mov", "clip.mov", "clip.mov"] + (1...22).map { "p\($0).jpg" }
        vectors.modalities = [.image, .image, .audio] + [Modality](repeating: .image, count: 22)
        let scores: [Float] = [0.3, 0.95, 0.3] + [Float](repeating: 0.3, count: 22)
        let result = VaultRanking.rank(query: "zebra", vectors: vectors, scores: scores, names: [:])
        XCTAssertEqual(result.hits.first?.path, "clip.mov")
    }

    func testIndexKeepsVectorsAndForgetsRemovedFiles() throws {
        let index = try VaultIndex(at: root.appendingPathComponent("index.sqlite"))
        let vector = [Float](repeating: 0.5, count: LlamaEmbedder.dimension)
        try index.store(path: "a.jpg", file: VaultIndexedFile(bytes: 10, modified: 1),
                        segments: [VaultSegment(modality: .image, start: 0, end: 0, vector: vector)])
        try index.store(path: "b.mov", file: VaultIndexedFile(bytes: 20, modified: 2),
                        segments: [VaultSegment(modality: .image, start: 3, end: 6, vector: vector),
                                   VaultSegment(modality: .audio, start: 0, end: 30, vector: vector)])
        XCTAssertEqual(try index.vectors().rows, 3)
        XCTAssertEqual(try index.pathsWithSound(), ["b.mov"])
        XCTAssertEqual(try index.files()["b.mov"], VaultIndexedFile(bytes: 20, modified: 2))

        try index.remove(["b.mov"])
        let left = try index.vectors()
        XCTAssertEqual(left.paths, ["a.jpg"])
        XCTAssertEqual(Array(left.matrix.prefix(2)), [0.5, 0.5])
        index.close()

        let reopened = try VaultIndex(at: root.appendingPathComponent("index.sqlite"), vectorSource: "a newer model")
        XCTAssertEqual(try reopened.vectors().rows, 0, "vectors from another model must never be mixed in")
    }

    func testRemovingManyFilesFromTheIndexIsOneWrite() throws {
        let database = root.appendingPathComponent("index.sqlite")
        let index = try VaultIndex(at: database)
        let vector = [Float](repeating: 0.5, count: LlamaEmbedder.dimension)
        let paths = (0..<200).map { "photo-\($0).png" }
        for path in paths {
            try index.store(path: path, file: VaultIndexedFile(bytes: 1, modified: 1),
                            segments: [VaultSegment(modality: .image, start: 0, end: 0, vector: vector)])
        }
        let writesBefore = try writeCount(of: database)

        try index.remove(paths)

        XCTAssertTrue(try index.files().isEmpty)
        XCTAssertEqual(try index.vectors().rows, 0)
        XCTAssertEqual(try writeCount(of: database) - writesBefore, 1, "removing \(paths.count) files committed once per file")
    }

    func testAnIndexOpenedBeforeTheVaultWasEjectedIsNotUsedAgain() async throws {
        let door = try await makeOpenDoor(in: root.appendingPathComponent("ejected"), bounds: VaultDoor.Bounds(lockStep: Self.roomForABusyMac))
        let located = EmbeddingModel.Located(text: root.appendingPathComponent("t.gguf"), media: root.appendingPathComponent("m.gguf"))
        let engine = VaultSearchEngine(root: door.disk.location.mountPoint, model: located)
        defer { engine.close() }
        _ = try await engine.pending([])

        let locked = await door.lock()
        XCTAssertEqual(locked, .locked)

        do {
            _ = try await engine.pending([])
            XCTFail("the index of an ejected vault was read")
        } catch VaultSearchError.notMounted {
        } catch {
            XCTFail("expected notMounted, got \(error)")
        }
    }

    func testSearchFindsTheMatchingPhotoWithTheRealModel() async throws {
        guard let model = EmbeddingModel.locate() else { throw XCTSkip("EmbeddingGemma 2 isn't on this Mac") }
        let red = try makePhoto("one.png", red: 230, green: 20, blue: 20)
        let blue = try makePhoto("two.png", red: 20, green: 40, blue: 230)
        let engine = VaultSearchEngine(root: root, model: model, requiresMountedVolume: false)
        let items = VaultLibrary.items(in: root)

        let pending = try await engine.pending(items)
        XCTAssertEqual(pending.count, 2)
        for item in pending { try await engine.index(item) }
        await engine.finishIndexing()
        let stillPending = try await engine.pending(items)
        XCTAssertTrue(stillPending.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: engine.workFolder.path))

        let names = Dictionary(uniqueKeysWithValues: items.map { (engine.relativePath(of: $0.url), $0.name) })
        let redFirst = try await engine.search("a solid red square", names: names)
        let blueFirst = try await engine.search("a solid blue square", names: names)
        XCTAssertEqual(redFirst.hits.first?.path, red.lastPathComponent)
        XCTAssertEqual(blueFirst.hits.first?.path, blue.lastPathComponent)
        engine.close()
    }

    func testNothingIsWrittenWhenTheVaultIsNotMounted() async throws {
        let located = EmbeddingModel.Located(text: root.appendingPathComponent("t.gguf"), media: root.appendingPathComponent("m.gguf"))
        let engine = VaultSearchEngine(root: root, model: located)
        do {
            _ = try await engine.pending([])
            XCTFail("The index opened on a folder that isn't the mounted vault")
        } catch {
            XCTAssertTrue(error is VaultSearchError)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: engine.privateFolder.path))
    }

    func testEachEngineHasItsOwnWorkFolderAndClearsOldOnes() async throws {
        let located = EmbeddingModel.Located(text: root.appendingPathComponent("t.gguf"), media: root.appendingPathComponent("m.gguf"))
        let leftover = root.appendingPathComponent(".toolbox/\(VaultSearchEngine.workFolderPrefix)old")
        try FileManager.default.createDirectory(at: leftover, withIntermediateDirectories: true)
        let first = VaultSearchEngine(root: root, model: located, requiresMountedVolume: false)
        let second = VaultSearchEngine(root: root, model: located, requiresMountedVolume: false)
        XCTAssertNotEqual(first.workFolder, second.workFolder)
        _ = try await first.pending([])
        XCTAssertFalse(FileManager.default.fileExists(atPath: leftover.path))
    }

    func testAModelThatWontLoadStopsIndexingWithAReason() async throws {
        _ = try makePhoto("one.png", red: 200, green: 0, blue: 0)
        let broken = root.appendingPathComponent("broken.gguf")
        try Data("not a model".utf8).write(to: broken)
        let engine = VaultSearchEngine(root: root, model: EmbeddingModel.Located(text: broken, media: broken), requiresMountedVolume: false)
        let item = try XCTUnwrap(VaultLibrary.items(in: root).first)
        do {
            try await engine.index(item)
            XCTFail("A broken model indexed a file")
        } catch VaultSearchError.modelUnavailable {
        } catch {
            XCTFail("Expected modelUnavailable, got \(error)")
        }
    }

    func testModelFilesAreFoundOnlyAtTheirExactSize() throws {
        let folder = root.appendingPathComponent("models")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("short".utf8).write(to: folder.appendingPathComponent(EmbeddingModel.text.name))
        try Data("short".utf8).write(to: folder.appendingPathComponent(EmbeddingModel.media.name))
        XCTAssertNil(EmbeddingModel.locate(in: [folder]))
    }

    func testTimesReadLikeAClock() {
        XCTAssertEqual(VaultTime.label(0), "0:00")
        XCTAssertEqual(VaultTime.label(72.9), "1:12")
        XCTAssertEqual(VaultTime.label(3725), "1:02:05")
    }

    func testCopyPCM16HandlesEmptyAndOddByteBuffers() throws {
        var emptyBlock: CMBlockBuffer?
        XCTAssertEqual(CMBlockBufferCreateEmpty(allocator: nil, capacity: 0, flags: 0, blockBufferOut: &emptyBlock), kCMBlockBufferNoErr)
        XCTAssertEqual(MediaPieces.copyPCM16(from: try XCTUnwrap(emptyBlock)), [])

        var bytes: [UInt8] = [0x01, 0x00, 0xFE, 0xFF, 0x7F]
        var oddBlock: CMBlockBuffer?
        let status = bytes.withUnsafeMutableBytes { raw in
            CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: raw.baseAddress, blockLength: raw.count,
                                               blockAllocator: kCFAllocatorNull, customBlockSource: nil,
                                               offsetToData: 0, dataLength: raw.count, flags: 0, blockBufferOut: &oddBlock)
        }
        XCTAssertEqual(status, kCMBlockBufferNoErr)
        XCTAssertEqual(MediaPieces.copyPCM16(from: try XCTUnwrap(oddBlock)), [1, -2])
    }

    func testVaultLookDecodesUnalignedByteSlices() throws {
        let original = VaultLook(frames: [[1, 2, 3, 4], [5, 6, 7, 8]], seconds: [0.25, 1.0], aspect: 1.5)
        let paddedSeconds = Data([0xAA]) + original.encodedSeconds
        let paddedFrames = Data([0xBB]) + original.encodedFrames
        let unalignedSeconds = paddedSeconds.dropFirst()
        let unalignedFrames = paddedFrames.dropFirst()

        let decoded = try XCTUnwrap(VaultLook(aspect: original.aspect, secondsData: unalignedSeconds, framesData: unalignedFrames))
        XCTAssertEqual(decoded, original)
    }

    @MainActor
    func testClosingAfterASearchIsQuickFromTheMainThread() async throws {
        guard let model = EmbeddingModel.locate() else { throw XCTSkip("EmbeddingGemma 2 isn't on this Mac") }
        _ = try makePhoto("one.png", red: 230, green: 20, blue: 20)
        let engine = VaultSearchEngine(root: root, model: model, requiresMountedVolume: false)
        let items = VaultLibrary.items(in: root)
        for item in try await engine.pending(items) { try await engine.index(item) }
        await engine.finishIndexing()
        _ = try await engine.search("red", names: [:])
        let started = Date()
        engine.close()
        XCTAssertLessThan(Date().timeIntervalSince(started), 1, "closing the search engine blocked the main thread")
    }

    @MainActor
    func testSearchingKeepsOnlyVisibleItemsSelectedInARealVault() async throws {
        guard EmbeddingModel.locate() != nil else { throw XCTSkip("EmbeddingGemma 2 isn't on this Mac") }
        let location = VaultLocation(folder: root.appendingPathComponent("vault"))
        try await makeVaultImage(in: location.folder)
        let model = VaultModel(location: location, watchesSystem: false, bounds: VaultDoor.Bounds(lockStep: Self.roomForABusyMac))
        lockAfterTest(model)
        await model.unlock(password: Self.vaultPassword)
        model.finishOpening()
        let red = try makePhoto("red square.png", red: 230, green: 20, blue: 20)
        let blue = try makePhoto("blue square.png", red: 20, green: 40, blue: 230)
        _ = try await VaultMover.move(red, into: model.root)
        _ = try await VaultMover.move(blue, into: model.root)
        model.reload()
        model.retrySearch()
        try await waitUntil(timeout: .seconds(60), "search is ready") { if case .ready = model.searchState { true } else { false } }

        model.selection = Set(model.items.map(\.id))
        model.viewing = model.items.first { $0.name == "blue square.png" }?.id
        model.query = "red"
        try await waitUntil(timeout: .seconds(60), "the search has a result") { model.searchResult != nil }

        XCTAssertEqual(model.displayedItems.map(\.name), ["red square.png"])
        XCTAssertEqual(model.selection, Set(model.displayedItems.map(\.id)))
        XCTAssertNil(model.viewing, "the viewer stayed on an item the search hides")
    }

    func testAVideoWithoutSoundIsIndexedByItsFramesWithTheRealModel() async throws {
        guard let model = EmbeddingModel.locate() else { throw XCTSkip("EmbeddingGemma 2 isn't on this Mac") }
        let video = try await makeVideo("clip.mov", seconds: 4)
        _ = try makePhoto("square.png", red: 20, green: 40, blue: 230)
        let engine = VaultSearchEngine(root: root, model: model, requiresMountedVolume: false)
        let items = VaultLibrary.items(in: root)
        for item in try await engine.pending(items) { try await engine.index(item) }
        let stillPending = try await engine.pending(items)
        XCTAssertTrue(stillPending.isEmpty, "the video was not stored")
        let names = Dictionary(uniqueKeysWithValues: items.map { (engine.relativePath(of: $0.url), $0.name) })
        let result = try await engine.search("a solid red picture", names: names)
        XCTAssertEqual(result.hits.first?.path, video.lastPathComponent)
        engine.close()
    }

    // SQLite raises the 4-byte counter at offset 24 of the file once for every transaction that changes it.
    private func writeCount(of database: URL) throws -> Int {
        let handle = try FileHandle(forReadingFrom: database)
        defer { try? handle.close() }
        try handle.seek(toOffset: 24)
        let counter = try XCTUnwrap(try handle.read(upToCount: 4))
        return counter.reduce(0) { $0 << 8 | Int($1) }
    }

    private func makeVideo(_ name: String, seconds: Int) async throws -> URL {
        try await VaultTestMedia.video(at: root.appendingPathComponent(name), seconds: seconds)
    }

    private func makePhoto(_ name: String, red: UInt8, green: UInt8, blue: UInt8) throws -> URL {
        let url = root.appendingPathComponent(name)
        let side = 512
        var pixels = [UInt8](repeating: 255, count: side * side * 4)
        for y in 0..<side {
            for x in 0..<side where (128..<384).contains(x) && (128..<384).contains(y) {
                let i = (y * side + x) * 4
                pixels[i] = red
                pixels[i + 1] = green
                pixels[i + 2] = blue
            }
        }
        let context = try XCTUnwrap(CGContext(data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try XCTUnwrap(context.makeImage())
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return url
    }
}
