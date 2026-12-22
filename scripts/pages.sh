#!/bin/sh
# Put build/amino.html on the `pages` branch as index.html, for GitHub Pages (serve from that branch).
#   scripts/pages.sh             # update the local pages branch (scripts/build_web.sh runs this)
#   scripts/pages.sh --push      # also push it to origin
#   scripts/pages.sh --gallery   # also re-render the preset gallery (tools/emulator/gallery.py --site)
#   scripts/pages.sh --midi DIR  # also replace midi/ (the MIDI loop previews) with the folder DIR
#
# The branch is written with git plumbing, so the working tree and the current branch are left
# alone. It holds one commit with no history (index.html, .nojekyll, CNAME, gallery/ and midi/), replaced only
# when something changes, so a multi-MB file doesn't pile up per build; that's why the push is
# forced. gallery/ (324 MP3 previews) is carried over from the pages branch (local, else origin's) unless
# --gallery re-renders it, which needs the lameenc package and takes a while. midi/ (audio previews of
# the klaine/midi-stash trance and house loops, built there by `tools/render_gallery.py --site DIR`) is
# taken from origin's pages branch, or replaced from DIR with --midi (use it together with --push).
# CNAME (the custom domain, set in GitHub's Pages settings) comes from origin's branch too. Both change
# outside this script, so origin's copy wins over a local one that may be stale; --push fetches it first.
set -eu

ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"

PUSH=0
GALLERY=0
MIDI=""
while [ $# -gt 0 ]; do
  case "$1" in
    --push) PUSH=1 ;;
    --gallery) GALLERY=1 ;;
    --midi) [ $# -ge 2 ] && [ -f "$2/index.html" ] || { echo "--midi needs a folder with index.html" >&2; exit 2; }
            MIDI=$2; shift ;;
    -h|--help) sed -n '2,17p' "$0"; exit 0 ;;
    *) echo "unknown option: $1" >&2; exit 2 ;;
  esac
  shift
done

if ! git rev-parse --git-dir >/dev/null 2>&1; then
  echo "== pages: not a git checkout, skipped"
  exit 0
fi
[ -f build/amino.html ] || { echo "build/amino.html missing: run scripts/build_web.sh" >&2; exit 1; }

if [ "$PUSH" = 1 ] && [ -n "$(git ls-remote --heads origin pages)" ]; then
  git fetch -q --depth 1 origin +refs/heads/pages:refs/remotes/origin/pages
fi

# carry PATH REF...: copy PATH (file or folder) from the first REF that has it into the new tree
carry() {
  name=$1; shift
  for ref in "$@"; do
    case "$(git cat-file -t "$ref:$name" 2>/dev/null || true)" in
      tree) git read-tree --prefix="$name/" "$ref:$name"; return 0 ;;
      blob) git update-index --add --cacheinfo "100644,$(git rev-parse "$ref:$name"),$name"; return 0 ;;
    esac
  done
  return 1
}
LOCAL=refs/heads/pages
ORIGIN=refs/remotes/origin/pages

# The tree is assembled in a throwaway index, so the real one is never touched.
IDX=$(mktemp -u)
TMP=""
trap 'rm -rf "$IDX" "$TMP"' EXIT
export GIT_INDEX_FILE="$IDX"
git update-index --add --cacheinfo "100644,$(git hash-object -w /dev/null),.nojekyll"
git update-index --add --cacheinfo "100644,$(git hash-object -w build/amino.html),index.html"
if [ "$GALLERY" = 1 ]; then
  TMP=$(mktemp -d)
  python3 tools/emulator/gallery.py --site "$TMP"
  (cd "$TMP" && find . -type f | sed 's#^\./##' | sort) | while IFS= read -r f; do
    git update-index --add --cacheinfo "100644,$(git hash-object -w "$TMP/$f"),gallery/$f"
  done
elif ! carry gallery "$LOCAL" "$ORIGIN"; then
  echo "== pages: no gallery/ on the pages branch (run scripts/pages.sh --gallery)"
fi
if [ -n "$MIDI" ]; then
  (cd "$MIDI" && find . -type f | sed 's#^\./##' | sort) | while IFS= read -r f; do
    git update-index --add --cacheinfo "100644,$(git hash-object -w "$MIDI/$f"),midi/$f"
  done
else
  carry midi "$ORIGIN" "$LOCAL" || echo "== pages: no midi/ on the pages branch (add it with --midi DIR)"
fi
if git rev-parse -q --verify "$ORIGIN" >/dev/null; then
  carry CNAME "$ORIGIN" || true
else
  carry CNAME "$LOCAL" || true
fi
TREE=$(git write-tree)
unset GIT_INDEX_FILE

if [ "$(git rev-parse -q --verify 'refs/heads/pages^{tree}' || true)" = "$TREE" ]; then
  echo "== pages: unchanged"
else
  SRC=$(git rev-parse --short HEAD)
  git diff --quiet HEAD -- || SRC="$SRC with local changes"
  git update-ref refs/heads/pages "$(git commit-tree "$TREE" -m "Amino standalone synth, built from $SRC")"
  echo "== pages: index.html from $SRC"
fi

if [ "$PUSH" = 1 ]; then
  if git rev-parse -q --verify refs/remotes/origin/pages >/dev/null; then
    git push --force-with-lease=pages:refs/remotes/origin/pages origin pages
  else
    git push origin pages
  fi
fi
