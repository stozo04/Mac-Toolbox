import SwiftUI

/// These are observations of a real conversation replay. Keep them separate
/// from the model-only estimate, which had different sources and questions.
struct MeetingCallResults: View {
    typealias Study = MeetingEvaluation
    @State private var expanded: String?

    private var longest: Double { Study.calls.compactMap { $0.median(\.opening) }.max() ?? 1 }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            MeetingPanel {
                MeetingLabel("From speech to visible guidance", "timer")
                Text("Five questions per setting  ·  Same synthetic interview and fictional source  ·  Reply starts 1.24 s after each question.")
                    .meetingHint()
                VStack(spacing: 0) {
                    headings
                    ForEach(Study.calls) { group in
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
                Text("Luna None had the fastest median at 0.93 s and beat the reply four times. Neither Max setting beat the reply in this interview.")
                Text("One replay per setting on one Mac with NVIDIA transcription. Network load, sources and pace can change the result. Models shows an earlier study.").meetingHint()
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
                Text("\(group.underSecond)/\(count)").frame(width: 81, alignment: .trailing)
                Text("\(group.beforeReply)/\(count)").foregroundStyle(Theme.info).frame(width: 102, alignment: .trailing)
            }
            .frame(height: 32).padding(.horizontal, 8).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(Theme.selection.opacity(open ? 0.15 : 0), in: RoundedRectangle(cornerRadius: 7))
        .accessibilityLabel(group.label)
        .accessibilityValue("""
        Median opening \(duration(median)), 95th percentile \(duration(group.p95.map(Double.init))), median completion \(duration(group.median(\.complete))). \
        \(group.useful) useful out of \(count), \(group.delivered) delivered, \(group.underSecond) under one second, \(group.beforeReply) before the reply.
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
                        Text(sample.socket.map { $0 ? "WebSocket" : "HTTP" } ?? "—")
                        Text(sample.status)
                            .foregroundStyle(sample.late || !sample.useful ? Theme.caution : Color.primary)
                            .gridColumnAlignment(.leading)
                    }
                }
            }.frame(maxWidth: .infinity)
            Divider()
            Text("\(group.delivered) delivered · \(group.checks) checks across both speakers. Cases A–E follow the questions in How to test.").meetingHint()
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
    static let callCount = Self("Useful", "How many answers addressed the question without inventing details. This is a manual review of the text, independent of speed.",
                                "An answer that repeats a previous fact without addressing the follow-up does not count. Expand a row to see the delivered times.")
    static let callFast = Self("Under 1 s", "How many useful openings arrived in less than one second.",
                               "An opening at exactly one second misses this target.")
    static let callEarly = Self("Before reply", "How often a useful opening appeared before the user began speaking.",
                                "The microphone track starts 1.24 seconds after each question. Expand a row to see when the next question had already begun.")

    static let callDetails: [Self] = [
        .init("Case", "The questions in How to test, in order.", "A is the handoff question. D asks about time saved, which the fictional trial never measured."),
        .init("To request", "From the last spoken word until the request that checked this question.", "A negative number means the request started while the person was speaking."),
        .init("Opening", "From speech end until the opening stayed visible.", "A revision that disappeared does not count."),
        .init("Complete", "From speech end until the full answer was visible.", "When the entire answer appears together the two times match."),
        .init("Words", "Words in the finished answer, excluding the source label.", "A shorter answer may be easier to glance at."),
        .init("Route", "How the request reached ChatGPT.", "HTTP can be used when a live connection is unavailable or busy."),
        .init("Timing", "When the opening appeared relative to the microphone reply and the next question.", "Next question means the caller had already started asking something else.")
    ]
}
