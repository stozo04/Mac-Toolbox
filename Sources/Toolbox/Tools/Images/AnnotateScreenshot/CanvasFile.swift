import AppKit
import ImageIO
import UniformTypeIdentifiers

/// A picture is part of the document. The file carries upright PNG pixels, never a reference to the original.
struct CanvasPicture: Codable, Equatable {
    let image: CGImage

    // Resizing and moving a picture never changes its pixels. Keep the encoded data so repeated
    // saves and duplicates reuse it, including images loaded from an existing canvas.
    fileprivate let png: Data

    init(_ image: CGImage) throws {
        try CanvasFile.PictureBudget().include(width: image.width, height: image.height, bytes: 0)
        self.image = image
        png = try AnnotateScreenshot.encode(image, as: .png, quality: 1)
    }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.image === rhs.image }

    init(from decoder: Decoder) throws {
        let data = try decoder.singleValueContainer().decode(Data.self)
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetType(source) as String? == UTType.png.identifier,
              CGImageSourceGetStatus(source) == .statusComplete,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int
        else { throw CanvasFile.Problem.invalid }

        // Check the header against the whole document's remaining budget before creating a bitmap.
        let budget = decoder.userInfo[CanvasFile.PictureBudget.key] as? CanvasFile.PictureBudget ?? CanvasFile.PictureBudget()
        try budget.include(width: width, height: height, bytes: data.count)
        guard let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary),
              image.width == width, image.height == height else { throw CanvasFile.Problem.invalid }
        self.image = image
        png = data
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(png)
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
    private static let maxPixels = 128_000_000
    private var version = 1
    private var copyBase: String?
    var showsGrid: Bool
    var marks: [Annotation]

    init(showsGrid: Bool, marks: [Annotation]) {
        // Earlier readers would silently show erased portions of a shape or text again.
        if marks.contains(where: { $0.cuts != nil }) { version = 2 }
        self.showsGrid = showsGrid
        self.marks = marks
    }

    /// One budget per file, shared by all the pictures decoded from it.
    fileprivate final class PictureBudget {
        static let key = CodingUserInfoKey(rawValue: "canvasPictureBudget")!
        private var pixels: Int
        private var bytes = maxBytes

        init(pixelLimit: Int = maxPixels) { pixels = min(pixelLimit, maxPixels) }

        func include(width: Int, height: Int, bytes count: Int) throws {
            guard width > 0, height > 0 else { throw Problem.invalid }
            guard width <= pixels / height, count <= bytes else { throw Problem.tooLarge }
            pixels -= width * height
            bytes -= count
        }

        func include(_ picture: CanvasPicture) throws {
            try include(width: picture.image.width, height: picture.image.height, bytes: picture.png.count)
        }
    }

    /// Check the original pixels, even if a picture has been resized on the canvas. Apply the
    /// same limits to drops, pastes and duplicates as to documents we reopen.
    static func validatePictures(in marks: [Annotation], adding extra: CanvasPicture? = nil) throws {
        let budget = PictureBudget()
        for mark in marks {
            if let picture = mark.picture { try budget.include(picture) }
        }
        if let extra { try budget.include(extra) }
    }

    /// Validate both directions so a saved document can always be opened by this version.
    private func validate() throws {
        guard (1...2).contains(version) else { throw Problem.unsupported }
        guard Set(marks.map(\.id)).count == marks.count else { throw Problem.invalid }
        let shapes = Set(marks.filter { $0.kind.supportsLabel }.map(\.id))
        try Self.validatePictures(in: marks)
        for mark in marks {
            if let cuts = mark.cuts {
                guard version >= 2, mark.kind.supportsEraserMask, cuts.allSatisfy(\.isValid) else { throw Problem.invalid }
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

    static func read(_ url: URL, pixelLimit: Int = maxPixels) throws -> Self {
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard info.isRegularFile == true else { throw Problem.invalid }
        guard let size = info.fileSize, size <= maxBytes else { throw Problem.tooLarge }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        let decoder = PropertyListDecoder()
        decoder.userInfo[PictureBudget.key] = PictureBudget(pixelLimit: pixelLimit)
        var file: Self
        do {
            file = try decoder.decode(Self.self, from: data)
        } catch let problem as Problem {
            throw problem
        } catch {
            // Do not surface raw decoding errors, which may include private document text.
            throw Problem.invalid
        }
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

/// Take a snapshot on click, then serialize and write off the main thread. Waiting for the
/// previous write also keeps numbering unique when two windows save at the same time.
@MainActor
final class CanvasSaves {
    static let shared = CanvasSaves(quit: .shared)

    private var pending: [Task<Bool, Never>] = []

    init(quit: QuitPreparation) {
        quit.add(patience: .seconds(15), mayQuitUnfinished: { false }) { [weak self] in
            guard let jobs = self?.pending, !jobs.isEmpty else { return nil }
            // Every save already requested must succeed, even if a later window saves successfully.
            return Task {
                var succeeded = true
                for job in jobs where await !job.value { succeeded = false }
                return succeeded
            }
        }
    }

    func enqueue(_ file: CanvasFile, name: String, into folder: URL,
                 completion: @escaping (Result<URL, Error>) -> Void) -> Task<Bool, Never> {
        let task = Task { [previous = pending.last] in
            _ = await previous?.value
            let result = await Task.detached(priority: .userInitiated) {
                try file.save(name: name, into: folder)
            }.result
            pending.removeFirst()
            completion(result)
            if case .success = result { return true }
            return false
        }
        pending.append(task)
        return task
    }
}
