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
