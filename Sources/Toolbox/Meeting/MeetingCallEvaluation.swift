import Foundation

/// Frozen measurements of the current coach on a synthetic two-track call.
/// This study uses the five fictional practice questions in the guide.
/// It is independent of the older model-only study and its estimated timings.
extension MeetingEvaluation {
    struct CallSample: Identifiable {
        let id: Question
        let sent: Int?
        let opening: Int?
        let complete: Int?
        let words: Int?
        let socket: Bool?
        let issue: String?

        var useful: Bool { opening != nil && issue == nil }

        init(_ id: Question, _ sent: Int?, _ opening: Int?, _ complete: Int?, _ words: Int?, _ socket: Bool?, issue: String? = nil) {
            self.id = id
            self.sent = sent
            self.opening = opening
            self.complete = complete
            self.words = words
            self.socket = socket
            self.issue = issue
        }

        // The following question can begin while the previous answer
        // is still on its way. Keep late arrivals separate from misses.
        var nextQuestion: Int? {
            switch id {
            case .a: 6_180
            case .b: 5_520
            case .c: 6_300
            case .d: 5_340
            case .e: nil
            }
        }

        var beforeReply: Bool { useful && (opening.map { $0 < 1_240 } ?? false) }
        var fast: Bool { useful && (opening.map { $0 < 1_000 } ?? false) }
        var late: Bool {
            guard let opening, let nextQuestion else { return false }
            return opening >= nextQuestion
        }

        var status: String {
            guard opening != nil else { return "Missed" }
            if issue != nil { return "Incomplete" }
            if late { return "Next question" }
            return beforeReply ? "Before reply" : "After reply began"
        }
    }

    struct CallSeries: Identifiable {
        let model: Model
        let effort: MeetingEffort
        let checks: Int
        let samples: [CallSample]
        var id: String { model.rawValue + "/" + effort.rawValue }
        var label: String { model.rawValue + " · " + (effort == .xhigh ? "X-High" : effort.title) }
        var delivered: Int { samples.compactMap(\.opening).count }
        var useful: Int { samples.filter(\.useful).count }
        var beforeReply: Int { samples.filter(\.beforeReply).count }
        var late: Int { samples.filter(\.late).count }
        var underSecond: Int { samples.filter(\.fast).count }

        func median(_ key: KeyPath<CallSample, Int?>) -> Double? {
            let values = samples.filter(\.useful).compactMap { $0[keyPath: key] }.sorted()
            guard !values.isEmpty else { return nil }
            return Double(values[(values.count - 1) / 2] + values[values.count / 2]) / 2
        }

        // With at most five observations the nearest-rank p95 is the slowest.
        var p95: Int? { samples.filter(\.useful).compactMap(\.opening).max() }
    }

    static let calls: [CallSeries] = [
        .init(model: .astra, effort: .low, checks: 11, samples: [
            .init(.a, 104, 2_048, 2_048, 7, true),
            .init(.b, 142, 2_510, 2_510, 14, true),
            .init(.c, 130, 2_667, 3_035, 16, true),
            .init(.d, 145, 1_640, 1_640, 7, true),
            .init(.e, 114, 2_267, 2_501, 17, true)
        ]),
        .init(model: .astra, effort: .medium, checks: 11, samples: [
            .init(.a, 109, 1_947, 1_947, 7, true),
            .init(.b, 136, 3_902, 3_902, 15, true),
            .init(.c, 179, 3_119, 3_133, 22, true),
            .init(.d, 136, 1_946, 1_946, 7, true),
            .init(.e, 114, 2_150, 2_510, 18, true)
        ]),
        .init(model: .astra, effort: .high, checks: 11, samples: [
            .init(.a, 100, 2_026, 2_026, 7, true),
            .init(.b, 164, 4_491, 4_491, 15, true),
            .init(.c, 128, 3_231, 3_408, 18, true),
            .init(.d, 199, 1_600, 1_600, 7, true),
            .init(.e, 119, 3_916, 3_980, 20, true)
        ]),
        .init(model: .astra, effort: .xhigh, checks: 11, samples: [
            .init(.a, 101, 4_198, 4_198, 7, true),
            .init(.b, 132, nil, nil, nil, true, issue: "The stream started during the next question. No answer appeared."),
            .init(.c, 154, 4_873, 5_030, 16, false),
            .init(.d, 135, 2_104, 2_104, 7, true),
            .init(.e, 127, 5_590, 5_694, 18, true)
        ]),
        .init(model: .astra, effort: .max, checks: 11, samples: [
            .init(.a, 104, 2_429, 2_429, 7, true),
            .init(.b, 143, 5_736, 5_736, 17, true),
            .init(.c, 171, 5_830, 6_109, 17, false),
            .init(.d, 173, 3_166, 3_166, 7, true),
            .init(.e, 115, 3_655, 3_705, 19, true)
        ]),
        .init(model: .luna, effort: .off, checks: 11, samples: [
            .init(.a, 112, 1_793, 1_911, 14, true),
            .init(.b, 165, 1_113, 1_113, 16, true),
            .init(.c, 171, 910, 1_234, 23, true),
            .init(.d, 161, 930, 930, 7, true),
            .init(.e, 119, 849, 1_050, 15, true)
        ]),
        .init(model: .luna, effort: .low, checks: 11, samples: [
            .init(.a, 107, 1_964, 1_964, 8, true),
            .init(.b, 135, 879, 1_050, 15, true),
            .init(.c, 137, 885, 1_096, 16, true),
            .init(.d, 146, nil, nil, nil, true, issue: "No answer appeared for the unmeasured time saving."),
            .init(.e, 120, 1_302, 1_324, 15, true)
        ]),
        .init(model: .luna, effort: .medium, checks: 11, samples: [
            .init(.a, 110, 1_960, 1_960, 7, true),
            .init(.b, 143, 3_900, 3_900, 19, true),
            .init(.c, 147, 2_583, 2_921, 21, true),
            .init(.d, 152, 1_973, 1_973, 7, true),
            .init(.e, 117, 1_304, 1_539, 16, true)
        ]),
        .init(model: .luna, effort: .high, checks: 11, samples: [
            .init(.a, 103, 2_516, 2_516, 7, true),
            .init(.b, 153, 2_441, 2_441, 15, true),
            .init(.c, 134, 2_269, 2_287, 20, true),
            .init(.d, 138, 1_942, 1_942, 7, true),
            .init(.e, 116, 2_803, 3_104, 14, true)
        ]),
        .init(model: .luna, effort: .xhigh, checks: 11, samples: [
            .init(.a, 106, 3_397, 3_397, 16, true),
            .init(.b, 128, 4_879, 4_879, 8, true, issue: "Gave the trial scope but left out what the teams tested."),
            .init(.c, 134, 2_593, 2_873, 20, true),
            .init(.d, 137, 1_664, 1_664, 7, true),
            .init(.e, 118, 3_242, 3_526, 16, true)
        ]),
        .init(model: .luna, effort: .max, checks: 11, samples: [
            .init(.a, 114, 3_048, 3_048, 8, true),
            .init(.b, 129, 4_359, 4_359, 8, true, issue: "Repeated the first answer. The source supported it, but it did not explain the trial."),
            .init(.c, 136, 3_339, 3_690, 22, true),
            .init(.d, 134, 2_290, 2_290, 7, true),
            .init(.e, 116, 5_422, 5_787, 22, false)
        ])
    ]

    static var callCSV: String {
        let header = "model,effort,case,to_request_ms,opening_ms,complete_ms,words,transport,delivered,useful,under_1s,before_reply,next_question_started,checks_per_call"
        let rows = calls.flatMap { group in
            group.samples.map { sample in
                let times = [sample.sent, sample.opening, sample.complete, sample.words].map { $0.map(String.init) ?? "" }
                let transport = sample.socket.map { $0 ? "WebSocket" : "HTTP" } ?? ""
                let result = [sample.opening != nil, sample.useful, sample.fast, sample.beforeReply, sample.late]
                let fields = [group.model.rawValue, group.effort.rawValue, sample.id.rawValue] + times + [transport]
                return (fields + result.map { $0 ? "1" : "0" } + [String(group.checks)]).joined(separator: ",")
            }
        }
        return ([header] + rows).joined(separator: "\n") + "\n"
    }

    /// A second, source-free replay. The listener kept speaking for
    /// 8.86 s after asserting an equivalence between precision and recall.
    struct CorrectionSample: Identifiable {
        let model: Model
        let effort: MeetingEffort
        let checks: Int
        let answer: Int?
        let cue: Int?
        let reviewed: Bool
        var id: String { model.rawValue + "/" + effort.rawValue }
        var label: String { model.rawValue + " · " + (effort == .xhigh ? "X-High" : effort.title) }
        var remaining: Int? { cue.map { 8_860 - $0 } }
        var duringSpeech: Bool { (remaining ?? 0) > 0 }
        var result: String {
            guard cue != nil else { return "Missed" }
            guard reviewed else { return "Timing only" }
            return duringSpeech ? "During reply" : "After reply"
        }
    }

    static let corrections: [CorrectionSample] = [
        .init(model: .astra, effort: .low, checks: 6, answer: 1_750, cue: 2_666, reviewed: true),
        .init(model: .astra, effort: .medium, checks: 7, answer: 2_974, cue: 2_931, reviewed: true),
        .init(model: .astra, effort: .high, checks: 5, answer: 4_890, cue: 6_863, reviewed: true),
        .init(model: .astra, effort: .xhigh, checks: 5, answer: 2_856, cue: 6_254, reviewed: true),
        .init(model: .astra, effort: .max, checks: 5, answer: 6_126, cue: 7_561, reviewed: true),
        .init(model: .luna, effort: .off, checks: 8, answer: 1_019, cue: nil, reviewed: false),
        .init(model: .luna, effort: .low, checks: 8, answer: 1_077, cue: 8_828, reviewed: false),
        .init(model: .luna, effort: .medium, checks: 6, answer: 2_020, cue: 3_257, reviewed: true),
        .init(model: .luna, effort: .high, checks: 6, answer: 1_904, cue: 3_569, reviewed: true),
        .init(model: .luna, effort: .xhigh, checks: 5, answer: 3_610, cue: 4_321, reviewed: true),
        .init(model: .luna, effort: .max, checks: 5, answer: 3_405, cue: 3_854, reviewed: true)
    ]

    static var correctionCSV: String {
        let header = "model,effort,answer_ms,cue_ms,speech_remaining_ms,verified,during_speech,checks"
        let rows = corrections.map { sample in
            let times = [sample.answer, sample.cue, sample.remaining].map { $0.map(String.init) ?? "" }
            let result = [sample.reviewed ? "1" : "0", sample.duringSpeech ? "1" : "0", String(sample.checks)]
            return ([sample.model.rawValue, sample.effort.rawValue] + times + result).joined(separator: ",")
        }
        return ([header] + rows).joined(separator: "\n") + "\n"
    }
}
