import Foundation

enum VaultExportError: LocalizedError {
    case insideVault

    var errorDescription: String? { "Choose a folder outside the vault." }
}

enum VaultExport {
    private static let chunkBytes = 4 << 20

    /// Written to macOS's own staging folder for the destination's disk and put in place whole, so a download that is
    /// stopped leaves no part of itself behind and never damages a file it was going to replace.
    @concurrent static func copy(_ file: URL, to destination: URL) async throws {
        let files = FileManager.default
        let staging = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: destination, create: true)
        defer { try? files.removeItem(at: staging) }
        let staged = staging.appendingPathComponent(UUID().uuidString)
        try write(file, to: staged)
        try keepDates(of: file, on: staged)
        try Task.checkCancellation()
        _ = try files.replaceItemAt(destination, withItemAt: staged, options: .usingNewMetadataOnly)
    }

    private static func write(_ file: URL, to staged: URL) throws {
        let source = try FileHandle(forReadingFrom: file)
        defer { try? source.close() }
        try Data().write(to: staged, options: .withoutOverwriting)
        let target = try FileHandle(forWritingTo: staged)
        defer { try? target.close() }
        while try copyChunk(from: source, to: target) { try Task.checkCancellation() }
    }

    private static func copyChunk(from source: FileHandle, to target: FileHandle) throws -> Bool {
        try autoreleasepool {
            guard let chunk = try source.read(upToCount: chunkBytes), !chunk.isEmpty else { return false }
            try target.write(contentsOf: chunk)
            return true
        }
    }

    private static func keepDates(of file: URL, on copy: URL) throws {
        let dates = try FileManager.default.attributesOfItem(atPath: file.path).filter { $0.key == .creationDate || $0.key == .modificationDate }
        try FileManager.default.setAttributes(dates, ofItemAtPath: copy.path)
    }
}
