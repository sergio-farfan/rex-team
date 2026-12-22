# adopt and resume after a restart

Covered by: `rex-team/tests/unit/confirm_test.lua`, `actions_test.lua`, `registry_test.lua` (all under `rex-team/tests/unit/`); `rex-team/tests/e2e.sh` section 12; `rex-team/tests/restart-test.sh` (a real server stop and start, operator only).
Only a live drive shows: that Claude children come back in their conversation after a restart, and that the confirmation dialog appears and a click is taken. Both need the operator.

## Sub-features
- `adopt` (list), `adopt <old pane>`, `adopt <old pane> --force` (dialog in the Rex app).
- Resume records and `resumable` in `ls --json`; `cmd` children come back as a shell and count as exited.

## How a user reaches it
The command, after a restart resumed the parent in another pane.

## Driving it
```sh
rec $RT adopt --json    # read-only list of other parents' children; [] when there are none
```
Ran on 2026-12-21: `[]`. Not run: a takeover (needs an old parent that no longer runs an agent), `--force` (the operator's click), and the restart (it ends every program in every pane: never from inside Rex).

For a change here: run `run-e2e.sh`, then ask the operator to run `rex-team/tests/restart-test.sh` from Terminal.app and give you its output folder.

## Gotchas
- A change to `rex-team/lua/rexteam/actions.lua` or `confirm.lua` is live in the server only after the operator runs `rex config reload`.
- A scratch state folder is refused for `--force` (the server has another one), so that path cannot be tried in a sandbox.
