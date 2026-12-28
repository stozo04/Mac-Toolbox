import SwiftUI

struct MeetingCorrectionResults: View {
    typealias Study = MeetingEvaluation

    private func seconds(_ ms: Int?) -> String {
        ms.map { String(format: "%.3f s", Double($0) / 1_000) } ?? "—"
    }

    private func spokenResult(_ sample: Study.CorrectionSample) -> String {
        let answer = sample.answer.map { "Answer after \(seconds($0))." } ?? "No answer."
        let cue = sample.cue.map { "Cue after \(seconds($0))." } ?? "No cue."
        let remaining = sample.remaining.map { " \(seconds(abs($0))) \($0 < 0 ? "after the reply" : "of speech left")." } ?? ""
        return "\(answer) \(cue)\(remaining) \(sample.result). \(sample.checks) checks."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            MeetingPanel {
                MeetingLabel("Corrections while speaking", "waveform")
                Text("One synthetic call per setting  ·  No saved sources  ·  The listener spoke for 8.86 s after the mistake.")
                    .meetingHint()
                Grid(horizontalSpacing: 18, verticalSpacing: 10) {
                    GridRow {
                        ForEach(Study.Column.corrections) { column in MeetingEvalHeader(column) }
                    }.font(.callout.weight(.medium)).foregroundStyle(.secondary)
                    ForEach(Study.corrections) { sample in
                        Divider()
                        GridRow {
                            Text(sample.label).fontWeight(.medium).gridColumnAlignment(.leading)
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel(sample.label)
                                .accessibilityValue(spokenResult(sample))
                            Group {
                                Text(seconds(sample.answer)).gridColumnAlignment(.trailing)
                                Text(seconds(sample.cue)).gridColumnAlignment(.trailing)
                                Text(seconds(sample.remaining)).gridColumnAlignment(.trailing)
                                Text(sample.result)
                                    .foregroundStyle(sample.reviewed && sample.duringSpeech ? Theme.info : Theme.caution)
                                    .gridColumnAlignment(.leading)
                                Text(String(sample.checks)).gridColumnAlignment(.trailing)
                            }.accessibilityHidden(true)
                        }
                    }
                }.monospacedDigit().frame(maxWidth: .infinity)
            }
            MeetingPanel {
                MeetingLabel("What was checked", "info.circle")
                Text("The listener said precision and recall were interchangeable. A useful cue explains the difference while the original answer stays pinned.")
                Text("Cue wait begins at the mistake. Time left measures how much longer the listener spoke. “Timing only” means we saw the timestamp but couldn’t check the wording.")
                Text("A single example can reveal a missed cue. Repeated conversations are needed to compare reliability.").meetingHint()
            }
        }
    }
}

private extension MeetingEvaluation.Column {
    static let corrections = [
        Self("Model and effort", "The selected ChatGPT model and thinking level.", "Each setting handled the same conversation once."),
        Self("Answer", "Time from the end of the caller’s question to the first stable words.", "This question asked how to evaluate retrieval."),
        Self("Cue wait", "Time from the first clear mistake to a visible cue, including speech recognition.", "The listener said that precision and recall were the same."),
        Self("Time left", "How much longer the person spoke after the cue appeared.", "A negative value means the person had finished talking."),
        Self("Result", "Whether a correct distinction was seen beside the original answer.", "Timing only means the display was recorded but the wording could not be checked."),
        Self("Checks", "All coaching requests across both speakers.", "Includes silent decisions and provisional checks.")
    ]
}
