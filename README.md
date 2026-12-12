# rex-team

Herdr-style agent teams for [Rex](https://www.superlogical.com/rex/), in Lua. Version 0.6.0 (6 December 2026); see [CHANGELOG.md](CHANGELOG.md).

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
| Messages without typing | a Claude Code pane whose session has registered the inbox hook takes its messages through that hook: such a pane is never typed into, whatever it is showing. Children get the hook with their launch; `rex-team hooks` prints the entries for your own sessions; `rex-team ls --json` shows `delivery` and `waiter` for each child |
| Never answer a prompt by accident | for every other pane: a message for a pane that is waiting on a prompt is not typed, it is queued and typed when the prompt is answered |
| Know when a child is stuck or ends | a watcher (`rex do --all`, one per state folder) notes the parent |
| Children end with their parent | the watcher closes them when the parent's pane closes (`--outlive-parent` to keep one) |
| Slow commands without blocking yourself | `rex-team spawn cmd <name> -- <program>`, then `rex-team wait`; the pane stays for its output and exit status |
| The operator decides, not an agent | `adopt --force` asks the operator in the Rex app; no option, variable or file answers the question. Typing into an agent program that reports no state is refused, always: there is no way to allow it (what that stops and what not: limits, below) |
| Come back after a restart | Rex's own resume rules: Rex starts a Claude Code child again from the resume record (OSC 7577) that Claude Code's Rex hook writes. `spawn` waits for that record and warns when it is missing or not trusted. Pane ids and the registry survive, the watcher starts again, and `rex-team adopt` moves the children when the parent came back in another pane (tested with a real server stop and start on 4 December 2026) |

## Commands

`~/bin/rex` is not on your PATH: call `~/bin/rex/rex-team`, or add an alias (`alias rex-team=~/bin/rex/rex-team`). The examples write `rex-team`.

```text
  rex-team spawn [--cwd DIR] [--model M] [--effort E] [--profile P] [--peers a,b] [--here]
                 [--outlive-parent] [--dry-run] <template> <name> "<task>"
  rex-team spawn [--cwd DIR] [--here] [--outlive-parent] cmd <name> -- <program> [args...]
  rex-team ls [--all]                      this pane's children (--all: everyone's)
  rex-team wait [--any] [--ignore-blocked] [--timeout S]
                 --any: return as soon as one child that was working during this call stops
  rex-team send <parent|name> "<text>"     one short line
  rex-team send <parent|name> --file PATH  anything longer, or with quotes, backticks or $
  rex-team read <name> [--lines N]
  rex-team kill <name> | kill --all
  rex-team adopt [<old pane>] [--force]    take over the children of a pane that no longer runs an agent
                                           (--force asks the operator in the Rex app)
  rex-team whoami | templates | version
  rex-team hooks [--rearm]                 the Claude Code hook entries for the inbox, as JSON
  --json, before or after the command: machine-readable output
Exit: 0 ok; 1 refused or failed; 2 usage; wait: 3 still working, 4 a child needs attention.
```

Options may stand anywhere before a `--` word. `spawn` refuses a launch without a task; at most 10 live children per parent.

`--profile P` runs a Claude Code child against another Anthropic-compatible endpoint (a self-hosted model, a gateway). It reads `~/.config/agent-profiles/P.env` (or `$REX_TEAM_PROFILES/P.env`): `KEY=value` lines, blank lines and `#` comments. The child starts as `env KEY=value ... claude ...`, so it keeps the inbox hook and its resume record, and `--model` becomes the profile's `ANTHROPIC_MODEL` unless you pass `--model`. A `PROFILE_EFFORT=<level>` line is a setting, not a variable: it sets `--effort` unless you pass `--effort` (for an endpoint that rejects some Claude Code effort levels); other `PROFILE_` keys are refused. The values are visible on the command line, so a variable whose name has a `KEY`, `APIKEY`, `TOKEN`, `SECRET`, `PASSWORD` or `PASSWD` part may only be empty, `none` or `not-needed` (also `PASSPHRASE`, `AUTH`, `BEARER`, `CREDENTIAL(S)` and `HEADERS` parts), and a value with a URL `user:password@` or a `Bearer` or `Basic` authorisation is refused under any name. Values are taken verbatim: no quote handling. Put `ANTHROPIC_API_KEY=` (empty) in a profile so a key in your own environment is not sent to the profile's endpoint. A profile with no `ANTHROPIC_MODEL` needs `--model`. Limit: Rex resumes a Claude child from Claude Code's own record, which does not carry the profile, so after a Rex restart close a profile child (`kill`) instead of letting it resume. Example:

```text
# ~/.config/agent-profiles/my-gpu.env
ANTHROPIC_BASE_URL=http://my-vllm.internal:8000
ANTHROPIC_AUTH_TOKEN=not-needed
ANTHROPIC_API_KEY=
ANTHROPIC_MODEL=my-model
ANTHROPIC_DEFAULT_HAIKU_MODEL=my-model
CLAUDE_CODE_MAX_CONTEXT_TOKENS=262144
```

## Layout

| Path | What it is |
|---|---|
| `rex-team/rex-team` | the command: a bash wrapper that passes its arguments, untouched, as JSON to `rex do lua/main.lua` |
| `rex-team/lua/main.lua` | the commands |
| `rex-team/lua/watch.lua` | the watcher |
| `rex-team/lua/rexteam/` | modules: util, registry (who started whom), agents (pane state and the one function that types), message (what may be typed), post (which way a message goes), inbox (the files the hook takes), outbox (messages that wait), templates, spawn, confirm (the operator's confirmation in the Rex app), actions (palette, and the actions behind the confirmation) |
| `rex-team/hooks/` | `inbox-hook` (a bash launcher) and `inbox_hook.py`: the Claude Code hook that hands a pane's messages to its session |
| `rex-team/review-rules.md` | the code review rules the reviewer templates fall back to |
| `rex-team/templates/` | role templates (front matter: name, description, command; body: instructions; `{{rex-team}}` stands for the command's path) |
| `rex-team/tests/` | `run-unit.sh` (the modules, under Rex's Lua), `run-e2e.sh` (a scratch Rex session with fake agents), `run-hook.sh` (the hook under a stand-in session), `restart-test.sh` (a real server stop and start, from outside Rex) |
| `rex-team-skill/SKILL.md` | Claude Code skill: how to delegate with rex-team and treat its messages |

## Install

The command, the skill and the tests expect the code at `~/bin/rex`: a link to the `rex-team` folder of your clone (the clone itself can live anywhere; `~/projects/git/rex-team` below).

```sh
git clone https://github.com/sergio-farfan/rex-team ~/projects/git/rex-team
mkdir -p ~/bin && ln -s ~/projects/git/rex-team/rex-team ~/bin/rex
mkdir -p ~/.claude/skills/rex-team && cp ~/projects/git/rex-team/rex-team-skill/SKILL.md ~/.claude/skills/rex-team/
```

Palette actions and the confirmation actions, in `~/.config/rex/init.lua`, then `rex config check && rex config reload` (again after every update: the server keeps the actions it loaded, and `adopt --force` needs the ones of this version):

```lua
package.path = os.getenv("HOME") .. "/bin/rex/lua/?.lua;" .. package.path
local ok_rt, err_rt = pcall(require, "rexteam.actions")
if not ok_rt then rex.log("warn", "rex-team actions not loaded: " .. tostring(err_rt)) end
```

The reviewer templates read code review rules: the ones the task names, else the repository's `.claude/rules/code-review.md`, else your own `~/.claude/rules/code-review.md`, else the rules rex-team ships, [`rex-team/review-rules.md`](rex-team/review-rules.md) (severity, origin, rounds, how much review a change gets; the same as herdr-team 2.3). Edit the templates to suit yours.

The inbox hook for your own Claude Code sessions is optional (children get it with their launch). `rex-team hooks` prints two hook entries, for `SessionStart` and `Stop`; merge them into the `hooks` object of `~/.claude/settings.json`, next to the entries you already have. `rex-team hooks --rearm` prints all three entries, the same two plus one for `PostToolUse` (use it instead of the plain output, not on top of it), which costs one short process after every tool call and lets more than one message arrive during a turn. The hook does nothing outside a Rex pane and nothing inside Herdr. Without it, messages for your session are typed, as before. With it, your session is never typed into: a message that comes while it has no waiter (after Esc, until your next turn ends) waits.

## The rules it keeps

- **A Claude Code session takes its messages itself.** With the inbox hook, a session keeps one small waiting process for its pane and registers its Claude Code process (id and start time) in `inbox/<pane>/reg.json`. `send` and the watcher leave a message as a file there, addressed to that process; the waiter hands it to Claude Code (a hook that ends with status 2 and `"asyncRewake": true`), which shows it to the model as a notification: at once when the session is idle, at the next tool call when it is in a turn, after the dialog when one is open. Nothing is typed, so no prompt and no dialog can be answered by it. The file holds the message as fields; the hook checks them again, refuses what is not as rex-team writes it (nothing is repaired) and builds the `<rex-team ...>` tag itself. **A pane whose registration names its foreground Claude Code process is never typed into.** With a waiter (a fresh heartbeat for that process) the message goes through the inbox. Without one (a turn is running, or one was interrupted) it waits in `outbox/`, for up to a day, and then goes to `undelivered.log`. A message the hook refuses goes there at once. No option of a sender changes that, and no environment variable except a state folder that is not the session's (limits, below). A registration that cannot be read counts as one that is there: nothing is typed. `send` then says that the message was not delivered; one that was already waiting is tried again for ten minutes and then goes to `undelivered.log`. The typing gate looks at the registration once more directly before it pastes, so a session that registers while a message is on its way gets it through its inbox. A message that waits is kept for the Claude Code process the routing decision was made for (its id and start time): it reaches that process or none. One that was queued while the registration could not be read goes through an inbox only. When another Claude Code process has registered in the pane by then, it goes to `undelivered.log` (also when that process continues the same conversation, as after `claude --resume` or a restart of Rex: rex-team knows a session by its process); while none is registered it waits and is never typed. The waiter of another process never hands a file over, and a hook takes a pane's registration over only from its own process or from one that has ended; that is decided under a lock, and a process whose start time cannot be read is not taken as ended.
- **It types in one place, and not into a prompt it can see.** `agents.deliver` is the only function that types into a pane. It refuses a pane that is blocked (a permission prompt, a question, a password; Claude Code 2.1.336 also reports its folder-trust dialog as blocked, seen on 4 December 2026), that cannot be read, that runs no agent, or whose program reports no state to Rex at all (a prompt there could not be seen; nothing allows it: no command, question or variable). Claude Code that has not reported a state to Rex yet waits, even when its session has started. The state is read once more directly before the paste and again after it, and Enter is withheld when that last look finds the pane blocked, closed or unreadable. A message that had to wait is kept in `outbox/` and typed by the watcher, in order, once the pane can take it; one that can never be typed (the pane closed, no agent came back within two minutes, the pane stayed unreadable for ten, or its program reports no state) goes to `undelivered.log`, which `rex-team ls` mentions.
- **A pane is "closed" only when Rex says so.** Every call names the pane's session. A call that fails for any other reason means "unknown": nothing is deleted and nothing is closed on it.
- **Who may message whom.** A pane's parent, its own children, and siblings named as peers with `spawn --peers` (on either side). `read` and `kill` cover own children only. A word that fits two of them (two children, or a child and the parent or a peer) is refused, never guessed.
- **Records are checked for shape.** A registry file that is not what rex-team writes (wrong pane for its file name, names with other characters, a field of the wrong type) is not used, and `ls` says so. What a well-formed record says (its parent, its name) is believed: the state folder is the only store.
- **Adopting needs proof.** `adopt` takes over children only when they were started by an agent in the conversation the adopting pane now runs (the `claude --resume` id in Rex's resume record). For anything else, `adopt --force` asks the operator in the Rex app.
- **The operator's yes is a click in the Rex app.** `adopt --force` asks the init.lua action `team_confirm` (through `client.action`), which shows a Rex dialog: fixed wording and the pane ids and counts it reads itself; names chosen at `spawn` appear only in a subtitle, without control characters and cut short. "Cancel" is the first row, so Return on the untouched list cancels; the question asks Rex to wait 120 seconds (an answer given after about 40 seconds was taken in a test with a person, see Limits). The only yes is the action's reply after a person chose the confirming row; no argument, option, environment variable or file answers it, and no file is written that could. The reply has to carry back the random value and the pane ids the command sent. The action only reads, asks and answers; the command does the step itself afterwards, after reading everything again (`adopt` moves exactly the children shown, and refuses when they changed while the question was open). A command whose state folder is not the server's gets no question: the dialog would describe another registry, so it is refused. `REX_TEAM_SILENT_OK` is no longer read (0.6.0); `send` warns when it is set, and nothing replaces it. A watcher that an older version started keeps the rules and the environment it was started with until the first rex-team command of this version replaces it (`watch.version`) and waits up to 10 seconds for its process to end (any command, `spawn` included, also when nothing is queued): run `rex-team ls` once after an update.
- **Not Herdr's files.** A state or template folder that points into `~/bin/herdr`, `~/.config/herdr*`, `~/.local/state/herdr*` or `~/.codex` is refused before anything there is listed or opened: as written, through a link, in any letter case. So is a `send --file` path. The paths the watcher and the palette use are checked as written only.

## Requirements and limits

Rex (built on 0.1.0-preview.25, API revision 24; the last tests of 0.5.0 ran on the update of 4 December 2026, `rex version` 1.0.1, API revision 31; 0.6.0 was written on 5 December 2026 against `rex` 1.0.1 with the server still on 0.1.0-preview.25), macOS, bash, Python 3.9 or later (for argument passing and the inbox hook), Claude Code for the templates. Rex runs its own Lua 5.1.

- The guards stop mistakes, not a hostile agent: any program in a Rex pane can type into another with `rex send`. The "is this really your pane" check compares the caller's process ancestors with the pane's foreground process; the list comes from the caller.
- The inbox was tested with Claude Code 2.1.336 on 4 December 2026 (`asyncRewake` hooks; a hook time limit of 30 days is accepted). Claude Code shows such a message under the heading "Stop hook feedback" or "Stop hook blocking error": that is how a hook delivers, not an error, and the templates say so. A message of up to 4,000 bytes fits; several are handed over together, oldest first, up to about 9,000 characters.
- The hook starts a waiter only in an interactive session. A one-shot run (`claude -p`) waits for such a hook to end: with a waiter it did not finish (277 seconds in the probe, until the waiters were stopped by hand; 9 seconds with the check). The hook requires `CLAUDE_CODE_ENTRYPOINT=cli` and `CLAUDE_CODE_SESSION_ATTENDED=1`, which Claude Code 2.1.336 sets for the hooks of an interactive session (`sdk-cli` and `0` for `-p`); neither is on the documentation's list of environment variables (checked 4 December 2026). A Claude Code that does not set them gets no waiter and no registration, `inbox.log` says so, and its messages are typed as before.
- One waiter per session: a python3 process that sleeps and writes a heartbeat every 5 seconds. It leaves when its Claude Code process ends. With the two standard entries, one hand-over can arrive during a turn; further messages wait for the turn's end (`hooks --rearm` adds the entry that lifts this). After Esc no hook runs, so a session interrupted in a turn has no waiter until its next turn ends: a message for it waits until then, it is not typed. `rex-team ls --json` shows `"waiter": false` for such a child.
- A message counts as delivered when the hook has written it out to Claude Code. The file is first claimed, then written, then marked as handed; a waiter that dies in between leaves a claim that the next one puts back, so a message can arrive twice but is not lost. The end of the session's turn confirms it. If the session ends, or its conversation is cleared, before a turn has ended, the message is written to `undelivered.log` as possibly not shown. What is left for a Claude Code process that has ended is written there too, file by file, by `rex-team ls`. A pane's registration and lock are never removed: two small files stay for every pane that had the hook.
- A child's hook entries are a settings file of their own (`claude --settings <state>/claude/hooks-<checksum>-<checksum>-<length>.json`, always an absolute path), not inline JSON. A terminal has to accept a resume report of up to 2,048 bytes and ignores one that is longer than its parser holds ([Program Resume](https://www.superlogical.com/rex/docs/build/program-resume.md), "Limits", checked 4 December 2026); with the entries inline and a template's system prompt the report was longer than that, and two real children had no resume record. The file is kept apart from the messages and is named after its content (two different checksums and the length), so another installed copy (whose hook has another path) writes a file of its own and no copy overwrites another's; every launch compares the file with what it should hold, and writes it again, with a warning, when it differs. Rex's resume record keeps the flag, so a child that Rex starts again after a restart has the hook again. The file has to stay where it is: Claude Code does not start when it is missing (`Error: Settings file not found`, seen on 2.1.336 on 4 December 2026), so such a child would not come back. rex-team never removes these files; when you clear a state folder by hand, leave `claude/` while children are open. A template that has its own `--settings` is started without the hook, with a warning.
- A resume record needs Rex's own SessionStart hook (`rex __internal session-start`, in `~/.claude/settings.json`) to finish within its time limit, 5 seconds here. On a busy machine it was cancelled after 6 to 8 seconds in several launches on 4 December 2026, and those children had no resume record. rex-team cannot see why a record is missing: `spawn` warns when none has come after 40 seconds, and `ls --json` shows `resumable` and looks again later.
- The inbox is a folder of the user's own (mode 0700). Any program of that user can put a file there, as any can type into a pane: the hook checks owner, shape, size, names, the process the file is for (id and start time) and forged tags, and shows nothing else. The hook opens no link: it leaves when `inbox/` or the pane's folder is one, and takes plain files only. The `rex-team` command refuses a state folder in which `agents`, `outbox`, `inbox` or `claude` is a link; the watcher and the palette actions do not look again (known gaps). The forged-tag check is a list of what is refused, so it stops imitation by mistake and the simple tricks, not every look-alike. It reads fullwidth and small-form signs and a list of other look-alike brackets as the ASCII signs, and allows for a no-break, zero-width or other non-ASCII character anywhere inside a tag, also in place of its hyphen. Not covered: letters that look like Latin ones (other scripts, mathematical and other font variants) and look-alike signs that are not in the list. A non-ASCII character right after `<hc` is read as the end of the tag name, so `<hc` followed by such text is refused too. A Claude Code started from inside another Claude Code session does not register. Neither does one that carries another pane's `REX_BLOCK` while that pane's registered process lives (a session inside tmux, say); if such a session registers first, the pane's own session gets no inbox, is typed into as before, and `inbox.log` says why.
- The prompt guard needs the program to report its state (OSC 7501). Claude Code does. A program that does not is never typed into, because a prompt there cannot be seen.
- Typing into a terminal is not atomic. A prompt that appears between the last look and the paste (one call, a few milliseconds) cannot be excluded with Rex's API. When one appears after the paste, Enter is withheld and the message is typed again later, so it can arrive twice.
- Known gaps, kept for a later version: changes to a record are not locked between processes (a window under a millisecond); a pane moved to another Rex session keeps its old session in its record; the name and limit checks are repeated under the launch lock for Claude Code children only; the palette actions read the origin Rex passes them, which any caller can set (`rex do --origin`), but start and close always show their pickers, so they still need a person in the Rex app; links to single files and to one pane's inbox folder inside a state folder that is itself allowed are followed by the Lua side, also by the watcher and the palette actions (the hook and the sweep that `ls` runs open none); a hand-over that Claude Code does not read within ten seconds goes back into the inbox although its sender was told `inbox`, and is handed over after the session's next turn, or written to `undelivered.log` by `ls` once the session has ended; a queued message keeps its finished text and its target and is not checked again when it is typed (after an adopt, say); a note is marked as sent before it is typed or queued, and a new watcher can take over while the old one is still typing, so a note can be lost or a queued message typed twice; a launcher killed right after its pane opens leaves a pane nobody tracks; two senders for one pane whose `send` commands overlap (a `send` takes two to three seconds) are not kept apart: their messages can arrive in either order (one sender's own messages keep theirs), and typed ones can mix; a session that registers after the typing gate has looked at the registration (two calls before the paste, then about a third of a second until Enter) still gets that one message typed, Enter included; a waiter that is killed outright in the instant between marking a message as handed over and ending has not shown it, and the session's next turn end takes it as shown (the signals a process can catch are held back for that step); a message handed over just before `/clear` reaches the new conversation of the same Claude Code process, as a typed one would; when the watcher cannot write a queued message's binding to the process it saw, the message stays unbound, and if another Claude Code process takes the pane before the next try, that one can get it.
- What the refusal to type guarantees. No pane is typed into while it reports no state to Rex, Claude Code included: a program other than Claude Code is refused, and Claude Code waits until it reports a state (operator's decision of 6 December 2026; before, a Claude Code process with a matching resume record was typed into before it had reported a state). A Claude Code session that registers its inbox gets its messages through the hook and is never typed into.
- What the confirmation is and is not. It stops mistakes and over-eager agents: an agent can type `adopt --force`, but not the answer. It does not stop a hostile program. The question goes to every Rex app connected to the server, and a program that connects to the server as an app could answer it (`client.reply`). Any program of the user can still change the state folder. The answer is remembered nowhere (adopt). `rex` limits each connection and nonstreaming request to 10 seconds by default (`--timeout`); whether that covers the wait for an answer is not verified, so the wrapper gives `adopt` 180 seconds. `team_confirm` decides what counts as an agent program with the server's environment: `adopt` takes the conversation from any resume record Rex trusts for the pane. How long the question waits: Rex's API description of `client.action` says an action from the configuration file "may run for 30 seconds, including time spent waiting on other servers. If it runs longer, the call fails with `timeout`"; Rex's Custom UI page says "the time the person takes doesn't count toward the action's time limit". A probe on 6 December 2026 (server 0.1.0-preview.25, a picker in an action started through `client.action` without a session) answered after 50 seconds, so the person's time did not count there; Return on the untouched list answered no choice ("cancelled"), which counts as no. If the command has given up and the person chooses yes afterwards: for `adopt` nothing happens (the command that would do the step is gone). Every check is a read followed by a write, so what is read can change in the moment between the last read and the write, and in the 0.3 seconds between the text and Enter (then Enter is withheld when a read shows it). A watcher that an older version started (one with a fresh heartbeat, or whose `watch.pid` names a live `watch.lua` process) is replaced by the first command of this version, which waits up to 10 seconds for its process to end and says so (when its process is not known, its leaving line in `watch.log` counts, and the command says the process could not be checked), but what that watcher had already begun it finishes by its old rules, and the palette's start action replaces it without waiting. The guard of the test-only scripts (`tests/unit/run.lua`, `tests/adopt-apply.lua`) stops a wrong path, another spelling and a link, not a program that plants its marker or links inside the scratch folder: such a program can change the registry files directly.
- `REX_TEAM_STATE` must be an absolute path (a relative one is refused: it would be another folder in every working directory) and must be set where panes get their environment (the shell profile): a child in a new pane does not inherit a value set in one shell. A sender and a receiving session with different state folders do not see each other's files: the sender finds no registration and types, as without the hook. The Rex server has its own environment. With `REX_TEAM_STATE` set only in the shell profile the server still uses the default folder, the two differ, and every confirmation (`adopt --force`) is refused with the reason `state`. Someone who wants another state folder and the confirmations has to start the Rex server with the same value, written the same way (the two paths are compared as written).
- `adopt` without `--force` works for Claude Code parents only (no other program records a conversation with Rex). With or without it, `adopt` refuses an old pane whose foreground program Rex cannot name, that has an agent among that program's parents, or whose list of parents Rex leaves out (more than 16, or one has exited).
- When a program reports more than one status record for a pane, the root record decides whether the pane is blocked. Claude Code 2.1.336 reports its root record and its one sub-record with the same state; a blocked sub-record under a working root would not hold a message back.
- A report that arrives while you are typing in the parent pane joins your draft.
- A Claude Code child that reports nothing for a minute counts as needing attention (it is probably at a dialog); other programs that never report count as stopped after 3 minutes.
- `--json` and a command's own options are read wherever they stand, up to a `--` word; in a task or a message, put `--` before text that must hold such a word. After `spawn cmd <name>` everything belongs to the program.

Settings, all optional environment variables:

| Variable | What it does |
|---|---|
| `REX_TEAM_STATE` | state folder (default `~/.local/state/rex-team`): `agents/` (one JSON record per child), `outbox/`, `inbox/` (one folder per Claude Code pane with the hook: registration, locks, messages; and its heartbeat files), `claude/` (the hook settings file children are started with), `undelivered.log`, `inbox.log`, `watch.owner|version|beat|pid|log`, `launch.lock`. The Rex server must have the same value, or `adopt --force` is refused (see Limits). |
| `REX_TEAM_TEMPLATES` | template folder (default: `templates/` next to the command) |
| `REX_TEAM_EXTRA_AGENTS` | more program names that count as agents, comma-separated. It widens what rex-team will type into; the watcher keeps the value it was started with |
| `REX_TEAM_QUEUE` | more program names whose launches go through the one-at-a-time queue (Claude Code always does) |
| `REX_TEAM_PARALLEL=1` | no launch queue (tests only: parallel Claude launches lost their resume records) |
| `REX_TEAM_RESUME_WAIT` | seconds `spawn` waits for a queued child's resume record (default 40) |
| `REX_TEAM_NO_INBOX=1` | no inbox for what is started with it: `spawn` starts children without the hook, and a Claude Code session that has it in its own environment never registers (its hook leaves at once), so both are typed into as in 0.4.0. It is not read when a message is sent: a pane that has registered is never typed into |
| `REX_TEAM_HOOK_DEBUG=1` | the hook writes why it left to `inbox.log` (set it where Claude Code gets its environment) |
| `REX_TEAM_TEST_PS_UNKNOWN` | for `tests/run-hook.sh` only: process ids, comma-separated, whose start time the hook is to treat as "cannot be learned". That answer only ever makes the hook leave things as they are (no registration is taken over, no file is written down) |
| `REX_TEAM_NO_WATCH=1` | never start the watcher (then nothing is queued: a send to a pane at a prompt fails) |
| `REX_TEAM_SWEEP_S` | seconds between the watcher's sweeps of the registry (default 60) |

## Two things Rex's Lua did differently from Lua 5.1

Found while testing on rex 0.1.0-preview.25 (4 December 2026). The Rex update of the same day (`rex version`: 1.0.1, API revision 31) behaves as Lua 5.1 in both, and `tests/unit/runtime_test.lua` now pins that; on the older Rex those two tests fail. The code is written so that it is right on both:

- There, after `pcall` had caught an error, a function that was still running and the closures it had made earlier no longer shared its local variables: each side went on with its own copy. rex-team keeps such shared state in a table.
- There, `string.match` gave no value at all when nothing matched (Lua 5.1 gives one `nil`), so `tonumber(s:match(...))` raised an error. rex-team assigns the match to a local first.

## Test

The first two runners must be started inside a Rex pane; all three test the copy they live in.

```sh
rex-team/tests/run-unit.sh               # the modules, under "rex do"
rex-team/tests/run-e2e.sh [--repeat N]   # a scratch Rex session, fake agents, its own state folder; about 10 minutes a run
rex-team/tests/run-hook.sh               # the inbox hook under a stand-in session; from a plain terminal, not from a Claude Code session
```

`tests/restart-test.sh` stops and starts the Rex server and compares before and after. Run it from Terminal.app, never inside Rex.

## License

MIT, see [LICENSE](LICENSE). Copyright (c) 2026 Sergio Farfan.
