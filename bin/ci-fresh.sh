#!/usr/bin/env bash
#
# ci-fresh — make a new workspace from nothing, to run the CI gates in (bin/ci-local.sh).
#
#   kiln/bin/ci-fresh.sh DIR           as CI sees the org: every repo in repos.lock at its
#                                      pinned commit, from GitHub; kiln itself (and cl-marmot,
#                                      which the lock does not name) from this workspace's
#                                      committed HEAD, since kiln is what is under test
#   kiln/bin/ci-fresh.sh --local DIR   every repo from this workspace's committed HEAD: the
#                                      commits you have not pushed yet, without anybody's
#                                      uncommitted edits.  repos.lock's pins are not used, so
#                                      ci-local skips the pin check there.
#
# DIR must not exist.  Then:  DIR/kiln/bin/ci-local.sh
#
# Remote clones are shallow fetches of exactly the pinned commit (git fetch by SHA), checked
# out detached.  Local clones are `git clone' of the checkout, so its HEAD's branch and commit.

set -euo pipefail

ORG=modus-lisp
LOCAL=0
[ "${1:-}" = --local ] && { LOCAL=1; shift; }
[ $# = 1 ] || { echo "usage: $0 [--local] DIR" >&2; exit 2; }
DIR=$1
[ -e "$DIR" ] && { echo "ci-fresh: $DIR already exists; choose a new directory" >&2; exit 2; }

HERE=$(cd "$(dirname "$0")" && pwd)
LOCAL_KILN=$(cd "$HERE/.." && pwd)
WORKSPACE=$(cd "$LOCAL_KILN/.." && pwd)
mkdir -p "$DIR"
DIR=$(cd "$DIR" && pwd)

# clone_pinned NAME SHA — one shallow clone of one commit, from GitHub.
clone_pinned() {
  local name=$1 sha=$2 dest="$DIR/$1"
  mkdir -p "$dest"
  git -C "$dest" init -q
  git -C "$dest" remote add origin "https://github.com/$ORG/$name.git"
  git -C "$dest" fetch -q --depth 1 origin "$sha" || { echo "FAIL $name ($sha)"; return 1; }
  git -C "$dest" checkout -q --detach FETCH_HEAD
  [ "$(git -C "$dest" rev-parse HEAD)" = "$sha" ] || { echo "FAIL $name: HEAD is not $sha"; return 1; }
  echo "ok   $name ${sha:0:12}"
}

# clone_local NAME — a clone of this workspace's checkout: its committed HEAD, nothing else.
clone_local() {
  local name=$1 src="$WORKSPACE/$1"
  [ -d "$src/.git" ] || [ -f "$src/.git" ] || { echo "FAIL $name: no checkout at $src"; return 1; }
  git clone -q "$src" "$DIR/$name" || { echo "FAIL $name (clone from $src)"; return 1; }
  local dirty=""; [ -n "$(git -C "$src" status --porcelain 2>/dev/null)" ] && dirty=" (its uncommitted edits left behind)"
  echo "ok   $name $(git -C "$DIR/$name" rev-parse --short=12 HEAD) local$dirty"
}
export -f clone_pinned clone_local
export DIR ORG WORKSPACE

set +e
if [ "$LOCAL" = 1 ]; then
  { grep -E '^[a-z]' "$LOCAL_KILN/repos.lock" | awk '{print $1}'; echo cl-marmot; } \
    | xargs -P 8 -n 1 bash -c 'clone_local "$0"' > "$DIR/.clone.log" 2>&1
  touch "$DIR/.ci-fresh-local"
else
  grep -E '^[a-z]' "$LOCAL_KILN/repos.lock" | awk '{print $1, $3}' \
    | xargs -P 8 -n 2 bash -c 'clone_pinned "$0" "$1"' > "$DIR/.clone.log" 2>&1
  clone_local cl-marmot >> "$DIR/.clone.log" 2>&1
fi
clone_local kiln >> "$DIR/.clone.log" 2>&1
set -e

sort "$DIR/.clone.log"
failed=$(grep -c '^FAIL' "$DIR/.clone.log" || true)
rm -f "$DIR/.clone.log"
echo
echo "workspace: $DIR ($([ "$LOCAL" = 1 ] && echo 'local commits' || echo 'repos.lock pins'))"
echo "repos: $(ls -d "$DIR"/*/ | wc -l | tr -d ' ') directories, failures: $failed"
[ "$failed" = 0 ]
