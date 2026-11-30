import AudioToolbox
import AVFoundation
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum VaultMoveError: LocalizedError, Equatable {
    case unsupportedType
    case insidePhotosLibrary
    case notDownloaded
    case alreadyInVault
    case link
    case holdsOnlySound(named: String)
    case notOpenable
    case copyDiffers
    case interrupted
    case changedWhileMoving
    case unreadable
    case vaultNotOpen
    case busy
    case notSaved(String)
    case originalKept(String, copy: URL)

    /// The copy's path names a file inside the vault, so it is dropped before the error is logged.
    var withoutVaultPath: VaultMoveError {
        if case .originalKept(let reason, _) = self { return .originalKept(reason, copy: URL(fileURLWithPath: "/")) }
        return self
    }

    var errorDescription: String? {
        switch self {
        case .unsupportedType: "Only photos and videos can go in the vault."
        case .insidePhotosLibrary: "It's inside a Photos library. Export it from Photos first, then delete it there."
        case .notDownloaded: "It's in iCloud and not downloaded to this Mac yet."
        case .alreadyInVault: "It's already in the vault."
        case .link: "It's a link to a file stored somewhere else. Add the file itself."
        case .holdsOnlySound(let named): "It's named .\(named) but holds only sound, not a photo or video, so it wasn't added."
        case .notOpenable: "This Mac can't open it as a photo or video, so it wasn't added. It may be a format macOS can't play, damaged, or have the wrong file extension."
        case .changedWhileMoving: "It changed while it was being moved, so the original was kept. Try again."
        case .interrupted: "Moving stopped when the vault locked, so the original was kept."
        case .copyDiffers: "The copy in the vault didn't match the original, so the original was kept."
        case .unreadable: "The copy in the vault couldn't be opened, so the original was kept."
        case .vaultNotOpen: "The vault closed before it was safely inside, so the original was kept."
        case .busy: "The vault is busy moving other files in. Try again when it's done."
        case .notSaved(let reason): "The copy in the vault couldn't be saved to the disk, so the original was kept: \(reason)"
        case .originalKept(let reason, _): "It's in the vault, but the original couldn't be deleted: \(reason)"
        }
    }
}

struct VaultMoveFailure: Identifiable, Equatable {
    let id = UUID()
    let name: String
    let reason: String
    var source: URL?
}

enum VaultMover {
    static let photosLibraryExtension = "photoslibrary"
    private static let chunkSize = 4 * 1024 * 1024
    private static let decodeCheckPixels = 64

    static func expand(_ urls: [URL]) -> [URL] {
        urls.flatMap { url -> [URL] in
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder), isFolder.boolValue,
                  url.pathExtension.lowercased() != photosLibraryExtension else { return [url] }
            let walker = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey],
                                                        options: [.skipsHiddenFiles, .skipsPackageDescendants])
            return (walker?.allObjects as? [URL] ?? []).filter { VaultItem.kind(of: $0) != nil }
        }
    }

    static func check(_ source: URL, vaultRoot: URL) throws {
        let places = [source.standardizedFileURL, resolvingFolders(of: source)]
        let vaultPaths = [vaultRoot.standardizedFileURL.path, vaultRoot.resolvingSymlinksInPath().path]
        if places.contains(where: { place in vaultPaths.contains { place.path.hasPrefix($0 + "/") } }) {
            throw VaultMoveError.alreadyInVault
        }
        if places.contains(where: { $0.pathComponents.contains { $0.lowercased().hasSuffix("." + photosLibraryExtension) } }) {
            throw VaultMoveError.insidePhotosLibrary
        }
        guard VaultItem.kind(of: source) != nil else { throw VaultMoveError.unsupportedType }
        if isLink(source) { throw VaultMoveError.link }
        let values = try? source.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey])
        if values?.isUbiquitousItem == true, values?.ubiquitousItemDownloadingStatus != .current {
            throw VaultMoveError.notDownloaded
        }
    }

    @concurrent static func move(_ source: URL, into vaultRoot: URL, requiresMountedVolume: Bool = true,
                                 flush: @Sendable (URL) throws -> Void = flushToDisk) async throws -> URL {
        try check(source, vaultRoot: vaultRoot)
        try await requireOpens(source)
        let vaultVolume = try requiresMountedVolume ? mountedVolume(at: vaultRoot) : nil
        let before = try fingerprint(source)
        let destination = uniqueDestination(for: visibleName(source.lastPathComponent), in: vaultRoot)
        let created = try copyAsNewFile(source, to: destination)
        do {
            try await verify(copy: destination, of: source)
            guard !Task.isCancelled, copyIsStillThere(destination, matching: source) else { throw VaultMoveError.interrupted }
            guard try fingerprint(source) == before else { throw VaultMoveError.changedWhileMoving }
            try flush(destination)
            if let vaultVolume { try require(destination, isOn: vaultVolume, mountedAt: vaultRoot) }
        } catch {
            removeIfStill(created, at: destination)
            throw error
        }
        do {
            try FileManager.default.removeItem(at: source)
        } catch {
            throw VaultMoveError.originalKept(error.localizedDescription, copy: destination)
        }
        return destination
    }

    struct FileIdentity: Equatable {
        let device: dev_t
        let node: ino_t
    }

    /// The copy is made with O_EXCL and written through that one open file, so it is this move's own from first byte to
    /// last: if the vault closes mid-copy, the same path names another file, in the plain folder underneath, which is never
    /// written to and whose identity will not match.
    static func copyAsNewFile(_ source: URL, to destination: URL) throws -> FileIdentity {
        let from = open(source.path, O_RDONLY)
        guard from >= 0 else { throw systemError() }
        defer { close(from) }
        let to = open(destination.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard to >= 0 else { throw errno == EEXIST ? CocoaError(.fileWriteFileExists) : systemError() }
        defer { close(to) }
        var facts = stat()
        guard fstat(to, &facts) == 0 else { throw systemError() }
        let made = FileIdentity(device: facts.st_dev, node: facts.st_ino)
        guard fcopyfile(from, to, nil, copyfile_flags_t(COPYFILE_ALL)) == 0 else {
            let failure = systemError()
            removeIfStill(made, at: destination)
            throw failure
        }
        return made
    }

    static func removeIfStill(_ made: FileIdentity, at url: URL) {
        if fileIdentity(of: url) == made { try? FileManager.default.removeItem(at: url) }
    }

    static func fileIdentity(of url: URL) -> FileIdentity? {
        var facts = stat()
        guard lstat(url.path, &facts) == 0 else { return nil }
        return FileIdentity(device: facts.st_dev, node: facts.st_ino)
    }

    private static func systemError() -> Error { POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }

    static func mountedVolume(at vaultRoot: URL) throws -> NSObject {
        guard VaultThumbnails.isMountedVolume(vaultRoot.path), let volume = volumeIdentifier(of: vaultRoot) else {
            throw VaultMoveError.vaultNotOpen
        }
        return volume
    }

    static func require(_ copy: URL, isOn vaultVolume: NSObject, mountedAt vaultRoot: URL) throws {
        guard try mountedVolume(at: vaultRoot).isEqual(vaultVolume), volumeIdentifier(of: copy)?.isEqual(vaultVolume) == true else {
            throw VaultMoveError.vaultNotOpen
        }
    }

    private static func volumeIdentifier(of url: URL) -> NSObject? {
        let fresh = URL(fileURLWithPath: url.path)
        return (try? fresh.resourceValues(forKeys: [.volumeIdentifierKey]))?.volumeIdentifier as? NSObject
    }

    static func flushToDisk(_ file: URL) throws {
        let descriptor = open(file.path, O_RDONLY)
        guard descriptor >= 0 else { throw VaultMoveError.notSaved(String(cString: strerror(errno))) }
        defer { close(descriptor) }
        guard fcntl(descriptor, F_FULLFSYNC) == 0 || fsync(descriptor) == 0 else {
            throw VaultMoveError.notSaved(String(cString: strerror(errno)))
        }
    }

    struct Fingerprint: Equatable {
        let size: Int
        let modified: Date?
    }

    static func fingerprint(_ url: URL) throws -> Fingerprint {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        return Fingerprint(size: (attributes[.size] as? NSNumber)?.intValue ?? -1, modified: attributes[.modificationDate] as? Date)
    }

    static func visibleName(_ name: String) -> String {
        let trimmed = String(name.drop { $0 == "." })
        return trimmed.isEmpty ? "Untitled" : trimmed
    }

    static func resolvingFolders(of url: URL) -> URL {
        url.deletingLastPathComponent().resolvingSymlinksInPath().appendingPathComponent(url.lastPathComponent)
    }

    static func copyIsStillThere(_ copy: URL, matching original: URL) -> Bool {
        guard let copySize = try? fileSize(copy), let originalSize = try? fileSize(original) else { return false }
        return copySize == originalSize
    }

    static func uniqueDestination(for name: String, in folder: URL) -> URL {
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var candidate = folder.appendingPathComponent(name)
        var number = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            let numbered = ext.isEmpty ? "\(base) \(number)" : "\(base) \(number).\(ext)"
            candidate = folder.appendingPathComponent(numbered)
            number += 1
        }
        return candidate
    }

    static func verify(copy: URL, of original: URL) async throws {
        guard await opens(copy) else { throw VaultMoveError.unreadable }
        guard try fileSize(copy) == fileSize(original), try sha256(copy) == sha256(original) else {
            throw VaultMoveError.copyDiffers
        }
    }

    static func requireOpens(_ source: URL) async throws {
        if await opens(source) { return }
        guard !Task.isCancelled else { throw VaultMoveError.interrupted }
        throw holdsSound(source) ? VaultMoveError.holdsOnlySound(named: source.pathExtension.lowercased()) : VaultMoveError.notOpenable
    }

    private static func holdsSound(_ url: URL) -> Bool {
        var file: AudioFileID?
        guard AudioFileOpenURL(url as CFURL, .readPermission, 0, &file) == noErr, let file else { return false }
        AudioFileClose(file)
        return true
    }

    static func isLink(_ url: URL) -> Bool {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return false }
        return (info.st_mode & S_IFMT) == S_IFLNK || info.st_nlink > 1
    }

    static func sha256(_ url: URL) throws -> Data {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: chunkSize), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return Data(hasher.finalize())
    }

    @concurrent static func opens(_ url: URL) async -> Bool {
        switch VaultItem.kind(of: url) {
        case .image:
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  CGImageSourceGetStatus(source) == .statusComplete, CGImageSourceGetCount(source) > 0 else { return false }
            if CGImageSourceGetType(source) as String? == UTType.png.identifier, !hasPNGEndChunk(url) { return false }
            let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                            kCGImageSourceThumbnailMaxPixelSize: decodeCheckPixels]
            return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) != nil
        case .video:
            return (try? await AVURLAsset(url: url).load(.isReadable)) == true
        case nil:
            return false
        }
    }

    /// ImageIO reports a truncated PNG as complete and makes a thumbnail from the rows it has; walking chunks to `IEND`
    /// proves the file was not cut off.
    private static func hasPNGEndChunk(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let pngSignature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        guard let signature = try? handle.read(upToCount: 8), Array(signature) == pngSignature else { return false }
        let fileSize = (try? handle.seekToEnd()) ?? 0
        var offset: UInt64 = 8
        while offset + 12 <= fileSize {
            guard (try? handle.seek(toOffset: offset)) != nil,
                  let header = try? handle.read(upToCount: 8), header.count == 8 else { return false }
            let bytes = Array(header)
            let length = UInt64(bytes[0]) << 24 | UInt64(bytes[1]) << 16 | UInt64(bytes[2]) << 8 | UInt64(bytes[3])
            guard length <= fileSize - offset - 12 else { return false }
            if bytes[4] == 0x49, bytes[5] == 0x45, bytes[6] == 0x4E, bytes[7] == 0x44 { return true }
            offset += 12 + length
        }
        return false
    }

    private static func fileSize(_ url: URL) throws -> Int {
        let size = try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber
        return size?.intValue ?? -1
    }
}
