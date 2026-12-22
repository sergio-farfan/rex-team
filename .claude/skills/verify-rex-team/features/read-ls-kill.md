# read, ls and kill

Covered by: `rex-team/tests/e2e.sh` (`read-*`, `ls-*`, `kill*`, sections 7, 10 and 11; `kill-dry-run*` in section 17b, passed in a pane on 2026-12-21), `rex-team/tests/unit/registry_test.lua`, `rex-team/tests/unit/tabs_test.lua`, `rex-team/tests/unit/agents_test.lua`.
Only a live drive shows: that the pane really closes, the screen text comes back, and the sidebar tree is redrawn (the last needs a person to look).

## Sub-features
- `ls`, `ls --all`, `ls --json`; warnings for damaged records and undelivered messages.
- `read <name> [--lines N]`, own children only.
- `kill <name>` (the whole branch), `kill --dry-run`, `kill --all` (never used here).

## How a user reaches it
The commands; palette "Agents: Go to Agent…" and "Agents: Close Agent…".

## Driving it
```sh
rec $RT read vr-b               # vr-b-fails (an exited pane stays readable)
rec $RT read vr-nobody          # exit 1, "own children only"
rec $RT ls --json               # state, status, kind, parent for each
rec $RT kill --dry-run vr-a     # "would close ... 1 pane(s) would be closed, none was"
rec $RT ls                      # vr-a still there
rec $RT kill vr-a               # "closed 1 pane(s): ..."
rec $RT kill vr-b
rec $RT ls                      # no vr- rows
rec rex do rex-team/tests/pane.lua block=<vr-b block id>   # closed
```
Ran on 2026-12-21 with those results. Not run: a branch with grandchildren, `--lines` on a long scrollback, tree labels, the palette.

## Gotchas
- `ls --json` prints warnings before the JSON when both streams are captured: capture stdout alone before parsing.
- The "N message(s) could never be delivered" warning is history of the whole state folder. Compare N before and after; do not delete the file.
- `ls` removes records of panes Rex says are closed, so it is not purely read-only.
