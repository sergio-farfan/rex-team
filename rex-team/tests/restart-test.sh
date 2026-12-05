#!/bin/bash
# ==============================================================================
#  Title        : rex-team restart test
#  File         : rex-team/tests/restart-test.sh
#  Description  : Snapshots Rex sessions, the rex-team registry and each child's
#                 resume record; stops and starts the Rex server; waits for
#                 programs to come back; snapshots again and summarises.
#                 RUN IT FROM macOS Terminal.app, NOT inside Rex: stopping the
#                 server ends every program in every Rex pane.
#  Author       : Sergio Farfan <sergio.farfan@gmail.com>
#  Version      : 1.0.2
#  Created      : 2026-12-03
#  Updated      : 2026-12-05
#  License      : MIT (see LICENSE)
#  Repository   : https://github.com/sergio-farfan/rex-team
#  Runtime      : bash  |  rex (run from Terminal.app, outside Rex)
# ==============================================================================
# Usage: restart-test.sh [OUT_DIR]   (default: ./restart-<time>)
set -u
# Rex adds its CLI to PATH only inside Rex panes; outside, use the app's copy.
REX=$(command -v rex || true)
[ -n "$REX" ] || REX="$HOME/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS/rex"
[ -x "$REX" ] || { echo "Cannot find the rex CLI (looked on PATH and at $REX)" >&2; exit 2; }
rex() { "$REX" "$@"; }
OUT=${1:-./restart-$(date +%Y%m%d-%H%M%S)}; mkdir -p "$OUT"
REG=${REX_TEAM_STATE:-$HOME/.local/state/rex-team}/agents
if [ -n "${REX_BLOCK:-}" ]; then echo "Refusing: this shell runs inside Rex (REX_BLOCK is set). Use Terminal.app." >&2; exit 2; fi
snap() { # $1 = before | after
  local d="$OUT/$1"; mkdir -p "$d/registry"
  rex ls --json > "$d/sessions.json" 2>&1
  for s in $(python3 -I -c 'import json,sys; print(" ".join(x["session_id"] for x in json.load(open(sys.argv[1]))["sessions"]))' "$d/sessions.json"); do
    rex session inspect "$s" --json > "$d/session-${s#session:}.json" 2>&1
  done
  cp "$REG"/*.json "$d/registry/" 2>/dev/null
  for f in "$REG"/*.json; do
    [ -f "$f" ] || continue
    b=$(python3 -I -c 'import json,sys; r=json.load(open(sys.argv[1])); print(r["block_id"], r["session_id"])' "$f")
    set -- $b
    rex block call -s "$2" -b "$1" program_resume_records > "$d/resume-${1#block:}.json" 2>&1
    rex block call -s "$2" -b "$1" process > "$d/process-${1#block:}.json" 2>&1
  done
  ps -axo pid,command | grep "[w]atch.lua" > "$d/watcher.txt"
  date -u +%FT%TZ > "$d/time.txt"
}
echo "1/4 snapshot before"; snap before
# Dry check: REX_TEAM_SNAPSHOT_ONLY=1 takes the first snapshot and stops (no server stop).
[ "${REX_TEAM_SNAPSHOT_ONLY:-}" = 1 ] && { echo "snapshot only: $OUT/before"; exit 0; }
python3 -I -c 'import json,sys; json.load(open(sys.argv[1]))["sessions"]' "$OUT/before/sessions.json" 2>/dev/null || { echo "The before snapshot failed (see $OUT/before/sessions.json); not stopping the server." >&2; exit 1; }
[ -n "$(ls "$OUT/before"/resume-*.json 2>/dev/null)" ] || { echo "No rex-team children found in the registry; not stopping the server." >&2; exit 1; }
echo "2/4 rex server stop"; rex server stop; rc=$?; echo "exit $rc" > "$OUT/stop.txt"
[ "$rc" = 0 ] || { echo "rex server stop failed (exit $rc); stopping here." >&2; exit 1; }
sleep 10
echo "3/4 rex server start"; rex server start; echo "exit $?" > "$OUT/start.txt"
echo "    waiting 90 s for programs to come back"; sleep 90
echo "4/4 snapshot after"; snap after
python3 -I - "$OUT" <<'PY' | tee "$OUT/SUMMARY.txt"
import glob, json, os, sys
out = sys.argv[1]
def load(p):
    try: return json.load(open(p))
    except Exception as e: return {"error": str(e)}
def blocks(d):
    ids = set()
    for f in glob.glob(os.path.join(out, d, "session-*.json")):
        for w in load(f).get("windows", []):
            for l in w.get("layers", []):
                for b in l.get("blocks", []): ids.add(b["block_id"])
    return ids
b0, b1 = blocks("before"), blocks("after")
print("blocks before %d, after %d, same ids kept %d" % (len(b0), len(b1), len(b0 & b1)))
for f in sorted(glob.glob(os.path.join(out, "before", "registry", "*.json"))):
    r = load(f); key = r["block_id"].split(":",1)[1]
    p1 = load(os.path.join(out, "after", "process-%s.json" % key))
    fg = (p1.get("foreground") or {}).get("argv0") or (p1.get("foreground") or {}).get("name")
    r0 = load(os.path.join(out, "before", "resume-%s.json" % key)).get("records") or []
    print("%-24s kind=%-9s block kept=%-5s record before=%-5s foreground after=%s" % (r["name"], r["kind"], r["block_id"] in b1, bool(r0 and r0[0].get("trusted")), fg))
print("registry after:", len(glob.glob(os.path.join(out, "after", "registry", "*.json"))), "files")
print("watcher before:", open(os.path.join(out, "before", "watcher.txt")).read().strip() or "none")
print("watcher after: ", open(os.path.join(out, "after", "watcher.txt")).read().strip() or "none")
PY
echo "Done. Results in $OUT"
