# Changelog

## 0.4.0 - 2026-12-04
After the first full review of the code: four independent reads (about 45 distinct findings), then a second round on the fixes (39 findings). What stays open is listed under "Known gaps" in the README.

Typing into panes
- One gate, `agents.deliver`: nothing is typed into a pane that is blocked, cannot be read, runs no agent, runs Claude Code without a session yet, or runs a program that reports no state to Rex (`REX_TEAM_SILENT_OK` lets the operator allow one). The state is read directly before the paste and again after it; Enter is withheld when that last look finds the pane blocked, closed or unreadable.
- A message or note for a pane at a prompt is queued (`outbox/`) and typed by the watcher, in order, when the prompt is answered; `send` answers "queued". A pane that cannot be read, or shows no agent for the moment, is waited for (10 and 2 minutes from the first such answer). What can never be typed goes to `undelivered.log`.
- `send --file <path>` for anything longer than a line or with quotes, backticks or $ signs; the templates and the launch text tell agents to report that way. A leading `/` or `!` is no longer refused (a path-only message was).
- Forged-tag guard: any letter case, and also `system-reminder` tags and herdr-msg lines. Names reach a tag only as letters, digits, - and _.
- Sibling messages need `--peers` (on either side); 0.3.0 let any sibling message any sibling.

State and records
- Every call names the pane's Rex session, so panes of other sessions can be read; a failed call means "unknown", never "closed". Records are deleted only when Rex confirms the pane is closed.
- Registry files are validated (pane id against the file name, name characters); damaged ones are reported by `ls`. Field types are checked too. Each writer uses its own temporary file. A change is made to the record as it is on disk (read, change, write, with no lock between processes). What a parent learns about a child is written by that parent only; the watcher writes its own marks, and `adopt` the new parent.
- The record is written as soon as the pane opens, before the wait for the resume record.
- `kill`, the watcher and the palette mark a record as closing, close the pane, and remove the record only once the pane is closed.

Watcher
- One watcher per state folder by an owner token and a heartbeat (no pid is trusted); it ends a watcher left by 0.3.0.
- A sweep at start and every minute handles what happened while no watcher ran.
- An error in a handler is logged (`watch.log`) and does not end the watcher.

Commands
- `wait --ignore-blocked`; a Claude Code child silent for a minute counts as needing attention; `wait` sees children started or adopted meanwhile.
- `adopt` refuses a pane that still runs an agent or cannot be read; without `--force` (the operator's) it also refuses children that no agent started, children of another conversation, and children with no recorded conversation. It never adopts the caller itself or its ancestors.
- A word that fits two children, in whatever way, is refused; so is one that fits a child and the parent or a peer. `parent` is reserved; names are 40 characters at most.
- A state or template folder in Herdr's files is refused by the wrapper before anything is listed (as written, through a link, in any letter case).
- `kill --all`, `version`, `help` (exit 0); usage errors exit 2. `--json` prints `[]` for an empty list; warnings go to stderr.
- A command's options are read wherever they stand up to `--`; after `spawn cmd <name>` the program's arguments are passed on untouched (0.3.0 removed a `--json` among them).
- `read` works on a long scrollback (it reads the end of it). Relative `--cwd` and `--file` paths are taken from the caller's folder.
- Every child's pane is kept when its program ends, so its last screen and exit status can be read.
- New panes go beside the largest pane of the agents tab, so ten children make a grid.
- The launch queue has an owner token that its holder renews, waits up to 15 minutes, and is released when a launch fails. `spawn` looks at the resume record Rex marks as chosen, warns when it is missing, for another program or not trusted, and stops waiting when the child is at a prompt or a dialog.
- Faster: one process start in the wrapper instead of one per ancestor, and far fewer in Lua (0.3.0: whoami 1.1 to 2.1 s, templates 2.95 s).
- A copy elsewhere than `~/bin/rex` uses its own watcher, templates and command path. Palette actions that start or close an agent are meant for a key or the palette (they check the origin Rex passes).
- An agent run by an interpreter (node, python) is recognised by its script name.

Tests
- `tests/run-unit.sh`: 346 assertions on the modules under Rex's Lua. `tests/run-e2e.sh`: 246 checks in a scratch session, with deadlines instead of fixed sleeps. Tried with real Claude Code children on 4 December 2026: report and follow-up, a permission prompt, the folder-trust dialog, four children started at once.

Found on the way: two differences between Rex's Lua and Lua 5.1 (see README).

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
