# Check for Updates…

The [Toolbox menu](../../images/Updates/menu.png) opens the standard Sparkle update window. It shows [what changed](../../images/Updates/update.png) or confirms [Toolbox is current](../../images/Updates/latest.png). The [Settings switch](../../images/Updates/settings-dark.png) starts off. Turning it on checks only at launch and only if at least 24 hours have passed since the last check attempt. A manual check is always available in the release app.

## What leaves the Mac

Sparkle requests `appcast.xml` from [the latest published GitHub release](https://github.com/stozo04/Mac-Toolbox/releases/latest). It follows GitHub’s download redirects. The request identifies the app and version. System profiling is off. The notes are in the signed feed. Only an explicit install request downloads the disk image from that release. Toolbox never sends logs or user files with these requests.

The feed must match Toolbox’s bundle identifier and pass signature verification. Sparkle checks the disk image before opening it and handles installation and relaunch through the normal quit path. A [failed signature check](../../images/Updates/rejected.png) leaves the existing copy in place. See [release setup](../../docs/release.md) for signing and publishing.

## Verification

- Run `swift test --filter AppUpdatesTests` for version ordering, the launch limit, manual checks and failure levels.
- Run `python3 -B .github/scripts/test_release_bridge.py` and `.github/scripts/test-release.sh` for release checks.
- For a local rehearsal, use disposable bundles with a separate bundle identifier, matching test feed and test key. Check an equal version, an upgrade, a second launch within 24 hours, and a modified feed and disk image. Confirm the relaunched version, then inspect the console and the local **updates** log entries. Keep test releases off GitHub.
