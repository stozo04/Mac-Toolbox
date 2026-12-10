import AppKit

extension VaultModel {
    enum Phase: Equatable { case setup, locked, opening, open }

    enum Mode: String, CaseIterable, Identifiable {
        case library, duplicates

        var id: Self { self }
        var title: String { self == .library ? "Library" : "Duplicates" }
    }

    enum SearchState: Equatable {
        case off
        case needsModel
        case downloading(Double)
        case indexing(done: Int, total: Int)
        case ready(unreadable: Int)
        case failed(String)
    }

    struct MoveProgress: Equatable {
        var done: Int
        var total: Int
    }

    func volumeDidUnmount(_ volume: URL?) {
        guard volume?.resolvingSymlinksInPath().path == root.resolvingSymlinksInPath().path else { return }
        lockIfClosedFromOutside()
    }

    func addDebugFiles() {
        #if DEBUG
        let arguments = CommandLine.arguments
        guard let flag = arguments.firstIndex(of: "--vault-debug-add"), flag + 1 < arguments.count else { return }
        let folder = URL(fileURLWithPath: arguments[flag + 1], isDirectory: true)
        add([folder])
        #endif
    }

    func watchSystem() -> [NSObjectProtocol] {
        var observers: [NSObjectProtocol] = []
        let workspace = NSWorkspace.shared.notificationCenter
        // Delivered with queue: nil so sleep waits for lockBeforeSleep and the callback runs outside
        // DispatchQueue.main, letting waitForOwnOpenFilesBeforeSleep drain AVFoundation's main-queue cleanup.
        observers.append(workspace.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: nil) { [weak self] _ in
            let lock = { MainActor.assumeIsolated { self?.lockBeforeSleep() } }
            if Thread.isMainThread { lock() } else { DispatchQueue.main.sync(execute: lock) }
        })
        observers.append(DistributedNotificationCenter.default().addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.lockBecauseTheScreenLocked() }
        })
        quitGuard.prepare(in: .shared)
        observers.append(workspace.addObserver(forName: NSWorkspace.didUnmountNotification, object: nil, queue: .main) { [weak self] note in
            let volume = note.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL
            MainActor.assumeIsolated { self?.volumeDidUnmount(volume) }
        })
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { _ = self?.lockIfClosedFromOutside() }
        })
        return observers
    }

    func changePassword(current: String, new: String, confirmation: String) async -> Bool {
        do {
            try VaultDisk.validateNewPassword(new, confirmation: confirmation)
            let refusal = await door.changePassword(from: current, to: new)
            quitGuard.forgetRefusal()
            if let refusal { throw refusal }
            Log.info("Vault password changed", category: VaultLog.category)
            if passwordKeeper.hasPassword { rememberForTouchID(new) }
            return true
        } catch {
            message = error.localizedDescription
            if !VaultNotices.isUserMistake(error) { VaultLog.failure("Vault password change failed", error) }
            return false
        }
    }

    func releasePlayer() {
        autoreleasepool {
            releasePlayerView?()
            releasePlayerView = nil
            player?.currentItem?.asset.cancelLoading()
            player?.pause()
            player?.replaceCurrentItem(with: nil)
            player = nil
        }
    }

    /// While AppKit waits for a delayed quit reply it runs the main loop in `NSModalPanelRunLoopMode`,
    /// which holds back AVFoundation's default-mode cleanup that closes a video's file descriptor.
    func waitForOwnOpenFilesToClose() async {
        guard door.bounds.openFileRelease > 0, disk.hasOpenFileInThisProcess else { return }
        let deadline = ContinuousClock.now + .seconds(door.bounds.openFileRelease)
        while !Task.isCancelled, disk.hasOpenFileInThisProcess, ContinuousClock.now < deadline {
            autoreleasepool { _ = RunLoop.main.run(mode: .default, before: Date()) }
            guard disk.hasOpenFileInThisProcess else { break }
            try? await Task.sleep(for: .milliseconds(25))
        }
    }

    /// Runs the main run loop in `.default` mode while this process still holds a file on the vault,
    /// returning how long it waited so `lockBeforeSleep` stays within `door.bounds.lock`.
    func waitForOwnOpenFilesBeforeSleep() -> TimeInterval {
        guard door.bounds.openFileRelease > 0, disk.hasOpenFileInThisProcess else { return 0 }
        let started = ContinuousClock.now
        let deadline = started + .seconds(door.bounds.openFileRelease)
        while disk.hasOpenFileInThisProcess, ContinuousClock.now < deadline {
            autoreleasepool { _ = RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.025)) }
        }
        let elapsed = ContinuousClock.now - started
        return Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
    }

    func rememberForTouchID(_ password: String) {
        guard usesTouchID else { return passwordKeeper.forget() }
        do {
            try passwordKeeper.save(password)
        } catch {
            usesTouchID = false
            passwordKeeper.forget()
            VaultLog.failure("Saving the vault password for Touch ID failed", error)
        }
    }
}
