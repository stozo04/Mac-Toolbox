import SwiftUI

struct MeetingFastResults: View {
    private typealias Study = MeetingEvaluation
    @State private var topic = Study.InterviewTopic.all
    @State private var expanded: String?

    var body: some View {
        let pairs = Study.fastPairs
        return VStack(alignment: .leading, spacing: 12) {
            MeetingPanel {
                HStack {
                    MeetingLabel("Fast mode", "bolt")
                    Text("Same 10-minute interview  ·  Off → On").foregroundStyle(.secondary)
                    Spacer()
                    Picker("Topic", selection: $topic) {
                        ForEach(Study.InterviewTopic.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.frame(width: 222)
                }
                if pairs.isEmpty {
                    Text("No paired replays are available yet.").meetingHint()
                } else {
                    summary(pairs)
                    VStack(spacing: 0) {
                        headings(total: pairs.first?.off.score(topic).samples.count ?? 0)
                        ForEach(pairs) { pair in
                            Divider()
                            row(pair, pair.off.score(topic), pair.on.score(topic))
                            if expanded == pair.id {
                                details(pair).meetingInset().padding(.vertical, 6)
                            }
                        }
                    }.monospacedDigit()
                    Text("Off is on the left. On is on the right. Each run’s median and P95 include its useful answers. Choose a setting to compare individual questions.").meetingHint()
                }
            }
            MeetingPanel {
                MeetingLabel("How to read this comparison", "checklist")
                Text("Turning Fast mode on requests priority processing. The counts above show what ChatGPT reported for the full interview, including decisions to stay silent.")
                Text("We time the first six stable words or the whole reply if shorter. Both answers must be useful to compare speed. The 800 ms goal includes every question, even misses.")
                Text("The question detail also shows when the first complete bullet appeared. A short bullet can appear before six words.").meetingHint()
                Text("Each setting heard the same fictional voices twice. Run order alternated. Only fictional résumé facts were shared in advance.").meetingHint()
            }
        }
    }

    private func summary(_ pairs: [Study.FastPair]) -> some View {
        let off = pairs.map(\.off)
        let on = pairs.map(\.on)
        let reported = Study.TierCounts.sum(on)
        let before = Study.InterviewScore(samples: off.flatMap { $0.score(topic).samples })
        let after = Study.InterviewScore(samples: on.flatMap { $0.score(topic).samples })
        let passing = on.filter { $0.score(topic).meetsGoal }.count
        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                Image(systemName: reported.fast == 0 ? "info.circle" : "bolt.circle").foregroundStyle(Theme.info)
                Text("ChatGPT reported Fast on \(reported.fast) of \(reported.total) completed checks with Fast mode on.").fontWeight(.semibold)
                Spacer()
                Text("\(reported.standard) Standard  ·  \(reported.unreported) unreported").foregroundStyle(.secondary)
            }
            if reported.fast == 0 {
                Text("No confirmed Fast processing. Timing differences can come from normal variation.").foregroundStyle(Theme.caution)
            }
            Text("""
            Off → On  ·  \(before.useful.count) → \(after.useful.count) useful out of \(after.samples.count)  ·  \(before.fast) → \(after.fast) under 800 ms  ·  \
            \(passing)/\(pairs.count) settings met the 95% goal with Fast mode on
            """)
            outcomes(pairs.flatMap { $0.questions(topic) })
        }.monospacedDigit().meetingInset()
    }

    private func headings(total: Int) -> some View {
        HStack(spacing: 8) {
            Text("Model and effort").frame(maxWidth: .infinity, alignment: .leading)
            heading("Median (s)", "Middle wait for a useful opening.", "The number on the left is Off. On is on the right.", 114)
            heading("P95 (s)", "95th percentile of useful opening times.", "A high P95 means some answers took much longer.", 114)
            heading("Useful / \(total)", "Correct, relevant answers to the whole question.", "Includes every selected question in the denominator.", 98)
            heading("<800 ms", "Useful openings under 800 ms.", "The goal is at least 95% of all selected questions.", 98)
            heading("Before reply", "Useful openings before the candidate spoke.", "The reply gap varies by question.", 106)
        }
        .font(.callout.weight(.medium)).foregroundStyle(.secondary).padding(.horizontal, 8).padding(.bottom, 7)
    }

    private func heading(_ text: String, _ detail: String, _ example: String, _ width: CGFloat) -> some View {
        MeetingEvalHeader(.init(text, detail, example)).frame(width: width, alignment: .trailing)
    }

    private func row(_ pair: Study.FastPair, _ off: Study.InterviewScore, _ on: Study.InterviewScore) -> some View {
        let open = expanded == pair.id
        let total = off.samples.count
        return Button {
            expanded = open ? nil : pair.id
        } label: {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: open ? "chevron.down" : "chevron.right").font(.caption.bold()).frame(width: 11).foregroundStyle(Theme.info)
                    Text(pair.off.label).fontWeight(.medium)
                }.frame(maxWidth: .infinity, alignment: .leading)
                values(seconds(off.openings.median), seconds(on.openings.median), 114)
                values(seconds(off.openings.p95.map(Double.init)), seconds(on.openings.p95.map(Double.init)), 114)
                values("\(off.useful.count)", "\(on.useful.count)", 98)
                values("\(off.fast)", "\(on.fast)", 98)
                values("\(off.early)", "\(on.early)", 106)
            }
            .frame(height: 32).padding(.horizontal, 8).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(Theme.selection.opacity(open ? 0.15 : 0), in: RoundedRectangle(cornerRadius: 7))
        .accessibilityLabel(pair.off.label)
        .accessibilityValue("""
        Off then on, out of \(total) questions. Median \(seconds(off.openings.median)) then \(seconds(on.openings.median)) seconds. \
        95th percentile \(seconds(off.openings.p95.map(Double.init))) then \(seconds(on.openings.p95.map(Double.init))) seconds. \
        \(off.useful.count) then \(on.useful.count) useful. \(off.fast) then \(on.fast) under 800 milliseconds. \(off.early) then \(on.early) before reply.
        """)
        .accessibilityHint(open ? "Collapse results" : "Show grades and opening times")
    }

    private func values(_ off: String, _ on: String, _ width: CGFloat) -> some View {
        HStack(spacing: 5) {
            Text(off)
            Image(systemName: "arrow.right").font(.caption2).foregroundStyle(.secondary)
            Text(on).fontWeight(.semibold)
        }.frame(width: width, alignment: .trailing)
    }

    private func seconds(_ ms: Double?) -> String {
        ms.map { String(format: "%.2f", $0 / 1_000) } ?? "—"
    }

    private func outcomes(_ questions: [Study.FastPair.Question]) -> some View {
        let comparable = questions.compactMap(\.change)
        let ties = comparable.filter { $0 == 0 }.count
        let tieCount = ties == 0 ? "" : "  ·  Tied \(ties)"
        let onOnly = questions.filter { $0.on.useful && !$0.off.useful }.count
        let offOnly = questions.filter { $0.off.useful && !$0.on.useful }.count
        return Text("""
        Useful in both  ·  \(comparable.count)/\(questions.count)  ·  On faster \(comparable.filter { $0 < 0 }.count)  ·  \
        Off faster \(comparable.filter { $0 > 0 }.count)\(tieCount)  ·  Useful only with On \(onOnly)  ·  Useful only with Off \(offOnly)
        """).font(.callout.weight(.medium))
    }

    private func details(_ pair: Study.FastPair) -> some View {
        let questions = pair.questions(topic)
        return VStack(alignment: .leading, spacing: 8) {
            outcomes(questions)
            Text("Opening times in milliseconds. Choose a question to see the grading criteria and how long each step took.").meetingHint()
            Grid(horizontalSpacing: 14, verticalSpacing: 6) {
                GridRow {
                    ForEach(["Question", "Off", "Off grade", "On", "On grade", "Faster opening", "Reported with On"], id: \.self) { Text($0) }
                }.font(.callout.weight(.medium)).foregroundStyle(.secondary)
                ForEach(questions) { question in
                    GridRow {
                        MeetingFastQuestion(question: question).gridColumnAlignment(.leading)
                        timing(question.off)
                        Text(question.off.grade.rawValue).gridColumnAlignment(.leading)
                        timing(question.on)
                        Text(question.on.grade.rawValue).gridColumnAlignment(.leading)
                        Text(question.comparison).gridColumnAlignment(.leading)
                        Text(question.on.processing?.rawValue.capitalized ?? "—").gridColumnAlignment(.leading)
                    }
                }
            }
            Text("Completed checks for the full interview, including silence  ·  Off \(counts(pair.off))  ·  On \(counts(pair.on))").meetingHint()
            Text("Unwanted prompts  ·  Off \(pair.off.unwanted)  ·  On \(pair.on.unwanted)").meetingHint()
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func timing(_ sample: Study.InterviewSample) -> some View {
        Text(sample.opening.map(String.init) ?? "—").gridColumnAlignment(.trailing)
            .foregroundStyle(sample.fast ? Theme.success : sample.useful ? Color.primary : Color.secondary)
    }

    private func counts(_ run: Study.InterviewRun) -> String {
        guard let count = run.receipts else { return "—" }
        return "\(count.fast) Fast, \(count.standard) Standard, \(count.unreported) unreported"
    }
}

private struct MeetingFastQuestion: View {
    let question: MeetingEvaluation.FastPair.Question
    @State private var showing = false

    var body: some View {
        let title = question.id.rawValue + " · " + question.id.context.title
        return Button { showing.toggle() } label: {
            HStack(spacing: 3) {
                Text(title)
                Image(systemName: "info.circle").font(.caption).foregroundStyle(Theme.info)
            }.contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityHint("Show timing, grading criteria and what changed")
        .help(question.id.requirement)
        .popover(isPresented: $showing) {
            MeetingEvalPopover(title: title) {
                Text(question.id.detail)
                Text(question.comparison).fontWeight(.medium)
                if let explanation = question.explanation { Text(explanation) }
                Grid(horizontalSpacing: 12, verticalSpacing: 5) {
                    GridRow {
                        Text("Milliseconds").gridColumnAlignment(.leading)
                        Text("Off").gridColumnAlignment(.trailing)
                        Text("On").gridColumnAlignment(.trailing)
                    }.foregroundStyle(.secondary)
                    stage("Sent after last word", \.sent)
                    stage("Wait for first text", \.toFirstText)
                    stage("First text to display", \.toVisible)
                    Divider()
                    stage("Opening", \.opening).fontWeight(.medium)
                    stage("First complete bullet", \.firstBullet)
                    stage("Full answer", \.complete)
                    Divider()
                    goal("Useful under 800 ms", \.fast)
                    goal("Before reply (\(question.id.context.reply.formatted()) ms)", \.beforeReply)
                    GridRow {
                        Text("Reported tier")
                        Text(question.off.processing?.rawValue.capitalized ?? "—")
                        Text(question.on.processing?.rawValue.capitalized ?? "—")
                    }
                }.monospacedDigit()
                if [question.off, question.on].contains(where: { ($0.sent ?? 0) < 0 }) {
                    Text("Negative times are before the question ended.").meetingHint()
                }
            }
        }
    }

    private func stage(_ name: String, _ duration: KeyPath<MeetingEvaluation.InterviewSample, Int?>) -> some View {
        GridRow {
            Text(name)
            Text(question.off[keyPath: duration]?.formatted() ?? "—")
            Text(question.on[keyPath: duration]?.formatted() ?? "—")
        }
    }

    private func goal(_ name: String, _ met: KeyPath<MeetingEvaluation.InterviewSample, Bool>) -> some View {
        GridRow {
            Text(name)
            Text(question.off[keyPath: met] ? "Yes" : "No")
            Text(question.on[keyPath: met] ? "Yes" : "No")
        }
    }
}
