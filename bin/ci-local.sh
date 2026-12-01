#!/usr/bin/env bash
#
# ci-local — run the org's CI gates on this machine, the way the workflows run them.
#
#   kiln/bin/ci-local.sh           fast gates: kiln tests, dash check, repos.lock,
#                                  cl-marmot's suite (what tests.yml and gates.yml do), and
#                                  operandi's t/run-tests.sh, which no workflow runs
#   kiln/bin/ci-local.sh --full    also the fresh-Mac build, its gate and a desktop asked
#                                  questions over its control socket (what macos.yml does)
#   kiln/bin/ci-local.sh --only NAME   run one step (see the list below)
#
# Every step runs even if an earlier one fails, and the summary at the end says which
# passed, which failed and which were skipped.  Exit status is 0 only if nothing failed.
#
# Workspace root is the parent of kiln/.  Generated state (the core, the kiln etc dir)
# goes under $ROOT/.ci-local so it does not touch ~/.kiln or any running desktop.

set -u

HERE=$(cd "$(dirname "$0")" && pwd)
KILN=$(cd "$HERE/.." && pwd)
ROOT=$(cd "$KILN/.." && pwd)
STATE="$ROOT/.ci-local"
FULL=0
ONLY=""

while [ $# -gt 0 ]; do
  case "$1" in
    --full) FULL=1 ;;
    --only) shift; ONLY="${1:-}" ;;
    -h|--help) sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "ci-local: unknown argument: $1" >&2; exit 2 ;;
  esac
  shift
done

PASS=(); FAIL=(); SKIP=()
RESULT_FILE="$STATE/last-run.txt"
mkdir -p "$STATE"

say() { printf '\n==> %s\n' "$*"; }

# run NAME CMD...  — runs CMD (in the current dir), records the result.
run() {
  local name="$1"; shift
  if [ -n "$ONLY" ] && [ "$ONLY" != "$name" ]; then return 0; fi
  say "$name"
  if "$@"; then
    PASS+=("$name"); echo "PASS $name"
  else
    FAIL+=("$name"); echo "FAIL $name"
  fi
}

skip() {
  local name="$1" why="$2"
  if [ -n "$ONLY" ] && [ "$ONLY" != "$name" ]; then return 0; fi
  SKIP+=("$name ($why)"); echo "SKIP $name — $why"
}

have() { command -v "$1" >/dev/null 2>&1; }

# ---------------------------------------------------------------- fast gates

kiln_unit_tests() { ( cd "$KILN" && t/run-tests.sh ); }

seed_dash() {
  have dash || { echo "dash is not installed (brew install dash, or apt-get install dash)"; return 1; }
  ( cd "$KILN" && dash -n boot/seed.sh && echo "seed.sh parses under dash" )
}

# Every repo the lock names must be checked out at exactly that commit.  Missing or
# moved repos fail with the name, which is the same check macos.yml runs.
repos_lock_pinned() {
  local fail=0 name branch commit have_rev
  while read -r name branch commit; do
    case "$name" in \#*|"") continue ;; esac
    if [ ! -d "$ROOT/$name" ]; then
      echo "::error::$name is not checked out under $ROOT"; fail=1; continue
    fi
    have_rev=$(git -C "$ROOT/$name" rev-parse HEAD 2>/dev/null)
    if [ "$have_rev" != "$commit" ]; then
      echo "MISMATCH $name: lock says ${commit:0:12}, checkout is ${have_rev:0:12}"; fail=1
    fi
  done < "$KILN/repos.lock"
  [ "$fail" = 0 ] && echo "every checkout matches repos.lock"
  return "$fail"
}

# The check that is red in CI: the locked repos require bobbin and comb, so the lock
# must name them.  Regenerate with `bin/kiln lock` (a tracked-file change; not done here).
repos_lock_covers_requirements() {
  local fail=0 r
  for r in bobbin comb; do
    if ! grep -qE "^$r[[:space:]]" "$KILN/repos.lock"; then
      echo "::error::repos.lock does not name $r, which the locked repos require (run bin/kiln lock)"; fail=1
    fi
  done
  [ "$fail" = 0 ] && echo "repos.lock names bobbin and comb"
  return "$fail"
}

cl_marmot_gates() {
  local dir="$ROOT/cl-marmot" repo
  [ -d "$dir" ] || { echo "cl-marmot is not checked out under $ROOT"; return 1; }
  for repo in natrium secp256k1-fast seal cl-nostr json-simple cl-transport cram bobbin; do
    [ -d "$ROOT/$repo" ] || { echo "sibling $repo is missing under $ROOT"; return 1; }
  done
  ( cd "$dir" && test/fetch-vectors.sh && ./run-tests.sh )
}

# operandi has no workflow, so nothing ran its tests and nothing ran the launcher a person
# types -- which is how a hang in seal's connect went unseen.  t/run-tests.sh runs them all,
# each with a time limit, and builds its launcher test's core in a scratch directory.
operandi_tests() {
  [ -d "$ROOT/operandi" ] || { echo "operandi is not checked out under $ROOT"; return 1; }
  ( cd "$ROOT/operandi" && bash t/run-tests.sh )
}

# ---------------------------------------------------------------- full gates

# macos.yml, step for step: `kiln build' in this workspace, the glass gate it runs against the
# core, then a desktop (`kiln local --view --control', as CI starts it) asked over its control
# socket for its name and menu, made to open Files, and stopped with SIGTERM.  On display 9 and
# with its own KILN_ETC/KILN_STATE, so it never meets a desktop you are running; and it stops
# its own pid, where CI (a fresh runner) can afford pkill.
mac_turnkey() {
  export MODUS_ROOT="$ROOT" KILN_ROOT="$ROOT" KILN_SEED="$STATE/kiln-seed"
  export KILN_ETC="$STATE/dot-kiln" KILN_STATE="$STATE/dot-kiln"
  export SDL_VIDEODRIVER=dummy GLASS_DISPLAY=9
  ( cd "$KILN" && ./bin/kiln build "$MODUS_ROOT" ) || return 1

  local core="$KILN_ETC/modus.core.sbcl-$(sbcl --version | awk '{print $2}')" g fail=0
  for g in glass/inspect/mic-gate.lisp; do
    [ -f "$ROOT/$g" ] || { echo "::error::$g is missing"; fail=1; continue; }
    echo "== $g"
    ( cd "$ROOT" && sbcl --core "$core" --dynamic-space-size 4096 \
        --noinform --disable-debugger --load "$g" ) || { echo "::error::$g failed"; fail=1; }
  done

  echo "== a desktop starts, and answers over its own control socket"
  local out log="$KILN_STATE/session-9.log" sock="" pid
  out=$(cd "$KILN" && ./bin/kiln local --display=9 --view --control --mic=off --size=800x600 --detach 2>&1)
  pid=$(printf '%s\n' "$out" | sed -n 's/.*detached — pid \([0-9]*\),.*/\1/p')
  for _ in $(seq 1 60); do
    sock=$(sed -n 's/^kiln: control  *//p' "$log" 2>/dev/null | tail -1)
    [ -n "$sock" ] && [ -S "$sock" ] && break
    sleep 2
  done
  if [ -z "$sock" ] || [ ! -S "$sock" ]; then
    echo "::error::no control socket; log tail:"; grep -vE '^;' "$log" 2>/dev/null | tail -8
    [ -n "$pid" ] && kill -9 "$pid" 2>/dev/null
    return 1
  fi
  ev() { ( cd "$KILN" && ./bin/kiln eval "$1" 2>&1 ); }
  out=$(ev '(list :name glass:*desktop-name* :menu (length (wm-available-apps)) :density (wm-session-call nil (function wm-density)))')
  echo "answered: $out"
  case "$out" in *"NAME NIL"*|*ERROR*) fail=1 ;; *MENU*) ;; *) fail=1 ;; esac

  echo "== ...and opens a window when asked"
  ev '(progn (wm-session-call nil (lambda (wm) (wm-open wm "Files"))) :opened)' >/dev/null
  sleep 3
  out=$(ev '(wm-session-call nil (lambda (wm) (mapcar (function surf-title) (wm-surfaces wm))))')
  echo "windows: $out"
  case "$out" in *Files*) ;; *) echo "::error::asked for Files and got: $out"; fail=1 ;; esac

  echo "== ...and stops cleanly"
  if [ -n "$pid" ]; then
    kill -TERM "$pid" 2>/dev/null
    for _ in $(seq 1 20); do kill -0 "$pid" 2>/dev/null || break; sleep 1; done
    if kill -0 "$pid" 2>/dev/null; then
      echo "::error::the desktop did not stop on SIGTERM"; kill -9 "$pid" 2>/dev/null; fail=1
    else
      echo "stopped"
    fi
  else
    echo "::error::no pid for the desktop"; fail=1
  fi
  return "$fail"
}

# ---------------------------------------------------------------- run

run kiln-unit-tests      kiln_unit_tests
run seed-dash           seed_dash
run repos-lock-covers    repos_lock_covers_requirements
if [ -e "$ROOT/.ci-fresh-local" ]; then
  skip repos-lock-pinned "a ci-fresh --local workspace: local commits, not repos.lock's pins"
else
  run repos-lock-pinned    repos_lock_pinned
fi
run cl-marmot-gates      cl_marmot_gates
run operandi-tests       operandi_tests

if [ "$FULL" = 1 ]; then
  run mac-turnkey        mac_turnkey
else
  skip mac-turnkey "fresh-Mac build and desktop; run with --full"
fi

# ---------------------------------------------------------------- summary

{
  echo "ci-local $(date '+%Y-%m-%d %H:%M:%S')"
  echo "pass: ${PASS[*]:-none}"
  echo "fail: ${FAIL[*]:-none}"
  echo "skip: ${SKIP[*]:-none}"
} > "$RESULT_FILE"

say "summary"
echo "passed:  ${#PASS[@]}  ${PASS[*]:-}"
echo "failed:  ${#FAIL[@]}  ${FAIL[*]:-}"
echo "skipped: ${#SKIP[@]}"
for s in ${SKIP[@]+"${SKIP[@]}"}; do echo "  - $s"; done
echo "record: $RESULT_FILE"

[ "${#FAIL[@]}" = 0 ]
