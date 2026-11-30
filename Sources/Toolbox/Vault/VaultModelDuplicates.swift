import Foundation

/// Downloads Download Video put in without asking, beside the copies they may duplicate. Every queued download in the
/// set is marked as one, so none is taken for a vault copy; `queuedPaths` close their queue entries, also after a
/// download went to the Trash.
struct VaultDownloadMatch: Equatable {
    let group: VaultComparison.Group
    let queuedPaths: [String]
}

/// The Duplicates view and the downloads waiting for a look: both choose on the comparison screen among copies already
/// in the vault, so an unticked one goes to the vault's Trash.
extension VaultModel {
    private static let duplicatePause: Duration = .milliseconds(400)

    var visibleDuplicateGroups: [VaultDuplicates.Group]? {
        duplicateGroups.map { VaultDuplicates.filtered($0, by: filter) }
    }

    func findDuplicates() {
        duplicateTask?.cancel()
        let generation = openGeneration
        duplicateTask = Task {
            try? await Task.sleep(for: Self.duplicatePause)
            guard !Task.isCancelled else { return }
            let snapshot = items
            let lengths = await lengths(of: snapshot)
            guard !Task.isCancelled, generation == openGeneration else { return }
            guard let groups = await matchCache.groups(in: snapshot, lengths: lengths, remembered: duplicatesStore, vaultRoot: root) else { return }
            duplicateGroups = groups
        }
    }

    /// Walks `groups` on the comparison screen, one set at a time.
    func review(_ groups: [VaultDuplicates.Group]) {
        guard phase == .open, !moves.isRunning, comparison == nil, !groups.isEmpty else { return }
        let shown = groups.map { group in
            VaultComparison.Group(copies: group.copies.map { VaultComparison.Copy(item: $0, place: .vault) }, match: group.match)
        }
        walk(shown, origin: .vault)
    }

    /// Checks the downloads Download Video put in without asking, in the background, so the library can offer to
    /// compare the ones that have a copy already. Downloads with none are done with.
    /// Waits while a comparison is on screen: its sets and queue entries are still being decided.
    func checkDownloads() {
        guard phase == .open || phase == .opening, !isLocking, let store = duplicatesStore else { return }
        guard comparison == nil else {
            downloadCheckWaiting = true
            return
        }
        downloadCheckTask?.cancel()
        let generation = lockCount
        downloadCheckTask = Task {
            let pending: [String]
            do {
                pending = try store.pendingReviews()
            } catch {
                if lockCount == generation, !isLocking { VaultLog.failure("Vault duplicates memory failed", error) }
                return
            }
            guard !pending.isEmpty, !Task.isCancelled, lockCount == generation, !isLocking else { return }
            let lengths = await lengths(of: items)
            guard !Task.isCancelled, lockCount == generation, !isLocking else { return }
            let byPath = VaultLibrary.itemsByRelativePath(items, in: root)
            var found: [VaultDownloadMatch] = []
            var clear: [String] = []
            var queued: [VaultItem.ID: String] = [:]
            var downloads: [(path: String, item: VaultItem)] = []
            for path in pending {
                if let item = byPath[path] {
                    queued[item.id] = path
                    downloads.append((path, item))
                } else {
                    clear.append(path)
                }
            }
            var shown = Set<VaultItem.ID>()
            for (path, downloaded) in downloads where !shown.contains(downloaded.id) {
                guard !Task.isCancelled, lockCount == generation, !isLocking else { return }
                guard let groups = await matchCache.matches(for: [downloaded], in: items.filter { $0 != downloaded },
                                                            lengths: lengths, remembered: duplicatesStore, vaultRoot: root), !groups.isEmpty else {
                    clear.append(path)
                    continue
                }
                for group in groups {
                    let copies = group.copies.map { VaultComparison.Copy(item: $0, place: queued[$0.id] == nil ? .vault : .downloaded) }
                    let downloadsHere = group.copies.filter { queued[$0.id] != nil }
                    shown.formUnion(downloadsHere.map(\.id))
                    found.append(VaultDownloadMatch(group: VaultComparison.Group(copies: copies, match: group.match),
                                                    queuedPaths: downloadsHere.compactMap { queued[$0.id] }))
                }
            }
            guard !Task.isCancelled, lockCount == generation, !isLocking else { return }
            guard comparison == nil else {
                downloadCheckWaiting = true
                return
            }
            finishReviews(clear)
            downloadMatches = found
        }
    }

    func reviewDownloads() {
        guard phase == .open, !moves.isRunning, comparison == nil, !downloadMatches.isEmpty else { return }
        let matches = downloadMatches
        downloadMatches = []
        walk(matches.map(\.group), origin: .downloads) { [weak self] carriedOut in
            guard let self else { return }
            finishReviews(carriedOut.flatMap { matches[$0].queuedPaths })
            downloadMatches = matches.indices.filter { !carriedOut.contains($0) }.map { matches[$0] }
        }
    }

    /// A renamed download keeps its queue entry and its waiting match, so its review still closes once it is done.
    func carryDownloadReview(from item: VaultItem, to renamed: VaultItem, queuedPath: String?) {
        guard let from = queuedPath, let to = VaultLibrary.relativePath(of: renamed.url, in: root) else { return }
        do {
            try duplicatesStore?.movePendingReview(from: from, to: to)
            try duplicatesStore?.moveCachedLook(from: from, to: to)
        } catch {
            VaultLog.failure("Vault duplicates memory failed", error)
        }
        downloadMatches = downloadMatches.map { match in
            let copies = match.group.copies.map { $0.item == item ? VaultComparison.Copy(item: renamed, place: $0.place) : $0 }
            return VaultDownloadMatch(group: VaultComparison.Group(copies: copies, match: match.group.match),
                                      queuedPaths: match.queuedPaths.map { $0 == from ? to : $0 })
        }
    }

    private func finishReviews(_ paths: [String]) {
        guard !paths.isEmpty else { return }
        do {
            try duplicatesStore?.finishReviews(paths)
        } catch {
            VaultLog.failure("Vault duplicates memory failed", error)
        }
    }

    /// Reads digests before items leave the vault, hashing only items whose byte size matches a remembered identical copy.
    func rememberedDigests(of items: [VaultItem]) async -> [VaultItem.ID: String] {
        guard let store = duplicatesStore, !store.remembered.copies.isEmpty else { return [:] }
        let candidates = items.filter { store.remembered.couldMatchKeptCopy(bytes: $0.bytes) }
        guard !candidates.isEmpty else { return [:] }
        var found: [VaultItem.ID: String] = [:]
        for item in candidates {
            do {
                if let digest = try await matchCache.digests(of: [item]).first {
                    let hex = digest.hexString
                    if store.remembered.copies[hex] != nil { found[item.id] = hex }
                }
            } catch is CancellationError {
                return found
            } catch {
                VaultLog.failure("Vault duplicates memory failed", error, file: item.url)
            }
        }
        return found
    }

    /// Removes cached looks for items leaving the vault, and lowers remembered identical-copy counts.
    /// `trashNames`: where each item went in the vault's Trash, for copies that can still be put back.
    func noteCopiesLeft(_ items: [VaultItem], digests: [VaultItem.ID: String], trashNames: [VaultItem.ID: String] = [:]) {
        guard !items.isEmpty else { return }
        let rawRoot = root.standardizedFileURL.path + "/"
        let resolvedRoot = root.resolvingSymlinksInPath().path + "/"
        let paths = items.compactMap { VaultLibrary.relativePath(of: $0.url, rawRoot: rawRoot, resolvedRoot: resolvedRoot) }
        matchCache.remove(items, paths: paths)
        guard let store = duplicatesStore else { return }
        var counts: [String: Int] = [:]
        var trashed: [String: String] = [:]
        var trashedSizes: [String: Int64] = [:]
        for item in items {
            guard let hex = digests[item.id] else { continue }
            counts[hex, default: 0] += 1
            if let name = trashNames[item.id] {
                trashed[name] = hex
                trashedSizes[name] = item.bytes
            }
        }
        if !counts.isEmpty {
            do {
                try store.lowerKeptCopies(by: counts)
                try store.noteTrashed(trashed, sizesByName: trashedSizes)
            } catch {
                VaultLog.failure("Vault duplicates memory failed", error)
            }
        }
        do {
            try store.removeCachedLooks(at: paths)
        } catch {
            VaultLog.failure("Vault duplicates memory failed", error)
        }
    }

    func settleTrashedCopies(names: Set<String>, putBack: Bool) {
        do {
            try duplicatesStore?.settleTrashed(names: names, putBack: putBack)
        } catch {
            VaultLog.failure("Vault duplicates memory failed", error)
        }
    }

    /// Runs as the vault's move (`moves.task`), so a lock or quit waits for a choice being carried out before it ejects,
    /// and no add starts while the comparison is on screen.
    private func walk(_ groups: [VaultComparison.Group], origin: VaultComparison.Origin,
                      whenDone: @escaping @MainActor (_ carriedOut: Set<Int>) async -> Void = { _ in }) {
        let comparison = VaultComparison(origin: origin) { [weak self] in await self?.playableURL(for: $0) ?? $0.url }
        self.comparison = comparison
        let generation = lockCount
        moves.task = Task {
            var trashed = 0
            var carriedOut = Set<Int>()
            for (number, group) in groups.enumerated() {
                guard lockCount == generation, phase == .open, !isLocking, !Task.isCancelled else { break }
                let present = group.copies.filter { FileManager.default.fileExists(atPath: $0.item.url.path) }
                guard present.count > 1 else {
                    carriedOut.insert(number)
                    continue
                }
                let current = VaultComparison.Group(copies: present, match: group.match)
                guard case .keep(let kept) = await comparison.choose(current, number: number + 1, of: groups.count),
                      lockCount == generation, phase == .open, !isLocking, !Task.isCancelled else { break }
                let outcome = await carryOut(kept, on: current, generation: generation)
                trashed += outcome.trashed
                if outcome.done { carriedOut.insert(number) }
            }
            comparison.end()
            await comparison.waitForLoad()
            if lockCount == generation, !isLocking {
                await whenDone(carriedOut)
                if trashed > 0 { notice = trashed == 1 ? "1 copy moved to the vault's Trash." : "\(trashed) copies moved to the vault's Trash." }
                if mode == .duplicates { findDuplicates() }
                moves.end()
            }
            close(comparison)
        }
    }

    /// Takes the screen down and runs a download check that waited for it, whichever review it was.
    func close(_ shown: VaultComparison) {
        guard comparison === shown else { return }
        comparison = nil
        guard downloadCheckWaiting, phase == .open, !isLocking else { return }
        downloadCheckWaiting = false
        checkDownloads()
    }

    /// How many copies went to the Trash, and whether the whole choice was carried out.
    private func carryOut(_ kept: Set<VaultItem.ID>, on group: VaultComparison.Group, generation: Int) async -> (trashed: Int, done: Bool) {
        let copies = group.copies.map(\.item)
        guard VaultDuplicates.isStillIntact(copies) else {
            message = "These copies changed since they were compared. Look again before choosing."
            return (0, false)
        }
        if kept.count == copies.count {
            await rememberKeptTogether(copies)
            return (0, lockCount == generation && !isLocking && !Task.isCancelled)
        }
        guard lockCount == generation, !isLocking, !Task.isCancelled else { return (0, false) }
        guard copies.contains(where: { kept.contains($0.id) }) else { return (0, false) }
        let unwanted = copies.filter { !kept.contains($0.id) }
        let trashed = await moveToTrash(unwanted).count
        return (trashed, trashed == unwanted.count)
    }
}
