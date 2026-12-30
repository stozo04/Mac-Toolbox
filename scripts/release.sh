#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
# shellcheck source=lib/checks.sh
source "$ROOT/scripts/lib/checks.sh"
NOTES_SWIFT=Sources/Toolbox/Support/ReleaseNotes.swift

usage() {
  cat <<'USAGE'
Usage: scripts/release.sh vX.Y.Z --dry-run
       scripts/release.sh vX.Y.Z --promote

Build and verify a candidate under dist/release-X.Y.Z without publishing.
Only the main release workflow can promote its previously tested candidate.
USAGE
}

[ "$#" = 2 ] || { usage >&2; exit 2; }
TAG="$1"
case "$2" in
  --dry-run) DRY_RUN=true ;;
  --promote)
    DRY_RUN=false
    [ "${GITHUB_REF:-}" = refs/heads/main ] && [ "${GITHUB_ACTIONS:-}" = true ] &&
      [ -n "${GH_TOKEN:-}" ] && [ -n "${CANDIDATE_SHA:-}" ] ||
      fail "Promotion requires the main release workflow."
    ;;
  *) usage >&2; exit 2 ;;
esac

[[ "$TAG" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "$TAG is not a vMAJOR.MINOR.PATCH tag."
VERSION="${TAG#v}"
ASSET="Toolbox-$VERSION-macOS-Apple-Silicon.dmg"
OUT="$ROOT/dist/release-$VERSION"
if ! $DRY_RUN; then
  OUT="${RUNNER_TEMP:?}/candidate"
fi

[ "$(uname -s)" = Darwin ] && [ "$(uname -m)" = arm64 ] || fail "Run this on an Apple silicon Mac."
command -v gh > /dev/null || fail "gh is missing. Install it with: brew install gh"
gh auth status > /dev/null 2>&1 || fail "gh is not signed in. Run: gh auth login"
origin_repo="$(github_repo origin)" || fail "origin is not a GitHub repository: $(git remote get-url origin)"
[ -z "${GH_REPO:-}" ] || [ "$GH_REPO" = "$origin_repo" ] ||
  fail "GH_REPO is $GH_REPO but origin is $origin_repo. Unset GH_REPO or release from a checkout of $GH_REPO."
GH_REPO="$origin_repo"
export GH_REPO

step "Checking $TAG on $GH_REPO"
git fetch --quiet --no-tags origin main:refs/remotes/origin/main
git fetch --quiet --no-tags origin "refs/tags/$TAG" 2> /dev/null ||
  fail "Could not fetch $TAG. Check the Tag version workflow."
COMMIT="$(git rev-parse FETCH_HEAD)"
[ "$(git cat-file -t "$COMMIT")" = commit ] || fail "Expected a lightweight version tag."
local_tag="$(git rev-parse --verify --quiet "refs/tags/$TAG^{commit}" || true)"
[ -z "$local_tag" ] || [ "$local_tag" = "$COMMIT" ] || fail "Your local $TAG ($local_tag) is not origin's ($COMMIT)."
git merge-base --is-ancestor "$COMMIT" origin/main || fail "$TAG is not on main."

app_version="$(git show "$COMMIT:$NOTES_SWIFT" | sed -n 's/^ *static let current = "\(.*\)".*/\1/p' | head -1)"
[ "$app_version" = "$VERSION" ] || fail "$TAG points at a commit whose AppVersion.current is $app_version."

released="$(gh release list --limit 1000 --exclude-drafts --exclude-pre-releases --json tagName --jq '.[].tagName')"
if grep -qxF "$TAG" <<< "$released"; then
  $DRY_RUN || fail "A release for $TAG already exists; it is never replaced."
  echo "A release for $TAG already exists, so a real run stops here. The dry run goes on."
fi
others="$({ grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' <<< "$released" || true; } | { grep -vxF "$TAG" || true; } | sort -V)"
highest="$(tail -1 <<< "$others")"
older_than_tag() { [ "$(printf '%s\n%s\n' "$1" "$TAG" | sort -V | head -1)" = "$1" ]; }
previous=""
while IFS= read -r version; do
  if [ -n "$version" ] && older_than_tag "$version"; then previous="$version"; fi
done <<< "$others"
if [ -z "$highest" ] || [ "$(printf '%s\n%s\n' "$highest" "$TAG" | sort -V | tail -1)" = "$TAG" ]; then
  LATEST=true
else
  LATEST=false
fi
echo "$TAG is $COMMIT on main. Highest published release: ${highest:-none}; the notes cover every version since ${previous:-the first}. $TAG becomes Latest: $LATEST."

# Bind the candidate to the exact tag, notes, prior release and download.
candidate_sha() {
  (cd "$OUT" && shasum -a 256 "$ASSET" "$ASSET.sha256" appcast.xml notes.md commit previous) |
    shasum -a 256 | cut -d' ' -f1
}

WORK="$(mktemp -d)"
cleanup() {
  git -C "$ROOT" worktree remove --force "$WORK/src" > /dev/null 2>&1 || true
  if [ -d "$WORK/mount" ]; then hdiutil detach -quiet "$WORK/mount" || true; fi
  rm -rf "$WORK"
}
trap cleanup EXIT

if ! $DRY_RUN; then
  existing="$(gh release list --limit 1000 --json tagName --jq '.[].tagName')"
  if grep -qxF "$TAG" <<< "$existing"; then fail "Release or draft already exists for $TAG."; fi
  # Never run build scripts with publishing credentials.
  [ "$(candidate_sha)" = "$CANDIDATE_SHA" ] || fail "Candidate changed since the build."
  [ "$(cat "$OUT/commit")" = "$COMMIT" ] || fail "Tag moved."
  [ "$(cat "$OUT/previous")" = "$previous" ] || fail "Previous release changed. Prepare a new candidate."
  (cd "$OUT" && shasum -a 256 "$ASSET" > "$WORK/expected.sha256")
  cmp "$WORK/expected.sha256" "$OUT/$ASSET.sha256"
  step "Publishing the tested candidate"
  gh release create "$TAG" "$OUT/$ASSET" "$OUT/$ASSET.sha256" "$OUT/appcast.xml" --verify-tag --latest="$LATEST" \
    --title "Toolbox $VERSION" --notes-file "$OUT/notes.md"
  gh release download "$TAG" --pattern "$ASSET" --pattern "$ASSET.sha256" --pattern appcast.xml --dir "$WORK/published"
  cmp "$OUT/appcast.xml" "$WORK/published/appcast.xml"
  cmp "$OUT/$ASSET.sha256" "$WORK/published/$ASSET.sha256"
  (cd "$WORK/published" && shasum -a 256 -c "$ASSET.sha256")
  if $LATEST; then
    latest_tag="$(gh release view --json tagName --jq .tagName)"
    [ "$latest_tag" = "$TAG" ] || fail "Published $TAG but GitHub Latest points at $latest_tag. Inspect the release."
  fi
  gh release view "$TAG" --json url --jq .url
  exit 0
fi

step "Checking out $TAG in a temporary worktree"
git worktree add --quiet --detach "$WORK/src" "$COMMIT"
reuse_prebuilt "$WORK/src"

run_checks "$WORK/src" "$WORK/tests.log"
test_result_lines "$WORK/tests.log"

step "Building Toolbox.app (scripts/make-app.sh, ad-hoc signed)"
build_app "$WORK/src"
signature="$(codesign -dv "$WORK/src/dist/Toolbox.app" 2>&1)"
grep -qx 'Signature=adhoc' <<< "$signature" || fail "Toolbox.app is not ad-hoc signed."
[ -f "$WORK/src/dist/Toolbox.dmg" ] || fail "$TAG's scripts/make-app.sh makes no Toolbox.dmg; only v0.15.1 and later can be released."

step "Verifying the signed app inside the disk image"
mkdir "$WORK/mount"
hdiutil attach -quiet -readonly -nobrowse -mountpoint "$WORK/mount" "$WORK/src/dist/Toolbox.dmg"
app="$WORK/mount/Toolbox.app"
codesign --verify --strict --deep "$app"
for binary in "$app" "$app"/Contents/Resources/{yt-dlp,ffmpeg,ffprobe}; do
  codesign --verify --strict "$binary"
  signature="$(codesign -dv "$binary" 2>&1)"
  grep -qx 'Signature=adhoc' <<< "$signature" || fail "Unexpected signature on $binary."
done
[ "$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")" = "$VERSION" ] ||
  fail "Packaged version differs from $TAG."
cp "$app/Contents/Info.plist" "$WORK/Info.plist"
hdiutil detach -quiet "$WORK/mount"
rmdir "$WORK/mount"

step "Naming the download and writing the notes"
mkdir -p "$OUT"
mv "$WORK/src/dist/Toolbox.dmg" "$OUT/$ASSET"
"$ROOT/.github/scripts/release-body.sh" "$WORK/src/$NOTES_SWIFT" "$VERSION" "${previous#v}" > "$OUT/notes.md"
echo "$COMMIT" > "$OUT/commit"
echo "$previous" > "$OUT/previous"
(cd "$OUT" && shasum -a 256 "$ASSET" > "$ASSET.sha256")
step "Signing and verifying the update and its release notes"
"$ROOT/.github/scripts/release-notes.sh" "$WORK/src/$NOTES_SWIFT" "$VERSION" "${previous#v}" |
  python3 "$ROOT/.github/scripts/appcast.py" "$WORK/Info.plist" "$OUT/$ASSET" "$WORK/src/.build/artifacts/sparkle/Sparkle/bin"
cat "$OUT/notes.md" "$OUT/$ASSET.sha256"
digest="$(candidate_sha)"
if [ -n "${GITHUB_OUTPUT:-}" ]; then
  echo "digest=$digest" >> "$GITHUB_OUTPUT"
  echo "directory=dist/release-$VERSION" >> "$GITHUB_OUTPUT"
  {
    echo "### $TAG at $COMMIT · rollback to $previous"
    echo
    cat "$OUT/$ASSET.sha256"
  } >> "$GITHUB_STEP_SUMMARY"
fi
echo "Dry run complete. Nothing published. Candidate $digest in $OUT"
