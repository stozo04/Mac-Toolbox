#!/bin/bash
# Exercise promotion without networking, a signing identity or release credentials.
set -euo pipefail
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir -p "$work"/{candidate,bin,scripts/lib}
cp scripts/release.sh "$work/scripts/"
cp scripts/lib/checks.sh "$work/scripts/lib/"
# Simulate a version bump, a retry and a later docs merge against a local remote.
tag_script="$PWD/.github/scripts/tag-version.sh"
cd "$work"
git init -q --bare remote.git
git init -q -b main repo
(
  cd repo
  git config user.name Tester
  git config user.email test@example.org
  git remote add origin "$work/remote.git"
  file=Sources/Toolbox/Support/ReleaseNotes.swift
  mkdir -p "$(dirname "$file")"
  for version in 1.2.2 1.2.3; do
    echo "static let current = \"$version\"" > "$file"
    git add "$file"
    git commit -qm "Version $version"
  done
  export GITHUB_OUTPUT="$work/tag-output"
  for attempt in first retry; do
    echo "Tag check: $attempt"
    : > "$GITHUB_OUTPUT"
    "$tag_script" HEAD
    grep -Fx 'version_tag=v1.2.3' "$GITHUB_OUTPUT"
  done
  git commit -q --allow-empty -m "Docs only"
  : > "$GITHUB_OUTPUT"
  "$tag_script" HEAD
  [ ! -s "$GITHUB_OUTPUT" ]
)
export RUNNER_TEMP="$work" GITHUB_ACTIONS=true GITHUB_REF=refs/heads/main GH_TOKEN=fixture
unset GH_REPO
asset=Toolbox-1.2.3-macOS-Apple-Silicon.dmg
echo fixture > "candidate/$asset"
echo feed > candidate/appcast.xml
echo v1.2.2 > candidate/previous
echo notes > candidate/notes.md
echo revision > candidate/commit
(cd candidate && shasum -a 256 "$asset" > "$asset.sha256")
reject() {
  if "$@" > "$work/output" 2>&1; then echo "Unexpected success: $*"; exit 1; fi
}
cat > bin/uname <<'STUB'
#!/bin/bash
if [ "$1" = -m ]; then echo arm64; else echo Darwin; fi
STUB
cat > bin/git <<'STUB'
#!/bin/bash
case "$1" in
  remote) echo https://github.com/example/repo ;;
  fetch|merge-base|worktree) ;;
  rev-parse) echo "${REVISION:-revision}" ;;
  cat-file) echo commit ;;
  show) echo 'static let current = "1.2.3"' ;;
  *) exit 2 ;;
esac
STUB
cat > bin/gh <<'STUB'
#!/bin/bash
set -eu
case "$1 $2" in
  'auth status') ;;
  'release view') echo "${LATEST_TAG:-v1.2.3}" ;;
  'release list')
    echo v1.2.2
    if [[ "$*" != *--exclude-drafts* && -n "${DRAFT:-}" ]]; then echo v1.2.3; fi ;;
  'release create')
    touch created
    [[ "$*" == *--verify-tag* && "$*" == *--latest=true* ]]
    cp "$4" "$5" "$6" . ;;
  'release download')
    dir="${!#}"
    mkdir "$dir"
    cp ./*.dmg ./*.sha256 appcast.xml "$dir/"
    if [ -n "${CORRUPT:-}" ]; then echo changed >> "$dir/"*.dmg; fi ;;
  *) exit 2 ;;
esac
STUB
chmod +x bin/*
export PATH="$work/bin:$PATH"
CANDIDATE_SHA="$(cd candidate && shasum -a 256 "$asset" "$asset.sha256" appcast.xml notes.md commit previous | shasum -a 256 | cut -d' ' -f1)"
export CANDIDATE_SHA
publish=(scripts/release.sh v1.2.3 --promote)
reject scripts/release.sh v1.2.3 --yes
GITHUB_REF=refs/heads/other reject "${publish[@]}"
GH_TOKEN='' reject "${publish[@]}"
DRAFT=true reject "${publish[@]}"
REVISION=moved reject "${publish[@]}"
echo altered > candidate/appcast.xml
reject "${publish[@]}"
echo feed > candidate/appcast.xml
echo altered > "candidate/$asset"
reject "${publish[@]}"
echo fixture > "candidate/$asset"
echo altered > candidate/notes.md
reject "${publish[@]}"
echo notes > candidate/notes.md
[ ! -e created ]
"${publish[@]}"
[ -f created ]
LATEST_TAG=v1.2.2 reject "${publish[@]}"
CORRUPT=true reject "${publish[@]}"
grep 'FAILED' output > /dev/null
echo "Release checks passed."
