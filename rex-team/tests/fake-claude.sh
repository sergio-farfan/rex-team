#!/bin/bash
# ==============================================================================
#  Title        : rex-team test double: Claude Code with the inbox hook
#  File         : rex-team/tests/fake-claude.sh
#  Description  : Stands in for a Claude Code session in the rex-team tests. The
#                 template starts it with the process name "claude". It reports
#                 OSC 7501 states and runs the inbox hook the way Claude Code
#                 does: at the start, and again when a turn ends. A hand-over
#                 starts a turn: it reports "working" and has no waiter for
#                 some seconds, then reports "idle" and starts the hook again.
#                 It prints what the hook hands over and every line typed into
#                 it, and runs a rex-team command for a message that says
#                 "RUN <words>".
#                 Control files in $REX_TEAM_STATE/fakeclaude/<pane>/: turn
#                 holds the seconds a turn takes (2 when it is not there);
#                 work and idle set the state; while hold is there the hook is
#                 not started again; stop ends the waiter that runs.
#  Author       : Sergio Farfan <sergio.farfan@gmail.com>
#  Version      : 1.1.0
#  Created      : 2026-12-04
#  Updated      : 2026-12-05
#  License      : MIT (see LICENSE)
#  Repository   : https://github.com/sergio-farfan/rex-team
#  Runtime      : bash 3.2 or later, inside a Rex pane
# ==============================================================================
st() { printf '\033]7501;state=%s:app=fake-claude\033\\' "$1"; }
export CLAUDE_CODE_ENTRYPOINT=cli CLAUDE_CODE_SESSION_ATTENDED=1 CLAUDE_PID=$$   # what Claude Code sets for an interactive session's hooks
HOOK=$1
RT=${RT:-$HOME/bin/rex/rex-team}
CTL=${REX_TEAM_STATE:-/nonexistent}/fakeclaude/${REX_BLOCK#block:}
mkdir -p "$CTL"
ev=$CTL/event.json; out=$CTL/hook.err; hp=""; turning=0; until=0
# the hook is this process's own child, as it is Claude Code's
start() { printf '{"hook_event_name":"%s","session_id":"e2e-fake"}' "$1" >"$ev"; "$HOOK" <"$ev" 2>"$out" & hp=$!; }
act() { # a message that says RUN <words>: run that rex-team command and show its answer
  local words; words=$(printf '%s\n' "$1" | grep -o 'RUN .*' | head -1)
  [ -n "$words" ] || return 0
  # shellcheck disable=SC2086
  echo "fake-claude: ran: $("$RT" ${words#RUN } 2>&1 </dev/null | tr '\n' ' ')"
}
st idle; echo "fake-claude: started"
start SessionStart
while :; do
  if [ -n "$hp" ] && ! kill -0 "$hp" 2>/dev/null; then
    wait "$hp"; code=$?; hp=""
    if [ "$code" = 2 ]; then
      # a hand-over wakes the session: a turn runs, and no waiter is there until it ends
      secs=2; [ -s "$CTL/turn" ] && secs=$(cat "$CTL/turn")
      st working; turning=1; until=$((SECONDS + secs))
      echo "fake-claude: hook handed over: $(tr '\n' ' ' <"$out")"
      act "$(cat "$out")"
    fi
  fi
  if [ -e "$CTL/stop" ]; then rm -f "$CTL/stop"; [ -n "$hp" ] && kill "$hp" 2>/dev/null; fi
  if [ "$turning" = 1 ] && [ "$SECONDS" -ge "$until" ]; then turning=0; st idle; fi
  if [ -z "$hp" ] && [ "$turning" = 0 ] && [ ! -e "$CTL/hold" ]; then start Stop; fi
  if [ -e "$CTL/work" ]; then rm -f "$CTL/work"; st working; fi
  if [ -e "$CTL/idle" ]; then rm -f "$CTL/idle"; st idle; fi
  if IFS= read -r -t 1 line; then echo "fake-claude: typed input [$line]"; fi
done
