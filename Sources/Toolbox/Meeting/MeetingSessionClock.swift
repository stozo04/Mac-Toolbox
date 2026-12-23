import Foundation

/// A meeting can span several independent capture sessions. Only time spent
/// listening counts toward the timer. The wall clock still reflects each speaker's actual time.
struct MeetingSessionClock {
    var file: MeetingReplay?
    private(set) var start = 0.0
    private(set) var offset = 0.0
    private(set) var wallStart = Date()
    private(set) var parts = 0
    private(set) var speakers = 0
    private var partSpeakers = Set<Int>()
    private var highestSpeaker = 0
    private var speakerOffset = 0
    private var frozen: Double?

    init(file: URL? = nil) { self.file = file.map(MeetingReplay.init) }

    var elapsed: Double {
        if let frozen { return frozen }
        return start > 0 ? offset + (MeetingMetrics.now - start) / 1_000 : 0
    }

    mutating func begin(at time: Double) {
        offset = frozen ?? 0
        frozen = nil
        start = time
        wallStart = Date().addingTimeInterval((time - MeetingMetrics.now) / 1_000)
        parts += 1
        // The diarizer starts over. A new "Speaker 1" might be a different guest.
        speakerOffset = highestSpeaker
        partSpeakers.removeAll()
    }

    mutating func freeze() {
        frozen = elapsed
    }

    mutating func adjusted(_ turn: MeetingUtterance) -> MeetingUtterance {
        var result = turn
        result.offset += offset
        if let end = turn.endOffset { result.endOffset = end + offset }
        if let frozen { self.frozen = max(frozen, result.offset) }
        if let id = turn.speaker, turn.track == .system {
            result.speaker = id + speakerOffset
            highestSpeaker = max(highestSpeaker, id + speakerOffset)
            if turn.final {
                partSpeakers.insert(id)
                speakers = max(speakers, partSpeakers.count)
            }
        }
        return result
    }
}
