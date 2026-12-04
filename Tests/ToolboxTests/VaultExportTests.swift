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
        model.message = "An older message"

        await model.lock()

        XCTAssertFalse(model.disk.isOpen)
        XCTAssertNil(model.exporter.status)
        XCTAssertNil(model.exporter.task)
        XCTAssertEqual(model.message, VaultNotices.downloadStoppedByLock)
        model.saveCopy(of: item, to: saved)
        XCTAssertNil(model.exporter.task, "a locked vault started a download")
    }

    func testADownloadThatFinishesAsTheVaultLocksIsStillReported() async throws {
        let (model, item) = try await makeOpenVaultWithPhoto()
        let started = Locked(false)
        model.exporter.copy = { _, _ in
            started.set(true)
            await AsyncGate.waitUntilCancelled()
        }
        model.saveCopy(of: item, to: saved)
        try await waitUntil("the download started") { started.value }
        model.message = "An older message"

        await model.lock()

        XCTAssertEqual(model.exporter.status, .saved(saved))
        XCTAssertEqual(model.message, "An older message")
    }

    func testLockingClosesTheSaveWindow() async throws {
        let (model, item) = try await makeOpenVaultWithPhoto()
        let windows = SaveWindows(for: model)
        model.download(item)
        XCTAssertNotNil(model.exporter.saveWindow)

        await model.lock()

        XCTAssertEqual(windows.closed, [item.id])
        XCTAssertNil(model.exporter.saveWindow)
        try XCTUnwrap(windows.answers[item.id])(saved)
        XCTAssertNil(model.exporter.task, "a save window that closed with the vault still started a download")
    }

    func testDownloadingAnotherItemReplacesTheSaveWindow() async throws {
        let (model, first) = try await makeOpenVaultWithPhoto()
        _ = try VaultTestMedia.uniquePhoto(at: model.root.appendingPathComponent("second.png"))
        model.reload()
        let second = try XCTUnwrap(model.items.first { $0.id != first.id })
        let windows = SaveWindows(for: model)

        model.download(first)
        model.download(first)
        XCTAssertEqual(windows.opened, [first.id])
        model.download(second)
        XCTAssertEqual(windows.closed, [first.id])
        XCTAssertEqual(windows.opened, [first.id, second.id])

        try XCTUnwrap(windows.answers[first.id])(nil)
        try XCTUnwrap(windows.answers[second.id])(saved)
        await model.exporter.task?.value
        XCTAssertEqual(try Data(contentsOf: saved), try Data(contentsOf: second.url))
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

/// Stands in for the Mac's save window, so a test never opens one.
@MainActor
private final class SaveWindows {
    private(set) var opened: [VaultItem.ID] = []
    private(set) var closed: [VaultItem.ID] = []
    private(set) var answers: [VaultItem.ID: (URL?) -> Void] = [:]

    init(for model: VaultModel) {
        model.exporter.openSaveWindow = { [self] item, chosen in
            opened.append(item.id)
            answers[item.id] = chosen
            return VaultSaveWindow(item: item.id, bringForward: {}, close: { [self] in closed.append(item.id) })
        }
    }
}
