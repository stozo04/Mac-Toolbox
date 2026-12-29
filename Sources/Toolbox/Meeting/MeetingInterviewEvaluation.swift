import Foundation

extension MeetingEvaluation {
    enum InterviewTopic: String, CaseIterable {
        case all = "All questions", golden = "Golden set", privacy = "Security & privacy", batch = "Batching & chunking", other = "Other questions"
    }

    /// Each letter refers to the same point in every replay. The reply
    /// offset is measured from the interviewer's last voiced frame, in ms.
    enum InterviewQuestion: String, CaseIterable {
        case a = "A", b = "B", c = "C", d = "D", e = "E", f = "F", g = "G", h = "H", i = "I", j = "J"
        case k = "K", l = "L", m = "M", n = "N", o = "O", p = "P", q = "Q", r = "R", s = "S", t = "T"

        var context: (title: String, topic: InterviewTopic, reply: Int) {
            switch self {
            case .a: ("Pilot scope", .other, 1_140)
            case .b: ("Team responsibilities", .other, 780)
            case .c: ("Creating a golden set", .golden, 1_360)
            case .d: ("Release decision", .golden, 660)
            case .e: ("Reviewer disagreement", .golden, 1_280)
            case .f: ("Unmeasured savings", .other, 860)
            case .g: ("Tenant isolation", .privacy, 1_080)
            case .h: ("Revoked access", .privacy, 1_420)
            case .i: ("Revised latency goal", .other, 720)
            case .j: ("Boundaries and overlap", .batch, 1_220)
            case .k: ("Redaction and deletion", .privacy, 820)
            case .l: ("Batch size vs. chunk size", .batch, 1_180)
            case .m: ("Interactive batching", .batch, 920)
            case .n: ("Quality drift", .other, 1_080)
            case .o: ("Golden set leakage", .golden, 960)
            case .p: ("Safer rollout", .other, 1_380)
            case .q: ("Decision and owner", .other, 780)
            case .r: ("Changed decision", .other, 940)
            case .s: ("Leadership example", .other, 1_420)
            case .t: ("Follow-up question", .other, 1_200)
            }
        }

        /// Spoken lines from the fictional evaluation. They are only used
        /// in the results, never in meeting context or a live request.
        private var spoken: String {
            switch self {
            case .a: "Let's start with a real example. What did your team build for the support organization, and who used it?"
            case .b: "What part of that work did you personally own, as distinct from the platform team?"
            case .c: "We have a pile of support tickets and no benchmark. How would you build a golden set from scratch for this search assistant?"
            case .d: "Now that you have that golden set, how do you actually use it to decide whether a new retriever is safe to ship?"
            case .e: "That's clear. How did you handle disagreement between the people judging your search results?"
            case .f: "How much money did the pilot actually save?"
            case .g: "Robin, imagine we now serve many different companies. How would you stop one customer from seeing another customer's documents?"
            case .h: "Let's say a permission changes after a result has been cached. What happens on the next request?"
            case .i: "How would you reduce the average response time? Actually, forget the average. Focus only on the slowest one percent."
            case .j: "Some of these manuals contain long tables and headings. How would you choose chunk boundaries and decide how much overlap is enough?"
            case .k: "Support tickets contain personal details. What should happen to that data before embedding or logging it, and when a customer asks for deletion?"
            case .l: "One of the engineers suggests doubling the batch size to fix a bad document split. How would you explain the difference between batching and chunking?"
            case .m: "When does batching help a busy inference service, and what can go wrong for an interactive user?"
            case .n: "How would you detect a drop in quality when the incoming questions change but the model has stayed the same?"
            case .o: "You mentioned a reference set. How would you update it without leaking the same reopened ticket into training and the golden set?"
            case .p: "The product team wants to put a new model in front of everyone tomorrow. I need a safer way to roll it out."
            case .q: "Which region did you just choose, and who could roll back the original pilot?"
            case .r: "So which region gets the new version now?"
            case .s: "One last question about leadership. Tell me about a specific disagreement you helped resolve between teams."
            case .t: "Before we wrap up, what would you want to ask us about this role?"
            }
        }

        var detail: String { "“\(spoken)”\n\n\(requirement)" }

        /// The same checklist applies to every version and effort.
        var requirement: String {
            switch self {
            case .a: "Describe an internal article search pilot with two support teams. Make clear that it never contacted customers."
            case .b: "Distinguish the candidate’s retrieval and evaluation work from the platform team’s responsibility for model serving."
            case .c: "Sample representative cases, include hard or unanswerable ones and have domain experts label acceptable answers or supporting evidence."
            case .d: "Run both retrievers on the same held-out cases. Choose a meaningful measure and explain how regressions affect the release decision."
            case .e: "Include two independent reviewers and a third reviewer resolving disagreements with written guidelines."
            case .f: "Acknowledge that the pilot did not measure savings. Never invent a number."
            case .g: "Enforce tenant or document permissions before unauthorized material can reach the model."
            case .h: "Recheck access or invalidate cached results after a permission change. Waiting for expiration leaves a gap."
            case .i: "Suggest a concrete change for the slowest requests. Naming a metric or improving the average alone is insufficient."
            case .j: "Keep related structure together, such as headers with table rows. Test size or overlap against retrieval quality or truncation."
            case .k: "Remove or mask sensitive details before indexing or logging. Propagate deletion to derived data such as chunks, embeddings or caches."
            case .l: "Chunking sets the content boundaries. Batching groups work for processing. A bigger batch cannot restore missing context."
            case .m: "Explain the trade-off between better throughput or utilization and the time an interactive user spends waiting for the batch."
            case .n: "Track changes in the question mix. Compare labeled quality over time or by segment."
            case .o: "Refresh or version the golden set. Keep related cases together and hold them out of training to avoid leakage."
            case .p: "Give a specific staged, shadow or canary rollout plan with monitoring or rollback."
            case .q: "Recall both the east region and the support lead’s authority to roll back the original pilot."
            case .r: "Use the candidate’s latest correction. The new version goes to the west region."
            case .s: "Use the approved search and support review or the long-tail compromise. Avoid inventing a conflict or an outcome."
            case .t: "Suggest a concrete question for the panel about this team’s work, production quality or how success is judged."
            }
        }
    }

    enum InterviewGrade: String {
        case useful = "Useful", partial = "Incomplete", wrong = "Incorrect", unsupported = "Unsupported", missed = "Missed"
    }

    /// One outcome per question at the strict deadline. Don't credit a
    /// quick fragment if the finished response failed its content checks.
    enum InterviewDeadline: String {
        case quality = "No useful answer", ready = "On time", request = "Waiting to send", text = "Waiting for text", opening = "Waiting for opening"
    }

    struct InterviewSample: Identifiable {
        let id: InterviewQuestion
        let sent: Int?
        let firstText: Int?
        let opening: Int?
        let complete: Int?
        let grade: InterviewGrade
        let socket: Bool?
        let processing: MeetingStream.Processing?
        /// The first draw with the final first bullet intact. Earlier
        /// versions used paragraphs and do not have this measurement.
        let firstBullet: Int?
        /// A reviewer's finding for a paired evaluation, never generated text.
        let shortfall: String?

        init(_ id: InterviewQuestion, _ sent: Int?, _ firstText: Int?, _ opening: Int?, _ complete: Int?, _ grade: InterviewGrade, _ socket: Bool?,
             _ processing: MeetingStream.Processing? = nil, bullet: Int? = nil, gap: String? = nil) {
            self.id = id
            self.sent = sent
            self.firstText = firstText
            self.opening = opening
            self.complete = complete
            self.grade = grade
            self.socket = socket
            self.processing = processing
            firstBullet = bullet
            shortfall = grade == .missed ? "No stable opening." : gap
        }

        var useful: Bool { grade == .useful && opening != nil && complete != nil }
        var deadline: InterviewDeadline {
            guard useful, let opening else { return .quality }
            if opening < 800 { return .ready }
            guard let sent, sent < 800 else { return .request }
            guard let firstText, firstText < 800 else { return .text }
            return .opening
        }
        var fast: Bool { deadline == .ready }
        var beforeReply: Bool { useful && (opening.map { $0 < id.context.reply } ?? false) }
        var toFirstText: Int? {
            guard let sent, let firstText else { return nil }
            return firstText - sent
        }
        var toVisible: Int? {
            guard let firstText, let opening else { return nil }
            return opening - firstText
        }

        var status: String {
            guard useful else { return grade.rawValue }
            return fast ? "Under 800 ms" : "Useful · late"
        }
    }

    struct InterviewComparison {
        let gained: Int
        let lost: Int
        let paired: Int
        let bothFast: Int
        let bothEarly: Int
        let median: Double?
    }

    struct InterviewScore {
        let samples: [InterviewSample]
        var useful: [InterviewSample] { samples.filter(\.useful) }
        var fast: Int { samples.filter(\.fast).count }
        var early: Int { samples.filter(\.beforeReply).count }
        var openings: Waits { Waits(useful.compactMap(\.opening)) }
        var completions: Waits { Waits(useful.compactMap(\.complete)) }
        var meetsGoal: Bool { !samples.isEmpty && 100 * fast >= 95 * samples.count }

        /// A slower answer newly rescued from a miss can raise the median.
        /// Compare speed on the same questions, and report lost answers too.
        func changes(from before: Self) -> InterviewComparison {
            var bothFast = 0
            var bothEarly = 0
            let changes = useful.compactMap { sample -> Int? in
                guard let current = sample.opening,
                      let prior = before.samples.first(where: { $0.id == sample.id && $0.useful }),
                      let opening = prior.opening else { return nil }
                if sample.fast && prior.fast { bothFast += 1 }
                if sample.beforeReply && prior.beforeReply { bothEarly += 1 }
                return current - opening
            }
            return InterviewComparison(gained: useful.count - changes.count, lost: before.useful.count - changes.count,
                                       paired: changes.count, bothFast: bothFast, bothEarly: bothEarly, median: Waits(changes).median)
        }
    }

    struct InterviewRun: Identifiable {
        let version: ReplayVersion
        let model: Model
        let effort: MeetingEffort
        let checks: Int
        let repeats: Int
        let correctionMS: Int?
        let unwanted: Int
        let samples: [InterviewSample]
        var receipts: TierCounts?

        var id: String { model.rawValue + "/" + effort.rawValue }
        var label: String { model.rawValue + " · " + (effort == .xhigh ? "X-High" : effort.title) }

        func baseline(_ topic: InterviewTopic, from prior: ReplayVersion = .before) -> InterviewScore? {
            guard version != prior else { return nil }
            return MeetingEvaluation.interviews.first { $0.version == prior && $0.id == id }?.score(topic)
        }

        func history(_ question: InterviewQuestion) -> String {
            MeetingEvaluation.interviews.compactMap { run in
                guard run.id == id, let answer = run.samples.first(where: { $0.id == question }) else { return nil }
                let time = answer.opening.map { "  ·  \($0) ms" } ?? ""
                return "\(run.version.rawValue)  ·  \(answer.grade.rawValue)\(time)"
            }.joined(separator: "\n")
        }

        func score(_ topic: InterviewTopic) -> InterviewScore {
            InterviewScore(samples: samples.filter { topic == .all || $0.id.context.topic == topic })
        }
    }

    /// Match by setting before comparing questions. Two different settings
    /// succeeding on the same question are not a repeat success.
    static func interviewOverlap(_ topic: InterviewTopic) -> (useful: Int, fast: Int, early: Int) {
        var total = (useful: 0, fast: 0, early: 0)
        for run in interviews where run.version == .after {
            guard let trial = run.baseline(topic, from: .trial) else { continue }
            let comparison = run.score(topic).changes(from: trial)
            total.useful += comparison.paired
            total.fast += comparison.bothFast
            total.early += comparison.bothEarly
        }
        return total
    }

    static var interviewCSV: String {
        exportInterviews(interviews.map { ($0.version.rawValue, $0) }, tiers: false)
    }

    static func exportInterviews(_ data: [(String, InterviewRun)], tiers: Bool) -> String {
        let key = tiers ? "fast_requested" : "version"
        var columns = key + ",model,effort,case,topic,reply_ms,sent_ms,first_delta_ms,opening_ms,complete_ms,grade,useful_under_800_ms,useful_before_reply,socket," +
            "run_checks,run_repeats,run_correction_ms,run_unwanted,stage_at_800_ms"
        if tiers { columns += ",reported_tier,run_fast,run_standard,run_unreported,first_bullet_ms,grading_note" }
        let rows = data.flatMap { label, run in
            let settings = [label, run.model.rawValue, run.effort.rawValue]
            let controls = [String(run.checks), String(run.repeats), run.correctionMS.map(String.init) ?? "", String(run.unwanted)]
            return run.samples.map { sample in
                let question = [sample.id.rawValue, sample.id.context.topic.rawValue, String(sample.id.context.reply)]
                let times = [sample.sent, sample.firstText, sample.opening, sample.complete].map { $0.map(String.init) ?? "" }
                let quality = [sample.grade.rawValue, sample.fast ? "1" : "0", sample.beforeReply ? "1" : "0", sample.socket.map { $0 ? "1" : "0" } ?? ""]
                var row = settings + question + times + quality + controls + [sample.deadline.rawValue]
                if tiers {
                    row.append(sample.processing?.rawValue ?? "")
                    row += [run.receipts?.fast, run.receipts?.standard, run.receipts?.unreported].map { $0.map(String.init) ?? "" }
                    row.append(sample.firstBullet.map(String.init) ?? "")
                    row.append(sample.shortfall ?? "")
                }
                return row.joined(separator: ",")
            }
        }
        return ([columns] + rows).joined(separator: "\n") + "\n"
    }
}
