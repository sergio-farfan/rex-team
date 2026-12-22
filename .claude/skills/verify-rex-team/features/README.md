# Features and sweep order

Run top to bottom. A full sweep takes a few minutes without the automated runners; the drives reuse the children of the ones before.

| Order | File | Covers |
|---|---|---|
| 1 | [doctor-whoami.md](doctor-whoami.md) | doctor, whoami, version, hooks |
| 2 | [spawn-templates.md](spawn-templates.md) | templates, spawn, dry run, spawn refusals |
| 3 | [wait.md](wait.md) | wait, exit codes, child states |
| 4 | [send-inbox.md](send-inbox.md) | send, refusals, inbox delivery, watcher notes |
| 5 | [read-ls-kill.md](read-ls-kill.md) | read, ls, kill, kill --dry-run |
| 6 | [snapshot-gate.md](snapshot-gate.md) | snapshot |
| 7 | [adopt-restart.md](adopt-restart.md) | adopt, resume after a restart |

Automated runners (run them first; they change no real state):

| Runner | Where it can run | Seen on 2026-12-21 |
|---|---|---|
| `python3 -m unittest discover -s rex-team/tests -p 'test_*.py'` | anywhere | 93 tests OK, about 50 s |
| `rex-team/tests/run-unit.sh` | a Rex pane | pass=1144 fail=0 skip=0 |
| `rex-team/tests/run-hook.sh` | a plain terminal, not a Claude Code session | not run |
| `rex-team/tests/run-e2e.sh` | a Rex pane; opens its own session in the app, about 10 min a run | pass=401 fail=0, about 6 min, section 17b included |

`run-e2e.sh` is the only automated cover for queued and blocked delivery, parent and child closing, peers and the queue of launches. Run it when the change touches those.
