-- ==============================================================================
--  Title        : rex-team unit tests: agents (what a pane runs, and the typing gate)
--  File         : agents_test.lua
--  Description  : Lua 5.1, run by run.lua under "rex do" (tests/run-unit.sh).
--  Author       : Sergio Farfan
--  Version      : 2.0.0
--  Created      : 2026-12-04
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
    -- the typing gate on this pane's own program: never reached past the
    -- checks here (the body is not typed: the pane is not an agent in this run, or reports a state)
  else
    print("SKIP agents_test: not in a Rex pane, the checks on this pane were not run")
  end
end
