import CryptoKit
import Foundation

/// An independent folder for debug runs. Never resolve an imported directory or a meeting title as a file path.
struct MeetingFiles: Sendable {
    let root: URL

    static var launch: Self {
        #if DEBUG
        let args = CommandLine.arguments
        if let index = args.firstIndex(of: "--meeting-root"), args.indices.contains(index + 1) {
            return Self(root: URL(fileURLWithPath: args[index + 1], isDirectory: true))
        }
        #endif
        let base = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Toolbox")
        return Self(root: base.appendingPathComponent(AppInfo.isDevelopmentRun ? "Meeting-dev" : "Meeting", isDirectory: true))
    }

    var fallback: URL { root.appendingPathComponent("Meetings", isDirectory: true) }
    var recovery: URL { root.appendingPathComponent("Recovery", isDirectory: true) }
    var kept: URL { recovery.appendingPathComponent("Kept", isDirectory: true) }
    var speech: URL { root.appendingPathComponent("Speech", isDirectory: true) }
    func folder(_ settings: MeetingSettings) -> URL {
        settings.folder.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? fallback
    }

    static func create(_ dir: URL) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }

    func read<T: Decodable>(_ name: String, fallback: T) throws -> T {
        let url = root.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: url.path) else { return fallback }
        return try JSONDecoder().decode(T.self, from: Self.data(at: url))
    }

    func store<T: Encodable>(_ value: T, in name: String) throws {
        try Self.create(root)
        try Self.write(JSONEncoder().encode(value), to: root.appendingPathComponent(name))
    }

    static func data(at url: URL, limit: Int = 32_000_000) throws -> Data {
        let info = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true, (info.fileSize ?? Int.max) <= limit else {
            throw MeetingFailure("This file is too large or is not a regular file.")
        }
        return try Data(contentsOf: url, options: .mappedIfSafe)
    }

    /// A temporary file created with owner-only permissions. Publish a complete snapshot in one operation.
    static func write(_ data: Data, to url: URL, replacing: Bool = true) throws {
        let tmp = url.deletingLastPathComponent().appendingPathComponent(".toolbox-meeting-\(UUID().uuidString)")
        let fm = FileManager.default
        guard data.count <= 32_000_000, fm.createFile(atPath: tmp.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
            throw MeetingFailure("Couldn’t create a private meeting file. Check free space and folder permissions.")
        }
        defer { try? fm.removeItem(at: tmp) }
        let file = try FileHandle(forWritingTo: tmp)
        try file.write(contentsOf: data)
        try file.synchronize()
        try file.close()
        if replacing {
            guard rename(tmp.path, url.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        } else {
            try fm.moveItem(at: tmp, to: url)
        }
    }
}

struct MeetingImport: Sendable {
    var records: [MeetingRecord] = []
    var duplicates = 0
    var conflicts = 0
    var unreadable = 0
    var summary: String { "\(records.count) new, \(duplicates) already saved, \(meetingCount(conflicts, "conflict")), \(unreadable) unreadable" }
}

/// A removable volume can come back under the same path as a different disk.
/// Prefer its persistent UUID so a remount of the same folder still works.
struct MeetingFolderID: Codable, Sendable, Equatable {
    let volume: String
    let directory: UInt64

    init(_ url: URL) throws {
        let resolved = url.resolvingSymlinksInPath()
        let attributes = try FileManager.default.attributesOfItem(atPath: resolved.path)
        guard attributes[.type] as? FileAttributeType == .typeDirectory,
              let device = attributes[.systemNumber] as? NSNumber,
              let inode = attributes[.systemFileNumber] as? NSNumber else {
            throw MeetingFailure("Couldn’t verify the meeting folder.")
        }
        volume = (try? resolved.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString) ?? device.stringValue
        directory = inode.uint64Value
    }
}

/// This identifies one on-disk version, including the destination seen when it was loaded.
struct MeetingVersion: Equatable, Sendable {
    let folder: URL
    let digest: Data
}

struct MeetingSnapshot: Sendable, Identifiable {
    let meeting: MeetingRecord
    let version: MeetingVersion
    var id: String { meeting.id }

    func newTitle(_ value: String) -> String? {
        let title = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title.count <= 240, !title.contains(where: \.isNewline), title != meeting.title else { return nil }
        return title
    }
}

actor MeetingArchive {
    struct History {
        var records: [MeetingRecord]
        var versions: [String: MeetingVersion]
        var recovered: [String: MeetingContext]
        var pending: Int
        var unreadable: Int
        var conflicts: Int
    }

    private enum RecoveryConflict: Error { case changed, differentFolder }

    private struct Journal: Codable {
        var meeting: MeetingRecord
        var previous: Data?
        let destination: String
        var folderID: MeetingFolderID?
        var context: MeetingContext?
    }

    private let files: MeetingFiles
    private var folder: URL
    private var folderID: MeetingFolderID?
    private struct PendingSave {
        let record: MeetingRecord
        let context: MeetingContext?
        let completion: CheckedContinuation<MeetingVersion?, Error>
    }

    private var committingFolder = false
    private var pendingSaves = [PendingSave]()
    private var fingerprints: [String: Data] = [:]
    private let fm = FileManager.default
    private let encoder: JSONEncoder = {
        let value = JSONEncoder()
        value.outputFormatting = [.sortedKeys]
        return value
    }()

    init(_ files: MeetingFiles, settings: MeetingSettings) {
        self.files = files
        folder = files.folder(settings)
        folderID = settings.folderID
    }

    func draft(_ value: MeetingDraft) throws { try files.store(value, in: "draft.json") }

    func prepare() throws {
        try MeetingFiles.create(files.recovery)
        if folder == files.fallback { try MeetingFiles.create(folder) }
        guard (try? checkFolder()) != nil else {
            throw MeetingFailure("The meeting folder is unavailable. Reconnect it or choose another folder in Meeting Settings.")
        }
        try probe(folder)
    }

    private func checkFolder() throws {
        let current = try MeetingFolderID(folder)
        guard folderID == nil || folderID == current else { throw RecoveryConflict.differentFolder }
        folderID = current
    }

    func folderIsBack() -> Bool {
        (try? checkFolder()) != nil && fm.isReadableFile(atPath: folder.path)
    }

    private func probe(_ directory: URL) throws {
        let file = directory.appendingPathComponent(".toolbox-check-\(UUID().uuidString)")
        try MeetingFiles.write(Data(), to: file, replacing: false)
        try fm.removeItem(at: file)
    }

    private func item(_ directory: URL, _ id: String) throws -> URL {
        guard MeetingRecord.safeID(id) else { throw MeetingFailure("Invalid meeting identifier.") }
        return directory.appendingPathComponent(id + ".json")
    }

    private func entries(_ directory: URL) throws -> [URL] {
        try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
            .filter { $0.pathExtension.lowercased() == "json" }
    }

    private func fingerprint(_ data: Data) -> Data { Data(SHA256.hash(data: data)) }

    /// Only replace a snapshot we have written ourselves. A destination failure keeps the recovery copy.
    private func publish(_ entry: Journal, journal: URL) throws {
        guard entry.destination == folder.standardizedFileURL.path, let expected = entry.folderID else {
            throw RecoveryConflict.differentFolder
        }
        // Older settings have no folder identity. The pending save still knows which drive to wait for.
        if folderID == nil { folderID = expected }
        try checkFolder()
        guard expected == folderID else {
            throw RecoveryConflict.differentFolder
        }
        let record = entry.meeting
        let target = try item(folder, record.id)
        let data = try encoder.encode(record)
        let previous = fm.fileExists(atPath: target.path) ? try MeetingFiles.data(at: target) : nil
        if previous != data {
            guard previous.map(fingerprint) == entry.previous else {
                throw RecoveryConflict.changed
            }
            try MeetingFiles.write(data, to: target, replacing: previous != nil)
            guard try MeetingFiles.data(at: target) == data else { throw MeetingFailure("Couldn’t verify the saved meeting.") }
        }
        fingerprints[record.id] = fingerprint(data)
        try fm.removeItem(at: journal)
    }

    func save(_ record: MeetingRecord, context: MeetingContext? = nil) async throws -> MeetingVersion? {
        guard committingFolder else { return try write(record, context: context) }
        return try await withCheckedThrowingContinuation { completion in
            pendingSaves.append(PendingSave(record: record, context: context, completion: completion))
        }
    }

    private func write(_ record: MeetingRecord, context: MeetingContext?) throws -> MeetingVersion? {
        let file = try item(files.recovery, record.id)
        let entry = Journal(meeting: record, previous: fingerprints[record.id], destination: folder.standardizedFileURL.path,
                            folderID: folderID, context: context)
        try MeetingFiles.write(encoder.encode(entry), to: file)
        do {
            try publish(entry, journal: file)
            return fingerprints[record.id].map { MeetingVersion(folder: folder.resolvingSymlinksInPath(), digest: $0) }
        } catch { return nil }
    }

    typealias MoveToTrash = @Sendable (URL) throws -> Void

    static let systemTrash: MoveToTrash = { url in
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
    }

    /// Check cached versions off the UI thread before each new source review or practice question.
    func current(_ snapshots: [MeetingSnapshot]) -> [MeetingRecord] {
        guard (try? checkFolder()) != nil else { return [] }
        let resolved = folder.resolvingSymlinksInPath()
        return snapshots.compactMap { snapshot in
            guard !Task.isCancelled, snapshot.version.folder == resolved,
                  let url = try? item(folder, snapshot.id),
                  let data = try? MeetingFiles.data(at: url),
                  fingerprint(data) == snapshot.version.digest else { return nil }
            return snapshot.meeting
        }
    }

    /// Titles are display text only. Every edit targets the exact file, folder and version the user saw.
    private func verified(_ target: MeetingSnapshot) throws -> (URL, Data) {
        let expected = target.meeting
        guard !committingFolder, !expected.isUnfinished, try pending().isEmpty, (try? checkFolder()) != nil,
              target.version.folder == folder.resolvingSymlinksInPath() else {
            throw MeetingFailure("The meeting folder or pending saves changed. Review History and try again.")
        }
        let url = try item(folder, expected.id)
        let data = try MeetingFiles.data(at: url)
        let raw = try JSONDecoder().decode(MeetingRecord.self, from: data)
        guard !raw.isUnfinished, fingerprint(data) == target.version.digest, try raw.validated() == expected else {
            throw MeetingFailure("This meeting changed on disk. Reopen History to review it before making changes.")
        }
        return (url, data)
    }

    func trash(_ target: MeetingSnapshot, move: MoveToTrash) throws {
        let (url, _) = try verified(target)
        try move(url)
        fingerprints[target.id] = nil
    }

    func rename(_ target: MeetingSnapshot, to value: String) throws -> MeetingSnapshot {
        guard let title = target.newTitle(value) else { throw MeetingFailure("Choose a new title of up to 240 characters.") }
        let (url, data) = try verified(target)
        // Keep legacy fields, segment order and original timestamps, including fields the current app doesn't display.
        guard var fields = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw MeetingFailure("Couldn’t read this meeting. The file is unchanged.")
        }
        fields["title"] = title
        let updated = try JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys])
        var record = target.meeting
        record.title = title
        guard try JSONDecoder().decode(MeetingRecord.self, from: updated).validated() == record,
              target.version.folder == folder.resolvingSymlinksInPath(),
              try fingerprint(MeetingFiles.data(at: url)) == target.version.digest else {
            throw MeetingFailure("This meeting changed. Reopen History and try again.")
        }
        try MeetingFiles.write(updated, to: url)
        guard try MeetingFiles.data(at: url) == updated else { throw MeetingFailure("Couldn’t verify the new title. Reopen History to check it.") }
        let version = MeetingVersion(folder: target.version.folder, digest: fingerprint(updated))
        fingerprints[target.id] = version.digest
        return MeetingSnapshot(meeting: record, version: version)
    }

    private func pending() throws -> [URL] {
        try entries(files.recovery)
    }

    func history(recover: Bool = false) throws -> History {
        try MeetingFiles.create(files.recovery)
        if folder == files.fallback { try MeetingFiles.create(folder) }
        var records: [String: MeetingRecord] = [:]
        var versions = [String: MeetingVersion]()
        var recovered = [String: MeetingContext]()
        let destinationFolder = folder.resolvingSymlinksInPath()
        var unreadable = 0
        var remaining = 0
        var conflicts = 0
        let journals = try pending()
        for file in journals {
            do {
                var entry = try JSONDecoder().decode(Journal.self, from: MeetingFiles.data(at: file))
                guard try item(files.recovery, entry.meeting.id).lastPathComponent == file.lastPathComponent else { throw MeetingFailure("Invalid recovery record.") }
                let validated = try entry.meeting.validated()
                if recover || entry.meeting.isUnfinished {
                    // After a crash the destination may already contain the new snapshot.
                    let destination = try item(folder, entry.meeting.id)
                    if let bytes = try? MeetingFiles.data(at: destination), bytes == (try encoder.encode(entry.meeting)) {
                        entry.previous = fingerprint(bytes)
                    }
                    entry.meeting = validated
                }
                if let prior = entry.previous { fingerprints[entry.meeting.id] = prior }
                do {
                    try publish(entry, journal: file)
                    let id = entry.meeting.id
                    if let digest = fingerprints[id] {
                        versions[id] = MeetingVersion(folder: destinationFolder, digest: digest)
                        recovered[id] = entry.context
                    }
                } catch is RecoveryConflict { remaining += 1; conflicts += 1 }
                catch { remaining += 1 }
                records[entry.meeting.id] = entry.meeting
            } catch { unreadable += 1; remaining += 1; conflicts += 1 }
        }
        let saved: [URL]
        do {
            try checkFolder()
            saved = try entries(folder)
        } catch {
            guard !journals.isEmpty else { throw error }
            saved = []
        }
        for url in saved where MeetingRecord.safeID(url.deletingPathExtension().lastPathComponent) {
            do {
                let data = try MeetingFiles.data(at: url)
                let record = try JSONDecoder().decode(MeetingRecord.self, from: data)
                guard url.lastPathComponent == record.id + ".json" else { throw MeetingFailure("Invalid saved identifier.") }
                guard records[record.id] == nil else { continue }
                // Normalize for display only. Another process may still own an unfinished recording.
                records[record.id] = try record.validated()
                if !record.isUnfinished { versions[record.id] = MeetingVersion(folder: destinationFolder, digest: fingerprint(data)) }
            } catch { unreadable += 1 }
        }
        return History(records: MeetingRecord.newestFirst(records.values), versions: versions, recovered: recovered,
                       pending: remaining, unreadable: unreadable, conflicts: conflicts)
    }

    /// Explicit user action for conflicts. Preserve even malformed bytes in a fresh private
    /// subfolder. A kept envelope can be reviewed again with the ordinary history importer.
    func keepLocally() throws -> Int {
        let pending = try pending()
        guard !pending.isEmpty else { return 0 }
        let directory = files.kept.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try MeetingFiles.create(directory)
        for journal in pending {
            try fm.moveItem(at: journal, to: directory.appendingPathComponent(journal.lastPathComponent))
            fingerprints[journal.deletingPathExtension().lastPathComponent] = nil
        }
        return pending.count
    }

    /// The legacy 'directory' field is deliberately never decoded.
    private struct LegacyEnvelope: Decodable { let meeting: MeetingRecord }

    func preview(_ source: URL) throws -> MeetingImport {
        var report = MeetingImport()
        var unique: [String: MeetingRecord] = [:]
        var conflicts = Set<String>()
        let children = ["meetings", "pending-transcripts"].map { source.appendingPathComponent($0) }
        let directories = [source] + children.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])).map { $0.isDirectory == true && $0.isSymbolicLink != true } ?? false }
        for directory in directories {
            for file in try entries(directory) {
                do {
                    let data = try MeetingFiles.data(at: file)
                    let decoder = JSONDecoder()
                    let legacy = try (try? decoder.decode(LegacyEnvelope.self, from: data).meeting) ?? decoder.decode(MeetingRecord.self, from: data)
                    let record = try legacy.validated()
                    guard !conflicts.contains(record.id) else { continue }
                    let destination = try item(folder, record.id)
                    var previous = unique[record.id]
                    if fm.fileExists(atPath: destination.path) {
                        previous = try decoder.decode(MeetingRecord.self, from: MeetingFiles.data(at: destination))
                    }
                    if let previous {
                        if previous == record {
                            report.duplicates += 1
                        } else {
                            conflicts.insert(record.id)
                            unique[record.id] = nil
                        }
                    } else {
                        unique[record.id] = record
                    }
                } catch { report.unreadable += 1 }
            }
        }
        report.conflicts = conflicts.count
        report.records = MeetingRecord.newestFirst(unique.values)
        return report
    }

    func importRecords(_ records: [MeetingRecord]) throws {
        try prepare()
        guard !committingFolder, try pending().isEmpty else { throw MeetingFailure("Resolve local recovery before importing meetings.") }
        for record in records {
            let destination = try item(folder, record.id)
            let bytes = try encoder.encode(record.validated())
            try MeetingFiles.write(bytes, to: destination, replacing: false)
            guard try MeetingFiles.data(at: destination) == bytes else { throw MeetingFailure("Couldn’t verify the imported meeting.") }
        }
    }

    @discardableResult
    func change(to directory: URL, copyExisting: Bool = true,
                persist: @MainActor @Sendable (MeetingFolderID) throws -> Void = { _ in }) async throws -> MeetingFolderID {
        guard !committingFolder, try pending().isEmpty else { throw MeetingFailure("Resolve local recovery before changing folders.") }
        let cleaned = directory.resolvingSymlinksInPath().standardizedFileURL
        guard cleaned != files.root.resolvingSymlinksInPath().standardizedFileURL,
              cleaned != files.recovery.resolvingSymlinksInPath().standardizedFileURL else {
            throw MeetingFailure("Choose a different folder from the private data and recovery folders.")
        }
        let identity = try MeetingFolderID(directory)
        try probe(directory)
        if copyExisting { try checkFolder() }
        let original = copyExisting ? try entries(folder) : []
        var copies: [(URL, Data)] = []
        for url in original where MeetingRecord.safeID(url.deletingPathExtension().lastPathComponent) {
            let data = try MeetingFiles.data(at: url)
            let record = try JSONDecoder().decode(MeetingRecord.self, from: data)
            guard url.lastPathComponent == record.id + ".json" else { throw MeetingFailure("Check the files in the previous folder.") }
            let target = try item(directory, record.id)
            if fm.fileExists(atPath: target.path) {
                guard try MeetingFiles.data(at: target) == data else { throw MeetingFailure("A different meeting has the same ID. No files were copied.") }
            } else { copies.append((target, data)) }
        }
        for (file, data) in copies {
            try MeetingFiles.write(data, to: file, replacing: false)
            guard try MeetingFiles.data(at: file) == data else { throw MeetingFailure("Couldn’t verify the new meeting folder.") }
        }
        // The preference write runs on MainActor so it includes edits
        // made during the copy. No journal can target the old folder in
        // that gap. Drain in actor order before History can reload, using
        // the original destination if the preference write throws.
        committingFolder = true
        defer {
            committingFolder = false
            for save in pendingSaves {
                save.completion.resume(with: Result { try write(save.record, context: save.context) })
            }
            pendingSaves.removeAll()
        }
        try await persist(identity)
        folder = directory
        folderID = identity
        if !copyExisting { fingerprints.removeAll() }
        return identity
    }
}
