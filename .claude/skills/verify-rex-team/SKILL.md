---
name: verify-rex-team
description: Prove rex-team still works after a change by driving its real commands with throwaway children in a Rex pane and keeping the output as evidence.
disable-model-invocation: true
---

# verify-rex-team

Run this after a change to rex-team, before calling the change good. It does not replace the tests; it adds what they cannot see: the installed copy, this machine's settings, the live Rex server and watcher.

Files: this page, `features/README.md` (index and sweep order), one file per feature under `features/`, `helpers/vr-agent.sh` (a stand-in agent for the send drive). Paths that start with `rex-team/`, `rex-team-skill/` or `.claude/` are relative to the root of the clone under test: run every command from that root.

## 1. Pick the copy under test

| Copy | Command | State |
|---|---|---|
| Installed | `~/bin/rex/rex-team` | the real one, `~/.local/state/rex-team` |
| Another clone or worktree | `rex-team/rex-team`, from its root | a scratch folder, watcher off |

- Check `ls -l ~/bin/rex` first. It is a link into a clone, so an edit in that clone is already live for every session on the machine. Testing "the checkout" there is testing the installed copy.
- For another copy, set both variables on every command, in the same shell call (zsh does not split a variable, so use an array):

  ```sh
  E=(env "REX_TEAM_STATE=$EV/state" REX_TEAM_NO_WATCH=1)
  "${E[@]}" rex-team/rex-team spawn cmd vr-c -- sh -c 'echo ok; sleep 3'
  ```

  With the watcher on, a second state folder gets a watcher of its own, and its notes are typed into your pane, which has no inbox registration there. With it off, nothing is queued and no notes come.
- With the real state, a second copy does not replace the running watcher when the version string is the same, so watcher changes are not exercised (see Doctor).
- Palette actions are loaded by the Rex server from `~/bin/rex/lua`. No drive here covers another copy's palette actions.

## 2. Launch: the evidence folder

```sh
EV="${TMPDIR:-/tmp}/verify-rex-team/$(date +%Y%m%d-%H%M%S)"; mkdir -p "$EV/work"
RT=~/bin/rex/rex-team   # the installed copy; for another copy use the form in section 1
rec() { local out rc; out=$("$@" 2>&1 </dev/null); rc=$?; printf '$ %s\n%s\n[exit %s]\n\n' "$*" "$out" "$rc" | tee -a "$EV/drives.log"; }
```

Shell functions and variables do not survive between tool calls: define them again in each call. Spawn with `--cwd "$EV/work"` so no child sits in a project.

## 3. Doctor, before anything else

```sh
rec $RT version
rec $RT doctor                 # changes nothing; every row OK, exit 0
rec $RT whoami                 # "multiplexer: rex (... runs this session)"
rec $RT ls                     # note what is already there, and any warning count
rec cmp ~/.claude/skills/rex-team/SKILL.md rex-team-skill/SKILL.md   # no output
rec ps -o pid=,lstart= -p "$(cat ~/.local/state/rex-team/watch.pid)"
```

Stale or broken looks like this:

| Sign | Meaning |
|---|---|
| `FAIL` row, exit 1 | stop; fix with the row's own text, then run doctor again |
| `WARN` watcher heartbeat | no live watcher; `rex-team ls` starts one |
| `WARN` different or other paths to the inbox hook | settings name another copy than the one under test |
| watcher start time older than your change to `rex-team/lua/` | the watcher still runs the old code. `watcher_current` compares the version string only (`rex-team/lua/rexteam/spawn.lua`). Report it to the operator; do not kill the watcher other sessions use |
| `cmp` differs | the installed skill text is older or newer than the clone |
| `ls` lists children you did not start | real work in this pane; their state counts in `wait` |
| `HC_TERMINAL_ID` warning | inherited from Herdr; follow `whoami`'s multiplexer line |

Doctor does not check: the palette actions the server has loaded, the installed skill text, or the age of the watcher's code. The last two rows of the command block cover the second and third.

## 4. Drive

Follow the order in `features/README.md`. Rules for all drives:

- Every child's short name starts with `vr-`. Full names are `<parent>-vr-x`; the short name works in every command.
- Children are `spawn cmd` programs that echo or sleep briefly. A real Claude child costs a model session: only when the change is in launch, hooks or templates, and say so in the result.
- Run `ls` before the first spawn. `ls` and `wait` cover every child of this pane, not only yours.

## 5. Proof bar

A proof drives the real command path and shows the observable result: the exit code, the `ls` state, the delivered message on the receiver's screen or in your inbox, the file written, the pane reported `closed` by Rex. A screenshot of a pane opening is not proof. `spawn` printing "started" is not proof that the program ran: `read` it. "sent to" is not proof of arrival: `read` the receiver. A guard is proved from both sides: once refused, with the reason, and once let through.

Report each feature as `pass`, `fail` (with the output) or `not run` (with the reason). A unit or e2e pass is evidence of its own kind, not a live drive.

## 6. Never

- Restart, stop, update or reload the Rex server or app (`rex-team/tests/restart-test.sh` is for the operator, from Terminal.app).
- `kill --all`, `rex kill` of a session or pane this run did not make, or `read`/`send`/`kill` on a child this run did not start.
- `adopt --force`, `team_confirm`, or answering any prompt or dialog.
- Edit, delete or "clean" anything under `~/.local/state/rex-team`, including `undelivered.log`, or kill the watcher.
- `send parent` as a test: it is the task's report channel.
- `REX_TEAM_EXTRA_AGENTS` for anything but a `send` to a `vr-agent.sh` child this run started. It widens what rex-team types into.

## 7. Cleanup, keeping the evidence

```sh
rec $RT ls                       # the vr- children still open
rec $RT kill --dry-run vr-a      # exactly the pane(s) you expect
rec $RT kill vr-a                # one by one, by name
rec $RT ls                       # no vr- row left
rec rex do rex-team/tests/pane.lua block=<id from spawn>    # closed
```

Compare the undelivered warning count with the one from Doctor: it must not have grown. Keep `$EV` (drives.log and files under work/) until the change is accepted; give its path in the result. `$TMPDIR` can be purged by macOS, so copy what must last next to the change's records.
