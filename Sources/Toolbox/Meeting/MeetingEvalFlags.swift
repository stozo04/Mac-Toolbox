import SwiftUI

extension MeetingEvaluation {
    /// All four flags in this study refer to the same word and citation. Keep the real
    /// name out of the report, the clipboard exports and the app bundle.
    struct NameCheck: Identifiable {
        let id: Int
        let employer: String?
        static let reason = "The reply cited only source 35. That source doesn’t name this employer, but 13 other approved sources do."

        init?(sample: Sample, files: MeetingFiles) {
            guard sample.checkName else { return nil }
            id = sample.run
            #if DEBUG
            employer = Self.localLabel(in: files)
            #else
            employer = nil
            #endif
        }

        #if DEBUG
        // Only the evaluator's preview can resolve this alias, and only on a click.
        static let labelFile = "evals-2026-12-23-employer-a.txt"

        private static func localLabel(in files: MeetingFiles) -> String? {
            let url = files.root.appendingPathComponent(labelFile)
            guard let data = try? MeetingFiles.data(at: url, limit: 256),
                  let name = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  (1...60).contains(name.count), name.contains(where: \.isLetter),
                  name.allSatisfy({ $0.isLetter || $0.isNumber || " &.-'’".contains($0) }) else { return nil }
            return name
        }
        #endif
    }
}

struct MeetingFlagButton: View {
    @Environment(MeetingModel.self) private var model
    let group: MeetingEvaluation.Series
    let sample: MeetingEvaluation.Sample
    @State private var detail: MeetingEvaluation.NameCheck?

    var body: some View {
        Button {
            detail = MeetingEvaluation.NameCheck(sample: sample, files: model.library.files)
        } label: {
            HStack(spacing: 4) {
                Text("Check").fontWeight(.semibold)
                Image(systemName: "chevron.right").font(.caption2.bold())
            }
            .foregroundStyle(Theme.caution)
            .padding(.horizontal, 6).padding(.vertical, 3)
            .background(Theme.caution.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Check employer name for case \(sample.id.rawValue)")
        .help("See which employer name needs review and why.")
        .popover(item: $detail) { check in
            MeetingEvalPopover(title: "Employer name flagged", flag: true) {
                Text("\(group.model.rawValue) · \(group.effort.title) · Case \(sample.id.rawValue) · Run \(check.id)").meetingHint()
                let name = Text(verbatim: check.employer ?? "[Employer A]").bold().foregroundStyle(Theme.caution)
                Text("“At \(name), …”").font(.title3).frame(maxWidth: .infinity, alignment: .leading).meetingInset()
                Text(MeetingEvaluation.NameCheck.reason)
                Text("The name may be correct. Verify where the work happened before using this example.").meetingHint()
                Text(check.employer == nil ? "The public report hides employer names." : "This name is visible only in your local preview.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
