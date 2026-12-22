#!/bin/bash
# ==============================================================================
#  Title        : rex-team verify: a stand-in agent for the send drive
#  File         : .claude/skills/verify-rex-team/helpers/vr-agent.sh
#  Description  : Reports OSC 7501 states and echoes each line it is given, so a
#                 live "send" can be seen to arrive without starting a model.
#                 Sends nothing anywhere. Ends by itself after VR_SECS idle.
#  Author       : Sergio Farfan <sergio.farfan@gmail.com>
#  Version      : 0.1.0
#  Created      : 2026-12-21
#  Updated      : 2026-12-21
#  License      : MIT (see the rex-team LICENSE)
#  Repository   : https://github.com/sergio-farfan/rex-team
#  Runtime      : bash 3.2 or later, inside a Rex pane
# ==============================================================================
# Usage: rex-team spawn cmd vr-<x> -- bash <this file>
st() { printf '\033]7501;state=%s:app=vr-agent\033\\' "$1"; }
st idle; echo "vr-agent ready"
while IFS= read -r -t "${VR_SECS:-120}" line; do
  st working; echo "vr-agent input [$line]"; st "done"
done
echo "vr-agent exit"
