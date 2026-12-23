import Foundation

func meetingCount(_ count: Int, _ noun: String) -> String {
    "\(count) \(noun)" + (count == 1 ? "" : "s")
}

enum MeetingTab: String, CaseIterable, Identifiable {
    case current = "Current", calendar = "Calendar", history = "History", sources = "Sources", evals = "Evals", settings = "Settings"
    var id: Self { self }
    var symbol: String {
        switch self {
        case .current: "waveform"
        case .calendar: "calendar"
        case .history: "clock.arrow.circlepath"
        case .sources: "book.closed"
        case .evals: "chart.bar.xaxis"
        case .settings: "slider.horizontal.3"
        }
    }
}

enum MeetingMode: Int, CaseIterable, Identifiable, Sendable {
    case local, both, chatGPT
    var id: Self { self }
    var localEnabled: Bool { self != .chatGPT }
    var onlineEnabled: Bool { self != .local }
    var explanation: String {
        switch self {
        case .local: "Answers stay on this Mac."
        case .both: "Quick local cue, then a ChatGPT answer."
        case .chatGPT: "Saved matches appear while ChatGPT answers."
        }
    }
    var title: String {
        switch self {
        case .local: "Local"
        case .both: "Local + ChatGPT"
        case .chatGPT: "ChatGPT"
        }
    }
}

enum MeetingPrep: String, Codable, CaseIterable, Identifiable {
    case none = "Off", hr = "HR", coding = "Coding", both = "HR + Coding"
    var id: Self { self }
    var includesHR: Bool { self == .hr || self == .both }
    var includesCode: Bool { self == .coding || self == .both }
    static func suggestion(_ title: String) -> Self {
        let text = title.lowercased()
        let code = ["coding", "technical", "engineering interview", "system design", "pair programming"].contains(where: text.contains)
        let hr = ["interview", "recruiter", "screening", "behavioral", "hr screen"].contains(where: text.contains)
        if code && hr { return .both }
        if code { return .coding }
        return hr ? .hr : .none
    }
}

enum MeetingTrack: String, Codable, Sendable {
    case microphone = "You", system = "Call"
}

struct MeetingTurn: Codable, Equatable, Identifiable, Sendable {
    var id = UUID().uuidString
    var text: String
    var final: Bool
    var offset: Double
    var sequence: Int
    var track: MeetingTrack?
    var speaker: Int?
    var overlap: Bool?
    var spokenAt: Date?
    var speakerKey: String? {
        guard overlap != true else { return nil }
        if track == .microphone { return "mic" }
        if let speaker { return "speaker-\(speaker)" }
        return "turn-" + id
    }
    var label: String {
        if overlap == true { return "Overlapping voices" }
        if let speaker, track == .system { return "Speaker \(speaker)" }
        return track?.rawValue ?? "Audio"
    }
}

struct MeetingInvite: Codable, Equatable, Identifiable, Sendable {
    let id: String
    var title: String
    var start: Date
    var end: Date
    var guests: [String] = []
    var organizer: String?
    var place: String?
    var agenda: String?
    var time: String { start.formatted(date: .abbreviated, time: .shortened) + " – " + end.formatted(date: .omitted, time: .shortened) }
}

struct MeetingRecord: Codable, Equatable, Identifiable, Sendable {
    var id = UUID().uuidString.lowercased()
    var title: String
    var notes: String
    var startedAt = ISO8601DateFormatter().string(from: Date())
    var endedAt: String?
    var status = "listening"
    var error: String?
    var segments: [MeetingTurn] = []
    var input: String
    var model: String
    var invite: MeetingInvite?
    var speakerNames: [String: String]?
    var generatedNotes: MeetingGeneratedNotes?
    var isUnfinished: Bool { ["connecting", "listening", "paused", "stopping"].contains(status) }

    func name(for turn: MeetingTurn) -> String {
        if let key = turn.speakerKey, let name = speakerNames?[key], !name.isEmpty { return name }
        return turn.label
    }

    static func date(_ text: String) -> Date? {
        let reader = ISO8601DateFormatter()
        if let date = reader.date(from: text) { return date }
        reader.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return reader.date(from: text)
    }

    /// Imported meetings can use different UTC offsets. Parse each date once per sort.
    static func newestFirst(_ records: some Sequence<Self>) -> [Self] {
        var dated: [(item: MeetingRecord, start: Date)] = records.map { ($0, date($0.startedAt) ?? Date.distantPast) }
        dated.sort { left, right in
            if left.start == right.start { return left.item.id < right.item.id }
            return left.start > right.start
        }
        return dated.map { $0.item }
    }

    func validated() throws -> Self {
        guard Self.safeID(id), Self.date(startedAt) != nil, segments.count <= 100_000,
              Set(segments.map(\.id)).count == segments.count,
              segments.allSatisfy({ !$0.id.isEmpty && $0.offset.isFinite && (0...31_536_000).contains($0.offset) }) else {
            throw MeetingFailure("Invalid meeting data. The original file is unchanged.")
        }
        var record = self
        if isUnfinished { record.status = "interrupted" }
        record.segments.sort { $0.sequence < $1.sequence }
        return record
    }

    static func safeID(_ name: String) -> Bool {
        (1...64).contains(name.utf8.count) && name.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) || $0 == 45 }
    }
}

struct MeetingFact: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var topic: String
    var fact: String
    var origin: String
    var date = Date()
    var question = ""
    var company: String?
}

struct MeetingSettings: Codable, Equatable {
    var microphoneID = ""
    var microphone = true
    var system = false
    var includeInvite = false
    var hideCompact = false
    var nvidia = false
    var labelSpeakers = true
    var folder: String?
    var folderID: MeetingFolderID?
    var calendarID: String?
    var autofill = true
    var name = ""
    var requireName: Bool? // Older settings predate this preference.
    var lastWarmup: MeetingWarmupRecord?
    var preferredChatModel: String?
    var preferredLiveEfforts: [String: String]?
    var engine: String { nvidia ? "NVIDIA Nemotron + Parakeet" : "Apple Speech" }
    var input: String { microphone ? (system ? "Microphone + system audio" : "Microphone") : "System audio" }
}

struct MeetingDraft: Codable, Equatable {
    var title = ""
    var notes = ""
    var edited = false
}

func meetingClock(_ seconds: TimeInterval) -> String {
    let time = max(0, Int(seconds))
    return String(format: "%02d:%02d", time / 60, time % 60)
}
