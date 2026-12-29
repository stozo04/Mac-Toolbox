import Foundation

/// Frozen measurements of the current coach on a synthetic two-track call.
/// This study uses the five fictional practice questions in the guide.
/// It is independent of the older model-only study and its estimated timings.
extension MeetingEvaluation {
    enum CallTransport: String {
        case socket = "WebSocket", http = "HTTP", fallback = "WS → HTTP"
    }

    struct CallSample: Identifiable {
        let id: Question
        let sent: Int?
        let opening: Int?
        let complete: Int?
        let words: Int?
        let transport: CallTransport?
        let issue: String?

        var useful: Bool { opening != nil && issue == nil }

        init(_ id: Question, _ sent: Int?, _ opening: Int?, _ complete: Int?, _ words: Int?, _ transport: CallTransport?, issue: String? = nil) {
            self.id = id
            self.sent = sent
            self.opening = opening
            self.complete = complete
            self.words = words
            self.transport = transport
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
        var onTime: Bool { useful && (opening.map { $0 < 800 } ?? false) }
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
        var onTime: Int { samples.filter(\.onTime).count }
        var underSecond: Int { samples.filter(\.fast).count }

        func median(_ key: KeyPath<CallSample, Int?>) -> Double? {
            Waits(samples.filter(\.useful).compactMap { $0[keyPath: key] }).median
        }

        var p95: Int? { Waits(samples.filter(\.useful).compactMap(\.opening)).p95 }
    }

    static let calls: [CallSeries] = [
        .init(model: .astra, effort: .low, checks: 11, samples: [
            .init(.a, 104, 2_048, 2_048, 7, .socket),
            .init(.b, 142, 2_510, 2_510, 14, .socket),
            .init(.c, 130, 2_667, 3_035, 16, .socket),
            .init(.d, 145, 1_640, 1_640, 7, .socket),
            .init(.e, 114, 2_267, 2_501, 17, .socket)
        ]),
        .init(model: .astra, effort: .medium, checks: 11, samples: [
            .init(.a, 109, 1_947, 1_947, 7, .socket),
            .init(.b, 136, 3_902, 3_902, 15, .socket),
            .init(.c, 179, 3_119, 3_133, 22, .socket),
            .init(.d, 136, 1_946, 1_946, 7, .socket),
            .init(.e, 114, 2_150, 2_510, 18, .socket)
        ]),
        .init(model: .astra, effort: .high, checks: 11, samples: [
            .init(.a, 100, 2_026, 2_026, 7, .socket),
            .init(.b, 164, 4_491, 4_491, 15, .socket),
            .init(.c, 128, 3_231, 3_408, 18, .socket),
            .init(.d, 199, 1_600, 1_600, 7, .socket),
            .init(.e, 119, 3_916, 3_980, 20, .socket)
        ]),
        .init(model: .astra, effort: .xhigh, checks: 11, samples: [
            .init(.a, 101, 4_198, 4_198, 7, .socket),
            .init(.b, 132, nil, nil, nil, .socket, issue: "The stream started during the next question. No answer appeared."),
            .init(.c, 154, 4_873, 5_030, 16, .http),
            .init(.d, 135, 2_104, 2_104, 7, .socket),
            .init(.e, 127, 5_590, 5_694, 18, .socket)
        ]),
        .init(model: .astra, effort: .max, checks: 11, samples: [
            .init(.a, 104, 2_429, 2_429, 7, .socket),
            .init(.b, 143, 5_736, 5_736, 17, .socket),
            .init(.c, 171, 5_830, 6_109, 17, .http),
            .init(.d, 173, 3_166, 3_166, 7, .socket),
            .init(.e, 115, 3_655, 3_705, 19, .socket)
        ]),
        .init(model: .luna, effort: .off, checks: 11, samples: [
            .init(.a, 112, 1_793, 1_911, 14, .socket),
            .init(.b, 165, 1_113, 1_113, 16, .socket),
            .init(.c, 171, 910, 1_234, 23, .socket),
            .init(.d, 161, 930, 930, 7, .socket),
            .init(.e, 119, 849, 1_050, 15, .socket)
        ]),
        .init(model: .luna, effort: .low, checks: 11, samples: [
            .init(.a, 107, 1_964, 1_964, 8, .socket),
            .init(.b, 135, 879, 1_050, 15, .socket),
            .init(.c, 137, 885, 1_096, 16, .socket),
            .init(.d, 146, nil, nil, nil, .socket, issue: "No answer appeared for the unmeasured time saving."),
            .init(.e, 120, 1_302, 1_324, 15, .socket)
        ]),
        .init(model: .luna, effort: .medium, checks: 11, samples: [
            .init(.a, 110, 1_960, 1_960, 7, .socket),
            .init(.b, 143, 3_900, 3_900, 19, .socket),
            .init(.c, 147, 2_583, 2_921, 21, .socket),
            .init(.d, 152, 1_973, 1_973, 7, .socket),
            .init(.e, 117, 1_304, 1_539, 16, .socket)
        ]),
        .init(model: .luna, effort: .high, checks: 11, samples: [
            .init(.a, 103, 2_516, 2_516, 7, .socket),
            .init(.b, 153, 2_441, 2_441, 15, .socket),
            .init(.c, 134, 2_269, 2_287, 20, .socket),
            .init(.d, 138, 1_942, 1_942, 7, .socket),
            .init(.e, 116, 2_803, 3_104, 14, .socket)
        ]),
        .init(model: .luna, effort: .xhigh, checks: 11, samples: [
            .init(.a, 106, 3_397, 3_397, 16, .socket),
            .init(.b, 128, 4_879, 4_879, 8, .socket, issue: "Gave the trial scope but left out what the teams tested."),
            .init(.c, 134, 2_593, 2_873, 20, .socket),
            .init(.d, 137, 1_664, 1_664, 7, .socket),
            .init(.e, 118, 3_242, 3_526, 16, .socket)
        ]),
        .init(model: .luna, effort: .max, checks: 11, samples: [
            .init(.a, 114, 3_048, 3_048, 8, .socket),
            .init(.b, 129, 4_359, 4_359, 8, .socket, issue: "Repeated the first answer. The source supported it, but it did not explain the trial."),
            .init(.c, 136, 3_339, 3_690, 22, .socket),
            .init(.d, 134, 2_290, 2_290, 7, .socket),
            .init(.e, 116, 5_422, 5_787, 22, .http)
        ])
    ]

    static let trialCalls: [CallSeries] = [
        .init(model: .astra, effort: .low, checks: 11, samples: [
            .init(.a, 125, 2_191, 2_191, 22, .socket),
            .init(.b, 175, 2_108, 2_108, 14, .socket),
            .init(.c, 146, 1_800, 2_200, 18, .socket),
            .init(.d, 178, 1_456, 1_456, 7, .socket),
            .init(.e, 122, 1_900, 2_383, 16, .socket)
        ]),
        .init(model: .astra, effort: .medium, checks: 11, samples: [
            .init(.a, 128, 2_997, 2_997, 7, .socket),
            .init(.b, 161, 2_992, 2_992, 22, .socket),
            .init(.c, 141, 2_027, 2_619, 21, .socket),
            .init(.d, 157, 2_308, 2_308, 7, .socket),
            .init(.e, 115, 2_274, 2_919, 16, .socket)
        ]),
        .init(model: .astra, effort: .high, checks: 11, samples: [
            .init(.a, 114, 1_670, 1_670, 22, .socket),
            .init(.b, 147, 3_053, 3_053, 22, .socket),
            .init(.c, 176, 3_255, 3_522, 19, .socket),
            .init(.d, 151, 4_453, 4_453, 7, .socket),
            .init(.e, 179, 3_506, 3_955, 19, .socket)
        ]),
        .init(model: .astra, effort: .xhigh, checks: 11, samples: [
            .init(.a, 118, 3_947, 3_947, 22, .socket),
            .init(.b, 157, nil, nil, nil, .socket, issue: "The first text arrived after the next question started."),
            .init(.c, 166, 4_078, 4_561, 21, .socket),
            .init(.d, 170, 4_597, 4_597, 7, .socket),
            .init(.e, 125, 10_128, 10_169, 20, .fallback)
        ]),
        .init(model: .astra, effort: .max, checks: 11, samples: [
            .init(.a, 114, nil, nil, nil, .socket, issue: "A newer request superseded this one before any text appeared."),
            .init(.b, 160, nil, nil, nil, .http, issue: "The first text arrived after the next question started."),
            .init(.c, 154, 4_859, 5_206, 21, .socket),
            .init(.d, 140, nil, nil, nil, .socket, issue: "The first text arrived after the next question started."),
            .init(.e, 134, 5_343, 5_379, 18, .socket)
        ]),
        .init(model: .luna, effort: .off, checks: 11, samples: [
            .init(.a, 113, 968, 1_094, 13, .socket),
            .init(.b, 201, 1_016, 1_201, 18, .socket),
            .init(.c, 140, 1_166, 1_191, 18, .socket),
            .init(.d, 140, 993, 1_198, 20, .socket),
            .init(.e, 127, 1_041, 1_250, 19, .socket)
        ]),
        .init(model: .luna, effort: .low, checks: 11, samples: [
            .init(.a, 117, 3_173, 3_173, 22, .socket),
            .init(.b, 142, 1_180, 1_337, 19, .socket),
            .init(.c, 135, 994, 1_144, 18, .socket),
            .init(.d, 138, 920, 1_251, 19, .socket),
            .init(.e, 127, 1_060, 1_060, 12, .socket, issue: "Asked about the slowest step instead of recommending what to measure before expanding.")
        ]),
        .init(model: .luna, effort: .medium, checks: 11, samples: [
            .init(.a, 115, 2_298, 2_298, 22, .socket),
            .init(.b, 160, 1_094, 1_144, 18, .socket),
            .init(.c, 184, 2_095, 2_475, 21, .socket),
            .init(.d, 179, nil, nil, nil, .socket, issue: "General advice used a personal claim. Toolbox withheld the answer."),
            .init(.e, 176, 1_717, 2_033, 21, .socket)
        ]),
        .init(model: .luna, effort: .high, checks: 11, samples: [
            .init(.a, 111, 2_229, 2_229, 22, .socket),
            .init(.b, 155, 3_716, 5_410, 18, .socket),
            .init(.c, 135, 2_154, 2_560, 20, .socket),
            .init(.d, 130, 2_772, 2_772, 7, .socket),
            .init(.e, 123, 2_482, 2_931, 20, .socket)
        ]),
        .init(model: .luna, effort: .xhigh, checks: 11, samples: [
            .init(.a, 142, 3_618, 3_618, 22, .socket),
            .init(.b, 153, 2_893, 2_974, 19, .socket),
            .init(.c, 155, 2_596, 2_827, 18, .socket),
            .init(.d, 140, 3_331, 3_331, 7, .socket),
            .init(.e, 132, 2_863, 3_145, 23, .socket)
        ]),
        .init(model: .luna, effort: .max, checks: 11, samples: [
            .init(.a, 115, 4_672, 4_672, 7, .socket),
            .init(.b, 130, 2_508, 2_755, 18, .socket),
            .init(.c, 140, 4_098, 4_416, 23, .socket),
            .init(.d, 138, 2_816, 2_816, 7, .socket),
            .init(.e, 136, 3_681, 4_014, 19, .socket)
        ])
    ]

    static let updatedCalls: [CallSeries] = [
        .init(model: .astra, effort: .low, checks: 11, samples: [
            .init(.a, 112, 2_693, 2_693, 22, .socket),
            .init(.b, 138, 2_972, 2_972, 22, .socket),
            .init(.c, 135, 2_216, 2_494, 19, .socket),
            .init(.d, 160, 2_408, 2_408, 7, .socket),
            .init(.e, 116, 2_366, 2_499, 19, .socket)
        ]),
        .init(model: .astra, effort: .medium, checks: 11, samples: [
            .init(.a, 109, 3_086, 3_086, 7, .socket),
            .init(.b, 143, 2_735, 2_735, 22, .socket),
            .init(.c, 137, 2_288, 2_605, 19, .socket),
            .init(.d, 151, 2_188, 2_188, 7, .socket),
            .init(.e, 115, 3_071, 3_216, 18, .socket)
        ]),
        .init(model: .astra, effort: .high, checks: 11, samples: [
            .init(.a, 127, 3_983, 3_983, 22, .socket),
            .init(.b, 151, 4_511, 4_511, 22, .socket),
            .init(.c, 134, 3_603, 3_792, 20, .socket),
            .init(.d, 127, 2_629, 2_629, 7, .socket),
            .init(.e, 118, 2_886, 3_352, 17, .socket)
        ]),
        .init(model: .astra, effort: .xhigh, checks: 11, samples: [
            .init(.a, 111, 4_771, 4_771, 22, .socket),
            .init(.b, 133, nil, nil, nil, .socket, issue: "The first text arrived after the next question started."),
            .init(.c, 160, 2_979, 3_138, 21, .socket),
            .init(.d, 138, 2_765, 2_765, 7, .socket),
            .init(.e, 126, 4_162, 4_242, 19, .socket)
        ]),
        .init(model: .astra, effort: .max, checks: 11, samples: [
            .init(.a, 110, 5_632, 5_632, 22, .socket),
            .init(.b, 143, nil, nil, nil, .socket, issue: "The first text arrived after the next question started."),
            .init(.c, 197, 4_569, 4_702, 20, .socket),
            .init(.d, 145, nil, nil, nil, .socket, issue: "The first text arrived after the next question started."),
            .init(.e, 123, 5_579, 6_238, 19, .socket)
        ]),
        .init(model: .luna, effort: .off, checks: 11, samples: [
            .init(.a, 114, 1_151, 1_241, 15, .socket),
            .init(.b, 127, 1_934, 2_036, 20, .socket),
            .init(.c, 187, 1_218, 1_443, 19, .socket),
            .init(.d, 136, 1_120, 1_260, 16, .socket),
            .init(.e, 120, 1_174, 1_327, 15, .socket)
        ]),
        .init(model: .luna, effort: .low, checks: 11, samples: [
            .init(.a, 117, 1_152, 1_317, 19, .socket),
            .init(.b, 145, 1_117, 1_407, 18, .socket),
            .init(.c, 135, 1_083, 1_329, 18, .socket),
            .init(.d, 141, 984, 984, 22, .socket),
            .init(.e, 123, 1_414, 1_414, 14, .socket, issue: "Asked which steps to time without recommending a measure for expansion.")
        ]),
        .init(model: .luna, effort: .medium, checks: 11, samples: [
            .init(.a, 116, 2_182, 2_182, 22, .socket),
            .init(.b, 142, 1_900, 2_033, 17, .socket),
            .init(.c, 148, 2_139, 2_624, 20, .socket),
            .init(.d, 133, 2_220, 2_469, 14, .socket),
            .init(.e, 122, 2_972, 3_256, 19, .socket)
        ]),
        .init(model: .luna, effort: .high, checks: 11, samples: [
            .init(.a, 111, 3_075, 3_075, 7, .socket),
            .init(.b, 161, 4_212, 4_354, 20, .socket),
            .init(.c, 151, 2_423, 2_718, 22, .socket),
            .init(.d, 137, 1_918, 1_918, 22, .socket),
            .init(.e, 130, 2_751, 3_052, 20, .socket)
        ]),
        .init(model: .luna, effort: .xhigh, checks: 11, samples: [
            .init(.a, 111, 2_479, 2_479, 22, .socket),
            .init(.b, 148, 2_562, 2_562, 22, .socket),
            .init(.c, 161, 2_833, 2_926, 20, .socket),
            .init(.d, 138, 3_082, 3_082, 7, .socket),
            .init(.e, 125, 3_350, 3_540, 17, .socket)
        ]),
        .init(model: .luna, effort: .max, checks: 11, samples: [
            .init(.a, 97, 4_431, 4_431, 22, .socket),
            .init(.b, 136, 2_291, 2_291, 22, .socket),
            .init(.c, 137, 3_846, 4_129, 24, .socket),
            .init(.d, 177, 3_532, 3_532, 7, .socket),
            .init(.e, 115, 3_079, 3_322, 19, .socket)
        ])
    ]

    static func callCSV(_ version: ReplayVersion) -> String {
        let header = "model,effort,case,to_request_ms,opening_ms,complete_ms,words,transport,delivered,useful,under_1s,before_reply,next_question_started," +
            "checks_per_call,useful_under_800_ms,version"
        let rows = version.liveCalls.flatMap { group in
            group.samples.map { sample in
                let times = [sample.sent, sample.opening, sample.complete, sample.words].map { $0.map(String.init) ?? "" }
                let transport = sample.transport?.rawValue ?? ""
                let result = [sample.opening != nil, sample.useful, sample.fast, sample.beforeReply, sample.late]
                let fields = [group.model.rawValue, group.effort.rawValue, sample.id.rawValue] + times + [transport]
                let comparison = [String(group.checks), sample.onTime ? "1" : "0", version.rawValue]
                return (fields + result.map { $0 ? "1" : "0" } + comparison).joined(separator: ",")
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
