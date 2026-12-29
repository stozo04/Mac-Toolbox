import SwiftUI

extension MeetingEvaluation {
    enum Page: String, CaseIterable {
        case interview = "Interview", fast = "Fast mode", calls = "Live calls", corrections = "Corrections", models = "Models", speech = "Speech", method = "How to test"
        func export(calls version: MeetingEvaluation.ReplayVersion = .after) -> String {
            switch self {
            case .interview: MeetingEvaluation.interviewCSV
            case .fast: MeetingEvaluation.fastCSV
            case .calls: MeetingEvaluation.callCSV(version)
            case .corrections: MeetingEvaluation.correctionCSV
            case .models: MeetingEvaluation.modelCSV
            case .speech: MeetingEvaluation.speechCSV
            case .method: MeetingEvaluation.guide
            }
        }
    }
}

struct MeetingEvalsView: View {
    typealias Page = MeetingEvaluation.Page
    @Binding var page: Page
    @State private var callVersion = MeetingEvaluation.ReplayVersion.after

    private var reportDate: String {
        switch page {
        case .models, .speech: "Dec 23, 2026"
        case .fast: "Dec 29, 2026"
        case .corrections: "Dec 28, 2026"
        case .calls: callVersion == .before ? "Dec 28, 2026" : "Dec 29, 2026"
        case .interview, .method: "Dec 28–29, 2026"
        }
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                ToolboxTabs(title: "Evaluation view", selection: $page, choices: Page.allCases, height: 26) { Text($0.rawValue) }
                    .frame(width: 660)
                Spacer(minLength: 0)
                ViewThatFits(in: .horizontal) {
                    Text("\(reportDate)  ·  Offline report")
                    Text(reportDate)
                    Image(systemName: "info.circle").help("\(reportDate)  ·  Offline report")
                }.font(.callout).foregroundStyle(.secondary)
                MeetingEvalCopy(page: page, callVersion: callVersion).id(page).id(callVersion).fixedSize()
            }
            ScrollView {
                Group {
                    switch page {
                    case .interview: MeetingInterviewResults()
                    case .fast: MeetingFastResults()
                    case .calls: MeetingCallResults(version: $callVersion)
                    case .corrections: MeetingCorrectionResults()
                    case .models: MeetingModelResults()
                    case .speech: MeetingSpeechResults()
                    case .method: MeetingTestGuide()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 14)
            }.id(page)
        }
    }
}

private struct MeetingEvalCopy: View {
    let page: MeetingEvalsView.Page
    let callVersion: MeetingEvaluation.ReplayVersion
    @State private var copied: Bool?

    private var copyHelp: String {
        switch page {
        case .interview: "Copy CSV for all versions and topics, including missed questions"
        case .fast: "Copy both runs for every setting, including grades, opening times and reported processing speeds"
        case .calls: "Copy CSV for the selected version, including missed questions"
        case .method: "Copy the method and fictional practice questions"
        case .corrections, .models, .speech: "Copy this table’s anonymous measurements in milliseconds"
        }
    }

    var body: some View {
        Button {
            let board = NSPasteboard.general
            board.clearContents()
            copied = board.setString(page.export(calls: callVersion), forType: .string)
        } label: {
            if let copied {
                Label(copied ? "Copied" : "Copy failed", systemImage: copied ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(copied ? Theme.success : Theme.error)
            } else {
                Label(page == .method ? "Copy guide" : "Copy CSV", systemImage: "doc.on.doc")
            }
        }
        .help(copyHelp)
        .accessibilityHint(copyHelp)
        .task(id: copied) {
            guard copied != nil else { return }
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            copied = nil
        }
    }
}

private func seconds(_ milliseconds: Int, digits: Int = 2) -> String {
    let value = digits == 2 ? Double((milliseconds + 5) / 10) / 100 : Double(milliseconds) / 1_000
    return String(format: "%.*f s", digits, value)
}

private struct MeetingModelResults: View {
    @State private var clock = MeetingEvaluation.Clock.request
    @State private var expanded: String?

    private var groups: [MeetingEvaluation.Series] {
        MeetingEvaluation.series.sorted { left, right in
            let key = clock.timing
            if left.median(key) == right.median(key) { return left.worst(key) < right.worst(key) }
            return left.median(key) < right.median(key)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            MeetingPanel {
                HStack {
                    MeetingLabel("Time to six readable words", "timer")
                    Spacer()
                    ToolboxTabs(title: "Timing starts", selection: $clock, choices: MeetingEvaluation.Clock.allCases) { Text($0.rawValue) }
                        .frame(width: 292)
                }
                Text(clock == .request
                     ? "55 streamed replies  ·  5 questions per setting  ·  44 sources each. Shorter bars mean a faster opening."
                     : "Estimate only. We added the original delay between speech end and question recognition for each matching question.")
                    .meetingHint(clock == .request ? .secondary : Theme.caution)
                table
                Text("Choose a heading for help, a fraction for individual results or a model for all five replies.")
                    .meetingHint()
            }
            MeetingPanel {
                MeetingLabel("What we’d try first", "sparkles", color: Theme.assistantText)
                Text("Luna at None and Light tied at 1.058 s from request. None had the faster worst case at 1.42 s. Try it for live cues. Astra Light took 2.02 s and kept all five replies short.")
                Text("Only one Luna None reply was short. No setting reached a one-second median. Your connection and questions will vary.").meetingHint()
                Divider()
                MeetingLabel("What the sources supported", "doc.text.magnifyingglass")
                Text(MeetingEvaluation.review)
            }
        }
    }

    private var table: some View {
        let ranked = groups
        let maximum = ranked.map { $0.median(clock.timing) }.max() ?? 1
        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                MeetingEvalHeader(.model).frame(width: 207, alignment: .leading)
                MeetingEvalHeader(.median(clock)).frame(maxWidth: .infinity, alignment: .trailing)
                MeetingEvalHeader(.slowest(clock)).frame(width: 77, alignment: .trailing)
                MeetingEvalHeader(.within(clock)).frame(width: 85, alignment: .trailing)
                MeetingEvalHeader(.short).frame(width: 58, alignment: .trailing)
                MeetingEvalHeader(.flags).frame(width: 60, alignment: .trailing)
            }
            .font(.callout.weight(.medium)).foregroundStyle(.secondary).padding(.horizontal, 8).padding(.bottom, 7)
            ForEach(ranked) { group in
                Divider()
                row(group, maximum: maximum)
                if expanded == group.id {
                    MeetingModelSamples(group: group).meetingInset().padding(.vertical, 6)
                }
            }
        }.monospacedDigit()
    }

    private func row(_ group: MeetingEvaluation.Series, maximum: Int) -> some View {
        let key = clock.timing
        let open = group.id == expanded
        let color = group.model == .luna ? Theme.info : Theme.assistantText
        let name = group.model.rawValue + ", " + group.effort.title
        let toggle = { expanded = open ? nil : group.id }
        return HStack(spacing: 12) {
            Button(action: toggle) {
                HStack(spacing: 12) {
                    HStack(spacing: 6) {
                        Image(systemName: open ? "chevron.down" : "chevron.right").font(.caption.bold()).frame(width: 11).foregroundStyle(Theme.info)
                        Text(group.model.rawValue).fontWeight(.medium)
                        Text(group.effort.title).foregroundStyle(.secondary)
                    }.frame(width: 207, alignment: .leading)
                    GeometryReader { geometry in
                        Capsule().fill(Theme.inset)
                            .overlay(alignment: .leading) {
                                Capsule().fill(color).frame(width: geometry.size.width * CGFloat(group.median(key)) / CGFloat(maximum))
                            }
                    }.frame(height: 8).accessibilityHidden(true)
                    Text(seconds(group.median(key))).fontWeight(.semibold).frame(width: 66, alignment: .trailing)
                    Text(seconds(group.worst(key))).frame(width: 77, alignment: .trailing)
                }
                .frame(height: 32).contentShape(Rectangle())
            }
            .accessibilityLabel(name)
            .accessibilityValue("Median \(seconds(group.median(key))), slowest \(seconds(group.worst(key))).")
            .accessibilityHint(open ? "Collapse samples" : "Show samples")
            MeetingEvalFraction(group: group, target: .within(clock)).frame(width: 85, alignment: .trailing)
            MeetingEvalFraction(group: group, target: .short).frame(width: 58, alignment: .trailing)
            Button(action: toggle) {
                Text("\(group.flags)").foregroundStyle(group.flags > 0 ? Theme.caution : .secondary)
                    .frame(width: 60, height: 32, alignment: .trailing).contentShape(Rectangle())
            }
            .accessibilityLabel("Flags for \(name)")
            .accessibilityValue("\(group.flags)")
            .help(MeetingEvaluation.Column.flags.help)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 8)
        .background(Theme.selection.opacity(open ? 0.15 : 0), in: RoundedRectangle(cornerRadius: 7))
    }
}

private struct MeetingEvalFraction: View {
    enum Target {
        case short, within(MeetingEvaluation.Clock)

        var column: MeetingEvaluation.Column {
            switch self {
            case .short: .short
            case let .within(clock): .within(clock)
            }
        }

        func matched(_ sample: MeetingEvaluation.Sample) -> Bool {
            switch self {
            case .short: sample.isShort
            case let .within(clock): sample.withinSecond(clock.timing)
            }
        }

        func value(_ sample: MeetingEvaluation.Sample) -> String {
            switch self {
            case .short: "\(sample.words) words"
            case let .within(clock): seconds(sample[keyPath: clock.timing], digits: 3)
            }
        }

        var labels: (met: String, other: String) {
            switch self {
            case .short: ("Short", "\(MeetingEvaluation.Sample.shortLimit)+ words")
            case .within: ("In time", "Over 1 s")
            }
        }
    }

    let group: MeetingEvaluation.Series
    let target: Target
    @State private var showing = false

    var body: some View {
        let count = group.samples.filter(target.matched).count
        let total = group.samples.count
        let column = target.column
        let model = "\(group.model.rawValue) · \(group.effort.title)"
        Button { showing.toggle() } label: {
            Text("\(count)/\(total)").foregroundStyle(Theme.info).fontWeight(.medium)
                .frame(minWidth: 40, minHeight: 32, alignment: .trailing).contentShape(Rectangle())
        }
        .accessibilityLabel("\(column.title) for \(model)")
        .accessibilityValue("\(count) of \(total)")
        .help(column.help)
        .popover(isPresented: $showing) {
            MeetingEvalPopover(title: "\(column.title) · \(count) of \(total)") {
                Text(model).meetingHint()
                Text(column.help)
                VStack(spacing: 8) {
                    ForEach(group.samples) { sample in
                        HStack {
                            Text("Case \(sample.id.rawValue)")
                            Spacer()
                            Text(target.value(sample)).monospacedDigit()
                            if target.matched(sample) {
                                SuccessLabel(target.labels.met).frame(width: 80, alignment: .trailing)
                            } else {
                                Text(target.labels.other).foregroundStyle(.secondary).frame(width: 80, alignment: .trailing)
                            }
                        }.accessibilityElement(children: .combine)
                    }
                }.meetingInset()
            }
        }
    }
}

private struct MeetingModelSamples: View {
    let group: MeetingEvaluation.Series

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Grid(horizontalSpacing: 12, verticalSpacing: 6) {
                GridRow {
                    ForEach(MeetingEvaluation.Column.samples) { MeetingEvalHeader($0) }
                }.fontWeight(.semibold).foregroundStyle(.secondary)
                ForEach(group.samples) { sample in
                    GridRow {
                        Text(sample.id.rawValue)
                        Text(seconds(sample.times.headers, digits: 3))
                        Text(seconds(sample.times.first, digits: 3))
                        Text(seconds(sample.times.opening, digits: 3)).fontWeight(.semibold)
                        Text(seconds(sample.times.complete, digits: 3))
                        Text("\(sample.words)")
                        Text("\(sample.citations)")
                        if sample.checkName {
                            MeetingFlagButton(group: group, sample: sample)
                        } else {
                            Text("—").foregroundStyle(.secondary)
                        }
                        Text(seconds(sample.projected, digits: 3))
                    }
                }
            }.font(.callout).monospacedDigit().frame(maxWidth: .infinity)
            Text("A–E match across settings. Timings start at request. “Sources” counts citations. Choose Check to inspect a flagged name.").meetingHint()
        }
    }
}

private struct MeetingSpeechResults: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            MeetingPanel {
                MeetingLabel("How long should we wait for a pause?", "waveform")
                Text("We kept 600 ms. It was the shortest setting that waited for the end of all 12 questions with pauses.")
                Text("Offline NVIDIA tests  ·  Two voices per replay  ·  59 turns plus 12 questions with deliberate pauses").meetingHint()
                Grid(horizontalSpacing: 14, verticalSpacing: 11) {
                    GridRow {
                        ForEach(MeetingEvaluation.Column.speech) { MeetingEvalHeader($0) }
                }.font(.callout.weight(.medium)).foregroundStyle(.secondary)
                    ForEach(MeetingEvaluation.speech) { row in
                        GridRow {
                            HStack {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.success).opacity(row.id == 600 ? 1 : 0)
                                Text("\(row.id) ms").fontWeight(.semibold)
                            }
                            Text("\(row.segments)")
                            Text("\(row.split)/59")
                            Text("\(row.edits)")
                            Text("\(row.endpoint) ms")
                            Text("\(row.early)/5")
                            Text("\(row.cut)/12").foregroundStyle(row.cut > 0 ? Theme.caution : Theme.success)
                        }
                    }
                }.monospacedDigit().frame(maxWidth: .infinity).meetingInset()
                Text("""
                     We counted word edits across 1,067 reference words. “Early” counts requests before one of five original questions ended. \
                     “Cut short” counts interrupted questions in a separate set of 12. Times are medians. A negative time means we interrupted.
                     """)
                    .meetingHint()
            }
            MeetingPanel {
                MeetingLabel("Why a faster result can be worse", "exclamationmark.triangle", color: Theme.caution)
                Text("At 440 ms we saved 0.15 s in the first replay. With pauses of 320–560 ms before an important detail, seven prompts went out too early.")
                Text("At 600 ms we still missed one question that mentioned another person. After fixing that, all 12 triggered guidance. Invitations to someone else stay quiet.")
                Text("We synthesized voices from a timed transcript. These results can’t predict accuracy on a live microphone.")
                    .meetingHint()
            }
        }
    }
}

private struct MeetingObservedTimings: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Grid(horizontalSpacing: 20, verticalSpacing: 7) {
                GridRow {
                    ForEach(MeetingEvaluation.Column.live) { MeetingEvalHeader($0) }
                }.font(.callout.weight(.semibold)).foregroundStyle(.secondary)
                ForEach(MeetingEvaluation.Question.allCases) { item in
                    let timing = item.baseline
                    GridRow {
                        Text(item.rawValue)
                        Text(seconds(timing.recognition, digits: 3))
                        Text(seconds(timing.first, digits: 3))
                        Text(seconds(timing.opening, digits: 3))
                        Text(seconds(timing.complete, digits: 3))
                        Text(seconds(timing.speechToOpening, digits: 3)).fontWeight(.semibold)
                    }
                }
            }.frame(maxWidth: .infinity).monospacedDigit()
            Text("Recognition starts at estimated speech end. First text, six words and completion start at recognition. The last column includes both waits.").meetingHint()
        }
    }
}

private struct MeetingTestGuide: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            MeetingPanel {
                MeetingLabel("Senior AI Engineer interview", "person.wave.2")
                Text(MeetingEvaluation.interviewMethod).fixedSize(horizontal: false, vertical: true)
            }
            MeetingPanel {
                MeetingLabel("Live calls · December 28–29", "timer")
                Text(MeetingEvaluation.liveMethod).fixedSize(horizontal: false, vertical: true)
            }
            MeetingPanel {
                MeetingLabel("Earlier tests · December 23", "slider.horizontal.3")
                ForEach(MeetingEvaluation.steps) { step in
                    Text(step.id).font(.headline)
                    Text(step.text).fixedSize(horizontal: false, vertical: true)
                    if step.id == MeetingEvaluation.steps.first?.id { MeetingObservedTimings().meetingInset() }
                }
            }
            MeetingPanel {
                MeetingLabel("Try your own comparison", "checklist", color: Theme.assistantText)
                Text(MeetingEvaluation.practice).fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(Array(MeetingEvaluation.questions.enumerated()), id: \.offset) { number, question in
                        Text("\(number + 1).  " + question)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).meetingInset()
                Text(MeetingEvaluation.instructions).fixedSize(horizontal: false, vertical: true)
            }
        }.textSelection(.enabled)
    }
}
