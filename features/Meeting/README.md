# Meeting

Open **Meeting** from the top bar or launch a debug build with `--page Meeting --meeting-root /tmp/meeting-demo --log-store /tmp/meeting-demo.sqlite`. Use a fresh directory with private permissions for a test. The design follows the rounded panels, adaptive theme and compact navigation in [All](../../images/All.png). **Current** shows the full-width calendar card above one centered **Start Meeting** button. The top bar, Meeting views, speech engine and practice controls show the current selection in blue.

## Start a meeting

1. Pick an event or leave the calendar empty for an ad hoc call. **Start Meeting** opens setup. No audio or meeting text leaves this step.
2. **Use Meeting Assistant?** Choose **No** and then **Start Meeting** for transcription and notes on this Mac. This skips source selection. **Yes** is the highlighted choice when ChatGPT is connected and the usage notice has been reviewed. Otherwise the option explains what’s missing and remains disabled.
3. With **Yes**, review the proposed meeting type and group. Expand **Sources** to read or exclude items, or use **Add Files…** for just this meeting. **Share & Start Meeting** starts local capture and, once input is ready, sends the selected text to ChatGPT. **Back** or Escape returns from step 2 to the Assistant choice without sharing. **Cancel** is available on the first step and when enabling Assistant in an ongoing meeting. Folder links remain local preferences.

## In a meeting

The meeting opens on its own page. The blue tab shows whether you’re looking at **Transcript** or **Notes**. Transcription continues in both views. The transcript shows times and speakers. Click a name to correct it. The Assistant switch controls purple suggestions. Turning it off leaves transcription running. Suggestions are separate from the transcript and never appear in History.

The Assistant displays **Preparing…** until ChatGPT acknowledges the approved material, then **ChatGPT ready**. After you review and approve sharing, ChatGPT follows both sides throughout the call. It can answer direct or implied questions, offer a correction, suggest a way to wrap up, recall a decision, propose a follow-up or stay silent. It can consider statements and stable draft text while someone speaks. Recognition can change. Verify the details before using a suggestion.

A request can become clear as a sentence develops. Toolbox can start checking the fuller wording while an obsolete draft finishes. It waits for the confirmed caller and wording before showing an answer. For a short personal fact in your approved selection, ChatGPT can select the entire fact. Toolbox displays the original words with the source, keeping qualifications and shared responsibilities together. You still decide what to say.

The purple card above the transcript opens with up to three [talking points](../../images/Meeting/Coaching.png). Choose the info button for the original question, the source label and timing. **Suggested approach** means general advice. The [Compact view](../../images/Meeting/Compact-coaching.png) works the same way. The bullets only change how the answer looks. They do not change a quote or become part of your speech.

If you get stuck or finish without addressing part of a request, the Assistant can add another short point underneath. A correction, reminder or question can also appear while you speak. A correction must identify words in the current statement. It stays in place if there is nothing new to add and clears when the speaker resolves the issue, the transcript changes those words or a new turn starts. **Dismiss cue** closes just that line. **Dismiss answer** and **Show answer** change the pin without sending another request. A long answer scrolls independently. Earlier answers can be expanded under their questions during the session. In Compact, **Hide answers** hides the cue as well.

ChatGPT follows what you actually say, even when you ignore a suggestion. It can look back at earlier speech from this session and the sources you approved. It may miss a detail or misinterpret an interruption. Check a source before quoting a result or assigning responsibility. Toolbox never speaks for you, joins a call or sends guidance to participants. Like any text on screen, private guidance can still be visible in a screen share.

Turning Assistant off closes the connection and discards its live context. Turning it back on requires a fresh review. The transcript continues through a connection or usage failure. Use **Review** to retry after checking the problem. **Pause** closes the connection. **Resume** can prepare the same approved selection again. Pending responses and live conversation context are discarded at pause. Only new speech is eligible after resuming. The choice of group for guidance during an ungrouped meeting leaves the History assignment unchanged.

With microphone and system audio on, the card stays up through silence and short replies. After a substantive microphone answer, a later statement or clear transition from the other side puts it away. This estimate uses speech times and words, so it can miss quick handoffs or very short answers. With only one audio source there is no reliable way to detect a handoff. A new answer replaces the card. A silent check leaves it alone. No timer closes it while you think.

**Show all** restores short stand-alone replies like “mm-hmm” or “okay” to the live view. Longer phrases and question forms stay visible. Both tracks are shown in speaking order even when one finishes later. The saved transcript and the text reviewed for notes still include the short replies.

Use the blue pencil beside the title to edit it before, during or after a call. Live and paused meetings save the title as you type. After a meeting, click the pencil on the finished transcript or the right side of **History**, then choose **Save**. The new title stays with its group, speakers, transcript and notes. Renaming does not change the calendar invite or the file name.

**Pause** releases the audio inputs and stops the elapsed timer. **Resume** continues the same meeting. Speaker numbering starts a new group after a pause because the speaker model restarts. You can assign the same name again. Practice audio continues from the last position in the original file. **End Meeting** saves the text and leaves it open for review. Use the back arrow to open History. The options menu opens Compact, Metrics or Meeting Settings.

After the save, click **Current** to prepare the next meeting, or **Calendar → Use this meeting** to start a draft with the selected invitation. Neither action starts capture. **Current** returns to the existing session while recording, paused, generating notes or waiting for a save. It also keeps an existing draft. **History** keeps the finished transcript, typed notes and generated notes.

**Generate Notes** opens a review of the finalized transcript so far, including elapsed times and speaker labels. **Share & Generate Notes** sends exactly that snapshot to the selected ChatGPT account once. Review it again for every new request, including retries. Obtain everyone’s permission first. Generated notes save separately from typed notes. If speech or names change, Toolbox marks the earlier summary. Canceling or losing the connection preserves the last completed version.

## Before a meeting

For a call on speakerphone, use a microphone that can pick up both people and turn off system audio. With **NVIDIA** and **Separate voices on a shared microphone**, the Mac can start a new line when a different voice answers, even without a long pause. **Unknown speaker 1** and **Unknown speaker 2** are estimates. Neither number identifies you. A line can still contain both voices, especially during an interruption. Click the speaker name to correct just one line. Clear it to restore the group name or the original label. On a numbered line, you can also apply the name to the group. Other lines you corrected individually keep their names. Overlapping voices stay unassigned. A corrected name that exactly matches your configured name on the shared microphone won’t make you a second guest. Calendar guests and different full names still count, so an ambiguous first name can’t confirm that a question is yours. Correcting a name also rechecks pending guidance. Toolbox drops questions it can now identify as directed to another guest from the assistant’s recent context. The transcript stays intact. A correction cannot take back words already sent. After a pause the speaker numbers start a new group. For a call on this Mac, restore system audio to capture the other side separately.

A normal stop can leave draft speech in the transcript. History flags it with **Includes draft speech**. The text stays available for review. Generated notes use finalized lines only and ask ChatGPT to highlight next steps, separate deadlines from estimates and preserve uncertainty about speakers.

NVIDIA keeps its own capitalization, punctuation and word boundaries. It includes 260 ms of audio at the start, waits for 600 ms of quiet before finalizing a phrase and limits each recognition pass to 24 seconds. Interim text still streams during speech. Each input learns steady background sound from its quietest recent frames, even if the meeting starts in a noisy room. A drop in background sound lowers that threshold immediately. During a brief pause, the on-device model can produce a fuller draft before the 600 ms endpoint. The original stream stays open and the final pass still determines the saved words. If audio is falling behind, Toolbox skips the extra pass. A recognition limit can split the saved transcript into separate rows. Assistant keeps compatible speech from the same speaker together, checks the final wording and preserves a question even if a short “yeah” follows it. Use the local Logs view to compare phrase lengths, timing, missed frames, short replies and handoffs without logging what was said.

**Settings** contains microphone and system audio, Apple Speech and NVIDIA, optional ChatGPT sign-in, the meeting folder, practice audio and diagnostics. For an online call include system audio so the assistant hears the other side. Panel interviews and team calls can trigger guidance without a name. The Assistant tries to skip questions clearly addressed to another known guest. It uses invite names and speaker labels you edit during the meeting. To wait for your name instead, enter it and enable **Require my name for every question**. Speaker numbers and question detection are estimates.

The orange **Warm Up** button is optional for NVIDIA. Use it before an interview to load the engine ahead of time. Otherwise it loads when you start. Settings shows the date, local time and duration of the last successful manual warm-up. A previous time does not imply that a model is still in memory. **Ready** means the current model is waiting for the next session. Audio checks do not use it. After use, a restart or a change to the speech engine or speaker labeling, the button becomes available again. Resume loads the engine automatically.

**Sources** lets you review personal context. **History** searches titles, transcripts and notes.

## Choose a calendar

1. In **Calendar**, click **Choose a synced calendar…** if Apple Calendar already shows your events. If you need to [set up Google Calendar](https://support.google.com/calendar/answer/99358?hl=en), click **Open Internet Accounts…**, add the Google account and enable Calendars. Return to Toolbox to choose the calendar.
2. Approve the macOS prompt if you want to read events. [EventKit requires full access to read events](https://developer.apple.com/documentation/eventkit/accessing-the-event-store). Toolbox lists calendar names, then reads events from the one you select. It makes no changes to your calendars. If you previously declined, use **Open Calendar Privacy…** and try again.
3. Choose a calendar to see the [next 48 hours](../../images/Meeting/Calendar.png). **Fill in the next meeting** suggests a single event in progress or starting within ten minutes. It skips invitations already finished in this app session. You can still select those events manually. Edit a draft title to keep it when the calendar refreshes.
4. Cancelling a refresh keeps your selected event. If a network error interrupts the refresh, use **Refresh** to verify the event or **Remove from draft** to start without the invitation. Losing access clears the event list.

If macOS needs a new decision for your saved calendar, click **Allow Calendar Access…** in **Meeting → Calendar**. Opening the page and refreshing never request access. Granting full access reloads the saved calendar. If it’s gone, choose another from the list. If you already declined or granted write-only access, click **Open Calendar Privacy…** and grant full access. A restriction imposed by Screen Time or an administrator must be resolved there first.

**Advanced · Google OAuth → Import client JSON…** opens a file picker specifically for your own Google desktop OAuth client. This optional path signs in directly for read-only access to primary calendar events. It is separate from macOS Calendar access.

## Choose what the Assistant can use

In **Review sources**, use **Interview**, **Work** or **Personal**. Calendar suggestions use the title and known groups on this Mac. Check the choice before starting. Click the blue company or project name to search or create a group. Changing groups discards unapproved one-time attachments and opens that group’s selection. **Use sources** starts on for every new review.

- **Interview** includes shared career facts and practice examples plus only that company’s material and previous rounds. **Shared** excludes all company-specific items. For a personal fact or practice example, leave Company blank to make it available to every interview.
- **Work** includes saved meetings and notes for the chosen project. **Link Project Folder…** also remembers one local folder per project. The same folder cannot be assigned to two projects. The folder is checked each time the selection opens. A moved or replaced folder needs review. **Unlink** leaves the originals alone.
- **Personal** starts with an empty selection. You can still attach individual files.

The source list shows the selected count. Expand it, click a row to review its exact text and uncheck anything to omit. Exclusions for saved items and linked files last through company changes in the same review. A fresh review starts with a fresh selection. **Add Files…** and linked folders support UTF-8 text, Markdown and text-based PDFs. Export a Word document to one of those formats first. Scans skip hidden files, links, unsupported formats, some credential patterns and PDFs that need OCR. Check the list yourself for sensitive material. A scan reads up to 200 files, stopping after about 4 MB of extracted text. Combined inputs above 400,000 encoded bytes require a smaller selection. Adding a file before linking its folder keeps a single checkbox for both copies. The app never silently trims a selected document. Changes to a file after review do not change the snapshot.

### Use one résumé across companies

In [Review sources](../../images/Meeting/Interview-folder.png), select **Interview → Link Interview Folder…**. Choose the parent folder once. Put your résumé and other details you want to reuse directly inside it. Keep each job posting in a subfolder named for its company.

    Interview/
      Résumé.pdf
      Acorn/
        Position.md
      Birch/
        Requirements.txt

Choose **Acorn** to review the résumé and Acorn’s position. Choose **Birch** to keep the same résumé and switch to Birch’s requirements. Choose **Shared** for just the top-level files. A company must match the full folder name, ignoring case. Toolbox looks only one level down. The company menu lists matching folders during review, without adding them to calendar suggestions. Work and Personal never inherit interview files.

The link applies to every interview. **Unlink** removes the link for all companies and leaves the files in place. Review the exact text each time. A linked file stays a document, separate from approved personal facts. When you already have the same material in a saved fact, you can uncheck the duplicate.

Turn off **Include practice** in the expanded source list to leave out all saved rehearsal examples at once. Facts, linked files and approved history stay available. The switch starts on for a new review. To leave a mock call out of a real round, keep it in its own group or choose **Ungrouped** for it in History.

In **History**, select a saved meeting and choose **Assign group**. Pick the type and the company or project, then **Save group**. To start a new group from this meeting, choose **New group**, enter its name and click **Create & assign**. Use the same name for every round. Change a group or select **Ungrouped** to remove a meeting from future lookups. Older and imported meetings start ungrouped. Replacing a file outside Toolbox drops its assignment. New meetings keep the named group chosen at the start.

For a live call, the full reviewed selection includes finished meetings’ final speech, typed notes and generated notes that match their transcripts. It excludes drafts, Assistant suggestions, other groups and the current call. Shared text is frozen for the approved session. Turning off **Use sources** excludes all of it. Recent approved speech and relevant older remarks from this session remain available. To keep both sides on this Mac, choose transcript only. Practice questions use a separate matching process that can retrieve passages from up to three related meetings.

To remove a saved meeting, click the red trash button in the list, the selected meeting or the ended meeting page. Check the title and date before confirming **Move to Trash**. This moves the saved file including its notes to the Mac’s Trash. The active meeting and unsaved records cannot be trashed.

## ChatGPT connection

Meeting saves one ChatGPT account on this Mac. **Continue with ChatGPT** appears only before you save one. Once you sign in, review usage before enabling online answers. Opening Meeting automatically checks the saved account and available models. This check sends no meeting content and leaves Local selected on a fresh launch.

**Connected** shows which account will handle requests. Opening Meeting validates the saved ChatGPT sign-in and model list. After reviewing plan usage, choose **Settings → ChatGPT → Model**, then **Live effort**. Meeting remembers a separate live choice for each model. The model also applies to notes and practice. Those tasks keep their own reasoning defaults. End a meeting before changing the model or live effort.

On a new setup Meeting prefers [GPT-6.3 Astra](https://developers.openai.com/api/docs/models/gpt-6.3-astra) at Light when available. For a quick opening, try [GPT-6 Luna](https://developers.openai.com/api/docs/models/gpt-6-luna) at None. Light maps to `low` and X-High to `xhigh`. The selector follows the signed-in catalog. Luna also supports turning reasoning off. Higher effort may use more of your plan. The sharing review shows the choice that will be used for preparation and live guidance.

If the sign-in has expired or you’re offline, the saved account remains visible. Choose **Reconnect** to try again. Only an explicit sign-in or reconnect can open the browser. **Disconnect** removes the local account and its model choices. If online revocation fails, check ChatGPT settings. An older preview with multiple accounts requires removing the extras before reconnecting.

**Settings → ChatGPT → Fast mode** requests faster processing on a model that offers it. It starts off and may use more of your plan. The choice belongs to this account and model. You can change it between meetings without changing the thinking level. It applies to live guidance, including silent checks. It leaves warm-up, notes and practice alone. Review your sources as usual.

During or after the meeting, **Settings → Metrics** counts the speeds ChatGPT reported for completed live requests. ChatGPT can still return Standard when Fast was requested. The app counts a missing or unfamiliar value as unreported. The [Fast mode guide](https://developers.openai.com/api/docs/guides/fast-mode) explains how to distinguish a request from the processing tier used. [Sign in with ChatGPT](https://developers.openai.com/siwc/token-sharing-open-source/preview-limitations) has its own availability and usage limits.

## Read and repeat the evaluations

Open **Meeting → Evals** or **Compare in Evals** below the model. The built-in report works without a connected account. Reading it never runs an online comparison, changes your model, or reads your private meetings.

**Before** is Toolbox 0.27.0. **Trial** is the first revision. **After** is the final build in this comparison. Each setting ran once per version. Timing can change with recognition, service load and the network.

- **[Interview](../../images/Meeting/Interview.png)** compares all three versions on the same ten-minute Senior AI Engineer interview. ChatGPT received seven fictional résumé facts and heard the questions as they came up. Choose **Golden set**, **Security & privacy** or **Batching & chunking** to see results for that topic. A setting meets the goal when at least 95% of the selected questions received a useful opening in **less than 800 ms**. That takes 19 of 20 across the full interview. Missed, incorrect, incomplete and unsupported answers count against the score. **Before reply** uses the actual pause on each question. Some pauses are shorter than 800 ms.
  - **Useful** shows the change from **Before** for the same setting and topic. Expand a row to see which answers improved or lost that rating, and the change in wait on questions answered well in both versions. Click a question to see the interviewer's exact words and the grading criteria.
  - Each miss counts once. The breakdown separates missing or inadequate answers from useful answers that missed 800 ms while waiting to send, waiting for first text or waiting for a usable opening. **After** also shows how often the same setting passed on the same question in both **Trial** and **After**.
  - **Copy CSV** includes all 660 rows across the three versions and every topic. Each run's checks, repeats, correction and unwanted prompts repeat across its rows.
- **[Fast mode](../../images/Meeting/Fast-mode.png)** compares the same ten-minute interview at each effort with Fast mode off and on. You can also open it from **View Fast mode Evals** in Settings. **Off** is the Interview **After** run. **On** requested Fast processing. Run order alternated across settings. Server load and normal variation can change the timing even when both replies used the same speed.
  - Choose a model and effort to compare grades, opening times and the reported speed. Each run's median and P95 use its useful answers. **Faster opening** compares a question only when both answers were useful. If only one reply passed, the panel names it instead. The summary counts faster openings and questions that passed only with On or only with Off.
  - Click a question for the interviewer's exact words, grading criteria and timing. If an answer fell short, the detail tells you what was missing. If both passed, it shows which step saved the most time. Check **Useful under 800 ms** and **Before reply** separately. Even the quicker answer can miss both. The opening time adds the time to send after the last word, the wait for first text and the time until a stable opening appeared on screen. A negative send time means the request began before the question ended. **First complete bullet** shows when the first bullet had its final wording. Short bullets can appear before the six-word opening. We grade the complete reply and keep the original opening for the 800 ms test. See the [paired study](../../docs/history/2026-12-29-meeting-fast-mode.md) for the method and limitations.
  - **Copy CSV** includes 440 rows covering every setting, both runs and all questions. Match by model, effort and case. The file includes both `opening_ms` and `first_bullet_ms`. The grading note records a shortfall or a missing opening. A blank reported tier means there was no completed check linked to that case. Each run’s totals count all validated live completions, including silent ones, excluding warm-up. Count those totals once per setting and mode.
- **[Live calls](../../images/Meeting/Live-calls.png)** repeats the original five-question study. Switch versions to compare the same 55 opportunities, including both Max settings. Each used the same two synthetic audio tracks, NVIDIA transcription, five fictional questions, one approved fact and real ChatGPT responses. The microphone replies 1.24 seconds after each question. Compare useful openings under 800 ms, then expand a row for the original one-second count and the request, opening and complete answer from the end of speech. The opening is six words that stayed on screen, or the entire answer if shorter. P95 is the slowest useful opening in these small samples. We checked that each answer addressed the question without inventing details. Times in the summary use only useful answers. The detail rows retain the measured times even when the text failed review. All five questions count in the fractions. **Copy CSV** includes all 55 cases for the selected version, even a missing answer. The check count repeats for each case in the same call.
- **[Corrections](../../images/Meeting/Corrections.png)** compares one separate call per setting with no saved sources. After an answer appeared, the speaker made a technical mistake. **Cue wait** starts when the mistake was clear. **Time left** shows how much longer the speaker talked. **Timing only** marks a cue whose wording was unverified. **Missed** means no cue appeared. **Copy CSV** includes all 11 settings.
- **[Models](../../images/Meeting/Evals.png)** compares 11 model and effort pairs in an earlier, separate study. Expand a row to inspect each of five matched questions. Switch from **From request** to **After speech (est.)** for a projection including the original delay before recognizing that question. **Copy CSV** includes 55 rows in milliseconds, response lengths, citation counts and review flags. The five live measurements repeat for matching. Count each live case once.
- Hover over any column heading for its definition or click it for an explanation and an example. This works in the expanded model rows, **Speech** and **How to test** too.
- Click a blue fraction under **Short** or **Within 1 s** to inspect all five replies. Short counts complete replies under 70 words, excluding source labels. Within 1 s counts replies with six readable words in one second or less using the selected timing mode.
- **Flags** counts replies that need an employer name checked. Expand a model and choose **Check** to see the flagged phrase and why the citation needs review. The public report uses an alias for the employer. A flag can appear on a correct answer. A zero only means that neither of the two names checked was missing from the cited sources.
- **Speech** compares seven pause thresholds on synthetic audio. Use **Copy CSV** for the speech results. The recommended 600 ms is the existing on-device setting.
- **How to test** explains the baseline, the changes tried, and which were kept. **Copy guide** includes fictional source text, five questions and a deliberate unknown. Running your own live comparison requires approval for the selected sources and uses your ChatGPT plan.

See the [interview measurements](../../docs/history/2026-12-28-meeting-interview.md), [five-question live replay](../../docs/history/2026-12-28-continuous-meeting-guidance.md) and [December 23 comparison](../../docs/history/2026-12-23-meeting-evaluation.md) for details and controls.

## Audio and privacy

- Transcription runs locally with or without the Assistant. **Settings → Practice questions…** keeps **Local**, **Local + ChatGPT** and **ChatGPT** available for off-call comparisons. During a real meeting only the approved ChatGPT Assistant provides guidance.
- Microphone and system audio stay on the Mac. Only start capture deliberately and make sure participants agree. System audio can include other apps. Wear headphones to help prevent echo. There is no video output, voice playback, raw audio archive or silent network fallback. Keep the microphone and remote voices separate. Treat speaker labels as estimates.
- For local transcription choose Apple on-device speech or install the optional NVIDIA English speech models. An explicit model download fetches revision-pinned, checksum-checked weights from NVIDIA on Hugging Face. The app build installs the pinned [NeMo-Speech.cpp runtime](https://github.com/NVIDIA/NeMo-Speech.cpp/releases/tag/v0.3.1) and its licenses. Models include [Nemotron 3.5 ASR](https://huggingface.co/nvidia/nemotron-3.5-asr-streaming-0.6b), [Parakeet V3](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3) and [Nemotron 3 Diarization](https://huggingface.co/nvidia/Nemotron-3-Diarization).
- OpenAI sign-in is optional. Only connect via the system browser. Toolbox uses auth.openai.com for sign-in, identity validation, refresh and revocation. It queries api.openai.com/v1/models for eligible choices and the [streaming text endpoint](https://developers.openai.com/siwc/token-sharing-open-source/models-and-inference) for suggestions and approved notes. Requests use your ChatGPT plan and eligible credits. No developer key, proxy, other app’s credentials or automatic payments. Live guidance uses a [Responses WebSocket](https://developers.openai.com/api/docs/guides/websocket-mode) to prepare the full selection. The first decision can use that prepared context. Later decisions send the same selection with relevant speech, without adding generated answers. An evolving caller phrase can use streaming HTTP to keep the prepared connection free for the complete question. If the socket is busy, another speaker or a new directed question can use streaming HTTP in parallel. Toolbox runs at most two live requests. Separate inputs keep the latest pending update per track. A shared microphone can queue up to eight turns. Revisions replace the same turn. When the queue fills, drafts and then older statements give way to finalized questions. Preparation and live guidance use the effort shown on the sharing screen. Astra defaults to Light when available. If the connection closes before an answer or the prepared context expires, it can send the approved text again with the current speech using [streaming HTTP](https://developers.openai.com/siwc/token-sharing-open-source/preview-limitations). Requests use `store: false`. No automatic retry follows a partial answer, a hidden progress message or a usage error.
- Review sharing before starting or enabling live coaching. Throughout the call, ChatGPT can receive text from both speakers, including statements, stable partial speech, recent conversation and relevant earlier remarks from this approved session. Toolbox checks names locally and can indicate whether a caller addressed you. It does not attach your calendar guest list or your saved name. A name spoken aloud can be part of shared speech. Drafts can change after being sent. Frequent checks can increase plan usage even when no guidance appears. Only speech enters the conversation record. A fresh review is required after turning Assistant off. Disabling **Use sources** excludes saved materials and documents. Live conversation still goes to ChatGPT. For typed practice questions, **Use sources** controls matching excerpts separately. Without it, only individually enabled matching facts can accompany a question. **Generate Notes** always requires separate approval. It excludes typed notes, practice references, Assistant suggestions, raw calendar data, recordings and unrelated history.
- Sources accepts hand-entered facts, selected text or user-authored messages from an unzipped ChatGPT conversations JSON file. Review and approve each detail locally. Sign-in alone cannot retrieve ChatGPT history. Local approval and permission to share a fact are separate.
- Calendar is optional and read only. Select a Google calendar already synced to macOS or connect a Google desktop OAuth client with the Calendar events read-only scope. Desktop authorization uses accounts.google.com, oauth2.googleapis.com and www.googleapis.com for the selected account’s upcoming events. No email, file or write scopes. Calendar metadata can fill a draft but cannot start audio or establish who spoke.
- Meeting text, preferences and local recovery files live in a separate Meeting folder under Application Support/Toolbox, with development data kept apart. A custom history folder may sync if its provider is connected. Import reads original Meeting Helper JSON files or recovery envelopes without writing to the source. Logs exclude text, credentials, attendee details and meeting titles.

Recovery checks that the selected folder is on the original volume and that its previous save is intact. If a drive is missing, reconnect it or keep pending saves separately. After closing the meeting you can choose another folder for future meetings. Previous meetings stay in the unavailable folder. When the original folder is available, Toolbox makes verified copies in the new folder.

## Use past interview practice

In **Sources → Interview practice**, select **Import…** or drop screenshots, plain text or a Toolbox practice JSON file in the list. Preview the excerpts and skip anything unrelated. **Edit and add…** lets you fix text recognition, choose HR or Coding and add a question to match. Saving an excerpt without a question makes it available for browsing. **Add all on this Mac** saves the remaining preview. Each import accepts up to 40 files. The library holds up to 200 excerpts of 8,000 characters each.

Toolbox reads screenshots with the same on-device Apple Vision text recognition used in Redact Image. It stores selected text in a private local file. Repeating an import skips identical excerpts. Conflicting versions of an ID are left out for review. The original files stay unchanged.

Leave **Company** blank for examples that apply in any interview. Give a company-specific answer its own company in **Sources**. Editing the question clears previously saved phrasings. Check practice text for outdated or generated claims before sharing it.

The blue selection and the text below it identify the selected mode. The star marks the recommended choice. In an online mode, **Use sources** starts on for practice. Pressing **Ask** includes matching material from the selected group. You can turn it off for the session. Individually shared facts still apply. Live sharing has its own review before the call. Practice remembers its mode separately during the session. Each new review and practice question rechecks saved meeting files. Changed or missing files stay out of the selection.

During off-call practice, strong matches show the saved answer immediately in all three modes. Live meetings show only the new guidance. For matching, Toolbox treats “dot net” and “.NET” alike and recognizes common spellings of “front end” and “back end.” In a question about a document delay, it can retry “weight” as “wait” when the rest of the question matches exactly. The original transcript stays intact. A short lead-in like “first HR question” can come before a request to introduce yourself. If the interviewer also asks why you want this role, the Assistant keeps both parts together and checks the chosen group for a second example. With permission, ChatGPT can stream a separate draft tailored to the full question. Practice examples and past meeting excerpts are labeled as references and remain distinct from verified facts. Ambiguous matches may yield no instant answer. Assistant replies stay out of the transcript and the notes request.

## Bring over Meeting Helper history

Open **History → Import**. Choose a folder of original JSON meetings or a copy of the Meeting Helper data folder containing `meetings` and `pending-transcripts`. Check the preview counts before importing. Toolbox skips duplicates, conflicts and unreadable snapshots. It never follows destination paths in imported files. Review pending transcripts marked Interrupted. Keep the original folder until you have checked meeting counts, dates, names and sample transcripts after reopening.

Toolbox keeps a private recovery copy until it verifies a save. On a disconnected volume, reconnect and retry. When a file has changed independently, **Keep separately** puts pending recovery files under `Recovery/Kept` on this Mac and stops retrying them. The eye next to the recovery folder in Settings reveals the copies for review. This preserves the original files in the destination.

## Test and diagnose

Follow the [evaluation procedure](../../docs/history/2026-12-23-meeting-evaluation.md) for repeatable offline comparisons. The [continuous coaching evaluation](../../docs/history/2026-12-28-continuous-meeting-guidance.md) covers live timing, silence, corrections, prior decisions and the NVIDIA boundary. Use fictional fixtures in this repository. Keep real meeting data and timing reports in a private directory elsewhere.

In **Settings → Audio input**, choose your microphone and click **Check mic**. Speak for a few seconds. Then play music or a video in another app and click **Check audio**. Speaking into a headset only tests the microphone. The system check listens to other apps and excludes Toolbox itself. Neither five-second check runs a speech model, saves audio or starts a meeting. Changing the selected microphone clears its previous result.

On macOS 14.2 and later, Meeting captures system audio through a private Core Audio tap. It excludes Toolbox, leaves playback unchanged and does not request a display or video. Microphone access is separate. If macOS requests permission, allow the copy you opened (**Toolbox Preview** for the development build) under **Privacy & Security → Screen & System Audio Recording**. System audio alone is enough on these versions. macOS 14.0 and 14.1 use ScreenCaptureKit with audio output only and require its screen recording permission.

If a selected headset disconnects, **Use Default** switches to the current macOS input. Reconnecting the selected device also clears the warning. While audio startup is waiting, Toolbox reminds you to look for a macOS permission prompt. The five seconds start when the input opens.

Meeting shows a colored banner with an icon for each result. Confirmations clear after four seconds and routine folder errors after ten. The folder's status stays visible in Settings while unavailable. A successful reconnect clears the error immediately. Save failures that need your attention remain visible until recovery.

Startup errors appear in red. A permission error links to the corresponding panel in System Settings. Other input errors link back to **Audio Settings**. A failed startup keeps the inputs selected and does not start Assistant or save an empty meeting. The log records the capture path (`audio_tap`), safe error code, and failed audio step when available.

If Toolbox cannot write to your meeting folder, it stops before opening the inputs. Reconnect the folder or select another in Settings. Logs marks the failure under saving and records the time taken and whether NVIDIA was already prepared.

Each row shows its own result. A silent stream means audio buffers arrived without sound. A very low level indicates a nonzero signal below the meter threshold. If no data arrives, check the device or macOS capture permissions. Audio levels use the loudest 20 ms RMS frame across the entire check, including frames after the last meter refresh. The **Logs** page records a separate run for each check, with frame counts, peak dBFS and elapsed milliseconds. These checks leave the last meeting’s timing measurements intact.

Use the shared [Toolbox controls](../../Sources/Toolbox/Views/SelectionControls.swift). Enabled switches and selected tabs, segments and radio buttons stay blue when another app has focus. Off is neutral. Locked switches are dimmed and unavailable until the operation ends.

Green marks a successful check, a synced calendar or a connected account. **Warm Up** is orange until the model is **Ready**. **Disconnect** and errors are red. Text and symbols identify each state without relying on color.

Build with `scripts/make-app.sh --debug` for a separately signed development bundle under `.build/interactive`. Open the signed bundle through Launch Services with `open -n .build/interactive/Toolbox.app --args --page Meeting --meeting-root <private-folder> --log-store <log-file>`. Use the same bundle identifier and signing identity between checks. A bare SwiftPM executable lacks the packaged NVIDIA bridge. Use `scripts/make-app.sh` for the standard local build.

Select **Settings → Practice audio…** to feed a chosen recording through the local pipeline at normal speed. Practice audio uses no live devices or ChatGPT. **Settings → Practice questions…** lets you compare a typed question in different modes. **Interview prep** offers HR, Coding or both. The live meeting has no question field.

**Settings → Metrics** shows how many live answers were ready in under 800 ms from estimated speech end. It counts completed answers with an end estimate across the whole run. It excludes practice, silence, cues and drafts withdrawn before completion. We time the first six words that remain unchanged, or the full answer if shorter, before drawing. These are timings at delivery. If a later speaker correction removes a completed answer, its original timing stays in the report. Real meetings have no grading key. Metrics cannot tell if the answer was helpful or a question went unanswered. **Evals** measures both on separate test calls.

The table reports count, median, 95th percentile and worst duration in milliseconds. Median and 95th percentile use the latest 256 samples per stage. Compare the delay to a full-context draft and the delay to the final transcript. Check audio queue, source lookup, ChatGPT preparation, first text and completion separately. **ChatGPT response received** includes silent decisions and early requests. For completed live answers, **Live request to first response text** includes connection time and the model’s first output, which can be a label. **First response text to live opening** covers the remaining stream up to the opening, including any wait for confirmation and source checks. **Speech end to complete guidance** includes waiting for confirmed wording. It ends when the text is ready for the view, before the next screen refresh.

**Preview practice files** measures import work, including screenshot recognition. **Find practice reference** measures the lookup itself. **Speech end to practice reference** includes recognition of the spoken question and appears only for a successful spoken match. It ends when the excerpt is ready, before display refresh. The speaker statistic sums work over each turn and can overlap the other stages. Avoid adding every row together. Automatic group or overlap exclusions count separately. Logs correlate stages by run and request with warning, error and critical events for delays, interrupted work or loss of the local save path. Never put user content into diagnostic events.

### Replay the NVIDIA boundary on a Mac

Run the normal Meeting suite with `swift test --filter Meeting`. The hardware tests need a locally built app, the three installed NVIDIA speech models, the English Samantha and Daniel voices and ffmpeg. Point the tests at the folder containing the weights. Without this setting the hardware tests skip.

```sh
scripts/make-app.sh --debug
MEETING_NVIDIA_MODELS="$HOME/Library/Application Support/Toolbox/Meeting/Speech" \
  swift test --filter MeetingNVIDIAReplayTests
```

The tests write synthetic speech to a temporary folder without playing it and run the packaged recognizer. They verify a question at the recognition limit, quick replies on one mic, a hesitation, overlapping speech, stopping during a short answer, speaker labels and visible guidance. The tests use a test transport and an accelerated clock. They need no ChatGPT account or live device. Use an approved real-time run to measure latency.

## Standalone pilot

This is a developer experiment. It has no entry point in Toolbox, opens no microphone, reads no meeting history and requires no API key. The question is whether a short, accurate, personal response can arrive fast enough for a live conversation.

## What leaves the Mac

For this separate experiment, only the interactive test connects to OpenAI. Start it explicitly and review the connection page. Use the [open-source sign-in flow](https://developers.openai.com/siwc/token-sharing-open-source/sign-in) and an HTTP callback on 127.0.0.1. The OAuth issuer handles sign-in, consent, key discovery, exchange and revocation. Check the identity, the registered account and the plan permission separately.

Sign-in [does not provide chat history or memory](https://help.openai.com/en/articles/20001410-sign-in-with-chatgpt). The [model catalog and streaming text endpoint](https://developers.openai.com/siwc/token-sharing-open-source/models-and-inference) use the selected ChatGPT plan. Eligible requests consume plan limits and may use credits according to [your settings](https://chatgpt.com/settings/usage). The pilot never purchases credits, changes limits or switches to API billing. Audio stays local.

After sign-in, review the model and the exact test inputs. Run the synthetic check alone or explicitly authorize the comparison. The comparison alternates paired questions with and without reviewed notes. Each personal question in the profile arm sends all reviewed facts. Some questions include context of their own. No answer key, expected citation, calendar, email, files, service tools or past replies are sent. A fresh request uses `store: false`. That flag does not determine all service retention policies.

The pilot keeps OAuth tokens in memory. On exit it attempts to revoke the renewable session. The private pilot directory keeps an opaque host ID, the issued client registration, a digest of the account identity and the results. Run a separate pilot directory for a different test account. Keep those files out of the repository. Remove the connection in ChatGPT if revocation fails.

## Run the pilot

Use Node.js 22.12 or later in this folder. These commands install the locked dependency, test the protocol with fictional data and start a loopback server with the fictional profile. The live sign-in is optional and requires an eligible account.

```sh
cd features/Meeting/pilot
npm ci --ignore-scripts --no-fund --no-audit
npm test
folder="$(mktemp -d)"
install -m 600 example.json "$folder/profile.json"
node pilot.mjs "$folder" "$folder/profile.json"
```

Open the private address in your system browser on this Mac. Choose **Continue with ChatGPT**, review the OpenAI permissions, then choose a model. The unchecked option sends one connection test. Checking the box approves the comparison shown on that screen. Keep the terminal running. The server expires after 30 minutes and attempts to revoke the renewable session when it stops. A force-quit cannot guarantee revocation.

Use a dedicated owner-only folder per account and reuse it on later runs to keep the host ID and registration stable. Keep real profiles outside this repository. To repeat with your own data, provide a private file following the example format. The limit is 10 facts, 10 personal questions, 2 coding prompts and 5 optional transcripts. The optional replay measurement records speech time from an earlier run. Never paste API keys or OAuth tokens into this file.

An output file named `result-<id>.json` contains model names, each question and answer, the provisional scoring result, timing, the failed attempt if any, and the revocation outcome. It may contain personal information. The pilot excludes tokens and authorization codes from logs and files.

## Evaluating the result

Treat automatic matches as a first pass. Check that every personal claim follows from the cited fact, that unsupported questions stay unanswered and that a correction overrides an earlier assumption. Report recall and correct abstentions separately. Score general coding questions independently.

Time the first streamed text, a usable opening, and completion separately. Validate event framing and the completion event even if the HTTP media type differs. Count how many reads actually contained text. When a complete Responses object arrives as one JSON document, record total time alone and mark the reply as buffered. Never infer an earlier streaming time from the number of words. The first text may be a citation alone. Six words and sentence punctuation are timing markers only. Exclude unsupported and incomplete suggestions when measuring useful replies, and report their counts. For personal statements, a matching citation is necessary and a human must check the content. Test the combined path with a local transcript. Report speech and model timing separately when they were measured in separate runs. Use the time of the last spoken word as the end-to-end starting point.

For speaker labels, preserve separate microphone and call tracks, measure overlap, and keep speaker numbers local to each call. Calendar invitations describe who was invited. Assign a real name only after confirmation. A tentative speaker change must never by itself trigger an answer.
