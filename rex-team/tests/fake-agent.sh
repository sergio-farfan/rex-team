#!/bin/bash
# ==============================================================================
#  Title        : rex-team test double: a fake agent
#  File         : rex-team/tests/fake-agent.sh
#  Description  : Stands in for a coding agent in the rex-team tests. Reports
#                 OSC 7501 states, reports to its parent with rex-team, then
#                 does what each input line tells it (see the case below).
#                 PASTE=1 turns on bracketed paste and joins a pasted message
#                 into one input, its line ends shown as \n.
#  Author       : Sergio Farfan <sergio.farfan@gmail.com>
#  Version      : 2.0.0
#  Created      : 2026-12-03
#  Updated      : 2026-12-05
#  License      : MIT (see LICENSE)
#  Repository   : https://github.com/sergio-farfan/rex-team
#  Runtime      : bash 3.2 or later, inside a Rex pane
# ==============================================================================
st() { printf '\033]7501;state=%s:app=fake-agent\033\\' "$1"; }
RT=${RT:-$HOME/bin/rex/rex-team}
UNBLOCK=${REX_TEAM_STATE:-/nonexistent}/unblock/${REX_BLOCK#block:}
say() { local out; out=$("$@" 2>&1 </dev/null); echo "fake: send said: $out"; }
[ "${PASTE:-0}" = 1 ] && printf '\033[?2004h'
st working; echo "fake: got task: ${!#}"; sleep 1
say "$RT" send parent "STATUS: done RESULT: fake task finished"
st "done"
buf=""; inpaste=0
while IFS= read -r line; do
  if [ "${PASTE:-0}" = 1 ]; then
    case "$line" in *$'\033[200~'*) inpaste=1; buf="" ;; esac
    if [ "$inpaste" = 1 ]; then
      buf="$buf${buf:+\\n}$line"
      case "$line" in
        *$'\033[201~'*) inpaste=0; line=${buf//$'\033[200~'/}; line=${line//$'\033[201~'/} ;;
        *) continue ;;
      esac
    fi
  fi
  echo "fake: input [$line]"
  body=${line#*> | }; body=${body% | </rex-team>}
  case "$body" in
    "EXIT "*) exit "${body#EXIT }" ;;
    *BLOCK*) # blocked until the test makes the unblock file; nothing is read meanwhile
      st blocked
      while [ ! -e "$UNBLOCK" ]; do sleep 0.3; done
      rm -f "$UNBLOCK"; st "done" ;;
    "REPORT "*) say "$RT" send parent "${body#REPORT }"; st "done" ;;
    "PEER "*) rest=${body#PEER }; say "$RT" send "${rest%% *}" "${rest#* }"; st "done" ;;
    "RUN "*) # run a rex-team command and show what it answered
      # shellcheck disable=SC2086
      out=$("$RT" ${body#RUN } 2>&1 </dev/null); echo "fake: ran: $out" | tr '\n' ' '; echo; st "done" ;;
    *) st working; sleep 1; st "done" ;;
  esac
done
