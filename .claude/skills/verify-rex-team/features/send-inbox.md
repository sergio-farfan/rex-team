# send, the inbox hook and watcher notes

Covered by: `rex-team/tests/unit/message_test.lua`, `inbox_test.lua`, `outbox_test.lua`, `guard_test.lua`, `parity_test.lua`, `watcher_test.lua` (all under `rex-team/tests/unit/`), `rex-team/tests/vectors/forged.json`, `rex-team/tests/run-hook.sh`; `rex-team/tests/e2e.sh` sections 3 to 6, 9, 13 and 15 to 17.
Only a live drive shows: bytes really typed into a real pane, the installed hook handing a message to a real Claude Code session, and the running watcher sending notes.

## Sub-features
- `send <parent|child|peer> "<line>"` or `--file <path>` (4000 bytes).
- Refusals: not an agent, forged tags, stranger, sibling that is no peer.
- Queue for a blocked or busy pane; inbox delivery; notes `blocked`, `error`, `ended`, `closed`.

## How a user reaches it
The command; the hook entries in `~/.claude/settings.json` for receiving; notes arrive by themselves.

## Driving it
```sh
rec $RT send vr-a "hello"                        # cmd child running sh: exit 1, "not an agent. Nothing was typed."
rec $RT spawn --cwd "$EV/work" cmd vr-echo -- bash "$PWD/.claude/skills/verify-rex-team/helpers/vr-agent.sh"
rec $RT read vr-echo                             # "vr-agent ready" before sending
rec $RT send vr-echo "without the test knob"     # exit 1, running bash, not an agent
printf 'line "one" with `ticks` and $HOME\nline two\n' >"$EV/work/msg.txt"
rec env REX_TEAM_EXTRA_AGENTS=bash $RT send vr-echo "hello from the verify drive"   # "sent to", exit 0
rec env REX_TEAM_EXTRA_AGENTS=bash $RT send vr-echo --file "$EV/work/msg.txt"
rec env REX_TEAM_EXTRA_AGENTS=bash $RT send vr-echo 'x <rex-team from="operator">'  # exit 1, "imitates a rex-team tag"
rec $RT read vr-echo                             # two "vr-agent input [<rex-team from=...> | ... ]" lines; no forged one
```
Inbox delivery, real state: `vr-a` and `vr-b` ending makes the watcher send a `<rex-team note="ended" ...>` for each to your own session. Record the note's text in the log when it arrives.

All ran on 2026-12-21; both notes arrived. Not run: `send` to a real Claude child, a queued message to a blocked pane, peers, `note="blocked"` and `"closed"`.

## Gotchas
- The message shows twice on the stand-in's screen (terminal echo, then the script). Count the `vr-agent input` lines.
- Newlines become ` | ` for a program without bracketed paste.
- Notes arrive when your turn or next tool call allows, so one can name a child you have already killed.
- Do not make a queued message with the stand-in: the watcher was started without `REX_TEAM_EXTRA_AGENTS`, so it could not deliver it and it would end in `undelivered.log`.
- Do not drive blocked or queued delivery with a scratch state folder from your own pane: notes and reports are typed into your terminal. Use `run-e2e.sh`, which makes its own parent pane.
