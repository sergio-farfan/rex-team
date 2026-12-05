-- ==============================================================================
--  Title        : rex-team unit tests: agents (what a pane runs, and the typing gate)
--  File         : rex-team/tests/unit/agents_test.lua
--  Description  : Lua 5.1, run by run.lua under "rex do" (tests/run-unit.sh).
--  Author       : Sergio Farfan <sergio.farfan@gmail.com>
--  Version      : 2.0.0
--  Created      : 2026-12-04
--  Updated      : 2026-12-05
--  License      : MIT (see LICENSE)
--  Repository   : https://github.com/sergio-farfan/rex-team
--  Runtime      : Lua 5.1 under "rex do" (Rex CLI)
-- ==============================================================================

local agents = require("rexteam.agents")

local GHOST = "block:00000000-0000-4000-8000-00000000dead"

return function(t)
  -- program: script (also without its extension), then argv0, then name
  t.eq(agents.program({ foreground = { argv0 = "claude", name = "2.1.336" } }), "claude", "argv0 before name (Claude Code's name is its version)")
  t.eq(agents.program({ foreground = { argv0 = "/opt/homebrew/bin/claude" } }), "claude", "last part of a path")
  t.eq(agents.program({ foreground = { argv0 = "-bash" } }), "bash", "leading dash of a login shell removed")
  t.eq(agents.program({ foreground = { argv0 = "-/bin/zsh" } }), "zsh", "leading dash removed before the path is cut")
  t.eq(agents.program({ foreground = { name = "codex" } }), "codex", "falls back to name")
  t.eq(agents.program({ foreground = { argv0 = "node", script = "/usr/lib/node_modules/codex/bin/codex.js" } }), "codex.js", "a script comes first")
  t.eq(agents.program({ foreground = {} }), nil, "foreground without a name")
  t.eq(agents.program({ foreground = { argv0 = "/usr/bin/" } }), nil, "path ending in a slash")
  t.eq(agents.program({}), nil, "no foreground")
  t.eq(agents.program(nil), nil, "nil process")
  t.eq(agents.program({ foreground = false }), nil, "false foreground")
  t.ok(agents.PROGRAMS.claude and agents.PROGRAMS.codex, "claude and codex count as agents")
  t.eq(agents.PROGRAMS.bash, nil, "a plain shell is not an agent")

  -- agent_above: an agent that has handed the terminal to a program it runs
  t.eq(agents.agent_above({ foreground = { argv0 = "sleep" }, ancestors = { { argv0 = "make" }, { argv0 = "claude", name = "2.1.336" }, { argv0 = "-zsh" } } }), "claude", "an agent among the foreground program's parents is found")
  t.eq(agents.agent_above({ foreground = { argv0 = "vim" }, ancestors = { { argv0 = "-zsh" }, { name = "login" } } }), nil, "a shell and login above are no agent")
  t.eq(agents.agent_above({ foreground = { argv0 = "zsh" } }), nil, "no list of parents: none")
  t.eq(agents.agent_above(nil), nil, "nil process: none")

  -- parents_unknown: adopt refuses a pane whose list of parents Rex left out
  t.eq(agents.parents_unknown({ foreground = { pid = 7, argv0 = "sleep" }, child = { pid = 5 } }), true, "no list of parents and another program in front: an agent above cannot be ruled out")
  t.eq(agents.parents_unknown({ foreground = { pid = 7, argv0 = "sleep" } }), true, "no list and no record of the pane's own program: the same")
  t.eq(agents.parents_unknown({ foreground = { pid = 5, argv0 = "zsh" }, child = { pid = 5 } }), false, "no list because the foreground program is the pane's own: nothing above it")
  t.eq(agents.parents_unknown({ foreground = { pid = 7, argv0 = "vim" }, child = { pid = 5 }, ancestors = { { argv0 = "-zsh" } } }), false, "a list of parents: agent_above decides")
  t.eq(agents.parents_unknown({ foreground = { argv0 = "zsh" }, child = {} }), true, "no process ids at all: not ruled out")
  t.eq(agents.parents_unknown(nil), true, "nil process: not ruled out")

  -- sessions: learn and session
  t.eq(agents.session(GHOST), nil, "an unknown pane has no session")
  local st, _, err = agents.status(GHOST)
  t.eq(st, "unknown", "a pane whose session is not known is unknown, never gone (" .. tostring(err):sub(1, 60) .. ")")
  t.eq(agents.is_gone(GHOST), false, "and is not confirmed closed")
  local okd, whyd, coded = agents.deliver(GHOST, "x")
  t.eq(okd, nil, "nothing is typed into a pane that cannot be read")
  t.eq(coded, "unknown", "deliver says unknown: " .. tostring(whyd):sub(1, 60))

  agents.learn(GHOST, rex.session_id)
  t.eq(agents.session(GHOST), rex.session_id, "learn records the session")
  st = agents.status(GHOST)
  t.eq(st, "gone", "Rex says not found in the known session: gone")
  t.eq(agents.is_gone(GHOST), true, "and no session shows it: confirmed closed")
  okd, whyd, coded = agents.deliver(GHOST, "x")
  t.eq(coded, "gone", "deliver to a closed pane says gone")
  local okc, cerr = agents.close(GHOST)
  t.eq(okc, nil, "close of a pane that does not exist fails")
  t.ok(tostring(cerr):find("not_found", 1, true) ~= nil, "with Rex's not_found: " .. tostring(cerr):sub(1, 80))

  agents.learn("block:00000000-0000-4000-8000-00000000beef", "session:00000000-0000-4000-8000-00000000f00d")
  st = agents.status("block:00000000-0000-4000-8000-00000000beef")
  t.eq(st, "gone", "a pane of a session that no longer exists is gone")

  -- C52a, A56: opts.guard is called before the last look at the state, so
  -- that nothing stands between that look and the paste; when it gives a
  -- reason nothing is typed, with its code, or busy when it gives none
  do
    local real = { status = agents.status, is_agent = agents.is_agent, call = rex.block.call }
    local G = { writes = 0, guarded = 0, said = nil, seq = {} }
    agents.status = function() G.seq[#G.seq + 1] = "s" return "idle" end
    agents.is_agent = function() return true, "codex", nil, { foreground = { pid = 1 } } end
    rex.block.call = function(_, method)
      if method == "modes" then
        return { modes = { { name = "bracketed_paste", set = true } } }
      elseif method == "write" then
        G.writes = G.writes + 1
        G.seq[#G.seq + 1] = "w"
        return true
      end
      return nil, "not stubbed: " .. tostring(method)
    end
    local okg, gerr = pcall(function()
      G.r = { agents.deliver(GHOST, "x", { guard = function() G.guarded = G.guarded + 1 G.seq[#G.seq + 1] = "g" return G.said end }) }
      G.first = { writes = G.writes, guarded = G.guarded }
      G.order = table.concat(G.seq)
      G.r3 = { agents.deliver(GHOST, "x", { guard = function() return "cannot be read", "write" end }) }
      G.writes, G.guarded = 0, 0
      G.said = "registered meanwhile"
      G.writes, G.guarded = 0, 0
      G.r2 = { agents.deliver(GHOST, "x", { guard = function() G.guarded = G.guarded + 1 return G.said end }) }
    end)
    agents.status, agents.is_agent, rex.block.call = real.status, real.is_agent, real.call
    t.ok(okg, "the guard checks ran: " .. tostring(gerr))
    t.eq(G.r, { true }, "a guard that gives no reason: typed")
    t.eq(G.first, { writes = 2, guarded = 1 }, "the guard was asked once, then the text and Enter were written")
    t.eq(G.order, "sgswsw", "the order: first look, guard, last look, the text, a look, Enter")
    t.eq(G.r3, { nil, "cannot be read", "write" }, "a guard that gives a reason and a code: that code")
    t.eq(G.r2, { nil, "registered meanwhile", "busy" }, "a guard that gives a reason: not delivered, code busy")
    t.eq({ G.writes, G.guarded }, { 0, 1 }, "and nothing was written at all")
  end

  -- this pane (the one the unit run was started from)
  if rex.block_id then
    agents.learn(rex.block_id, rex.session_id)
    st = agents.status(rex.block_id)
    t.ok(st ~= "gone" and st ~= "unknown", "this pane's status can be read: " .. tostring(st))
    t.eq(agents.is_gone(rex.block_id), false, "this pane is not gone")
    local proc = agents.process(rex.block_id)
    t.ok(type(proc) == "table" and type(proc.foreground) == "table", "this pane has a foreground process")
    local okv = agents.verify_caller(rex.block_id, tostring(proc and proc.foreground and proc.foreground.pid))
    t.eq(okv, true, "verify_caller accepts the pane's foreground pid")
    local bad, why = agents.verify_caller(rex.block_id, "1,2,3")
    t.eq(bad, false, "verify_caller refuses other pids")
    t.ok(tostring(why):find("not running in pane", 1, true) ~= nil, "and says so")
    local nops, whyps = agents.verify_caller(rex.block_id, "1,2,3", false)
    t.eq(nops, false, "verify_caller refuses when the process list could not be read")
    t.ok(tostring(whyps):find("process list", 1, true) ~= nil, "and names that, not the pane")
  else
    print("SKIP agents_test: not in a Rex pane, the checks on this pane were not run")
  end
end
