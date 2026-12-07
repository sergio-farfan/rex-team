#!/bin/bash
# ==============================================================================
#  Title        : rex-team end-to-end test runner
#  File         : rex-team/tests/run-e2e.sh
#  Description  : Runs tests/e2e.sh in a scratch Rex session against the copy of
#                 rex-team this script lives in. Each run gets a fresh state
#                 folder; the output of each run is kept in e2e-run-<n>.txt.
#                 Always closes the scratch session and the run's watcher.
#  Author       : Sergio Farfan <sergio.farfan@gmail.com>
#  Version      : 1.0.0
#  Created      : 2026-12-04
#  Updated      : 2026-12-05
#  License      : MIT (see LICENSE)
#  Repository   : https://github.com/sergio-farfan/rex-team
#  Runtime      : bash  |  python3  |  rex (must run inside a Rex pane)
# ==============================================================================
# Usage: run-e2e.sh [--repeat N] [--keep]
#   OUT_DIR    output folder (default $TMPDIR/rex-team-e2e)
#   E2E_LIMIT  seconds one run may take (default 1200)
# The state folder of a failed run is kept; --keep keeps every run's.
# Exit: 0 every run ended with fail=0; 1 otherwise; 2 usage error.
set -u

usage() { echo "usage: run-e2e.sh [--repeat N] [--keep]" >&2; exit 2; }

REPEAT=1; KEEP=0
while [ $# -gt 0 ]; do
  case "$1" in
    --repeat) [ $# -ge 2 ] || usage; REPEAT=$2; shift 2 ;;
    --keep) KEEP=1; shift ;;
    -h|--help) usage ;;
    *) usage ;;
  esac
done
case "$REPEAT" in ''|*[!0-9]*) usage ;; esac
[ "$REPEAT" -ge 1 ] || usage

if [ -z "${REX_BLOCK:-}" ]; then
  echo "run-e2e.sh: REX_BLOCK is not set; run this inside a Rex pane" >&2
  exit 2
fi

SELF=$(readlink -f "$0")
TESTS=$(dirname "$SELF")
ROOT=$(dirname "$TESTS")
RT=$ROOT/rex-team
export RT
[ -x "$RT" ] || { echo "run-e2e.sh: $RT not found or not executable" >&2; exit 2; }

BASE=${OUT_DIR:-${TMPDIR:-$(getconf DARWIN_USER_TEMP_DIR)}/rex-team-e2e}
BASE=${BASE//\/\//\/}
mkdir -p "$BASE" || exit 2

SID=""; ST=""
kill_session() {
  if [ -n "$SID" ]; then rex kill "$SID" >/dev/null 2>&1; SID=""; fi
}
kill_watcher() {
  local pid
  [ -n "$ST" ] && [ -f "$ST/watch.pid" ] || return 0
  pid=$(cat "$ST/watch.pid" 2>/dev/null)
  case "$pid" in ''|*[!0-9]*) return 0 ;; esac
  if ps -o command= -p "$pid" 2>/dev/null | grep -q 'watch\.lua'; then
    kill "$pid" 2>/dev/null
  fi
}
cleanup() { kill_session; kill_watcher; }
trap 'cleanup; exit 130' INT TERM
trap cleanup EXIT

LIMIT=${E2E_LIMIT:-1200}   # seconds one run may take
rc=0
n=1
while [ "$n" -le "$REPEAT" ]; do
  RUN=$(mktemp -d "$BASE/state-XXXXXX") || exit 2
  ST=$RUN
  OUT=$BASE/e2e-run-$n.txt
  : >"$OUT"
  mkdir -p "$ST/templates"
  (cd "$ST" && pwd -P) >"$ST/.rex-team-test-scratch"   # the marker tests/adopt-apply.lua looks for: the folder's resolved path
  python3 -I -c '
import os, sys
src, dst, st, root, rt = sys.argv[1:6]
for name in os.listdir(src):
    if name.endswith(".md"):
        s = open(os.path.join(src, name)).read()
        for k, v in (("@@STATE@@", st), ("@@ROOT@@", root), ("@@RT@@", rt)):
            s = s.replace(k, v)
        open(os.path.join(dst, name), "w").write(s)
' "$TESTS/templates" "$ST/templates" "$ST" "$ROOT" "$RT" || { echo "run $n: cannot render the templates" >&2; rc=1; n=$((n+1)); continue; }

  echo "== run $n of $REPEAT (state $ST)"
  JSON=$(rex new "rex-team-e2e-$$-$n" --json -- env RT="$RT" "$TESTS/e2e.sh" "$OUT" "$ST" 2>&1)
  SID=$(printf '%s' "$JSON" | python3 -I -c 'import json,sys; print(json.loads(sys.stdin.read())["session_id"])' 2>/dev/null)
  if [ -z "$SID" ]; then
    echo "run $n: could not start the scratch session: $JSON" >&2
    rc=1; n=$((n+1)); continue
  fi

  waited=0
  while [ "$waited" -lt "$LIMIT" ]; do
    grep -q 'E2E pass=' "$OUT" 2>/dev/null && break
    sleep 4; waited=$((waited+4))
  done
  if ! grep -q 'E2E pass=' "$OUT" 2>/dev/null; then
    echo "TIMEOUT run $n: no result after ${LIMIT}s" | tee -a "$OUT"
    rc=1
  fi
  kill_session
  kill_watcher

  grep '^FAIL ' "$OUT"
  RES=$(grep 'E2E pass=' "$OUT" | tail -1)
  echo "run $n: ${RES:-no result line}"
  case "$RES" in *" fail=0") ;; *) rc=1 ;; esac
  echo "output: $OUT"

  # sessions the test itself opened (its second-session check) end with the run
  for s in $(rex ls --json 2>/dev/null | python3 -I -c 'import json,sys
try:
    print(" ".join(x["session_id"] for x in json.load(sys.stdin)["sessions"] if x.get("label","").startswith("rex-team-e2e-far-")))
except Exception:
    pass'); do rex kill "$s" >/dev/null 2>&1; done
  case "$RES" in *" fail=0") [ "$KEEP" = 0 ] && rm -rf "$ST" ;; *) echo "state kept for a look: $ST" ;; esac
  ST=""
  n=$((n+1))
done
exit "$rc"
