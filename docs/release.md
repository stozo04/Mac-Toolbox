# Release Toolbox

Merge a version bump into main. CI runs Scripts and Tag version on Linux. The release Mac checks for new tags every five minutes and at login. It handles versions in order starting at v0.21.1. While the Mac is asleep, logged out or offline the release waits. GitHub uses Ubuntu to publish the result. There is no hosted Mac job or manual approval.

## Set up one release Mac

Use a trusted Apple silicon account with Xcode, Homebrew, SwiftLint, CMake, Python 3.11 or later with venv and pip, and GitHub CLI. Sign in to GitHub CLI as the repository owner with permission to read Actions variables, upload drafts and dispatch workflows. The owner ID is checked on both ends. Keep GitHub’s release environment restricted to the main branch. Protect version tags against updates and deletion.

Only enable this if you trust all code merged to main. Builds and tests run with this Mac account’s file and keychain access. The agent does not accept jobs from PRs. For additional isolation use a dedicated account. It never installs a build over the local app.

From a reviewed checkout run the following command with the full SHA of the reviewed main revision.

```sh
.github/scripts/install-release-agent.sh FULL_MAIN_SHA
```

The installer creates a separate clone under `~/Library/Application Support/ToolboxRelease/checkout` and loads `~/Library/LaunchAgents/com.toolbox.release.plist`. The controller stays pinned to that reviewed revision. When changing the controller or notes renderer, unload the idle agent and repeat installation with the new reviewed SHA. Future tagged app builds use temporary worktrees.

## Enable signed updates on the release Mac

Before merging the first release with Sparkle, wait for any release in progress to finish, then unload the old agent using the command under **Pause and recover**. The old agent only uploads two files and would leave an incomplete draft. After merging, run the installer above with the reviewed main commit. This is a one-time change to the pinned controller. The agent picks up the new tag automatically.

The release account needs the existing **com.toolbox.app.sparkle** key in its login Keychain. Keep a secure backup of this private key separate from the repository. Check the public half against `SUPublicEDKey` in `scripts/make-app.sh` with the following commands.

```sh
swift package resolve
.build/artifacts/sparkle/Sparkle/bin/generate_keys --account com.toolbox.app.sparkle -p
```

On a replacement Mac, use [Sparkle’s key import instructions](https://sparkle-project.org/documentation/) with the same account and key. Replacing the key breaks updates for existing installations. Allow the verified Sparkle signing tools to read this key if macOS prompts. No signing secret goes to GitHub.

The first version with the updater must be installed manually. After that, **Toolbox → Check for Updates…** reads the signed [feed on the latest GitHub release](https://github.com/stozo04/Mac-Toolbox/releases/latest/download/appcast.xml). Launch checks are opt-in. Toolbox Preview and command-line builds do not install production releases.

## Mac Toolbox installer

The tagged build runs `scripts/make-dmg.sh`. It installs [dmgbuild](https://dmgbuild.readthedocs.io/en/stable/) and its dependencies in a temporary environment from pinned wheels with verified hashes. The build needs access to PyPI. Finder does not need to be running.

The [installer](../images/Updates/installer.png) displays **Mac Toolbox** in Finder. Keep the file named `Toolbox.app` so a manual replacement and an in-app update both target the existing app. The build checks the signed app, the Applications link, the background and the icon positions on the finished disk image.

## What is verified

- The Mac checks the tag points at the version change on main and that Scripts and Tag version passed for that push. It pins the local tag and runs `scripts/release.sh vX.Y.Z --dry-run`. That runs SwiftLint, builds, tests and packages the tagged app, then checks the version and signatures inside the mounted image.
- The release script checks the embedded public key and verification settings. Sparkle signs and verifies the exact DMG and an `appcast.xml` containing its version, download link, signature and release notes. A completed build log binds the DMG, checksum, feed, notes, commit and previous version together.
- The Mac uploads a draft and dispatches **Release Toolbox** on main with the draft ID, tag, commit and SHA-256 values for the DMG and feed. GitHub rechecks the commit, uploader, notes, draft and all three downloads before publishing. It downloads the public assets again and checks [Latest](https://github.com/stozo04/Mac-Toolbox/releases/latest).
- The app is ad-hoc signed and has no Apple notarization. Only builds without an Apple Team ID use [Apple’s library validation exception](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.security.cs.disable-library-validation) to load the embedded Sparkle framework. This relaxes the runtime check on libraries that Toolbox loads. All builds still require signed feeds and disk images. Test first launch, macOS permission prompts and rollback separately.

## Pause and recover

Set the repository Actions variable `PAUSE_RELEASES` to `true` to pause new uploads and publication. Cancel an already running publishing workflow separately. Remove the variable to resume. To stop the local agent when idle, run the following.

```sh
launchctl bootout "gui/$(id -u)" "$HOME/Library/LaunchAgents/com.toolbox.release.plist"
```

Inspect `agent.log` and `vX.Y.Z.log` in the release folder. A failed or altered build stops the queue. After diagnosis, archive the failed log under another name to rebuild. Never reuse a failed build or overwrite a tag or asset.

If dispatch fails, the next check retries `pending.json`. If a draft exists and the dispatch already went through, inspect Actions and the corresponding `vX.Y.Z.sent` file. Retry a failed job only if the draft still matches. For an interrupted upload, inspect the draft, compare all three assets with the local files, and resolve any incomplete upload with the maintainer. To send a verified intact draft again, use **Release Toolbox → Run workflow** on main with its numeric draft ID, version tag, full commit SHA and local SHA-256 values for both the DMG and `appcast.xml`. If publication succeeded but verification failed, compare the live files before doing anything else.

For a bad download, pause releases and identify the last known-good version. Check its DMG against the recorded SHA-256, quit Toolbox, move the faulty app to the Trash and copy the previous app into the same folder. Keep user data intact. Verify version and settings after launch. Ship corrections as a new version.
