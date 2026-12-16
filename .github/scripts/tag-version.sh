#!/bin/bash
# Tags the app version a commit of main carries, unless the remote already has that tag.
# Run by .github/workflows/tag-version.yml on every push to main (see AGENTS.md, "Versioning"):
#
#   .github/scripts/tag-version.sh <commit> [remote]   # remote defaults to origin
#
# Reads AppVersion.current from Sources/Toolbox/Support/ReleaseNotes.swift as it is in <commit> and creates
# v<version> at the remote, on the commit that brought that version in: <commit> itself, or the oldest of its
# first-parent ancestors in an unbroken run with the same version. That needs the full history (fetch-depth: 0) and
# makes the result the same whichever of two quick merges runs first. A tag the remote already has is left where it
# is, whatever it points at: the push is never forced, so this script cannot move or delete a tag.
set -euo pipefail

COMMIT="${1:?usage: tag-version.sh <commit> [remote]}"
REMOTE="${2:-origin}"
FILE="Sources/Toolbox/Support/ReleaseNotes.swift"

error() {
  if [ -n "${GITHUB_ACTIONS:-}" ]; then
    echo "::error::$1"
  else
    echo "error: $1" >&2
  fi
  exit 1
}

SHA="$(git rev-parse --verify --quiet "$COMMIT^{commit}")" || error "No commit '$COMMIT' in this repository."

version_at() {
  local source
  source="$(git show "$1:$FILE" 2> /dev/null)" || return 0
  sed -n 's/^ *static let current = "\([0-9]*\.[0-9]*\.[0-9]*\)".*/\1/p' <<< "$source" | head -1
}

VERSION="$(version_at "$SHA")"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || error "Could not read AppVersion.current at $SHA (expected MAJOR.MINOR.PATCH)."

[ "$(git rev-parse --is-shallow-repository)" = false ] || error "This clone is shallow; fetch the full history (fetch-depth: 0)."
TARGET="$SHA"
while IFS= read -r ancestor; do
  [ "$(version_at "$ancestor")" = "$VERSION" ] || break
  TARGET="$ancestor"
done < <(git rev-list --first-parent "$SHA")

TAG="v$VERSION"
REF="refs/tags/$TAG"

tagged_commit() {
  local listing
  listing="$(git ls-remote --tags "$REMOTE" "$REF")" || error "Could not list the tags of $REMOTE."
  awk -v ref="$REF" '$2 == ref { print $1 }' <<< "$listing"
}

# A docs push can recover a missing tag, but only the introducing commit starts a release.
release_if_new() {
  [ "$1" = "$TARGET" ] || error "$TAG points at $1 instead of $TARGET. Inspect the tag before releasing."
  if [ "$TARGET" = "$SHA" ] && [ -n "${GITHUB_OUTPUT:-}" ]; then
    echo "version_tag=$TAG" >> "$GITHUB_OUTPUT"
  fi
}

EXISTING="$(tagged_commit)"
if [ -n "$EXISTING" ]; then
  release_if_new "$EXISTING"
  echo "$TAG already exists on $REMOTE (at $EXISTING); nothing to do."
  exit 0
fi

if git push "$REMOTE" "$TARGET:$REF"; then
  release_if_new "$TARGET"
  echo "Created $TAG at $TARGET on $REMOTE."
  exit 0
fi

EXISTING="$(tagged_commit)"
[ -n "$EXISTING" ] || error "Could not push $TAG to $REMOTE. If this token may not create it, push it from a Mac: git push $REMOTE $TARGET:$REF"
release_if_new "$EXISTING"
echo "$TAG was created on $REMOTE (at $EXISTING) while this ran; nothing to do."
