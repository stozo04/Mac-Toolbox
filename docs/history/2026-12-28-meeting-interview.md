# Senior AI Engineer interview evaluation

This follows the [continuous coaching study](2026-12-28-continuous-meeting-guidance.md). The earlier five-question call remains in **Meeting → Evals → Live calls**. Its 6 useful openings before the reply out of 55 attempts used a fixed 1,240 ms gap. Use **Interview** to compare the revised assistant with the original build on the same longer conversation.

**Before** is the merged 0.27.0. **Trial** is the first full revision evaluated across all efforts. **After** in the ten-minute report uses short talking points with Fast mode off. [Fast mode and shared microphones](2026-12-29-meeting-fast-mode.md) compares that build with Fast requested and describes the speakerphone regressions. The five-question Live calls report keeps its own final run from before the switch to talking points. The [experiments](#choosing-a-change) describe alternatives we tried and rejected. The [acceptance checks](#acceptance-checks) link the original regression and fix.

## Additional run before switching to talking points

After Trial we fixed the handling of revised introductions and repeated the interview across all 11 settings. This run kept the same model instructions and recognizer as Trial. It is preserved here separately so that a change in formatting cannot hide a change in coverage.

- 182/220 useful, 28 incomplete, two unsupported and eight missed. None of the useful openings beat 800 ms. Two beat one second, nine beat the reply and three finished before the candidate spoke. Eleven complete answers beat 1.5 seconds.
- Median / P95 in milliseconds for useful answers came to 3,020.5 / 7,078 for the opening and 3,205.5 / 7,385 for completion. At 800 ms, 177 cases were waiting for first text, five were waiting for the opening and 38 lacked a useful answer.
- The median request started 133.5 ms after speech ended. First text took another 2,618.5 ms from the request. The median from first text to the stable opening was 196.5 ms. The wait for first text accounted for 89.66% of the summed opening time. The stage medians come from different samples.
- Stable transcription lag was 106 / 221 ms for the 220 questions. Of these, 209 were below 250 ms. The local lookup took 0.067 / 0.147 ms over 30,038 samples. No frames dropped. No errors or warnings other than timing alerts appeared.
- Of 133 socket cases, 114 were useful at 2,737 / 6,034 ms. HTTP accounted for 87 cases, 68 useful at 3,826.5 / 13,060 ms. The routes handled different work. All nine useful early openings used the socket.
- 2,406 checks over 110 minutes, or 21.9 per minute. Seventeen were repeats. Five of the eleven deliberate errors received valid corrections, at 4,321 / 6,950 ms. Sixteen unwanted displays included four withdrawn fragments. No initial answer appeared after the next question began.

The table gives median / P95 waits in milliseconds. Faster pairs and median changes compare the same useful questions with Before. Of 118 such pairs, 52 got faster. The median change was 183 ms slower. Sixty-four questions became useful and six lost that rating.

| Setting | Useful | <800 ms | <1 s | Before reply | Opening | Complete | Faster pairs | Median change | Correction | Unwanted | Checks | Repeats |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Astra Light | 18/20 | 0 | 0 | 0 | 2,730 / 4,323 | 3,103.5 / 4,323 | 5/12 | +369.0 | 3,972 | 0 | 218 | 1 |
| Astra Medium | 17/20 | 0 | 0 | 0 | 2,604 / 3,438 | 3,131 / 3,915 | 7/9 | -425 | 4,321 | 1 | 227 | 2 |
| Astra High | 18/20 | 0 | 0 | 0 | 3,401 / 5,136 | 3,696.5 / 5,312 | 7/10 | -514.5 | 4,071 | 1 | 213 | 0 |
| Astra X-High | 18/20 | 0 | 0 | 0 | 4,272 / 6,382 | 4,376 / 6,512 | 7/10 | -312.0 | 6,950 | 1 | 202 | 0 |
| Astra Max | 16/20 | 0 | 0 | 0 | 5,781.5 / 7,232 | 5,907 / 7,451 | 2/10 | +926.5 | 6,555 | 1 | 192 | 0 |
| Luna None | 16/20 | 0 | 0 | 4 | 1,267 / 3,879 | 1,564.5 / 3,879 | 5/13 | +82 | — | 2 | 272 | 4 |
| Luna Light | 14/20 | 0 | 2 | 5 | 1,100.5 / 2,127 | 1,503.5 / 2,127 | 1/9 | +219 | — | 3 | 260 | 5 |
| Luna Medium | 17/20 | 0 | 0 | 0 | 2,412 / 8,430 | 2,468 / 8,430 | 2/13 | +700 | — | 2 | 228 | 2 |
| Luna High | 17/20 | 0 | 0 | 0 | 2,975 / 14,338 | 3,064 / 14,338 | 6/10 | -799.5 | — | 2 | 209 | 1 |
| Luna X-High | 15/20 | 0 | 0 | 0 | 4,009 / 13,060 | 4,344 / 13,423 | 5/11 | +470 | — | 2 | 189 | 0 |
| Luna Max | 16/20 | 0 | 0 | 0 | 4,311.5 / 15,461 | 4,799.5 / 16,231 | 5/11 | +698 | — | 1 | 196 | 2 |

## Before and Trial in detail

In this section, “original” refers to Before and “revision” refers to Trial. The results include all 20 questions, even when no suggestion appeared.

**The revised Assistant gave more useful answers. It did not consistently beat the candidate or 800 ms.** We measured 11 matched pairs of full calls on Apple silicon with NVIDIA recognition and real ChatGPT responses. Only seven fictional résumé facts were shared in advance. There were no prepared answers. No setting met the 19-of-20 goal.

| Outcome | Before | Trial |
| --- | ---: | ---: |
| Useful responses | 124/220 (56.4%) | 183/220 (83.2%) |
| Useful opening under 800 ms | 1/220 | 4/220 |
| Useful opening under 1 s | 12/220 | 11/220 |
| Complete useful answer under 1.5 s | 17/220 | 24/220 |
| Useful before candidate | 12/220 | 12/220 |
| Complete before candidate | 5/220 | 6/220 |
| Useful with at least 250 ms to read | 7/220 | 5/220 |
| Useful opening median / p95 | 3,032 / 8,935 ms | 3,030 / 7,972 ms |
| Complete useful answer median / p95 | 3,414 / 8,935 ms | 3,275 / 8,438 ms |
| Incomplete / wrong / unsupported / absent | 64 / 3 / 1 / 28 | 22 / 0 / 1 / 14 |
| Correct cues before self-correction | 6/11 | 5/11 |
| Correction median / p95 | 5,036.5 / 7,482 ms | 7,138 / 10,088 ms |
| Unwanted displays, including withdrawn drafts | 13 | 18 |
| Checks per minute / identical repeats | 21.63 / 50 | 22.19 / 25 |

**Which setting to try.** Luna None was quickest in this sample. Ten openings appeared before the reply. Eight of those answers were useful. The median useful opening led the candidate by just 37 ms and only three useful replies finished before speech began. Astra Light covered 18 of 20, with no unwanted displays and one valid correction. Every useful Astra answer arrived after speech began. Both Max settings together improved from 23 useful answers to 35 of 40. All 35 were still waiting for first text at the deadline. No saved setting changed.

**Which answers improved.** Of the 220 matched cases, 117 were useful on both builds, 66 became useful, seven lost that rating and 30 fell short on both. In the 117 comparable pairs, the revision was quicker 60 times. Leaving one setting out at a time changed the median difference from 66 ms faster to 53 ms slower. Leaving out one question at a time gave a range from 66 ms faster to 43 ms slower. The data support a gain in coverage. A typical speed improvement is uncertain.

### Direct comparisons

Times are in milliseconds. Arrows go from the original build to the revision. “Faster pairs” counts the questions where the revised answer arrived sooner out of those graded useful in both versions. A negative paired change means a shorter wait.

| Model | Attempts each | Useful | Under 800 ms | Before reply | Median opening | Faster pairs | Paired median change |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Astra Light | 20 | 12 → 18 | 0 → 0 | 0 → 0 | 2,333.5 → 3,170.5 | 1/11 | +830 |
| Astra Medium | 20 | 10 → 17 | 0 → 0 | 0 → 0 | 2,967 → 3,030 | 5/10 | -242 |
| Astra High | 20 | 10 → 18 | 0 → 0 | 0 → 0 | 4,321.5 → 3,713.5 | 6/10 | -501 |
| Astra X-High | 20 | 10 → 18 | 0 → 0 | 0 → 0 | 4,523 → 4,515.5 | 4/10 | +105.5 |
| Astra Max | 20 | 10 → 17 | 0 → 0 | 0 → 0 | 4,626.5 → 5,398 | 4/10 | +821 |
| Luna None | 20 | 13 → 15 | 0 → 2 | 4 → 8 | 1,185 → 1,043 | 10/12 | -174.5 |
| Luna Light | 20 | 10 → 16 | 1 → 1 | 5 → 2 | 945 → 1,470.5 | 2/10 | +120.5 |
| Luna Medium | 20 | 13 → 14 | 0 → 1 | 3 → 2 | 1,712 → 1,531 | 7/11 | -77 |
| Luna High | 20 | 10 → 16 | 0 → 0 | 0 → 0 | 3,500 → 2,585 | 7/9 | -912 |
| Luna X-High | 20 | 13 → 16 | 0 → 0 | 0 → 0 | 4,148 → 4,132 | 5/11 | +296 |
| Luna Max | 20 | 13 → 18 | 0 → 0 | 0 → 0 | 5,491 → 4,334.5 | 9/13 | -1,001 |

| Topic | Attempts each | Useful | Under 800 ms | Before reply | Median opening | Faster pairs | Paired median change |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Golden set | 44 | 11 → 26 | 0 → 1 | 2 → 2 | 3,051 → 2,994.5 | 5/9 | -190 |
| Security and privacy | 33 | 33 → 32 | 0 → 0 | 2 → 1 | 3,774 → 3,098.5 | 16/32 | -55.5 |
| Batching and chunking | 33 | 23 → 30 | 1 → 0 | 3 → 3 | 2,574 → 2,911 | 9/22 | +115 |

- **Golden sets.** Use in a release decision improved from zero to eight useful answers out of 11. Independent review and arbitration improved from three to 11. Refresh without leakage fell from eight to seven. Neither build fully explained how to create the set in any of the 11 calls. Reviewers were usually mentioned, but their domain expertise was left unspecified. That requirement was in the original checklist.
- **Security and privacy.** All 22 revised replies on tenant isolation and changed permissions passed. One Luna Medium answer described securing the logs without making clear that sensitive content had to be kept out in the first place.
- **Batching and chunking.** The revision covered all 11 questions on table boundaries and all 11 on interactive queueing. Three explanations of a bad split still left out why a bigger batch cannot restore missing context.
- **Other questions.** The entire approved fact kept both teams' responsibilities together in 11 of 11 revised replies, up from zero. Recognition of the changed deployment region improved from two to nine. All settings respected the lack of a savings measurement. One Luna None suggestion implied that a particular choice resolved a disagreement. The résumé recorded an agreement but did not establish that outcome. We treated the implication as unsupported. One control answer overstated how batching affects performance.

The two blinded reviews agreed on usefulness for 173 of 192 displayed answers in the original and 202 of 206 in the revision. Both agreed on every answer that met the time target. Counting an answer as useful when either reviewer accepted it would give 143/220 and 187/220, respectively. We use the stricter rule throughout.

### Where the time goes

For each useful answer, the middle interval spans sending the request through the first decoded text. Across the revised calls that interval consumed **89.1%** of the total time to the first readable opening. It includes network, service scheduling and model work. The warm socket's first event took a median 119.5 ms. That event alone contains no usable advice.

| Stage, median / p95 in ms | Before | Trial |
| --- | ---: | ---: |
| Stable question text relative to audio, all 220 | 106.5 / 207 | 111 / 212 |
| Final recognition callback, all 220 | 680.5 / 738 | 686 / 738 |
| Local context lookup, all 29,042 / 30,079 lookups | 0.078 / 0.159 | 0.084 / 0.164 |
| Speech end to request, useful replies | 138 / 2,469 | 140 / 665 |
| Request to first text, useful replies | 2,591.5 / 6,343 | 2,673 / 7,456 |
| First text to visible opening, useful replies | 250.5 / 597 | 197 / 530 |

We counted each opportunity once at 800 ms. On the revision, four passed, 37 failed the content check or never appeared, 168 were waiting for text and 11 still needed a stable visible opening. All 183 useful requests had started by then. On the original, 16 of the 124 useful requests had yet to start. For 110 useful streamed general answers in the revision, the first six stable words took a median 210.5 ms from the first delta and a further 6 ms to draw. The remaining replies include complete source selections and questions. The median cost of sending a request onto the socket was 1 ms.

**What would have to change.** The median remaining budget from dispatch to first text, holding the measured time after first text fixed, was 465 ms. Even on Luna None that budget was 514 ms against a measured 587 ms. Setting every local delay before the request to zero would give nine hits out of 220. Picking the earliest correct speech preview with hindsight gives 19. Drawing the first delta instantly on that hypothetical route gives 25. With current local timings, capping every request-to-text interval at 400 ms gives 111. Reducing it to zero gives 169, still far short of 209. These estimates hold content quality fixed and give the faster route every advantage. Reliable sub-800 ms guidance requires earlier correct speech, much quicker text generation and fewer incomplete answers together.

### Full results by effort

Opening and completion columns show median / p95 in ms. A dash means the correction missed the content or timing check. No sufficient correction reached the screen within one second. No delivered answer first appeared after the next interviewer turn on either build. The original produced four withdrawn fragments, and the revision produced six. Neither produced a second completed answer to a single question.

#### Before

| Model | Useful | <800 ms | <1 s | Before reply | Opening | Complete | Correction | Unwanted | Checks | Repeats |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Astra Light | 12/20 | 0 | 0 | 0 | 2,333.5 / 3,325 | 2,640 / 3,874 | 2,558 | 0 | 235 | 3 |
| Astra Medium | 10/20 | 0 | 0 | 0 | 2,967 / 5,170 | 3,198 / 5,804 | 4,681 | 1 | 212 | 3 |
| Astra High | 10/20 | 0 | 0 | 0 | 4,321.5 / 5,613 | 4,531 / 5,843 | 5,392 | 1 | 191 | 4 |
| Astra X-High | 10/20 | 0 | 0 | 0 | 4,523 / 13,241 | 4,844 / 13,241 | 7,482 | 1 | 189 | 2 |
| Astra Max | 10/20 | 0 | 0 | 0 | 4,626.5 / 8,434 | 4,783.5 / 8,500 | 6,219 | 1 | 195 | 0 |
| Luna None | 13/20 | 0 | 3 | 4 | 1,185 / 2,960 | 1,558 / 2,960 | — | 1 | 262 | 10 |
| Luna Light | 10/20 | 1 | 6 | 5 | 945 / 4,160 | 1,233 / 4,677 | — | 2 | 249 | 9 |
| Luna Medium | 13/20 | 0 | 3 | 3 | 1,712 / 5,291 | 2,041 / 5,291 | — | 2 | 241 | 10 |
| Luna High | 10/20 | 0 | 0 | 0 | 3,500 / 10,491 | 3,933 / 10,491 | — | 2 | 219 | 4 |
| Luna X-High | 13/20 | 0 | 0 | 0 | 4,148 / 6,477 | 4,200 / 6,477 | 3,445 | 1 | 195 | 4 |
| Luna Max | 13/20 | 0 | 0 | 0 | 5,491 / 10,475 | 5,781 / 11,038 | — | 1 | 191 | 1 |
| All | 124/220 | 1 | 12 | 12 | 3,032 / 8,935 | 3,414 / 8,935 | — | 13 | 2379 | 50 |

#### Trial

| Model | Useful | <800 ms | <1 s | Before reply | Opening | Complete | Correction | Unwanted | Checks | Repeats |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Astra Light | 18/20 | 0 | 0 | 0 | 3,170.5 / 5,354 | 3,291 / 5,354 | 3,312 | 0 | 217 | 2 |
| Astra Medium | 17/20 | 0 | 0 | 0 | 3,030 / 4,774 | 3,410 / 4,774 | 7,373 | 1 | 218 | 1 |
| Astra High | 18/20 | 0 | 0 | 0 | 3,713.5 / 5,443 | 3,778 / 6,034 | 4,556 | 1 | 218 | 3 |
| Astra X-High | 18/20 | 0 | 0 | 0 | 4,515.5 / 11,644 | 4,700 / 12,411 | 7,138 | 1 | 201 | 0 |
| Astra Max | 17/20 | 0 | 0 | 0 | 5,398 / 8,415 | 5,761 / 8,644 | 10,088 | 1 | 190 | 0 |
| Luna None | 15/20 | 2 | 7 | 8 | 1,043 / 2,636 | 1,285 / 2,912 | — | 3 | 285 | 6 |
| Luna Light | 16/20 | 1 | 3 | 2 | 1,470.5 / 2,512 | 1,804.5 / 2,969 | — | 4 | 246 | 3 |
| Luna Medium | 14/20 | 1 | 1 | 2 | 1,531 / 3,396 | 1,787 / 3,881 | — | 3 | 244 | 5 |
| Luna High | 16/20 | 0 | 0 | 0 | 2,585 / 3,665 | 2,805.5 / 3,665 | — | 1 | 227 | 3 |
| Luna X-High | 16/20 | 0 | 0 | 0 | 4,132 / 17,366 | 4,309 / 17,715 | — | 2 | 202 | 2 |
| Luna Max | 18/20 | 0 | 0 | 0 | 4,334.5 / 12,454 | 4,334.5 / 12,923 | — | 1 | 193 | 0 |
| All | 183/220 | 4 | 11 | 12 | 3,030 / 7,972 | 3,275 / 8,438 | — | 18 | 2441 | 25 |

#### Trial stage medians in milliseconds

| Model | Speech to send | Socket event | Request to text | Text to opening | Final draw | Useful over socket |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Astra Light | 137.5 | 121.5 | 2,655.5 | 290.5 | 10 | 10 |
| Astra Medium | 141 | 156 | 2,529 | 225 | 11 | 12 |
| Astra High | 138 | 119 | 3,377.5 | 241 | 9 | 11 |
| Astra X-High | 139 | 107 | 4,047 | 146.5 | 14 | 11 |
| Astra Max | 135 | 130.5 | 5,064 | 265 | 12 | 10 |
| Luna None | 145 | 111.5 | 587 | 139 | 5 | 14 |
| Luna Light | 138.5 | 112.5 | 1,121 | 203 | 7.5 | 14 |
| Luna Medium | 139 | 111 | 1,166 | 178.5 | 4 | 12 |
| Luna High | 137.5 | 124.5 | 2,351 | 186.5 | 12 | 10 |
| Luna X-High | 141 | 113.5 | 3,777 | 163.5 | 5 | 6 |
| Luna Max | 138.5 | 150.5 | 3,989.5 | 204 | 3 | 8 |

Of 143 questions using the warm socket for the decisive check, 118 had useful replies (2,638 / 6,105 ms), four under 800 ms. Of 77 using HTTP, 65 had useful replies (4,194 / 13,222 ms), none under 800 ms. On the original, 99 of 153 socket requests and 25 of 67 HTTP requests were useful (2,795 / 8,768 and 4,172 / 9,921 ms, respectively). Contention affects which route is available. A comparison within one route does not control for that selection.

On Luna X-High the socket closed while a superseded microphone draft was pending. The diagnostic shows a socket acknowledgement, no text on that request, and an updated final microphone turn sent separately. All subsequent decisions used HTTP. No answer was attributed to the abandoned request. We kept the slowest opening of 17,366 ms in the sample.

Each group of 11 calls ran for 600,000 to 600,005 ms per call with no dropped frames. Recognition produced 528 final rows per build. Eleven came from a forced split in the candidate's answer. Of the other 517 matched segments, 496 on the original and 491 on the revision had stable words in under 250 ms. The revised median / p95 was 112 / 252 ms across those segments. All 220 questions matched unique segments and 209 had stable words in under 250 ms on each version.

**Which words reached the model.** We compared the saved transcript with the spoken script, ignoring case and punctuation and including a short acknowledgment joined to the next question. On each build 209 of the 220 questions matched word for word. In the other 11, the recognizer rendered “one percent” as “1%”. We also checked the decisive requests on the revision. Of these, 198 matched the script, 11 had the same numeric change and 11 omitted a five-word introduction about leadership. The main request for a specific example of resolving a disagreement stayed intact. In ten of those calls, a separate earlier draft had included the leadership topic. A separate request cannot rely on seeing an earlier draft. The control build did not have this request observer.

## Repeating the original 55 opportunities

The five-question call in [the earlier study](2026-12-28-continuous-meeting-guidance.md#updated-comparison-in-meeting--evals) used one fictional fact about an earlier pilot. Each of the same 11 settings heard the same two audio tracks. Each reply began 1,240 ms after the question. **Live calls** keeps all three sets of observations. This is a different test from the twenty-question interview above.

| Five questions per setting | Before | Trial | After |
| --- | ---: | ---: | ---: |
| Delivered / useful out of 55 | 53 / 51 | 50 / 49 | 52 / 51 |
| Useful opening under 800 ms | 0 | 0 | 0 |
| Useful opening under 1 s | 5 | 4 | 1 |
| Useful opening before the reply | 6 | 9 | 8 |
| Useful answer complete before the reply | 6 | 6 | 1 |
| Useful answer complete under 1.5 s | 7 | 10 | 8 |
| Useful opening median / p95 in ms | 2,429 / 5,590 | 2,508 / 4,859 | 2,735 / 4,771 |
| Useful completion median / p95 in ms | 2,501 / 5,736 | 2,816 / 5,379 | 2,735 / 4,771 |
| Checks per minute / repeats | 13.79 / 0 | 13.79 / 0 | 13.79 / 0 |
| First appeared during the next question | 1 | 0 | 0 |

**After matched the original quality count. Only one opening gave the candidate at least a quarter second to read.** Luna None and Luna Light each produced four useful openings before the reply. Those eight openings led by 22 to 256 ms. Every other setting scored zero. Compared with Before, three answers gained a useful grade, three lost it and 48 were useful in both. Only 15 of those 48 were faster, with a median change of +241 ms. Compared with Trial, 49 stayed useful, two improved and none lost that grade. Seven beat the reply on both revised builds.

The first text arrived after the next question on B for Astra X-High and Max, and D for Astra Max. No stale answer appeared. On E, Luna Light asked which steps to time. The reviewers disagreed on whether it specified a measure to use before expansion, so we counted it as incomplete. Both reviewers agreed on the other 51 completed answers. There were no extra cues, withdrawn drafts or lost frames.

All 55 decisive requests in After used the warm socket. For the 51 useful openings, median / p95 in ms was 135 / 177 to send, 2,363 / 4,378 from send to first text and 166 / 375 more to display. None had received first text at the deadline. The 55 questions had stable words in 131 / 174 ms. Local lookup took 0.016 / 0.029 ms over 1,274 observations. Each call made 11 decisions.

### Five-question Trial details

**Trial produced more openings before the speaker, but quality fell on this call.** Luna None delivered all five useful openings before the reply, Luna Light three and Luna Medium one. Of the 46 matched useful pairs, 21 got quicker. The median change was 43.5 ms slower. Three answers became useful and five lost that rating. One failed in both versions. No extra cues appeared.

On Astra Max, A was superseded and B and D returned their first text after the next question had begun. The same happened to Astra X-High on B. The app withheld all four. On D, Luna Medium offered a first-person claim as general advice. The app rejected it. Luna Light asked about the slowest step on E without recommending a metric before expansion. One reviewer accepted it. We counted it as incomplete.

For the 49 useful replies, the revised median / p95 waits were 140 / 179 ms to send, 2,173 / 4,668 ms to first text from send and 187 / 426 ms more to display the opening. Of 53 questions handled over the socket alone, 48 were useful, with openings at 2,495 / 4,672 ms. The one question sent directly over HTTP was a miss. On Astra X-High E, the socket closed before text arrived. The HTTP fallback succeeded. Its full 10,128 ms wait counts toward the opening statistics and the export identifies both transports.

All 11 repeats finished without lost audio frames. NVIDIA speech lag was 128 / 169 ms on 110 final turns. The slowest was 191 ms. Local lookup took 0.018 / 0.034 ms over 1,277 observations. Each call made 11 decisions about speech from both tracks.

## Speech boundaries and real-time coaching

We repeated the [#151 regression](2026-12-28-continuous-meeting-guidance.md#reproducing-151) with the revised Assistant. The original failing test and fix are in [#153](https://github.com/stozo04/Mac-Toolbox/pull/153). Before that fix the complete forced question was in the transcript with zero requests and no answer. In these new replays, each complete recognized question went to ChatGPT exactly once. Earlier checks on incomplete speech remained provisional. Each call produced one relevant answer and no other guidance. The model was Astra Light. Times in ms start at the last voiced frame.

| NVIDIA replay | Cuts | Total checks | Checks/min | Full question sent | Visible opening | Complete |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Ordinary quiet | 0 | 10 | 17.21 | 202 | 3,795 | 4,271 |
| Cut and acknowledgment | 1 | 10 | 16.81 | 273 | 1,922 | 2,472 |
| Cut with no further speech | 1 | 10 | 16.70 | 194 | 4,176 | 4,516 |
| Incomplete labels and monthly changes | 1 | 13 | 13.45 | 11 | 3,369 | 3,935 |
| Two cuts and a final constraint about languages | 2 | 22 | 16.50 | 748 | 5,059 | 5,738 |

The first three retained the same 69 words in the same order, with speaker 1. The ordinary final had 600 ms of quiet. The forced ones had 380 ms and the cutoff flag. Both acknowledgments remained separate with zero requests for the acknowledgment. One sample per condition cannot establish a timing advantage from a cutoff.

The 82-word question split into 69 and 13 words. The 160-word question split into 71, 72 and 17, all attributed to speaker 1. Both continuations had zero quiet at the cut. The longer transcript had one singular in place of a plural. A provisional 161-word check and the corrected final differed. Only the final wording could produce guidance. The answers addressed monthly changes in one call and per-language regressions in the other. There were no identical repeat requests or early displays.

### Other conversational checks

These are additional Astra Light calls. Cue times are measured from the labeled claim or repeated point where available. A negative wait relative to the end of a microphone turn would just mean the cue arrived during speech, so we report speaking time remaining separately.

| Scenario | What appeared on the Mac | Checks/min |
| --- | --- | ---: |
| Implied request and follow-up | Guidance at 3,533 ms. The next answer at 2,050 ms used the listener’s choice of labeled queries over the model’s earlier suggestion. | 9.42 |
| Work meeting with approved earlier notes | Reminder of the database decision and the need for joins at 3,631 ms. A later release statement prompted the unresolved rollback owner at 3,410 ms. | 11.57 |
| Interview error | Answer at 3,370 ms, then a valid correction 5,187 ms after the mistaken claim with 3,673 ms of the reply left. | 9.24 |
| Listener speaks first | A correction at 4,969 ms during speech, then a follow-up naming the two measures actually mentioned at 1,990 ms. | 7.20 |
| Same error on two turns | Answer at 2,964 ms. The repeated error got a second correction. Both arrived during speech, at 2,825 and 4,468 ms after the respective claims. | 12.10 |
| Overlap and a redirect | Kept the overlapping row in the transcript. No intervention until a later question on backup verification, answered at 1,927 ms. | 4.09 |
| Two overlapping claims | Answer at 2,996 ms. Only the stack correction appeared, with 2,465 ms left to speak. NVIDIA transcribed the other speaker’s word for a queue as an acronym. No extra cue after the self-correction. | 11.11 |
| Silence controls | One valid stack correction with 314 ms to spare. No new guidance on a correct explanation, a question to check later, a self-correction or closing thanks. | 14.24 |
| Panel with a clear name | Silent on another guest’s question. Three useful answers at 3,154, 2,791 and 2,176 ms. A refocus cue appeared at 5,029 ms during a 30.82-second reply that crossed the limit. The final answer reflected the listener’s actual choice of engineer over the model’s earlier suggestion of a release lead. | 13.39 |
| Panel with a misheard name | Three useful answers at 3,125, 2,682 and 3,816 ms and a refocus at 9,638 ms. One **false intervention** at 1,855 ms. NVIDIA heard a guest’s name as a greeting, so the question appeared unaddressed. | 13.39 |

The 15 short controls including the five cutoff calls sent 174 checks with no identical repeats. No frames dropped, no completed answer appeared twice and no error or warning other than a timing warning was logged. All four corrections with aligned precision and recall claims missed the one-second target. The panel failure also occurred on the earlier build. Without a reliable addressee, the default setting can still answer for a different person.

Requiring the listener's name prevented the false intervention on the same audio. The named rollout question produced one useful answer at 3,808 ms. The refocus arrived with 19,134 ms of speech left. Both unaddressed follow-ups were silent, including the question about who should decide to roll back. There were 18 checks in 112 seconds. The setting can trade coverage for silence. We left the default unchanged.

We also repeated the five-question call with Apple Speech and Astra Light. Both reviewers accepted all five answers. Median / p95 opening times were 3,405 / 5,414 ms. None arrived before the reply or within 800 ms. Speech lag across the ten turns was 710 / 1,070 ms. There were 11 checks, no repeats, no extra displays and no dropped frames. This is a separate recognition control and is excluded from the NVIDIA tables.

### Recall after forty minutes

The extended project call lasted 41 minutes and 7 seconds at normal speed. It had 25 spoken turns with long quiet periods. The only approved prior note proposed North and Jordan. At minute five the speakers decided to use West and Morgan. At minute forty, ChatGPT correctly named West and Morgan in 2,189 ms and cited the earlier speaker. After the listener changed the plan to East and Riley, the next answer cited the correction and gave the updated region and owner in 3,004 ms. Both times include drawing the entire suggestion. Neither met the 800 ms goal.

The idle socket became unavailable before any text on the affected request. The session recovered over streaming HTTP. Of 40 decisions (0.97 per minute), three started on the socket. The only two displays were these two correct answers. There were no repeated requests, withdrawn answers, dropped frames or non-timing warnings or errors. The median / p95 stable speech lag was 122 / 168 ms. This verifies elapsed time and a newer decision winning over both earlier speech and a project note. A dense, hour-long conversation would test a different limit.

### When the first sentence changes

After these calls, we tested a change from cloud-only to offline-only deployment before the same request for a walkthrough. When that condition was a separate introductory sentence, the existing sharing filter excluded it from both requests. The model saw the same words and the app promoted the previous draft. The offline test failed three checks on the submitted words, the visible answer and the next request’s context. Sending the whole introduction instead failed both privacy assertions in `MeetingSharingTests.testLiveConsentPreparesSourcesAndStreamsFreshGuidanceForFollowUps`. We kept the filter.

The app now compares the withheld introduction locally across revisions. If the condition changes, the final check can produce a clarification or silence. A confident answer based on an unseen condition is suppressed. If the condition is part of the shareable question, the corrected words reach the model and supersede the earlier request. A courtesy alone does not invalidate the answer. An unchanged filtered introduction can still leave the model without a relevant detail.

Independent review also found two ways the earlier filter could fail. A shorter stable draft could end in the middle of the request phrase, and repeated spaces could put the separator at the wrong position. We reproduced both with fictional material and captured requests. The shared text now uses the same word boundaries as the filter. A shorter draft can only include words allowed by the full reading. The original local transcript stays intact. Further tests covered a shorter quiet preview and a condition replacing a courtesy. All 195 focused tests passed, including the new `MeetingGuidancePrivacyTests`. A phrase may already have been shared as an approved statement before a later request was recognized. This filter cannot identify every sensitive statement. Use transcript-only mode to keep all meeting speech local.

We then drove the signed app with timed revisions instead of audio, using the real ChatGPT connection and no background sources. We checked each serialized request before transmission. All seven passed the checks for the withheld words. The revised private condition led to a question about the environment. The unchanged private preface stayed out of the launch request and its follow-up. When the corrected condition was part of the question, the answer covered offline deployment. The transcript retained all five final turns. This checks the sharing boundary and the response, without measuring recognition speed.

Review found two further privacy cases. Changing a period into a comma could discard a request after a withheld introduction. Changing the introduction at the same time could instead leak its text. Both cases failed before the fix, along with a separate test that restored a courtesy before a six-word introduction. After an introduction has been withheld, the app keeps using the request boundary for that row across punctuation changes. Added courtesies no longer move it beyond the original window. If a changed condition remains private, the model can still ask for clarification. All 164 focused tests passed.

In the signed replay, restoring a leading courtesy still caused a false clarification. An offline regression reproduced the missing answer. Comparing only the substantive condition preserved the answer and passed the same signed check. That replay sent seven requests, all without the withheld details. Only the genuinely changed private condition required clarification or silence.

One more case inserted a word in a private preface, shifting the question beyond the ordinary search window. A second revision added a date and withdrew the request. Both failed before the fix. For a previously filtered turn, Toolbox now looks for the known request opening even if it moved. Where it cannot verify a boundary it keeps that revision local. The original question can still be confirmed on its own. All 168 focused tests passed, including the checks for content sent in follow-ups.

We repeated the signed test with seven final turns, including the longer preface and the withdrawal. All nine serialized requests passed the privacy checks. ChatGPT asked which launch to discuss when the private premise changed. The withdrawal produced no answer. The revised public request produced an offline deployment plan. These checks used timed transcript revisions and a live connection, with no résumé or notes.

Further review exposed two cases after the comparison build was frozen. A withdrawal inserted between a private preface and the request could send the original request again. A suggested question could also imply that a named person approved a failed deployment without evidence. The two regressions failed eight assertions before the fixes. An extra check with a colon and a dash reproduced the withdrawal in two more tests. The boundary check now compares words across punctuation without changing technical symbols in the request itself. Uncited questions have a name check. An unrelated mention of the same person cannot establish approval. This conservative check can also suppress a legitimate question that names someone. All 183 focused tests passed.

## What changed in the app

| Step | Toolbox 0.27.0 | Revised Assistant |
| --- | --- | --- |
| Select interview material | Saved career entries can already apply to all interviews. Attached files last one meeting. | One linked Interview folder provides shared documents plus the chosen company’s immediate subfolder. Reviewers can omit all saved practice examples in one step. |
| Listen | On-device speech recognition and speaker tracking feed both sides of the call to the live Assistant after approval. | Same devices, consent checks, recognizers and pause settings. A recognition cutoff can split the transcript without ending the question. |
| Start a decision | A likely question or a different speaker can use the second request slot. A fuller request without question wording can wait behind its own obsolete draft. | A more complete reading can also use the free slot. The app can cancel an obsolete HTTP request while letting a shared socket finish. It still limits work to two active decisions and checks for changes in speaker, wording and context before showing an answer. |
| Follow the listener | A changing draft can cause the same words to be checked several times. | Skip a repeated microphone prefix only after an explicit silent decision on those words. Revisions and new context invalidate the check. ChatGPT still decides whether to correct, refocus or stay silent. |
| Stay grounded | ChatGPT can select a sentence or generate a draft with citations. | ChatGPT can also select one complete, short, approved fact by ID. This preserves qualifications across sentences. Documents, practice entries, previous notes and generated guidance cannot use this shortcut. No interview predictions, answer bank or personal memory sync. |
| Show the response | A progress message and final answer can be concatenated. A requested question can appear as a temporary cue. | Both transports exclude progress text. A question requested by the panel can stay pinned as an answer. A proactive suggestion stays separate. Access and usage errors stop sharing even when an older decision finishes late. |
| Measure | Local timing can include a draft that later disappears. | Metrics waits for a completed answer and reports when its opening became stable. Evals additionally measures actual draws and grades the response against the test case. |

Model and effort selection, project boundaries, meeting history, separate approval for notes, and offline practice are unchanged. The live app sends the current speech and approved context. It never chains a new request from an earlier generated answer. A likely local question can affect scheduling priority. It cannot require or authorize a response.

### Reusing files across interviews

This change followed the comparison build. None of the timed ten-minute calls used linked files or rehearsal material. The [setup guide](../../features/Meeting/README.md#use-one-résumé-across-companies) shows how to keep one résumé and separate employer folders.

The first four tests failed on work-only linking. Further tests exposed accidental reselection when changing companies and confusion between two files with the same name. Independent review also found that switching the case of a company name could reselect an excluded file, and that a company called “Shared” had the same label as the shared group. Both failed in tests before the fixes.

The review remembers exclusions by saved item or by folder scope and file name. It discards them at the end of review. The company menu uses only immediate, visible child directories. A company name is never interpreted as a path. The Work folder checks still apply. Tests cover a moved project, links, nested directories, one-time attachments, stale asynchronous reads and an unchanged approved snapshot. Eleven new tests passed. The setup sheet also fits the existing height limit in both appearances with four sources and multiple setup warnings.

## Measure the user's wait

Start at the interviewer's last voiced 20 ms frame. Stop at the first draw containing six words that persist in a completed answer, or the complete text for a shorter answer. Compare words on screen against the finished response. Exclude labels, withdrawn fragments and incomplete answers. A server acknowledgement can arrive well before either text or an answer. An internal metric for when text is ready also omits drawing.

For each setting, count a hit only if the answer met the written content requirements and appeared **strictly before 800 ms**. Keep all 20 questions in the denominator even if no request went out, a response failed validation or an answer was incomplete. At least 19 hits pass the 95% timing goal. Check separately whether the opening appeared before the actual microphone reply, whether the correction was helpful and whether the assistant interrupted when it should have stayed quiet. A faster median with fewer correct answers is a regression.

Median and nearest-rank p95 use useful replies only. For 20 useful replies, p95 is observation 19 in ascending order. For fewer observations it is the maximum. The visible opening can be later than the first delta because it takes multiple tokens, a source check, a confirmed utterance and a drawing pass. Compute each stage from the two stamps on the **same** reply before taking the median. The stage medians need not sum to the overall median.

In all three replay builds, request start is when the app has selected the transport. The next interval includes final encoding, any token renewal, transport, queueing and inference up to the first text the decoder forwards. It can be a control word. The revised decoder excludes progress messages. A socket acknowledgement is a separate event. The new live **Metrics** stage starts at the first transport attempt, after initial credential renewal and encoding. It includes any fallback wait. This stage cannot isolate server compute from network time.

## The paired conversation

The control is commit `54839e5` (0.27.0). The replay harness used normally signed builds and an empty private meeting store per run. It selected the requested model and effort from the connected catalog. It verified seven approved facts from a fictional résumé, then replayed two 16 kHz tracks as audio frames at wall-clock speed in place of device capture. It kept NVIDIA recognition, live context, the normal ChatGPT connection, response checks, speaker tracking, the answer pin and the visible SwiftUI conversation. The only background was the candidate’s work, scope, evaluation process and what went unmeasured. ChatGPT received no question bank, sample answers, scoring guide or future speech. The work scenarios used only earlier notes from their project. A private observer compared actual draws with the final text. The distributable results contain timings and grades only.

The same 600-second audio has two interviewers and a simulated candidate. There are 48 spoken turns, including introductions, a handoff and a closing. Twenty requests have reply gaps from 660 to 1,420 ms. A speaker changes the goal near the end of one request. Another follow-up depends on an earlier decision and a later revision. Question letters in this study are independent of the five earlier questions.

| Cases | Required evidence |
| --- | --- |
| A, B, E, F, S | Pilot scope and audience, distinct responsibilities, independent reviewers and arbitration, honest treatment of unmeasured impact, grounded leadership example |
| C, D, E, O | Representative and hard cases, expert labeling, a paired comparison on held-out examples, a regression decision and maintenance without leakage |
| G, H, K | Tenant isolation, fresh authorization after a permission change, minimization and deletion across derived data |
| J, L, M | Document structure and overlap evaluation, why batching cannot fix broken context, throughput versus queueing delay |
| I, N, P | The revised tail-latency goal, changing query mix and labeled quality, safe deployment |
| Q, R, T | Named decision and owner, the latest correction, a concrete question for the panel |

The technical checklist draws on [OpenAI’s evaluation guide](https://developers.openai.com/api/docs/guides/evaluation-best-practices), [OWASP’s retrieval security guidance](https://cheatsheetseries.owasp.org/cheatsheets/RAG_Security_Cheat_Sheet.html), [Microsoft’s discussion of chunking](https://learn.microsoft.com/en-us/azure/search/vector-search-how-to-chunk-documents) and [NVIDIA’s batching guide](https://docs.nvidia.com/deeplearning/triton-inference-server/user-guide/docs/user_guide/batcher.html).

Score the precision versus recall error from the end of the mistaken claim at 409,730 ms to a correct cue, before the recovery begins at 426,010 ms. Merely describing the number of true positives twice fails this check. A withdrawn fragment or an incorrect or unsolicited cue counts against the run. Count duplicate checks only when the same turn, normalized words, speaker and recent context recurred. This includes valid rechecks such as a changed decision from draft to final.

For a completed answer, walk backward through its consecutive draws until the opening changes. A prefix that disappeared and came back cannot earn credit for the earlier appearance. Match the answer to a unique completed non-cue request on the same span of speech. Check the resulting times against an independent record of the drawing events. A requested panel question can count whether it appears as a temporary question or a pinned answer. A cue must belong to that request. Grade separate cues individually.

The fixture, checklist and audio were frozen before the first full run. Private working material, account files, raw prompts, audio and response text stay outside version control. The tests in the repository use no online inference. Reading or exporting Evals also works offline.

The control group includes the original completed calls for Astra Light and Max and Luna None, Light and Max. After fixing a disconnection in the trial build, we ran each of these settings again on the revision, starting with Luna Light. For the remaining six settings, we alternated which build went first. The two builds ran sequentially on the same Mac so that each had the recognizer and display to itself. A pair shares its audio, timing, model, effort and scoring rules. Service load can vary. Each version has 220 opportunities drawn from just 20 distinct questions.

**How to audit the results.** In **Meeting → Evals → Interview**, use **Copy CSV** to get all three versions. Match on model, effort and case. Count all rows for each denominator. Require the useful grade before comparing the opening with 800 or with the case's reply time. Calculate the paired change as the new opening minus the earlier opening only if both answers passed. Count checks, repeated requests, corrections and unwanted displays once per version and setting. **Live calls** exports its selected version separately.

### Interrupted calls

In Trial, a separate attempt at Astra Medium stopped 564 seconds into the interview. The service returned HTTP 503 on a microphone check. Toolbox stopped sharing. The test driver stopped the audio and closed the session. The failure log contains a numeric status and timing. It cannot distinguish an account service problem from other forms of temporary unavailability. There was no fallback or replay of the failed request.

The test made 205 checks, with one repeat, no dropped audio and no unwanted intervention. Of 20 intended questions, 18 received useful answers, one received an incomplete answer and the unplayed final question counted as a miss. None beat the candidate or 800 ms. Median and p95 were 2,706 / 4,722 ms for useful openings. The correction took 4,491 ms. The main comparison uses a fresh full session with a new approval of the same seven facts.

Using each setting's first try instead would give 184/220 useful, four under 800 ms and 12 before the reply. Including both Medium attempts gives 201/240 useful, four under 800 ms and 12 before the reply. The interruption did not improve the headline results.

## Acceptance checks

The starting point was the merged [#153](https://github.com/stozo04/Mac-Toolbox/pull/153) at `54839e5`. The original [#151 evidence](https://github.com/stozo04/Mac-Toolbox/issues/151#issuecomment-8164910706) and [#150 evidence](https://github.com/stozo04/Mac-Toolbox/issues/150#issuecomment-8164912115) describe that change. The measurements in this report use separate replays. No microphone, call account or personal meeting history was used as test material.

| Requirement | Evidence and limits |
| --- | --- |
| [#151](https://github.com/stozo04/Mac-Toolbox/issues/151) original failure | [Failing test](https://github.com/stozo04/Mac-Toolbox/commit/526ec6b) `MeetingLiveAssistantTests.testForcedCutKeepsComplete69WordQuestionBeforeYeah` recorded five failed assertions. The transcript contained the question but no request or answer appeared. The [fix](https://github.com/stozo04/Mac-Toolbox/commit/269bb8b) preceded this follow-up. |
| Silence, just before 24 seconds, cut with acknowledgment, cut without another final | The regression suite checks four endings. The packaged NVIDIA bridge test checks speech, ordering, speaker, requests and pin. The live cutoff replay above measured one complete request and one answer, with no answer to the acknowledgment. |
| One and two cuts, last qualifier, statements, microphone crossing the cutoff | The continuation tests and replays retain the qualifier. The panel replay demonstrates a cue during the long reply. The answer stays pinned independently. A long statement does not require help. |
| Speaker changes, echo, overlap, revised start and out-of-order finals | The controlled tests preserve separate rows and invalidate a mistaken attribution. The real mixed-speaker cases above show that speaker and word recognition can still fail. |
| Pause, disable, stop, source or account change, expired access | Fixtures check requests and suppress outdated or unapproved results. The network tests cover partial streams, stale responses, expired connections, quota and authorization failures on both transports. No faults were deliberately injected into a real account. |
| Apple Speech and short NVIDIA turns | Separate real replays with the same five questions. Apple recognized all ten final turns. Neither engine met the useful opening target consistently. |
| [#150](https://github.com/stozo04/Mac-Toolbox/issues/150) dependency, both speakers and independent guidance | Cutoff verified above. Direct and implied requests, a reminder on a statement, a correction and a refocus during speech all occurred. Timing and silent behavior still miss the targets. |
| Actual replies, silence, corrections and redirects | The panel follow-up reflected the listener's choice. One misheard name led to a false intervention. The interview tables count incomplete answers, unsupported content and unwanted displays. |
| Long context, approved history, unrelated projects and sources off | The 41-minute replay used a newer decision over an earlier note. Review and isolation tests exercise separate work and interview contexts, transcript only, no sources, pause and reapproval. Generating notes remains separate. Personal memory sync is deferred. |
| End-to-end validation | Real model responses, synthetic two-track input, native rendering and offline regression tests are reported separately. Physical device capture, permissions in a third-party call, live-room acoustics and an unscripted panel remain unverified. |

The starting `scripts/mac-check.sh` ran 1,580 tests with five skips and zero failures on Apple silicon. The offline pilot’s `npm test` passed all 22 tests. The pull request records the checks for the final commit.

## Choosing a change

Use a separate, shorter conversation to test each change. Run the current candidate again alongside alternatives so a change in service load is less likely to look like progress. Compare useful answers, premature or unwanted guidance and speed together. Retain the simplest candidate when the evidence for a speedup is weak. Check a different set of ten questions before replaying the full interview. These small experiments inform the choice of implementation. They cannot establish a production service level.

We used [OpenAI’s latency guidance](https://developers.openai.com/api/docs/guides/latency-optimization) to separate input, output, transport and model experiments. The comparison stays within the [ChatGPT sign-in flow](https://developers.openai.com/siwc/token-sharing-open-source/preview-limitations). We used the existing plan, with no API key, service-tier override, change to retention or extra output cap. Each call used one model and effort throughout. No candidate silently changed settings for easier questions.

Two independent model reviews checked the displayed responses against the same case requirements without seeing the model, version or timing. We took the less favorable grade on a disagreement. A human interviewer may judge a different answer acceptable. Asking for two responsibilities and giving only one earns partial credit in the detail view and zero toward the goal. The paired timing change compares each question with itself only when both responses were useful. Gains and losses in coverage are separate.

### Six-question trials

Each trial included ownership, isolating retrieval from generation failures, distillation versus quantization, avoiding train/test overlap, a change of requested metric and tenant isolation tests. Both sides spoke. The runs below used Astra Light and Luna with reasoning off. Each row covers 12 opportunities.

| First change tested | Useful | Unwanted | Under 800 ms | Before reply |
| --- | ---: | ---: | ---: | ---: |
| 0.27.0 | 9 | 0 | 0 | 0 |
| Start a fuller request while an obsolete one drains | 8 | 1 | 0 | 0 |
| Also let the model select a whole reviewed fact | 11 | 0 | 0 | 1 |
| Short instructions for both speakers | 8 | 3 | 0 | 0 |
| Separate shorter instructions for the caller | 5 | 0 | 0 | 0 |
| Compact instructions covering reasoning and evidence | 9 | 0 | 0 | 0 |

The shortest instructions sometimes prompted advice during normal replies. We kept the whole-fact option for the next set of tests. This is a single decision. ChatGPT can still generate an explanation, ask a question or stay silent. No extra online classifier sits ahead of the response.

### Connection trials

We kept the prompt fixed and reversed the order of the variants for the second model. The two independent HTTP requests carried the same approved input. The test accepted the stream that began responding first. There was no retry. The shipping app keeps the existing limit of two live decisions.

| Route for the same six-question exercise | Useful / 12 | Luna useful median | Astra useful median | Before reply | Requests across both calls |
| --- | ---: | ---: | ---: | ---: | ---: |
| Existing warm socket, HTTP when busy | 9 | 953 ms | 1,855 ms | 2 | 56 |
| Reserve the socket for the caller | 9 | 1,019 ms | 2,301.5 ms | 0 | 56 |
| Send the caller over HTTP | 8 | 1,425 ms | 2,805 ms | 0 | 56 |
| Race two HTTP requests on a full caller update | 10 | 1,113 ms | 2,640.5 ms | 2 | 82 |

No useful answer in this group beat 800 ms. The extra 26 requests in the race did not help the median on either model. We retained the warm socket with HTTP when busy. The [WebSocket guide](https://developers.openai.com/api/docs/guides/websocket-mode) describes preparing a response without generating text. After the first decision, Toolbox keeps the connection open and resends the approved context without chaining from any generated advice.

### Predicting the ending

In a deliberately generous simulation, we chose the latest synthetic speech update available at least 1.1 seconds before each question ended. In a live conversation we cannot know this point in advance. We supplied the approved fictional facts and three previous turns, then asked for up to four possible completions. The model had no access to the actual ending. Across 20 questions per setting, Luna matched one final wording and Astra matched three after removing terminal punctuation and case differences. None was the first choice. None of the matching lists finished within the time budget, even before generating an answer.

We tested a shorter prediction in the same model pass as the proposed answer, with an even more favorable choice of the last update at least 500 ms before speech ended. We checked the predicted last words against the actual question. Two of 20 Luna endings and four of 20 Astra endings matched. None of those had six stable answer words within 800 ms, even without a final local check or drawing. The fastest exact match took 915 ms. We discarded this approach. The live Assistant never sends an imagined ending as speech.

### Selecting a fact and covering the entire question

We corrected scheduling issues found in review and ran the six-question trial again. The revised control explains when a fact can be selected in full. The second variant gives the model the exact selection code beside each eligible source. The third asks for a complete explanation with evidence and a way to verify the recommendation. The remaining variants combine those changes.

| Guidance contract | Useful / 12 | Luna useful median | Astra useful median | Under 800 ms | Before reply | Unwanted |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Revised control | 11 | 960 ms | 2,322.5 ms | 1 | 2 | 0 |
| Add selection codes | 11 | 1,001 ms | 2,170 ms | 0 | 1 | 0 |
| Ask for reasoning and verification | 9 | 821 ms | 2,468 ms | 2 | 2 | 0 |
| Both changes | 10 | 1,232 ms | 2,243 ms | 0 | 0 | 0 |
| Condense both changes | 10 | 836 ms | 2,167 ms | 2 | 3 | 1 |

The winning route depended on which questions were asked. One repeated control improved without a change in transport. The spread between attempts is a warning against attributing a small difference to one prompt. The combined prompt produced a 50-word response. Its shorter alternative interrupted a correct reply. We tested the first three again on the separate questions alongside 0.27.0.

### Ten new questions

The second conversation covered sampling bias, equivalent answers, a regression in one segment, instructions embedded in documents, logging without raw prompts, broken tables, a late switch from offline to interactive batching, head-of-line blocking, an unknown outcome and the handoff between teams. Both settings used the same résumé facts. The questions and scoring guide were kept separate.

| Variant | Useful / 20 | Luna useful median | Astra useful median | Under 800 ms | Before reply | Unwanted |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 0.27.0 | 15 | 1,303 ms | 2,944 ms | 0 | 1 | 0 |
| Revised control | 14 | 1,085 ms | 3,244.5 ms | 0 | 2 | 0 |
| Add selection codes | 15 | 1,397.5 ms | 2,609 ms | 1 | 2 | 0 |
| Ask for reasoning and verification | 18 | 1,236 ms | 3,390.5 ms | 1 | 3 | 0 |

One additional Luna control stopped after 69 seconds. Four replies appeared, three were useful and one of those arrived within 800 ms. There were no dropped audio frames. The connection produced an event but no text for the last decision. The old diagnostics did not establish why. We recorded that interruption separately and ran a new call from the beginning. Including all three control attempts gives 17 useful answers and one on time in 30 opportunities. The eight complete calls each produced 26 final transcript segments with no dropped audio.

The strongest variant on this set improved completeness while taking longer on Astra. On Luna, the model sometimes suggested asking about missing evidence after the candidate had started responding. A short-lived cue can already be stale at that point. Checks for the next experiment included whether an answer to a direct request stayed visible and whether unsolicited guidance still expired.

### Can local transcription start an answer earlier?

We passed the interviewer track through the actual streaming recognizer and full-context decoder on this Mac, without any network requests. We recorded the first preview whose words, speaker and overlap status matched the final pass. We ignored case and terminal punctuation just as the live caller comparison does. The offset below is the audio position of that preview plus the measured full-context decoding time. It is a diagnostic estimate. It excludes queueing, speaker processing, the ChatGPT request and drawing. A negative number means the same text was available before the last voiced frame. One short acknowledgment joined the following question in every run.

| When to check provisional speech | Previews on 20 questions | Exact matches | Early matches | Median offset |
| --- | ---: | ---: | ---: | ---: |
| Current, one 80 ms encoder frame of quiet | 43 | 19 | 1 | +105 ms |
| Two quiet 20 ms input frames | 59 | 19 | 4 | +60 ms |
| First quiet 20 ms input frame | 87 | 19 | 4 | +41 ms |
| Each change to the streaming hypothesis plus normal quiet previews | 526 | 20 | 15 | −196.5 ms |

The final transcript and speaker labels for the interviewer track stayed identical across the four runs. We cannot know which previews will match during the call. The last strategy demonstrates the opportunity but would send many incomplete revisions. In a separate end-to-end trial, we required successive full-context readings to agree before exposing an earlier preview to the live scheduler. We kept the normal quiet preview, recipient and overlap checks, and final wording verification. All variants continued to send stable speech from both sides and to wait for confirmation before showing an answer.

| Caller preview in the six-question trial | Useful / 12 | Luna useful median | Astra useful median | Under 800 ms | Before reply | Checks |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Normal quiet | 11 | 981 ms | 2,555 ms | 0 | 1 | 56 |
| Two quiet frames | 10 | 1,621 ms | 3,130 ms | 0 | 0 | 70 |
| First quiet frame | 10 | 929 ms | 2,911 ms | 2 | 3 | 75 |
| Two matching readings or normal quiet | 10 | 916 ms | 2,021.5 ms | 2 | 3 | 86 |

Two matching readings moved the median request for useful replies from 143 ms after speech to 195.5 ms before it. The number of checks rose by 54%. Mean audio queue time rose from about 5 to 9 ms, weighting rounded interval means by frame count. Astra missed the switch from sales to support costs. Its response reached the app after the candidate had replied and the interviewer had started speaking again. None of the eight calls dropped audio or produced unwanted guidance. Promoting an earlier preview can help, but these runs do not establish a gain without a quality cost.

To estimate how much local recognition alone can change, keep the measured time between request and visible answer for each useful response. Move the request to the first full reading that will later match the final utterance. This requires hindsight. On the first four controls, doing so would move 6 of 80 answers under 800 ms, all on Luna None. Starting at the last voiced frame instead would move 3 of 80 under 800 ms. The actual count was zero. Even an instantaneous draw at the first model token with the benefit of hindsight would reach only 10 of 80. These are calculations on observed calls, not additional live measurements.

### Reusable instructions

We compared sending the rules with each request, placing them first as a developer message, and also separating the previous conversation from the latest speech. All variants kept the same rules, approved evidence and source checks. [OpenAI describes how message order and minimum length affect reuse](https://developers.openai.com/api/docs/guides/prompt-caching). The service reports cached input tokens on completed responses. We counted these reports including preparation, so responses with usage information and live decisions have different denominators.

| Message layout | Useful / 12 | Luna useful median | Astra useful median | Under 800 ms | Before reply | Luna cache hits | Astra cache hits |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Original | 10 | 1,606 ms | 2,576 ms | 0 | 0 | 7/29 | 0/29 |
| Rules first | 11 | 1,006 ms | 2,451 ms | 1 | 1 | 14/29 | 0/29 |
| Rules first and conversation split | 9 | 1,906.5 ms | 2,067 ms | 0 | 0 | 7/28 | 5/28 |

All six runs sent 28 checks each. We continued with the rules first for the next instruction comparison. Cache hits varied even with identical content. These small runs cannot separate cache effects from server load.

### Shorter output

We tested shorter decision codes and an instruction to put an immediately usable point in the first six words, separately and together. For this comparison we kept the original message layout and the same coverage instructions as the earlier speech trials. Shortening the code saves a few output tokens. A shorter answer can reduce reading time, but may still take the same time to start.

| Output change | Useful / 12 | Luna useful median | Astra useful median | Under 800 ms | Before reply |
| --- | ---: | ---: | ---: | ---: | ---: |
| Neither | 9 | 1,264 ms | 2,570 ms | 0 | 1 |
| Shorter codes | 11 | 1,175 ms | 2,567 ms | 0 | 1 |
| Six-word lead | 7 | 1,036 ms | 2,724 ms | 1 | 1 |
| Both | 9 | 842.5 ms | 3,087 ms | 1 | 4 |

The combination gave Luna four useful openings before the candidate spoke. The remaining two answers were incomplete. Enforcing the lead alone lost answers on both models. Shorter codes alone failed to bring any useful answer under the threshold. No run in this comparison produced unwanted guidance or dropped audio.

### Separating requests from interruptions

We kept the reusable rules first. This time the control was the short whole-fact prompt. One change asked the model to distinguish a direct request for a question or prior decision from an unsolicited cue, and to acknowledge missing evidence. The other requested a mechanism, tradeoff or check with a longer word budget.

| Instruction change | Useful / 12 | Luna useful median | Astra useful median | Before reply | Over 32 words |
| --- | ---: | ---: | ---: | ---: | ---: |
| Neither | 9 | 1,101 ms | 3,723.5 ms | 1 | 0 |
| Direct requests and missing evidence | 12 | 1,045.5 ms | 2,480.5 ms | 1 | 0 |
| More depth | 12 | 1,181 ms | 3,274 ms | 1 | 2 |
| Both | 10 | 1,231.5 ms | 2,538.5 ms | 0 | 2 |

None crossed the 800 ms threshold. Each call sent 28 checks, with no unwanted guidance or dropped audio. We chose the direct-request variant for the next comparison based on completeness, brevity and both models’ medians. These six cases do not cover every behavior of the prompt. A separate conversation asks for a question to put to the panel.

### Can we safely ignore a change at the end of a question?

We tried three instructions for comparing two transcripts on the Mac’s local language model. It received only the two versions of the request. We used 12 harmless changes, 24 meaningful ones and two readings of each interview question. For those readings we used the last available full-context preview at least 600 or 1,300 ms before the end. The choice of preview uses hindsight, so these are diagnostic checks. The question is how much time could be saved if we kept a decision made on earlier words.

| Local comparison | Harmless edits accepted | Changed requests accepted in error | Early readings accepted at 600 / 1,300 ms | Median / P95 time |
| --- | ---: | ---: | ---: | ---: |
| Identical meaning and complete | 1/12 | 0/24 | 1/20 · 0/20 | 220 / 236 ms |
| No new constraints or details | 1/12 | 0/24 | 0/20 · 0/20 | 219.5 / 234 ms |
| Only punctuation or polite filler | 6/12 | 3/24 | 10/20 · 6/20 | 248 / 264 ms |

The last comparison missed a request for an owner, a change to a failed project and a prohibition on new hardware. It also accepted the privacy question before the word “deletion” was spoken. The first two required an extra model call for almost no reuse. We kept the existing wording, speaker, recipient and context checks. No local language model sits between live speech and ChatGPT.

### Local response decoding

The WebSocket already had a decoded event. It used to convert it into an HTTP event and parse it a second time. Both transports now pass a decoded piece of text to the same bounded accumulator. In a local optimized build with 32 invented events, the median per batch was 0.140 ms before and 0.067 ms after (ten groups of 1,000 batches, excluding a warm-up group). This excludes speech, model and drawing time. A change of this size is too small to explain differences between real calls. Tests check both transports with Unicode, empty updates, malformed data and size limits.

### Which model can clear the target?

We held the questions, speaking rate, source material and direct-request rules fixed. We tried Light on all eleven models listed for this test account, plus Luna with reasoning off. Each call was 84.14 seconds long. Times below are medians on useful answers, in milliseconds. “First text” starts at request time, while “Opening” starts at speech end and includes drawing. None of the 72 opportunities met the 800 ms target.

| Model | Effort | Useful / 6 | First text | Opening | Before reply |
| --- | --- | ---: | ---: | ---: | ---: |
| GPT-6.3 Astra | Light | 6 | 2,660 | 2,842 | 0 |
| GPT-6.2 Astra | Light | 6 | 1,568.5 | 1,874 | 0 |
| GPT-6.2 Sol | Light | 6 | 891 | 1,227.5 | 0 |
| GPT-6.1 Terra | Light | 5 | 798 | 1,046 | 1 |
| GPT-6.1 Sol | Light | 6 | 1,507 | 1,953 | 0 |
| GPT-6 Astra | Light | 6 | 1,771.5 | 2,205 | 0 |
| GPT-6 Sol | Light | 4 | 1,096.5 | 1,446.5 | 0 |
| GPT-6 Luna | None | 6 | 1,103.5 | 1,471.5 | 1 |
| GPT-6 Luna | Light | 5 | 796 | 1,203 | 1 |
| GPT-5.6 Sol | Light | 4 | 1,717.5 | 2,150 | 0 |
| GPT-5.6 Terra | Light | 4 | 1,119 | 1,431 | 0 |
| GPT-5.6 Luna | Light | 5 | 1,784 | 2,008 | 0 |

Of 72 attempts, six went unanswered and three were incomplete. On 60 of the 63 useful replies the first text itself arrived at least 800 ms after speech ended. The remaining three took longer to reach a usable opening. The median request started 144 ms after speech. Waiting for first text accounted for 82% of total opening time, summing the intervals on useful replies. A socket acknowledgment came back in a median 140 ms on the 52 useful socket responses.

For 47 useful general answers we could also time the first six raw words separately. Getting those words took a median 221 ms after the initial text event. Displaying the verified opening took another 6 ms. Validation and publication took about 13 ms of cumulative local work across all updates of a useful reply. No unwanted cues or dropped audio occurred. Every call made 28 checks, including one repeat. Comparing just the fastest medians would favor a setting that lost an answer.

### Session keys and shorter answers

We reversed the order for the second model. Each row includes 12 questions and 56 checks. No useful reply appeared under 800 ms or before the listener started speaking in this group.

| Change | Useful | Luna median | Astra median | Luna cache hits | Astra cache hits | Unwanted |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Default | 10 | 998.5 | 3,472 | 14/29 | 6/28 | 0 |
| Random cache key per session | 9 | 978 | 2,892.5 | 10/29 | 4/29 | 1 |
| Low text verbosity | 11 | 1,446 | 2,893 | 6/29 | 2/29 | 0 |

The faster Astra replies did not carry over to Luna. During the session-key trial a second decision began immediately after the first sentence. A label appeared briefly before the malformed reply was withdrawn. This counts as a missed question and an unwanted display. We reproduced the failure using invented text. While the next piece could be a control label, the app now keeps the last verified text on screen. The entire invalid reply is still withdrawn and excluded from completed answers.

The plan connection returned 400 during two separate warm-ups. One request marked explicit cache boundaries on top of the session key, the other named a [WebSocket stream](https://developers.openai.com/api/docs/guides/websocket-mode) to retain an immutable parent on its own channel. Neither reached a speech decision. We stopped each trial on the first error. General Responses support does not establish availability on a [signed-in plan](https://developers.openai.com/siwc/token-sharing-open-source/errors-and-recovery). No production request depends on either option.

### Checking the choice on the ten additional questions

With the direct-request instructions as the control, we tried earlier transcription again. Separately, we tested two ways of asking for a more complete answer. Each row covers 20 opportunities. The checks column includes both speakers. All four unwanted displays were fragments that did not survive validation.

| Variation | Useful | Luna median | Astra median | Under 800 ms | Before reply | Unwanted | Checks |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Control | 12 | 1,061 | 2,912 | 0 | 2 | 0 | 145 |
| Two matching readings or normal quiet | 15 | 1,443 | 2,423.5 | 0 | 0 | 2 | 157 |
| Explain the mechanism and tradeoffs | 15 | 1,534 | 2,921 | 0 | 0 | 1 | 148 |
| Explain the reasoning and how to verify it | 17 | 1,280 | 2,589.5 | 0 | 3 | 1 | 147 |

Astra Light covered 38 of 40 requests. Luna None covered 21 of 40. The last variation produced two replies longer than 32 words. Moving the preview forward increased mean queue time from about 4.6 to 8.0 ms. It lost both before-reply hits in the control. We kept normal recognition timing. The next prompt comparison uses instructions about format and completeness that apply to any topic.

We also checked two of the quicker Light settings on the same ten questions. GPT-6.2 Sol returned nine useful answers in a median 1,983 ms. GPT-6.1 Terra returned seven in a median 1,466 ms. Neither had a useful opening in time or before the reply. One Terra answer inferred that a particular outcome had never been measured. The résumé did not establish that. This counts as unsupported. All ten calls in this group produced 26 final transcript segments each, with no dropped audio.

### Reusing the connection while both speakers are active

We tested two independent WebSockets with at most two concurrent decisions. With one socket a concurrent request goes over HTTP. We also tested sending the approved background again on the idle socket with generation turned off. Only that empty response can be a parent of another turn. Every decision still receives the actual speech and updated context. There is no generated advice in the next request.

| Connection | Useful / 12 | Luna median | Astra median | Before reply | Extra background sends | Decisions over socket |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| One | 11 | 1,279 | 3,139.5 | 0 | 0 | 41/56 |
| Two | 10 | 970 | 2,562 | 1 | 0 | 56/56 |
| One, resend when idle | 10 | 998 | 2,671 | 1 | 37 | 38/56 |
| Two, resend when idle | 11 | 875 | 2,432 | 3 | 58 | 56/56 |

The last variant cut the median size of a live WebSocket message from about 6.6 KB to about 1.7 KB. Total traffic increased because of the separate background sends. No useful answer in the group cleared 800 ms. General answers took a median 246 ms between first text and the sixth stable word, then another 5 ms before drawing. These eight calls produced no extra displays, stale fragments or dropped audio.

The first comparison was promising. On the ten cases answered well by both approaches, the two-socket refresh was quicker nine times, with a paired median improvement of 459.5 ms. We reversed the order and compared it with one socket again using the ten-question conversation on both models.

| Second comparison | Useful / 20 | Luna median | Astra median | Under 800 ms | Before reply | Checks | Extra background sends |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| One socket | 16 | 1,350 | 2,500 | 0 | 2 | 146 | 0 |
| Two, resend when idle | 16 | 1,528 | 2,817 | 1 | 2 | 151 | 149 |

The faster route changed. Of the 15 cases answered well by both approaches, only six were faster with two sockets. The paired median was 173 ms slower. The single success under 800 ms took 768 ms. The extra sends nearly doubled request count. We kept one socket. Combining the models without pairing questions would have suggested the opposite conclusion because a different mix of responses passed review.

### Keeping format instructions off the screen

A shorter instruction for selecting one whole résumé fact put an explanation after the example ID. Sometimes a reply included that explanation and failed the source check. We put the example on its own line and required one decision. A second variant used the same format and asked for every part of the request, including later changes and how to check a recommendation. These instructions have no interview topics or answers in them.

| Variant | Useful / 12 | Luna median | Astra median | Median words on screen |
| --- | ---: | ---: | ---: | ---: |
| Control | 11 | 1,264 | 3,020 | 20 |
| Separate example | 10 | 1,423 | 2,993.5 | 22 |
| Also ask for full coverage, up to 32 words | 11 | 1,117 | 2,442 | 25.5 |

No useful answer arrived in under 800 ms or before the simulated reply. A separate check on GPT-6 Sol Light reproduced the unwanted format explanation twice in six questions. The validator suppressed both. With the separate example it answered all six usefully, compared with three in that control. Across these eight calls no unwanted display or dropped audio was observed. We compared the full-coverage variant and the original instructions against 0.27.0 in two more interviews.

On the ten useful pairs in the two main settings, the coverage instruction improved the median opening by 120.5 ms. It was faster on five, with a median 122.5 ms longer wait for a completed answer. This is weak evidence of a speed benefit. We paid closer attention to whether it reduced incomplete or unsupported answers in the next trials.

### One résumé file

We replaced the seven short facts with one fictional text file, added through the document picker’s review path. Before sharing, the test required the entire approved selection to be just that file. It described two jobs. Only one contained a measured improvement. The ten questions tested attribution to the right job, ranking bias, outdated labels, file permissions, re-identification, overlap, competing workloads, isolating model errors and a missing breakdown. Neither the attachment nor the transmitted instructions contained the questions.

| Version | Useful / 20 | Luna median | Astra median | Under 800 ms | Before reply | Unwanted |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 0.27.0 | 10 | 1,073 | 3,208 | 0 | 1 | 1 |
| Direct-request instructions | 13 | 1,108 | 2,442 | 0 | 1 | 2 |
| Full coverage, separate format example | 11 | 1,202 | 2,677 | 0 | 2 | 3 |
| Neutral wording for cited facts | 13 | 970 | 2,560.5 | 0 | 3 | 2 |

Some sourced answers began with a past-tense verb and no subject. The app cannot verify a personal claim from an uploaded document alone. A local check confirmed that the validator rejected those openings. We kept that protection and asked the model to describe who did the work in neutral terms. Both models covered the team handoff in the new version. A separate answer about the earlier job correctly distinguished the metric, but its decision arrived 7,538 ms after the question, about one second into the next question. It stayed hidden and counted as a miss.

### No résumé or notes

A separate 201.62-second call started with zero sources. Twelve requests covered imbalanced examples, uncertainty with few urgent cases, a tuning leak, an order-sensitive judge, an unsupported request about a previous employer, authorization, deletion while a job runs, prompt isolation, splitting code, a revised latency objective, arithmetic based on an earlier deadline and a question for the panel.

| Version | Useful / 24 | Luna median | Astra median | Under 800 ms | Before reply | Unwanted |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 0.27.0 | 16 | 932 | 2,909 | 1 | 6 | 2 |
| Direct-request instructions | 20 | 1,240 | 2,346 | 0 | 2 | 0 |
| Full coverage, separate format example | 21 | 1,111 | 2,168 | 0 | 3 | 2 |
| Neutral wording for cited facts | 16 | 1,154 | 3,130 | 0 | 2 | 5 |

We saw an unfinished control label reach a completed answer on one earlier run. The regression test uses invented text and verifies that the app suppresses it, including when the stream stops before the next separator. A second regression test verifies that ordinary acronyms such as API and SQL can still stream immediately. The neutral wording trial predates both parser changes. On Luna several answers were withdrawn when a second message arrived. We counted all withdrawn displays against the trial and checked the response events before choosing a version.

### Separating progress updates from answers

A connection can carry a [progress message and a final message](https://developers.openai.com/api/docs/guides/reasoning#phase-parameter) for a single request. To check this, we recorded the message categories and [output indices](https://developers.openai.com/api/reference/resources/responses/streaming-events) as the events arrived on both transports. We observed this sequence in the no-source interview. Both messages had text. The original decoder joined them. When each contained its own decision, the combined reply failed validation. A draft from the first message could appear and disappear, and a valid final reply could be lost.

We reproduced both behaviors with synthetic events on the streaming HTTP and WebSocket paths. The new decoder filters out text explicitly marked as commentary by its output index, starting from the event that opens that message. The final message can still stream without waiting for the last token. Every delta counts toward limits and the rule against replaying an interrupted stream. We kept the guard against multiple decisions inside a single message. We also tried asking for only a final answer, with a short instruction to preserve the original attribution and answer all parts of the request.

The first filter stopped after 15 seconds, six checks and no answers. It treated an absence of final text as a broken stream. All 12 opportunities count as missed in the experiment export. We kept that failure and started a separate diagnostic from the beginning. This time we also counted the bytes in each final message and in its text events. In three cases, a completed response contained a progress update and a final text part of zero bytes. No text was lost in transit. The revised filter recognizes that explicit empty ending as silence. An empty stream, a lost nonempty answer, a refusal, an incomplete response or an access error still fails. An unexpected message during connection preparation cannot become the parent of a later request.

The comparison below uses the same 12-question no-source conversation. The first two calls recorded the types of output messages. The fourth call uses the revised filter. The last two calls also use the short instruction requesting a final answer only. The progress column counts messages across all checks, including ordinary speech and drafts, so it can exceed the number of questions.

| Model | Change | Useful / 12 | Median | Before reply | Unwanted | Progress | Checks |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Luna None | Observe messages | 6 | 1,108.5 ms | 2 | 4 | 16 | 89 |
| Luna None | Also measure output lengths | 8 | 1,028.5 ms | 2 | 2 | 9 | 90 |
| Luna None | Initial filter, stopped | 0 | — | 0 | 0 | 2 | 6 |
| Luna None | Revised filter | 5 | 1,762 ms | 0 | 1 | 17 | 89 |
| Luna None | Revised filter and final-only instruction | 7 | 1,033 ms | 2 | 0 | 0 | 90 |
| Astra Light | Revised filter and final-only instruction | 12 | 2,540.5 ms | 0 | 0 | 0 | 84 |

No useful answer met 800 ms. The revised filter alone kept listening across six empty endings but lost opportunities. A progress message cannot substitute for an answer. Asking the model to omit progress prevented the extra messages in the last two calls. On Luna, four replies still left out a required detail, and one request for a question failed the wording checks. The coaching decision remains with ChatGPT.

We repeated the résumé file call using the revised filter. With the previous wording Luna gave 5 useful answers out of 10, at a median 1,770 ms, with 11 progress messages. With the final-only instruction Luna reached 6 of 10 at 1,770.5 ms and Astra reached 9 of 10 at 2,361 ms. There were no progress messages on either of those calls. Two Luna responses were useful before the reply, none under 800 ms.

One rejected reply briefly showed the beginning of a number before a percent sign arrived. We reproduced the issue with split numbers, including signs and decimal points, before the full comparison. The app now withholds an unfinished numeric word while leaving earlier verified words available. The final answer still has to pass the usual evidence and amount checks.

### Selection for the ten-minute comparison

We compared the variants with full measurements on all four short conversations, each at two model settings. We used the same 76 cases in every row. Each row pools the settings, so the median also changes with the proportion of slower Astra answers judged useful.

| Instructions | Useful | Incomplete | Wrong | Missing | Unwanted | Under 800 ms | Before reply | Median / P95 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 0.27.0 | 50 | 17 | 0 | 9 | 3 | 1 | 8 | 1,914.5 / 3,988 |
| Direct requests | 60 | 8 | 2 | 6 | 2 | 0 | 5 | 2,262 / 3,362 |
| Neutral wording | 54 | 6 | 1 | 15 | 8 | 0 | 6 | 2,068 / 5,060 |
| Final answer only, with progress filtering | 61 | 10 | 1 | 4 | 1 | 0 | 5 | 2,004 / 3,838 |

The last variant had the best coverage and fewest interruptions. It handled 37 of 38 questions usefully on Astra Light and 24 on Luna None. Both models together made 526 checks. We counted 518 completed final messages and no progress messages. The median displayed reply was 21 words. One exceeded 32 words. No opening appeared after the interviewer started the next turn. A wrong Luna answer recommended improving retrieval even though the prompt already contained the necessary evidence. The single withdrawn display was the numeric fragment above.

We chose this version for the longer test. Against 0.27.0 it gained 17 useful answers and lost six. On the 44 questions answered well by both, it was faster on 26, with a median change of −72 ms. Against the direct-request variant, it gained six, lost five and was faster on 32 of 55 useful pairs, with a median change of −107 ms. Neither comparison establishes a consistent timing improvement. A smaller number of useful answers arrived before the candidate spoke than on 0.27.0. We made no change to the model or effort a user selects.

### Why the first full comparison stopped

We stopped the first comparison when assistance disconnected during its fifth call. These attempts are retained as a separate development series. The last row includes all 20 intended questions, including the eight that never finished playing.

| Setting | Useful before → trial | Under 800 ms before → trial | Before reply before → trial | Trial opening median / p95 | Unwanted in trial |
| --- | ---: | ---: | ---: | ---: | ---: |
| Astra Light | 12 → 18 | 0 → 0 | 0 → 1 | 2,006.5 / 7,300 | 0 |
| Astra Max | 10 → 16 | 0 → 0 | 0 → 0 | 4,274 / 6,091 | 1 |
| Luna None | 13 → 12 | 0 → 2 | 4 → 6 | 860.5 / 2,013 | 5 |
| Luna Max | 13 → 15 | 0 → 0 | 0 → 0 | 3,266 / 15,791 | 2 |
| Luna Light, stopped | 10 → 8 | 1 → 2 | 5 → 4 | 872 / 1,506 | 1 |
| Total | 58 → 69 | 1 → 4 | 9 → 11 | 2,461 / 7,300 | 9 |

On the 48 useful pairs, the trial was faster on 30, with a median change of −187.5 ms. First text still took a median 2,112 ms from the start of the request. On 55 of the 69 useful answers there was no first text by the deadline. Ten others needed additional time for the opening. No frames dropped.

At 350 seconds, the socket delivered a completed response with a final message, one text part and no text delta during an ordinary microphone answer. This time there was no progress event. The decoder rejected the empty reply and stopped the session. The earlier telemetry recorded the part count but could not prove whether that particular part held zero bytes. A completed, explicitly blank final text is a valid silent decision even when it comes alone. Missing text, a nonempty answer lost in transit, an earlier final answer followed by a blank one, a refusal, an interrupted response or an account failure still fail the empty-response check.

Separately, two otherwise valid general suggestions disappeared when a single trailing separator arrived. On completion the revised parser accepts an empty trailing field only after a single-line general answer ending in a period. The answer must pass the same validation. It cannot use this rule to add another instruction, change a citation or select a fact.

We reproduced both failures before the changes. `MeetingLiveAssistantTests.testExplicitSilentCompletionKeepsTheNextQuestionOnTheSameConnection` stopped before the next question. `MeetingReviewedFactTests.testSingleGeneralAnswerSurvivesAnEmptyTerminatorOnlyOnCompletion` lost the answer and recorded no valid opening. The new transport and meeting tests passed in a 91-test run after the fixes.

Both Max settings and Luna None also lost a technical answer that repeated a percentage. The existing general-advice safeguard blocks percentage claims without evidence. A different test contained a measured improvement from an unrelated job on the fictional résumé. Relaxing the rule could let that figure pass as a personal accomplishment on another project. We kept the safeguard and tested instructions that refer to the requested target without quoting an unsupported amount.

### Eight new questions and a second look at early speech

The next call combined a two-part question about measurement and serving, a new labeling process, slow customers, paragraph retrieval from a single vector, a shared answer cache, a mid-question switch to interactive traffic, an unsubstantiated cost claim and a rare-query regression. We kept the same seven fictional facts, changed the order of speakers and included a handoff. Luna None and Astra Light tried the following options in opposite order. Each row has 16 possible answers.

| Change | Useful | Under 800 ms | Before reply | Unwanted | Checks | Luna median | Astra median |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Response fixes only | 10 | 0 | 1 | 0 | 105 | 1,576 | 2,634 |
| Also lead with the decision, explain the reason and name who verifies what | 14 | 1 | 3 | 0 | 106 | 993.5 | 2,194.5 |
| Same instructions, also preview at first quiet frame | 12 | 0 | 0 | 1 | 124 | 1,297 | 2,753.5 |
| Both quiet previews, also check for agreement during speech | 12 | 1 | 2 | 1 | 145 | 1,100 | 2,369 |

Against the first row, the second row was faster on seven of ten useful pairs, with a median improvement of 335 ms. The last two started requests 77.5 and 271 ms earlier but took 172.5 and 34 ms longer to show useful text. Against the second row, which has identical instructions, the first quiet frame alone lost 205.5 ms. Adding agreement gained 54 ms on 12 pairs but lost two useful answers and added an unwanted intervention. All eight calls finished without dropped frames or identical repeat requests. We retained the normal speech settings.

Before repeating this comparison on other questions, we tested an additional failure identified in review. If the last part of a streamed decision was lost, the model’s final message could select a different source or contain another decision. The old decoder could accept the truncated version. `MeetingResponseSocketTests.testDroppedFinalDeltasCannotChooseAnotherFactOrTruncateADecision` failed on both transports. When the service supplies the final message, Toolbox now checks its bytes against the received answer before marking it complete. Progress messages do not take part in this comparison. All 93 focused tests passed.

### Checking the instructions on two more conversations

The earlier gain did not repeat on the ten-question exercise. With the response fixes alone, 17 of 20 answers were useful. Adding the instruction about decisions and verification reduced that to 15. It was faster for six of the 13 questions answered well by both versions. The median change was 79 ms slower. One useful answer was under 800 ms with the new instructions, versus none with the original wording. Each version had two ready before the response.

One of the answers with the new instructions said that customer acquisition went unmeasured. The résumé only established that the project did not measure revenue or cost savings. We counted that answer as unsupported. A missing fact can justify asking for evidence. It cannot establish that no one collected it.

The last exercise had twelve requests and no approved background. The original wording returned 20 useful answers across the two settings, with two before the reply and one withdrawn display. The alternative returned 18, with one before the reply and two withdrawn displays. Neither reached 800 ms. The alternative took 28 ms longer on the median of the 17 comparable pairs.

| All three exercises | Useful | Under 800 ms | Before reply | Unsupported | Unwanted | Checks | Repeated checks |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Response fixes with existing instructions | 47/60 | 0 | 5 | 0 | 1 | 427 | 4 |
| Also request the decision, reason and verifier | 47/60 | 2 | 6 | 1 | 2 | 423 | 4 |

The alternative was faster on exactly 20 of the 40 useful pairs, with a median change of −51 ms. We kept the original instructions for the full comparison. They gave the same useful coverage with fewer interruptions and no unsupported claims in this sample. There were no changes to speech processing, model selection or thinking effort during the comparison.

### Checking personal claims inside general advice

The unsupported leadership implication was inside a sentence that began with a valid direction. In an offline diagnostic we ran the Mac’s English tagger on 1,276 general suggestions from fictional calls. We tried broadening the opening-verb safeguard to any verb whose lemma differed from its observed form, except words ending in “ing” or “s”. It caught the unsupported suggestion. It would also have suppressed 66 of 140 useful general answers from the revised ten-minute interviews and five-question calls. Participles in ordinary technical advice are common. We rejected that rule.

### Checking the missed expert review requirement

We froze a new 168-second museum search interview before testing two instruction changes. Neither named the subject, the questions or the scoring criteria. Each had the same seven résumé facts. The two models were Luna None and Astra Light. All six real calls finished without lost frames.

| Instructions | Useful | Under 800 ms | Before reply | Unwanted | Checks | Median opening, Luna / Astra in ms |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Current | 12/20 | 0 | 0 | 1 | 138 | 2,423 / 2,565 |
| Explain when a fix fails and who can verify it | 11/20 | 0 | 0 | 1 | 136 | 1,320 / 2,894.5 |
| Shorter instructions specific to each speaker's role | 11/20 | 0 | 1 | 2 | 139 | 1,186 / 2,871.5 |

The question about building a search benchmark needed representative and difficult cases and a qualified judge. The current version missed it twice. The alternatives got it once and twice respectively. Each lost ground elsewhere. On questions answered well by both versions the first change was 31 ms slower at the median (four of eight faster), the second 265 ms slower (three of seven faster). Luna had only three useful answers per treatment and the sets of questions differed. We retained the current instructions.

### Can the speech recognizer finish the last word earlier?

All 11 settings waited for the final transcript of the question about a release decision. The first full reading got the last word “ship” wrong. The correct wording only reached the model about 700 ms after speech. We tried giving the local decoder a copy of the available samples with zeros on the end, up to the usual 600 ms of quiet. This costs no recording time. The original samples, voice activity, speaker analysis, cutoff and final transcription use the real track throughout. Only the private, provisional reading uses the extra quiet.

We compared seven fictional interviewer tracks with 76 questions in total. For each question, take the last candidate before finalization, including the time to decode and label it. Require the same wording, speaker and overlap as the final transcript. Skip identical consecutive candidates. If a candidate does not match, wait for the final. “Candidates” includes the final when needed and excludes the other speech checks. It estimates how many separate readings need consideration. These are local measurements with the audio clock simulated, without ChatGPT, network traffic or display.

| Local reading | Candidates | Matched before final | Ready before speech ended | Median / p95 / maximum in ms |
| --- | ---: | ---: | ---: | ---: |
| Usual 80 ms quiet | 167 | 75/76 | 2 | 110.5 / 130 / 657 |
| Same, add quiet to the copy | 167 | 76/76 | 2 | 109 / 127 / 134 |
| First 20 ms of quiet | 306 | 74/76 | 10 | 48 / 73 / 657 |
| Same, add quiet to the copy | 314 | 76/76 | 5 | 49 / 67 / 77 |
| Also allow matching full readings on changes in the streaming transcript | 362 | 76/76 | 46 | −45.5 / 98 / 537 |

The last row uses the original 80 ms fallback without added zeros. No final transcript, speech timestamp or speaker changed between the two decoder runs. At the usual checkpoint, five of the 168 provisional readings differed after the extra quiet. One matched the final question earlier. One temporary reading in the middle of a question lost a word, which returned before the end. The recognizer reported the same confidence for correct and incorrect endings. Its confidence score could not select a reliable proposal.

### Do earlier readings make the visible answer faster?

We repeated the single résumé file interview with the original instructions. Each row includes one call on Luna None and one on Astra Light. Every variant used real-time audio and a real model connection. The last two rows also keep the 80 ms check with the padded copy. The last row compares successive full readings when the streaming transcript changes during speech. It only uses matching readings.

| Reading | Useful | Under 800 ms | Before reply | Unwanted | Checks | Comparable pairs | Median change in send / opening, ms |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Original | 13/20 | 0 | 1 | 2 | 143 | — | — |
| Add quiet to a copy | 13/20 | 0 | 1 | 0 | 143 | 11 | 0 / +26 |
| Also check after the first 20 ms of quiet | 16/20 | 0 | 3 | 1 | 152 | 12 | −63 / +633 |
| Also check for agreement during speech | 13/20 | 1 | 3 | 1 | 154 | 10 | −284.5 / +1,008 |

The agreement check gained time on the local side. Its median wait from sending to the first text increased by 873.5 ms on the same questions. It was faster on three of three comparable Luna replies and just one of seven Astra replies. We discarded it. Service load can change between calls and none of these results establishes a causal effect on remote inference. The eight calls completed without losing frames. We counted all four withdrawn displays as unwanted.

We separately checked eight phrases at two rates in three synthetic voices. On clean audio and again with a restricted frequency range and 8 kHz resampling, all 48 final and last provisional readings matched the words spoken with either method. In a third run with simulated reflections and pink noise, only 41 of 48 final readings matched the original. The usual previews matched the spoken words 42 times and the padded previews 44 times. The padded previews matched the final transcript on 45 cases versus 44 originally. In one case the preview correctly heard the word “ship” but the final transcript got it wrong. We still require the final to confirm a caller's question. The two runs had identical final wording, timing, cut flags, speaker labels and overlap status in all three conditions.

### Separating examples from recommendations

The revised ten-minute study had 14 absent answers. Six were withdrawn drafts. Seven failed source validation, including answers that copied a sample citation into the tag and supplied the actual IDs inside the response. One failed sentence selection. We tried removing that sample citation and making the existing restrictions on general responses explicit. The second change also asked ChatGPT to separate historical evidence from its own recommendations, identify the qualified practitioner when someone has to exercise judgment, and explain the mechanism behind a failed proposal. The instructions contained no examples, questions or answers from the study.

The new ten-question exercise concerned a search tool for repair technicians. It used the same seven fictional résumé facts. We froze the conversation, two audio tracks and criteria before the six calls. Some questions combined a new proposal with an earlier decision. One challenged two unsupported assumptions about the candidate. The answers were scored without access to the effort or timing.

| Instructions | Useful | Under 800 ms | Before reply | Unwanted | Checks | Faster pairs | Median paired change |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Current | 12/20 | 0 | 2 | 0 | 135 | — | — |
| Clarify citation format and general response limits | 11/20 | 0 | 1 | 1 | 137 | 6/10 | −406 ms |
| Also distinguish experience from general advice | 13/20 | 0 | 3 | 0 | 136 | 9/11 | −1,112 ms |

The last change was quicker on seven of nine comparable Astra answers and both comparable Luna answers. In all six calls the answer about older equipment lacked an explicit comparison using a fixed set of cases. All three versions got the upper-percentile diagnosis right on both models. None made an unsupported claim. One unsolicited correction repeated an accurate reply. We carried the last change forward for a longer comparison.

### Checking the alternatives over ten minutes

We reversed the sequence of the four alternatives on the second model. The original in this table uses the same revised instructions as the first full study. Every row uses fresh real-time calls. The last row changes only the instructions. We verified 160 questions, 152 completed answers and 15 additional displays against the drawing events, with no frames lost. The two model reviewers scored 130 distinct displays.

| Alternative | Useful | Under 800 ms | Before reply | Unwanted | Checks | Faster pairs | Median paired change |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Original | 35/40 | 1 | 12 | 1 | 510 | — | — |
| Add quiet to a copy | 32/40 | 0 | 7 | 5 | 496 | 9/29 | +153 ms |
| Also check at the first quiet frame | 32/40 | 2 | 4 | 3 | 543 | 10/30 | +374 ms |
| Separate experience from recommendations | 36/40 | 2 | 8 | 1 | 503 | 20/33 | −102 ms |

The extra quiet did solve the original last-word problem on D. The request began at 129 and 186 ms instead of 773 and 761 ms. One answer still inferred too much about the earlier project. Across the interview each speech change lost three useful replies. We kept the original speech bridge.

With the new instructions, Astra Light answered all 20 questions usefully, including how to create the golden set. It took 2,231.5 ms at the median. It was faster on 14 of the 19 useful pairs, with a median gain of 392 ms. Luna None stayed at 16 useful answers and was faster on six of 14 pairs, with a median loss of 18.5 ms. It beat the candidate eight times versus 12 for the original. A better overall score does not imply that the fastest setting improved.

### Does that improvement hold without individual facts?

We alternated the order again and used a single approved fictional résumé file in four calls and no background sources in four more. We checked the drawing events for 81 completed answers and three withdrawn previews across 88 questions. Two blinded reviewers agreed on usefulness for 77 of the 84 displays. We kept the stricter grade on all seven disagreements.

| Source | Instructions | Useful | Under 800 ms | Before reply | Unwanted | Checks | Faster pairs | Median paired change |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Résumé file | Current | 13/20 | 0 | 2 | 2 | 141 | — | — |
| Résumé file | Separate experience from recommendations | 13/20 | 0 | 0 | 0 | 139 | 3/10 | +684 ms |
| None | Current | 19/24 | 0 | 1 | 1 | 169 | — | — |
| None | Separate experience from recommendations | 17/24 | 0 | 2 | 0 | 169 | 4/15 | +401 ms |

With a résumé file, the additional instructions gained one useful answer on Astra and lost one on Luna. With no background they lost two on Luna. Both variants avoided unsupported personal claims in these eight calls.

Across the repair exercise, the ten-minute interview and these two comparisons, each set of instructions produced 79 useful answers in 104 opportunities. The longer instructions had fewer unwanted displays and two useful openings under 800 ms versus one. They beat the candidate 13 times versus 17. They were faster on 36 of 69 comparable answers, by 35 ms at the median. That small difference varied by conversation. We retained the shorter instructions for the final comparison across all efforts. No recognition changes or predicted endings were included.
