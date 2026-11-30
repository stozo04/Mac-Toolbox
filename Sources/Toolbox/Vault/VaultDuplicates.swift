import Foundation

enum VaultDuplicates {
    enum Match: Comparable { case exact, likely }

    struct Group: Identifiable, Equatable {
        let copies: [VaultItem]
        var match: Match = .exact

        var id: String { copies.map(\.id).joined(separator: "|") }
        var bytesEach: Int64 { copies.first?.bytes ?? 0 }
        var totalBytes: Int64 { copies.reduce(0) { $0 + $1.bytes } }
        var extraBytes: Int64 { totalBytes - (copies.map(\.bytes).max() ?? 0) }
        var kind: VaultItem.Kind? { copies.first?.kind }
    }

    /// Two files one of the link rules says are the same.
    struct Pair: Hashable {
        let first: VaultItem
        let second: VaultItem
        let match: Match
    }

    static let sameIDLengthTolerance = 2.0
    static let sameLookLengthTolerance = 1.5

    static func groups(in items: [VaultItem], digest: (VaultItem) throws -> Data,
                       durations: [VaultItem: Double] = [:], looks: [VaultItem: VaultLook] = [:]) -> [Group] {
        let found = pairs(in: items, digest: digest, durations: durations, looks: looks)
        return groups(joining: found.pairs, digests: found.digests)
    }

    /// Every pair the rules find. With `touching`, only pairs that include one of those files are compared or returned,
    /// and only the files that could pair with one of them are hashed.
    static func pairs(in items: [VaultItem], digest: (VaultItem) throws -> Data, durations: [VaultItem: Double] = [:],
                      looks: [VaultItem: VaultLook] = [:], touching: Set<VaultItem>? = nil,
                      resembles: (VaultLook, VaultLook) -> Bool = { $0.resembles($1) }) -> (pairs: [Pair], digests: [VaultItem: Data]) {
        let usable = items.filter { $0.bytes > 0 }
        let digests = exactDigests(of: usable, touching: touching, digest: digest)
        var found = exactPairs(usable, digests: digests, touching: touching)
        found += samePostIDPairs(usable, durations: durations, touching: touching)
        found += sameLookPairs(usable, durations: durations, looks: looks, touching: touching, resembles: resembles)
        var seen = Set<Set<VaultItem>>()
        let unique = found.filter { seen.insert([$0.first, $0.second]).inserted }
        return (unique, digests)
    }

    /// Joins pairs into sets: two pairs that share a file are one set.
    static func groups(joining pairs: [Pair], digests: [VaultItem: Data]) -> [Group] {
        let members = Array(Set(pairs.flatMap { [$0.first, $0.second] }))
        let index = Dictionary(uniqueKeysWithValues: members.enumerated().map { ($1, $0) })
        var links = Links(count: members.count)
        for pair in pairs {
            if let a = index[pair.first], let b = index[pair.second] { links.join(a, b) }
        }
        let groups = links.clusters().filter { $0.count > 1 }.map { indexes in
            let copies = indexes.map { members[$0] }.sorted(by: isOlder)
            return Group(copies: copies, match: isExact(copies, digests: digests) ? .exact : .likely)
        }
        return groups.sorted {
            if $0.match != $1.match { return $0.match < $1.match }
            return $0.extraBytes != $1.extraBytes ? $0.extraBytes > $1.extraBytes : $0.id < $1.id
        }
    }

    static func lookCandidates(in items: [VaultItem], durations: [VaultItem: Double],
                               near anchors: Set<VaultItem>? = nil) -> [VaultItem] {
        let wantsImages = anchors.map { $0.contains { $0.kind == .image } } ?? true
        let images = wantsImages ? items.filter { $0.kind == .image && $0.bytes > 0 } : []
        let timed = items.compactMap { item -> (item: VaultItem, seconds: Double)? in
            guard item.kind == .video, item.bytes > 0, let seconds = durations[item] else { return nil }
            return (item, seconds)
        }.sorted { $0.seconds < $1.seconds }
        var wanted = Set<VaultItem>()
        if let anchors {
            let anchorLengths = timed.filter { anchors.contains($0.item) }.map(\.seconds)
            for entry in timed where anchorLengths.contains(where: { abs($0 - entry.seconds) <= sameLookLengthTolerance }) {
                wanted.insert(entry.item)
            }
        } else {
            for (a, b) in zip(timed, timed.dropFirst()) where b.seconds - a.seconds <= sameLookLengthTolerance {
                wanted.insert(a.item)
                wanted.insert(b.item)
            }
        }
        return images + timed.map(\.item).filter(wanted.contains)
    }

    static func postID(in name: String) -> String? {
        let stem = (name as NSString).deletingPathExtension
        return bracketed(in: stem).last(where: isNumberID) ?? longNumber(in: stem) ?? trailingYouTubeID(in: stem)
    }

    private static let youTubeIDLength = 11
    private static let minimumLetterDigitSwitches = 2
    private static let numberIDLengths = 15...20

    private static func bracketed(in stem: String) -> [String] {
        stem.split(separator: "[").dropFirst().compactMap { piece in
            piece.firstIndex(of: "]").map { String(piece[..<$0]) }
        }
    }

    private static func longNumber(in stem: String) -> String? {
        stem.split { !$0.isASCII || !$0.isNumber }.map(String.init).last(where: isNumberID)
    }

    private static func trailingYouTubeID(in stem: String) -> String? {
        let trimmed = stem.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasSuffix("]"), let last = bracketed(in: trimmed).last, trimmed.hasSuffix("[\(last)]"),
              isYouTubeID(last) else { return nil }
        return last
    }

    private static func isNumberID(_ text: String) -> Bool {
        numberIDLengths.contains(text.count) && text.allSatisfy { $0.isASCII && $0.isNumber }
    }

    private static func isYouTubeID(_ text: String) -> Bool {
        let allowed = text.count == youTubeIDLength && text.unicodeScalars.allSatisfy {
            $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "_" || $0 == "-")
        }
        let switches = text.split { $0 == "-" || $0 == "_" }.reduce(0) { total, piece in
            let classes = piece.map(\.isNumber)
            return total + zip(classes, classes.dropFirst()).filter { $0 != $1 }.count
        }
        return allowed && switches >= minimumLetterDigitSwitches
    }

    /// Every copy is still there with the size it had when compared, so acting on the set can't lose the last copy.
    static func isStillIntact(_ copies: [VaultItem]) -> Bool {
        copies.allSatisfy { copy in
            let size = (try? FileManager.default.attributesOfItem(atPath: copy.url.path))?[.size] as? NSNumber
            return size?.int64Value == copy.bytes
        }
    }

    static func filtered(_ groups: [Group], by filter: VaultFilter) -> [Group] {
        groups.filter { group in group.copies.first.map(filter.includes) ?? false }
    }

    private static func exactDigests(of items: [VaultItem], touching: Set<VaultItem>?,
                                     digest: (VaultItem) throws -> Data) -> [VaultItem: Data] {
        var digests: [VaultItem: Data] = [:]
        let sameSize = Dictionary(grouping: items, by: \.bytes).values.filter { bucket in
            bucket.count > 1 && (touching.map { wanted in bucket.contains(where: wanted.contains) } ?? true)
        }
        for item in sameSize.joined() {
            if let hash = try? digest(item) { digests[item] = hash }
        }
        return digests
    }

    private static func isExact(_ copies: [VaultItem], digests: [VaultItem: Data]) -> Bool {
        guard let first = copies.first.flatMap({ digests[$0] }) else { return false }
        return copies.allSatisfy { digests[$0] == first }
    }

    private static func exactPairs(_ items: [VaultItem], digests: [VaultItem: Data], touching: Set<VaultItem>?) -> [Pair] {
        let byDigest = Dictionary(grouping: items.filter { digests[$0] != nil }) { digests[$0] }
        var found: [Pair] = []
        for copies in byDigest.values where copies.count > 1 {
            forEachPair(in: copies, touching: touching) { a, b in
                found.append(Pair(first: a, second: b, match: .exact))
            }
        }
        return found
    }

    private static func samePostIDPairs(_ items: [VaultItem], durations: [VaultItem: Double], touching: Set<VaultItem>?) -> [Pair] {
        var byID: [String: [VaultItem]] = [:]
        for item in items where item.kind == .video {
            if let id = postID(in: item.name) { byID[id, default: []].append(item) }
        }
        var found: [Pair] = []
        for copies in byID.values where copies.count > 1 {
            forEachPair(in: copies, touching: touching) { a, b in
                if lengthsAgree(a, b, durations) { found.append(Pair(first: a, second: b, match: .likely)) }
            }
        }
        return found
    }

    private static func sameLookPairs(_ items: [VaultItem], durations: [VaultItem: Double], looks: [VaultItem: VaultLook],
                                      touching: Set<VaultItem>?, resembles: (VaultLook, VaultLook) -> Bool) -> [Pair] {
        var found: [Pair] = []
        let images = items.compactMap { item -> (item: VaultItem, look: VaultLook)? in
            guard item.kind == .image, let look = looks[item] else { return nil }
            return (item, look)
        }
        forEachPair(in: images, touching: touching, item: \.item) { a, b in
            if resembles(a.look, b.look) { found.append(Pair(first: a.item, second: b.item, match: .likely)) }
        }
        let videos = items.compactMap { item -> (item: VaultItem, seconds: Double, look: VaultLook)? in
            guard item.kind == .video, let seconds = durations[item], let look = looks[item] else { return nil }
            return (item, seconds, look)
        }.sorted { $0.seconds < $1.seconds }
        for i in videos.indices {
            let first = videos[i]
            let firstTouched = touching?.contains(first.item) ?? true
            var j = i + 1
            while j < videos.count && videos[j].seconds - first.seconds <= sameLookLengthTolerance {
                let second = videos[j]
                let touches = firstTouched || (touching?.contains(second.item) ?? true)
                if touches, resembles(first.look, second.look) {
                    found.append(Pair(first: first.item, second: second.item, match: .likely))
                }
                j += 1
            }
        }
        return found
    }

    private static func forEachPair(in copies: [VaultItem], touching: Set<VaultItem>?, visit: (VaultItem, VaultItem) -> Void) {
        forEachPair(in: copies, touching: touching, item: { $0 }, visit: visit)
    }

    private static func forEachPair<T>(in entries: [T], touching: Set<VaultItem>?, item: (T) -> VaultItem, visit: (T, T) -> Void) {
        guard entries.count > 1 else { return }
        guard let touching else {
            for i in 0..<(entries.count - 1) {
                for j in (i + 1)..<entries.count { visit(entries[i], entries[j]) }
            }
            return
        }
        var anchors: [T] = []
        var others: [T] = []
        for entry in entries {
            if touching.contains(item(entry)) { anchors.append(entry) } else { others.append(entry) }
        }
        guard !anchors.isEmpty else { return }
        for i in 0..<anchors.count {
            for j in (i + 1)..<anchors.count { visit(anchors[i], anchors[j]) }
            for other in others { visit(anchors[i], other) }
        }
    }

    private static func lengthsAgree(_ a: VaultItem, _ b: VaultItem, _ durations: [VaultItem: Double]) -> Bool {
        guard let first = durations[a], let second = durations[b] else { return true }
        return abs(first - second) <= sameIDLengthTolerance
    }

    private static func isOlder(_ a: VaultItem, _ b: VaultItem) -> Bool {
        a.added != b.added ? a.added < b.added : a.name.localizedStandardCompare(b.name) == .orderedAscending
    }
}

private struct Links {
    private var parent: [Int]

    init(count: Int) { parent = Array(0..<count) }

    mutating func join(_ a: Int, _ b: Int) {
        let rootA = root(a), rootB = root(b)
        if rootA != rootB { parent[max(rootA, rootB)] = min(rootA, rootB) }
    }

    mutating func clusters() -> [[Int]] {
        var byRoot: [Int: [Int]] = [:]
        for index in parent.indices { byRoot[root(index), default: []].append(index) }
        return Array(byRoot.values)
    }

    private mutating func root(_ index: Int) -> Int {
        var current = index
        while parent[current] != current {
            parent[current] = parent[parent[current]]
            current = parent[current]
        }
        return current
    }
}
