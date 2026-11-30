import Foundation

/// What one add did with the files that had a copy in the vault already.
struct VaultAddTally: Equatable {
    var added = 0
    var replaced = 0
    var keptAsTheyWere = 0
    var keptBoth = 0
    var reviewed: Bool { replaced + keptAsTheyWere + keptBoth > 0 }

    var summary: String {
        "\(added) added, \(replaced) replaced with a better copy, \(keptAsTheyWere) kept as they were, \(keptBoth) kept both"
    }
}

extension VaultModel {
    /// Checks the files for copies already in the vault, moves in the ones without, then asks about each set of copies.
    func add(_ urls: [URL]) {
        guard phase == .open, !isLocking else { return }
        guard !moves.isRunning else {
            message = VaultMoveError.busy.localizedDescription
            return
        }
        let files = VaultMover.expand(urls)
        guard !files.isEmpty else { return }
        moveFailures = []
        let id = moves.begin(files)
        guard !lockIfClosedFromOutside() else { return }
        moves.task = Task {
            var tally = VaultAddTally()
            isCheckingForDuplicates = true
            let groups = await duplicatesOfIncoming(files)
            isCheckingForDuplicates = false
            guard moves.isCurrent(id) else { return }
            let matched = Set(groups.flatMap(\.copies).map(\.url)).intersection(files)
            moves.setAside(files.filter(matched.contains))
            for file in files where !matched.contains(file) {
                if Task.isCancelled || !disk.isOpen { break }
                if await moveOne(file, id: id) != nil { tally.added += 1 }
                guard moves.isCurrent(id) else { break }
            }
            if !Task.isCancelled, disk.isOpen, moves.isCurrent(id) {
                await review(groups, incoming: matched, id: id, tally: &tally)
            }
            Log.info("Moved into vault", category: VaultLog.category,
                     ["count": String(files.count), "failed": String(moveFailures.count), "reviewed": String(groups.count)])
            guard moves.isCurrent(id), !lockIfClosedFromOutside() else { return }
            if tally.reviewed { notice = tally.summary }
            if !isLocking { reload() }
            refreshIndex()
            moves.end()
        }
    }

    /// Moves one file in and shows it. Nil when it is not in the vault; a copy whose original couldn't be deleted is in.
    @discardableResult
    func moveOne(_ file: URL, id: UUID) async -> URL? {
        guard moves.isCurrent(id), !Task.isCancelled, !isLocking, disk.isOpen else { return nil }
        moves.takeUp(file)
        var inside: URL?
        do {
            let moved = try await moveFile(file, root)
            inside = moved
            if moves.isCurrent(id) { showMovedIn(moved) } else { correctReportIfMovedAfterAll(file) }
        } catch {
            guard moves.isCurrent(id) else { return nil }
            moveFailures.append(VaultMoveFailure(name: file.lastPathComponent, reason: error.localizedDescription))
            if VaultNotices.isUnexpected(error) { VaultLog.failure("Vault move failed", error, file: file) }
            if case VaultMoveError.originalKept(_, let copy) = error { inside = copy }
        }
        if moves.isCurrent(id) { moves.settled(file) }
        return inside
    }

    private func duplicatesOfIncoming(_ files: [URL]) async -> [VaultDuplicates.Group] {
        var incoming: [VaultItem] = []
        for file in files where (try? VaultMover.check(file, vaultRoot: root)) != nil {
            if Task.isCancelled { return [] }
            guard await VaultMover.opens(file), let item = VaultLibrary.item(at: file) else { continue }
            incoming.append(item)
        }
        guard !incoming.isEmpty else { return [] }
        let vault = items
        let lengths = await lengths(of: vault + incoming)
        guard !Task.isCancelled, !isLocking else { return [] }
        let groups = await matchCache.matches(for: incoming, in: vault, lengths: lengths, remembered: duplicatesStore, vaultRoot: root)
        return groups ?? []
    }

    private func review(_ groups: [VaultDuplicates.Group], incoming: Set<URL>, id: UUID, tally: inout VaultAddTally) async {
        let comparison = VaultComparison(origin: .adding) { [weak self] in await self?.playableURL(for: $0) ?? $0.url }
        self.comparison = comparison
        for (number, group) in groups.enumerated() {
            guard moves.isCurrent(id), !Task.isCancelled, !isLocking, disk.isOpen else { break }
            let present = group.copies.filter { FileManager.default.fileExists(atPath: $0.url.path) }
            let copies = present.filter { !incoming.contains($0.url) }.map { VaultComparison.Copy(item: $0, place: .vault) }
                + present.filter { incoming.contains($0.url) }.map { VaultComparison.Copy(item: $0, place: .incoming) }
            let arriving = copies.filter(\.isIncoming)
            guard !arriving.isEmpty else { continue }
            guard copies.count > 1 else {
                for copy in arriving {
                    guard moves.isCurrent(id), !Task.isCancelled, !isLocking, disk.isOpen else { break }
                    if await moveOne(copy.item.url, id: id) != nil { tally.added += 1 }
                }
                continue
            }
            let shown = VaultComparison.Group(copies: copies, match: group.match)
            guard case .keep(let kept) = await comparison.choose(shown, number: number + 1, of: groups.count),
                  moves.isCurrent(id), !Task.isCancelled, !isLocking, disk.isOpen else { break }
            await carryOut(kept, on: shown, id: id, tally: &tally)
        }
        comparison.end()
        await comparison.waitForLoad()
        close(comparison)
    }

    private func carryOut(_ kept: Set<VaultItem.ID>, on group: VaultComparison.Group, id: UUID,
                          tally: inout VaultAddTally) async {
        guard VaultDuplicates.isStillIntact(group.copies.map(\.item)) else {
            message = "These copies changed since they were compared. The new one was left where it was."
            group.copies.filter(\.isIncoming).forEach { moves.settled($0.item.url) }
            return
        }
        let keepsAll = kept.count == group.copies.count
        // Read before the moves, from where the files are now; only the copies that end up inside are remembered.
        let keptHashes = keepsAll ? await keptDigests(of: group.copies.map(\.item)) : nil
        if keepsAll { guard moves.isCurrent(id), !Task.isCancelled, !isLocking, disk.isOpen else { return } }
        var keptInside = group.copies.contains { !$0.isIncoming && kept.contains($0.id) }
        var arrived = 0
        var inside = Set(group.copies.filter { !$0.isIncoming }.map(\.id))
        for copy in group.copies where copy.isIncoming {
            guard moves.isCurrent(id), !Task.isCancelled, !isLocking, disk.isOpen else { break }
            guard kept.contains(copy.id) else {
                moves.settled(copy.item.url)
                tally.keptAsTheyWere += 1
                continue
            }
            if await moveOne(copy.item.url, id: id) != nil {
                keptInside = true
                arrived += 1
                inside.insert(copy.id)
            }
        }
        if let keptHashes {
            let remembered = zip(group.copies, keptHashes).filter { inside.contains($0.0.id) }
            if remembered.count > 1 { remember(remembered.map(\.1), sizes: remembered.map(\.0.item.bytes)) }
        }
        guard moves.isCurrent(id), !Task.isCancelled, !isLocking, disk.isOpen else { return }
        let unwanted = group.copies.filter { !$0.isIncoming && !kept.contains($0.id) }.map(\.item)
        let trashed = keptInside && !unwanted.isEmpty ? await moveToTrash(unwanted) : []
        if !group.copies.contains(where: { !$0.isIncoming }) {
            tally.added += arrived
        } else if trashed.isEmpty {
            tally.keptBoth += arrived
        } else {
            tally.replaced += arrived
        }
    }

    func rememberKeptTogether(_ copies: [VaultItem]) async {
        guard let hashes = await keptDigests(of: copies) else { return }
        remember(hashes, sizes: copies.map(\.bytes))
    }

    /// Nil when they couldn't be read (the person is told) or the vault locked meanwhile.
    private func keptDigests(of copies: [VaultItem]) async -> [Data]? {
        let generation = lockCount
        let hashes: [Data]
        do {
            hashes = try await matchCache.digests(of: copies)
        } catch is CancellationError {
            return nil
        } catch {
            guard lockCount == generation, !isLocking, !Task.isCancelled else { return nil }
            VaultLog.failure("Vault duplicates memory failed", error)
            message = "Kept them all, but the vault couldn't remember this choice, so they may be suggested again."
            return nil
        }
        guard lockCount == generation, !isLocking, !Task.isCancelled else { return nil }
        return hashes
    }

    private func remember(_ hashes: [Data], sizes: [Int64]) {
        guard phase == .open, !isLocking else { return }
        guard let store = duplicatesStore else {
            Log.error("Vault duplicates memory unavailable", category: VaultLog.category)
            message = "Kept them all, but the vault couldn't remember this choice, so they may be suggested again."
            return
        }
        do {
            try store.keepTogether(hashes, sizes: sizes)
        } catch {
            VaultLog.failure("Vault duplicates memory failed", error)
            message = "Kept them all, but the vault couldn't remember this choice, so they may be suggested again."
        }
    }
}
