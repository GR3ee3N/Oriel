#!/bin/bash
# Draft a GitHub release of every app in apps/ at the version in the
# workspace's pubspec.yaml. Kodi's repository add-on reads the latest release's
# addons.xml, which lists them all. The description lists
# the commits since the last release, leaving out this release's own version
# commit.
#
#     tools/release.sh             check, build, package and draft the release
#     tools/release.sh --dry-run   check, build and package into .cache/release
#
# It builds from a copy of the committed tree with freshly downloaded engines
# (tools/engine.sh), so the release holds nothing uncommitted. Needs Docker
# and, without --dry-run, gh signed in with access to the repository.
set -euo pipefail
REPO=$(cd "$(dirname "$0")/.." && pwd)
cd "$REPO"
DRY=
case "${1:-}" in
  "") ;;
  --dry-run) DRY=1 ;;
  *) echo "usage: tools/release.sh [--dry-run]" >&2; exit 2 ;;
esac
export GH_REPO=GR3ee3N/Oriel
VERSION=$(sed -n 's/^version: *//p' pubspec.yaml)
DISPLAY_VERSION=$(sed -n 's/^DISPLAY_VERSION=//p' tools/build.sh)
TAG=v$VERSION
COMMIT=$(git rev-parse HEAD)
[[ -z $(git status --porcelain) ]] || { echo "commit first; the tree is not clean" >&2; exit 2; }

if [[ -z $DRY ]]; then
    git fetch -q --tags origin
    # This version's own tag can mark an earlier draft, so it never starts the list.
    if PREVIOUS=$(git describe --tags --abbrev=0 --match 'v*' --exclude "$TAG" "$COMMIT^" 2>/dev/null); then
        CHANGES="$PREVIOUS..$COMMIT^"
    elif git rev-parse -q --verify "$COMMIT^" >/dev/null; then
        CHANGES="$COMMIT^"
    else
        # A release at the root of a new history describes that commit.
        CHANGES="$COMMIT"
    fi
    NOTES=$(printf '## Changes\n'; git log --reverse --format='- %s (%h)' "$CHANGES")
    git fetch -q origin "refs/tags/$TAG:refs/tags/$TAG" 2>/dev/null || true
    RELEASE=$(gh release view "$TAG" --json isDraft -q .isDraft 2>/dev/null || true)
    if [[ $RELEASE != true ]] && git rev-parse -q --verify "refs/tags/$TAG" >/dev/null \
        && [[ $(git rev-parse "$TAG^{commit}") != "$COMMIT" ]]; then
        echo "$TAG was released from another commit; bump the version" >&2
        exit 2
    fi
    [[ $RELEASE != false ]] || { echo "$TAG is already released"; exit; }
fi

mkdir -p .cache
mkdir .cache/release.lock 2>/dev/null || { echo "another release is running; check .cache/release.lock" >&2; exit 1; }
trap 'rm -rf "${WORK:-}" .cache/release.lock' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
WORK=$(mktemp -d "$REPO/.cache/release.XXXXXX")
git archive "$COMMIT" | tar -xf - -C "$WORK"
"$WORK/tools/engine.sh" >/dev/null
"$WORK/tools/check.sh"
ADDONS=()
for MANIFEST in "$WORK"/apps/*/addon/addon.xml; do
    APP=$(basename "$(dirname "$(dirname "$MANIFEST")")")
    FONTS_URL="https://github.com/$GH_REPO/releases/download/$TAG" "$WORK/tools/build.sh" "$APP" release >/dev/null
    ADDONS+=("$WORK/.cache/out/script.oriel.$APP")
done
python3 "$WORK/tools/package.py" "$WORK/.cache/release/files" "$VERSION" "$DISPLAY_VERSION" "$WORK/.cache/fonts" "${ADDONS[@]}"
printf '%s\n' "$COMMIT" > "$WORK/.cache/release/COMMIT"
[[ $(git rev-parse HEAD) = "$COMMIT" && -z $(git status --porcelain) ]] \
    || { echo "the source changed during the release; commit and run again" >&2; exit 2; }
rm -rf .cache/release
mv "$WORK/.cache/release" .cache/release
if [[ -n $DRY ]]; then
    ls .cache/release/files
    echo "Packaged $TAG in .cache/release/files; nothing was tagged or drafted."
    exit
fi
if [[ $RELEASE = true ]]; then
    [[ $(gh release view "$TAG" --json isDraft -q .isDraft) = true ]] \
        || { echo "$TAG is no longer a draft; check the release before retrying" >&2; exit 2; }
    # Keep the existing draft until the replacement has passed the checks above.
    gh release delete "$TAG" --yes --cleanup-tag
    if git rev-parse -q --verify "refs/tags/$TAG" >/dev/null; then git tag -d "$TAG" >/dev/null; fi
fi

git rev-parse -q --verify "refs/tags/$TAG" >/dev/null || git tag -a "$TAG" -m "$NOTES" "$COMMIT"
git push -q origin "$TAG"
gh release create "$TAG" --draft --verify-tag --title "Oriel $VERSION" --notes "$NOTES" .cache/release/files/*
echo "Drafted $TAG; publish it on GitHub to release it."
