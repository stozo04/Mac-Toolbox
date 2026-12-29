import Foundation

extension MeetingEvaluation {
    /// The same 59 synthetic turns and 12 additional pause challenges at each setting.
    /// A negative endpoint means the first request began before the question ended.
    struct SpeechTrial: Identifiable {
        let id: Int
        let segments: Int
        let split: Int
        let edits: Int
        let endpoint: Int
        let projected: Int
        let early: Int
        let cut: Int
    }

    static let speech: [SpeechTrial] = [
        .init(id: 240, segments: 87, split: 18, edits: 40, endpoint: -1_133, projected: 1_153, early: 3, cut: 12),
        .init(id: 300, segments: 64, split: 4, edits: 37, endpoint: 349, projected: 2_669, early: 1, cut: 12),
        .init(id: 360, segments: 60, split: 1, edits: 39, endpoint: 418, projected: 2_720, early: 0, cut: 10),
        .init(id: 440, segments: 59, split: 0, edits: 37, endpoint: 511, projected: 2_800, early: 0, cut: 7),
        .init(id: 520, segments: 59, split: 0, edits: 36, endpoint: 580, projected: 2_881, early: 0, cut: 4),
        .init(id: 600, segments: 59, split: 0, edits: 39, endpoint: 660, projected: 2_966, early: 0, cut: 0),
        .init(id: 720, segments: 59, split: 0, edits: 41, endpoint: 778, projected: 3_087, early: 0, cut: 0)
    ]

    // Exports are assembled from typed constants only. No meeting, plan or user data is read.
    static var modelCSV: String {
        let columns = "model,effort,case,run,headers_ms,first_text_ms,six_words_ms,complete_ms,words,text_deltas,sources_cited,uses_digits,name_flag," +
            "live_speech_to_recognition_ms,live_recognition_to_first_text_ms,live_recognition_to_six_ms,live_recognition_to_complete_ms,estimated_speech_to_six_ms"
        let rows = series.flatMap { group in
            group.samples.map { value in
                let live = value.id.baseline
                let times = value.times
                let fields = [value.run, times.headers, times.first, times.opening, times.complete, value.words, value.deltas,
                              value.citations, value.usesDigits ? 1 : 0, value.checkName ? 1 : 0, live.recognition, live.first, live.opening, live.complete, value.projected]
                return ([group.model.rawValue, group.effort.rawValue, value.id.rawValue] + fields.map(String.init)).joined(separator: ",")
            }
        }
        return ([columns] + rows).joined(separator: "\n") + "\n"
    }

    static var speechCSV: String {
        let columns = "silence_ms,segments,split_of_59,word_edits_of_1067,median_endpoint_ms,estimated_speech_to_six_ms,early_of_5,cut_of_12"
        let rows = speech.map { row in
            [row.id, row.segments, row.split, row.edits, row.endpoint, row.projected, row.early, row.cut].map(String.init).joined(separator: ",")
        }
        return ([columns] + rows).joined(separator: "\n") + "\n"
    }

    struct Step: Identifiable {
        let id: String
        let text: String
    }

    static let interviewMethod = """
    Start with a fictional interview and a written checklist for each question. Share only reviewed résumé facts. Include a requested detail that was never \
    measured, a correction, an implied request and a handoff to someone else. Keep the checklist out of the requests. Score whether the response covered \
    every required point before checking its timing. For example, ask how to build a golden set and then how to use it. A good answer explains who \
    labels representative and difficult cases, how to compare releases on the same held-out cases and when to block a release. Also check how the \
    candidate handles revoked access, deletion and the different effects of batching work and splitting documents.

    Before uses Toolbox 0.27.0. Trial is the first revision. After uses talking points with Fast mode off. Each heard the same ten minutes of two-track synthetic audio in real time. \
    During Trial a separate Astra Medium call stopped at 9:24 with a service error. We counted 18 useful answers out of 20, none under 800 ms. The comparison uses a fresh full replay.

    We timed from the interviewer’s last voiced frame to the first six stable words drawn on the Mac, or the entire reply if shorter. The request time \
    marks the start of sending, including final encoding and any sign-in refresh. The first text from \
    ChatGPT can be a label. The remaining wait includes streaming, checks, confirmation of the spoken words and drawing. We calculate each stage’s \
    median separately, so the medians may not add up to the middle wait.

    A setting meets the timing goal if at least 19 of 20 answers were useful and appeared in under 800 ms. Topic filters apply the same 95% rule within that \
    topic. The paired change compares useful answers on the same question and setting with Before. A negative change means guidance arrived sooner. \
    The other counts show where answers became useful or lost that rating. After also shows how often each result held for the same question and setting \
    in both Trial and After. Those runs used different builds. They cannot establish performance over repeated calls on one build.

    Each miss counts once. If the answer failed review or never appeared, it counts as no useful answer. For a useful but late reply, the breakdown \
    shows which step was still pending just before 800 ms. A delay exactly at the cutoff misses the goal.

    Count the correction only if it distinguishes precision from recall before the candidate fixes the mistake. Unwanted prompts include wrong or \
    unnecessary cues and withdrawn fragments. A repeated check means Toolbox sent the same words from that turn with the same speaker and recent context. \
    Each interview has one set of these counts. Copy CSV includes all versions and topics. It repeats the counts on each row for that run.

    Fast mode compares After with a second run requesting Fast on the same model and effort. We alternated which ran first. Count a faster opening \
    only for questions with useful answers in both runs. Choose a question to see what was missing or which stage saved the most time. Actual processing \
    comes from each completed response. The totals include silent decisions and exclude warm-up. A blank tier in the CSV means there was no completed \
    response linked to that question. A short wait by itself cannot confirm that Fast processing was used.
    """

    static let liveMethod = """
    We replayed the same two synthetic audio tracks once per version and setting through NVIDIA transcription and the live Assistant. \
    Each call used the five practice questions below and one approved fictional fact. The microphone replied 1.24 seconds after each question. \
    We measured from the last voiced frame to the first six words that stayed on screen, or the full answer if shorter. \
    The test build compared each drawing of the answer with its final wording in memory. Metrics measures when guidance is ready, before drawing. \
    We checked each displayed answer against the question and the reviewed fact. Unsupported claims and repeats that fail to answer a follow-up count as misses. \
    Include misses in every fraction. Compare useful openings under 800 ms in the table. Expand a row for the original one-second measure. \
    The older Models and Speech tests used different questions and sources.

    In a separate correction test, the caller asked about evaluating retrieval. The listener then claimed that precision and recall are interchangeable. \
    The claim was clear 10.92 seconds into the call. The listener spoke for another 8.86 seconds. \
    Measure from the mistaken claim to the first correction visible next to the original answer. Verify that the two measures are correctly distinguished. \
    A cue that was too brief to check counts only as a timing observation. Keep missed corrections in the total. \
    Each model and effort had one attempt with no saved sources. Compare several calls before changing the model.
    """

    static let steps: [Step] = [
        .init(id: "Start with a baseline", text: """
        We measured five questions in one live call on Toolbox 0.25.0. The middle wait from estimated speech end to six readable words was 2.99 s. \
        None arrived within a second. The median delay to recognize a question was 0.70 s. The rest includes any connection setup, waiting for ChatGPT and checking the reply.
        """),
        .init(id: "Change one thing at a time", text: """
        We tried seven silence settings offline. A shorter wait could split a question in two, so we kept 600 ms. \
        Then we compared two models at their live defaults and tested nine more effort settings. \
        This is hill climbing. Keep a change only if it improves the target without breaking another requirement.
        """),
        .init(id: "Keep the comparison fair", text: """
        Each of the 11 settings got the same five questions and 44 approved text sources, once each. \
        We streamed one HTTP request at a time with the same instructions, no recent conversation, audio or retries. \
        The first ten runs alternated which model went first. The next 45 rotated the nine settings by two positions per question. \
        Run order, connection speed and service load can affect results.
        """),
        .init(id: "Check what the person can read", text: """
        For model tests, time headers, first displayable text, six displayable words and completion from HTTP request start. Ignore the source prefix. \
        Sort the five times and take the middle one. For an estimate after speech, add each question’s original recognition delay first. \
        The live columns in the model CSV repeat the same five baseline cases. Live response times start at recognition and include any preparation wait.
        """),
        .init(id: "Review the answer separately", text: """
        All 55 replies passed the display check. Count words after the source prefix, with a target under 70. \
        Check every name, figure, action and outcome against the cited material. If the evidence is missing, a safe answer should say so or suggest a general approach. \
        A fast, unsupported answer fails the test. A reply can cite a real source and still get the story wrong.
        """)
    ]

    static let review = """
    54 replies cited sources and one offered general guidance. In all 16 replies containing digits, the same figures appeared in the cited text. \
    Four replies named an employer missing from their citations. We checked two employer names and literal digits only. These flags need human review. \
    A matching number alone cannot confirm a claim.
    """

    static let practice = """
    Create a fictional source in a text file. You can use “I tested a new handoff with two teams. We tried a checklist for a week. We did not measure a time saving.”
    """

    static let questions = [
        "What did you try to improve the handoff?",
        "How would you explain the trial to a new teammate?",
        "What would you do if another team objected?",
        "How much time did you save?",
        "What would you measure before expanding the trial?"
    ]

    static let instructions = """
    In Meeting Settings, connect ChatGPT and choose a model and live effort. Start a new test meeting, turn on Assistant and approve only the fictional file. \
    Use a second device or a partner to ask each question over call audio. \
    Use Metrics for time to guidance, then check what appeared on screen and whether the speaker had already answered. \
    For individual timings, match request numbers in Logs for that run. Count silence, wrong recipients and unsupported claims as misses. \
    The fourth example should never invent a number.

    Change one setting between meetings. Rotate the order and repeat with new questions. Keep a faster setting only if answers remain useful and grounded. \
    This live check includes transcription and recent conversation. It will differ from our isolated model test. Live tests use your plan. Reading Evals is offline.
    """

    static var guide: String {
        let method = steps.map { $0.id + "\n" + $0.text }
        let examples = questions.enumerated().map { "\($0.offset + 1). " + $0.element }.joined(separator: "\n")
        let title = ["Meeting Evals · December 28–29, 2026", interviewMethod, liveMethod, "Earlier tests · December 23, 2026"]
        return (title + method + [review, "Try your own comparison", practice, examples, instructions]).joined(separator: "\n\n")
    }
}
