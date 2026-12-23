# Meeting Assistant evaluation baseline

The starting build is Toolbox 0.25.0. Keep a copy of the tested build and its source revision before tuning. Use a new branch for changes. The goal is useful guidance a person can read before they have to start answering. A fast but irrelevant suggestion counts as a miss.

## Keep the evidence local

Use made-up people, questions, companies and documents in tests and pull requests. Keep every real recording, transcript, source, generated answer and diagnostic export outside this repository, including the Git history. Keep private runs in an owner-only directory and record input checksums there. Do not pass meeting text on a command line. Do not use a live account in automated tests.

A saved Toolbox meeting contains text and timing, with no recording of the call. Final text can reproduce the question, who spoke and the order in which people took turns. It cannot reproduce what an unfinished phrase sounded like. Speech synthesized from those words is a separate recognition test. Label estimated timings as simulations.

## Run the same comparison each time

1. Freeze the input before changing detection. Keep each track, the original speaking times, finalization order and overlap. Use a separate set of synthetic cases for redirects, interruptions, unfinished prompts, quiet pauses, small talk and work discussions.
2. Label the moments that warrant an answer, a clarification or silence. Compare every candidate against those labels. Include questions with no matching document. Count skipped questions and wrong recipients alongside successes.
3. Run the question detector, response decoder and pinned answer through the same events. Feed only speech available at each point. Include canceled, rejected and incomplete responses. An earlier draft must never outlive a changed question.
4. Time the last spoken word, confirmed transcript, request, first text, first readable opening and completion separately. Report the median, slowest case, sample size and fraction inside one second. Include failures in the success denominator. Record how often the person has started to reply when the opening appears.
5. Track requests per question, warm connection reuse, retries and rejected output. Check that acknowledgments leave guidance visible and a new question replaces it. Preserve the entire saved transcript.
6. Keep approved sources, account boundaries and request limits fixed. A change that leaks text across groups, displays an unsupported claim, interrupts a reply or creates extra requests without approval fails the comparison.

## First experiments

Start with the delay between the last spoken word and confirmed text. Shorter silence thresholds can split a sentence. Then examine the time spent waiting for a useful opening, including what happens when a prepared connection expires. Compare each change separately before combining them. A simulated improvement needs a fresh, approved live measurement before becoming a latency claim.

Run `swift test --filter Meeting` and the offline tests with `npm test` in `features/Meeting/pilot`. The [Meeting guide](../../features/Meeting/README.md) covers audio checks, model setup, source review and the optional online pilot. Use `scripts/mac-check.sh` for the release checks.

## Results from the December 23 study

**Try GPT-6 Luna at None for a quick opening.** In five comparisons its median matched Luna Light at 1,058 ms. Its longest wait was 1,419 ms, compared with 3,045 ms for Light. Choose GPT-6.3 Astra at Light if you prefer short answers. It kept all five under 70 words. This is a small sample. Preserve an explicit model choice and validate in a fresh call.

The shipped baseline was 0.25.0. Five substantive questions in a 59-turn live conversation all received an opening. From estimated speech end, waits ranged from 2,525 to 4,240 ms with a median of 2,991 ms. The middle delay to recognize a question was 703 ms. All five openings arrived after the microphone had started a turn. That is an approximate timing marker because microphone capture includes a short lead-in. The live clock includes preparation, transport and validation. All five replies used HTTP, including a fallback after the prepared connection expired.

### Model and effort

We used the live Assistant instructions and response parser, the same five questions and the same 44 approved shared practice sources for every setting. Each request supplied the full approved text with an empty recent-conversation list over streaming HTTP. No audio, company-specific material, other meeting history or previous reply went to the model. Requests ran one at a time. Each case ran once at each setting, with no retries or extra warm-ups. The first ten alternated the order of Astra Light and Luna None. The next 45 rotated nine other settings by two places for each question. These were two consecutive batches. Server load, network conditions, answer length and ordering are potential confounders.

The table reports milliseconds. First text, six words and completion are medians from request start. Slowest is the maximum wait for six words. The estimate adds each question’s original speech-to-recognition delay to its new six-word time **before** taking the median. The final three columns count replies per setting. Short means under 70 words. Flags require human review.

| Model | Effort | First text | Six words | Slowest | Complete | After speech, estimated | Within 1 s from request | Short | Flags |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Luna | None | 1,055 | 1,058 | 1,419 | 2,604 | 1,819 | 1 | 1 | 0 |
| Luna | Light | 956 | 1,058 | 3,045 | 2,900 | 1,819 | 0 | 2 | 0 |
| Luna | Medium | 1,012 | 1,137 | 3,378 | 2,972 | 1,820 | 1 | 0 | 0 |
| Luna | High | 3,356 | 3,356 | 4,675 | 4,913 | 4,059 | 0 | 1 | 0 |
| Luna | Extra high | 5,477 | 5,598 | 6,430 | 6,789 | 6,359 | 0 | 2 | 0 |
| Luna | Max | 6,587 | 6,728 | 19,677 | 8,023 | 7,431 | 0 | 3 | 1 |
| Astra | Light | 2,007 | 2,020 | 2,274 | 3,449 | 2,781 | 0 | 5 | 1 |
| Astra | Medium | 2,064 | 2,273 | 5,087 | 3,931 | 3,034 | 0 | 5 | 2 |
| Astra | High | 4,577 | 4,719 | 5,224 | 6,570 | 5,402 | 0 | 5 | 0 |
| Astra | Extra high | 6,401 | 6,402 | 11,197 | 7,547 | 7,094 | 0 | 5 | 0 |
| Astra | Max | 9,439 | 9,616 | 13,450 | 11,440 | 10,308 | 0 | 5 | 0 |

All 55 replies produced six displayable words and passed final parsing. Only two openings arrived within a second of sending. No estimate from speech end met that target. Count the first readable text after the source marker and the first six whitespace-separated displayable words separately. Completion waits for the stream’s completion event. Count words in the reply body. Stream text updates are not token counts.

Of 55 replies, 34 were short, 54 cited at least one supplied source and one used the general-advice format. All 16 replies with digits contained figures found in the cited text. Four replies mentioned one of two employer names absent from the cited entries. The automated check compared lowercase name tokens and literal numerical strings against the union of cited text. It cannot establish that a claim is true. A name could be supported by another source, and the same number could describe a different result.

The four flags were on runs 1, 15, 16 and 22. In each case the second word named the same employer. The only citation was source 35 in the approved set of 44. It omitted the name even though 13 other sources mentioned it. Count each reply once. Verify the employer against the actual event before treating the attribution as correct.

The public popover uses **Employer A**. In a debug build only, choosing **Check** can resolve that alias from an optional one-line label in the test profile's `evals-2026-12-23-employer-a.txt`. Missing or invalid labels fall back to the alias. Keep this file outside the repository. The label never enters the CSV, guide, logs or model input.

### Speech and detection

We reconstructed two timed speech tracks from saved text on the Mac. The live audio was unavailable. The comparison used two synthetic voices per replay, separate microphone and call tracks, the pinned NVIDIA speech runtime and the same recognition settings. We varied only the trailing silence in the offline copy of the recognizer. A second set contained 12 invented questions with pauses of 320, 400, 440, 480, 520 or 560 ms before a detail that changed the question. Assistant responses were simulated for the speech tests.

| Silence, ms | Final segments | Turns split out of 59 | Word edits out of 1,067 | Median delay, ms | Early out of 5 | Cut short out of 12 |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 240 | 87 | 18 | 40 | −1,133 | 3 | 12 |
| 300 | 64 | 4 | 37 | 349 | 1 | 12 |
| 360 | 60 | 1 | 39 | 418 | 0 | 10 |
| 440 | 59 | 0 | 37 | 511 | 0 | 7 |
| 520 | 59 | 0 | 36 | 580 | 0 | 4 |
| 600 | 59 | 0 | 39 | 660 | 0 | 0 |
| 720 | 59 | 0 | 41 | 778 | 0 | 0 |

Count insertions, substitutions and deletions on normalized words per track. Measure the first request opportunity against the synthesized end of each of the five key questions, including the recognition step. Negative values mean a request started early. The speech CSV estimates an opening using that opportunity and the original live response time for the same question. Ignore apparently fast results that cut off a question. The separate pause challenge flags a request when the triggering segment ends over 100 ms before the question ends.

**Keep 600 ms.** Moving to 440 ms saved 149 ms on the first replay but interrupted seven of twelve pause challenges. At 600 ms the original detector missed a complete question mentioning another person. The revised detector preserved all five primary prompts and handled all twelve pause cases while skipping an extra greeting. Some additional prompts outside the five labeled questions still triggered requests. These counts do not measure precision on new calls. The pin now ignores speech that finished during the question and short thinking phrases.

### Repeat the process

1. Open **Meeting → Evals → How to test**. Copy the guide. Use its fictional example or prepare fresh, approved sources. Label the desired answer, facts that must be present, unsupported claims, directed questions and expected silences first. Set a request limit and choose a baseline.
2. For a live check, use the same system audio, microphone, models and call partner. Open **Meeting Settings** and set the model and live effort before each meeting. Review the source list each time. Hold all other settings constant. Switch between candidates in different orders and include unseen examples.
3. Compare the **Metrics** dialog and local **Logs** by run and request. “Usable coaching opening” gives elapsed time since recognition and, when available, time from speech end. Exclude missing timing markers from timing summaries and disclose the missing count. Keep failures in the success denominator. The app’s live call includes context and preparation. Practice audio tests local speech only.
4. For the isolated comparison, [MeetingLiveInput](../../Sources/Toolbox/Meeting/MeetingLiveAssistant.swift) builds the approved prefix and current turn. Use a fresh request for each case with no parent and no recent turns. Record timestamps at the first displayable text, six words and completion using the [response parser](../../Sources/Toolbox/Meeting/MeetingResponses.swift). Pair results by case. [OpenAI’s sign-in limits](https://developers.openai.com/siwc/token-sharing-open-source/preview-limitations) describe the supported streaming request format.
5. Open **Models → Copy CSV**. Group by model and effort, sort each set of five six-word durations and take the third. Keep the worst result. Treat A–E as matched case labels. The live columns repeat the five baseline measurements. Count each live case once. **Speech → Copy CSV** exports the separate synthetic trials.
6. Keep the faster setting only if the answers remain useful and supported, the correct speaker gets the cue and interruptions still behave correctly. Repeat with new cases before changing the default. The [offline tests](../../Tests/ToolboxTests/MeetingEvaluationTests.swift) verify the measurements and public export without contacting a model.

The public report contains only anonymous numbers and fictional examples. The original questions, references, responses, recordings, transcripts, logs and account details are excluded.
