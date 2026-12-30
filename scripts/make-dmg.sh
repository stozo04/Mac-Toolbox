#!/bin/bash
set -euo pipefail

app="${1:?Expected Toolbox.app}"
out="${2:?Expected output DMG}"
tools="$(cd "$(dirname "$0")/dmg" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

python3 -I -c 'import sys; sys.version_info >= (3, 11) or sys.exit("Packaging Mac Toolbox requires Python 3.11 or later.")'
python3 -I -m venv "$work/venv"
python="$work/venv/bin/python"
"$python" -I -m pip --isolated --disable-pip-version-check install --quiet --require-hashes \
  --no-deps --only-binary=:all: -r "$tools/requirements.txt"
"$python" -I "$tools/package.py" "$app" "$work/Toolbox.dmg"
hdiutil verify -quiet "$work/Toolbox.dmg"
mv "$work/Toolbox.dmg" "$out"
