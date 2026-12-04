# rex-team

Herdr-style agent teams for [Rex](https://www.superlogical.com/rex/), in Lua.

Rex gives you sessions, panes, `rex run`, `rex send`, `rex capture`, events
and a Lua API, but no saved agent setups and no parent and child agents.
rex-team adds them on top of Rex's own commands and Lua API, the way
[herdr-team](https://github.com/sergio-farfan/herdr-team) does for Herdr:

| You want | rex-team |
|---|---|
| Start an agent from a role (command plus instructions) | `rex-team spawn <template> <name> "<task>"`: 8 Claude Code templates (implementer, implementer-lite, reviewer, reviewer-final, reviewer-fable, researcher, explorer, planner); the task goes in the launch |
| See your agents | they open in a tab `agents <parent>`, laid out as a grid; `rex-team ls`; palette "Agents: Go to Agent…" (shift+cmd+a) |
| Wait until they are done | `rex-team wait`: 0 none working, 3 still working, 4 one needs attention (blocked, in error, or silent at what may be a dialog), from the agents' OSC 7501 status |
| Child reports and follow-ups | `rex-team send parent|<child>|<peer> "<line>"` or `--file <path>`, delivered as `<rex-team from="...">` messages, to agents only |
| Never answer a prompt by accident | a message for a pane that is waiting on a prompt is not typed: it is queued and typed when the prompt is answered |
| Know when a child is stuck or ends | a watcher (`rex do --all`, one per state folder) notes the parent |
| Children end with their parent | the watcher closes them when the parent's pane closes (`--outlive-parent` to keep one) |
| Slow commands without blocking yourself | `rex-team spawn cmd <name> -- <program>`, then `rex-team wait`; the pane stays for its output and exit status |
| Come back after a restart | Rex's own resume rules: Rex starts a Claude Code child again from the resume record (OSC 7577) that Claude Code's Rex hook writes. `spawn` waits for that record and warns when it is missing or not trusted. Pane ids and the registry survive, the watcher starts again, and `rex-team adopt` moves the children when the parent came back in another pane (tested with a real server stop and start on 0.3.0) |

## Layout

| Path | What it is |
|---|---|
| `rex-team/rex-team` | the command: a bash wrapper that passes its arguments, untouched, as JSON to `rex do lua/main.lua` |
| `rex-team/lua/main.lua` | the commands |
| `rex-team/lua/watch.lua` | the watcher |
| `rex-team/lua/rexteam/` | modules: util, registry (who started whom), agents (pane state and the one function that types), message (what may be typed), outbox (messages that wait), templates, spawn, actions (palette) |
| `rex-team/templates/` | role templates (front matter: name, description, command; body: instructions; `{{rex-team}}` stands for the command's path) |
| `rex-team/tests/` | `run-unit.sh` (the modules, under Rex's Lua), `run-e2e.sh` (a scratch Rex session with fake agents), `restart-test.sh` (a real server stop and start, from outside Rex) |
| `rex-team-skill/SKILL.md` | Claude Code skill: how to delegate with rex-team and treat its messages |

## Install

```sh
git clone https://github.com/sergio-farfan/rex-team ~/projects/git/rex-team
ln -s ~/projects/git/rex-team/rex-team ~/bin/rex
mkdir -p ~/.claude/skills/rex-team && cp ~/projects/git/rex-team/rex-team-skill/SKILL.md ~/.claude/skills/rex-team/
```

Palette actions, in `~/.config/rex/init.lua`, then `rex config check && rex config reload`:

```lua
package.path = os.getenv("HOME") .. "/bin/rex/lua/?.lua;" .. package.path
local ok_rt, err_rt = pcall(require, "rexteam.actions")
if not ok_rt then rex.log("warn", "rex-team actions not loaded: " .. tostring(err_rt)) end
```

The templates name files from my own setup (`~/.claude/rules/code-review.md`); edit them to suit yours.

## The rules it keeps

- **It types in one place, and not into a prompt it can see.** `agents.deliver` is the only function that types into a pane. It refuses a pane that is blocked (a permission prompt, a question, a password; Claude Code 2.1.336 also reports its folder-trust dialog as blocked, seen on 4 December 2026), that cannot be read, that runs no agent, or whose program reports no state to Rex at all (a prompt there could not be seen; the operator can allow such a program with `REX_TEAM_SILENT_OK`). Claude Code that has not started its session yet waits. The state is read once more directly before the paste and again after it, and Enter is withheld when that last look finds the pane blocked, closed or unreadable. A message that had to wait is kept in `outbox/` and typed by the watcher, in order, once the pane can take it; one that can never be typed (the pane closed, no agent came back within two minutes, the pane stayed unreadable for ten, or its program reports no state) goes to `undelivered.log`, which `rex-team ls` mentions.
- **A pane is "closed" only when Rex says so.** Every call names the pane's session. A call that fails for any other reason means "unknown": nothing is deleted and nothing is closed on it.
- **Who may message whom.** A pane's parent, its own children, and siblings named as peers with `spawn --peers` (on either side). `read` and `kill` cover own children only. A word that fits two of them (two children, or a child and the parent or a peer) is refused, never guessed.
- **Records are checked for shape.** A registry file that is not what rex-team writes (wrong pane for its file name, names with other characters, a field of the wrong type) is not used, and `ls` says so. What a well-formed record says (its parent, its name) is believed: the state folder is the only store.
- **Adopting needs proof.** `adopt` takes over children only when they were started by an agent in the conversation the adopting pane now runs (the `claude --resume` id in Rex's resume record). For anything else, the operator adds `--force`.
- **Not Herdr's files.** A state or template folder that points into `~/bin/herdr`, `~/.config/herdr*`, `~/.local/state/herdr*` or `~/.codex` is refused before anything there is listed or opened: as written, through a link, in any letter case. A `--file` path, and the paths the watcher and the palette use, are checked as written only.

## Requirements and limits

Rex 0.1.0-preview.25 (API revision 24), macOS, bash, Python 3.9 or later (for argument passing), Claude Code for the templates. Rex runs its own Lua 5.1.

- The guards stop mistakes, not a hostile agent: any program in a Rex pane can type into another with `rex send`. The "is this really your pane" check compares the caller's process ancestors with the pane's foreground process; the list comes from the caller.
- The prompt guard needs the program to report its state (OSC 7501). Claude Code does. A program that does not is not typed into; if you allow it with `REX_TEAM_SILENT_OK`, a prompt there cannot be seen.
- Typing into a terminal is not atomic. A prompt that appears between the last look and the paste (one call, a few milliseconds) cannot be excluded with Rex's API. When one appears after the paste, Enter is withheld and the message is typed again later, so it can arrive twice.
- Known gaps, kept for a later version: changes to a record are not locked between processes (a window under a millisecond); a pane moved to another Rex session keeps its old session in its record; the name and limit checks are repeated under the launch lock for Claude Code children only; the palette actions trust the origin Rex passes them; links inside a state folder that is itself allowed are followed; a queued message keeps its finished text and its target and is not checked again when it is typed (after an adopt, say); a note is marked as sent before it is typed or queued, and a new watcher can take over while the old one is still typing, so a note can be lost or a queued message typed twice; a launcher killed right after its pane opens leaves a pane nobody tracks; two senders typing into one pane in the same instant are not kept apart.
- `adopt --force` and `REX_TEAM_SILENT_OK` are the operator's by convention: rex-team reads them from whoever runs the command and cannot tell who that is. `adopt` takes the conversation from any resume record Rex trusts for the pane.
- `REX_TEAM_STATE` must be set where panes get their environment (the shell profile): a child in a new pane does not inherit a value set in one shell.
- `adopt` without `--force` works for Claude Code parents only (no other program records a conversation with Rex).
- A report that arrives while you are typing in the parent pane joins your draft.
- A Claude Code child that reports nothing for a minute counts as needing attention (it is probably at a dialog); other programs that never report count as stopped after 3 minutes.
- `--json` and a command's own options are read wherever they stand, up to a `--` word; in a task or a message, put `--` before text that must hold such a word. After `spawn cmd <name>` everything belongs to the program.

Settings, all optional environment variables:

| Variable | What it does |
|---|---|
| `REX_TEAM_STATE` | state folder (default `~/.local/state/rex-team`): `agents/` (one JSON record per child), `outbox/`, `undelivered.log`, `watch.owner|beat|pid|log`, `launch.lock` |
| `REX_TEAM_TEMPLATES` | template folder (default: `templates/` next to the command) |
| `REX_TEAM_EXTRA_AGENTS` | more program names that count as agents, comma-separated. It widens what rex-team will type into; the watcher keeps the value it was started with |
| `REX_TEAM_SILENT_OK` | program names that may be typed into although they report no state to Rex, comma-separated. For the operator to set: rex-team cannot see a prompt in such a pane |
| `REX_TEAM_QUEUE` | more program names whose launches go through the one-at-a-time queue (Claude Code always does) |
| `REX_TEAM_PARALLEL=1` | no launch queue (tests only: parallel Claude launches lost their resume records) |
| `REX_TEAM_RESUME_WAIT` | seconds `spawn` waits for a queued child's resume record (default 40) |
| `REX_TEAM_NO_WATCH=1` | never start the watcher (then nothing is queued: a send to a pane at a prompt fails) |
| `REX_TEAM_SWEEP_S` | seconds between the watcher's sweeps of the registry (default 60) |

## Two things Rex's Lua does differently from Lua 5.1

Found while testing (rex 0.1.0-preview.25, 4 December 2026); `tests/unit/runtime_test.lua` pins them down.

- After `pcall` catches an error, a function that is still running and the closures it made earlier no longer share its local variables: each side goes on with its own copy. rex-team keeps such shared state in a table.
- `string.match` gives no value at all when nothing matches (Lua 5.1 gives one `nil`), so `tonumber(s:match(...))` raises an error. Assign the match to a local first.

## Test

Both runners must be started inside a Rex pane and test the copy they live in.

```sh
rex-team/tests/run-unit.sh               # the modules, under "rex do"
rex-team/tests/run-e2e.sh [--repeat N]   # a scratch Rex session, fake agents, its own state folder; about 4 minutes a run
```

`tests/restart-test.sh` stops and starts the Rex server and compares before and after. Run it from Terminal.app, never inside Rex.

## License

MIT, see [LICENSE](LICENSE). Copyright (c) 2026 Sergio Farfan.
