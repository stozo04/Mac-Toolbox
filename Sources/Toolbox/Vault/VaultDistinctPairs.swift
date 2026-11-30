import Foundation
import SQLite3

struct VaultDuplicatesStoreError: LocalizedError {
    let reason: String
    var errorDescription: String? { "The vault's duplicates file failed: \(reason)" }
}

/// What the vault remembers about duplicates, in `.toolbox/duplicates.sqlite` inside the encrypted image: the sets
/// kept whole on purpose, so they are never suggested again, and the downloads to compare the next time the vault opens.
/// Files are known by their SHA-256, so a rename or a move keeps what was decided. Byte-identical copies share one
/// digest, so for them the store keeps how many were kept: one more copy of the same bytes is suggested again.
final class VaultDistinctPairs {
    static let fileName = "duplicates.sqlite"

    private let database: SQLiteDatabase
    private(set) var remembered: Remembered

    struct Key: Hashable {
        let first: String
        let second: String

        init(_ a: Data, _ b: Data) {
            let hexes = [a.hexString, b.hexString].sorted()
            first = hexes[0]
            second = hexes[1]
        }

        fileprivate init(first: String, second: String) {
            self.first = first
            self.second = second
        }
    }

    /// What was kept whole, as a value the matcher can take off the main actor.
    struct Remembered: Equatable, Sendable {
        var pairs: Set<Key> = []
        /// Digest in hex → how many identical copies were kept together.
        var copies: [String: Int] = [:]
        /// Digest in hex → byte size (-1 when unknown, e.g. from an earlier schema).
        var copySizes: [String: Int64] = [:]

        var isEmpty: Bool { pairs.isEmpty && copies.isEmpty }

        /// `count` is how many files with `a`'s bytes are being compared now.
        func hides(_ a: Data, _ b: Data, count: Int) -> Bool {
            guard a == b else { return pairs.contains(Key(a, b)) }
            return (copies[a.hexString] ?? 0) >= count
        }

        /// True when a file of `bytes` could match a remembered identical copy (or any legacy entry has unknown size).
        func couldMatchKeptCopy(bytes: Int64) -> Bool {
            guard !copies.isEmpty else { return false }
            return copies.keys.contains { digest in
                guard let known = copySizes[digest], known >= 0 else { return true }
                return known == bytes
            }
        }
    }

    struct CachedLook: Equatable {
        let bytes: Int64
        let modified: Double
        let look: VaultLook
    }

    init(privateFolder: URL) throws {
        try FileManager.default.createDirectory(at: privateFolder, withIntermediateDirectories: true)
        database = try SQLiteDatabase(at: privateFolder.appendingPathComponent(Self.fileName)) { VaultDuplicatesStoreError(reason: $0) }
        try database.execute("""
            CREATE TABLE IF NOT EXISTS distinct_pairs(first TEXT NOT NULL, second TEXT NOT NULL, decided REAL NOT NULL,
                                                      PRIMARY KEY(first, second));
            CREATE TABLE IF NOT EXISTS kept_copies(digest TEXT PRIMARY KEY, copies INTEGER NOT NULL, decided REAL NOT NULL,
                                                   bytes INTEGER NOT NULL DEFAULT -1);
            CREATE TABLE IF NOT EXISTS pending_reviews(path TEXT PRIMARY KEY, queued REAL NOT NULL);
            CREATE TABLE IF NOT EXISTS cached_looks(path TEXT PRIMARY KEY, bytes INTEGER NOT NULL, modified REAL NOT NULL,
                                                    aspect REAL NOT NULL, seconds BLOB NOT NULL, frames BLOB NOT NULL);
            CREATE TABLE IF NOT EXISTS trashed_kept_copies(name TEXT PRIMARY KEY, digest TEXT NOT NULL,
                                                           bytes INTEGER NOT NULL DEFAULT -1);
            """)
        try Self.ensureBytesColumn(in: "kept_copies", database: database)
        try Self.ensureBytesColumn(in: "trashed_kept_copies", database: database)
        var found = Remembered()
        try database.query("SELECT first, second FROM distinct_pairs") { row in
            found.pairs.insert(Key(first: SQLiteDatabase.text(row, 0), second: SQLiteDatabase.text(row, 1)))
        }
        try database.query("SELECT digest, copies, bytes FROM kept_copies") { row in
            let digest = SQLiteDatabase.text(row, 0)
            found.copies[digest] = Int(sqlite3_column_int64(row, 1))
            found.copySizes[digest] = sqlite3_column_int64(row, 2)
        }
        remembered = found
    }

    private static func ensureBytesColumn(in table: String, database: SQLiteDatabase) throws {
        var hasBytes = false
        try database.query("PRAGMA table_info(\(table))") { row in
            if SQLiteDatabase.text(row, 1) == "bytes" { hasBytes = true }
        }
        if !hasBytes {
            try database.execute("ALTER TABLE \(table) ADD COLUMN bytes INTEGER NOT NULL DEFAULT -1")
        }
    }

    func close() { database.close() }

    /// Remembers a set kept whole: every pair of different files, and for identical files how many were kept.
    func keepTogether(_ digests: [Data], sizes: [Int64] = []) throws {
        let keys = Set(digests.indices.flatMap { i in digests[(i + 1)...].map { (digests[i], $0) } }
            .filter { $0.0 != $0.1 }.map { Key($0.0, $0.1) })
        var counts: [String: Int] = [:]
        var sizeByDigest: [String: Int64] = [:]
        for (index, digest) in digests.enumerated() {
            let hex = digest.hexString
            counts[hex, default: 0] += 1
            if index < sizes.count { sizeByDigest[hex] = sizes[index] }
        }
        counts = counts.filter { $0.value > 1 }
        let now = Date().timeIntervalSince1970
        try database.inTransaction {
            for key in keys {
                try database.run("INSERT OR IGNORE INTO distinct_pairs(first, second, decided) VALUES (?, ?, ?)") { statement in
                    SQLiteDatabase.bind(statement, 1, key.first)
                    SQLiteDatabase.bind(statement, 2, key.second)
                    sqlite3_bind_double(statement, 3, now)
                }
            }
            for (digest, copies) in counts {
                let bytes = sizeByDigest[digest] ?? -1
                try database.run("""
                    INSERT INTO kept_copies(digest, copies, decided, bytes) VALUES (?, ?, ?, ?)
                    ON CONFLICT(digest) DO UPDATE SET
                        copies = max(copies, excluded.copies),
                        decided = excluded.decided,
                        bytes = CASE WHEN excluded.bytes >= 0 THEN excluded.bytes ELSE kept_copies.bytes END
                    """) { statement in
                    SQLiteDatabase.bind(statement, 1, digest)
                    sqlite3_bind_int64(statement, 2, Int64(copies))
                    sqlite3_bind_double(statement, 3, now)
                    sqlite3_bind_int64(statement, 4, bytes)
                }
            }
        }
        remembered.pairs.formUnion(keys)
        remembered.copies.merge(counts) { max($0, $1) }
        for digest in counts.keys {
            let bytes = sizeByDigest[digest] ?? -1
            if bytes >= 0 || remembered.copySizes[digest] == nil { remembered.copySizes[digest] = bytes }
        }
    }

    /// Lowers the remembered copy count when copies leave the vault (deleted or moved to Trash). A count of 1 hides
    /// nothing but is kept, so a copy put back from the Trash raises it to the true number again.
    func lowerKeptCopies(by removed: [String: Int]) throws {
        let affected = removed.compactMap { digest, count -> (String, Int)? in
            guard count > 0, let current = remembered.copies[digest] else { return nil }
            return (digest, current - count)
        }
        guard !affected.isEmpty else { return }
        let now = Date().timeIntervalSince1970
        try database.inTransaction {
            for (digest, remaining) in affected {
                if remaining <= 0 {
                    try database.run("DELETE FROM kept_copies WHERE digest = ?") { SQLiteDatabase.bind($0, 1, digest) }
                } else {
                    try database.run("UPDATE kept_copies SET copies = ?, decided = ? WHERE digest = ?") { statement in
                        sqlite3_bind_int64(statement, 1, Int64(remaining))
                        sqlite3_bind_double(statement, 2, now)
                        SQLiteDatabase.bind(statement, 3, digest)
                    }
                }
            }
        }
        for (digest, remaining) in affected {
            if remaining <= 0 {
                remembered.copies.removeValue(forKey: digest)
                remembered.copySizes.removeValue(forKey: digest)
            } else {
                remembered.copies[digest] = remaining
            }
        }
    }

    /// Names in the vault's Trash → digests of remembered identical copies, so Put Back can count them again.
    func noteTrashed(_ digestsByName: [String: String], sizesByName: [String: Int64] = [:]) throws {
        guard !digestsByName.isEmpty else { return }
        try database.inTransaction {
            for (name, digest) in digestsByName {
                let bytes = sizesByName[name] ?? remembered.copySizes[digest] ?? -1
                try database.run("INSERT OR REPLACE INTO trashed_kept_copies(name, digest, bytes) VALUES (?, ?, ?)") { statement in
                    SQLiteDatabase.bind(statement, 1, name)
                    SQLiteDatabase.bind(statement, 2, digest)
                    sqlite3_bind_int64(statement, 3, bytes)
                }
            }
        }
    }

    /// Copies that left the Trash: put back ones count again as kept, emptied ones are forgotten.
    func settleTrashed(names: Set<String>, putBack: Bool) throws {
        guard !names.isEmpty else { return }
        var returned: [String: Int] = [:]
        var returnedSizes: [String: Int64] = [:]
        try database.query("SELECT name, digest, bytes FROM trashed_kept_copies") { row in
            guard names.contains(SQLiteDatabase.text(row, 0)) else { return }
            let digest = SQLiteDatabase.text(row, 1)
            let bytes = sqlite3_column_int64(row, 2)
            returned[digest, default: 0] += 1
            if bytes >= 0 { returnedSizes[digest] = bytes }
        }
        let now = Date().timeIntervalSince1970
        try database.inTransaction {
            for name in names {
                try database.run("DELETE FROM trashed_kept_copies WHERE name = ?") { SQLiteDatabase.bind($0, 1, name) }
            }
            guard putBack else { return }
            for (digest, count) in returned {
                let bytes = returnedSizes[digest] ?? -1
                try database.run("""
                    INSERT INTO kept_copies(digest, copies, decided, bytes) VALUES (?, ?, ?, ?)
                    ON CONFLICT(digest) DO UPDATE SET
                        copies = copies + excluded.copies,
                        decided = excluded.decided,
                        bytes = CASE WHEN excluded.bytes >= 0 THEN excluded.bytes ELSE kept_copies.bytes END
                    """) { statement in
                    SQLiteDatabase.bind(statement, 1, digest)
                    sqlite3_bind_int64(statement, 2, Int64(count))
                    sqlite3_bind_double(statement, 3, now)
                    sqlite3_bind_int64(statement, 4, bytes)
                }
            }
        }
        guard putBack else { return }
        for (digest, count) in returned {
            remembered.copies[digest, default: 0] += count
            let bytes = returnedSizes[digest] ?? -1
            if bytes >= 0 || remembered.copySizes[digest] == nil { remembered.copySizes[digest] = bytes }
        }
    }

    func queueReview(path: String) throws {
        try database.run("INSERT OR REPLACE INTO pending_reviews(path, queued) VALUES (?, ?)") { statement in
            SQLiteDatabase.bind(statement, 1, path)
            sqlite3_bind_double(statement, 2, Date().timeIntervalSince1970)
        }
    }

    /// A queued download that was renamed is still compared the next time the vault opens.
    func movePendingReview(from oldPath: String, to newPath: String) throws {
        try database.run("UPDATE pending_reviews SET path = ? WHERE path = ?") { statement in
            SQLiteDatabase.bind(statement, 1, newPath)
            SQLiteDatabase.bind(statement, 2, oldPath)
        }
    }

    /// Paths inside the vault, oldest first.
    func pendingReviews() throws -> [String] {
        var found: [String] = []
        try database.query("SELECT path FROM pending_reviews ORDER BY queued") { found.append(SQLiteDatabase.text($0, 0)) }
        return found
    }

    func finishReviews(_ paths: [String]) throws {
        try database.inTransaction {
            for path in paths {
                try database.run("DELETE FROM pending_reviews WHERE path = ?") { SQLiteDatabase.bind($0, 1, path) }
            }
        }
    }

    func loadLooks() throws -> [String: CachedLook] {
        var found: [String: CachedLook] = [:]
        try database.query("SELECT path, bytes, modified, aspect, seconds, frames FROM cached_looks") { row in
            let path = SQLiteDatabase.text(row, 0)
            let bytes = sqlite3_column_int64(row, 1)
            let modified = sqlite3_column_double(row, 2)
            let aspect = sqlite3_column_double(row, 3)
            let seconds = Self.blob(row, 4)
            let frames = Self.blob(row, 5)
            if let look = VaultLook(aspect: aspect, secondsData: seconds, framesData: frames) {
                found[path] = CachedLook(bytes: bytes, modified: modified, look: look)
            }
        }
        return found
    }

    func saveLooks(_ entries: [(path: String, bytes: Int64, modified: Double, look: VaultLook)]) throws {
        guard !entries.isEmpty else { return }
        try database.inTransaction {
            for entry in entries {
                let seconds = entry.look.encodedSeconds
                let frames = entry.look.encodedFrames
                try database.run("""
                    INSERT OR REPLACE INTO cached_looks(path, bytes, modified, aspect, seconds, frames)
                    VALUES (?, ?, ?, ?, ?, ?)
                    """) { statement in
                    SQLiteDatabase.bind(statement, 1, entry.path)
                    sqlite3_bind_int64(statement, 2, entry.bytes)
                    sqlite3_bind_double(statement, 3, entry.modified)
                    sqlite3_bind_double(statement, 4, entry.look.aspect)
                    Self.bindBlob(statement, 5, seconds)
                    Self.bindBlob(statement, 6, frames)
                }
            }
        }
    }

    /// A look left behind by a file that was deleted or trashed under `newPath` is replaced, not collided with.
    func moveCachedLook(from oldPath: String, to newPath: String) throws {
        try database.inTransaction {
            try database.run("DELETE FROM cached_looks WHERE path = ?") { SQLiteDatabase.bind($0, 1, newPath) }
            try database.run("UPDATE cached_looks SET path = ? WHERE path = ?") { statement in
                SQLiteDatabase.bind(statement, 1, newPath)
                SQLiteDatabase.bind(statement, 2, oldPath)
            }
        }
    }

    func removeCachedLooks(at paths: [String]) throws {
        guard !paths.isEmpty else { return }
        try database.inTransaction {
            for path in paths {
                try database.run("DELETE FROM cached_looks WHERE path = ?") { SQLiteDatabase.bind($0, 1, path) }
            }
        }
    }

    private static func bindBlob(_ statement: SQLiteDatabase.Statement, _ index: Int32, _ data: Data) {
        if data.isEmpty {
            sqlite3_bind_zeroblob(statement, index, 0)
        } else {
            data.withUnsafeBytes { SQLiteDatabase.bind(statement, index, bytes: $0) }
        }
    }

    private static func blob(_ statement: SQLiteDatabase.Statement, _ column: Int32) -> Data {
        let count = Int(sqlite3_column_bytes(statement, column))
        guard count > 0, let pointer = sqlite3_column_blob(statement, column) else { return Data() }
        return Data(bytes: pointer, count: count)
    }
}

extension Data {
    var hexString: String { map { String(format: "%02x", $0) }.joined() }
}
