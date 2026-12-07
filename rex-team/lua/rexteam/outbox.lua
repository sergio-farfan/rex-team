-- ==============================================================================
--  Title        : rexteam.outbox - messages that wait
--  File         : rex-team/lua/rexteam/outbox.lua
--  Description  : Keeps messages and notes that cannot be delivered yet as files,
--                 in order, for the watcher to deliver.
--  Author       : Sergio Farfan <sergio.farfan@gmail.com>
--  Version      : 0.6.0
--  Created      : 2026-12-04
--  Updated      : 2026-12-06
--  License      : MIT (see LICENSE)
--  Repository   : https://github.com/sergio-farfan/rex-team
--  Runtime      : Lua 5.1: "rex do" scripts, and init.lua for the palette actions
-- ==============================================================================
-- rexteam.outbox: messages and notes that could not be typed yet, because
-- the pane they are for is waiting on a prompt. They are kept as files and
-- typed by the watcher once that pane is no longer blocked, so a report is
-- never typed into a prompt and never dropped without a trace.
local util = require("rexteam.util")

local M = {}

M.MAX_AGE = 24 * 3600 -- seconds a message is kept before it is given up
-- Seconds a message is kept for a pane that cannot be read, or that runs no
-- agent, counted from the first such answer: a Rex restart passes, and so
-- does an agent that is being started again in its pane.
M.GRACE = { unknown = 600, write = 600, not_agent = 120 }

-- A message waits for a pane at a prompt, for a Claude Code session that is
-- in a turn and takes it from its inbox afterwards, and for a program that
-- has not reported its state yet (up to a day); for a pane that cannot be read or
-- shows no agent, for the grace period above. For a closed pane, and for a
-- program that never reports a state, it is written to the undelivered log
-- at once: it must not be typed later into whatever starts there.
function M.may_wait(code)
  return code == "blocked" or code == "blocked_mid" or code == "silent" or code == "busy" or M.GRACE[code] ~= nil
end

function M.dir()
  return util.state_dir() .. "/outbox"
end

local function marker()
  return util.state_dir() .. "/outbox.pending"
end

-- Set while a flush runs: the pending marker is off for that time (see
-- flush), and a sender must still learn that entries may be queued.
local function flushing()
  return util.state_dir() .. "/outbox.flushing"
end

function M.undelivered_path()
  return util.state_dir() .. "/undelivered.log"
end

local seq = 0

-- entry: { to = block id, to_session, to_name, body, parts, from, kind, require_status,
--          to_pid, to_born, inbox_only }
-- (parts: the message as fields, for a pane that takes it from its inbox;
-- to_pid and to_born: the Claude Code process it is for, inbox_only: never
-- typed; see post.identity)
function M.put(entry)
  local ok, err = util.ensure_dir(M.dir())
  if not ok then
    return nil, err
  end
  entry.created_at = entry.created_at or os.time()
  -- Oldest first by name: the sender's start time to the millisecond (the
  -- wrapper passes it; Lua's clock counts whole seconds; the watcher has
  -- only the latter), then a counter. A new entry always sorts after every
  -- one already queued: its stamp is at least one more than theirs. The
  -- folder is listed (one process start) only when something may be queued.
  seq = seq + 1
  local ms = (tonumber(rex.args and rex.args.now) or os.time()) * 1000
  if M.busy() then
    for _, f in ipairs(util.list_dir(M.dir())) do
      local stamp = f:match("^(%d+)%-")
      local n = stamp and tonumber(stamp) or nil
      if n and n >= ms then
        ms = n + 1
      end
    end
  end
  local name = string.format("%015.0f-%06d-%s.json", ms, seq, util.token())
  local wrote, werr = util.write_file(M.dir() .. "/" .. name, rex.json.encode(entry, { indent = true }))
  if not wrote then
    return nil, werr
  end
  -- the file first, then the marker: a flush that removed the marker either
  -- lists this file or finds the marker set again
  -- Without the marker a later message would not see this one and could be
  -- delivered ahead of it: then the entry is taken back and the caller told.
  local marked, merr = util.write_file(marker(), tostring(os.time()))
  if not marked then
    local gone, rerr = os.remove(M.dir() .. "/" .. name)
    if not gone then
      return nil, "the queue marker could not be written (" .. tostring(merr) .. "), and the entry could not be taken back (" .. tostring(rerr) .. "): it may still be delivered"
    end
    return nil, "the queue marker could not be written (" .. tostring(merr) .. ")"
  end
  return true
end

-- Cheap check (no process started): has anything been queued?
function M.pending()
  return util.exists(marker())
end

-- May entries be queued right now? True also while a flush is typing them.
-- A sender asks this before it types straight into a pane, so that it does
-- not get ahead of the queue. (A watcher that died in a flush leaves the
-- flushing marker behind; the next flush removes it, and until then a send
-- only pays one more look at the folder.)
function M.busy()
  return util.exists(marker()) or util.exists(flushing())
end

local function entries()
  local files = util.list_dir(M.dir())
  table.sort(files)
  local out = {}
  for _, f in ipairs(files) do
    if f:match("%.json$") then
      out[#out + 1] = { path = M.dir() .. "/" .. f, entry = rex.json.decode(util.read_file(M.dir() .. "/" .. f) or "") }
    end
  end
  return out
end

-- Is a message for this pane still queued? (A new one must then go behind it.)
function M.has_for(block_id)
  for _, it in ipairs(entries()) do
    if type(it.entry) == "table" and it.entry.to == block_id then
      return true
    end
  end
  return false
end

-- A message that will never be typed is written down for the operator.
-- Returns true when it was written.
function M.give_up(entry, why)
  local line = rex.json.encode({
    at = os.date("!%Y-%m-%dT%H:%M:%SZ"),
    to = entry.to_name or entry.to,
    from = entry.from,
    kind = entry.kind,
    why = why,
    body = entry.body,
  })
  return util.append_file(M.undelivered_path(), line .. "\n") == true
end

function M.undelivered_count()
  local s = util.read_file(M.undelivered_path())
  if not s then
    return 0
  end
  local n = 0
  for _ in s:gmatch("[^\n]+") do
    n = n + 1
  end
  return n
end

local function well_formed(e)
  return type(e) == "table"
    and type(e.to) == "string" and e.to:match("^block:[%x%-]+$") ~= nil
    and type(e.body) == "string"
    and type(e.created_at) == "number"
    and (e.refused_at == nil or type(e.refused_at) == "number")
    and (e.to_session == nil or type(e.to_session) == "string")
    and (e.parts == nil or type(e.parts) == "table")
    and (e.to_pid == nil or type(e.to_pid) == "number")
    and (e.to_born == nil or type(e.to_born) == "string")
    and (e.inbox_only == nil or type(e.inbox_only) == "boolean")
end

-- Try every queued message, oldest first; a pane keeps its order (once one
-- of its messages cannot go, the later ones wait). deliver(entry) returns
-- true, or nil, a reason, a code and optionally post.deliver's fourth value
-- (the registration it decided on, bound to a kept entry); gave_up(entry, why), when given, hears
-- of each message written to the undelivered log. Returns how many are
-- still queued and the set of panes they wait for. problem(entry, text), when
-- given, hears of an entry kept because its binding could not be written.
function M.flush(deliver, gave_up, problem)
  -- The marker goes before the folder is listed: a message queued while
  -- this runs sets it again, so it is never left behind with no marker.
  util.write_file(flushing(), tostring(os.time()))
  os.remove(marker())
  local waiting, left = {}, 0
  local function keep(e)
    waiting[e.to] = true
    left = left + 1
  end
  -- written down for the operator, then dropped; kept when it cannot be written down
  local function drop(path, e, why)
    if M.give_up(e, why) then
      os.remove(path)
      if gave_up then
        gave_up(e, why)
      end
    else
      keep(e)
    end
  end
  for _, it in ipairs(entries()) do
    local path, e = it.path, it.entry
    if not well_formed(e) then
      -- set aside, and written down so that rex-team ls tells the operator
      if os.rename(path, path .. ".bad") then
        util.append_file(M.undelivered_path(), rex.json.encode({
          at = os.date("!%Y-%m-%dT%H:%M:%SZ"),
          why = "a damaged file in the queue was set aside",
          file = path .. ".bad",
        }) .. "\n")
      end
    elseif waiting[e.to] then
      left = left + 1
    else
      local ok, why, code, seen = deliver(e)
      local grace = M.GRACE[code]
      local held = false
      -- what the delivery learned about the pane's inbox registration is
      -- kept with an entry that is not bound yet, as send binds one
      if not ok and M.may_wait(code) and type(seen) == "table" and (seen.pid ~= nil or seen.unread)
        and e.to_pid == nil and e.to_born == nil and not e.inbox_only then
        local bound = { require("rexteam.post").addressee(e.to, true, seen) }
        local copy = {}
        for k, v in pairs(e) do
          copy[k] = v
        end
        copy.to_pid, copy.to_born, copy.inbox_only = bound[1], bound[2], bound[3]
        local wrote, werr = util.write_file(path, rex.json.encode(copy, { indent = true }))
        if not wrote then
          held = true
          if problem then
            problem(e, "its binding to the process seen could not be written (" .. tostring(werr) .. "); kept queued unchanged")
          end
        else
          e.to_pid, e.to_born, e.inbox_only = bound[1], bound[2], bound[3]
        end
      end
      if held then
        keep(e)
      elseif ok then
        os.remove(path)
      elseif not M.may_wait(code) then
        drop(path, e, why)
      elseif grace then
        if not e.refused_at then
          e.refused_at = os.time()
          util.write_file(path, rex.json.encode(e, { indent = true }))
        end
        if os.time() - e.refused_at > grace then
          drop(path, e, "given up after " .. util.age(os.time() - e.refused_at) .. ": " .. tostring(why))
        else
          keep(e)
        end
      elseif os.time() - e.created_at > M.MAX_AGE then
        drop(path, e, "given up after " .. util.age(os.time() - e.created_at) .. ": " .. tostring(why))
      else
        if e.refused_at then -- readable again: the grace period starts anew next time
          e.refused_at = nil
          util.write_file(path, rex.json.encode(e, { indent = true }))
        end
        keep(e)
      end
    end
  end
  if left > 0 then
    util.write_file(marker(), tostring(os.time()))
  end
  os.remove(flushing())
  return left, waiting
end

return M
