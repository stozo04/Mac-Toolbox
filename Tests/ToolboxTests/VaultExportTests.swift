import XCTest
@testable import Toolbox

@MainActor
final class VaultExportTests: XCTestCase {
    private var dir: URL!
    private var saved: URL { dir.appendingPathComponent("Downloads/My photo.png") }

    override func setUp() async throws {
        dir = try makeVaultTestFolder("export")
        try FileManager.default.createDirectory(at: saved.deletingLastPathComponent(), withIntermediateDirectories: true)
    }

    func testSavesAnExactCopyAndKeepsTheOriginal() async throws {
        let photo = try VaultTestMedia.uniquePhoto(at: dir.appendingPathComponent("photo.png"))
        let before = try Data(contentsOf: photo)

        try await VaultExport.copy(photo, to: saved)

        XCTAssertEqual(try Data(contentsOf: saved), before)
        XCTAssertEqual(try Data(contentsOf: photo), before)
        XCTAssertEqual(try modified(saved).timeIntervalSince1970, try modified(photo).timeIntervalSince1970, accuracy: 0.01)
    }

    func testReplacesTheFileTheSaveWindowAskedAbout() async throws {
        let photo = try VaultTestMedia.uniquePhoto(at: dir.appendingPathComponent("photo.png"))
        try Data("older".utf8).write(to: saved)

        try await VaultExport.copy(photo, to: saved)

        XCTAssertEqual(try Data(contentsOf: saved), try Data(contentsOf: photo))
        XCTAssertEqual(try savedFiles(), [saved.lastPathComponent])
    }

    func testACancelledDownloadLeavesNothingAndKeepsTheFileItWouldReplace() async throws {
        let photo = try VaultTestMedia.uniquePhoto(at: dir.appendingPathComponent("photo.png"))
        try Data("older".utf8).write(to: saved)
        let destination = saved
        let copying = Task {
            await AsyncGate.waitUntilCancelled()
            try await VaultExport.copy(photo, to: destination)
        }
        copying.cancel()

        let result = await copying.result

        XCTAssertThrowsError(try result.get()) { XCTAssertTrue($0 is CancellationError, "\($0)") }
        XCTAssertEqual(try Data(contentsOf: saved), Data("older".utf8))
        XCTAssertEqual(try savedFiles(), [saved.lastPathComponent])
    }

    func testDownloadsFromARealVaultAndRefusesAFolderInsideIt() async throws {
        let (model, item) = try await makeOpenVaultWithPhoto()

        model.saveCopy(of: item, to: model.root.appendingPathComponent("again.png"))
        XCTAssertEqual(model.exporter.status, .failed(VaultExportError.insideVault.localizedDescription))

        model.saveCopy(of: item, to: saved)
        await model.exporter.task?.value

        XCTAssertEqual(model.exporter.status, .saved(saved))
        XCTAssertEqual(try Data(contentsOf: saved), try Data(contentsOf: item.url))
        XCTAssertEqual(model.items.map(\.id), [item.id])
    }

    func testLockingStopsADownloadSaysSoAndClosesTheVault() async throws {
        let (model, item) = try await makeOpenVaultWithPhoto()
        let started = Locked(false)
        model.exporter.copy = { _, _ in
            started.set(true)
            await AsyncGate.waitUntilCancelled()
            throw CancellationError()
        }
        model.saveCopy(of: item, to: saved)
        try await waitUntil("the download started") { started.value }

        await model.lock()

        XCTAssertFalse(model.disk.isOpen)
        XCTAssertNil(model.exporter.status)
        XCTAssertNil(model.exporter.task)
        XCTAssertEqual(model.message, VaultNotices.downloadStoppedByLock)
        model.saveCopy(of: item, to: saved)
        XCTAssertNil(model.exporter.task, "a locked vault started a download")
    }

    func testLockingClosesTheSaveWindow() async throws {
        let (model, item) = try await makeOpenVaultWithPhoto()
        model.download(item)
        XCTAssertNotNil(model.exporter.panel)

        await model.lock()

        try await waitUntil("the save window closed") { model.exporter.panel == nil }
        XCTAssertNil(model.exporter.task)
    }

    func testAFailedDownloadSaysWhy() async throws {
        let (model, item) = try await makeOpenVaultWithPhoto()
        try FileManager.default.removeItem(at: item.url)

        model.saveCopy(of: item, to: saved)
        await model.exporter.task?.value

        guard case .failed = model.exporter.status else { return XCTFail("\(String(describing: model.exporter.status))") }
        XCTAssertEqual(try savedFiles(), [])
    }

    private func makeOpenVaultWithPhoto() async throws -> (VaultModel, VaultItem) {
        let model = VaultModel(location: VaultLocation(folder: dir.appendingPathComponent("vault")), watchesSystem: false,
                               anotherCopyIsRunning: { false })
        lockAfterTest(model)
        await model.create(password: Self.vaultPassword, confirmation: Self.vaultPassword)
        model.finishOpening()
        XCTAssertEqual(model.phase, .open, model.message ?? "")
        _ = try VaultTestMedia.uniquePhoto(at: model.root.appendingPathComponent("photo.png"))
        model.reload()
        return (model, try XCTUnwrap(model.items.first))
    }

    private func savedFiles() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: saved.deletingLastPathComponent().path)
    }

    private func modified(_ url: URL) throws -> Date {
        try XCTUnwrap(FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date)
    }
}
