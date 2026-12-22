# doctor and whoami

Covered by: `rex-team/tests/test_parity.py` (classes `Doctor`, `Wrapper`), `rex-team/tests/test_agent_mux.py`, `rex-team/tests/test_isolation.py`; `rex-team/tests/e2e.sh` for `version`, `help`, `whoami`, `hooks`.
Only a live drive shows: that this machine's settings, watcher, state modes and templates are right, and which multiplexer this session is in.

## Sub-features
- `doctor`, `doctor --json`: OK/WARN/FAIL/SKIP rows with a fix each; exit 1 only on FAIL; works outside a Rex pane.
- `whoami`, `whoami --quiet`: this pane's name, parent, multiplexer.
- `version`, `hooks [--rearm]`.

## How a user reaches it
Typing the command; `whoami --quiet` is also what agent-mux calls at session start.

## Driving it
```sh
rec $RT doctor                               # exit 0
rec env REX_TEAM_STATE=relative $RT doctor   # FAIL row for the state folder, exit 1
rec env -u REX_BLOCK $RT doctor              # last row SKIP, exit 0
rec env -u REX_BLOCK $RT ls                  # "REX_BLOCK is not set", exit 2
rec $RT whoami
```
All five ran on 2026-12-21 with those results. A healthy run has 11 rows.

## Gotchas
- A copy called by its own path warns "the same folder, two texts" even though nothing is broken: the inbox hook entries name `~/bin/rex`.
- `doctor` reads settings and files only. A green table does not show that spawn or delivery work.
- With `REX_TEAM_STATE` refused, the watcher row is SKIP, not OK.
