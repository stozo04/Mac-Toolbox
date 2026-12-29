import Foundation

extension MeetingEvaluation {
    /// All completed live checks, including silence. A request and a
    /// response can use different tiers. Warm-up requests are excluded.
    struct TierCounts {
        let fast: Int
        let standard: Int
        let unreported: Int

        var total: Int { fast + standard + unreported }

        static func sum(_ runs: [InterviewRun]) -> Self {
            let values = runs.compactMap(\.receipts)
            return Self(fast: values.reduce(0) { $0 + $1.fast },
                        standard: values.reduce(0) { $0 + $1.standard },
                        unreported: values.reduce(0) { $0 + $1.unreported })
        }
    }

    struct FastPair: Identifiable {
        let off: InterviewRun
        let on: InterviewRun
        var id: String { off.id }

        struct Question: Identifiable {
            let off: InterviewSample
            let on: InterviewSample
            var id: InterviewQuestion { off.id }

            /// Count speed only on like-for-like successes. A quick
            /// incomplete answer never gets credit for being faster.
            var change: Int? {
                guard off.useful, on.useful, let first = off.opening, let second = on.opening else { return nil }
                return second - first
            }

            var comparison: String {
                guard let change else {
                    if off.useful { return "Only Off was useful" }
                    if on.useful { return "Only On was useful" }
                    return "Neither was useful"
                }
                if change == 0 { return "Same time" }
                return "\(change < 0 ? "On" : "Off") by \(abs(change).formatted()) ms"
            }

            /// Report the largest measured saving, even if another stage
            /// offset part of it. Timing alone cannot identify a service tier.
            var explanation: String? {
                guard let change else {
                    if let gap = off.shortfall, gap == on.shortfall { return "Both · " + gap }
                    let notes = [off.shortfall.map { "Off · " + $0 }, on.shortfall.map { "On · " + $0 }].compactMap { $0 }
                    return notes.isEmpty ? nil : notes.joined(separator: "\n")
                }
                guard change != 0 else { return nil }
                let (mode, earlier, later) = change < 0 ? ("On", on, off) : ("Off", off, on)
                guard let send = earlier.sent, let otherSend = later.sent,
                      let text = earlier.toFirstText, let otherText = later.toFirstText,
                      let display = earlier.toVisible, let otherDisplay = later.toVisible else { return nil }
                let saved = max(otherSend - send, otherText - text, otherDisplay - display)
                let amount = saved.formatted() + " ms"
                if saved == otherSend - send { return "\(mode) started sending \(amount) earlier." }
                if saved == otherText - text { return "\(mode) spent \(amount) less waiting for first text." }
                return "\(mode) took \(amount) less from first text to display."
            }
        }

        func questions(_ topic: InterviewTopic) -> [Question] {
            off.score(topic).samples.compactMap { answer in
                guard let other = on.samples.first(where: { $0.id == answer.id }) else { return nil }
                return Question(off: answer, on: other)
            }
        }
    }

    static var fastPairs: [FastPair] {
        interviews.filter { $0.version == .after }.compactMap { off in
            guard let on = fastRequested.first(where: { $0.id == off.id }) else { return nil }
            return FastPair(off: off, on: on)
        }
    }

    static var fastCSV: String {
        exportInterviews(fastPairs.flatMap { [("0", $0.off), ("1", $0.on)] }, tiers: true)
    }
}
