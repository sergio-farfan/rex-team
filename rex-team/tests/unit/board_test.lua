-- ==============================================================================
--  Title        : rex-team unit tests: a child on the team's shared board
--  File         : rex-team/tests/unit/board_test.lua
--  Description  : Lua 5.1, run by run.lua under "rex do" (tests/run-unit.sh).
--                 The home folder is a scratch one that holds the switch file
--                 and a stand-in for the board's program.
--  Author       : Sergio Farfan <sergio.farfan@gmail.com>
--  Version      : 0.10.0
--  Created      : 2026-12-28
--  Updated      : 2026-12-28
--  License      : MIT (see LICENSE)
--  Repository   : https://github.com/sergio-farfan/rex-team
--  Runtime      : Lua 5.1 under "rex do" (Rex CLI)
-- ==============================================================================
local spawn = require("rexteam.spawn")
local util = require("rexteam.util")

return function(t)
  local home = util.state_dir() .. "/board-home"
  local switch = home .. "/.config/rex-team/board"
  local program = home .. "/.local/share/agent-wall/agent-wall"
  local asked = home .. "/asked"
  rex.exec({ "mkdir", "-p", home .. "/.config/rex-team", home .. "/.local/share/agent-wall" })
  local real = { home = util.home, warn = util.warn, stderr = io.stderr, exec = rex.exec }
  local W = {}
  util.home = function()
    return home
  end
  util.warn = function(msg)
    W[#W + 1] = msg
  end
  io.stderr = { write = function(_, msg) W[#W + 1] = msg end }
  local function set(path, text)
    if text then
      util.write_file(path, text)
    else
      rex.exec({ "rm", "-f", path })
    end
  end

  -- who goes on the board: switch file, template, --board or --no-board (nil: neither)
  for _, c in ipairs({
    { nil, "implementer", nil, false, "no switch file" },
    { "on\n", "implementer", nil, true, "switched on" },
    { " on   until June\n", "implementer", nil, true, "only the first word counts" },
    { "off\n", "implementer", nil, false, "switched off" },
    { "only for tests\n", "implementer", nil, false, "a word that starts with on" },
    { "on\n", "implementer", false, false, "--no-board beats the switch" },
    { nil, "implementer", true, true, "--board needs no switch" },
    { "on\n", "Reviewer-final", nil, false, "a reviewer stays off" },
    { "on\n", "reviewer", true, true, "a reviewer with --board" },
    { "on\n", "cmd", true, false, "a command cannot read a board" },
  }) do
    set(switch, c[1])
    t.eq(spawn.board_wanted({ kind = c[2], board = c[3] }), c[4], "board: " .. c[5])
  end

  local function started(p)
    W = {}
    set(asked, nil)
    local r = spawn.spawn({ parent = "block:00000000-0000-4000-8000-0000000000aa", session_id = "s", kind = "good", short_name = "kid", words = { "THE TASK" }, cwd = home, dry_run = true, board = p })
    return r.command[#r.command], (util.read_file(asked) or "")
  end
  -- the real call, with its time limit noted
  local limit
  rex.exec = setmetatable({ start = real.exec.start }, {
    __call = function(_, argv, opts)
      if argv[1] == program then
        limit = opts and opts.timeout
      end
      return real.exec(argv, opts)
    end,
  })
  local function board_says(script)
    set(program, "#!/bin/sh\necho \"$*\" >>'" .. asked .. "'\n" .. script)
    rex.exec({ "chmod", "700", program })
  end

  set(switch, "on\n")
  board_says("echo 'There is a board. Read it first.'\n")
  local text, calls = started(nil)
  t.ok(text:find("\nTHE TASK\nThere is a board. Read it first.\n\nYour rex-team name is ", 1, true) ~= nil, "the board's sentences stand between the task and how to report")
  t.eq(calls, "invite --dry-run\n", "a dry run asks once, and only for the text")
  t.eq(W, {}, "nothing to warn about")
  t.eq(limit, 30, "a board that does not answer holds a launch up for 30 seconds at most")

  text, calls = started(false)
  t.eq({ text:find("There is a board", 1, true) == nil, calls }, { true, "" }, "--no-board: the board's program is not called")

  -- no board to be had never stops a launch
  board_says("echo 'agent-wall: this pane has no board' >&2\nexit 1\n")
  text = started(nil)
  t.ok(text:find("THE TASK", 1, true) ~= nil and text:find("agent-wall", 1, true) == nil, "a refusal: the task goes without the board")
  t.eq(W, { "agent-wall: this pane has no board\n", "this child starts without the board" }, "and the reason is shown")
  set(program, nil)
  text = started(nil)
  t.ok(text:find("THE TASK", 1, true) ~= nil, "no program at all: the task goes without the board")
  t.eq(W[#W], "this child starts without the board", "and that is shown")

  util.home, util.warn, io.stderr = real.home, real.warn, real.stderr
  rex.exec = real.exec
  rex.exec({ "rm", "-rf", home })
end
