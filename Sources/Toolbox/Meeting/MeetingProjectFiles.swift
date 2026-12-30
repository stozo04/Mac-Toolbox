import Foundation
import PDFKit

/// Remember one folder per work project and one shared Interview folder.
/// File contents and the list of employers live only in the current review.
@MainActor @Observable
final class MeetingProjectFiles {
    private struct Link: Codable {
        let group: MeetingContext
        let folder: URL
        let device: UInt64
        let inode: UInt64

        var identity: MeetingFolderScan.Identity { .init(device: device, inode: inode) }

        func applies(to selection: MeetingContext) -> Bool {
            if selection.kind == .interview { return group == .interview }
            return selection.kind == .work && selection.includes(round: group)
        }

        func conflicts(with other: Self) -> Bool {
            if folder == other.folder || identity == other.identity { return true }
            guard group.kind != other.group.kind else { return false }
            let interview = group.kind == .interview ? self : other
            let work = group.kind == .work ? self : other
            let parent = work.folder.deletingLastPathComponent()
            return parent.path == interview.folder.path || (try? MeetingFolderScan.identity(parent)) == interview.identity
        }
    }
    private let files: MeetingFiles
    private let performance: MeetingPerformance
    private static let filename = "project-folders.json"
    private var links = [Link]()
    private var loaded = false
    private(set) var error: String?

    init(_ files: MeetingFiles, performance: MeetingPerformance) {
        self.files = files
        self.performance = performance
    }

    func load() {
        do {
            links = try files.read(Self.filename, fallback: [Link]())
            loaded = true
            error = nil
        } catch {
            loaded = false
            self.error = "Couldn’t open the list of linked folders. Their files are excluded."
            performance.metrics.event("Couldn’t read project folder list", stage: .documents, level: .error, error: error)
        }
    }

    private func link(for group: MeetingContext) -> Link? {
        guard loaded else { return nil }
        return links.first { $0.applies(to: group) }
    }

    func folder(for group: MeetingContext) -> URL? { link(for: group)?.folder }

    @discardableResult func set(_ url: URL?, for group: MeetingContext) -> Bool {
        guard loaded, group.kind == .interview || (group.kind == .work && !group.name.isEmpty) else { return false }
        var proposed = links.filter { !$0.applies(to: group) }
        do {
            if let url {
                guard url.isFileURL, !url.lastPathComponent.hasPrefix("."),
                      try url.resourceValues(forKeys: [.isSymbolicLinkKey, .isAliasFileKey, .isHiddenKey]).isEligibleFolder else {
                    throw MeetingFailure("Choose a visible local folder, not a link or alias.")
                }
                let folder = url.standardizedFileURL.resolvingSymlinksInPath()
                let identity = try MeetingFolderScan.identity(folder)
                let scope = group.kind == .interview ? MeetingContext.interview : group
                let newLink = Link(group: scope, folder: folder, device: identity.device, inode: identity.inode)
                if proposed.contains(where: newLink.conflicts) {
                    throw MeetingFailure("That folder overlaps another group. Choose a separate folder.")
                }
                proposed.append(newLink)
            }
            try files.store(proposed, in: Self.filename)
            links = proposed
            error = nil
            performance.metrics.event("Updated a linked folder", ["linked": url == nil ? 0 : 1], stage: .documents)
            return true
        } catch {
            self.error = (error as? MeetingFailure)?.message ?? "Couldn’t save that folder. Check access and try again."
            performance.metrics.event("Couldn’t update linked folder", stage: .documents, level: .error, error: error)
            return false
        }
    }

    func scan(for group: MeetingContext) async throws -> MeetingFolderScan {
        guard let link = link(for: group) else { return MeetingFolderScan() }
        let reserved = Set(links.filter { $0.group.kind == .work }.map(\.identity))
        let worker = Task.detached(priority: .userInitiated) {
            try MeetingFolderScan.read(at: link.folder, device: link.device, inode: link.inode,
                                       interview: group.kind == .interview ? group : nil, reserved: reserved)
        }
        return try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
    }
}

private extension URLResourceValues {
    var isEligibleFolder: Bool { isSymbolicLink == false && isAliasFile == false && isHidden == false }
}

struct MeetingFolderScan: Sendable {
    struct Identity: Hashable, Sendable {
        let device: UInt64
        let inode: UInt64
    }

    // Retain the opened parent identity locally so an attachment can
    // match a later linked scan, even if an intervening scan was cancelled.
    private(set) var documents = [(source: MeetingExcerpt, parent: Identity)]()
    var items: [MeetingExcerpt] { documents.map(\.source) }
    private(set) var companies = [MeetingContext]()
    private(set) var sharedCount = 0
    private(set) var skipped = 0
    private(set) var unreadable = 0
    private(set) var restricted = 0
    private(set) var reserved = 0

    static func identity(_ folder: URL) throws -> Identity {
        let info = try FileManager.default.attributesOfItem(atPath: folder.path)
        guard info[.type] as? FileAttributeType == .typeDirectory,
              let device = info[.systemNumber] as? NSNumber, let inode = info[.systemFileNumber] as? NSNumber else {
            throw MeetingFailure("Choose the folder again.")
        }
        return Identity(device: device.uint64Value, inode: inode.uint64Value)
    }

    /// A meeting title or group name must never become a path. Enumerate the
    /// pinned directory and open only a matching, visible child relative to it.
    static func read(at folder: URL, device: UInt64, inode: UInt64, interview: MeetingContext? = nil, reserved: Set<Identity> = []) throws -> Self {
        let directory = Darwin.open(folder.path, O_RDONLY | O_NOFOLLOW | O_DIRECTORY | O_CLOEXEC)
        guard directory >= 0 else { throw MeetingFailure("Folder unavailable. Choose it again or remove it.") }
        defer { Darwin.close(directory) }
        let entries = try contents(of: folder, directory: directory, expected: .init(device: device, inode: inode))
        var result = Self()
        var total = 0
        try result.readFiles(entries, directory: directory, total: &total)
        if let interview {
            result.sharedCount = result.documents.count
            try result.readCompany(interview, entries: entries, directory: directory, reserved: reserved, total: &total)
        }
        return result
    }

    private static let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .isAliasFileKey, .isPackageKey, .isHiddenKey]

    private static func contents(of folder: URL, directory: Int32, expected: Identity) throws -> [URL] {
        var info = stat()
        guard fstat(directory, &info) == 0, UInt64(bitPattern: Int64(info.st_dev)) == expected.device, info.st_ino == expected.inode else {
            throw MeetingFailure("The folder changed. Choose it again before including files.")
        }
        let entries = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)
        guard try identity(folder) == expected else { throw MeetingFailure("The folder changed while reading it.") }
        return entries.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    private mutating func readCompany(_ selection: MeetingContext, entries: [URL], directory: Int32, reserved: Set<Identity>, total: inout Int) throws {
        var matches = [(URL, Identity)]()
        for url in entries {
            try Task.checkCancellation()
            let name = url.lastPathComponent
            guard let values = try? url.resourceValues(forKeys: Self.keys), values.isDirectory == true,
                  values.isEligibleFolder, values.isPackage == false, !name.hasPrefix("."), (1...80).contains(name.count),
                  name == MeetingContext.clean(name), let identity = try? Self.identity(url) else { continue }
            guard !reserved.contains(identity) else { self.reserved += 1; continue }
            let company = MeetingContext(.interview, name)
            companies.append(company)
            if selection.includes(round: company) { matches.append((url, identity)) }
        }
        guard let (folder, expected) = matches.first else { return }
        guard matches.count == 1 else { throw MeetingFailure("More than one folder matches this company.") }
        let child = openat(directory, folder.lastPathComponent, O_RDONLY | O_NOFOLLOW | O_DIRECTORY | O_CLOEXEC)
        guard child >= 0 else { throw MeetingFailure("The company folder is unavailable.") }
        defer { Darwin.close(child) }
        let files = try Self.contents(of: folder, directory: child, expected: expected)
        try readFiles(files, directory: child, total: &total)
    }

    private mutating func readFiles(_ entries: [URL], directory: Int32, total: inout Int) throws {
        for url in entries {
            try Task.checkCancellation()
            let name = url.lastPathComponent
            let type = url.pathExtension.lowercased()
            if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true { continue }
            guard ["txt", "md", "markdown", "pdf"].contains(type), !name.hasPrefix("."),
                  (try? url.resourceValues(forKeys: [.isAliasFileKey]).isAliasFile) == false else { skipped += 1; continue }
            guard documents.count < 200, total < 4_000_000 else { skipped += 1; continue }
            add(name, type: type, directory: directory, total: &total)
        }
    }

    static func picked(_ urls: [URL]) throws -> Self {
        var result = Self()
        var total = 0
        for url in urls {
            try Task.checkCancellation()
            let name = url.lastPathComponent
            let type = url.pathExtension.lowercased()
            guard url.isFileURL, !name.hasPrefix("."), ["md", "markdown", "txt", "pdf"].contains(type),
                  result.documents.count < 200, total < 4_000_000 else { result.skipped += 1; continue }
            let directory = Darwin.open(url.deletingLastPathComponent().path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard directory >= 0 else { result.unreadable += 1; continue }
            defer { Darwin.close(directory) }
            result.add(name, type: type, directory: directory, total: &total)
        }
        return result
    }

    private mutating func add(_ name: String, type: String, directory: Int32, total: inout Int) {
        do {
            let text = try autoreleasepool { try Self.contents(name, directory: directory, pdf: type == "pdf") }
            guard !text.isEmpty, text.utf8.count <= 500_000 else { unreadable += 1; return }
            guard !Self.sensitive(name: name, text: text) else { restricted += 1; return }
            total += text.utf8.count
            var parent = stat()
            guard fstat(directory, &parent) == 0 else { unreadable += 1; return }
            let identity = Identity(device: UInt64(bitPattern: Int64(parent.st_dev)), inode: parent.st_ino)
            documents.append((.init(kind: .document, label: name, text: text), identity))
        } catch {
            unreadable += 1
        }
    }

    private static func contents(_ name: String, directory: Int32, pdf: Bool) throws -> String {
        let fd = openat(directory, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw MeetingFailure("Couldn’t open document.") }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        let maximum = pdf ? 12_000_000 : 500_000
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1, info.st_size <= maximum,
              let data = try handle.read(upToCount: maximum + 1), data.count <= maximum else { throw MeetingFailure("Unsupported document.") }
        if !pdf {
            guard let text = String(data: data, encoding: .utf8), !text.contains("\0") else { throw MeetingFailure("Unreadable text.") }
            return text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard let document = PDFDocument(data: data), !document.isLocked, document.allowsCopying, (1...200).contains(document.pageCount) else {
            throw MeetingFailure("Unsupported PDF.")
        }
        var pages = [String]()
        var bytes = 0
        for index in 0..<document.pageCount {
            try Task.checkCancellation()
            guard let text = document.page(at: index)?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
                throw MeetingFailure("PDF requires text on every page.")
            }
            bytes += text.utf8.count
            guard bytes <= 500_000 else { throw MeetingFailure("PDF text is too long.") }
            pages.append(text)
        }
        return pages.joined(separator: "\n\n")
    }

    private static func sensitive(name: String, text: String) -> Bool {
        if ["password", "credential", "secret", "token", "api_key", "api-key", ".env."].contains(where: name.lowercased().contains) { return true }
        let pattern = #"(?i)(?:\b(?:password|access[_ -]?token|secret|api[_ -]?key)\s*[:=]|-----BEGIN [A-Z ]*PRIVATE KEY-----|Bearer [a-z0-9._-]{12,}|\b(?:sk-|ghp_|github_pat_)[a-z0-9_-]{12,})"#
        return text.range(of: pattern, options: .regularExpression) != nil
    }
}
