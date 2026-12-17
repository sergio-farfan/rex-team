-- ==============================================================================
--  Title        : rex-team unit tests: agents (what a pane runs, and the typing gate)
--  File         : rex-team/tests/unit/agents_test.lua
--  Description  : Lua 5.1, run by run.lua under "rex do" (tests/run-unit.sh).
--  Author       : Sergio Farfan <sergio.farfan@gmail.com>
--  Version      : 0.9.0
--  Created      : 2026-12-04
--  Updated      : 2026-12-17
--  License      : MIT (see LICENSE)
--  Repository   : https://github.com/sergio-farfan/rex-team
--  Runtime      : Lua 5.1 under "rex do" (Rex CLI)
-- ==============================================================================

local agents = require("rexteam.agents")
local util = require("rexteam.util")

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
  -- Without a session of its own (outside a Rex pane there is no rex.session_id)
  -- Rex answers "session not found" for a ghost pane, which is "gone": these
  -- checks mean something only in a pane, so they are skipped elsewhere.
  local st, _, err
  if rex.session_id then
    t.eq(agents.session(GHOST), nil, "an unknown pane has no session")
    st, _, err = agents.status(GHOST)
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
  else
    t.skip("not in a Rex pane (no rex.session_id): the unknown-session and closed-pane checks were not run")
  end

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
    t.eq(G.first, { writes = 2, guarded = 2 }, "the guard was asked before each write (0.6.0), the text and Enter were written")
    t.eq(G.order, "sgswgsw", "the order: first look, guard, last look, the text, guard, last look, Enter")
    t.eq(G.r3, { nil, "cannot be read", "write" }, "a guard that gives a reason and a code: that code")
    t.eq(G.r2, { nil, "registered meanwhile", "busy" }, "a guard that gives a reason: not delivered, code busy")
    t.eq({ G.writes, G.guarded }, { 0, 1 }, "and nothing was written at all")
  end

  -- 0.6.0: a program that reports no state to Rex is never typed into: no
  -- command, question or variable allows it, and nothing is asked of the Rex
  -- server (no rex.call). REX_TEAM_SILENT_OK is not read (run-unit.sh sets it
  -- to show that). Claude Code before its session, and a program known to
  -- report (opts.reported), wait instead (code silent).
  do
    local real = { status = agents.status, is_agent = agents.is_agent, call = rex.block.call, rcall = rex.call }
    local M = { writes = 0, rex_calls = 0 }
    agents.status = function() return "none" end
    agents.is_agent = function() return true, M.prog, nil, { foreground = { pid = 1 } } end
    rex.call = function()
      M.rex_calls = M.rex_calls + 1
      return nil, "not stubbed"
    end
    rex.block.call = function(_, method)
      if method == "modes" then
        return { modes = { { name = "bracketed_paste", set = true } } }
      elseif method == "write" then
        M.writes = M.writes + 1
        return true
      elseif method == "program_resume_records" then
        -- a resume record owned by the process in front (pid 1)
        return { records = { { owner = { pid = 1 } } } }
      end
      return nil, "not stubbed: " .. tostring(method)
    end
    local okm, merr = pcall(function()
      -- C19 (6 December 2026): Claude Code with a matching resume record but
      -- no state reported waits; before, it was typed into
      M.prog = "claude"
      M.claude = { agents.deliver(GHOST, "x") }
      for _, prog in ipairs({ "bash", "codex" }) do
        M.prog = prog
        M[prog] = { agents.deliver(GHOST, "x") }
      end
      M.prog = "bash"
      M.with_opts = { agents.deliver(GHOST, "x", { guard = function() return nil end }) }
      M.reported = { agents.deliver(GHOST, "x", { reported = true }) }
      M.required = { agents.deliver(GHOST, "x", { require_status = true }) }
    end)
    agents.status, agents.is_agent, rex.block.call, rex.call = real.status, real.is_agent, real.call, real.rcall
    t.ok(okm, "the silent-program checks ran: " .. tostring(merr))
    for _, prog in ipairs({ "bash", "codex" }) do
      local r = M[prog] or {}
      t.eq(r[1], nil, prog .. ", no state: not typed into")
      t.eq(r[3], "mute", prog .. ", no state: refused with code mute")
      t.ok(tostring(r[2]):find("reports no state to Rex", 1, true) ~= nil and tostring(r[2]):find("does not type into it", 1, true) ~= nil, prog .. ": the message names it: " .. tostring(r[2]))
      t.ok(tostring(r[2]):find("allow", 1, true) == nil, prog .. ": the message offers no way to allow it")
    end
    t.eq(M.claude and M.claude[1], nil, "Claude Code with a resume record but no state: not typed into (C19)")
    t.eq(M.claude and M.claude[3], "silent", "Claude Code with no state: waits (code silent)")
    t.eq(M.with_opts and M.with_opts[3], "mute", "a guard changes nothing")
    t.eq(M.writes, 0, "and nothing was written")
    t.eq(M.rex_calls, 0, "no rex.call (no client.action, no question to the Rex server)")
    t.eq(M.reported and M.reported[3], "silent", "a program known to report waits (code silent)")
    t.eq(M.required and M.required[3], "silent", "with require_status: code silent")
    t.ok((os.getenv("REX_TEAM_SILENT_OK") or "") ~= "", "REX_TEAM_SILENT_OK is set for this run (it names bash), and changes nothing")
  end

  -- 0.6.0 (F1): what was eligible at the first look must be the same thing at
  -- the paste and at Enter
  do
    local real = { status = agents.status, is_agent = agents.is_agent, call = rex.block.call }
    local F = {}
    local function setup(states, fronts)
      F.writes, F.si, F.fi = 0, 0, 0
      agents.status = function()
        F.si = F.si + 1
        return states[math.min(F.si, #states)]
      end
      agents.is_agent = function()
        F.fi = F.fi + 1
        local f = fronts[math.min(F.fi, #fronts)]
        return true, f[1], nil, { foreground = { pid = f[2] } }
      end
    end
    rex.block.call = function(_, method)
      if method == "modes" then
        return { modes = { { name = "bracketed_paste", set = true } } }
      elseif method == "write" then
        F.writes = F.writes + 1
        return true
      end
      return nil, "not stubbed: " .. tostring(method)
    end
    local okf, ferr = pcall(function()
      -- the program in front changes before the paste
      setup({ "idle" }, { { "codex", 1 }, { "kimi", 2 } })
      F.changed = { agents.deliver(GHOST, "x") }
      F.changed_writes = F.writes
      -- the same program name, another process, before the paste
      setup({ "idle" }, { { "codex", 1 }, { "codex", 2 } })
      F.respawned = { agents.deliver(GHOST, "x") }
      F.respawned_writes = F.writes
      -- the process changes after the paste: Enter withheld
      setup({ "idle" }, { { "codex", 1 }, { "codex", 1 }, { "codex", 2 } })
      F.after = { agents.deliver(GHOST, "x") }
      F.after_writes = F.writes
      -- a reporting program that reads "none" at the last look
      setup({ "idle", "none" }, { { "codex", 1 } })
      F.stopped = { agents.deliver(GHOST, "x") }
      F.stopped_writes = F.writes
      -- all the same: typed
      setup({ "idle" }, { { "codex", 1 } })
      F.same = { agents.deliver(GHOST, "x") }
      F.same_writes, F.same_fronts = F.writes, F.fi
    end)
    agents.status, agents.is_agent, rex.block.call = real.status, real.is_agent, real.call
    t.ok(okf, "the F1 checks ran: " .. tostring(ferr))
    t.eq(F.changed, { nil, "the program in front changed while the message was on its way", "busy" }, "another program in front before the paste: nothing typed, code busy")
    t.eq(F.changed_writes, 0, "and nothing was written")
    t.eq(F.respawned and F.respawned[3], "busy", "the same name in another process: code busy")
    t.eq(F.respawned_writes, 0, "and nothing was written")
    t.eq(F.after, { nil, "the program in front changed while the message was typed; Enter was not pressed", "blocked_mid" }, "another process after the paste: Enter withheld, code blocked_mid")
    t.eq(F.after_writes, 1, "the text only, no Enter")
    t.eq(F.stopped and F.stopped[3], "silent", "a program that reported a state and reads none at the last look: code silent")
    t.eq(F.stopped_writes, 0, "and nothing was written")
    t.eq(F.same, { true }, "nothing changed: typed")
    t.eq({ F.same_writes, F.same_fronts }, { 2, 3 }, "text and Enter; the foreground read at the first look and before each write")
  end

  -- 0.6.0 (G1): ONE check before both writes. The full sequence of calls, and
  -- the cases that withhold Enter.
  do
    local real = { status = agents.status, is_agent = agents.is_agent, call = rex.block.call }
    local Q = {}
    -- plan: per call kind, a list of answers (the last repeats)
    local function setup(plan)
      Q.seq, Q.n = {}, { status = 0, front = 0, guard = 0 }
      Q.writes = 0
      local function nth(kind)
        Q.n[kind] = Q.n[kind] + 1
        local list = plan[kind]
        return list[math.min(Q.n[kind], #list)]
      end
      agents.status = function()
        Q.seq[#Q.seq + 1] = "status"
        return nth("status")
      end
      agents.is_agent = function()
        Q.seq[#Q.seq + 1] = "is_agent"
        local f = nth("front")
        return true, f[1], nil, { foreground = { pid = f[2] } }
      end
      Q.guard = function()
        Q.seq[#Q.seq + 1] = "guard"
        local g = nth("guard")
        if g then
          return g, "busy"
        end
        return nil
      end
    end
    rex.block.call = function(_, method)
      if method == "modes" then
        return { modes = { { name = "bracketed_paste", set = true } } }
      elseif method == "write" then
        Q.writes = Q.writes + 1
        Q.seq[#Q.seq + 1] = "write"
        return true
      end
      return nil, "not stubbed: " .. tostring(method)
    end
    local okq, qerr = pcall(function()
      setup({ status = { "none" }, front = { { "codex", 7 } }, guard = { false } })
      Q.silent = { agents.deliver(GHOST, "x", { guard = Q.guard }) }
      Q.silent_writes = Q.writes
      Q.silent_seq = table.concat(Q.seq, " ")
      setup({ status = { "idle" }, front = { { "codex", 7 } }, guard = { false } })
      Q.reporting = { agents.deliver(GHOST, "x", { guard = Q.guard }) }
      Q.reporting_seq = table.concat(Q.seq, " ")
      -- before Enter: the same process id with another program name
      setup({ status = { "idle" }, front = { { "codex", 7 }, { "codex", 7 }, { "kimi", 7 } }, guard = { false } })
      Q.renamed = { agents.deliver(GHOST, "x", { guard = Q.guard }) }
      Q.renamed_writes = Q.writes
      -- before Enter: the guard refuses after the paste
      setup({ status = { "idle" }, front = { { "codex", 7 } }, guard = { false, "its Claude Code session registered its inbox" } })
      Q.guarded = { agents.deliver(GHOST, "x", { guard = Q.guard }) }
      Q.guarded_writes = Q.writes
      -- before Enter: a reporting program reads "none" after the paste
      setup({ status = { "idle", "idle", "none" }, front = { { "codex", 7 } }, guard = { false } })
      Q.stopped = { agents.deliver(GHOST, "x", { guard = Q.guard }) }
      Q.stopped_writes = Q.writes
    end)
    agents.status, agents.is_agent, rex.block.call = real.status, real.is_agent, real.call
    t.ok(okq, "the G1 checks ran: " .. tostring(qerr))
    t.eq(Q.silent, { nil, "codex reports no state to Rex, so rex-team does not type into it (it cannot see whether it is at a prompt)", "mute" }, "a program that reports no state: refused at the first look")
    t.eq({ Q.silent_writes, Q.silent_seq }, { 0, "status is_agent" }, "nothing written, no guard or second look: the first look only")
    t.eq(Q.reporting, { true }, "a reporting program: typed")
    t.eq(Q.reporting_seq, "status is_agent is_agent guard status write is_agent guard status write",
      "reporting program: first look, then before each write program and process, guard, state, and the write at once")
    local function withheld(r, writes, label, needle)
      t.eq(r and r[3], "blocked_mid", label .. ": code blocked_mid")
      t.ok(tostring(r and r[2]):find(needle, 1, true) ~= nil and tostring(r and r[2]):find("while the message was typed; Enter was not pressed", 1, true) ~= nil, label .. ": the reason says so: " .. tostring(r and r[2]))
      t.eq(writes, 1, label .. ": the text only, no Enter")
    end
    withheld(Q.renamed, Q.renamed_writes, "the same process id with another program name", "the program in front changed")
    withheld(Q.guarded, Q.guarded_writes, "the guard refusing after the paste", "registered its inbox")
    withheld(Q.stopped, Q.stopped_writes, "a reporting program reading none after the paste", "stopped reporting its state")
  end
  -- the variable is read nowhere but in the warning that it is no longer read
  do
    local hits = {}
    for _, f in ipairs({ "rexteam/agents.lua", "rexteam/post.lua", "rexteam/outbox.lua", "rexteam/confirm.lua", "rexteam/actions.lua", "watch.lua" }) do
      local s = util.read_file(rex.args.lib .. "/" .. f) or ""
      if s:find("REX_TEAM_SILENT_OK", 1, true) then
        hits[#hits + 1] = f
      end
    end
    t.eq(hits, {}, "no module reads REX_TEAM_SILENT_OK")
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
    t.skip("not in a Rex pane (no rex.block_id): the checks on this pane were not run")
  end
end
