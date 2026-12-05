#!/bin/bash
# ==============================================================================
#  Title        : rex-team tests: the parent pane of a second session
#  File         : rex-team/tests/second-parent.sh
#  Description  : Starts one fake child, writes down the report typed into this
#                 pane, makes the child block and writes down the watcher's note.
#  Author       : Sergio Farfan <sergio.farfan@gmail.com>
#  Version      : 1.0.0
#  Created      : 2026-12-04
#  Updated      : 2026-12-05
#  License      : MIT (see LICENSE)
#  Repository   : https://github.com/sergio-farfan/rex-team
#  Runtime      : bash 3.2 or later, inside a Rex pane
# ==============================================================================
# rex-team tests: the parent pane of a second Rex session. Starts one fake
# child, writes down the report typed into this pane, makes the child block
# and writes down the watcher's note. $1 = path prefix for its output files.
OUTF=$1
printf '\033]7501;state=idle:app=e2e\033\\'   # this pane reports its state, like a real agent
"$RT" spawn fake far "far task" >"$OUTF.spawn" 2>&1 </dev/null
IFS= read -r -t 60 line; printf '%s\n' "$line" >"$OUTF.report"
"$RT" send far "please BLOCK now" >"$OUTF.send" 2>&1 </dev/null
IFS= read -r -t 60 line; printf '%s\n' "$line" >"$OUTF.note"
sleep 900
