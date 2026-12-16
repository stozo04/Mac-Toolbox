#!/bin/bash
# Install a reviewed revision once. Future builds use temporary tagged worktrees.
set -euo pipefail
umask 077
revision="${1:?Supply the reviewed full main commit}"
[[ "$revision" =~ ^[0-9a-f]{40}$ ]] || exit 2
base="$HOME/Library/Application Support/ToolboxRelease"
repo="https://github.com/stozo04/Mac-Toolbox.git"
label="com.toolbox.release"
domain="gui/$(id -u)"
plist="$HOME/Library/LaunchAgents/$label.plist"
mkdir -p "$base" "$HOME/Library/LaunchAgents"
cd "$base"
if [ ! -d checkout ]; then git clone --single-branch --branch main "$repo" checkout; fi
cd checkout
[ "$(git remote get-url origin)" = "$repo" ]
[ -z "$(git status --porcelain)" ] || { echo "Release checkout has local changes."; exit 1; }
git fetch --no-tags origin main:refs/remotes/origin/main
git merge-base --is-ancestor "$revision" origin/main
git cat-file -e "$revision:.github/scripts/release_bridge.py"
if launchctl print "$domain/$label" > /dev/null 2>&1; then
  echo "Unload the existing agent when it is idle before updating."
  exit 1
fi
git switch --detach "$revision"
/usr/bin/python3 - "$plist" "$label" "$base" <<'PY'
import plistlib
import sys
from pathlib import Path

path, label, base = sys.argv[1:]
script = Path(base) / "checkout/.github/scripts/release_bridge.py"
with open(path, "wb") as stream:
    plistlib.dump(dict(
        Label=label, ProgramArguments=["/usr/bin/python3", "-B", str(script), "stage"],
        RunAtLoad=True, StartInterval=300, ProcessType="Background",
        EnvironmentVariables={"PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
                              "GH_PROMPT_DISABLED": "1", "GIT_TERMINAL_PROMPT": "0"},
        StandardOutPath=base + "/agent.log", StandardErrorPath=base + "/agent.log"
    ), stream)
PY
plutil -lint "$plist"
launchctl bootstrap "$domain" "$plist"
