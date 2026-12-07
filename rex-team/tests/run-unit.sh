#!/bin/bash
# ==============================================================================
#  Title        : rex-team unit test runner
#  File         : rex-team/tests/run-unit.sh
#  Description  : Runs tests/unit/run.lua under Rex's Lua (rex do) against the copy
#                 of rex-team this script lives in, with a fresh state folder
#                 and a copy of the fixture templates (tests add their own).
#  Author       : Sergio Farfan <sergio.farfan@gmail.com>
#  Version      : 2.0.0
#  Created      : 2026-12-04
#  Updated      : 2026-12-06
#  License      : MIT (see LICENSE)
#  Repository   : https://github.com/sergio-farfan/rex-team
#  Runtime      : bash  |  rex (Rex CLI, Lua 5.1)
# ==============================================================================
# Usage: run-unit.sh        Exit: the exit code of the run (0 pass, 1 failures).
set -u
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
