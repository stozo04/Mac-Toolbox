import Foundation

/// A frozen study. No access to meeting files, sign-in, the network or the event log.
/// Only paired measurements are distributable. Never add question text, outputs or identifiers.
enum MeetingEvaluation {
    enum ReplayVersion: String, CaseIterable {
        case before = "Before", trial = "Trial", after = "After"

        var liveCalls: [CallSeries] {
            switch self {
            case .before: MeetingEvaluation.calls
            case .trial: MeetingEvaluation.trialCalls
            case .after: MeetingEvaluation.updatedCalls
            }
        }
    }

    enum Model: String, CaseIterable {
        case luna = "GPT-6 Luna"
        case astra = "GPT-6.3 Astra"
    }

    /// Nearest-rank p95 and the median in milliseconds, retaining half a millisecond on even samples.
    struct Waits {
        let median: Double?
        let p95: Int?

        init(_ times: [Int]) {
            let values = times.sorted()
            guard !values.isEmpty else { median = nil; p95 = nil; return }
            median = (Double(values[(values.count - 1) / 2]) + Double(values[values.count / 2])) / 2
            p95 = values[(values.count * 95 + 99) / 100 - 1]
        }
    }

    enum Question: String, CaseIterable, Identifiable {
        case a = "A", b = "B", c = "C", d = "D", e = "E"

        var id: String { rawValue }

        /// Before recognition runs from estimated speech end. The other live timings start at recognition.
        var baseline: Baseline {
            switch self {
            case .a: .init(recognition: 761, first: 3_311, opening: 3_479, complete: 5_639)
            case .b: .init(recognition: 703, first: 1_999, opening: 2_288, complete: 4_232)
            case .c: .init(recognition: 692, first: 2_277, opening: 2_286, complete: 3_704)
            case .d: .init(recognition: 703, first: 1_574, opening: 1_822, complete: 3_603)
            case .e: .init(recognition: 683, first: 2_811, opening: 2_823, complete: 4_266)
            }
        }
    }

    struct Baseline {
        let recognition: Int
        let first: Int
        let opening: Int
        let complete: Int
        var speechToOpening: Int { recognition + opening }
    }

    struct Times {
        let headers: Int
        let first: Int
        let opening: Int
        let complete: Int
    }

    struct Sample: Identifiable {
        let id: Question
        let run: Int
        let times: Times
        let words: Int
        let deltas: Int
        let citations: Int
        let usesDigits: Bool
        let checkName: Bool

        static let shortLimit = 70
        var isShort: Bool { words < Self.shortLimit }
        func withinSecond(_ key: KeyPath<Sample, Int>) -> Bool { self[keyPath: key] <= 1_000 }

        /// Add this question’s own delay before taking the median. Adding medians loses the pairing.
        var projected: Int { id.baseline.recognition + times.opening }
    }

    struct Series: Identifiable {
        let model: Model
        let effort: MeetingEffort
        let samples: [Sample]
        var id: String { model.rawValue + "/" + effort.rawValue }
        var concise: Int { samples.filter(\.isShort).count }
        var flags: Int { samples.filter(\.checkName).count }

        func median(_ key: KeyPath<Sample, Int>) -> Int {
            // Each setting has exactly five successful observations.
            samples.map { $0[keyPath: key] }.sorted().dropFirst(samples.count / 2).first ?? 0
        }

        func worst(_ key: KeyPath<Sample, Int>) -> Int { samples.map { $0[keyPath: key] }.max() ?? 0 }
        func withinSecond(_ key: KeyPath<Sample, Int>) -> Int { samples.filter { $0.withinSecond(key) }.count }
    }

    static let series: [Series] = [
        .init(model: .astra, effort: .low, samples: [
            .init(id: .a, run: 5, times: .init(headers: 693, first: 2019, opening: 2020, complete: 3309),
                  words: 64, deltas: 84, citations: 3, usesDigits: true, checkName: false),
            .init(id: .b, run: 9, times: .init(headers: 818, first: 2273, opening: 2274, complete: 3929),
                  words: 62, deltas: 84, citations: 2, usesDigits: false, checkName: false),
            .init(id: .c, run: 4, times: .init(headers: 595, first: 1851, opening: 1853, complete: 3202),
                  words: 61, deltas: 75, citations: 1, usesDigits: false, checkName: false),
            .init(id: .d, run: 1, times: .init(headers: 622, first: 1766, opening: 1930, complete: 3892),
                  words: 67, deltas: 80, citations: 1, usesDigits: false, checkName: true),
            .init(id: .e, run: 8, times: .init(headers: 744, first: 2007, opening: 2195, complete: 3449),
                  words: 57, deltas: 77, citations: 2, usesDigits: false, checkName: false)
        ]),
        .init(model: .astra, effort: .medium, samples: [
            .init(id: .a, run: 29, times: .init(headers: 559, first: 2064, opening: 2273, complete: 3775),
                  words: 64, deltas: 82, citations: 2, usesDigits: true, checkName: false),
            .init(id: .b, run: 52, times: .init(headers: 2198, first: 4836, opening: 5087, complete: 6641),
                  words: 59, deltas: 79, citations: 1, usesDigits: false, checkName: false),
            .init(id: .c, run: 22, times: .init(headers: 540, first: 1739, opening: 2149, complete: 3931),
                  words: 64, deltas: 79, citations: 1, usesDigits: false, checkName: true),
            .init(id: .d, run: 15, times: .init(headers: 651, first: 1831, opening: 2139, complete: 3787),
                  words: 65, deltas: 80, citations: 1, usesDigits: false, checkName: true),
            .init(id: .e, run: 45, times: .init(headers: 719, first: 3421, opening: 3646, complete: 5406),
                  words: 57, deltas: 75, citations: 2, usesDigits: false, checkName: false)
        ]),
        .init(model: .astra, effort: .high, samples: [
            .init(id: .a, run: 34, times: .init(headers: 762, first: 3859, opening: 4184, complete: 5706),
                  words: 60, deltas: 74, citations: 2, usesDigits: true, checkName: false),
            .init(id: .b, run: 48, times: .init(headers: 631, first: 5061, opening: 5224, complete: 6871),
                  words: 57, deltas: 77, citations: 2, usesDigits: false, checkName: false),
            .init(id: .c, run: 27, times: .init(headers: 826, first: 4741, opening: 5014, complete: 7001),
                  words: 63, deltas: 77, citations: 1, usesDigits: false, checkName: false),
            .init(id: .d, run: 11, times: .init(headers: 691, first: 4027, opening: 4258, complete: 6065),
                  words: 67, deltas: 79, citations: 1, usesDigits: false, checkName: false),
            .init(id: .e, run: 41, times: .init(headers: 753, first: 4577, opening: 4719, complete: 6570),
                  words: 59, deltas: 79, citations: 2, usesDigits: false, checkName: false)
        ]),
        .init(model: .astra, effort: .xhigh, samples: [
            .init(id: .a, run: 31, times: .init(headers: 578, first: 5573, opening: 5709, complete: 7547),
                  words: 59, deltas: 74, citations: 2, usesDigits: true, checkName: false),
            .init(id: .b, run: 54, times: .init(headers: 832, first: 10973, opening: 11197, complete: 12383),
                  words: 60, deltas: 82, citations: 2, usesDigits: false, checkName: false),
            .init(id: .c, run: 24, times: .init(headers: 652, first: 6401, opening: 6402, complete: 7497),
                  words: 64, deltas: 78, citations: 1, usesDigits: false, checkName: false),
            .init(id: .d, run: 17, times: .init(headers: 590, first: 5421, opening: 5422, complete: 7352),
                  words: 64, deltas: 77, citations: 1, usesDigits: false, checkName: false),
            .init(id: .e, run: 38, times: .init(headers: 643, first: 7630, opening: 7777, complete: 9059),
                  words: 56, deltas: 72, citations: 2, usesDigits: false, checkName: false)
        ]),
        .init(model: .astra, effort: .max, samples: [
            .init(id: .a, run: 36, times: .init(headers: 763, first: 8225, opening: 8512, complete: 9884),
                  words: 60, deltas: 74, citations: 2, usesDigits: true, checkName: false),
            .init(id: .b, run: 50, times: .init(headers: 1793, first: 13224, opening: 13450, complete: 14310),
                  words: 64, deltas: 84, citations: 1, usesDigits: false, checkName: false),
            .init(id: .c, run: 20, times: .init(headers: 685, first: 9439, opening: 9616, complete: 11440),
                  words: 65, deltas: 78, citations: 1, usesDigits: false, checkName: false),
            .init(id: .d, run: 13, times: .init(headers: 601, first: 10915, opening: 11070, complete: 12114),
                  words: 58, deltas: 69, citations: 1, usesDigits: false, checkName: false),
            .init(id: .e, run: 43, times: .init(headers: 854, first: 8857, opening: 9093, complete: 10470),
                  words: 58, deltas: 75, citations: 2, usesDigits: false, checkName: false)
        ]),
        .init(model: .luna, effort: .off, samples: [
            .init(id: .a, run: 6, times: .init(headers: 736, first: 1055, opening: 1058, complete: 2457),
                  words: 69, deltas: 85, citations: 2, usesDigits: true, checkName: false),
            .init(id: .b, run: 10, times: .init(headers: 822, first: 1155, opening: 1273, complete: 3952),
                  words: 122, deltas: 156, citations: 2, usesDigits: false, checkName: false),
            .init(id: .c, run: 3, times: .init(headers: 494, first: 699, opening: 818, complete: 2221),
                  words: 77, deltas: 91, citations: 1, usesDigits: false, checkName: false),
            .init(id: .d, run: 2, times: .init(headers: 583, first: 1418, opening: 1419, complete: 3280),
                  words: 99, deltas: 119, citations: 2, usesDigits: true, checkName: false),
            .init(id: .e, run: 7, times: .init(headers: 516, first: 951, opening: 1055, complete: 2604),
                  words: 78, deltas: 100, citations: 2, usesDigits: false, checkName: false)
        ]),
        .init(model: .luna, effort: .low, samples: [
            .init(id: .a, run: 37, times: .init(headers: 720, first: 956, opening: 1058, complete: 2323),
                  words: 64, deltas: 84, citations: 2, usesDigits: false, checkName: false),
            .init(id: .b, run: 51, times: .init(headers: 566, first: 886, opening: 1021, complete: 3749),
                  words: 135, deltas: 168, citations: 2, usesDigits: false, checkName: false),
            .init(id: .c, run: 21, times: .init(headers: 739, first: 1850, opening: 1870, complete: 2900),
                  words: 79, deltas: 95, citations: 2, usesDigits: true, checkName: false),
            .init(id: .d, run: 14, times: .init(headers: 643, first: 892, opening: 1024, complete: 2592),
                  words: 79, deltas: 96, citations: 2, usesDigits: true, checkName: false),
            .init(id: .e, run: 44, times: .init(headers: 2475, first: 2943, opening: 3045, complete: 4447),
                  words: 67, deltas: 89, citations: 2, usesDigits: false, checkName: false)
        ]),
        .init(model: .luna, effort: .medium, samples: [
            .init(id: .a, run: 35, times: .init(headers: 548, first: 791, opening: 940, complete: 2345),
                  words: 76, deltas: 93, citations: 2, usesDigits: true, checkName: false),
            .init(id: .b, run: 49, times: .init(headers: 861, first: 3259, opening: 3378, complete: 5299),
                  words: 98, deltas: 120, citations: 1, usesDigits: false, checkName: false),
            .init(id: .c, run: 28, times: .init(headers: 1967, first: 2349, opening: 2515, complete: 3808),
                  words: 73, deltas: 86, citations: 1, usesDigits: true, checkName: false),
            .init(id: .d, run: 12, times: .init(headers: 628, first: 956, opening: 1107, complete: 2768),
                  words: 87, deltas: 103, citations: 1, usesDigits: true, checkName: false),
            .init(id: .e, run: 42, times: .init(headers: 521, first: 1012, opening: 1137, complete: 2972),
                  words: 77, deltas: 99, citations: 2, usesDigits: false, checkName: false)
        ]),
        .init(model: .luna, effort: .high, samples: [
            .init(id: .a, run: 32, times: .init(headers: 880, first: 2253, opening: 2384, complete: 4028),
                  words: 82, deltas: 101, citations: 3, usesDigits: false, checkName: false),
            .init(id: .b, run: 55, times: .init(headers: 988, first: 3356, opening: 3356, complete: 5292),
                  words: 80, deltas: 103, citations: 0, usesDigits: false, checkName: false),
            .init(id: .c, run: 25, times: .init(headers: 530, first: 2360, opening: 2361, complete: 3768),
                  words: 74, deltas: 88, citations: 1, usesDigits: true, checkName: false),
            .init(id: .d, run: 18, times: .init(headers: 1295, first: 4452, opening: 4675, complete: 6037),
                  words: 79, deltas: 99, citations: 3, usesDigits: false, checkName: false),
            .init(id: .e, run: 39, times: .init(headers: 597, first: 3510, opening: 3605, complete: 4913),
                  words: 64, deltas: 86, citations: 1, usesDigits: false, checkName: false)
        ]),
        .init(model: .luna, effort: .xhigh, samples: [
            .init(id: .a, run: 33, times: .init(headers: 521, first: 5477, opening: 5598, complete: 6789),
                  words: 60, deltas: 79, citations: 3, usesDigits: false, checkName: false),
            .init(id: .b, run: 47, times: .init(headers: 920, first: 6142, opening: 6286, complete: 7839),
                  words: 77, deltas: 98, citations: 1, usesDigits: false, checkName: false),
            .init(id: .c, run: 26, times: .init(headers: 1103, first: 2958, opening: 3132, complete: 4340),
                  words: 70, deltas: 83, citations: 1, usesDigits: true, checkName: false),
            .init(id: .d, run: 19, times: .init(headers: 2234, first: 5000, opening: 5108, complete: 6510),
                  words: 76, deltas: 92, citations: 2, usesDigits: true, checkName: false),
            .init(id: .e, run: 40, times: .init(headers: 683, first: 6429, opening: 6430, complete: 7594),
                  words: 55, deltas: 72, citations: 1, usesDigits: false, checkName: false)
        ]),
        .init(model: .luna, effort: .max, samples: [
            .init(id: .a, run: 30, times: .init(headers: 725, first: 4347, opening: 4504, complete: 5838),
                  words: 69, deltas: 89, citations: 3, usesDigits: false, checkName: false),
            .init(id: .b, run: 53, times: .init(headers: 615, first: 14549, opening: 14682, complete: 16088),
                  words: 66, deltas: 93, citations: 2, usesDigits: false, checkName: false),
            .init(id: .c, run: 23, times: .init(headers: 468, first: 3262, opening: 3384, complete: 4640),
                  words: 70, deltas: 86, citations: 2, usesDigits: true, checkName: false),
            .init(id: .d, run: 16, times: .init(headers: 473, first: 6587, opening: 6728, complete: 8023),
                  words: 71, deltas: 86, citations: 1, usesDigits: false, checkName: true),
            .init(id: .e, run: 46, times: .init(headers: 598, first: 19519, opening: 19677, complete: 21143),
                  words: 69, deltas: 93, citations: 2, usesDigits: false, checkName: false)
        ])
    ]
}
