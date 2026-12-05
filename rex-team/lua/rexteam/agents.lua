-- ==============================================================================
--  Title        : rexteam.agents - pane state and the typing gate
--  File         : rex-team/lua/rexteam/agents.lua
--  Description  : What an agent pane is doing, read from Rex (OSC 7501 program
--                 status and the process table), and the one function that types
--                 into a pane.
--  Author       : Sergio Farfan <sergio.farfan@gmail.com>
--  Version      : 0.5.0
--  Created      : 2026-12-03
--  Updated      : 2026-12-05
--  License      : MIT (see LICENSE)
--  Repository   : https://github.com/sergio-farfan/rex-team
--  Runtime      : Lua 5.1: "rex do" scripts, and init.lua for the palette actions
-- ==============================================================================
-- rexteam.agents: what an agent pane is doing, read from Rex itself (OSC 7501
-- program status and the terminal's process table), and the one function
-- that types into a pane.
local util = require("rexteam.util")

local M = {}

-- Programs that count as agents for messaging (never a plain shell).
M.PROGRAMS = { claude = true, codex = true, opencode = true, pi = true, hermes = true, grok = true, kimi = true }

-- Set by the watcher: a "rex do --all" script with handlers may call any session.
M.all_sessions = false

-- A block call names the block's session. Without it Rex looks only in the
-- script's own session and answers "not found" for a pane of another one
-- (probed 4 Dec 2026), which must never be read as "the pane is closed".
local session_of = {}
function M.learn(block_id, session_id)
  if block_id and session_id then
    session_of[block_id] = session_id
  end
end

function M.session(block_id)
  return session_of[block_id]
end

-- Calls on another session need the connection to hear the whole server
-- first (session.attach_all; it joins no session). Not in Rex's Lua
-- reference, and probed on 0.1.0-preview.25: session_id among a block
-- call's arguments, session.attach_all called from Lua, and the "code=..."
-- text of an error. If one of them stops working, the answer here is
-- "unknown", and nothing is typed, closed or deleted on "unknown".
local wide = false
local function reach(session_id)
  if wide or M.all_sessions or not session_id or not rex.session_id or session_id == rex.session_id then
    return
  end
  wide = true
  pcall(rex.call, "session.attach_all", { event_scope = "session" })
end
M.reach = reach

local function call(method, block_id, args)
  args = args or {}
  args.block_id = block_id
  args.session_id = args.session_id or session_of[block_id]
  reach(args.session_id)
  return rex.block.call(util.TERM, method, args)
end
M.call = call

-- Returns the root status record's state: working, done, idle, blocked or
-- error; "none" when the program reported nothing; "gone" when Rex says the
-- pane does not exist in its session; "unknown" when the call failed for any
-- other reason (also when the session is not known). The second value is the
-- record, the third the error text.
function M.status(block_id)
  local st, err = call("program_status", block_id)
  if not st then
    local e = tostring(err)
    if e:find("code=session_not_found", 1, true) then
      return "gone", nil, e -- its whole session is closed
    end
    if e:find("code=not_found", 1, true) and (session_of[block_id] or not rex.session_id) then
      return "gone", nil, e
    end
    return "unknown", nil, e
  end
  local root, latest
  for _, r in ipairs(st.records or {}) do
    if r.id == nil then
      root = r
    end
    if not latest or (r.updated_at or "") > (latest.updated_at or "") then
      latest = r
    end
  end
  local rec = root or latest
  return rec and rec.state or "none", rec
end

local function holds(view, block_id)
  for _, w in ipairs((view and view.windows) or {}) do
    for _, layer in ipairs(w.layers or {}) do
      for _, b in ipairs(layer.blocks or {}) do
        if b.block_id == block_id then
          return true
        end
      end
    end
  end
  return false
end

-- A record is deleted, or a close skipped, only on a positive answer: Rex
-- says "not found" for the pane in its session, and no other session shows
-- it either. Returns true only then; false when the pane lives or when Rex
-- could not be asked.
function M.is_gone(block_id)
  if M.status(block_id) ~= "gone" then
    return false
  end
  local ok, list = pcall(rex.call, "session.list", {})
  if not ok or type(list) ~= "table" or type(list.sessions) ~= "table" then
    return false
  end
  for _, s in ipairs(list.sessions) do
    reach(s.session_id)
    local view = rex.session.view({ session_id = s.session_id })
    if not view then
      return false
    end
    if holds(view, block_id) then
      session_of[block_id] = s.session_id -- it was moved: remember where
      return false
    end
  end
  return true
end

function M.process(block_id)
  return call("process", block_id)
end

-- The names the foreground program goes by, most telling first. Rex gives
-- "script" when an interpreter runs a script (node codex.js: script is the
-- script's path, argv0 "node"), else argv0, and "name" (for Claude Code
-- that is its version number); probed 4 Dec 2026. Each is cut to its last
-- path part without a leading "-", and a script also counts without its
-- extension.
local function names(proc)
  local fg = proc and proc.foreground
  local out = {}
  if type(fg) ~= "table" then
    return out
  end
  local function add(v, is_script)
    if type(v) ~= "string" then
      return
    end
    local base = v:gsub("^%-", ""):match("([^/]+)$")
    if base then
      out[#out + 1] = base
      local stem = is_script and base:match("^(.+)%.%a+$")
      if stem then
        out[#out + 1] = stem
      end
    end
  end
  add(fg.script, true)
  add(fg.argv0)
  add(fg.name)
  return out
end

-- The program in the foreground, as one name (the first of the above).
function M.program(proc)
  return names(proc)[1]
end

-- An agent among the processes between the foreground program and the one
-- the pane started (Rex's "ancestors", nearest first): an agent that has
-- handed the terminal to a program it runs. Its name, or nil.
function M.agent_above(proc)
  local list = type(proc) == "table" and proc.ancestors or nil
  if type(list) ~= "table" then
    return nil
  end
  local extra = util.split_list(os.getenv("REX_TEAM_EXTRA_AGENTS"))
  for _, a in ipairs(list) do
    for _, n in ipairs(names({ foreground = a })) do
      if M.PROGRAMS[n] or util.contains(extra, n) then
        return n
      end
    end
  end
  return nil
end

-- True when an agent above the foreground program cannot be ruled out: Rex
-- gave no list of parents and the foreground program is not the one the
-- pane started. Rex leaves the list out when it is longer than 16, when one
-- of its processes has exited, and when the foreground program is the
-- pane's own.
function M.parents_unknown(proc)
  if type(proc) ~= "table" or type(proc.foreground) ~= "table" then
    return true
  end
  if type(proc.ancestors) == "table" then
    return false
  end
  local own = type(proc.child) == "table" and proc.child.pid ~= nil and proc.child.pid == proc.foreground.pid
  return not own
end

-- True and the matching name when the pane's foreground program is one of
-- PROGRAMS or of REX_TEAM_EXTRA_AGENTS (a test hook, and for agents the
-- list does not know); else false, the program's name and the read error.
-- The fourth value is the process record itself.
function M.is_agent(block_id)
  local proc, err = M.process(block_id)
  local all = names(proc)
  local extra = util.split_list(os.getenv("REX_TEAM_EXTRA_AGENTS"))
  for _, n in ipairs(all) do
    if M.PROGRAMS[n] or util.contains(extra, n) then
      return true, n, nil, proc
    end
  end
  return false, all[1], err, proc
end

-- The caller shows that it runs in the pane it names: the pane's foreground
-- process must be the caller itself or one of its ancestors. The pid list
-- comes from the rex-team wrapper's own process tree. It stops a mistake (a
-- wrong REX_BLOCK); it does not stop a program that forges the list, which
-- could type into any pane with Rex's own commands anyway.
function M.verify_caller(block_id, pids, ps_ok)
  if ps_ok == false then
    return false, "could not read the process list (ps failed), so this process cannot show which pane it runs in"
  end
  local proc, err = M.process(block_id)
  if not proc then
    return false, "cannot read pane " .. tostring(block_id) .. ": " .. tostring(err)
  end
  local fg = proc.foreground and proc.foreground.pid
  for _, p in ipairs(util.split_list(pids)) do
    if tonumber(p) == fg then
      return true
    end
  end
  return false, "this process is not running in pane " .. util.short(block_id)
end

-- The Claude Code conversation a pane runs, from its trusted resume record
-- ("claude --resume <id>"); nil when Rex has none.
function M.conversation(block_id)
  local rr = call("program_resume_records", block_id)
  for _, r in ipairs((rr and rr.records) or {}) do
    if r.trusted == true and type(r.command) == "table" then
      for i = 1, #r.command - 1 do
        if r.command[i] == "--resume" or r.command[i] == "-r" then
          return r.command[i + 1]
        end
      end
    end
  end
  return nil
end

-- Has the Claude Code now running in this pane started a session? Its Rex
-- hook writes a resume record when it does; before that (a login screen, the
-- first seconds of a start) Rex has none. The record must belong to the
-- pane's foreground process: one left by an earlier Claude Code in the same
-- pane does not count (probed 4 Dec 2026: owner.pid is the foreground pid).
local function has_session(block_id, pid)
  local rr = call("program_resume_records", block_id)
  for _, r in ipairs((rr and rr.records) or {}) do
    if pid ~= nil and type(r.owner) == "table" and r.owner.pid == pid then
      return true
    end
  end
  return false
end

local function paste_mode(block_id)
  local m, err = call("modes", block_id)
  if not m then
    return nil, err
  end
  for _, mode in ipairs(m.modes or {}) do
    if mode.name == "bracketed_paste" then
      return mode.set == true
    end
  end
  return false
end

-- Why a pane in this state is not typed into: a reason and a code, or nil
-- when the state allows it.
local function refusal(state, err)
  if state == "gone" then
    return "its pane is closed", "gone"
  elseif state == "unknown" then
    return "its pane cannot be read (" .. tostring(err) .. ")", "unknown"
  elseif state == "blocked" then
    return "it is waiting on a prompt (blocked)", "blocked"
  end
  return nil
end

-- Type a message into an agent pane and press Enter. The only place rex-team
-- types anything, so the rules live here:
--   * never into a pane that is blocked (a permission prompt, a question, a
--     password, Claude Code's folder-trust dialog): the text or the Enter
--     could answer it;
--   * never into a pane whose state cannot be read, or that is not an agent;
--   * never into a pane whose program reports no state to Rex, because a
--     prompt there cannot be seen: refused (code mute) unless the operator
--     lists the program in REX_TEAM_SILENT_OK. A program known to report
--     (opts.reported, or Claude Code) that has none right now waits (code
--     silent): Claude Code until it has started its session, the others
--     until they report again; with opts.require_status, any pane;
--   * the state is read once more directly before the paste, and again after
--     it: Enter is pressed only when that last look reads a state and the
--     state is not blocked;
--   * opts.guard, when given, is called right before that last look: when it
--     returns a reason (and a code, else busy), nothing is typed.
--     post.deliver uses it to look at the inbox registration again.
-- A prompt that appears between the look before the paste and the paste
-- itself cannot be excluded with Rex's API. Returns true, or nil, a reason
-- and a code: gone, unknown, blocked, silent, mute, not_agent, write,
-- or the guard's code, busy when it gives none (nothing typed), blocked_mid (typed, Enter withheld: the caller queues the
-- whole message again, because a prompt may have swallowed the text), enter
-- (typed, Enter failed).
function M.deliver(block_id, body, opts)
  opts = opts or {}
  local state, _, err = M.status(block_id)
  local why, code = refusal(state, err)
  if why then
    return nil, why, code
  elseif state == "none" and opts.require_status then
    return nil, "it has not reported a status yet (it may be waiting on a dialog)", "silent"
  end
  local agent, prog, _, proc = M.is_agent(block_id)
  if not agent then
    return nil, "it is running " .. tostring(prog or "nothing rex-team can read") .. ", not an agent", "not_agent"
  end
  if state == "none" then
    if prog == "claude" then
      local pid = proc and type(proc.foreground) == "table" and proc.foreground.pid or nil
      if not has_session(block_id, pid) then
        return nil, "Claude Code has not started its session there yet (it may be waiting on a dialog)", "silent"
      end
    elseif not util.contains(util.split_list(os.getenv("REX_TEAM_SILENT_OK")), prog) then
      if opts.reported then
        return nil, prog .. " has reported no state since it started again", "silent"
      end
      return nil, prog .. " reports no state to Rex, so rex-team cannot see whether it is at a prompt (the operator can allow it with REX_TEAM_SILENT_OK=" .. prog .. ")", "mute"
    end
  end
  local paste, perr = paste_mode(block_id)
  if paste == nil then
    return nil, "its terminal modes cannot be read (" .. tostring(perr) .. ")", "unknown"
  end
  local data
  if paste then
    data = "\27[200~" .. body .. "\27[201~"
  else
    data = (body:gsub("[\n\t]", function(c)
      return c == "\n" and " | " or " "
    end))
  end
  -- the caller's guard (the inbox registration), then the last look at the
  -- state, directly before the paste: nothing comes between that look and
  -- the paste
  if type(opts.guard) == "function" then
    local stop, scode = opts.guard()
    if stop then
      return nil, tostring(stop), scode or "busy"
    end
  end
  state, _, err = M.status(block_id)
  why, code = refusal(state, err)
  if why then
    return nil, why, code
  end
  local ok, werr = call("write", block_id, { data = data })
  if not ok then
    return nil, tostring(werr), "write"
  end
  if rex.sleep then
    rex.sleep(0.3)
  end
  -- Enter only on a state that was read and is not blocked
  state = M.status(block_id)
  if state == "gone" then
    return nil, "its pane closed while the message was typed", "gone"
  elseif state == "blocked" or state == "unknown" then
    return nil, (state == "blocked" and "it became blocked" or "its state could not be read") .. " while the message was typed; Enter was not pressed", "blocked_mid"
  end
  ok, werr = call("write", block_id, { data = "\r" })
  if not ok then
    return nil, "the text was typed but Enter could not be sent (" .. tostring(werr) .. ")", "enter"
  end
  return true
end

-- Does this error text say the pane (or its whole session) no longer exists?
function M.absent(err)
  local e = tostring(err)
  return e:find("code=not_found", 1, true) ~= nil or e:find("code=session_not_found", 1, true) ~= nil
end

-- Close a pane. Returns true, or nil and the error text.
function M.close(block_id)
  -- block.close needs the session named: without it Rex looks in no session
  -- and answers "session not found" (probed 4 Dec 2026), which must not be
  -- read as "the pane is gone"
  local sid = session_of[block_id] or rex.session_id
  if not sid then
    return nil, "the pane's session is not known"
  end
  reach(sid)
  local ok, res, err = pcall(rex.call, "block.close", { block_id = block_id, session_id = sid })
  if not ok then
    return nil, tostring(res)
  end
  if res == nil then
    return nil, tostring(err)
  end
  return true
end

return M
