-- ==============================================================================
--  Title        : rexteam.inbox - messages through the Claude Code hook
--  File         : rex-team/lua/rexteam/inbox.lua
--  Description  : Leaves a message as a file in the pane's inbox folder, for the
--                 session's hook to hand over. Nothing is typed.
--  Author       : Sergio Farfan <sergio.farfan@gmail.com>
--  Version      : 0.5.0
--  Created      : 2026-12-04
--  Updated      : 2026-12-05
--  License      : MIT (see LICENSE)
--  Repository   : https://github.com/sergio-farfan/rex-team
--  Runtime      : Lua 5.1: "rex do" scripts, and init.lua for the palette actions
-- ==============================================================================
-- rexteam.inbox: a message for a Claude Code pane goes through its hook, not
-- its keyboard. The hook (hooks/inbox-hook; Claude Code starts it at
-- SessionStart and Stop, and after a tool call for rex-team children) waits
-- on <state>/inbox/<pane>/. rex-team leaves one file per message there, as
-- fields, and the hook hands it to the session as hook output. Nothing is
-- typed, so a prompt or a dialog in that pane cannot be answered by a message.
-- Each file names the Claude Code process it is for (the one the pane's
-- registration named when the sender looked): the hook of another process
-- never hands it over.
local util = require("rexteam.util")

local M = {}

M.BEAT = 15 -- seconds after which the hook's heartbeat (written every 5) counts as stopped
M.WAIT = 1.5 -- seconds a sender waits for the hook to take a message

local function key_of(block_id)
  local key = tostring(block_id):match("^block:([%x%-]+)$")
  return key
end

function M.root()
  return util.state_dir() .. "/inbox"
end

function M.dir(block_id)
  local key = key_of(block_id)
  return key and (M.root() .. "/" .. key) or nil
end

-- REX_TEAM_NO_INBOX=1 where "rex-team spawn" runs: children are started
-- without the hook. (In a Claude Code session's own environment it makes the
-- hook leave, so that session never registers.) It is not read when a
-- message is sent: a pane with a registration is never typed into.
function M.off()
  return os.getenv("REX_TEAM_NO_INBOX") == "1"
end

-- The registration this pane's hook wrote, when it names the process that is
-- in the pane's foreground now (proc: Rex's process record of the pane). An
-- earlier Claude Code in the same pane does not count, nor does one started
-- inside another (the hook does not register that one). A pane with such a
-- registration is never typed into. Returns the registration; or nil; or
-- nil and "unreadable" when the file cannot be read as one and is not known
-- to be missing (it is there but cannot be opened or is damaged, or its
-- folder cannot be entered): then nobody can tell, and the message must not
-- be typed either.
function M.live(block_id, proc)
  local dir = M.dir(block_id)
  local pid = type(proc) == "table" and type(proc.foreground) == "table" and proc.foreground.pid or nil
  if not dir or type(pid) ~= "number" then
    return nil
  end
  local path = dir .. "/reg.json"
  local s = util.read_file(path)
  if not s then
    if util.present(path) == false then
      return nil
    end
    return nil, "unreadable"
  end
  local reg = rex.json.decode(s)
  if type(reg) ~= "table" or reg.v ~= 1 or type(reg.pid) ~= "number" or type(reg.born) ~= "string" then
    return nil, "unreadable"
  end
  if reg.pid ~= pid then
    return nil
  end
  return reg
end

-- Is the waiter of this registration there? Its heartbeat is a time and the
-- Claude Code process it serves, written as text.
function M.beating(block_id, reg)
  local key = key_of(block_id)
  if not key or type(reg) ~= "table" then
    return false
  end
  local s = util.read_file(M.root() .. "/" .. key .. ".beat") or ""
  local at, pid = s:match("^(%d+) (%d+)%s*$")
  if not at or not pid then
    return false
  end
  return tonumber(pid) == reg.pid and os.time() - tonumber(at) <= M.BEAT
end

local seq = 0

-- Leave one message in the pane's inbox, for the process of 'reg'. parts:
-- { kind = "message", from, pane, text } or { kind = "note", note, child,
-- text }, and to_name. The hook builds the tag from these fields and checks
-- them again. Returns the file's path, or nil and the error. The folder is
-- the hook's: when it is not there, nothing is written.
function M.put(block_id, reg, parts)
  local dir = M.dir(block_id)
  if not dir or type(reg) ~= "table" or not util.exists(dir .. "/reg.json") then
    return nil, "the pane has no inbox"
  end
  seq = seq + 1
  -- oldest first by name, as in the outbox
  local ms = math.max((tonumber(rex.args and rex.args.now) or 0) * 1000, os.time() * 1000)
  local path = string.format("%s/%015.0f-%06d-%s.msg", dir, ms, seq, util.token())
  local ok, err = util.write_file(path, rex.json.encode({
    v = 1, to = block_id, to_name = parts.to_name, for_pid = reg.pid, for_born = reg.born, kind = parts.kind,
    from = parts.from, pane = parts.pane, note = parts.note, child = parts.child,
    text = parts.text, at = os.time(),
  }))
  if not ok then
    return nil, err
  end
  return path
end

-- Hand a message to the pane's hook: leave the file and see it taken. Returns
-- true; or nil, the reason and a code: "busy" (not taken in time; the file
-- was taken back, so nothing is left behind), "refused" (the hook set the
-- file aside as damaged: it is not sent any other way) or "write".
function M.hand(block_id, reg, parts, wait)
  local path, err = M.put(block_id, reg, parts)
  if not path then
    return nil, tostring(err), "write"
  end
  if rex.sleep then
    for _ = 1, math.max(1, math.floor((wait or M.WAIT) / 0.1 + 0.5)) do
      if not util.exists(path) then
        break
      end
      rex.sleep(0.1)
    end
  end
  if util.exists(path) and os.rename(path, path .. ".back") then
    -- not taken, and now it cannot be: the hook reads files that end in .msg
    os.remove(path .. ".back")
    return nil, "its Claude Code session did not take the message from its inbox", "busy"
  end
  -- set aside as X.msg.bad, or as X.bad (inbox file names, contract 2)
  if util.exists(path .. ".bad") or util.exists((path:gsub("%.msg$", ".bad"))) then
    return nil, "the pane's inbox hook refused the message", "refused"
  end
  return true
end

return M
