#!/bin/bash
# Tags a commit of main with the app version it carries, unless the remote already has that tag.
# Run by .github/workflows/tag-version.yml on every push to main (see AGENTS.md, "Versioning"):
#
#   .github/scripts/tag-version.sh <commit> [remote]   # remote defaults to origin
#
# Reads AppVersion.current from Sources/Toolbox/Support/ReleaseNotes.swift as it is in <commit> and creates
# v<version> on <commit> at the remote. A tag the remote already has is left where it is, whatever it points at:
# the push is never forced, so this script cannot move or delete a tag.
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

SOURCE="$(git show "$SHA:$FILE")" || error "Could not read $FILE at $SHA."
VERSION="$(sed -n 's/^ *static let current = "\([0-9]*\.[0-9]*\.[0-9]*\)".*/\1/p' <<< "$SOURCE" | head -1)"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || error "Could not read AppVersion.current at $SHA (expected MAJOR.MINOR.PATCH)."

TAG="v$VERSION"
REF="refs/tags/$TAG"

tagged_commit() {
  local listing
  listing="$(git ls-remote --tags "$REMOTE" "$REF")" || error "Could not list the tags of $REMOTE."
  awk -v ref="$REF" '$2 == ref { print $1 }' <<< "$listing"
}

EXISTING="$(tagged_commit)"
if [ -n "$EXISTING" ]; then
  echo "$TAG already exists on $REMOTE (at $EXISTING); nothing to do."
  exit 0
fi

if git push "$REMOTE" "$SHA:$REF"; then
  echo "Created $TAG at $SHA on $REMOTE."
  exit 0
fi

EXISTING="$(tagged_commit)"
[ -n "$EXISTING" ] || error "Could not push $TAG to $REMOTE."
echo "$TAG was created on $REMOTE (at $EXISTING) while this ran; nothing to do."
