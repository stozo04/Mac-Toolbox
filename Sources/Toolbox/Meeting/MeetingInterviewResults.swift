import SwiftUI

struct MeetingInterviewResults: View {
    private typealias Study = MeetingEvaluation
    @State private var version = Study.ReplayVersion.after
    @State private var topic = Study.InterviewTopic.all
    @State private var expanded: String?

    private var runs: [Study.InterviewRun] { Study.interviews.filter { $0.version == version } }

    // Keep the same bar scale when switching versions.
    private var limit: Double { max(1_000, Study.interviews.compactMap { $0.score(topic).openings.median }.max() ?? 0) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            MeetingPanel {
                HStack(spacing: 12) {
                    MeetingLabel("Senior AI Engineer interview", "person.wave.2")
                    Spacer()
                    Picker("Topic", selection: $topic) {
                        ForEach(Study.InterviewTopic.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.frame(width: 222)
                    ToolboxTabs(title: "Interview version", selection: $version, choices: Study.ReplayVersion.allCases) { Text($0.rawValue) }
                        .frame(width: 206)
                }
                Text("10 minutes  ·  Two interviewers  ·  20 questions  ·  The candidate starts speaking 660–1,420 ms after each question.")
                    .meetingHint()
                summary
                VStack(spacing: 0) {
                    headings
                    ForEach(runs) { run in
                        Divider()
                        let score = run.score(topic)
                        row(run, score)
                        if expanded == run.id {
                            details(run, score).meetingInset().padding(.vertical, 6)
                        }
                    }
                }.monospacedDigit()
                Text("Bars show median wait. The line marks 800 ms. Useful shows the change from Before. Choose a row for timings and grades.")
                    .meetingHint()
            }
            MeetingPanel {
                MeetingLabel("What counts as useful", "checklist")
                Text("A useful reply covers the whole request, including any corrections, and makes no unsupported claims. Incomplete, incorrect and missing replies count against the score.")
                Text("We timed the first six stable words on screen, or the full answer if shorter. Median and P95 use only useful replies. The candidate sometimes starts speaking within 800 ms.")
                Text("One full replay per version and setting on one Mac with synthetic audio, NVIDIA transcription and real ChatGPT responses. Only fictional résumé facts were shared in advance.")
                    .meetingHint()
                Text("Before is Toolbox 0.27.0. Trial is the first revision. After uses talking points with Fast mode off. Open Fast mode to compare Off and On.").meetingHint()
                if version == .trial {
                    Text("A separate Astra Medium run stopped after 9 min 24 s with a service error. Of 20 planned questions, 18 received useful answers and none beat 800 ms.").meetingHint()
                }
            }
        }
    }

    private var summary: some View {
        let scores = runs.map { $0.score(topic) }
        let passing = scores.filter(\.meetsGoal).count
        let total = scores.flatMap(\.samples)
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 7) {
                Image(systemName: passing > 0 ? "checkmark.circle.fill" : "clock")
                    .foregroundStyle(passing > 0 ? Theme.success : Theme.caution)
                Text("\(passing) of \(scores.count) settings met the goal").fontWeight(.semibold)
                Text("·  95% useful under 800 ms").foregroundStyle(.secondary)
                Spacer()
                Text("""
                \(total.filter(\.useful).count)/\(total.count) useful  ·  \(total.filter(\.fast).count)/\(total.count) on time  ·  \
                \(total.filter(\.beforeReply).count)/\(total.count) before reply
                """).monospacedDigit()
            }
            breakdown(total)
            if version == .after {
                let both = Study.interviewOverlap(topic)
                Text("""
                In both Trial and After  ·  \(both.useful)/\(total.count) useful  ·  \(both.fast)/\(total.count) under 800 ms  ·  \
                \(both.early)/\(total.count) before reply
                """).font(.callout).monospacedDigit()
            }
        }
        .meetingInset()
    }

    private func breakdown(_ samples: [Study.InterviewSample]) -> some View {
        let missed = Dictionary(grouping: samples, by: \.deadline)
        return Text("""
        Missed 800 ms  ·  \(missed[.request]?.count ?? 0) waiting to send  ·  \(missed[.text]?.count ?? 0) waiting for first text  ·  \
        \(missed[.opening]?.count ?? 0) waiting for an opening  ·  \(missed[.quality]?.count ?? 0) without a useful answer
        """).font(.callout).monospacedDigit()
    }

    private var headings: some View {
        HStack(spacing: 10) {
            MeetingEvalHeader(.init("Model and effort", "The same setting handled both sides of the interview.", "Expand a row to see every selected question."))
                .frame(width: 200, alignment: .leading)
            MeetingEvalHeader(.init("Median", "Middle wait for a useful opening, measured from the last voiced frame.", "The shorter the bar, the sooner the words appeared."))
                .frame(maxWidth: .infinity, alignment: .trailing)
            heading("P95", "Wait at the 95th percentile.", "With 20 useful replies this is the second slowest. With fewer it is the slowest.")
            heading("Complete", "Median wait for the full useful reply.", "The opening can appear while the answer is still streaming.")
            heading("Useful", "Correct and relevant replies out of all selected questions.", "+2 means two more useful answers than Before for this setting and topic.")
            heading("<800 ms", "Useful openings drawn in less than 800 milliseconds.", "An opening at exactly 800 ms misses the target.", width: 91)
            heading("Before reply", "Useful openings drawn before the candidate started speaking.", "The pause varies by question.", width: 102)
        }
        .font(.callout.weight(.medium)).foregroundStyle(.secondary).padding(.horizontal, 8).padding(.bottom, 7)
    }

    private func heading(_ title: String, _ detail: String, _ example: String, width: CGFloat = 80) -> some View {
        MeetingEvalHeader(.init(title, detail, example)).frame(width: width, alignment: .trailing)
    }

    private func row(_ run: Study.InterviewRun, _ score: Study.InterviewScore) -> some View {
        let open = expanded == run.id
        let count = score.samples.count
        let maximum = limit
        let median = score.openings.median
        let change = run.baseline(topic).map { score.useful.count - $0.useful.count }
        let comparison = change.map { $0 == 0 ? "No change from before." : "\(abs($0)) \($0 > 0 ? "more" : "fewer") than before." } ?? ""
        return Button {
            expanded = open ? nil : run.id
        } label: {
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: open ? "chevron.down" : "chevron.right").font(.caption.bold()).frame(width: 11).foregroundStyle(Theme.info)
                    Text(run.label).fontWeight(.medium)
                }.frame(width: 200, alignment: .leading)
                GeometryReader { geo in
                    Capsule().fill(Theme.inset)
                        .overlay(alignment: .leading) {
                            Capsule().fill(run.model == .luna ? Theme.info : Theme.assistantText)
                                .frame(width: geo.size.width * (median ?? 0) / maximum)
                        }
                        .overlay(alignment: .leading) {
                            Rectangle().fill(.primary).frame(width: 1, height: 13).offset(x: geo.size.width * 800 / maximum)
                        }
                }.frame(height: 8)
                cell(time(median)).fontWeight(.semibold)
                cell(time(score.openings.p95.map(Double.init)))
                cell(time(score.completions.median))
                HStack(spacing: 4) {
                    Text("\(score.useful.count)/\(count)")
                    if let change {
                        Text(change == 0 ? "±0" : change.formatted(.number.sign(strategy: .always())))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(change < 0 ? Theme.caution : change > 0 ? Theme.success : Color.secondary)
                            .frame(width: 24, alignment: .trailing)
                    }
                }.frame(width: 80, alignment: .trailing)
                cell("\(score.fast)/\(count)", width: 91)
                    .foregroundStyle(score.meetsGoal ? Theme.success : Theme.caution).fontWeight(.semibold)
                cell("\(score.early)/\(count)", width: 102)
            }
            .frame(height: 32).padding(.horizontal, 8).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(Theme.selection.opacity(open ? 0.15 : 0), in: RoundedRectangle(cornerRadius: 7))
        .accessibilityLabel(run.label)
        .accessibilityValue("""
        Median \(time(median)). 95th percentile \(time(score.openings.p95.map(Double.init))). Median completion \(time(score.completions.median)). \
        \(score.useful.count) useful answers out of \(count). \(comparison) \(score.fast) under 800 milliseconds. \(score.early) before reply.
        """)
        .accessibilityHint(open ? "Collapse results" : "Show measured questions")
    }

    private func time(_ value: Double?) -> String {
        guard let value else { return "—" }
        return String(format: value.rounded() == value ? "%.0f ms" : "%.1f ms", value)
    }

    private func cell(_ text: String, width: CGFloat = 80) -> some View {
        Text(text).frame(width: width, alignment: .trailing)
    }

    private func details(_ run: Study.InterviewRun, _ score: Study.InterviewScore) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            if let prior = run.baseline(topic) {
                let change = score.changes(from: prior)
                let delta = change.median.map { $0 > 0 ? "+" + time($0) : time($0) } ?? "—"
                Text("Compared with before  ·  \(change.gained) newly useful  ·  \(change.lost) no longer useful  ·  Median change \(delta) across \(change.paired) useful in both")
                    .font(.callout.weight(.medium))
            }
            let answers = score.useful
            let send = time(Study.Waits(answers.compactMap(\.sent)).median)
            let cloud = time(Study.Waits(answers.compactMap(\.toFirstText)).median)
            let screen = time(Study.Waits(answers.compactMap(\.toVisible)).median)
            Text("Median by stage  ·  Speech end to request \(send)  ·  Request to first text \(cloud)  ·  First text to screen \(screen)")
                .font(.callout.weight(.medium))
            breakdown(score.samples)
            Text("Times in ms from the last word. Negative times mean work began during speech. Choose a question for its criteria, grades and opening times across versions.").meetingHint()
            Grid(horizontalSpacing: 16, verticalSpacing: 6) {
                GridRow {
                    ForEach(["Question", "Request", "First text", "Visible", "Complete", "Reply", "Before reply", "Grade"], id: \.self) { Text($0) }
                }.font(.callout.weight(.medium)).foregroundStyle(.secondary)
                ForEach(score.samples) { sample in
                    GridRow {
                        MeetingEvalHeader(.init(sample.id.rawValue + " · " + sample.id.context.title, sample.id.detail, run.history(sample.id)))
                            .gridColumnAlignment(.leading)
                        detail(sample.sent)
                        detail(sample.firstText)
                        detail(sample.opening).fontWeight(.semibold)
                        detail(sample.complete)
                        detail(sample.id.context.reply)
                        Text(sample.useful ? (sample.beforeReply ? "Yes" : "No") : "—")
                        Text(sample.status).gridColumnAlignment(.leading)
                            .foregroundStyle(sample.fast ? Theme.success : sample.useful ? Color.primary : Theme.caution)
                    }
                }
            }
            let correction = run.correctionMS.map { time(Double($0)) } ?? "Missed"
            Text("Whole interview  ·  \(run.checks) checks  ·  \(run.repeats) repeats  ·  Precision vs. recall correction \(correction)  ·  \(run.unwanted) unwanted prompts")
                .meetingHint()
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func detail(_ value: Int?) -> some View {
        Text(value.map(String.init) ?? "—").gridColumnAlignment(.trailing)
    }
}
