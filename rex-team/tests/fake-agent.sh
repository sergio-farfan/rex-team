#!/bin/bash
# Fake agent for rex-team tests: reports OSC 7501 states like a coding agent,
# reports to its parent with rex-team, then answers each input line.
st() { printf '\033]7501;state=%s:app=fake-agent\033\\' "$1"; }
RT=~/bin/rex/rex-team
st working; echo "fake: got task: ${!#}"; sleep 2
"$RT" send parent "STATUS: done RESULT: fake task finished" || echo "fake: report failed"
st done
while IFS= read -r line; do
  echo "fake: input [$line]"
  case "$line" in
    *BLOCK*) st blocked ;;
    *) st working; sleep 1; st done ;;
  esac
done
