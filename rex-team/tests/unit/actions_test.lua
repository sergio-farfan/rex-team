-- ==============================================================================
--  Title        : rex-team unit tests: actions (team_confirm, the palette)
--  File         : rex-team/tests/unit/actions_test.lua
--  Description  : Lua 5.1, run by run.lua under "rex do" (tests/run-unit.sh).
--  Author       : Sergio Farfan <sergio.farfan@gmail.com>
--  Version      : 0.6.0
--  Created      : 2026-12-05
--  Updated      : 2026-12-06
--  License      : MIT (see LICENSE)
--  Repository   : https://github.com/sergio-farfan/rex-team
--  Runtime      : Lua 5.1 under "rex do" (Rex CLI)
-- ==============================================================================

-- rexteam.actions is loaded with Rex's own table, whose action, bind, log
-- and ui fields are swapped for stubs while the test runs (and put back),
-- the way agents_test swaps rex.block.call. The run functions come from the
-- module's M.run. What Rex would say about panes comes from stubs of
-- agents.status, agents.is_agent and agents.is_gone.
local util = require("rexteam.util")
local registry = require("rexteam.registry")
local agents = require("rexteam.agents")

local OLD = "block:aaaaaaaa-1111-4000-8000-0000000000a0"
local NEW = "block:bbbbbbbb-1111-4000-8000-0000000000b0"
local K1 = "block:cccccccc-1111-4000-8000-0000000000c1"
local K2 = "block:cccccccc-1111-4000-8000-0000000000c2"
local K3 = "block:cccccccc-1111-4000-8000-0000000000c3"
local K4 = "block:cccccccc-1111-4000-8000-0000000000c4"
local TWIN = "block:eeeeeeee-1111-4000-8000-0000000000a0" -- the same last six digits as OLD
local LONELY = "block:dddddddd-1111-4000-8000-0000000000d0"
local NEW2 = "block:ffffffff-1111-4000-8000-0000000000f0" -- no registry record, no session known
local SES = "session:99999999-1111-4000-8000-000000000009"
local NONCE = "abcdef0123456789abcdef0123456789"

local function rec(id, short, parent, started, extra)
  local r = { block_id = id, name = "old-" .. short, short_name = short, parent = parent, parent_name = "old", kind = "fake", session_id = SES, started_at = started }
  for k, v in pairs(extra or {}) do
    r[k] = v
  end
  return r
end

return function(t)
  -- a fresh agents folder (util.ensure_dir remembers folders it made, so it is made again here)
  rex.exec({ "rm", "-rf", registry.dir() })
  rex.exec({ "mkdir", "-p", registry.dir() })
  registry.refresh()
  registry.put(rec(K1, "k1", OLD, 1))
  registry.put(rec(K2, "k2", OLD, 2))
  registry.put(rec(K3, "k3", OLD, 3, { closing = 5 })) -- being closed: never shown, never counted

  local real = { action = rex.action, bind = rex.bind, log = rex.log, ui = rex.ui, status = agents.status, is_agent = agents.is_agent, is_gone = agents.is_gone }
  -- S holds everything the stubs and the checks share (a table: see run.lua)
  local S = { defs = {}, picks = 0, last_pick = nil, answer = { "yes" }, on_pick = nil, status = {}, prog = {}, pid = {}, gone = {} }
  rex.action = function(spec)
    S.defs[spec.name] = spec
  end
  local real_refresh = registry.refresh
  registry.refresh = function(...)
    if S.trace then
      S.trace[#S.trace + 1] = "registry"
    end
    return real_refresh(...)
  end
  rex.bind = function() end
  rex.log = function(level, msg)
    S.logged = tostring(level) .. ": " .. tostring(msg)
  end
  rex.ui = {
    pick = function(opts)
      S.picks = S.picks + 1
      S.last_pick = opts
      if S.on_pick then
        S.on_pick()
      end
      return S.answer[1], S.answer[2]
    end,
    input = function()
      S.inputs = (S.inputs or 0) + 1
      return nil, "cancelled"
    end,
  }
  agents.status = function(id)
    if S.trace then
      S.trace[#S.trace + 1] = "status"
    end
    if S.status_fn then
      local v = S.status_fn(id)
      if v then
        return v
      end
    end
    return S.status[id] or "idle"
  end
  agents.is_agent = function(id)
    if S.trace then
      S.trace[#S.trace + 1] = "front"
    end
    local p = S.prog[id]
    local proc = { foreground = { pid = S.pid[id] or 100 } }
    if p == nil then
      return false, "zsh", nil, proc
    end
    return p ~= "zsh", p, nil, proc
  end
  agents.is_gone = function(id)
    return S.gone[id] == true
  end

  local okr, rerr = pcall(function()
    package.loaded["rexteam.actions"] = nil
    S.mod = require("rexteam.actions")
    local run = S.mod.run
    S.loaded = type(run) == "table" and type(run.team_confirm) == "function"
    local confirm_ = run.team_confirm
    local state = util.state_dir()
    local ctx = { origin = "api", session_id = SES }

    local function ask(args, label)
      local before = S.picks
      local r = confirm_(ctx, args)
      S.results[label] = { r = r, picked = S.picks - before }
      return r
    end
    S.results = {}

    -- refusals, each before any question
    ask({ kind = "other", old = OLD, new = NEW, nonce = NONCE, state = state }, "bad kind")
    ask({ kind = "adopt", old = OLD, new = NEW, nonce = "short", state = state }, "short nonce")
    ask({ kind = "adopt", old = OLD, new = NEW, nonce = "abcdef0123456789 bcdef0123456789", state = state }, "nonce with a space")
    ask({ kind = "adopt", old = OLD, new = NEW, nonce = string.rep("a", 81), state = state }, "long nonce")
    ask({ kind = "adopt", old = "../etc", new = NEW, nonce = NONCE, state = state }, "bad old id")
    ask({ kind = "adopt", old = OLD, new = OLD, nonce = NONCE, state = state }, "old is new")
    ask({ kind = "adopt", old = OLD, new = NEW, nonce = NONCE, state = state .. "-other" }, "other state")
    ask({ kind = "adopt", old = OLD, new = NEW, nonce = NONCE }, "no state")
    ask({ kind = "adopt", old = LONELY, new = NEW, nonce = NONCE, state = state }, "no children")
    S.status[NEW] = "unknown"
    ask({ kind = "adopt", old = OLD, new = NEW, nonce = NONCE, state = state }, "new unreadable")
    S.status[NEW] = "gone"
    ask({ kind = "adopt", old = OLD, new = NEW, nonce = NONCE, state = state }, "new gone")
    S.status[NEW] = "none"

    -- adopt: a yes grants exactly the children shown
    S.answer = { "yes" }
    ask({ kind = "adopt", old = OLD, new = NEW, nonce = NONCE, state = state }, "adopt yes")
    S.adopt_pick = S.last_pick
    for _, ans in ipairs({ { "cancel" }, { nil, "cancelled" }, { nil, "timeout" }, { nil, "no_client" }, { { text = "yes" } }, { { "yes" } }, { "maybe" } }) do
      S.answer = ans
      ask({ kind = "adopt", old = OLD, new = NEW, nonce = NONCE, state = state }, "adopt " .. tostring(ans[1]) .. "/" .. tostring(ans[2]) .. "/" .. type(ans[1]))
    end
    -- the children change while the question is open
    S.answer = { "yes" }
    S.on_pick = function()
      registry.put(rec(K4, "k4", OLD, 4))
    end
    ask({ kind = "adopt", old = OLD, new = NEW, nonce = NONCE, state = state }, "adopt changed")
    S.on_pick = nil
    registry.remove(K4)
    -- the new pane closes, or cannot be read, while the question is open (F2)
    S.on_pick = function() S.status[NEW] = "gone" end
    ask({ kind = "adopt", old = OLD, new = NEW, nonce = NONCE, state = state }, "adopt new closed meanwhile")
    S.status[NEW] = "none"
    S.on_pick = function() S.status[NEW] = "unknown" end
    ask({ kind = "adopt", old = OLD, new = NEW, nonce = NONCE, state = state }, "adopt new unreadable meanwhile")
    S.on_pick = nil
    S.status[NEW] = "none"
    -- a session argument of another shape (F7)
    ask({ kind = "adopt", old = OLD, new = NEW, nonce = NONCE, state = state, session = "not-a-session" }, "bad session")
    ask({ kind = "adopt", old = OLD, new = NEW, nonce = NONCE, state = state, session = SES }, "adopt with a session")
    -- a new pane with the same last six digits as the old one: full ids (F3)
    S.status[TWIN] = "none"
    ask({ kind = "adopt", old = OLD, new = TWIN, nonce = NONCE, state = state }, "adopt twins")
    S.twin_pick = S.last_pick
    -- G6: a wrong session the command sent is forgotten again, so that the
    -- next request with the right one reaches the question
    S.status_fn = function(id)
      if id == NEW2 then
        return agents.session(NEW2) == SES and "none" or "unknown"
      end
    end
    ask({ kind = "adopt", old = OLD, new = NEW2, nonce = NONCE, state = state, session = "session:00000000-0000-4000-8000-000000000000" }, "adopt wrong session")
    S.wrong_session_kept = agents.session(NEW2)
    S.answer = { "yes" }
    ask({ kind = "adopt", old = OLD, new = NEW2, nonce = NONCE, state = state, session = SES }, "adopt right session after a wrong one")
    S.status_fn = nil
    agents.forget(NEW2)
    -- no record is changed by the action
    S.k1_after = registry.get(K1)

    -- "silent" (typing into a program that reports no state) can no longer be
    -- confirmed: refused before anything is read or asked, for a pane that
    -- would once have been eligible as well as for any other
    S.status[K1], S.prog[K1] = "none", "codex"
    S.answer = { "yes" }
    S.trace = {}
    ask({ kind = "silent", pane = K1, nonce = NONCE, state = state }, "silent eligible pane")
    ask({ kind = "silent", pane = "block:xyz", nonce = NONCE, state = state }, "silent bad pane id")
    ask({ kind = "silent", nonce = NONCE, state = state }, "silent no pane")
    ask({ kind = "allow", pane = K1, nonce = NONCE, state = state }, "unknown kind allow")
    ask({ kind = "silent", old = OLD, new = NEW, nonce = NONCE, state = state }, "silent with adopt fields")
    ask({ nonce = NONCE, state = state }, "no kind")
    S.silent_trace = table.concat(S.trace, " ")
    S.trace = nil
  end)

  registry.refresh = real_refresh
  rex.action, rex.bind, rex.log, rex.ui = real.action, real.bind, real.log, real.ui
  agents.status, agents.is_agent, agents.is_gone = real.status, real.is_agent, real.is_gone
  package.loaded["rexteam.actions"] = nil
  t.ok(okr, "the action checks ran: " .. tostring(rerr))
  t.ok(S.loaded, "the module returns its run functions (" .. tostring(S.logged) .. ")")
  t.ok(S.mod ~= nil and S.mod ~= false, "require returns a true value, as init.lua expects")

  -- what is defined
  local defs = S.defs
  local names = {}
  for name in pairs(defs) do
    names[#names + 1] = name
  end
  table.sort(names)
  t.eq(names, { "team_agents", "team_confirm", "team_kill", "team_spawn" }, "four actions are defined: team_confirm, team_spawn, team_kill, team_agents (no team_allowed)")
  t.eq(defs.team_spawn and next(defs.team_spawn.args), nil, "team_spawn takes no argument that skips a picker")
  t.eq(defs.team_kill and next(defs.team_kill.args), nil, "team_kill takes no argument that skips a picker")
  t.eq(defs.team_agents and defs.team_agents.args, { block_id = "string?" }, "team_agents keeps block_id")
  t.eq(defs.team_confirm and defs.team_confirm.args, { kind = "string", old = "string?", new = "string?", nonce = "string", state = "string", session = "string?" }, "team_confirm's arguments")
  t.eq(defs.team_confirm and defs.team_confirm.title, "Agents: Confirm (asked by the rex-team command)", "team_confirm's title")
  t.ok(S.mod and S.mod.run and S.mod.run.team_confirm == (defs.team_confirm and defs.team_confirm.run), "Rex gets the same run function the tests drive")

  local R = S.results or {}
  local function refused(label, why)
    local x = R[label] or {}
    t.eq(x.r, { granted = false, why = why }, label .. ": refused (" .. why .. ")")
    t.eq(x.picked, 0, label .. ": nothing was asked")
  end
  refused("bad kind", "args")
  refused("short nonce", "args")
  refused("nonce with a space", "args")
  refused("long nonce", "args")
  refused("bad old id", "args")
  refused("old is new", "args")
  refused("other state", "state")
  refused("no state", "state")
  refused("no children", "no_children")
  refused("new unreadable", "pane")
  refused("new gone", "pane")
  refused("silent eligible pane", "args")
  refused("silent bad pane id", "args")
  refused("silent no pane", "args")
  refused("unknown kind allow", "args")
  refused("silent with adopt fields", "args")
  refused("no kind", "args")
  t.eq(S.silent_trace, "", "silent and unknown kinds: no registry walk, no program or state read")
  t.eq(S.inputs, nil, "no text input was opened")

  local y = R["adopt yes"] or {}
  t.eq(y.picked, 1, "adopt: one question")
  t.eq(y.r, { granted = true, kind = "adopt", old = OLD, new = NEW, nonce = NONCE, kids = { K1, K2 } }, "adopt: a yes grants the children shown (sorted), not the one being closed")
  local p = S.adopt_pick or {}
  t.eq(p.title, "rex-team: move 2 agent(s) from pane 0000a0 to pane 0000b0?", "adopt: the question's title")
  t.eq(p.items and p.items[1].id, "cancel", "adopt: Cancel is the first row")
  t.eq(p.items and p.items[2].subtitle, "old-k1, old-k2", "adopt: the names in the subtitle")
  t.eq(p.timeout, 120, "adopt: the question waits 120 seconds")
  local function no(label, why)
    local x = R[label] or {}
    t.eq(x.r, { granted = false, why = why }, label .. ": not granted (" .. why .. ")")
    t.eq(x.picked, 1, label .. ": after one question")
  end
  no("adopt cancel/nil/string", "cancelled")
  no("adopt nil/cancelled/nil", "cancelled")
  no("adopt nil/timeout/nil", "timeout")
  no("adopt nil/no_client/nil", "no_client")
  local typed
  for label, x in pairs(R) do
    if label:find("^adopt table") and x.r and x.r.why == "other" then
      typed = (typed or 0) + 1
    end
  end
  t.eq(typed, 2, "adopt: a typed text and a list are no yes")
  no("adopt maybe/nil/string", "other")
  no("adopt changed", "changed")
  no("adopt new closed meanwhile", "changed")
  no("adopt new unreadable meanwhile", "changed")
  refused("bad session", "args")
  t.eq((R["adopt with a session"] or {}).r and R["adopt with a session"].r.granted, true, "a session of the right shape is taken")
  t.eq(S.twin_pick and S.twin_pick.title, "rex-team: move 2 agent(s) from pane " .. OLD .. " to pane " .. TWIN .. "?", "two panes with the same short form: full ids in the title")
  t.eq(S.k1_after and S.k1_after.parent, OLD, "the action changed no record")
  refused("adopt wrong session", "pane")
  t.eq(S.wrong_session_kept, nil, "a session that could not read the pane is forgotten again")
  local rs = R["adopt right session after a wrong one"] or {}
  t.eq(rs.picked, 1, "the right session after a wrong one: the question is asked")
  t.eq(rs.r and rs.r.granted, true, "the right session after a wrong one: granted")

  rex.exec({ "rm", "-rf", registry.dir() })
  registry.refresh()
end
