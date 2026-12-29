import SwiftUI

/// These are observations of a real conversation replay. Keep them separate
/// from the model-only estimate, which had different sources and questions.
struct MeetingCallResults: View {
    typealias Study = MeetingEvaluation
    @Binding var version: Study.ReplayVersion
    @State private var expanded: String?

    private var longest: Double {
        Study.ReplayVersion.allCases.flatMap(\.liveCalls).compactMap { $0.median(\.opening) }.max() ?? 1
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            MeetingPanel {
                HStack {
                    MeetingLabel("From speech to visible guidance", "timer")
                    Spacer()
                    ToolboxTabs(title: "Live call version", selection: $version, choices: Study.ReplayVersion.allCases) { Text($0.rawValue) }
                        .frame(width: 206)
                }
                Text("Five questions per setting  ·  Same synthetic interview and fictional source  ·  Reply starts 1.24 s after each question.")
                    .meetingHint()
                let all = version.liveCalls.flatMap(\.samples)
                let useful = all.filter(\.useful)
                let fast = all.filter(\.onTime).count
                Text("\(useful.count)/\(all.count) useful  ·  \(fast)/\(all.count) under 800 ms  ·  \(all.filter(\.beforeReply).count)/\(all.count) before reply")
                    .font(.callout.weight(.medium)).monospacedDigit()
                VStack(spacing: 0) {
                    headings
                    ForEach(version.liveCalls) { group in
                        Divider()
                        row(group)
                        if expanded == group.id {
                            samples(group).meetingInset().padding(.vertical, 6)
                        }
                    }
                }.monospacedDigit()
                Text("Choose a row for all five cases. Summary times include recognition and use only helpful answers. Misses count against every fraction.").meetingHint()
            }
            MeetingPanel {
                MeetingLabel("Reading the results", "info.circle")
                Text("The opening is the first six stable words visible in the answer, or the entire answer if shorter. We checked that each answer addressed the question and stayed grounded.")
                Text("Before is the original study. Trial is the first revision. After is the second revision. Copy CSV includes all five cases per setting for the selected version.")
                Text("One replay per setting on one Mac with NVIDIA transcription. Results vary with network load and pace. See Corrections for help during a reply.").meetingHint()
            }
        }
    }

    private var headings: some View {
        HStack(spacing: 10) {
            MeetingEvalHeader(.model).frame(width: 201, alignment: .leading)
            MeetingEvalHeader(.callOpening).frame(maxWidth: .infinity, alignment: .trailing)
            MeetingEvalHeader(.callTail).frame(width: 65, alignment: .trailing)
            MeetingEvalHeader(.callComplete).frame(width: 80, alignment: .trailing)
            MeetingEvalHeader(.callCount).frame(width: 83, alignment: .trailing)
            MeetingEvalHeader(.callFast).frame(width: 81, alignment: .trailing)
            MeetingEvalHeader(.callEarly).frame(width: 102, alignment: .trailing)
        }
        .font(.callout.weight(.medium)).foregroundStyle(.secondary).padding(.horizontal, 8).padding(.bottom, 7)
    }

    private func duration(_ ms: Double?, precise: Bool = false) -> String {
        guard let ms else { return "—" }
        // Round in milliseconds first so 3,655 ms reads 3.66 s in both tables.
        let seconds = precise ? ms / 1_000 : (ms / 10).rounded() / 100
        return String(format: precise ? "%.3f s" : "%.2f s", seconds)
    }

    private func row(_ group: Study.CallSeries) -> some View {
        let open = expanded == group.id
        let color = group.model == .luna ? Theme.info : Theme.assistantText
        let median = group.median(\.opening)
        let count = group.samples.count
        return Button {
            expanded = open ? nil : group.id
        } label: {
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: open ? "chevron.down" : "chevron.right").font(.caption.bold()).frame(width: 11).foregroundStyle(Theme.info)
                    Text(group.label).fontWeight(.medium)
                }.frame(width: 201, alignment: .leading)
                GeometryReader { geo in
                    Capsule().fill(Theme.inset).overlay(alignment: .leading) {
                        Capsule().fill(color).frame(width: geo.size.width * CGFloat((median ?? 0) / longest))
                    }
                }.frame(height: 8).accessibilityHidden(true)
                Text(duration(median)).fontWeight(.semibold).frame(width: 62, alignment: .trailing)
                Text(duration(group.p95.map(Double.init))).frame(width: 65, alignment: .trailing)
                Text(duration(group.median(\.complete))).frame(width: 80, alignment: .trailing)
                Text("\(group.useful)/\(count)").foregroundStyle(group.useful < count ? Theme.caution : Theme.info).frame(width: 83, alignment: .trailing)
                Text("\(group.onTime)/\(count)").frame(width: 81, alignment: .trailing)
                Text("\(group.beforeReply)/\(count)").foregroundStyle(Theme.info).frame(width: 102, alignment: .trailing)
            }
            .frame(height: 32).padding(.horizontal, 8).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(Theme.selection.opacity(open ? 0.15 : 0), in: RoundedRectangle(cornerRadius: 7))
        .accessibilityLabel(group.label)
        .accessibilityValue("""
        Median opening \(duration(median)), 95th percentile \(duration(group.p95.map(Double.init))), median completion \(duration(group.median(\.complete))). \
        \(group.useful) useful out of \(count), \(group.delivered) delivered, \(group.onTime) under 800 milliseconds, \(group.beforeReply) before the reply.
        """)
        .accessibilityHint(open ? "Collapse results" : "Show timings for each question")
    }

    private func samples(_ group: Study.CallSeries) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Grid(horizontalSpacing: 16, verticalSpacing: 7) {
                GridRow {
                    ForEach(Study.Column.callDetails) { item in
                        MeetingEvalHeader(item)
                    }
                }.fontWeight(.medium).foregroundStyle(.secondary)
                ForEach(group.samples) { sample in
                    GridRow {
                        Text(sample.id.rawValue)
                        Text(duration(sample.sent.map(Double.init), precise: true))
                        Text(duration(sample.opening.map(Double.init), precise: true))
                        Text(duration(sample.complete.map(Double.init), precise: true))
                        Text(sample.words.map(String.init) ?? "—")
                        Text(sample.transport?.rawValue ?? "—")
                        Text(sample.status)
                            .foregroundStyle(sample.late || !sample.useful ? Theme.caution : Color.primary)
                            .gridColumnAlignment(.leading)
                    }
                }
            }.frame(maxWidth: .infinity)
            Divider()
            Text("\(group.delivered) delivered · \(group.underSecond) useful under 1 s · \(group.checks) checks across both speakers. Cases A–E follow the questions in How to test.").meetingHint()
            ForEach(group.samples) { sample in
                if let issue = sample.issue {
                    Text("Case \(sample.id.rawValue) · \(issue)").meetingHint(Theme.caution)
                }
            }
        }.font(.callout)
    }
}

private extension MeetingEvaluation.Column {
    static let callOpening = Self("Median wait", "From the last spoken word until six stable words of a useful answer were visible, or the whole answer if shorter.",
                                  "The replay observed the text as it was drawn. Metrics measures when the text is ready, before drawing.")
    static let callTail = Self("P95", "The 95th percentile of useful opening times, using the nearest rank.",
                               "With at most five answers this is the slowest useful opening. It does not tell you how long the next call will take.")
    static let callComplete = Self("Complete", "The middle wait from the last spoken word to the full useful answer on screen.",
                                   "You may see a useful opening while the rest is arriving.")
    static let callCount = Self("Useful", "How many answers addressed the question without inventing details. We graded the text independently of speed.",
                                "An answer that repeats a previous fact without addressing the follow-up does not count. Expand a row to see the delivered times.")
    static let callFast = Self("<800 ms", "How many useful openings arrived in less than 800 milliseconds.",
                               "Exactly 800 ms misses the target. Expand a row to see the original one-second measure.")
    static let callEarly = Self("Before reply", "How often a useful opening appeared before the user began speaking.",
                                "The microphone track starts 1.24 seconds after each question. Expand a row to see when the next question had already begun.")

    static let callDetails: [Self] = [
        .init("Case", "The questions in How to test, in order.", "A is the handoff question. D asks about time saved, which the fictional trial never measured."),
        .init("To request", "From the last spoken word until the request that checked this question.", "A negative number means the request started while the person was speaking."),
        .init("Opening", "From speech end until the opening stayed visible.", "A revision that disappeared does not count."),
        .init("Complete", "From speech end until the full answer was visible.", "When the entire answer appears together the two times match."),
        .init("Words", "Words in the finished answer, excluding the source label.", "A shorter answer may be easier to glance at."),
        .init("Route", "How the request reached ChatGPT.", "HTTP can be used when the socket is busy. WS → HTTP includes a retry after a disconnect before any text arrived."),
        .init("Timing", "When the opening appeared relative to the microphone reply and the next question.", "Next question means the caller had already started asking something else.")
    ]
}
