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

        init(_ id: Question, _ sent: Int?, _ opening: Int?, _ complete: Int?, _ words: Int?, _ socket: Bool?) {
            self.id = id
            self.sent = sent
            self.opening = opening
            self.complete = complete
            self.words = words
            self.socket = socket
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

        var beforeReply: Bool { opening.map { $0 < 1_240 } ?? false }
        var late: Bool {
            guard let opening, let nextQuestion else { return false }
            return opening >= nextQuestion
        }

        var status: String {
            guard opening != nil else { return "Missed" }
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
        var beforeReply: Int { samples.filter(\.beforeReply).count }
        var late: Int { samples.filter(\.late).count }
        var underSecond: Int { samples.compactMap(\.opening).filter { $0 < 1_000 }.count }

        func median(_ key: KeyPath<CallSample, Int?>) -> Double? {
            let values = samples.compactMap { $0[keyPath: key] }.sorted()
            guard !values.isEmpty else { return nil }
            return Double(values[(values.count - 1) / 2] + values[values.count / 2]) / 2
        }

        // With at most five observations the nearest-rank p95 is the slowest.
        var p95: Int? { samples.compactMap(\.opening).max() }
    }

    static let calls: [CallSeries] = [
        .init(model: .astra, effort: .low, checks: 11, samples: [
            .init(.a, 103, 1_588, 1_588, 7, true),
            .init(.b, 138, 4_593, 4_593, 14, false),
            .init(.c, 133, 2_090, 2_280, 17, true),
            .init(.d, 155, 2_409, 2_409, 7, true),
            .init(.e, 118, 2_223, 2_474, 18, true)
        ]),
        .init(model: .astra, effort: .medium, checks: 11, samples: [
            .init(.a, 111, 2_551, 2_551, 7, true),
            .init(.b, 137, 4_581, 4_581, 15, false),
            .init(.c, 161, 2_120, 2_303, 18, true),
            .init(.d, 177, 2_104, 2_104, 7, true),
            .init(.e, 151, 1_722, 2_190, 17, true)
        ]),
        .init(model: .astra, effort: .high, checks: 11, samples: [
            .init(.a, 109, 2_316, 2_316, 7, true),
            .init(.b, 171, 3_702, 3_702, 17, false),
            .init(.c, 130, 5_879, 6_073, 17, false),
            .init(.d, 137, 3_533, 3_533, 7, true),
            .init(.e, 175, 4_528, 4_838, 18, true)
        ]),
        .init(model: .astra, effort: .xhigh, checks: 11, samples: [
            .init(.a, 106, 2_758, 2_758, 7, true),
            .init(.b, 138, 6_406, 6_406, 17, false),
            .init(.c, 160, 4_696, 4_929, 19, false),
            .init(.d, 134, 2_273, 2_273, 7, true),
            .init(.e, 174, 4_266, 4_296, 18, true)
        ]),
        .init(model: .astra, effort: .max, checks: 11, samples: [
            .init(.a, 104, 4_161, 4_161, 7, true),
            .init(.b, 166, 6_935, 6_935, 15, false),
            .init(.c, 673, 7_208, 7_267, 17, false),
            .init(.d, 142, 3_108, 3_108, 7, false),
            .init(.e, 131, 6_550, 6_618, 15, true)
        ]),
        .init(model: .luna, effort: .off, checks: 11, samples: [
            .init(.a, 101, 927, 1_023, 14, true),
            .init(.b, 193, 3_373, 3_373, 13, false),
            .init(.c, 131, 894, 1_088, 18, true),
            .init(.d, 152, 907, 907, 7, true),
            .init(.e, 126, 917, 1_034, 11, true)
        ]),
        .init(model: .luna, effort: .low, checks: 11, samples: [
            .init(.a, 102, 947, 947, 9, true),
            .init(.b, 136, 1_224, 1_477, 20, false),
            .init(.c, 174, 1_330, 1_513, 18, true),
            .init(.d, 155, 997, 997, 7, true),
            .init(.e, 173, 1_014, 1_222, 16, true)
        ]),
        .init(model: .luna, effort: .medium, checks: 11, samples: [
            .init(.a, 113, 2_063, 2_063, 8, true),
            .init(.b, 133, nil, nil, nil, false),
            .init(.c, 167, 1_894, 2_105, 18, true),
            .init(.d, 189, 1_766, 1_766, 7, true),
            .init(.e, 133, 4_455, 4_678, 18, true)
        ]),
        .init(model: .luna, effort: .high, checks: 11, samples: [
            .init(.a, 106, 1_915, 1_915, 8, true),
            .init(.b, 169, 4_030, 4_030, 16, false),
            .init(.c, 126, 1_923, 2_247, 20, true),
            .init(.d, 139, 1_932, 1_932, 7, true),
            .init(.e, 119, 2_039, 2_138, 14, true)
        ]),
        .init(model: .luna, effort: .xhigh, checks: 11, samples: [
            .init(.a, 106, 4_559, 4_559, 7, true),
            .init(.b, 131, 3_018, 3_018, 15, false),
            .init(.c, 141, 3_407, 3_587, 25, true),
            .init(.d, 148, 2_125, 2_125, 7, true),
            .init(.e, 115, 2_653, 2_772, 15, true)
        ]),
        .init(model: .luna, effort: .max, checks: 11, samples: [
            .init(.a, 122, 2_638, 2_638, 8, true),
            .init(.b, 169, 6_228, 6_228, 19, false),
            .init(.c, 398, 2_880, 3_199, 20, false),
            .init(.d, 140, 3_042, 3_042, 7, true),
            .init(.e, 120, 4_114, 4_551, 20, true)
        ])
    ]

    static var callCSV: String {
        let header = "model,effort,case,to_request_ms,opening_ms,complete_ms,words,transport,delivered,under_1s,before_reply,next_question_started,checks_per_call"
        let rows = calls.flatMap { group in
            group.samples.map { sample in
                let times = [sample.sent, sample.opening, sample.complete, sample.words].map { $0.map(String.init) ?? "" }
                let transport = sample.socket.map { $0 ? "WebSocket" : "HTTP" } ?? ""
                let result = [sample.opening != nil, sample.opening.map { $0 < 1_000 } ?? false, sample.beforeReply, sample.late]
                let fields = [group.model.rawValue, group.effort.rawValue, sample.id.rawValue] + times + [transport]
                return (fields + result.map { $0 ? "1" : "0" } + [String(group.checks)]).joined(separator: ",")
            }
        }
        return ([header] + rows).joined(separator: "\n") + "\n"
    }
}
