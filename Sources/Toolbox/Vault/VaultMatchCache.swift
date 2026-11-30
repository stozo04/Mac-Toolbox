import Foundation

/// Finds duplicates, in the whole vault or for files being added to it. It remembers each file's digest and look while
/// the vault is open, so a second pass, or the Duplicates view after an add, reads only what is new. A file changed since
/// (same size, new modification date) is read again: a stale digest could call two different files exact copies.
@MainActor
final class VaultMatchCache {
    private var digests: [VaultItem: Data] = [:]
    private var looks: [VaultItem: VaultLook] = [:]
    private var stamps: [VaultItem: Date] = [:]
    private var diskLooks: [String: VaultDistinctPairs.CachedLook]?
    private var forgets = 0
    private let digest: @Sendable (VaultItem) throws -> Data
    private let resembles: @Sendable (VaultLook, VaultLook) -> Bool

    init(digest: @escaping @Sendable (VaultItem) throws -> Data = { try VaultMover.sha256($0.url) },
         resembles: @escaping @Sendable (VaultLook, VaultLook) -> Bool = { $0.resembles($1) }) {
        self.digest = digest
        self.resembles = resembles
    }

    /// Every set of duplicates in the vault. Nil when the task was cancelled or the vault locked meanwhile.
    func groups(in snapshot: [VaultItem], lengths: [VaultItem: Double],
                remembered: VaultDistinctPairs? = nil, vaultRoot: URL? = nil) async -> [VaultDuplicates.Group]? {
        let candidates = VaultDuplicates.lookCandidates(in: snapshot, durations: lengths)
        return await find(in: snapshot, touching: nil, lookCandidates: candidates, lengths: lengths,
                          remembered: remembered, vaultRoot: vaultRoot)
    }

    /// The sets that include one of `incoming`: each with every file the Duplicates view would put in the same set, so
    /// also a vault copy that matches only through another vault copy. Each pass reads around the files found so far,
    /// until no new file joins.
    func matches(for incoming: [VaultItem], in vault: [VaultItem], lengths: [VaultItem: Double],
                 remembered: VaultDistinctPairs? = nil, vaultRoot: URL? = nil) async -> [VaultDuplicates.Group]? {
        let everything = vault + incoming
        var reached = Set(incoming)
        while true {
            let candidates = VaultDuplicates.lookCandidates(in: everything, durations: lengths, near: reached)
            guard let groups = await find(in: everything, touching: reached, lookCandidates: candidates, lengths: lengths,
                                          remembered: remembered, vaultRoot: vaultRoot) else { return nil }
            let grown = reached.union(groups.flatMap(\.copies))
            if grown == reached { return groups.filter { $0.copies.contains(where: incoming.contains) } }
            reached = grown
        }
    }

    func digests(of items: [VaultItem]) async throws -> [Data] {
        forgetChanged(items)
        let forgetsBefore = forgets
        var found: [Data] = []
        for item in items {
            try Task.checkCancellation()
            guard forgets == forgetsBefore else { throw CancellationError() }
            if let known = digests[item] {
                found.append(known)
                continue
            }
            let read = digest
            let value = try await Task.detached(priority: .userInitiated) { try read(item) }.value
            guard !Task.isCancelled, forgets == forgetsBefore else { throw CancellationError() }
            digests[item] = value
            stamp(item)
            found.append(value)
        }
        return found
    }

    func carry(from old: VaultItem, to new: VaultItem) {
        if let digest = digests.removeValue(forKey: old) { digests[new] = digest }
        if let look = looks.removeValue(forKey: old) { looks[new] = look }
        if let date = stamps.removeValue(forKey: old) { stamps[new] = date }
    }

    func remove(_ items: [VaultItem], paths: [String]) {
        for item in items {
            digests.removeValue(forKey: item)
            looks.removeValue(forKey: item)
            stamps.removeValue(forKey: item)
        }
        for path in paths { diskLooks?.removeValue(forKey: path) }
    }

    func forget() {
        forgets += 1
        digests = [:]
        looks = [:]
        stamps = [:]
        diskLooks = nil
    }

    /// `lookCandidates` nil: looks are not compared at all.
    private func find(in items: [VaultItem], touching: Set<VaultItem>?, lookCandidates: [VaultItem]?,
                      lengths: [VaultItem: Double], remembered: VaultDistinctPairs?,
                      vaultRoot: URL?) async -> [VaultDuplicates.Group]? {
        forgetChanged(items)
        let forgetsBefore = forgets
        let present = Set(items)
        let unlooked = (lookCandidates ?? []).filter { looks[$0] == nil }
        hydrateLooksFromDisk(unlooked, remembered: remembered, vaultRoot: vaultRoot)
        let stillUnlooked = unlooked.filter { looks[$0] == nil }
        let newLooks = stillUnlooked.isEmpty ? [:] : await VaultLookReader.looks(of: stillUnlooked, durations: lengths)
        guard !Task.isCancelled, forgets == forgetsBefore else { return nil }
        looks.merge(newLooks) { _, new in new }
        newLooks.keys.forEach(stamp)
        persistLooks(newLooks, remembered: remembered, vaultRoot: vaultRoot)
        let knownLooks = lookCandidates == nil ? [:] : looks.filter { present.contains($0.key) }
        let known = digests.filter { present.contains($0.key) }
        let kept = remembered?.remembered ?? VaultDistinctPairs.Remembered()
        let stop = StopFlag()
        let (groups, found) = await withTaskCancellationHandler {
            await Task.detached(priority: .userInitiated) { [read = digest, resembles] in
                var found = known
                func digestOf(_ item: VaultItem) throws -> Data {
                    if let digest = found[item] { return digest }
                    guard !stop.isSet else { throw CancellationError() }
                    let digest = try read(item)
                    found[item] = digest
                    return digest
                }
                let paired = VaultDuplicates.pairs(in: items, digest: digestOf, durations: lengths, looks: knownLooks,
                                                   touching: touching, resembles: resembles)
                let copiesOf = Dictionary(grouping: found.values, by: { $0 }).mapValues(\.count)
                let wanted = paired.pairs.filter { pair in
                    guard !kept.isEmpty, let a = try? digestOf(pair.first), let b = try? digestOf(pair.second) else { return true }
                    return !kept.hides(a, b, count: copiesOf[a] ?? 2)
                }
                return (VaultDuplicates.groups(joining: wanted, digests: found), found)
            }.value
        } onCancel: { stop.set() }
        guard forgets == forgetsBefore else { return nil }
        for (item, digest) in found where digests[item] != digest {
            digests[item] = digest
            stamp(item)
        }
        return Task.isCancelled ? nil : groups
    }

    private func hydrateLooksFromDisk(_ unlooked: [VaultItem], remembered: VaultDistinctPairs?, vaultRoot: URL?) {
        guard !unlooked.isEmpty, let remembered, let vaultRoot else { return }
        if diskLooks == nil {
            do {
                diskLooks = try remembered.loadLooks()
            } catch {
                VaultLog.failure("Vault look cache failed to load", error)
                diskLooks = [:]
            }
        }
        guard let cached = diskLooks, !cached.isEmpty else { return }
        let rawRoot = vaultRoot.standardizedFileURL.path + "/"
        let resolvedRoot = vaultRoot.resolvingSymlinksInPath().path + "/"
        for item in unlooked {
            guard let path = VaultLibrary.relativePath(of: item.url, rawRoot: rawRoot, resolvedRoot: resolvedRoot),
                  let entry = cached[path], entry.bytes == item.bytes,
                  let modified = Self.modified(item), abs(modified.timeIntervalSince1970 - entry.modified) < 0.001 else { continue }
            looks[item] = entry.look
            stamps[item] = modified
        }
    }

    private func persistLooks(_ newLooks: [VaultItem: VaultLook], remembered: VaultDistinctPairs?, vaultRoot: URL?) {
        guard !newLooks.isEmpty, let remembered, let vaultRoot else { return }
        let rawRoot = vaultRoot.standardizedFileURL.path + "/"
        let resolvedRoot = vaultRoot.resolvingSymlinksInPath().path + "/"
        var entries: [(path: String, bytes: Int64, modified: Double, look: VaultLook)] = []
        for (item, look) in newLooks {
            guard let path = VaultLibrary.relativePath(of: item.url, rawRoot: rawRoot, resolvedRoot: resolvedRoot),
                  let modified = stamps[item] ?? Self.modified(item) else { continue }
            let stamp = modified.timeIntervalSince1970
            entries.append((path, item.bytes, stamp, look))
            diskLooks?[path] = VaultDistinctPairs.CachedLook(bytes: item.bytes, modified: stamp, look: look)
        }
        guard !entries.isEmpty else { return }
        do {
            try remembered.saveLooks(entries)
        } catch {
            VaultLog.failure("Vault look cache failed to save", error)
        }
    }
}

extension VaultMatchCache {
    private func forgetChanged(_ items: [VaultItem]) {
        for item in items where stamps[item] != nil && stamps[item] != Self.modified(item) {
            digests[item] = nil
            looks[item] = nil
            stamps[item] = nil
        }
    }

    private func stamp(_ item: VaultItem) {
        stamps[item] = Self.modified(item)
    }

    private static func modified(_ item: VaultItem) -> Date? {
        // A URL caches the values it read, so a fresh one is asked: the same instance would report the old date.
        (try? URL(fileURLWithPath: item.url.path).resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }
}

private final class StopFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var stopped = false
    var isSet: Bool { lock.withLock { stopped } }
    func set() { lock.withLock { stopped = true } }
}
