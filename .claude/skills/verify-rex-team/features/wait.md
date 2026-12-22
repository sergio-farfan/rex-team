# wait

Covered by: `rex-team/tests/e2e.sh` (`wait-done`, `wait-blocked`, `wait-ignore-blocked`, `wait-abc`, `wait-cmd`; `wait-limit-*` and `wait-stopped-*` in section 17b, passed in a pane on 2026-12-21), `rex-team/tests/unit/agents_test.lua`, `rex-team/tests/test_parity.py` (`ChildHook`, what the child hook records).
Only a live drive shows: that the exit codes follow real panes' states on this Rex version.

## Sub-features
- Exit 0 none working, 3 still working, 4 a child needs attention.
- `--timeout S`, `--any`, `--ignore-blocked`.
- States: working, blocked, stopped, exited, unknown, waiting (usage limit).

## How a user reaches it
`rex-team wait`, once per tool call, after spawning.

## Driving it
With `vr-a` (sleeps 45 s) and `vr-b` (exits 3 after 2 s) from the spawn drive:
```sh
rec $RT wait --timeout 8     # vr-b "exited exit 3", vr-a "working running", STILL WORKING, exit 3
rec $RT wait --timeout 90    # both exited (exit 0 and exit 3), DONE, exit 0
```
Ran on 2026-12-21 with those results. Not run: `--any`, exit 4, `--ignore-blocked`, waiting on a usage limit (all need an agent child).

## Gotchas
- A failed program is still "exited" and `wait` still returns 0: read the status column, not only the code.
- `cmd` children ignore reported states: they are working until they exit. So exit 4 cannot be driven with them.
- Other children of this pane count too.
- The default timeout is 540 s; set the tool call's limit above it or pass `--timeout`.
