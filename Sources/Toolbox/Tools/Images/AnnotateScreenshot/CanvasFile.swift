import AppKit
import ImageIO
import UniformTypeIdentifiers

/// A picture is part of the document. The file carries upright PNG pixels, never a reference to the original.
struct CanvasPicture: Codable, Equatable {
    let image: CGImage

    init(_ image: CGImage) { self.image = image }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.image === rhs.image }

    init(from decoder: Decoder) throws {
        let data = try decoder.singleValueContainer().decode(Data.self)
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetType(source) as String? == UTType.png.identifier,
              CGImageSourceGetStatus(source) == .statusComplete,
              let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { throw CanvasFile.Problem.invalid }
        self.image = image
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(AnnotateScreenshot.encode(image, as: .png, quality: 1))
    }
}

struct CanvasFile: Codable {
    static let ext = "toolboxcanvas"
    static var types: [UTType] { UTType(filenameExtension: ext).map { [$0] } ?? [] }

    /// Reopening "Plan 2027 2" should produce "Plan 2027 3". Only strip a counter added by
    /// Toolbox, preserving a document's own trailing numbers and any later rename in Finder.
    func baseName(of url: URL) -> String {
        let name = url.deletingPathExtension().lastPathComponent
        if let copyBase, !copyBase.isEmpty, name.hasPrefix(copyBase + " "),
           let suffix = Int(name.dropFirst(copyBase.count + 1)), suffix >= 2 {
            return copyBase
        }
        // Earlier copies of automatically named drawings didn't record the base.
        return name.replacingOccurrences(of: #"^(Canvas \d{4}-\d{2}-\d{2} at \d{2}\.\d{2}\.\d{2})(?: \d+)+$"#,
                                         with: "$1", options: .regularExpression)
    }

    enum Problem: LocalizedError {
        case invalid, unsupported, tooLarge

        var errorDescription: String? {
            switch self {
            case .invalid: "This file isn’t a readable Toolbox canvas."
            case .unsupported: "This canvas needs a newer version of Toolbox."
            case .tooLarge: "This canvas is too large to save or open. Try using smaller pictures."
            }
        }
    }

    private static let maxBytes = 256 * 1_024 * 1_024
    private var version = 1
    private var copyBase: String?
    var showsGrid: Bool
    var marks: [Annotation]

    init(showsGrid: Bool, marks: [Annotation]) {
        self.showsGrid = showsGrid
        self.marks = marks
    }

    /// Validate both directions so a saved document can always be opened by this version.
    private func validate() throws {
        guard version == 1 else { throw Problem.unsupported }
        guard Set(marks.map(\.id)).count == marks.count else { throw Problem.invalid }
        let shapes = Set(marks.filter { $0.kind.supportsLabel }.map(\.id))
        // Compressed size alone cannot bound the memory occupied when drawing embedded PNGs.
        var remainingPixels = 128_000_000
        for mark in marks {
            if let image = mark.picture?.image {
                guard image.height > 0, image.width <= remainingPixels / image.height else { throw Problem.tooLarge }
                remainingPixels -= image.width * image.height
            }
            guard mark.kind.draws, mark.kind.available(onCanvas: true),
                  mark.kind == .image ? mark.picture != nil : mark.picture == nil,
                  mark.kind != .pen || !mark.points.isEmpty,
                  mark.number > 0, mark.number <= max(1, marks.count),
                  Self.valid(mark.start), Self.valid(mark.end), mark.points.allSatisfy(Self.valid),
                  (1...12).contains(mark.style.width), (10...90).contains(mark.style.textSize), (1...8).contains(mark.style.blurAmount),
                  [mark.style.color.red, mark.style.color.green, mark.style.color.blue].allSatisfy({ (0...1).contains($0) })
            else { throw Problem.invalid }
            let targets = [mark.startShape, mark.endShape].compactMap { $0 }
            guard targets.isEmpty || (mark.kind == .arrow && Set(targets).count == targets.count && targets.allSatisfy(shapes.contains))
            else { throw Problem.invalid }
        }
    }

    private static func valid(_ point: CGPoint) -> Bool {
        point.x.isFinite && point.y.isFinite && abs(point.x) < 1e12 && abs(point.y) < 1e12
    }

    static func read(_ url: URL) throws -> Self {
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard info.isRegularFile == true else { throw Problem.invalid }
        guard let size = info.fileSize, size <= maxBytes else { throw Problem.tooLarge }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        // Do not surface raw decoding errors, which may include private document text.
        guard var file = try? PropertyListDecoder().decode(Self.self, from: data) else { throw Problem.invalid }
        try file.validate()
        CanvasConnections.refresh(in: &file.marks)
        return file
    }

    func save(name: String, into folder: URL) throws -> URL {
        try validate()
        let url = BatchFiles.uniqueURL(in: folder, name: name, ext: Self.ext)
        var file = self
        file.copyBase = url.deletingPathExtension().lastPathComponent == name ? nil : name
        let data = try PropertyListEncoder().encode(file)
        guard data.count <= Self.maxBytes else { throw Problem.tooLarge }
        try data.write(to: url, options: .withoutOverwriting)
        return url
    }
}
