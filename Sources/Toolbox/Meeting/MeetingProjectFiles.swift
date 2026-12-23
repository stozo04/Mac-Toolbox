import Foundation
import PDFKit

/// Remember only the user's per-project choice. File contents live in the current review.
@MainActor @Observable
final class MeetingProjectFiles {
    private struct Link: Codable {
        let group: MeetingContext
        let folder: URL
        let device: UInt64
        let inode: UInt64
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
            self.error = "Couldn’t open the list of project folders. Files are excluded."
            performance.metrics.event("Couldn’t read project folder list", stage: .documents, level: .error, error: error)
        }
    }

    private func link(for group: MeetingContext) -> Link? {
        guard group.kind == .work, loaded else { return nil }
        return links.first { group.includes(round: $0.group) }
    }

    func folder(for group: MeetingContext) -> URL? { link(for: group)?.folder }

    @discardableResult func set(_ url: URL?, for group: MeetingContext) -> Bool {
        guard loaded, group.kind == .work, !group.name.isEmpty else { return false }
        var proposed = links.filter { !group.includes(round: $0.group) }
        do {
            if let url {
                guard url.isFileURL, !url.lastPathComponent.hasPrefix(".") else { throw MeetingFailure("Choose a visible local folder.") }
                let folder = url.standardizedFileURL.resolvingSymlinksInPath()
                let identity = try MeetingFolderScan.identity(folder)
                if proposed.contains(where: { $0.folder == folder || ($0.device == identity.device && $0.inode == identity.inode) }) {
                    throw MeetingFailure("That folder belongs to a different project. Choose a separate folder.")
                }
                proposed.append(Link(group: group, folder: folder, device: identity.device, inode: identity.inode))
            }
            try files.store(proposed, in: Self.filename)
            links = proposed
            error = nil
            performance.metrics.event("Updated a work folder", ["linked": url == nil ? 0 : 1], stage: .documents)
            return true
        } catch {
            self.error = (error as? MeetingFailure)?.message ?? "Couldn’t save that folder. Check access and try again."
            performance.metrics.event("Couldn’t update work folder", stage: .documents, level: .error, error: error)
            return false
        }
    }

    func scan(for group: MeetingContext) async throws -> MeetingFolderScan {
        guard let link = link(for: group) else { return MeetingFolderScan() }
        let worker = Task.detached(priority: .userInitiated) {
            try MeetingFolderScan.read(at: link.folder, device: link.device, inode: link.inode)
        }
        return try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
    }
}

struct MeetingFolderScan: Sendable {
    private(set) var items = [MeetingExcerpt]()
    private(set) var skipped = 0
    private(set) var unreadable = 0
    private(set) var restricted = 0

    static func identity(_ folder: URL) throws -> (device: UInt64, inode: UInt64) {
        let info = try FileManager.default.attributesOfItem(atPath: folder.path)
        guard info[.type] as? FileAttributeType == .typeDirectory,
              let device = info[.systemNumber] as? NSNumber, let inode = info[.systemFileNumber] as? NSNumber else {
            throw MeetingFailure("Choose the project folder again.")
        }
        return (device.uint64Value, inode.uint64Value)
    }

    /// Pin the directory and open only its immediate, visible regular files. An alias,
    /// hard link, symlink or subfolder must never pull another project's files into the list.
    static func read(at folder: URL, device: UInt64, inode: UInt64) throws -> Self {
        let directory = Darwin.open(folder.path, O_RDONLY | O_NOFOLLOW | O_DIRECTORY | O_CLOEXEC)
        guard directory >= 0 else { throw MeetingFailure("Project folder unavailable. Choose it again or remove it.") }
        defer { Darwin.close(directory) }
        var info = stat()
        guard fstat(directory, &info) == 0, UInt64(bitPattern: Int64(info.st_dev)) == device, info.st_ino == inode else {
            throw MeetingFailure("The project folder changed. Choose it again before including files.")
        }
        let entries = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isAliasFileKey], options: .skipsHiddenFiles)
        var result = Self()
        var total = 0
        for url in entries.sorted(by: { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }) {
            try Task.checkCancellation()
            let name = url.lastPathComponent
            let type = url.pathExtension.lowercased()
            guard ["txt", "md", "markdown", "pdf"].contains(type), !name.hasPrefix("."),
                  (try? url.resourceValues(forKeys: [.isAliasFileKey]).isAliasFile) == false else { result.skipped += 1; continue }
            guard result.items.count < 200, total < 4_000_000 else { result.skipped += 1; continue }
            result.add(name, type: type, directory: directory, total: &total)
        }
        return result
    }

    static func picked(_ urls: [URL]) throws -> Self {
        var result = Self()
        var total = 0
        for url in urls {
            try Task.checkCancellation()
            let name = url.lastPathComponent
            let type = url.pathExtension.lowercased()
            guard url.isFileURL, !name.hasPrefix("."), ["md", "markdown", "txt", "pdf"].contains(type),
                  result.items.count < 200, total < 4_000_000 else { result.skipped += 1; continue }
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
            items.append(.init(kind: .document, label: name, text: text))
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
