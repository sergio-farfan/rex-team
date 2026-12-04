# Changelog

## 0.2.0 - 2026-12-03
- Watcher (`lua/watch.lua`): notes the parent when a child is blocked, in error, ends or is closed; closes children when the parent's pane closes (`--outlive-parent` opts out). One watcher per account (lock in the state folder).
- Palette actions (`rexteam.actions`): Agents: Start Agent…, Go to Agent… (shift+cmd+a), Close Agent….
- `spawn` moved to `rexteam.spawn`, shared by the CLI and the palette; message delivery in `agents.deliver`.
- Claude Code skill `rex-team-skill/SKILL.md`.

## 0.1.0 - 2026-12-03
- `rex-team` command: spawn (templates and `cmd`), ls, wait, send, read, kill, whoami, templates.
- 8 Claude Code role templates adapted from herdr-team.
- Fixes found by tests: bracketed paste detection; follow-ups mark the child pending; a fast turn's `done` ends the wait; closed panes pruned from the registry.
