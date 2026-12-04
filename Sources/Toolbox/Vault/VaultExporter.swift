import AppKit
import Observation
import UniformTypeIdentifiers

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
    @ObservationIgnored private(set) var panel: NSSavePanel?
    @ObservationIgnored private var stoppedByLock = false
    @ObservationIgnored var copy: @Sendable (_ file: URL, _ destination: URL) async throws -> Void = { try await VaultExport.copy($0, to: $1) }

    /// A window of its own, not a sheet or a modal one: macOS won't quit an app while either is open, and quitting must lock the vault.
    func chooseDestination(for item: VaultItem, then save: @escaping (URL) -> Void) {
        if let panel { return panel.makeKeyAndOrderFront(nil) }
        let panel = NSSavePanel()
        panel.title = "Download"
        panel.message = "Saves a copy. The original stays in the vault."
        panel.nameFieldStringValue = item.name
        panel.allowedContentTypes = UTType(filenameExtension: item.url.pathExtension).map { [$0] } ?? []
        panel.isExtensionHidden = false
        panel.showsTagField = false
        self.panel = panel
        let window = NSApp?.windows.first { $0.isVisible && $0.canBecomeMain }
        panel.begin { [weak self] response in
            self?.panel = nil
            if response == .OK, let destination = panel.url { save(destination) }
        }
        center(panel, over: window)
    }

    /// macOS opens it where it was last, which can be another display.
    private func center(_ panel: NSSavePanel, over window: NSWindow?) {
        guard let window else { return }
        panel.setFrameOrigin(NSPoint(x: window.frame.midX - panel.frame.width / 2, y: window.frame.midY - panel.frame.height / 2))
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
        panel?.cancel(nil)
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

    func saveCopy(of item: VaultItem, to destination: URL) {
        guard phase == .open, !isLocking, !lockIfClosedFromOutside() else { return }
        guard VaultLibrary.relativePath(of: destination, in: root) == nil else { return exporter.refuse(VaultExportError.insideVault) }
        exporter.save(item.url, to: destination) { [weak self] in
            guard let self, message == nil else { return }
            message = VaultNotices.downloadStoppedByLock
        }
    }
}
