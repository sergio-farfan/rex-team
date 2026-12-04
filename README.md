# rex-team

Herdr-style agent teams for [Rex](https://www.superlogical.com/rex/), in Lua.

Rex gives you sessions, panes, `rex run`, `rex send`, `rex capture`, events
and a Lua API, but no saved agent setups and no parent and child agents.
rex-team adds them on top of Rex's own commands and Lua API, the way
[herdr-team](https://github.com/sergio-farfan/herdr-team) does for Herdr:

| You want | rex-team |
|---|---|
| Start an agent from a role (command plus instructions) | `rex-team spawn <template> <name> "<task>"`: 8 Claude Code templates (implementer, implementer-lite, reviewer, reviewer-final, reviewer-fable, researcher, explorer, planner); the task goes in the launch |
| See your agents | they open in a tab `agents <parent>`; `rex-team ls`; palette "Agents: Go to Agent…" (shift+cmd+a) |
| Wait until they are done | `rex-team wait`: 0 none working, 3 still working, 4 one is blocked or in error (from the agents' OSC 7501 status) |
| Child reports and follow-ups | `rex-team send parent|<child>|<sibling> "<text>"`, delivered as `<rex-team from="...">` messages, agents only, with guards (caller checked against its pane's processes, no leading `!` or `/`, no forged tags, control characters stripped) |
| Know when a child is stuck or ends | a watcher (`rex do --all`, started by the first spawn) notes the parent |
| Children end with their parent | the watcher closes them when the parent's pane closes (`--outlive-parent` to keep one) |
| Slow commands without blocking yourself | `rex-team spawn cmd <name> -- <program>`, then `rex-team wait` |
| Come back after a restart | Rex's own resume rules: a spawned Claude Code child gets a trusted OSC 7577 record with its model, effort and system prompt; tested with a real server stop and start (pane ids and the registry survive, the watcher restarts, `rex-team adopt` if the parent came back in another pane) |

## Layout

| Path | What it is |
|---|---|
| `rex-team/rex-team` | the command: a bash wrapper that passes its arguments, as JSON, to `rex do lua/main.lua` |
| `rex-team/lua/main.lua` | CLI commands |
| `rex-team/lua/watch.lua` | the watcher script |
| `rex-team/lua/rexteam/` | modules: util, registry, agents, templates, spawn, actions (palette) |
| `rex-team/templates/` | role templates (front matter: name, description, command; body: instructions) |
| `rex-team/tests/` | end-to-end test with a fake agent (`e2e.sh`) |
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

## Requirements and limits

Rex 0.1.0-preview.25 (API revision 24), macOS, bash, Python 3.9 or later (for argument passing), Claude Code for the templates. Rex runs Lua 5.1.

- The guards stop mistakes, not a hostile agent: any program in a Rex pane can type into another with `rex send`.
- A report that arrives while you are typing in the parent pane joins your draft.
- A child that never reports a status (stuck on a dialog) counts as stopped after 3 minutes.

## Test

`tests/e2e.sh` must run as the program of a scratch Rex session's pane (it needs to be a real parent pane); it uses a fake agent and its own state folder.

## License

MIT, see [LICENSE](LICENSE). Copyright (c) 2026 Sergio Farfan.
