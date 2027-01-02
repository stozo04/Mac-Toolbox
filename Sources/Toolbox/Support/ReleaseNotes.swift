import Foundation

/// The app's version and its release history: the single source of truth.
///
/// Every PR bumps `AppVersion.current` and adds a `Release` at the TOP of `ReleaseNotes.all` (see AGENTS.md,
/// "Versioning"). `scripts/make-app.sh` reads the version from this file for Info.plist, and
/// `scripts/check-version-bump.sh` (the "Version bumped" CI job) fails if the version did not go up or the notes are missing.
enum AppVersion {
    static let current = "0.31.0"
}

struct Release: Identifiable, Equatable {
    enum Kind: String { case new = "New", improved = "Improved", fixed = "Fixed", removed = "Removed" }

    struct Change: Hashable {
        let kind: Kind
        let text: String
    }

    let version: String
    /// yyyy-MM-dd
    let date: String
    let changes: [Change]

    var id: String { version }
}

enum ReleaseNotes {
    /// Newest first. The first entry's version must equal `AppVersion.current`.
    static let all: [Release] = [
        Release(version: "0.31.0", date: "2027-01-01", changes: [
            .init(kind: .new, text: "In Annotate Screenshot, hover with the pink Eraser (X) to preview a cut, then click or drag to erase part of a mark. The rest stays editable."),
            .init(kind: .improved, text: "Hover over a drawing tool to see its name and keyboard shortcut.")
        ]),
        Release(version: "0.30.1", date: "2026-12-30", changes: [
            .init(kind: .improved, text: "The Mac Toolbox installer now shows exactly where to drag the app into Applications.")
        ]),
        Release(version: "0.30.0", date: "2026-12-30", changes: [
            .init(kind: .new, text: "Choose Check for Updates… in the Toolbox menu to see what’s new and install a verified update. Turn on daily checks at launch in Settings."),
            .init(kind: .fixed, text: "Meeting can ask for Calendar access again without disconnecting your saved calendar.")
        ]),
        Release(version: "0.29.0", date: "2026-12-30", changes: [
            .init(kind: .new, text: "Start a Blank Canvas in Annotate Screenshot. Draw in any direction, label shapes, add pictures and save an editable copy in Downloads."),
            .init(kind: .new, text: "Choose one-way or two-way arrows. On a canvas, arrows stay connected as you move or resize shapes."),
            .init(kind: .new, text: "Work in full screen, hide the right panel and move the drawing preview out of your way."),
            .init(kind: .improved, text: "Copy and Export are in the annotation toolbar. Choose PNG or JPEG when you export."),
            .init(kind: .fixed, text: "The right panel keeps file controls in reach even in a small window."),
            .init(kind: .fixed, text: "Each Toolbox window keeps its own drawing or screenshot and responds only to its own editing shortcuts.")
        ]),
        Release(version: "0.28.1", date: "2026-12-30", changes: [
            .init(kind: .improved, text: "When Meeting can’t read your calendar, the Logs page says why, such as calendar access being off, without recording event details."),
        ]),
        Release(version: "0.28.0", date: "2026-12-29", changes: [
            .init(kind: .improved, text: "Live guidance opens with short talking points. Use the info button for the question and sources in the meeting or in Compact."),
            .init(kind: .new, text: "When you get stuck or miss part of a question, Meeting Assistant can add a next step below your talking points."),
            .init(kind: .fixed, text: "Meeting Assistant checks separate speakerphone turns even when both connections are busy and tells ChatGPT when an answer is visible."),
            .init(kind: .fixed, text: "A rejected preview on a shared microphone no longer clears a valid answer or reopens one you dismissed."),
            .init(kind: .fixed, text: "Meeting Assistant keeps private introductions and questions for other guests out of overlapping drafts sent for guidance."),
            .init(kind: .fixed, text: "Changing the meeting folder while notes finish saving keeps the notes with the meeting."),
            .init(kind: .fixed, text: "Speakerphone calls with one microphone no longer label everyone as you. You can name a line without renaming both sides."),
            .init(kind: .fixed, text: "Correcting a name during a meeting also updates pending guidance so you don’t get an answer to another guest’s question."),
            .init(kind: .improved, text: "NVIDIA can separate a question and quick reply on one microphone. Buffered speech no longer counts as silence."),
            .init(kind: .improved, text: "Generated notes lead with next steps when available. History marks draft speech separately from interrupted recordings."),
            .init(kind: .new, text: "Link one Interview folder to reuse your résumé for every interview. Put each job description in a subfolder named for the company."),
            .init(kind: .improved, text: "Turn off Include practice to leave all saved rehearsal examples out of the current meeting without removing your facts or files."),
            .init(kind: .fixed, text: "Unchecked files stay excluded when you change companies, even if you added the same file before linking its folder."),
            .init(kind: .new, text: "Meeting Evals compares answer quality and speed in a ten-minute mock interview. See how often useful guidance appeared in under 800 ms and before the reply."),
            .init(kind: .new, text: "Request Fast mode in Meeting Settings. In Evals, compare quality and speed with Fast mode off and on, and see which speed ChatGPT reported."),
            .init(kind: .improved, text: "Meeting Assistant can show a short fact you approved in your own words, including important qualifications."),
            .init(kind: .improved, text: "Meeting Metrics shows how many live answers were ready in under 800 ms and how much time went to waiting for ChatGPT’s first text."),
            .init(kind: .fixed, text: "Meeting Metrics excludes withdrawn drafts and waits for the sixth word to stop changing before counting an opening."),
            .init(kind: .fixed, text: "ChatGPT progress messages stay hidden and prevent an interrupted request from being sent again."),
            .init(kind: .fixed, text: "Meeting Assistant keeps listening when ChatGPT finishes a check with an empty answer."),
            .init(kind: .fixed, text: "Changing your meeting folder keeps any settings you updated while the files were copying."),
            .init(kind: .fixed, text: "Meeting Assistant stops sharing on access or usage errors, even when an earlier request is still finishing."),
            .init(kind: .fixed, text: "Meeting Assistant keeps filtered introductions out of shortened requests and discards answers when the introduction changes."),
            .init(kind: .fixed, text: "An earlier version of a sentence is less likely to delay a revised request or hide a correction while you speak.")
        ]),
        Release(version: "0.27.1", date: "2026-12-29", changes: [
            .init(kind: .fixed, text: "Meeting can ask macOS for Calendar access and show events from a calendar you choose."),
            .init(kind: .improved, text: "Choose a calendar synced to your Mac or open Internet Accounts to set up Google. Importing a Google client file is now an advanced option."),
            .init(kind: .improved, text: "Click Current after a saved meeting to prepare the next one. You can still review the transcript and notes in History.")
        ]),
        Release(version: "0.27.0", date: "2026-12-28", changes: [
            .init(kind: .new, text: "After you approve sharing, Meeting Assistant follows both sides of a call and can offer private corrections, reminders and follow-up questions while you speak."),
            .init(kind: .improved, text: "Meeting Assistant can recall earlier decisions and keep a short cue beside your pinned answer."),
            .init(kind: .improved, text: "Meeting Evals shows how often each model and thinking level delivered guidance before the speaker replied in a test call."),
            .init(kind: .fixed, text: "Long questions no longer disappear when NVIDIA starts a new transcription pass.")
        ]),
        Release(version: "0.26.0", date: "2026-12-23", changes: [
            .init(kind: .new, text: "Compare speed and answer length in Meeting → Evals. Choose any column heading for help or Check to see why a reply was flagged."),
            .init(kind: .new, text: "Choose how much reasoning each connected model uses for live guidance in Meeting Settings."),
            .init(kind: .fixed, text: "Meeting keeps guidance visible while you think and recognizes more questions about other people.")
        ]),
        Release(version: "0.25.1", date: "2026-12-23", changes: [
            .init(kind: .improved, text: "Windows Manager no longer logs a warning when it leaves a full-screen window alone. It still asks you to exit Full Screen first."),
        ]),
        Release(version: "0.25.0", date: "2026-12-23", changes: [
            .init(kind: .new, text: "Meeting transcribes calls on your Mac, keeps notes and history, and can fill in meeting details from your calendar."),
            .init(kind: .new, text: "Follow speakers and timestamps, switch between Transcript and Notes, and pause or resume the same meeting."),
            .init(kind: .new, text: "Start from a calendar event or an empty meeting. Choose local transcription alone or add a connected ChatGPT Assistant."),
            .init(kind: .improved, text: "Keep an answer pinned while you speak. Dismiss it yourself or let the Assistant wait for the next speaker or question."),
            .init(kind: .improved, text: "Read live lines in speaking order. Hide brief replies during the call and keep them in the saved transcript."),
            .init(kind: .improved, text: "NVIDIA keeps punctuation and adapts to steady background noise to help separate questions."),
            .init(kind: .new, text: "Generate notes with ChatGPT after reviewing and approving the transcript each time. Your own notes stay separate."),
            .init(kind: .new, text: "Get a live answer or a question to ask, even when you haven’t practiced it. Compare saved and generated replies separately in Settings."),
            .init(kind: .improved, text: "Spoken terms like “dot net” can match .NET in a practice question without changing the transcript."),
            .init(kind: .new, text: "Group interview rounds by company or work meetings by project. Review which sources can help with answers before a call."),
            .init(kind: .new, text: "Create a group before your first call and rename meetings during a call, on the finished transcript or in History."),
            .init(kind: .improved, text: "Preview or exclude sources, add files just for this call, or link a folder to a work project. ChatGPT prepares the approved text as the meeting starts."),
            .init(kind: .new, text: "Move a saved meeting and its notes to Trash from the list, the open meeting or the finished transcript."),
            .init(kind: .fixed, text: "Meeting can capture system audio without screen access on macOS 14.2 or later. Audio errors appear in red with a shortcut to the relevant settings."),
            .init(kind: .improved, text: "Meeting shows separate audio checks, the last NVIDIA warm-up time and when to warm up again."),
            .init(kind: .improved, text: "Meeting reconnects to one saved ChatGPT account when you open it. Disconnect that account to use another."),
            .init(kind: .improved, text: "Selected tabs, segmented controls and radio buttons stay blue throughout Toolbox, even while another window is active."),
            .init(kind: .improved, text: "Meeting highlights errors in red and confirmations in green. Routine messages clear automatically."),
            .init(kind: .improved, text: "Meeting shows successful checks and connections in green, Warm Up in orange and Disconnect in red."),
            .init(kind: .improved, text: "Top-level pages are in alphabetical order with Logs at the end."),
        ]),
        Release(version: "0.24.1", date: "2026-12-21", changes: [
            .init(kind: .improved, text: "When an app keeps a window from moving or resizing, Windows Manager's log now says which app it was and where the window stayed."),
        ]),
        Release(version: "0.24.0", date: "2026-12-18", changes: [
            .init(kind: .new, text: "Turn on Drag over Full Screen in Windows Manager to stack live windows over a full-screen app on another display. Click any window to bring it forward."),
        ]),
        Release(version: "0.23.0", date: "2026-12-18", changes: [
            .init(kind: .new, text: "Drag cards to rearrange All and each tool category. Toolbox remembers the order you choose on this Mac."),
        ]),
        Release(version: "0.22.1", date: "2026-12-17", changes: [
            .init(kind: .fixed, text: "Windows Manager leaves a side unlocked when the window is already in place."),
            .init(kind: .fixed, text: "Moving or resizing a snapped window stops tracking its old lock."),
            .init(kind: .fixed, text: "Wider windows can still snap when an app rounds its size by one point."),
            .init(kind: .fixed, text: "A failed snap no longer turns off snapping the next time you open Toolbox."),
        ]),
        Release(version: "0.22.0", date: "2026-12-17", changes: [
            .init(kind: .new, text: "In Windows Manager, drag a window to either edge and release on a blue target. Click a preview to fill the other half."),
            .init(kind: .improved, text: "Windows Manager keeps equal halves when possible and adjusts the split for wider windows. Messages stay visible for five seconds."),
            .init(kind: .improved, text: "The chooser follows you up and down the edge. Windows Manager remembers whether snapping is on."),
            .init(kind: .fixed, text: "Only windows snapped by Toolbox lock a side. Moving, resizing, minimizing or closing the window frees that side."),
        ]),
        Release(version: "0.21.1", date: "2026-12-16", changes: [
            .init(kind: .improved, text: "Toolbox downloads include a checksum so you can verify the disk image before installing."),
        ]),
        Release(version: "0.21.0", date: "2026-12-16", changes: [
            .init(kind: .new, text: "Windows Manager can send a full-screen window to the Dock when you click its yellow middle button and return it to Full Screen when reopened."),
        ]),
        Release(version: "0.20.0", date: "2026-12-16", changes: [
            .init(kind: .new, text: "Windows Manager in Mac lets you preview, arrange and restore windows on any display. You can undo your last move."),
        ]),
        Release(version: "0.19.5", date: "2026-12-14", changes: [
            .init(kind: .improved, text: "Behind the scenes: more code style warnings are gone, and failing tests now say what they expected. Nothing looks or works differently."),
        ]),
        Release(version: "0.19.4", date: "2026-12-14", changes: [
            .init(kind: .improved, text: "Behind the scenes: Media Info checks whether a video is HDR with the method current macOS versions expect, and a few test warnings are gone. Nothing looks or works differently."),
        ]),
        Release(version: "0.19.3", date: "2026-12-10", changes: [
            .init(kind: .fixed, text: "Quitting while a batch tool is running now cancels it cleanly and removes its empty output folder in Downloads instead of leaving it behind."),
        ]),
        Release(version: "0.19.2", date: "2026-12-09", changes: [
            .init(kind: .fixed, text: "Vault: quitting or locking while a video plays now releases the video cleanly before ejecting instead of falling back to a forced detach."),
        ]),
        Release(version: "0.19.1", date: "2026-12-09", changes: [
            .init(kind: .fixed, text: "Behind the scenes: the Vault Touch ID key test now skips cleanly when the Mac's screen is locked instead of failing. Nothing looks or works differently."),
        ]),
        Release(version: "0.19.0", date: "2026-12-09", changes: [
            .init(kind: .new, text: "Annotate Screenshot: added MS Paint-style Free-Form Select (F) and Rectangle Select (M) to cut, copy, paste, move, or erase parts of a screenshot."),
            .init(kind: .new, text: "Annotate Screenshot: added a New / Clear button (⌘N) next to Delete with a confirmation prompt to clear the current image and return to the upload screen."),
            .init(kind: .improved, text: "Annotate Screenshot: hovering toolbar icons explains what each does, and the empty screen shows a centered Upload, Paste, and Drop box (PNG, JPG, JPEG, HEIC, WebP)."),
        ]),
        Release(version: "0.18.1", date: "2026-12-07", changes: [
            .init(kind: .fixed, text: "Record Screen: Chrome's hidden full-screen toolbar overlays no longer show as duplicate \"Untitled\" windows or make tiny recordings, and full-screen Chrome windows record without black bars."),
            .init(kind: .fixed, text: "Record Screen: the window list now refreshes automatically when you return to Toolbox after popping out a tab or opening a window, and looks up the live window right before recording starts."),
        ]),
        Release(version: "0.18.0", date: "2026-12-04", changes: [
            .init(kind: .new, text: "Vault: download a copy of a photo or video from the viewer, or by right-clicking it in the library. You choose the name and folder, and the original stays in the vault."),
            .init(kind: .new, text: "Vault: drag a corner or side of an open photo or video to make it bigger or smaller on screen. The file itself never changes."),
            .init(kind: .new, text: "Vault: zoom in and out of photos with the − and + buttons, a trackpad pinch or ⌘− and ⌘+, and drag to move around."),
        ]),
        Release(version: "0.17.8", date: "2026-12-01", changes: [
            .init(kind: .fixed, text: "Cancelling a download or conversion, a time limit running out, or quitting now also stops the helper programs it started, such as the ffmpeg that Download Video uses to join sound and picture, so none is left running and writing in the background."),
        ]),
        Release(version: "0.17.7", date: "2026-12-01", changes: [
            .init(kind: .fixed, text: "Compress Video now retries automatically on a brief macOS read hiccup, and records the full system error in Logs if compression still fails."),
        ]),
        Release(version: "0.17.6", date: "2026-12-01", changes: [
            .init(kind: .fixed, text: "Behind the scenes: Vault tests now verify every temporary vault closes after each test and tolerate a slow eject. Nothing looks or works differently."),
        ]),
        Release(version: "0.17.5", date: "2026-11-30", changes: [
            .init(kind: .fixed, text: "Batch tools such as Extract Audio no longer leave an empty dated folder in Downloads after you press Cancel or when nothing could be saved, and starting again after you deleted that folder now makes a new one instead of failing with \"No such file or directory\"."),
        ]),
        Release(version: "0.17.4", date: "2026-11-30", changes: [
            .init(kind: .fixed, text: "Vault: a file that isn't really a photo or video, such as sound saved with an .mp4 name, is now turned away before anything is copied, and the message says why instead of blaming the copy in the vault."),
        ]),
        Release(version: "0.17.3", date: "2026-11-30", changes: [
            .init(kind: .fixed, text: "Behind the scenes: a Vault check that sometimes failed on a busy Mac now waits long enough. Nothing looks or works differently."),
        ]),
        Release(version: "0.17.2", date: "2026-11-30", changes: [
            .init(kind: .fixed, text: "Quitting while a window such as the Vault's Details or Change Password is open now closes it and quits, locking the Vault, instead of doing nothing. This covers the Quit menu, ⌘Q and Quit in the Dock."),
        ]),
        Release(version: "0.17.1", date: "2026-11-30", changes: [
            .init(kind: .fixed, text: "Vault: playable video copies are never written outside the vault if the disk closes mid-check, and a failed case-only rename restores the original name."),
            .init(kind: .fixed, text: "Vault: passwords containing line breaks are rejected before creating a vault or changing its password."),
            .init(kind: .improved, text: "AI Models: moving a model across disks checks its full SHA-256 hash and flushes it to disk before removing the original, and keeps files safe if making the link fails."),
            .init(kind: .fixed, text: "AI Models: malformed GGUF model headers and rapid file-watcher shutdowns can no longer crash the app."),
            .init(kind: .improved, text: "Download Video: downloaded file paths are checked to stay inside the chosen downloads folder."),
        ]),
        Release(version: "0.17.0", date: "2026-11-25", changes: [
            .init(kind: .new, text: "Vault checks the files you add for copies it already holds, and shows every copy side by side so you tick the ones to keep. Copies you don't keep go to the Vault's Trash; new files you don't keep stay where they were."),
            .init(kind: .new, text: "The comparison shows each copy's resolution, codec, bitrate, sound and more, marks what is better and which copy is higher quality, plays videos one at a time or together, and zooms photos together."),
            .init(kind: .improved, text: "Duplicates opens the same comparison for one set or all of them, and remembers the sets you keep whole."),
            .init(kind: .improved, text: "Add to Vault in Download Video leaves a video the Vault already holds in Downloads, and the Vault offers to compare new downloads the next time you open it."),
            .init(kind: .improved, text: "Media Info names the encoder tag instead of showing a code."),
            .init(kind: .removed, text: "Duplicates' Keep This One and Select Extras: the comparison replaces them."),
        ]),
        Release(version: "0.16.6", date: "2026-11-25", changes: [
            .init(kind: .improved, text: "Behind the scenes: the checks run before each change no longer include a code formatter that fought the app's own style. Nothing looks or works differently."),
        ]),
        Release(version: "0.16.5", date: "2026-11-25", changes: [
            .init(kind: .improved, text: "When Record Screen can't see your screen, the Logs page now says why, so a permission problem can be tracked down."),
        ]),
        Release(version: "0.16.4", date: "2026-11-25", changes: [
            .init(kind: .improved, text: "Behind the scenes: the Vault's checks no longer fail when the Mac is busy and a disk takes a little longer to eject. Nothing looks or works differently."),
        ]),
        Release(version: "0.16.3", date: "2026-11-25", changes: [
            .init(kind: .fixed, text: "A Toolbox you build yourself keeps its Screen Recording and Microphone permission after a rebuild, once a signing certificate is set up, instead of asking again every time."),
        ]),
        Release(version: "0.16.2", date: "2026-11-24", changes: [
            .init(kind: .improved, text: "Icons are in color by what they mean: on the Logs page critical is purple, errors red, warnings orange and info blue, and the count tiles, Network Speed Test tiles and info notes are colored too."),
        ]),
        Release(version: "0.16.1", date: "2026-11-24", changes: [
            .init(kind: .fixed, text: "On the home screen, each category's tools are listed right under its description, so the Docs card no longer shows Folio far down at the bottom."),
        ]),
        Release(version: "0.16.0", date: "2026-11-24", changes: [
            .init(kind: .removed, text: "The Text & Speech and Files categories and their eleven tools, none of which had been built: Transcribe, Summarize, Extract Text, Capture Text, Translate, Text to Speech, Ask a Document, QR Code, Batch Rename, Find Duplicates and Zip & Unzip."),
        ]),
        Release(version: "0.15.2", date: "2026-11-24", changes: [
            .init(kind: .improved, text: "Behind the scenes: every change is now built and tested on a Mac before it ships, and each release is built there too. Nothing looks or works differently."),
        ]),
        Release(version: "0.15.1", date: "2026-11-23", changes: [
            .init(kind: .improved, text: "Toolbox now downloads as a disk image for Apple silicon Macs: open it and drag Toolbox into Applications. The release page starts with how to install it."),
        ]),
        Release(version: "0.15.0", date: "2026-11-23", changes: [
            .init(kind: .new, text: "Video: a Scarlet card opens Scarlet, a free AI video editor you drive by talking to Claude Code or Codex. All the Video tools stay."),
            .init(kind: .new, text: "Docs is now one Folio card that opens Folio, a free PDF reader and editor. If Folio or Scarlet isn't installed, its card shows where to download it."),
            .init(kind: .removed, text: "Docs: Scan Document and Redact PDF, and the eleven PDF tools that were never built. Folio reads, signs and edits PDFs, but it does not scan paper or redact text for good."),
        ]),
        Release(version: "0.14.1", date: "2026-11-23", changes: [
            .init(kind: .removed, text: "Behind the scenes: the old online storage for the app's warnings and errors is gone, now that the log lives on your Mac. Nothing looks or works differently."),
        ]),
        Release(version: "0.14.0", date: "2026-11-23", changes: [
            .init(kind: .improved, text: "Logs: each row now says what happened without opening it, such as which page was opened, how many items were indexed or the error itself."),
            .init(kind: .new, text: "Logs: archive a log to hide it from the list and the counts. It is kept, and Show archived brings it back."),
        ]),
        Release(version: "0.13.0", date: "2026-11-23", changes: [
            .init(kind: .new, text: "Logs: a new page that lists everything the app recorded, newest first. Filter by time (1 hour to a week, or all) and by severity, see how many critical, error, warning and info events happened in that time, and open any event to see its details, copy them, or start a GitHub issue filled in with them."),
            .init(kind: .new, text: "Logs: each problem shows what the weekday log check did about it, Open, Issue open, Fix proposed, Fixed, Came back or Watching, with links to the issue and the pull request. An issue you start from a log is picked up by the next check and followed to the pull request that fixes it."),
            .init(kind: .improved, text: "The app's log now stays on your Mac, in its own file kept for 90 days. Warnings and errors are no longer sent to an online database."),
        ]),
        Release(version: "0.12.4", date: "2026-11-23", changes: [
            .init(kind: .improved, text: "Vault: when locking the Vault does not go cleanly because the normal eject was slow or refused, the app now records why and how long it waited, so the cause can be found and fixed."),
        ]),
        Release(version: "0.12.3", date: "2026-11-20", changes: [
            .init(kind: .improved, text: "Download Video: Send to Google now asks which Google Drive folder to use the first time and remembers it. Right-click the button to change the folder."),
        ]),
        Release(version: "0.12.2", date: "2026-11-19", changes: [
            .init(kind: .improved, text: "Behind the scenes: the code that runs the Vault was split into smaller parts that are easier to check. Nothing looks or works differently."),
        ]),
        Release(version: "0.12.1", date: "2026-11-19", changes: [
            .init(kind: .fixed, text: "Behind the scenes: two of the app's own checks could fail by chance on a slow machine. They no longer depend on timing."),
        ]),
        Release(version: "0.12.0", date: "2026-11-19", changes: [
            .init(kind: .new, text: "Download Video: an Add to Vault checkbox beside Send to Google opens your Vault with Touch ID, moves the videos in and makes them searchable, sends them to Google, then locks the Vault again. If Touch ID fails, the videos are still sent, just not added."),
            .init(kind: .new, text: "Vault: \"Use Touch ID to add downloads\" on the unlock screen lets Download Video open the Vault with your fingerprint."),
        ]),
        Release(version: "0.11.9", date: "2026-11-18", changes: [
            .init(kind: .fixed, text: "Vault: locking no longer freezes the app while the disk ejects; the door shows at once and the eject finishes behind it."),
            .init(kind: .fixed, text: "Vault: quitting, sleeping or locking the screen while the vault is still unlocking stops the unlock, so it is never left open behind your back."),
            .init(kind: .fixed, text: "Vault: your Mac does not go to sleep until the vault is locked, or 18 seconds have passed."),
            .init(kind: .fixed, text: "Vault: quitting waits for the vault to lock. If it can't be locked, Toolbox stays open and tells you why; quit again to quit anyway."),
            .init(kind: .fixed, text: "Vault: two copies of Toolbox can no longer open the vault at the same time or eject it from under each other."),
            .init(kind: .improved, text: "Vault: creating the vault and changing its password are never cut short. Quitting while one runs asks you to wait for it; quit again to quit anyway."),
            .init(kind: .fixed, text: "Vault: if the vault can't be ejected after a failed unlock or a crash, Toolbox says it may still be readable instead of showing it as locked."),
            .init(kind: .fixed, text: "Vault: smart search no longer fails with \"disk I/O error\" after the vault was ejected outside Toolbox."),
        ]),
        Release(version: "0.11.8", date: "2026-11-18", changes: [
            .init(kind: .fixed, text: "AI Models stops watching your disk for models when you leave the page. Before, one visit kept it looking for as long as Toolbox was open."),
            .init(kind: .improved, text: "AI Models: coming back to Toolbox looks for new models at most once every 30 seconds instead of every time."),
        ]),
        Release(version: "0.11.7", date: "2026-11-18", changes: [
            .init(kind: .fixed, text: "Vault: a file is never deleted after its copy went to an unprotected folder because the vault closed mid-move; the original is kept."),
            .init(kind: .improved, text: "Vault: each file moved in is saved to the disk before its original is deleted, so a power cut can't lose both."),
            .init(kind: .fixed, text: "Vault: if the vault is ejected from outside Toolbox, the app notices, locks, and says which files were not moved and which had just finished."),
            .init(kind: .fixed, text: "Vault: the door won't open over files left outside the vault in its open folder; it names the folder, shows it in Finder and tells you to move them."),
            .init(kind: .fixed, text: "Vault: an unlock or a vault creation that fails partway no longer leaves a half-open vault or a half-made one behind."),
            .init(kind: .fixed, text: "Vault: a second copy of Toolbox no longer ejects the vault the first copy is using; it asks you to lock it there first."),
            .init(kind: .fixed, text: "Vault: creating a vault can never delete or replace one that already exists."),
            .init(kind: .improved, text: "Vault: moving many files into a big vault is faster, and scrolling a long library uses far less memory."),
            .init(kind: .improved, text: "Vault: search tidies up after deleted files much faster."),
        ]),
        Release(version: "0.11.6", date: "2026-11-18", changes: [
            .init(kind: .fixed, text: "Dropping several files at once always tells you when some were skipped. Before, the note could vanish depending on which file loaded last."),
            .init(kind: .fixed, text: "Storage Explorer no longer freezes while it moves things to the Trash or empties it, and shows that it is working."),
            .init(kind: .fixed, text: "Storage Explorer: a list measured earlier can no longer replace a newer one."),
            .init(kind: .fixed, text: "Color Picker: the palette is always from the image you chose last, and a cleared palette stays cleared."),
            .init(kind: .fixed, text: "Trim Audio: opening another file while one is being saved no longer mixes up the two saves, and closing a file stops reading its waveform."),
            .init(kind: .fixed, text: "Video to GIF: the same video is no longer added twice when it is reached through a link or another path."),
            .init(kind: .fixed, text: "Record Screen: stopping a recording can no longer trip over a frame that is still being handled."),
        ]),
        Release(version: "0.11.4", date: "2026-11-17", changes: [
            .init(kind: .fixed, text: "Cancel now always stops the work: a cancel pressed just as a conversion, trim or download started could be missed, and it then ran to the end."),
            .init(kind: .fixed, text: "Quitting Toolbox stops conversions and downloads that are still running instead of leaving them going in the background."),
            .init(kind: .fixed, text: "A system tool that hangs can no longer leave a Mac tool waiting forever: it is stopped after a time limit, and the message says so."),
            .init(kind: .fixed, text: "Download Video: a cancelled or failed download no longer leaves half-downloaded files in your Downloads folder."),
            .init(kind: .improved, text: "Download Video: Update yt-dlp checks the download against the checksum published with it, and keeps the copy you have if anything goes wrong."),
            .init(kind: .fixed, text: "Burn In Subtitles: cancelling while the speech is being transcribed is no longer shown as a failure."),
            .init(kind: .fixed, text: "Annotate Screenshot: a blurred area can no longer show the blur of the picture you had open before."),
            .init(kind: .fixed, text: "Behind the scenes: problem reports written while earlier ones were being sent are no longer lost."),
        ]),
        Release(version: "0.11.3", date: "2026-11-17", changes: [
            .init(kind: .fixed, text: "Redact PDF: Find & Redact now also reads scanned pages that have a page number on them, and words shown in notes and pictures."),
            .init(kind: .fixed, text: "Redact PDF: if a page could not be searched, the result names the page so you can check it yourself."),
            .init(kind: .improved, text: "Redact PDF: the copy is searched again for the words you covered, and you are told how often one is still there where you left it uncovered."),
            .init(kind: .fixed, text: "Redact PDF: a copy can no longer be saved over the original through a hard link or another name for the same file."),
            .init(kind: .improved, text: "Redact Image: Find & Cover uses Black Box unless you picked a style, and warns when you blur or pixelate found text, which can sometimes be undone."),
            .init(kind: .fixed, text: "Trim Video: trimming the same video twice no longer replaces the first clip."),
            .init(kind: .fixed, text: "If the output folder in Downloads cannot be created, tools now say so once instead of failing every file."),
            .init(kind: .fixed, text: "Wi-Fi Password & QR and Annotate Screenshot now tell you when the QR code or the dragged image could not be saved."),
            .init(kind: .fixed, text: "Behind the scenes: error reports no longer include the part of a web link after the question mark."),
        ]),
        Release(version: "0.11.2", date: "2026-11-17", changes: [
            .init(kind: .fixed, text: "Behind the scenes: the app's automatic checks no longer leave settings files on your Mac or replace what you copied."),
            .init(kind: .fixed, text: "Mute Video, Burn In Subtitles and Transcribe: clearing or cancelling just as a file starts no longer quits the app."),
            .init(kind: .fixed, text: "Batch tools: files from a list you cleared no longer turn up in the folder of the next run started in the same second."),
        ]),
        Release(version: "0.11.1", date: "2026-11-17", changes: [
            .init(kind: .fixed, text: "Behind the scenes: the Keep Awake checks wait for macOS to list a new sleep block, so an automatic check no longer stops all the others."),
        ]),
        Release(version: "0.11.0", date: "2026-11-17", changes: [
            .init(kind: .new, text: "Trim Audio: drop a song or recording, drag the handles on its waveform (or type the times) and save just the part you want."),
            .init(kind: .new, text: "Trim Audio: add a fade in or fade out, hear it before you save, and keep the original format or save as MP3, M4A, WAV, FLAC or AIFF."),
            .init(kind: .new, text: "Trim Audio: with no fades and the same format, the sound is kept exactly as it was, only shorter."),
        ]),
        Release(version: "0.10.2", date: "2026-11-17", changes: [
            .init(kind: .fixed, text: "If you close the Toolbox window, clicking Toolbox in the Dock opens it again instead of showing nothing."),
        ]),
        Release(version: "0.10.1", date: "2026-11-17", changes: [
            .init(kind: .fixed, text: "Clicking Clear while a batch is working, then starting a new one, no longer lets the old batch end the new one early or start a second copy of it. This covers Mute Video, Resize Video, Video to GIF, Burn In Subtitles and the Images tools."),
        ]),
        Release(version: "0.10.0", date: "2026-11-17", changes: [
            .init(kind: .new, text: "Extract Audio: save the soundtrack of one video or a whole folder as M4A, MP3, WAV or AIFF, at the bitrate you choose."),
            .init(kind: .new, text: "Extract Audio: when a video already has AAC sound, the M4A is a straight copy, so it sounds exactly like the original."),
        ]),
        Release(version: "0.9.1", date: "2026-11-16", changes: [
            .init(kind: .fixed, text: "Vault: copies you selected in Duplicates are no longer still selected when you switch back to Library, where Delete removes files for good."),
            .init(kind: .fixed, text: "Vault: Move to Trash in Duplicates moves exactly the copies the confirmation counted, even if the duplicate list refreshes while it is open."),
        ]),
        Release(version: "0.9.0", date: "2026-11-16", changes: [
            .init(kind: .new, text: "Vault: in Duplicates, click Select, pick as many copies as you like and move them all to the vault's Trash at once. Select Extras picks every copy but the largest in each set."),
            .init(kind: .new, text: "Vault: Select All picks everything shown in the library, so you can delete many photos and videos at once."),
        ]),
        Release(version: "0.8.1", date: "2026-11-12", changes: [
            .init(kind: .fixed, text: "Vault: after a rename, Details acts on the renamed file, and Add to Search stays first in line when search restarts."),
            .init(kind: .improved, text: "Behind the scenes: updates to the build and test setup no longer need a new app version, so they can go out without an app release."),
        ]),
        Release(version: "0.8.0", date: "2026-11-12", changes: [
            .init(kind: .new, text: "Vault: right-click a photo or video and choose Details to see its size, length, resolution, codecs and sound, and to rename it."),
            .init(kind: .new, text: "Vault: Details shows whether a file is in smart search, and Add to Search puts it at the front of the queue. Press ⌘I in the viewer to open it."),
        ]),
        Release(version: "0.7.1", date: "2026-11-12", changes: [
            .init(kind: .fixed, text: "Vault: Duplicates also finds the same video saved twice under different names, like a TikTok saved once by its ID and once by its caption."),
            .init(kind: .improved, text: "Vault: each set in Duplicates is marked Exact or Likely, and likely copies show their file sizes so you can pick the better one to keep."),
        ]),
        Release(version: "0.7.0", date: "2026-11-12", changes: [
            .init(kind: .new, text: "Vault: show All, Images or Videos, each with its count, and sort videos from shortest to longest or longest to shortest."),
            .init(kind: .new, text: "Vault: a Duplicates view finds photos and videos that are exact copies of each other. Pick the one to keep and the others go to the vault's own Trash, where you can put them back or empty it."),
            .init(kind: .fixed, text: "Vault: videos with MP3 sound (common in TikTok downloads) no longer play silently, and what they say can be searched."),
            .init(kind: .improved, text: "Vault: video tiles show how long each video is."),
            .init(kind: .fixed, text: "Vault: videos always play from the beginning. Opening one from search results no longer jumps partway in, and tiles no longer show 0:00."),
        ]),
        Release(version: "0.6.2", date: "2026-11-12", changes: [
            .init(kind: .fixed, text: "Compress Video: stopping a compression no longer leaves a hidden scratch file next to your video."),
        ]),
        Release(version: "0.6.1", date: "2026-11-12", changes: [
            .init(kind: .improved, text: "Behind the scenes: the automatic build checks now use fixed, verified versions of their tools."),
        ]),
        Release(version: "0.6.0", date: "2026-11-12", changes: [
            .init(kind: .new, text: "Vault smart search: describe what you're looking for, like \"beach at sunset\", and the Vault finds the photos and videos that show it."),
            .init(kind: .new, text: "Search finds moments inside videos too, by what they show or say, and opens the video right at that moment."),
            .init(kind: .new, text: "Search runs on your Mac with EmbeddingGemma 2. It uses DigUp's copy of the model when you have DigUp, or downloads it once."),
            .init(kind: .improved, text: "The Vault's Lock button is red."),
            .init(kind: .removed, text: "Toolbox now runs on Apple silicon Macs only."),
        ]),
        Release(version: "0.5.0", date: "2026-11-12", changes: [
            .init(kind: .new, text: "Vault: a password-protected, hidden place for photos and videos. Unlock the vault door to open it."),
            .init(kind: .new, text: "Vault keeps everything in an encrypted disk image, so even in Finder it only opens with your password."),
            .init(kind: .new, text: "Adding to the Vault moves files in: each original is deleted once its copy in the vault has been checked."),
            .init(kind: .new, text: "Vault viewer: step through photos and videos with the arrow buttons or the arrow keys."),
            .init(kind: .new, text: "The Vault locks when you leave the page, lock your screen, the Mac sleeps or Toolbox quits."),
        ]),
        Release(version: "0.4.1", date: "2026-11-11", changes: [
            .init(kind: .fixed, text: "Download Video no longer gets stuck on a finished download that never shows as done."),
        ]),
        Release(version: "0.4.0", date: "2026-11-11", changes: [
            .init(kind: .improved, text: "Download Video saves each link at the highest resolution and frame rate it has (4K on YouTube, 1080p on TikTok) in a format your Mac plays."),
            .init(kind: .improved, text: "Download Video shows the resolution, frame rate and format of every download, and warns when only a format QuickTime can't open was available."),
            .init(kind: .new, text: "Download Video has a Most compatible switch for H.264 files that play on older devices and in video editors."),
            .init(kind: .fixed, text: "YouTube downloads keep finding every format when Toolbox is opened from the Dock."),
        ]),
        Release(version: "0.3.0", date: "2026-11-11", changes: [
            .init(kind: .improved, text: "AI Models shows a downloaded model that is a folder of files as one model, with its size, bits and whether it can see pictures."),
            .init(kind: .new, text: "AI Models recognizes video models such as LTX and lists them under Video creation."),
            .init(kind: .improved, text: "AI Models also watches the models folder in your home folder."),
        ]),
        Release(version: "0.2.1", date: "2026-11-11", changes: [
            .init(kind: .improved, text: "Extract Frames has a Show in Finder button once frames are saved, which opens the folder they went to."),
        ]),
        Release(version: "0.2.0", date: "2026-11-10", changes: [
            .init(kind: .new, text: "The version now shows in the bottom-right corner. Click it to see what changed in each release."),
            .init(kind: .new, text: "Video: Record Screen, Trim Video, Video to GIF, Resize Video, Compress Video, Media Info, Mute Video, Burn In Subtitles and Extract Frames."),
            .init(kind: .new, text: "Images: Convert, Compress, Resize and Rotate Images, Blur Faces, Beautify and Annotate Screenshot, Remove Background, Remove Metadata, Redact Image and Color Picker."),
            .init(kind: .new, text: "Docs: Redact PDF and Scan Document."),
            .init(kind: .new, text: "Mac: all 14 Mac tools, from Keep Awake to Storage Explorer."),
            .init(kind: .new, text: "AI Models lists the real models on your Mac, which apps use them, and can gather them into one folder."),
            .init(kind: .improved, text: "Download Video saves to Downloads, can send to Google Drive, and Clear moves files to the Trash."),
            .init(kind: .improved, text: "Show in Finder is the same eye button everywhere."),
            .init(kind: .improved, text: "Failures are logged in more detail so they can be fixed without asking you."),
            .init(kind: .fixed, text: "Keep Awake no longer lets the Mac sleep when the power source changes."),
            .init(kind: .removed, text: "The Developer category, Replace Audio and Battery Health."),
        ]),
        Release(version: "0.1.1", date: "2026-10-26", changes: [
            .init(kind: .new, text: "App icon."),
        ]),
        Release(version: "0.1.0", date: "2026-10-26", changes: [
            .init(kind: .new, text: "First build: home screen, categories, search, favorites and dark/light mode."),
            .init(kind: .new, text: "Download Video, with yt-dlp and ffmpeg inside the app."),
            .init(kind: .new, text: "AI Models page."),
        ]),
    ]
}

/// Semantic version comparison (MAJOR.MINOR.PATCH).
enum SemVer {
    static func parse(_ s: String) -> [Int]? {
        let fields = s.split(separator: ".", omittingEmptySubsequences: false)
        let numbers = fields.compactMap { $0.allSatisfy(\.isASCIIDigit) ? Int($0) : nil }
        return fields.count == 3 && numbers.count == 3 ? numbers : nil
    }

    static func isGreater(_ a: String, than b: String) -> Bool {
        guard let x = parse(a), let y = parse(b) else { return false }
        return y.lexicographicallyPrecedes(x)
    }
}

private extension Character {
    var isASCIIDigit: Bool { ("0"..."9").contains(self) }
}
