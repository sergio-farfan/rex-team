#!/bin/bash
# ==============================================================================
#  Title        : rex-team unit test runner
#  File         : rex-team/tests/run-unit.sh
#  Description  : Runs tests/unit/run.lua under Rex's Lua (rex do) against the copy
#                 of rex-team this script lives in, with a fresh state folder
#                 and a copy of the fixture templates (tests add their own).
#  Author       : Sergio Farfan <sergio.farfan@gmail.com>
#  Version      : 0.9.0
#  Created      : 2026-12-04
#  Updated      : 2026-12-17
#  License      : MIT (see LICENSE)
#  Repository   : https://github.com/sergio-farfan/rex-team
#  Runtime      : bash  |  rex (Rex CLI, Lua 5.1)
# ==============================================================================
# Usage: run-unit.sh        Exit: the exit code of the run (0 pass, 1 failures).
# Some checks need a Rex pane (rex.session_id is set only there): in agents_test
# the closed-pane and unknown-session checks, plus this pane's own checks
# (rex.block_id); in runtime_test the session id check. Outside a Rex pane they
# print one SKIP line each and the run still ends with fail=0.
set -u
if [ -z "${REX_BLOCK:-}" ]; then
  echo "note: not in a Rex pane (REX_BLOCK is not set): the suites agents_test and runtime_test skip their pane checks" >&2
fi
TESTS=$(cd "$(dirname "$(readlink -f "$0")")" && pwd)
ROOT=$(dirname "$TESTS")
BASE=${TMPDIR:-$(getconf DARWIN_USER_TEMP_DIR)}
STATE=$(mktemp -d "${BASE%/}/rex-team-unit-XXXXXX") || exit 2
trap 'rm -rf "$STATE"' EXIT
cp -R "$TESTS/unit/fixtures/templates" "$STATE/templates" || exit 2
# the marker run.lua and adopt-apply.lua look for: this folder is a test's own
mkdir -p "$STATE/state" && (cd "$STATE/state" && pwd -P) >"$STATE/state/.rex-team-test-scratch" || exit 2
# REX_TEAM_SILENT_OK is set to show that it changes nothing any more (agents_test).
REX_TEAM_STATE=$STATE/state REX_TEAM_TEMPLATES=$STATE/templates REX_TEAM_SILENT_OK=bash,codex \
  rex "do" "$TESTS/unit/run.lua" lib="$ROOT/lua" dir="$TESTS/unit"
