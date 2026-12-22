# spawn and templates

Covered by: `rex-team/tests/unit/templates_test.lua`, `rex-team/tests/unit/registry_test.lua`, `rex-team/tests/test_profile_exec.py`; `rex-team/tests/e2e.sh` sections 2, 11 and 14 (refusals, children ending with the parent, launch queue).
Only a live drive shows: that Rex opens the tab, the program runs in the given folder, and (Claude children only) that the template launches, the hooks load and a resume record appears.

## Sub-features
- `templates`; `spawn <template> <name> "<task>"`; `spawn cmd <name> -- <program>`.
- `--dry-run`, `--cwd`, `--model`, `--effort`, `--profile`, `--peers`, `--here`, `--outlive-parent`.
- Refusals: duplicate name, no task, reserved or bad name, missing folder, unknown template.

## How a user reaches it
The command, or the palette action "Agents: Start Agent…".

## Driving it
```sh
rec $RT templates                                     # 8 rows
rec $RT spawn --dry-run explorer vr-x "find nothing"  # full claude argv, "dry_run": true, nothing opens
rec $RT spawn --cwd "$EV/work" cmd vr-a -- sh -c 'echo vr-a-hello; sleep 45'
rec $RT spawn --cwd "$EV/work" cmd vr-b -- sh -c 'echo vr-b-fails; sleep 2; exit 3'
rec $RT spawn --cwd "$EV/work" cmd vr-a -- sleep 5    # exit 1, "already exists"
rec $RT ls                                            # both listed, "working running"
rec $RT read vr-a                                     # vr-a-hello
```
All ran on 2026-12-21. Not run: a real template child (costs a model session), `--profile`, `--here`, `--peers`, `--outlive-parent`, the palette action.

For a change in launch or hooks, also spawn one `explorer` with a one-line task, then check `ls --json` (`delivery: inbox`, `resumable`) and that its report arrives.

## Gotchas
- `--dry-run` of a template shows the path of the hooks settings file; it does not write it.
- Without `--cwd` the child starts in your folder. A folder Claude Code does not trust leaves a real child at a dialog.
- Tabs appear without taking focus; seeing one proves nothing by itself.
- A child's name depends on the state folder: in a scratch state the parent is `p<pane id>`.
