# Changelog

## 0.3.0 - 2026-12-04
- Tested with a real Rex server stop and start: pane ids, the registry and Claude children survive.
- `adopt`: take over the children of a pane that no longer runs an agent (the parent was resumed in another pane).
- The watcher starts again from `ls`, `wait`, `send` and `adopt` after a restart.
- A `cmd` child that came back as a shell counts as exited.
- Claude children start one at a time and spawn waits for each one's resume record (parallel starts lost them); the registry records `resumable`.
- `tests/restart-test.sh`: restart test to run from outside Rex.
- The shell rule applies only when the Rex server's `instance_id` changed since the spawn, so a running shell-script `cmd` child is not marked exited.
- spawn records `resume_wait_s` and warns when no resume record came within 40 s. `REX_TEAM_PARALLEL=1` turns the queue off (tests only).
- e2e: script `cmd` child and `adopt` cases (40 checks).

## 0.2.0 - 2026-12-03
- Watcher (`lua/watch.lua`): notes the parent when a child is blocked, in error, ends or is closed; closes children when the parent's pane closes (`--outlive-parent` opts out). One watcher per account (lock in the state folder).
- Palette actions (`rexteam.actions`): Agents: Start Agent…, Go to Agent… (shift+cmd+a), Close Agent….
- `spawn` moved to `rexteam.spawn`, shared by the CLI and the palette; message delivery in `agents.deliver`.
- Claude Code skill `rex-team-skill/SKILL.md`.

## 0.1.0 - 2026-12-03
- `rex-team` command: spawn (templates and `cmd`), ls, wait, send, read, kill, whoami, templates.
- 8 Claude Code role templates adapted from herdr-team.
- Fixes found by tests: bracketed paste detection; follow-ups mark the child pending; a fast turn's `done` ends the wait; closed panes pruned from the registry.
