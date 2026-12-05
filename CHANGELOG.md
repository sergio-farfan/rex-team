# Changelog

## 0.5.0 - 2026-12-05
Messages reach Claude Code without typing. Reviewed before release, in three rounds: the first found five ways in which a pane with the hook could still be typed into, and the routing was rebuilt around one rule: such a pane is never typed into. The second found gaps around that rule (a registration that arrives late or cannot be read, a queued message that could reach a later Claude Code process in the pane, a start time that cannot be read taken as "ended"), which were closed before the third. The third found look-alike hyphens and brackets that passed the forged-tag check, a queued message whose addressee was looked up a second time, a sweep that ran before the caller was checked, and a relative state folder; these were fixed after it. One more narrow look at those fixes found that a watcher note queued while the registration could not be read was not yet kept for the inbox only, and that a note whose queue marker could not be written was dropped with a log line only; both were fixed, and the reviewer read that fix. What round 3 left open is about the approach and is described in the README's limits.

The inbox
- A Claude Code session with the rex-team hook takes its messages itself. `send` and the watcher leave a message as a file in `inbox/<pane>/`; the session's waiting process hands it to Claude Code (a command hook with `"asyncRewake": true` that ends with status 2). An idle session is woken at once, a session in a turn sees the message at its next tool call, and an open dialog is left alone: nothing is typed. Probed on Claude Code 2.1.336 before it was built (fifteen probes, among them a permission dialog, `/clear`, `/compact`, Esc, ten wakes in a row, a 12-minute wait).
- Children started from a template whose program is `claude` get the hook for their launch (`claude --settings <state>/claude/hooks-<checksum>-<checksum>-<length>.json`, an absolute path: SessionStart, Stop and PostToolUse). The file is kept apart from the messages, is named after its content (two different checksums and the length) and is checked at every launch: one that does not hold what it should is written again, with a warning; nothing in `~/.claude/settings.json` is touched. Inline settings were tried and dropped: they push the resume report over the 2,048 bytes Rex is sure to accept, and two real children had no resume record (such a child does not come back after a restart). A template with its own `--settings` is started without the hook, with a warning. `rex-team hooks` prints the entries for your own sessions; `hooks --rearm` adds the PostToolUse entry.
- `hooks/inbox-hook` (bash) and `hooks/inbox_hook.py`: one waiter per session under a file lock, a heartbeat every 5 seconds, registration by the Claude Code process that started the hook (its id and start time, as `ps` prints it in UTC). The registration is read, decided on and written under a lock of its own; a process whose start time cannot be read is never taken as ended, and the waiter looks at its process's start time once a minute. Messages are stored as fields and addressed to that process. The hook checks owner, size, shape, names, addressee and forged tags again, repairs nothing, opens no link, and builds the tag itself. A hand-over is claimed, written out (without blocking, within ten seconds, or the claim goes back), then marked with the Claude Code process and the waiter in the file's name; only a hand-over that was written ends with status 2. The end of a turn of the process the file is for confirms it, once that waiter has ended; a message handed to a process that ended or was cleared first is written to `undelivered.log`. Process ids and the numbers in file names are checked for their range, and a file that breaks it is set aside. The hook leaves at once outside a Rex pane, inside Herdr, in a Claude Code started from another Claude Code session, when `inbox/` or the pane's folder is a link, and for a process that is not the pane's registered one while that one lives. `rex-team` itself refuses a state folder in which `agents`, `outbox`, `inbox` or `claude` is a link.
- The hook starts a waiter only in an interactive session: a one-shot `claude -p` waits for its hooks, and with a waiter it never finished (found by a probe; the hook now requires both marks Claude Code sets for an interactive session and leaves otherwise). A session that gets the hook twice (from its settings and from its launch) keeps one waiter.
- Routing (`rexteam.post`): a pane whose registration names its foreground Claude Code process is never typed into. It gets the message through the inbox when its waiter's heartbeat is fresh; otherwise the message waits in the queue (up to a day, then `undelivered.log`). A message the hook refuses is not sent any other way. A registration that cannot be read counts as one that is there: nothing is typed. Every other pane goes through the typing gate of 0.4.0, which now looks at the registration once more directly before it pastes. A message that waits is kept for the Claude Code process the routing decision was made for (id and start time): it reaches that process or none, and is never typed; one queued while the registration could not be read goes through an inbox only. A message whose queue marker cannot be written is not queued, and `send` says so (a watcher note in that case is written to `undelivered.log`). A message behind queued ones still goes behind them, and a new entry always sorts after every queued one (a watcher note could sort before a message queued earlier in the same second).
- `send --json` shows `via` (inbox or typed); `ls --json` shows `delivery` and `waiter` per child; `ls` writes down, file by file, what was left for a Claude Code process that has ended, and counts the files that were set aside. That sweep is part of the hook's Python (`sweep` in `hooks/inbox_hook.py`, which `ls` runs with a `python3` of its own once its options are read and the caller is checked): it takes files that are at least ten seconds old, knows a process by its id and its start time, leaves what it cannot be sure about, and claims a file by renaming it, so two `ls` at once write a message down once.
- `REX_TEAM_NO_INBOX=1` where `spawn` runs starts children without the hook, and in a Claude Code session's own environment makes its hook leave. It is not a sender's switch: a pane that has registered is never typed into. `REX_TEAM_HOOK_DEBUG=1` makes the hook log why it left.
- The templates tell agents that a message may arrive as a hook notification.

Smaller changes
- The forged-tag check reads fullwidth and small-form signs and a list of other look-alike brackets as the ASCII signs, and allows a non-ASCII character anywhere inside a tag: as nothing between two letters, as white space where the tag has some, or in place of its hyphen. In 0.4.0 a no-break or zero-width space after `<` got a tag past it. It is a list of what is refused and not complete: letters that look like Latin ones and look-alike signs outside the list are not covered (README, limits). The Lua check and the hook's Python check share one vector file (`tests/vectors/forged.json`).
- `send --file` and the default template folder are checked through links before anything is read. A relative `REX_TEAM_STATE` is refused.
- Every script and module starts with a file header: title, path in the repository, description, author, version, the dates it was created and last changed, licence (MIT, see LICENSE), repository and runtime. Templates, the test vectors and the documents carry none: a template must begin with its front matter, and JSON has no comments.
- `adopt` refuses an old pane whose foreground program Rex cannot name, that has an agent among that program's parents, or whose list of parents Rex leaves out.
- `ls` looks again at `resumable` for a child that was at a dialog when it started, whose launch lost the queue, or that had no record yet.
- A sibling that is no peer never makes a word ambiguous.
- Rex was updated on 4 December 2026 while this version was in review (`rex version` 1.0.1, API revision 31; before: 0.1.0-preview.25, revision 24). The two differences from Lua 5.1 that 0.4.0 found are gone there; the two tests that pinned them now pin Lua 5.1's behaviour, and the code is right on both. The last test runs of this version are on the updated Rex.

Tests: 586 unit assertions, 199 hook checks (`tests/run-hook.sh`), 345 end-to-end checks.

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
