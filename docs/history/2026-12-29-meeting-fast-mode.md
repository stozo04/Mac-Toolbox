# Meeting Assistant on a shared microphone and with Fast mode

Open **Meeting → Evals → Fast mode** or **Settings → ChatGPT → View Fast mode Evals**. The [paired results](../../images/Meeting/Fast-mode.png) are local. Reading or exporting them never calls a model. The [earlier interview study](2026-12-28-meeting-interview.md) covers the baseline, architecture, latency experiments, long meeting, group scenarios and the [issue checklist](2026-12-28-meeting-interview.md#acceptance-checks).

**117 of 149 comparable answers arrived sooner with Fast mode on.** Fast processing was confirmed on 0 of 2,526 completed checks with On. ChatGPT reported Standard on 2,526 with On and 2,327 with Off. These timings cannot establish a Fast mode benefit. Useful answers changed from 162 to 161 out of 220. The number of useful openings under 800 ms changed from 3 to 8.

## How to read a pair

Both versions heard the [same interview](2026-12-28-meeting-interview.md#the-paired-conversation) through the Mac app. Two synthetic interviewers asked 20 questions in ten minutes. The candidate began each answer 660–1,420 ms after the question. The system and microphone tracks entered the capture pipeline in real time. A local NVIDIA recognizer produced the transcript. The signed test app used a real ChatGPT plan. The assistant received seven approved fictional résumé facts and the conversation as it unfolded. The test kept questions, expected answers, timing marks and grades out of advance context.

For each model and effort we ran the two modes back to back. We alternated which went first. The same frozen build, prompts, voices, authorization flow and instruments ran in both modes. The controls in this report are **After** under **Evals → Interview**. **Before** used Toolbox 0.27.0. **Trial** ran before the change to short talking points. The two earlier versions are separate measurements. Results from different builds do not count as repeated trials of one build.

- **Useful** requires the full answer to address each required point with no unsupported claims. Two reviewers graded shuffled outputs without the setting or timing. We kept the stricter assessment where they differed. A miss, withdrawn fragment, unsupported statement or partial answer counts against both speed targets. An irrelevant cue counts as unwanted even if the main answer passed.
- **Opening** runs from the last voiced frame in the question to the first six stable words drawn, or the whole answer if shorter. No credit for a spinner, a source label, an initial token or a draft that later changed. We matched visible text to the final answer and checked each display against the run and request. The normal app measures readiness before drawing. It keeps no log of generated answers.
- **Under 800 ms** means strictly less than 800 ms, including recognition, transport, model, validation and display. The goal requires 19/20 over a full interview. **Before reply** uses the actual gap for each question and also requires a useful answer. Neither measure says there was enough time to read the answer aloud.
- **Faster opening** compares the same setting and question only if both answers were useful. The comparison shows the difference between display times. The detail identifies the stage with the largest saving. Time lost elsewhere can offset part of that saving. If either answer failed, the detail shows what was missing instead.
- **On** requested Fast. A completed response has to report Fast to confirm it. Silent decisions count in the request totals. Warm-up, cancelled work and incomplete transfers cannot confirm any tier. A missing tier in a completed response counts as unreported. A blank tier in the export means no completed response was linked to the question.

### What a faster answer means

On Astra Light the question about reviewer disagreement needed two independent labels, third-person adjudication and written guidelines. The replies were identical and covered all three. The wait before sending changed from 126 to 131 ms. The wait for first text fell from 3,416 to 1,296 ms. Display then took 76 ms instead of 50. The opening arrived 2,089 ms sooner, at 1,503 ms instead of 3,592. It still missed the candidate at 1,280 ms and the 800 ms goal.

Both requests used a WebSocket. Both completions reported Standard, 1,900 input tokens and zero reasoning tokens. The slower response reported 1,664 cached tokens and the quicker one reported none. The measurements identify the step where time was saved. They do not identify why that step was faster.

On the same setting the answer about fixing a broken chunk by increasing batch size appeared sooner with On, but did not explain why batching could not restore the lost context. Only the Off answer passed. The quicker response gets no credit in the paired timing comparison.

## Interview results

All times are in milliseconds. Read arrows from **Off → On**. Median and nearest-rank P95 use each run’s useful openings. The median paired change is On minus Off for matching useful answers. Negative means earlier. Gained and lost count questions on which just one answer passed. We include every intended question in the first three counts.

| Model and effort | Useful | <800 ms | Before reply | Median | P95 | On sooner / both useful | Median paired change | Gained / lost |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Astra Light | 18 → 16 | 0 → 0 | 0 → 0 | 2,521 → 1,635 | 4,022 → 5,067 | 12/16 | -741 | 0 / 2 |
| Astra Medium | 17 → 17 | 0 → 0 | 0 → 0 | 2,693 → 1,808 | 5,696 → 3,913 | 13/16 | -1,196.5 | 1 / 1 |
| Astra High | 16 → 17 | 0 → 0 | 0 → 0 | 2,791 → 2,133 | 4,896 → 5,057 | 13/16 | -422.5 | 1 / 0 |
| Astra X-High | 17 → 17 | 0 → 0 | 0 → 0 | 3,768 → 3,137 | 6,601 → 4,442 | 13/16 | -938.5 | 1 / 1 |
| Astra Max | 16 → 16 | 0 → 0 | 0 → 0 | 4,779 → 3,729 | 9,462 → 6,612 | 14/16 | -1,177 | 0 / 0 |
| Luna None | 10 → 13 | 0 → 5 | 4 → 9 | 1,123 → 899 | 2,037 → 3,438 | 9/9 | -240 | 4 / 1 |
| Luna Light | 12 → 13 | 3 → 3 | 5 → 5 | 1,360.5 → 959 | 3,021 → 4,165 | 7/11 | -517 | 2 / 1 |
| Luna Medium | 13 → 10 | 0 → 0 | 0 → 0 | 2,402 → 2,069 | 6,867 → 2,662 | 5/8 | -19 | 2 / 5 |
| Luna High | 15 → 14 | 0 → 0 | 0 → 0 | 2,757 → 1,884.5 | 5,757 → 3,080 | 14/14 | -741 | 0 / 1 |
| Luna X-High | 15 → 15 | 0 → 0 | 0 → 0 | 3,984 → 3,200 | 11,642 → 7,772 | 10/15 | -875 | 0 / 0 |
| Luna Max | 13 → 13 | 0 → 0 | 0 → 0 | 5,194 → 3,989 | 13,778 → 10,279 | 7/12 | -1,823 | 1 / 1 |
| All | 162 → 161 | 3 → 8 | 9 → 14 | 2,824.5 → 2,156 | 6,777 → 5,067 | 117/149 | -659 | 12 / 13 |

### Time by stage

| Stage in ms, median / P95 | Off | On |
| --- | ---: | ---: |
| Question end to send | 128 / 200 | 129 / 193 |
| Send to first text | 2,532 / 6,537 | 1,927 / 4,825 |
| First text to useful opening | 169 / 379 | 135 / 280 |
| Question end to useful opening | 2,824.5 / 6,777 | 2,156 / 5,067 |
| Question end to full answer | 3,041.5 / 6,839 | 2,218 / 5,243 |

The first text can be a format label. The final wait also includes streaming, checking that a provisional question still matches and waiting for a stable drawing. Each median uses its own observations. Adding medians can give a different result from the median of the complete requests. A negative send time reflects starting a request while the question was still being spoken.

| At the 800 ms deadline | Off | On |
| --- | ---: | ---: |
| Checked questions | 220 | 220 |
| Useful answers | 162 | 161 |
| Useful under 800 ms | 3 | 8 |
| Waiting to send at 800 ms | 0 | 0 |
| Waiting for text at 800 ms | 155 | 148 |
| Waiting for a stable opening at 800 ms | 4 | 5 |
| Missed or failed review | 58 | 59 |

Waiting for first text accounted for 90.3 → 89.2 percent of total opening time across the useful replies. This includes transport and service time. The client cannot separate network, queue and generation delays. The largest saving in 104 of the 117 faster On answers came while waiting for first text. An earlier send explained the largest gain in 2, and the time from first text to display in 11. Off arrived sooner on 32 comparable answers, with 0 ties.

**What would need to change.** With the actual first-text waits and a hypothetical zero wait to send and display at the end of the question, 9 → 16 of 220 answers would be useful and under 800 ms. At the measured send and display times, the median remaining allowance for first text was 498 → 551 ms. Even capping the wait for first text at 400 ms would give 122 → 144 hits, holding all other observations fixed. These estimates use the measured calls. A pooled 95% would require 209 useful on-time answers, and each setting separately needs 19 of 20.

### When a whole talking point was visible

We ran the app’s bullet formatter over the recorded synthetic display updates. We measured the earliest draw from which the complete first bullet stayed unchanged, including punctuation. A bullet with fewer than six words can be complete before the benchmark opening. We still grade the full response and use the original opening for every speed comparison. The 250 ms lead illustrates how little reading time was available.

| Useful replies only | Off | On |
| --- | ---: | ---: |
| First bullet in ms, median / P95 | 2,833.5 / 6,777 | 2,156 / 5,072 |
| First bullet minus opening in ms, median / P95 | 0 / 122 | 0 / 76 |
| First bullet under 800 ms | 2 | 7 |
| First bullet before the reply | 9 | 14 |
| First bullet at least 250 ms before the reply | 3 | 6 |
| Full answer before the reply | 6 | 11 |

### Topic and order

| Topic or order (questions) | Useful | <800 ms | Before reply | Median | P95 | On sooner / both useful | Median paired change | Gained / lost |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Golden set (44) | 21 → 21 | 1 → 0 | 1 → 0 | 2,749 → 1,629 | 6,601 → 4,048 | 15/18 | -466.5 | 3 / 3 |
| Security and privacy (33) | 32 → 33 | 0 → 1 | 3 → 4 | 2,920 → 2,471 | 9,462 → 6,403 | 24/32 | -802.5 | 1 / 0 |
| Batching and chunking (33) | 22 → 24 | 1 → 3 | 1 → 3 | 2,884 → 2,764.5 | 5,194 → 5,067 | 16/20 | -776 | 4 / 2 |
| Other questions (110) | 87 → 83 | 1 → 4 | 4 → 7 | 2,844 → 2,133 | 6,777 → 4,993 | 62/79 | -612 | 4 / 8 |
| Off first (120) | 89 → 84 | 3 → 3 | 5 → 5 | 2,844 → 2,113.5 | 6,796 → 5,440 | 62/80 | -687 | 4 / 9 |
| On first (100) | 73 → 77 | 0 → 5 | 4 → 9 | 2,800 → 2,218 | 6,601 → 5,057 | 55/69 | -659 | 8 / 4 |

Each topic pools all the listed settings. Order alternation helps expose changes in service performance over time. The two order groups contain different settings. One run per mode and setting provides no estimate of day-to-day variability.

### All checks, including silence

| Model and effort | First | Checks | Completed | Fast | Unreported | Correction delay | Unwanted | Repeated |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Astra Light | Off | 226 → 236 | 221 → 234 | 0 → 0 | 0 → 0 | 3,460 → 1,603 | 2 → 0 | 0 → 3 |
| Astra Medium | On | 225 → 248 | 222 → 245 | 0 → 0 | 0 → 0 | 4,160 → 1,178 | 0 → 0 | 1 → 3 |
| Astra High | On | 232 → 248 | 227 → 244 | 0 → 0 | 0 → 0 | 5,584 → 1,953 | 1 → 1 | 2 → 2 |
| Astra X-High | On | 220 → 242 | 207 → 236 | 0 → 0 | 0 → 0 | 6,624 → 3,654 | 1 → 1 | 1 → 3 |
| Astra Max | Off | 205 → 224 | 192 → 216 | 0 → 0 | 0 → 0 | 3,843 → 4,053 | 1 → 1 | 2 → 2 |
| Luna None | On | 256 → 270 | 254 → 268 | 0 → 0 | 0 → 0 | — → — | 7 → 12 | 6 → 6 |
| Luna Light | Off | 267 → 247 | 266 → 246 | 0 → 0 | 0 → 0 | — → — | 8 → 10 | 4 → 3 |
| Luna Medium | Off | 217 → 230 | 215 → 228 | 0 → 0 | 0 → 0 | — → — | 5 → 6 | 3 → 2 |
| Luna High | Off | 213 → 226 | 208 → 220 | 0 → 0 | 0 → 0 | — → — | 3 → 3 | 4 → 1 |
| Luna X-High | Off | 173 → 215 | 165 → 209 | 0 → 0 | 0 → 0 | 7,169 → — | 2 → 2 | 0 → 1 |
| Luna Max | On | 167 → 192 | 150 → 180 | 0 → 0 | 0 → 0 | — → 6,458 | 2 → 3 | 0 → 0 |

A check is a live decision, including a choice to remain silent. Completed counts include only validated replies. A repeated check covers the same words from the same speaker with the same recent context. The correction is timed from the false claim about precision and recall. Credit requires distinguishing both measures before the candidate makes their own correction. A dash means no timely correct intervention. Wrong, unnecessary or withdrawn displays are reported separately.

The two independent model reviews agreed on usefulness for 399 of 415 displayed answers and the exact grade for 399. Missing answers stayed in the denominator. Identical words can occur more than once. These are repeated measurements on the same 20 questions, with no human panel validating the scores.

The instrumented builds counted 4,979 checks across both modes. Of those, 4,853 had a completed response with a tier observation. We matched draws to the original requests and checked the incoming audio clock, approved source count, model, effort and request body in every run. No questions or expected answers were provided ahead of the speech.

### How the paired build compares with the baseline

Each row covers 110 minutes of interview audio and 220 intended answers. Opening and completion show median / P95 in milliseconds on useful replies. The missing count includes any question without a stable answer. Unsupported claims are counted separately. Other misses were incomplete or incorrect. A cue that appeared before the candidate repaired the deliberate mistake counts as a correction only when its explanation was accurate.

| Build or mode | Asked | Useful | <800 ms | <1 s | Before reply | Opening | Complete | Missing | Unsupported | Checks/min | Repeats | Unwanted | Corrections |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 0.27.0 | 220 | 124 | 1 | 12 | 12 | 3,032 / 8,935 | 3,414 / 8,935 | 28 | 1 | 21.6 | 50 | 13 | 6 |
| Off | 220 | 162 | 3 | 7 | 9 | 2,824.5 / 6,777 | 3,041.5 / 6,839 | 11 | 0 | 21.8 | 23 | 32 | 6 |
| On | 220 | 161 | 8 | 16 | 14 | 2,156 / 5,067 | 2,218 / 5,243 | 14 | 0 | 23.4 | 26 | 39 | 6 |

Comparing 0.27.0 with Off, 106 answers were useful in both. Off gained 56 useful answers and lost 18. It opened sooner on 59 comparable answers. The median change was 136.5 ms earlier. Both runs were under 800 ms on 0 of 220 questions and early enough to precede the candidate on 4. The builds differ and the original calls ran at a different time. The new comparisons use the same scripted audio, seven fictional facts and quality requirements.

Comparing Off with On, 149 answers were useful in both. On gained 12 useful answers and lost 13. It opened sooner on 117 comparable answers. The median change was 659 ms earlier. Both runs were under 800 ms on 2 of 220 questions and early enough to precede the candidate on 6. This measures consistency across two runs with different requests for processing speed. It does not establish reliability on future interviews.

### Transport and delivery

| Decisive request | Asked | Useful | <800 ms | <1 s | Before reply | Opening | Complete |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Off · warm socket | 144 | 111 | 3 | 7 | 9 | 2,640 / 5,757 | 2,810 / 5,889 |
| Off · HTTP | 76 | 51 | 0 | 0 | 0 | 3,678 / 11,642 | 4,002 / 11,877 |
| On · warm socket | 157 | 121 | 8 | 16 | 14 | 1,824 / 4,165 | 1,901 / 4,255 |
| On · HTTP | 63 | 40 | 0 | 0 | 0 | 3,474.5 / 6,612 | 3,518 / 6,650 |

A busy WebSocket can send a later request to streaming HTTP. The routes carry different workloads, so they are unsuitable as a controlled comparison. Both versions in the pair sent the approved material directly on HTTP and used only an empty preparation response as the WebSocket parent. The live answers never served as parents.

Both tracks reached the end of each 600-second replay. Each run produced 48 finalized turns, reported zero dropped frames and still had guidance on when measured. The local logs contained 806 timing warnings. A single late answer can cause warnings at multiple stages. We did not count each warning as another miss.

During both Luna Max calls a WebSocket closed with a microphone request still pending, about 235 seconds into Off and 513 seconds into On. Both requests had already been superseded. Neither produced text or a credited answer. Later checks used HTTP. We retained both calls and counted each missed answer.

### Did the assistant stay quiet?

During one answer, the candidate made a deliberate technical error and corrected it later. The only useful intervention was an accurate distinction between precision and recall in that interval. We count every other unsolicited intervention against the assistant. Mid-answer means a cue appeared before the candidate finished speaking. Withdrawn counts incomplete displays that disappeared. Other includes poorly timed guidance and unsolicited displays outside those groups. The first four columns add up to the unwanted count. The last column is separate.

| Model and effort | Mid-answer | Failed correction | Withdrawn | Other | Timely correction |
| --- | ---: | ---: | ---: | ---: | ---: |
| Astra Light | 2 → 0 | 0 → 0 | 0 → 0 | 0 → 0 | 1 → 1 |
| Astra Medium | 0 → 0 | 0 → 0 | 0 → 0 | 0 → 0 | 1 → 1 |
| Astra High | 0 → 0 | 0 → 0 | 1 → 1 | 0 → 0 | 1 → 1 |
| Astra X-High | 0 → 0 | 0 → 0 | 1 → 1 | 0 → 0 | 1 → 1 |
| Astra Max | 0 → 0 | 0 → 0 | 1 → 1 | 0 → 0 | 1 → 1 |
| Luna None | 6 → 10 | 1 → 1 | 0 → 0 | 0 → 1 | 0 → 0 |
| Luna Light | 5 → 8 | 1 → 1 | 2 → 1 | 0 → 0 | 0 → 0 |
| Luna Medium | 4 → 4 | 1 → 1 | 0 → 1 | 0 → 0 | 0 → 0 |
| Luna High | 2 → 2 | 1 → 1 | 0 → 0 | 0 → 0 | 0 → 0 |
| Luna X-High | 2 → 1 | 0 → 1 | 0 → 0 | 0 → 0 | 1 → 0 |
| Luna Max | 1 → 2 | 1 → 1 | 0 → 0 | 0 → 0 | 0 → 1 |
| Total | 22 → 27 | 5 → 6 | 5 → 5 | 0 → 1 | 6 → 6 |

### What else changed between runs?

The replay also recorded usage counts returned by the service. A cache hit means at least one input token was reported as cached. Silent decisions count here. The cache proportion is weighted by input tokens. It excludes warm-up and requests without a completed response.

| Mode | Completed with data | Cache hits on socket | Cache hits on HTTP | Cached / all input tokens |
| --- | ---: | ---: | ---: | ---: |
| Off | 2,327 | 1103 / 1765 | 10 / 562 | 35.3% |
| On | 2,526 | 1426 / 2048 | 16 / 478 | 43.4% |

The following comparisons use median differences on individual questions, On minus Off. A negative time means On was faster. Each row after the different-routes row also requires the same transport in both runs. The subsets overlap. Matching token counts cannot establish identical processing or server load.

| Among questions useful in both | Pairs | On sooner | On <800 ms | Opening Δ ms | Wait for text Δ ms | Cached tokens Δ | Reasoning tokens Δ |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| All comparable | 149 | 117 | 7 | -659 | -605 | 0 | 0 |
| Socket in both | 92 | 74 | 7 | -673.5 | -593 | 0 | 0 |
| HTTP in both | 24 | 18 | 0 | -832.5 | -756 | 0 | 0 |
| Different routes | 33 | 25 | 0 | -607 | -574 | 1,152 | 0 |
| More cached input with On | 24 | 19 | 3 | -602.5 | -551.5 | 2,048 | 0 |
| Same cached token count | 83 | 67 | 3 | -833 | -694 | 0 | 0 |
| Fewer cached tokens with On | 9 | 6 | 1 | -367 | -323 | -1,152 | 2 |
| Same displayed wording | 34 | 26 | 1 | -487.5 | -453.5 | 0 | 0 |
| Same wording and token counts | 8 | 6 | 0 | -487.5 | -520 | 0 | 0 |

The request setting, number of cached tokens, generated reasoning and connection can all vary together. A quicker opening alone does not identify the cause.

**Check the timing and grading results.** Use **Copy CSV** in Fast mode. The export includes timing, grades, transport and processing tiers. It omits response wording and token counts, so the cache and reasoning comparisons above require the original study records. The 440 rows pair by model, effort and case. The request flag has 0 for Off and 1 for On. Use each run’s totals once. The topic filter changes the view and keeps the complete export. The frozen data holds public case identifiers, timings, marks and short review findings. It contains no messages, recordings, file paths, personal data or saved model responses.

## What was requested and what ran

The optional switch is off initially. It is scoped to the signed-in account and model, and can be changed between meetings. Live answers, corrections and silent decisions use the same setting. Warm-up, note generation and local practice keep their existing behavior. The approval includes the live setting. The normal app shows completed counts in **Settings → Metrics**.

The sign-in catalog offered Fast with the wire identifier `priority`. We used the advertised identifier on both WebSocket and streaming HTTP requests. With the switch off, the field was omitted. We verified the serialized request before sending and checked completed response events separately. The [Fast mode guide](https://developers.openai.com/api/docs/guides/fast-mode) explains the tier reported in a response. The [sign-in preview](https://developers.openai.com/siwc/token-sharing-open-source/preview-limitations) has its own restrictions.

The literal `fast` spelling returned HTTP 400 during initial trials on this connection. A second trial excluded warm-up and still failed. Those attempts are excluded from timing and quality comparisons. No retry with a different tier or second account occurred in the live app. A request for priority succeeded, but the service returned `default` in the pilot. There is no reported reason for a particular Standard response.

| Six-question pilot | Useful | Under 800 ms | Before reply | Median | P95 | Unwanted |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Astra Light | 6 → 6 | 0 → 0 | 0 → 0 | 2,344 → 1,908.5 | 3,016 → 3,889 | 0 → 1 |
| Luna None | 3 → 3 | 0 → 1 | 0 → 2 | 2,927 → 834 | 3,316 → 1,271 | 1 → 2 |

Astra Light was faster with On in three of six matching questions and faster with Off in the other three. All 55 completed checks with On reported Standard, as did all 56 controls. We ran the full comparison to test more questions and every supported effort on both models.

## When both voices reach one microphone

Earlier versions treated microphone speech as the listener. A question followed by a quick reply on speakerphone could enter the same recognition pass. The speaker labels and advice then gave the wrong impression about who said what. Changing the display alone could not restore the missed question.

With system audio off, a single microphone now uses unknown speakers. With NVIDIA speaker separation enabled, a small buffer keeps unclassified samples in order until speaker probabilities distinguish a handoff. The bridge starts recognition for the second voice separately. It preserves timestamps from the audio samples, counts pending frames at stop and keeps uncertain mixed voices unassigned. A speaker number is local to the recording. It never establishes that a particular voice is the listener. Separate call and microphone inputs retain their independent tracks. A local handoff alone cannot generate advice.

The same synthetic conversation included a ticket exchange, competing buyers for the last seat, a payment timeout, a release incident, a database query, an unmeasured outcome and a first-quarter plan. The approved background had three facts. Two extra opportunities tested a candidate who explicitly got stuck and one who concluded without addressing communication. All other replies, including a pause to think, called for silence.

| One microphone, Astra Light | Question-to-reply gap | Useful / 7 | Under 800 ms | Before reply | Median | P95 | Checks |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Before separation | 100–320 ms | 0 | 0 | 0 | — | — | 52 |
| Before separation | 1,000–1,420 ms | 6 | 0 | 0 | 2,853 | 3,357 | 50 |
| Initial separation | 100–320 ms | 7 | 0 | 0 | 3,494 | 4,594 | 47 |
| Initial separation | 1,000–1,420 ms | 6 | 0 | 0 | 3,185 | 4,907 | 49 |
| Talking points, Off | 100–320 ms | 7 | 0 | 0 | 3,470 | 5,933 | 44 |
| Talking points, On | 1,000–1,420 ms | 7 | 0 | 0 | 2,601 | 5,144 | 52 |

The rapid version went from 13 rows to all 20 spoken turns. The final two rows have different pacing and cannot establish a Fast effect. Four timely hints in those rows looked relevant when read separately. Compared with the actual pins, only two added useful detail. Both payment hints repeated the main point. We checked each hint against the answer already visible at the time.

### Local speaker checks after the paired study was frozen

These checks used synthetic voices with the real Apple silicon speech library, without sending audio or calling ChatGPT. They test recognition and attribution independently of model quality.

- The original rapid exchange failed an end-to-end speech test when the question and answer appeared together. The regression now requires separate speakers and complete wording. We also checked short replies while stopping, brief hesitations, the last syllable of the question and positive voice evidence that lasts exactly 100 ms.
- The speaker model reports its frame period as a floating-point number. Rounding once to whole samples made ten 10 ms frames count correctly. A sequential handoff can have a small fringe in which both voices have high probabilities. The immediate-reply test reproduced a merged question and part of its answer. With no pause at all the adjusted bridge separated six of seven pairs, up from two. One remained uncertain. With gaps of 40 ms, 100–320 ms and simulated phone audio at the latter pace, all seven pairs were separate in each run. The phone simulation filtered the interviewer, resampled through 8 kHz and added echoes and noise.
- In the remaining no-pause exchange the model indicated both voices for 110 ms, beyond the 100 ms allowance for a sequential handoff. We kept that uncertainty. A short real interruption can produce the same evidence. All seven deliberate 560 ms interruptions stayed uncertain.
- At a forced cut we found 60 ms of overlapping evidence before the cut and 70 ms after it. Previously both sides received a clean label. Counting the evidence across the cut left both sides uncertain. One 10 ms dip in a voice no longer hides the overlap.
- In a separate regression, speech overlapped at the 24-second cutoff. The second speaker paused 300 ms and continued with a new sentence. The packaged recognizer merged the new sentence into the mixed section and gave it no speaker. After the fix the overlap stayed unassigned, and the sentence appeared on its own under Speaker 2. [The hardware regression](../../Tests/ToolboxTests/MeetingNVIDIAReplayTests.swift) checks the actual words, speaker and cut.
- To isolate the timing, we also supplied known speaker scores and synthetic audio frames to the native bridge with the local decoders. Before the change, stopping with two touching 100 ms voices still in the queue merged them, and a one-frame dip at a cut hid the overlap. Afterward the stop preserved both segments and their order, a single voice stayed intact and the dip test passed. These checks control the speaker scores. They do not measure how often a real microphone can identify a voice in 100 ms.
- We repeated 19 local audio fixtures after those fixes. The finalized words matched the previous run in all 19 after ignoring case, spacing and punctuation. Fourteen also matched on exact final boundaries and attribution. In the other five, the clear speech after an overlap now had a separate line with the correct voice.
- Very short syllables can lack any reliable speaker evidence. A synthetic split inside a word, two people speaking simultaneously, a poor connection, an actual speakerphone or a different room can change both wording and attribution. Review labels before relying on them. No rule guesses a speaker from question punctuation.

### Long shared microphone and speaker corrections

We fed 28 minutes 29.6 seconds of synthetic audio through the native bridge in one continuous session. The test harness measured the actual local decoders and the bridge buffers. It ran faster than real time and made no ChatGPT requests. All 85,480 input frames were accounted for, including after old speaker probabilities began to roll out of memory at about 20 minutes. The bridge's speaker probability buffer peaked at 3.84 MB. At most 580 ms of room audio waited for speaker evidence. These are individual buffers, not the app's memory footprint.

The 218 scripted turns resulted in 218 rows. One long answer was split at the recognition limit and a short acknowledgement joined the following words from the same voice. A matching count alone would have concealed both changes. More importantly, three voices received only two different numbers. One voice consistently received its own number on 64 turns. The other two shared a number on 107 and 47 turns. We tried four combinations of chunk size and speaker memory on two shorter three-voice recordings with a different voice order. The best one-to-one label match stayed at 19/26 and 18/26 on every configuration. We kept the lower-delay configuration and kept speaker identity uncertain.

In a signed preview we assigned the same estimated number to three fictional lines. Before the fix, correcting the first speaker changed all three names. A regression also reproduced this in the transcript used to create notes. By default, a correction now applies to one line on a shared microphone. The explicit group option leaves other individually corrected lines alone. We used both controls, returned through History and checked the three labels. Both preview runs had empty console logs and ten informational log records each. The notes, session, speakerphone and storage suites passed all 35 tests. This gives the listener control over labels. It does not make automatic voice identification reliable.

### Did a follow-up hint add anything?

We compared each extra hint with the talking points still pinned on screen. The times below start at the end of the candidate’s scripted reply. All four appeared before the next question.

| Situation | Rapid exchange, Off | Ordinary exchange, On | What changed |
| --- | ---: | ---: | --- |
| Stuck on the payment timeout | 4,387 ms | 2,489 ms | Both repeated the existing points about provider status and reusing the payment key. Neither earned credit. |
| Missed communication during an incident | 4,000 ms | 2,247 ms | Both added an update for stakeholders covering mitigation progress and the time of the next update. Both earned credit. |

A useful hint still takes time to notice. These four cases show why we check whether it adds information, and why we cannot promise it will arrive during a natural pause.

## Privacy and verification

### Overlapping checks after the study

Two offline regressions reproduced the review findings on the first pull request build. With both requests busy, a shared microphone could lose the reply immediately after a queued question. The first fix kept the latest directed question and the latest other turn separately on a shared input. The regression checks that both reach the assistant in order, the correction appears alongside the answer and the two-request limit holds.

During a streamed answer, a second check could omit the fact that an answer was already visible. The active pin now supplies that information while a draft is on screen. The check receives the spoken question and the kind of help, without the generated text. We rejected the draft at completion and verified the next check had no handled marker and no extra latency credit. These fixes do not change the frozen replay scores.

### Follow-up review of PR #155

All eight supplied regression cases failed on `9dedd1c`. The [Meeting test instructions](../../features/Meeting/README.md#replay-the-nvidia-boundary-on-a-mac) use fictional speech, local models and simulated ChatGPT responses. These fixes leave the original study measurements unchanged.

| Reproduction | Observed on the reviewed build | Expected after the fix |
| --- | --- | --- |
| Add a résumé, link its folder, exclude the row and select Acorn | The résumé reappeared beside the position | Only the position enters the approved text, including when a company change interrupts the scan |
| Save notes while the folder preference is being written, then edit again | Missing notes at the destination and one recovery conflict | Both saves reach the selected folder. A failed switch leaves the original active |
| Occupy both streams, then submit an implied question and a reply or two questions | Only the last turn in each pair was sent | Both turns get checked. The queue holds up to eight turns and coalesces draft revisions |
| Interrupt a speculative HTTP request after a commentary delta | The same words were sent again on the socket | Sharing pauses. Hidden output also blocks automatic context refresh |
| Change the listener from Alex to Taylor while the socket request is outstanding | The fallback still specified the listener | The replacement uses the updated recipient before any output. A streaming preview is withdrawn without replay |
| Reject a clarification after displaying a provisional answer | The earlier answer disappeared | A valid earlier answer survives either completion order. Dismissed answers stay closed |
| Replay a two-voice exchange without a gap | 280 ms was attributed to silence | Only measured quiet counts. End estimates still include the full buffering delay |

Additional tests cover two drafts sharing one input. The earlier private introduction and a guest-directed prefix could enter later requests. Progress now follows the transcript row and a displaced speculative request waits for final wording. Two other tests check that a silent reply cannot prevent a pending question from picking up a late constraint or dropping newly excluded guest context. The presentation tests also cover withdrawing a guest’s preview and dismissing a stream while another answer is arriving.

On `1b1fa60`, unchecking a linked attachment, unlinking the folder, rechecking the attachment and linking the folder again lost the opt-in. The stale folder exclusion also affected an identical copy added from a different folder. The review now compares the parent, scope, name and a temporary fingerprint of the approved text. Tests repeat both sequences, including adding the original before relinking and switching companies mid-scan. A newer exclusion wins. Changed text stays excluded, including when a company folder becomes the shared folder.

### Approved sources and timing checks

The assistant uses the reviewed source selection. Files at the root of a linked Interview folder are offered for each company. Only the selected company’s position is added. Previously excluded files stay excluded during the review. The fixture controls, question sheets and grading notes are outside the live context. Practice examples remain optional and separate from supporting facts. Personal ChatGPT memory synchronization stays deferred.

The [folder tests](../../Tests/ToolboxTests/MeetingInterviewFolderTests.swift) cover relaunch, changes during review, same-named files, company switches, work folders, moved folders, links and the separate practice option. We inspected the shared and company labels in both appearances. [Sharing tests](../../Tests/ToolboxTests/MeetingSharingTests.swift) check the actual request selection, including the exclusion of unrelated meeting history. The accepted text stays fixed for the session.

We used an isolated signed build to check the main window, Compact guidance, individual and group speaker corrections and the Fast mode comparison. We inspected the console and the local log store. The offline [speech regressions](../../Tests/ToolboxTests/MeetingNVIDIAReplayTests.swift) used the local NVIDIA models. The separate pilot passed all 22 checks. The pull request records the full Mac check for its exact revision. The real-time replay measurements above apply to the frozen study build. The subsequent local speaker and privacy regressions do not give another end-to-end latency measurement.
