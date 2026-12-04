import Foundation
import Observation

/// The one download out of the vault that can run at a time: the save window, the copy and how it went.
@MainActor
@Observable
final class VaultExporter {
    enum Status: Equatable {
        case saving
        case saved(URL)
        case failed(String)
    }

    private(set) var status: Status?
    @ObservationIgnored private(set) var task: Task<Void, Never>?
    @ObservationIgnored private(set) var saveWindow: VaultSaveWindow?
    @ObservationIgnored private var saveWindowID: UUID?
    @ObservationIgnored var openSaveWindow = VaultSaveWindow.open
    @ObservationIgnored private var stoppedByLock = false
    @ObservationIgnored var copy: @Sendable (_ file: URL, _ destination: URL) async throws -> Void = { try await VaultExport.copy($0, to: $1) }

    /// One save window at a time, always for the item last asked for.
    func chooseDestination(for item: VaultItem, then save: @escaping (URL) -> Void) {
        if let saveWindow, saveWindow.item == item.id { return saveWindow.bringForward() }
        saveWindow?.close()
        let id = UUID()
        saveWindow = openSaveWindow(item) { [weak self] destination in
            guard let self, saveWindowID == id else { return }
            saveWindow = nil
            if let destination { save(destination) }
        }
        saveWindowID = id
    }

    func save(_ file: URL, to destination: URL, interruptedByLock: @escaping () -> Void) {
        guard task == nil else { return }
        status = .saving
        stoppedByLock = false
        task = Task {
            do {
                try await copy(file, destination)
                status = stoppedByLock ? nil : .saved(destination)
            } catch {
                status = nil
                if stoppedByLock {
                    interruptedByLock()
                } else if !(error is CancellationError) {
                    fail(error, file: file, destination: destination)
                }
            }
            task = nil
        }
    }

    func refuse(_ error: Error) { status = .failed(error.localizedDescription) }

    func cancel() { task?.cancel() }

    func dismissStatus() {
        if status != .saving { status = nil }
    }

    /// The save window names a vault file, so it closes with the vault.
    func stopForLock() {
        saveWindow?.close()
        saveWindow = nil
        saveWindowID = nil
        stoppedByLock = true
        task?.cancel()
        status = nil
    }

    private func fail(_ error: Error, file: URL, destination: URL) {
        status = .failed(error.localizedDescription)
        let details = VaultLog.details(error, file: file).mapValues { VaultLog.hideName(of: destination, in: $0) }
        Log.error("Downloading from the vault failed", category: VaultLog.category, details)
    }
}

extension VaultModel {
    func download(_ item: VaultItem) {
        guard phase == .open, !isLocking, exporter.task == nil else { return }
        exporter.chooseDestination(for: item) { [weak self] in self?.saveCopy(of: item, to: $0) }
    }

    /// An older message makes way, so the notice that the download stopped is seen. One the lock itself leaves is kept.
    func stopDownloadForLock() {
        if exporter.task != nil { message = nil }
        exporter.stopForLock()
    }

    func saveCopy(of item: VaultItem, to destination: URL) {
        guard phase == .open, !isLocking, !lockIfClosedFromOutside() else { return }
        guard VaultLibrary.relativePath(of: destination, in: root) == nil else { return exporter.refuse(VaultExportError.insideVault) }
        exporter.save(item.url, to: destination) { [weak self] in
            guard let self, message == nil else { return }
            message = VaultNotices.downloadStoppedByLock
        }
    }
}
