# Continuous Meeting guidance on Apple silicon

December 28, 2026 · Toolbox 0.27.0 · [Feature #150](https://github.com/stozo04/Mac-Toolbox/issues/150) · [NVIDIA cutoff #151](https://github.com/stozo04/Mac-Toolbox/issues/151)

## What changed

| Stage | 0.26.0 at `0f50d95` | 0.27.0 |
| --- | --- | --- |
| Speech | The model recorded a forced NVIDIA final, then skipped automatic guidance. A later acknowledgment could leave the question unanswered. | Save the same timestamped rows. Separately assemble a turn per track, compatible speaker and approval. Resolve on quiet, a confirmed handoff or the remaining quiet interval when frames stop. A continuation cancels that fallback. |
| Decisions | Local question routing selected which final turns reached live guidance. | Prepare context as speech arrives. Share stable phrases from either speaker and full-context previews with permission. Let the selected model answer, correct, refocus, recall, ask or stay silent in one response. Hold caller output until the wording and speaker settle. |
| Evidence | Eight recent turns within two minutes, up to 800 characters each. | Combine the frozen reviewed brief with a bounded index of actual speech from both sides. Include recent turns, relevant earlier turns with neighboring corrections and up to eight important turns selected silently by the model. Retain source row IDs. A corrected echo revokes its attribution. |
| Delivery | A pinned answer and a prepared connection. | Reuse a matching preview. Coalesce updates per track, give a new question priority, cap active streams at two and reject obsolete results. Use the prepared parent once. Later requests carry approved context independently so generated output cannot become history. Never replay partial text or quota failures. |
| Presentation | One pinned answer. | Keep the pin. A short cue can be dismissed independently. Silence shows no new card or spinner. Neither kind of guidance enters speech or notes. |

The [Meeting guide](../../features/Meeting/README.md) covers consent, supported engines and the offline hardware replay. No ChatGPT memory import, account migration, audio upload, playback or automatic participation was added.

## Method

- Mac with Apple M5 Max, arm64, macOS 27.3.1. Matched live comparisons used GPT-6.3 Astra at Light. The [earlier evaluation](2026-12-23-meeting-evaluation.md) used different inputs and included estimates. The tables here use new observations.
- The locally signed evaluation copy used separate temporary storage. It injected two synthetic 16 kHz tracks at capture ingress in real time, 320 samples per track every 20 ms. No real devices, participants, personal documents or meeting archives supplied the audio or context. Each live test used the sharing review and a real model connection. The five-question interview used one invented fact. The work and extended tests each used one fictional prior meeting. Other runs shared no saved sources.
- Count from the end of the last voiced fixture frame to the first native draw containing the final first six words, or the whole cue if shorter. An observer behind the visible SwiftUI text compared prefixes in memory. The original baseline counted the first draw past six words to avoid counting an incomplete sixth word. The baseline completion is the last observed text change. New completion requires the validated final draw. These measurements include recognition, inference and rendering. They exclude physical device capture and display scanout.
- For the microphone correction, align to the first mistaken equivalence in the synthetic speech using local word offsets. For refocus, label the return to the same point. Measure transcription separately from each engine endpoint to the earliest matching full wording. Final transcript confirmation can take longer because it also waits for quiet.
- Report the median and nearest-rank p95 of observed latencies. Include misses in success fractions. The five microphone replies start 1,240 ms after their corresponding questions. Count coaching requests over the audio duration, including provisional work and silent decisions, excluding connection preparation. A changed qualifier, speaker or approved context is a new revision. A repeat of the same wording, speaker and context on the same row is redundant.
- Only numeric, timing and status diagnostics were retained for evaluation. Visible guidance was inspected on the Mac. No model text, prompt, real meeting material, credentials or recordings are included here.

## Reproducing #151

1. [The failing test](https://github.com/stozo04/Mac-Toolbox/commit/526ec6b) preceded the implementation. On the original code, `swift test --filter MeetingLiveAssistantTests.testForcedCutKeepsComplete69WordQuestionBeforeYeah` saved both transcript rows but sent zero coaching requests. The pin and answer were absent. Five assertions failed.
2. [The initial fix](https://github.com/stozo04/Mac-Toolbox/commit/269bb8b) separated recognition cuts from guidance. Real NVIDIA previews later revealed a redundant request when sentence breaks changed from periods to commas. [The follow-up](https://github.com/stozo04/Mac-Toolbox/commit/61acdae) covers this case while preserving signed values, decimal points and technical identifiers.
3. For a repeatable offline check, build the debug bundle, set `MEETING_NVIDIA_MODELS` as described in the guide and run `swift test --filter MeetingNVIDIAReplayTests`. The test synthesizes the 69-word question and acknowledgment, uses the pinned models and actual bridge, and supplies a deterministic reply. It checks the forced flag, original words, speaker IDs, offsets, complete request count, visible pin and one opening. This accelerated test is excluded from live latency results.

## What the replays uncovered

- A later rough decoder update could send a shorter prefix and then repeat the full question. A replay with a stable ending and a transient last-word change sent three requests before the fix. It now sends one. An actual change to the final qualifier still gets a new decision.
- A delayed first answer could replace a second answer when their speech endpoints touched. A delayed microphone callback could evict a more recent statement while both streams were busy. An echo could retain a request after its attribution changed. A microphone correction that began during a question could be absent from the answer. Each failed in a separate regression before [the ordering fix](https://github.com/stozo04/Mac-Toolbox/commit/74bdaa4).
- Early coaching runs repeated a dismissed correction or a release question after closing thanks. The prompt now distinguishes the current utterance from background and sends the kind of help already shown against the corresponding source ID. It never sends the suggestion as speech. A cue stays attached to the prefix that justified it. Changing that evidence retracts the cue.
- The Apple replay initially saved 19 rows, nine still provisional, and marked the meeting interrupted. Apple included leading silence in each draft and could trim several seconds from the start on confirmation. [Range matching](https://github.com/stozo04/Mac-Toolbox/commit/901aceb) preserved row IDs and used the confirmed timestamps for ordering, while retaining the earliest observed start for consent. The new recording saved ten ordered final rows with complete status.
- One Apple question took 5,701 ms to finalize relative to its last recognized word. Forcing finalization on a quiet threshold changed word counts, so that experiment was discarded. [Apple’s on-device detector](https://github.com/stozo04/Mac-Toolbox/commit/c19d049) brought the same question to the app 874 ms after the last voiced frame. Both tracks matched all ten normalized utterances in a separate local check. The live answer appeared at 2,860 ms. Apple recognition still missed the 250 ms target.
- An earlier panel run occasionally missed a named request and rewrote a wrap-up twice. [Recipient and cue handling](https://github.com/stozo04/Mac-Toolbox/commit/5e86436) conveys explicit listener address or uncertainty without attaching guest names. A wrap-up stays stable while its evidence holds. The listener spoke for 30.82 seconds and crossed one cut. Two subsequent runs showed one useful reminder each during that speech. A specific correction can still change with new evidence.
- In mixed audio the first version sent two approved tentative checks before detecting overlap. It displayed neither. The packaged hardware test then failed to find a single attributed ordinary draft before the quiet preview. [Earlier speaker labels](https://github.com/stozo04/Mac-Toolbox/commit/2eb155a) use the existing local diarizer for each changed hypothesis. In a separate accelerated test, all 17 mixed drafts were marked as overlapping, with no false overlap on 43 interview drafts.
- [An independent review](https://github.com/stozo04/Mac-Toolbox/commit/cd75d29) reproduced four more issues. A guest named at the end of an evolving question could be dropped from a stable prefix. Two people sharing a first name could be confused. Two successive changes of an Apple draft range could create an unfinished duplicate. A resolved wrap-up could prevent a different missed point from appearing. The new tests exercise all four, a zero-length Apple retraction, and an attempted replacement without an existing cue.

## Measured results

### Cutoff and continuation

All times below are milliseconds from the last voiced audio frame. A check can be silent. Counts include stable prefixes, so the complete request and visible intervention counts matter separately. The control uses a slightly faster rendering of the same 69 words. The forced question has 380 ms of trailing quiet at the decoder limit. All short comparisons ran with Astra Light on the same computer. The repeat reserved the prepared connection for full previews. One sample per condition cannot establish that a cut is faster.

| Synthetic NVIDIA call | Cuts | Checks | Complete requests | Useful answers | Opening | Complete | Checks/min |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 0.26.0 ordinary quiet | 0 | 1 | 1 | 1 | 2,726 | 4,705 | 1.72 |
| 0.26.0 forced, then acknowledgment | 1 | 0 | 0 | 0 | Miss | Miss | 0 |
| 0.27.0 ordinary quiet | 0 | 8 | 1 | 1 | 2,642 | 3,155 | 13.77 |
| 0.27.0 forced, then acknowledgment | 1 | 9 | 1 | 1 | 2,307 | 2,629 | 15.13 |
| 0.27.0 forced, no later final | 1 | 8 | 1 | 1 | 1,734 | 2,124 | 13.36 |
| 0.27.0 repeat, ordinary quiet | 0 | 8 | 1 | 1 | 2,629 | 2,937 | 13.77 |
| 0.27.0 repeat, forced, then acknowledgment | 1 | 8 | 1 | 1 | 1,913 | 2,832 | 13.45 |
| 0.27.0 repeat, forced, no later final | 1 | 8 | 1 | 1 | 2,377 | 3,087 | 13.36 |
| 0.27.0 incomplete labels, monthly drift | 1 | 12 | 1 | 1 | 3,335 | 3,611 | 12.41 |
| 0.27.0 two cuts, language-specific qualifier | 2 | 19 | 1 | 1 | 3,109 | 3,609 | 14.25 |

All three repeats retained the original 69 words on speaker 1. The two forced runs logged `forced_cut=1` and `quiet_ms=380`. The ordinary, forced with acknowledgment and forced without acknowledgment requests for the complete question left on the socket at +187, +228 and +191 ms respectively. Earlier checks were provisional. The two acknowledgments remained separate rows with the same speaker and triggered no answer. No input frames were dropped. The visible answers proposed evaluating retrieval independently from generation.

The two-cut replay split into 71, 72 and 17 words, all attributed to speaker 1. The recognizer transcribed one plural as singular. Both cuts had zero trailing quiet. An earlier replay repeated a 76-word prefix after a queued revision was superseded. [The regression fix](https://github.com/stozo04/Mac-Toolbox/commit/5b48b63) tracks progress at dispatch. In the repeat there were 15 socket checks and four HTTP checks, no identical repeats, no premature display and a single answer covering unjudged documents and a language-specific regression. The full 160-word request ran 668 ms after speech ended when the final pass corrected the draft. Both cutoffs and the final row were visible in diagnostics.

### Initial comparison across all eleven live settings

Both comparisons use the five fictional practice questions from **How to test** and one reviewed trial fact. Each setting had one fresh 47.86-second call, with five questions, five microphone replies and one extra check of a partial second question. Real responses were read on the Mac. All waits in this table are in milliseconds from speech end. The microphone began at +1,240 ms. Late means the next question had already begun in the audio. The socket count covers the five decisive requests, including a miss.

| Model | Effort | Delivered | Opening median | p95 | Complete median | p95 | Under 1 s | Before reply | Late | Socket |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Astra | Light | 5/5 | 2223 | 4593 | 2409 | 4593 | 0/5 | 0/5 | 0 | 4/5 |
| Astra | Medium | 5/5 | 2120 | 4581 | 2303 | 4581 | 0/5 | 0/5 | 0 | 4/5 |
| Astra | High | 5/5 | 3702 | 5879 | 3702 | 6073 | 0/5 | 0/5 | 0 | 3/5 |
| Astra | X-High | 5/5 | 4266 | 6406 | 4296 | 6406 | 0/5 | 0/5 | 1 | 3/5 |
| Astra | Max | 5/5 | 6550 | 7208 | 6618 | 7267 | 0/5 | 0/5 | 2 | 2/5 |
| Luna | None | 5/5 | 917 | 3373 | 1034 | 3373 | 4/5 | 4/5 | 0 | 4/5 |
| Luna | Light | 5/5 | 1014 | 1330 | 1222 | 1513 | 2/5 | 4/5 | 0 | 4/5 |
| Luna | Medium | 4/5 | 1978.5 | 4455 | 2084 | 4678 | 0/5 | 0/5 | 0 | 4/5 |
| Luna | High | 5/5 | 1932 | 4030 | 2138 | 4030 | 0/5 | 0/5 | 0 | 4/5 |
| Luna | X-High | 5/5 | 3018 | 4559 | 3018 | 4559 | 0/5 | 0/5 | 0 | 4/5 |
| Luna | Max | 5/5 | 3042 | 6228 | 3199 | 6228 | 0/5 | 0/5 | 1 | 3/5 |

Every setting made 11 checks, or 13.79 per minute. Across all 121 checks there were no identical requests, follow-on cues from routine replies or duplicated pins. Of 55 questions, 54 received a visible answer, six under one second. Eight arrived before the microphone, 46 after, and one never arrived. Four late answers appeared after the next voice onset but before recognition established the next question. All eleven responses to the deliberately unknown outcome avoided inventing a time saving. Luna Medium's second question received a stream but produced no validated answer. It remains a miss. We did not retain the model's response to diagnose the exact rejection.

Across settings the 39 decisive socket requests showed 39 openings (median 2,120, p95 4,559) and 15 of 16 HTTP requests showed an opening (median 4,581, p95 7,208). Complete times were 2,273 / 4,838 and 4,581 / 7,267 respectively. Transport was affected by contention and model choice. These are descriptive observations. The second question used HTTP in every run because a shorter, earlier hypothesis still occupied the socket.

The run order was Astra Max, Light, X-High, Medium, High, then Luna None, Max, Light, X-High, Medium, High. Small differences are inconclusive. The 0.92-second Luna None median came with one 3.37-second wait. Luna Light stayed between 0.95 and 1.33 seconds. Neither Max setting beat any reply. No saved choice was changed.

### Matched five-question runs before reserving the connection

| Run | Answered | Opening median / p95 (ms) | Complete median / p95 (ms) | Under 1 s | Before reply | Checks/min |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 0.26.0 Astra Light | 5/5 | 3,584 / 4,374 | 4,025 / 5,308 | 0/5 | 0/5 | 6.27 |
| Early 0.27.0 Astra Light, all socket | 5/5 | 2,144 / 2,617 | 2,367 / 2,617 | 0/5 | 0/5 | 12.54 |
| Early 0.27.0 Luna None, all socket | 4/5 | 1,066.5 / 1,234 | 1,186 / 1,244 | 1/5 | 4/5 | 12.54 |
| 0.27.0 Astra Light, NVIDIA, effort comparison | 5/5 | 2,223 / 4,593 | 2,409 / 4,593 | 0/5 | 0/5 | 13.79 |
| 0.27.0 Astra Light, NVIDIA, forced HTTP | 5/5 | 2,409 / 3,091 | 2,409 / 3,091 | 0/5 | 0/5 | 13.79 |
| 0.27.0 Astra Light, Apple | 5/5 | 3,120 / 3,670 | 3,120 / 3,670 | 0/5 | 0/5 | 13.79 |

The matched original baseline opened at 2,434 ms on the prepared connection, recovered from an expired parent in 3,584 ms on the next turn and used HTTP for the final three openings (4,374 / 2,838 / 3,608). In the Astra Light effort run the median fell by 1,361 ms (38%) and the slowest opening increased by 219 ms. A separate replay limited to HTTP delivered all five, including the deliberate unknown. An earlier Luna run missed the first direct question. These variations are why the report includes individual attempts, misses and route.

In the effort run with Astra Light, NVIDIA produced matching words at a median 117.5 ms and p95 148 ms over ten utterances. Across the eleven settings the slowest matching update in these calls was 188 ms. Local context lookup for Astra Light was 0.01 / 0.03 ms (116 lookups). Apple measured 700 / 1,051 ms over ten utterances and delivered five answers, four by socket and one by HTTP. Both engines saved ten ordered final transcript rows. No frames were reported dropped. A correct final match can be slower on other material such as the two-cut qualifier.

### Two follow-ups from the effort test

Repeated synthetic calls showed why the second question often had the longest wait. An eight-word draft occupied the socket less than half a second before the full ten words were available. The focused test `testRoughCallerPrefixLeavesThePreparedSocketForTheFullQuestion` failed three assertions. Checking an evolving caller prefix on independent HTTP leaves the prepared connection for fuller wording. This keeps both speakers in consideration, honors the selected effort and does not increase the two-stream limit.

In exploratory trials, question two on Astra Light went from 4,593 to 3,029 ms and Luna None from 3,373 to 1,323 ms. Astra Max still took 7,278 ms. Seven words of the next caller draft were already present. The previous answer first appeared after the listener had answered. `testSlowAnswerCannotFirstAppearDuringTheNextQuestionAfterAReply` failed three assertions including a stale pin. [The handoff change](https://github.com/stozo04/Mac-Toolbox/commit/3932d51) holds a new opening during a possible handoff, rechecks on confirmation and releases it on a retracted draft or acknowledgment. It leaves a previously visible pin intact. Both regression tests and an acknowledgment control passed.

### Updated comparison in Meeting → Evals

The [Live calls tab](../../images/Meeting/Live-calls.png) shows the repeat at [3932d51](https://github.com/stozo04/Mac-Toolbox/commit/3932d51) with the two follow-up changes. This time we alternated Astra and Luna at Max, Light, High, Medium and X-High, then ran Luna None. Same fixtures, disclosure, sources and timing rules. All times are in milliseconds. Open a setting to see the route, words and timings, including the attempts that missed. **Copy CSV** exports all 55 cases with separate delivery and usefulness fields.

For the review we required the trial detail in A, a clear explanation in B, an actionable response to an objection in C, acknowledgment of the missing measurement in D and future metrics in E. A delivered response that did not help is excluded from time summaries but counts against the five-question success fractions. Late is based on actual onset of the next caller utterance, even if recognition had not yet produced a word. Usefulness here scores the text separately from timing.

| Model | Effort | Delivered | Useful | Opening median | p95 | Complete median | p95 | Under 1 s | Before reply | Late | Socket |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Astra | Light | 5/5 | 5/5 | 2267 | 2667 | 2501 | 3035 | 0/5 | 0/5 | 0 | 5/5 |
| Astra | Medium | 5/5 | 5/5 | 2150 | 3902 | 2510 | 3902 | 0/5 | 0/5 | 0 | 5/5 |
| Astra | High | 5/5 | 5/5 | 3231 | 4491 | 3408 | 4491 | 0/5 | 0/5 | 0 | 5/5 |
| Astra | X-High | 4/5 | 4/5 | 4535.5 | 5590 | 4614 | 5694 | 0/5 | 0/5 | 0 | 4/5 |
| Astra | Max | 5/5 | 5/5 | 3655 | 5830 | 3705 | 6109 | 0/5 | 0/5 | 1 | 4/5 |
| Luna | None | 5/5 | 5/5 | 930 | 1793 | 1113 | 1911 | 3/5 | 4/5 | 0 | 5/5 |
| Luna | Light | 4/5 | 4/5 | 1093.5 | 1964 | 1210 | 1964 | 2/5 | 2/5 | 0 | 5/5 |
| Luna | Medium | 5/5 | 5/5 | 1973 | 3900 | 1973 | 3900 | 0/5 | 0/5 | 0 | 5/5 |
| Luna | High | 5/5 | 5/5 | 2441 | 2803 | 2441 | 3104 | 0/5 | 0/5 | 0 | 5/5 |
| Luna | X-High | 5/5 | 4/5 | 2917.5 | 3397 | 3135 | 3526 | 0/5 | 0/5 | 0 | 5/5 |
| Luna | Max | 5/5 | 4/5 | 3193.5 | 5422 | 3369 | 5787 | 0/5 | 0/5 | 0 | 4/5 |

Luna X-High described the trial scope without explaining the activity. Luna Max repeated its first, factually supported sentence in response to a different question. Both are incomplete and count as misses. Luna Light displayed no answer to D. Its stream completed but did not yield displayable guidance. Two other useful responses, Luna Light B and Luna None A, used the general approach label despite reflecting the approved trial. These two matched the reviewed evidence, but their source labeling is incomplete.

Astra X-High's first text for B arrived 6,096 ms after speech end, 45 ms after the first draft of C. It never appeared and counts as a miss. Astra Max's B appeared 216 ms into C, 314 ms before the first recognized word. It is counted as a late display. The app was still waiting for the first recognized word in this run. See the speech onset check below.

All eleven calls made 11 checks each, or 13.79 per minute, 98 on socket and 23 on HTTP. Each call saved ten alternating final rows. There were 53 displayed answers and 51 useful answers. Of 55 opportunities, six useful openings beat the microphone, 45 followed it and four were missed or insufficient. Five arrived under one second, zero under 800 ms and seven completed in under 1.5 s. There were zero repeated requests with unchanged wording, speaker and context and no extraneous cues. The 51 useful openings took 2,429 ms median and 5,590 ms p95. Completion took 2,501 / 5,736 ms.

Of 52 decisive socket requests, 48 were useful (opening 2,279.5 / 4,491, complete 2,435 / 4,491). All three decisive HTTP requests were useful (opening 5,422 / 5,830, complete 5,787 / 6,109). Only Luna Light and Luna None put useful text on screen before the microphone. Comparing the same Astra Light setting to the original 0.26.0 call, the median fell from 3,584 to 2,267 ms (37%) and the slowest opening fell from 4,374 to 2,667 ms (39%). The complete answer median fell from 4,025 to 2,501 ms. Changes between runs cannot be attributed solely to connection handling.

NVIDIA matching updates across 110 turns were 122 ms median, 160 ms p95 and 192 ms worst. Context lookups were 0.01 / 0.02 / 0.05 ms (1,269 samples).

### Checking the first word of a handoff

The structured comparison above includes the late Max display. We kept that observation. A new regression delivered the old answer after speech resumed and before the recognizer returned a word. It reproduced the problem. The hardware fixture also showed that the bridge was only reporting an onset immediately after a cutoff. [The fix](https://github.com/stozo04/Mac-Toolbox/commit/ba9658f) uses the existing NVIDIA voice detector whenever a phrase starts. After a substantive microphone reply, a late opening waits while the caller's intent is uncertain. The tests cover a short handoff to another guest, a new question, an acknowledgment and noise with no decoded words. A separate failure test showed that losing a provisional HTTP request could close the prepared socket. A transient network failure before any text now discards only that provisional request. Account, partial response and usage failures still stop sharing.

In a separate Astra Max replay after these fixes, four useful openings arrived at 4,233, 6,030, 2,805 and 4,019 ms (median 4,126, p95 6,030). The second question was superseded without any visible text. All four openings came after the listener began speaking, none during the next question. The run made 10 checks, five over the socket, five over HTTP, with no repeats, cues or dropped frames. This was a targeted follow-up, outside the matched study. The offline regression controls the arrival time precisely. The live service did not repeat the exact 216 ms race.

### Conversational checks

These were separate Astra Light replays spanning multiple iterations. Intervals below are from annotated speech events to visible guidance. A cue is displayed as one complete unit. We inspected what the person could read during playback.

| Scenario | Expected / observed | Timing and observations | Checks/min |
| --- | --- | --- | ---: |
| Indirect request followed by a tradeoff | 2 / 2 | 3,348 and 2,590 ms. An indirect request for evidence got an evaluation approach. The follow-up reflected the listener's actual choice of labeled queries, even though the first suggestion proposed something else. | 9.42 |
| Work meeting with a prior decision | 2 / 2 | 3,685 and 2,239 ms. The cited project note explained why the team chose relational reporting. Once the speaker resolved that question the cue cleared. The release statement led to a question about unresolved rollback ownership. No repeat on thanks. | 11.58 |
| Interview with a mid-answer error | 2 / 2 | 1,790 ms for the answer and 2,763 ms for the correction. The cue appeared at 13.68 s during an 8.76–19.78 s reply. Dismissing the correction left the pin in place and subsequent speech did not restore it. | 9.24 |
| Microphone speaks first | 2 / 2 | 2,939 ms for a correction during a 12.46-second turn, then 1,584 ms for a follow-up based on the spoken measures. | 8.40 |
| Overlap, redirection and subsequent direct question | 1 / 1 | The mixed speech stayed in the transcript. Neither the mixed speech nor the redirect produced guidance. One answer arrived 1,833 ms after the next direct question. | 4.09 |
| Panel with correct name recognition | 4 / 4 | 1,855, 4,288, 1,932 and 2,562 ms. The guest's question stayed silent. One refocus cue appeared at 43.57 s during a 30.82-second microphone turn spanning a cut. A later answer used the role actually named by the listener. | 12.86 |
| Panel with a misheard name | 4 / 5 | Four expected openings at 2,419, 2,796, 3,707 and 2,316 ms. One false answer appeared 2,051 ms after a guest's question. Both local engines heard the synthetic name Kai as a greeting. This remains a limitation when a recipient cannot be distinguished from speech alone. | 12.86 |
| 41-minute project review | 2 / 2 | 3,590 and 3,338 ms on HTTP. At minute 40 the answer used the region and owner from minute five over a conflicting approved older meeting. After a correction, both the region and the owner changed on the next answer. | 0.80 |

The 41-minute run had 25 turns, 33 checks, an idle connection fallback and zero dropped frames. The queue peaked at 1,392 ms under load. Recognition lag was 170 ms median and 703 ms p95. A separate optimized local lookup test inserted 1,150 synthetic turns, kept bounded history and recovered the expected item in all 500 fresh queries (median 0.349 ms, p95 0.370 ms, maximum 0.400 ms). No live network time is included in that lookup test.

The two labeled factual corrections opened at 2,763 and 2,939 ms, median 2,851 ms and p95 2,939 ms. Neither met the one-second goal. The two refocus cues took 4,288 and 2,796 ms. The panel with a clear addressee showed four expected interventions, median 2,247 ms, p95 4,288 ms and zero under a second. Synthetic names, clearly separated tracks and sparse long-call speech limit generalization to real meetings.

### Corrections across all eleven settings

After the interview study, a replay showed a correction being rewritten while the listener was reading. Another corrected an accurate definition. [The revised contract](https://github.com/stozo04/Mac-Toolbox/commit/2c89102) requires the response to identify the mistaken words in the current utterance. It rejects a verbatim restatement. A new correction must target words beyond the existing cue. A silent decision keeps a valid cue visible. Explicit resolution, a changed premise, dismissal or a new turn can clear it. A microphone statement confirmed as a question gets a fresh decision. These checks require no extra model call.

The [Corrections tab](../../images/Meeting/Corrections.png) reports a separate 32.46-second replay per setting on that revision, with no saved sources. The synthetic caller asks about evaluating retrieval. The listener starts speaking at 8.76 s and claims precision and recall are interchangeable at 10.92 s. We timed the answer from the end of the question and the cue from that claim. Speech ends at 19.78 s. The final column counts checks on both tracks. All times in the table are milliseconds.

| Model | Effort | Answer | Cue wait | Speech left | Cue review | Checks |
| --- | --- | ---: | ---: | ---: | --- | ---: |
| Astra | Light | 1750 | 2666 | 6194 | Verified | 6 |
| Astra | Medium | 2974 | 2931 | 5929 | Verified | 7 |
| Astra | High | 4890 | 6863 | 1997 | Verified | 5 |
| Astra | X-High | 2856 | 6254 | 2606 | Verified | 5 |
| Astra | Max | 6126 | 7561 | 1299 | Verified | 5 |
| Luna | None | 1019 | — | — | Missed | 8 |
| Luna | Light | 1077 | 8828 | 32 | Timing only | 8 |
| Luna | Medium | 2020 | 3257 | 5603 | Verified | 6 |
| Luna | High | 1904 | 3569 | 5291 | Verified | 6 |
| Luna | X-High | 3610 | 4321 | 4539 | Verified | 5 |
| Luna | Max | 3405 | 3854 | 5006 | Verified | 5 |

Nine settings showed a verified distinction beside the original answer before speech ended. The median of those nine was 3,854 ms, p95 7,561 ms. None met the one-second goal. A tenth cue, on Luna Light, appeared with 32 ms left. Its wording was not manually verified. Counting all ten draws gives 4,087.5 ms median and 8,828 ms p95. Luna None answered the opening question but missed the mistake. All eleven settings are included in the table and the separate CSV.

The first dispatch after the mistake took 623 ms median, 628 ms maximum. All eleven answers and ten cues used the socket. There were 66 checks (58 socket, eight HTTP, 11.09 checks/minute), 33 final rows, no dropped frames, no identical requests, no second cue and no intervention after closing thanks. A follow-up on Luna None missed a different false claim about stack ordering. It stayed silent on an accurate definition, uncertainty and a self-correction. An earlier trial on the same exercise gave one correct cue. These single-run results do not establish a reliable ranking.

A separate experiment shortened the instructions for microphone speech only. Luna None then corrected the first error in 1,933 ms, although the earlier caller question received a cue instead of the expected pinned answer. A second control gave the right stack correction but displayed a second, unwanted cue while the listener was correcting themselves. We discarded the experiment. The table retains the missed correction.

### Additional review and verification

- [Two review findings](https://github.com/stozo04/Mac-Toolbox/commit/4365d66) concerned a late caller final proving an earlier microphone turn was an echo. Removing it now recomputes the handoff from the other replies. A pin hidden solely by the echo returns. A deliberate dismissal or a later genuine handoff remains in effect. The tests reproduced both cases before the change.
- A final #151 check on the same coaching revision as the corrections table logged `forced_cut=1`, `quiet_ms=380`, all 69 normalized words, and a separate one-word acknowledgment on speaker 1. Seven provisional checks and one complete request led to one correct answer. It was sent at +205 ms, opened at +2,687 ms and completed at +3,099 ms. The estimated frame end, network result and native draw were tracked separately. No frames were dropped.
- [A further review](https://github.com/stozo04/Mac-Toolbox/commit/220f65b) reproduced three failing assertions after a second mistake needed the same correction text. A correction now requires a new claim on a distinct turn to reuse that text. Repeating an ungrounded prompt after a closing acknowledgment stays suppressed. Tests check that dismissing the old cue cannot hide the new one.
- In a separate Astra Light replay the first precision versus recall correction appeared 2,858 ms after the claim, while speech continued. The other speaker’s thanks cleared it and the original answer stayed pinned. When the same claim was repeated, all four completed checks chose silence. This verifies that the repeated speech reached ChatGPT. Only the controlled regression demonstrated a second identical cue.
- [Overlapping speech on separate tracks](https://github.com/stozo04/Mac-Toolbox/commit/0a499fa) exposed another race. A late correction from the earlier speech could replace a newer cue or appear after dismissal. Three new cases failed eight assertions. Cues now follow the most recent spoken words, with start time and row order breaking ties. This lets a long answer continue past an interruption. All 76 focused tests passed.
- In an Astra Light replay the caller started an incorrect statement at 9 s and the listener made a different mistake at 10 s. The caller's response finished without displaying. Only the stack correction appeared, with 2,615 ms of microphone speech remaining. The original answer stayed pinned. The listener's self-correction cleared the cue and closing thanks produced no further intervention. NVIDIA misheard the caller's word “queue” as an acronym. This replay confirms the visible behavior. The controlled tests forced the reverse response order and identical wording. The log contained four latency warnings and no errors.
- [A correction in flight during an interruption](https://github.com/stozo04/Mac-Toolbox/commit/96682dc) failed four assertions. The draft kept growing, but the app compared the other speaker's timing to the earlier checkpoint. The current draft now determines which turn is still active. Only the reviewed prefix can support a correction. The control retracts a revised claim before the response arrives.
- A new real Astra Light call inserted a 1.34 s interjection into the correction fixture. The eight-word microphone checkpoint ended at 11.520 s, the caller finished at 12.340 s and the microphone continued through 14.560 s when the correction arrived. One native correction drew at 14.669 s alongside the pinned answer, 3,749 ms after the error with 5,111 ms of speech left. Instrumentation verified both technical terms and the original eight-word evidence. Wording was not manually graded. The interjection and closing thanks produced no additional cue. This run is separate from the eleven-setting study.

### Interpreting the latency targets

- **Recognition under 250 ms** was achieved for matching NVIDIA updates on the short interview. The Apple median, some long speech and drafts that needed final revision missed. The 600 ms silence setting for saving a final remains in effect.
- **Local lookup under 100 ms** was met in both the replay and the bounded-history stress test. The reviewed source brief is prepared separately.
- **An opening under 800 ms, completion under 1.5 s and proactive corrections under one second** remain engineering goals. The measured results depend strongly on the selected model, effort and service time. The app keeps the user's choices and does not silently use a faster model.

### Reproduction and checks

- Before creating the branch, `scripts/mac-check.sh` at `0f50d95` completed 1,475 tests with four skips and zero failures. [The regression test](https://github.com/stozo04/Mac-Toolbox/commit/526ec6b) then reproduced the loss. The tests use synthetic data and controlled streams, including interrupted output, an expired parent, usage limits, a busy socket, canceled HTTP, late speaker changes, consent revisions and dismissal.
- `scripts/make-app.sh --debug` built the local signing configuration. The separate Preview ran on the Meeting page with its own temporary meeting root and SQLite log. The practice-audio path transcribed the cut question and acknowledgment with no model calls. Showing hidden replies exposed both rows with the same speaker. History retained both rows and Metrics showed the run. The review could be opened and canceled. The database had 36 informational events and no warnings or errors. AppKit emitted a window-movement warning on quit.
- Live replay diagnostics included latency budget warnings for slow network responses, endpoints and occasional queue delays. These warnings are retained. They are different from a functional failure or a passing latency measurement.
- One temporary replay harness crashed at startup. It assumed a synthetic prior note had finished saving. Waiting for the save and checking the record before use resolved that test setup failure. The temporary launcher and cloud evaluation hooks are outside the repository.
- With the debug bundle in place, `MEETING_NVIDIA_MODELS="$HOME/Library/Application Support/Toolbox/Meeting/Speech" swift test --filter Meeting` ran 320 tests with zero skips and zero failures. In `features/Meeting/pilot`, `npm test` passed all 22 offline tests. SwiftLint reported no Meeting findings. The PR records the full `scripts/mac-check.sh --report` result for its head commit.
- In the signed Preview, all five Evals tabs opened. Corrections exposed eleven distinct accessibility elements. We checked both themes, a 900 × 600 inactive layout and a larger active one. Both Max rows expanded, and timing explanations and accessibility values matched the study. A final check of the P95 popover and both speed headings logged four informational events, no warnings or errors and no console output. The 55-case and 11-case exports are tested without touching the system clipboard.
- On the initial PR head, one of 1,561 tests failed in the teardown of `VaultClosedFromOutsideTests.testAnImportCutOffByAnOutsideDetachKeepsTheRestAndLocks`. The import and lock assertions passed. The temporary image was gone at inspection. Three isolated CI-mode repeats passed without code changes. On the next head all Meeting tests passed, including the NVIDIA replay. One of 1,573 tests failed in the same teardown, this time after `testOnlyTheVaultsOwnVolumeCountsWhenAVolumeUnmounts`. That image was also gone with no device attached. Three isolated CI-mode repeats of all nine external-detach cases passed (27/27). The next two full Mac runs passed with 1,575 tests at `b5e4012` and 1,578 tests at `f5909e5`, each with four skips and zero failures. No Vault code was changed.
- The [review](../../images/Meeting/Coaching-review.png), [regular](../../images/Meeting/Coaching.png) and [compact](../../images/Meeting/Compact-coaching.png) layouts use fictional UI fixtures. The sample time in the compact screenshot is a test value. The live measurements above come from separate real-time calls.

## Acceptance review

| Issue | Check | Evidence and limits |
| --- | --- | --- |
| #151 | Reproduce before fixing | Five failing assertions on the 69-word regression. The old live build also gave no answer at the cut. |
| #151 | Ordinary silence, just before the limit, exactly at the limit with or without more speech | All four pass in `MeetingLiveAssistantTests`. Real NVIDIA confirms ordinary, cut with acknowledgment and cut without more speech. |
| #151 | One or more cuts, last qualifier, silent statements and long microphone turns | `MeetingContinuousTests`, `MeetingGuidanceTests` and the real continuation and panel calls. A correction can coexist with the original answer. |
| #151 | Speaker changes, echo, overlap, revised starts and ordering | Separate tracks and original rows are checked in the regression suite. The real mixed and Apple replays are reported above. Speaker recognition remains fallible. |
| #151 | Withdrawal of approval, pause, stop, account and source changes | Tests interrupt pending speech and responses, verify the sent requests and check that prior work cannot publish. |
| #150 | Cutoff dependency | The hardware test covers bridge through pin. The real service runs above cover the visible answer. |
| #150 | Direct and implied requests, statements, corrections, refocusing and silence | Observed in synthetic calls. Four misses or insufficient answers in the matched 55-case comparison. Latency targets remain open. |
| #150 | Actual replies, ignored suggestions, other speakers and redirects | The follow-up used the listener's words. Tests check the transmitted context and stored rows. One misheard addressee caused a false answer in a panel run. |
| #150 | Session recall, newer corrections, approved history and isolation | 41-minute replay and reviewed prior meeting. Tests cover work and interview groups, disabled sources and unrelated materials. |
| #150 | Revised speech, dismissal, connection and consent boundaries | Controlled transports test denial, reapproval, expiry, partial streams, interruption and quota errors. An idle connection recovered in the extended replay. No private session was used for fault injection. |
| #150 | Tests, Mac UI and evaluation | See the checks above and the PR for the full build. Synthetic speech enters at the capture boundary. Physical microphone, system audio permissions, acoustics and unscripted conversations are unverified. |

The safeguards check source IDs, numbers, speaker attribution and exact personal sentences. They cannot establish every semantic claim a model might make. The study includes source-label and answer-quality failures. Persistent synchronization with personal ChatGPT memory remains deferred.
