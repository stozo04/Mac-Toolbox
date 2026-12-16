# Release Toolbox

Merge an app change with a version bump into main. CI runs Scripts, calls Tag version and starts Release Toolbox for the commit introducing the new version. A documentation merge does not release anything. No manual approval or separate Windows Manager release is needed.

## What runs

1. Tag version creates the lightweight version tag on main. A conflicting tag stops the run. The release workflow queues builds so a second merge can use the first release as its notes baseline.
2. A fresh Apple silicon Mac builds the tagged revision. It runs SwiftLint, compiles the app and tests, runs the tests, packages the DMG, then mounts it read-only and checks the app version and signatures. It saves the DMG, SHA-256 file, release notes, commit and previous version together.
3. The publishing job runs in the main-only `release` environment with a job-scoped GitHub token. It checks the tag and artifact digest again, publishes the same files, downloads both assets and verifies their checksums. It checks GitHub Latest when publishing the newest version. The build job has read access only. No personal token is required.
4. Open **Actions → CI** for the merge commit and follow the release URL in the publish step. Check [Latest](https://github.com/stozo04/Mac-Toolbox/releases/latest) for the expected version, notes, versioned Apple silicon DMG and matching `.sha256` file. After downloading both, run `shasum -a 256 -c Toolbox-X.Y.Z-macOS-Apple-Silicon.dmg.sha256` in their folder.

The app is ad-hoc signed and has no Developer ID or Apple notarization. The signature and checksums check integrity. The automatic checks do not exercise first launch, macOS permission prompts or interactive rollback.

## Pause and recover

- Set the repository Actions variable `PAUSE_RELEASES` to `true` to skip future automatic releases. Cancel an active run separately if needed. Remove the variable to resume. Restrict the release environment to the main branch with no administrator bypass or required reviewers.
- Rehearse locally with `scripts/release.sh vX.Y.Z --dry-run` or run **Actions → Release Toolbox** on main with promotion unchecked. For a missed release inspect the tag, existing drafts and public releases first. If nothing was created, retry the failed job or manually run the workflow with promotion checked. A conflicting tag or interrupted draft requires maintainer review. Never overwrite a tag or asset.
- If the tag push failed because GitHub rejected workflow changes, inspect the exact commit shown in the Tag version log. A maintainer with workflow permission can push that missing tag and retry the failed job.
- For a bad download, pause releases and identify the last known-good version. Check its DMG against the recorded SHA-256, quit Toolbox, move the faulty app to the Trash and copy the previous app into the same folder. Keep user data intact. Verify version and settings after launch. Ship corrections as a new version.
