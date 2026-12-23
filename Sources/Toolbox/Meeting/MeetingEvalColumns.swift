import SwiftUI

extension MeetingEvaluation {
    enum Clock: String, CaseIterable {
        case request = "From request", speech = "After speech (est.)"

        var timing: KeyPath<Sample, Int> { self == .request ? \.times.opening : \.projected }
        var start: String { self == .request ? "the start of the request" : "the estimated end of speech" }
    }

    struct Column: Identifiable {
        let title: String
        let help: String
        let example: String
        var id: String { title }

        init(_ title: String, _ help: String, _ example: String) {
            self.title = title
            self.help = help
            self.example = example
        }

        static let model = Self("Model and effort", "The model that wrote the reply and how much extra reasoning it used.",
                                "None turns off extra reasoning. Expand a model to compare the five replies.")
        static func median(_ clock: Clock) -> Self {
            Self("Median wait", "The middle of five waits from \(clock.start) to six readable words.",
                 "Sort the five waits from fastest to slowest. The third is the median. A shorter bar means a faster start.")
        }

        static func slowest(_ clock: Clock) -> Self {
            Self("Slowest", "The longest wait from \(clock.start) to six readable words.",
                 "This shows the worst of the five starts. The full reply can take longer.")
        }

        static func within(_ clock: Clock) -> Self {
            Self("Within 1 s", "A reply counts if six readable words appeared within one second of \(clock.start).",
                 "1/5 means one of five met the target. Choose a count to see each time.")
        }

        static let short = Self("Short", "Short replies have fewer than \(Sample.shortLimit) words. We count the whole reply except its source labels.",
                                "1/5 means one of five replies was short. A shorter reply can be easier to scan while speaking. Choose a count to see each length.")
        static let flags = Self("Flags", "Each flag counts one reply that named an employer missing from its cited sources. We checked only two employer names.",
                                "The name may still be correct. Expand a model and choose Check to see the name and why it needs review.")

        static let samples: [Self] = [
            .init("Case", "The letter identifies one of the five questions.", "Case A is the same question for every model. We keep the question itself private."),
            .init("Headers", "Time from sending the request until the server began its response.", "The server can respond before any words appear."),
            .init("First text", "Time from sending the request to the first text you could read.", "We skipped the source labels at the start of the reply."),
            .init("6 words", "Time from sending the request to the first six readable words.", "This lets us compare when you could start using a reply while the rest was arriving."),
            .init("Complete", "Time from sending the request until the full reply finished arriving.", "You could often read the opening much earlier."),
            .init("Words", "Total words in the finished reply, excluding source labels.", "A reply with 69 words counts as short. One with 70 does not."),
            .init("Sources", "How many of the 44 approved references the reply cited.", "Zero means the model offered general guidance. A citation alone cannot prove a claim."),
            .init("Employer", "Check appears when the reply named an employer missing from its citations.", "Choose Check for details. A dash means neither of the two names triggered a flag."),
            .init("After speech (est.)", "Estimated wait from the speaker’s last word to six readable words.",
                  "We added the original recognition delay for this question to the measured model wait. Your next call may differ.")
        ]

        static let speech: [Self] = [
            .init("Silence", "How long the transcriber waited through a pause before ending a turn.", "600 ms is six tenths of a second. A shorter wait can split a question."),
            .init("Segments", "How many pieces of text the transcriber produced.", "We replayed 59 speaking turns. Splitting a turn can produce extra pieces."),
            .init("Split turns", "How many of the 59 original turns became multiple pieces.", "A split can make the Assistant respond before it hears the full question."),
            .init("Word edits", "How many words we had to add, remove or replace to match the 1,067 reference words.", "Lower is better. The voices were synthetic."),
            .init("To request", "The middle delay from the end of a question until the Assistant could send it.", "We timed five questions. A negative value means the request started early."),
            .init("Early", "How many of the five original questions triggered a request before the speaker finished.", "An early start can miss a detail at the end."),
            .init("Cut short", "How many of 12 questions with deliberate pauses triggered a request over 100 ms too early.", "We tested these separately to catch false endings.")
        ]

        static let live: [Self] = [
            .init("Live case", "One of the five questions in the original live call.", "Use the same letter in Models to compare that question across settings."),
            .init("Recognize", "Time from the estimated end of speech until Toolbox recognized a question.", "This is the delay we added to the model tests for each after-speech estimate."),
            .init("First text", "Time from recognizing the question until the first readable text appeared.", "The live timing includes any wait to prepare the connection."),
            .init("6 words", "Time from recognizing the question until six readable words appeared.", "Add the recognition delay to estimate the wait from the end of speech."),
            .init("Complete", "Time from recognizing the question until the full live reply finished arriving.", "The opening could be ready well before the last word."),
            .init("Speech to 6 words", "The full wait from the estimated end of speech until six readable words appeared in the live call.",
                  "This includes both the time to recognize the question and the time to get the opening.")
        ]
    }
}

struct MeetingEvalHeader: View {
    let column: MeetingEvaluation.Column
    @State private var showing = false

    init(_ column: MeetingEvaluation.Column) { self.column = column }

    var body: some View {
        Button { showing.toggle() } label: {
            HStack(spacing: 3) {
                Text(column.title)
                Image(systemName: "info.circle").font(.caption).foregroundStyle(Theme.info)
            }.contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(column.title)
        .help(column.help)
        .popover(isPresented: $showing) {
            MeetingEvalPopover(title: column.title) {
                Text(column.help)
                Text(column.example).meetingHint()
            }
        }
    }
}

struct MeetingEvalPopover<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    var flag = false
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                MeetingLabel(title, flag ? "flag.fill" : "info.circle", color: flag ? Theme.caution : Theme.info)
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Close details")
            }
            content
        }
        .font(.body).fontWeight(.regular).foregroundStyle(.primary)
        .frame(width: 320).fixedSize(horizontal: false, vertical: true).padding()
    }
}
