-- ==============================================================================
--  Title        : rexteam.post - the one way in for every message
--  File         : rex-team/lua/rexteam/post.lua
--  Description  : Decides the route. A pane whose registration names its Claude
--                 Code process gets the inbox or the queue and is never typed
--                 into; every other pane goes through the typing gate.
--  Author       : Sergio Farfan <sergio.farfan@gmail.com>
--  Version      : 0.6.0
--  Created      : 2026-12-04
--  Updated      : 2026-12-06
--  License      : MIT (see LICENSE)
--  Repository   : https://github.com/sergio-farfan/rex-team
--  Runtime      : Lua 5.1: "rex do" scripts, and init.lua for the palette actions
-- ==============================================================================
-- rexteam.post: the one way in for every message and note. A pane whose
-- Claude Code session has the inbox hook (its registration names the pane's
-- foreground process) gets it through the hook or not at all: such a pane
-- is never typed into. No option of a sender changes that, and no
-- environment variable except a state folder that is not the session's
-- (README, limits). Every other pane goes through the typing gate,
-- agents.deliver.
local agents = require("rexteam.agents")
local inbox = require("rexteam.inbox")

local M = {}

-- false: a pane whose foreground program is Claude Code gets messages only
-- through its inbox; while it has no live registration they wait ("busy").
-- true (the default): such a pane without a registration goes through the
-- typing gate, which looks at the registration once more directly before
-- the paste. Read at each call.
M.KEYBOARD_FOR_CLAUDE = true

-- The Claude Code process that the pane's live registration names now: its
-- pid and start time; or nil (no Claude Code in the foreground, or no live
-- registration); or nil, nil and "unreadable" when the registration cannot
-- be read. A queued entry keeps them as to_pid and to_born, so that it
-- reaches only that process; one queued while the registration could not be
-- read is marked inbox_only and is never typed.
function M.identity(block_id)
  local agent, prog, _, proc = agents.is_agent(block_id)
  if not (agent and prog == "claude") then
    return nil
  end
  local reg, why = inbox.live(block_id, proc)
  if why then
    return nil, nil, why
  end
  if not reg then
    return nil
  end
  return reg.pid, reg.born
end

-- The typing gate's guard, asked right before its last look at the pane's
-- state and the paste: is a registration for the pane's foreground process
-- there now, or can that not be told? The pane's process is read again
-- here, not taken from the first look; when it is not the process the
-- typing gate approved (expected_pid and expected_prog: a process id
-- can stay while the program changes), nothing is written. Returns a reason
-- and a code, or nil.
local function no_registration_now(block_id, late, expected_pid, expected_prog)
  local proc = agents.process(block_id)
  if type(proc) ~= "table" or type(proc.foreground) ~= "table" or type(proc.foreground.pid) ~= "number" then
    return "the pane's process cannot be read, so it is not known whether its Claude Code session has registered its inbox", "unknown"
  end
  if expected_pid ~= nil and proc.foreground.pid ~= expected_pid then
    return "the program in front changed while the message was on its way", "busy"
  end
  if expected_prog ~= nil and select(2, agents.agent_of(proc)) ~= expected_prog then
    return "the program in front changed while the message was on its way", "busy"
  end
  local reg, why = inbox.live(block_id, proc)
  if why then
    late.unread = true
    return "the registration of its inbox hook cannot be read, so it is not known whether the pane may be typed into", "write"
  end
  if reg then
    late.pid, late.born = reg.pid, reg.born
    return "its Claude Code session registered its inbox while the message was on its way; it takes it from there", "busy"
  end
  if M.KEYBOARD_FOR_CLAUDE == false then
    -- the first look may have seen another program: is it Claude Code now?
    local agent, prog = agents.is_agent(block_id)
    if agent and prog == "claude" then
      return "its Claude Code session has not registered its inbox, and Claude Code panes are not typed into", "busy"
    end
  end
  return nil
end

local function copy(t)
  local c = {}
  for k, v in pairs(t) do
    c[k] = v
  end
  return c
end

-- entry: { body = the finished text (what the typing gate types),
--          parts = the same message as fields (what the inbox takes),
--          to_pid, to_born = the Claude Code process it was queued for
--          (optional; see identity), inbox_only = queued while the
--          registration could not be read (optional) }
-- opts: as for agents.deliver, and wait (seconds to see the hook take the
-- message). Returns true and the route, "inbox" or "typed"; or nil, a
-- reason and a code: those of agents.deliver, and for a pane with the hook
--   "busy"     no waiter can take the message now (its session is in a
--              turn, was interrupted, or is handing over another message),
--              or the process an entry was queued for has no live
--              registration right now: it may wait in the outbox, up to a day;
--   "refused"  the hook set the message aside, the entry has no fields
--              (queued by rex-team 0.4.0), or the process it was queued for
--              is no longer the one in the pane: it is not sent any other way;
--   "write"    the registration or the inbox cannot be read or written.
-- An entry with to_pid or to_born, or with inbox_only, never reaches the
-- typing gate. A fourth value tells the caller that queues the message
-- what to keep with the entry (see addressee): { pid, born } names the
-- registered process a failed delivery decided on (also one the guard
-- found); { unread = true } says that the registration could not be read,
-- at the first look or by the guard.
function M.deliver(block_id, entry, opts)
  opts = opts or {}
  local bound = entry.to_pid ~= nil or entry.to_born ~= nil
  local agent, prog, _, proc = agents.is_agent(block_id)
  local claude = agent and prog == "claude"
  local reg, why
  if claude then
    reg, why = inbox.live(block_id, proc)
    if why then
      return nil, "the registration of its inbox hook cannot be read, so it is not known whether the pane may be typed into", "write", { unread = true }
    end
  end
  -- the process this look decided on: a caller that queues the message
  -- keeps it with the entry
  local seen = reg and { pid = reg.pid, born = reg.born } or nil
  if bound and reg and (reg.pid ~= entry.to_pid or reg.born ~= entry.to_born) then
    return nil, "the Claude Code process it was queued for is no longer the one in that pane", "refused"
  end
  if (bound or entry.inbox_only == true) and not reg then
    if not claude and agents.status(block_id) == "gone" then
      return nil, "its pane is closed", "gone"
    end
    if bound then
      return nil, "the Claude Code process it was queued for has no live inbox registration in that pane right now", "busy"
    end
    return nil, "it was queued while the pane's inbox registration could not be read, so it goes through an inbox only, and none is registered there right now", "busy"
  end
  if reg then
    if type(entry.parts) ~= "table" then
      return nil, "it was queued without the fields the pane's inbox needs (by rex-team 0.4.0), and a pane with the inbox hook is not typed into", "refused"
    end
    if not inbox.beating(block_id, reg) then
      if agents.status(block_id) == "working" then
        return nil, "its Claude Code session is in a turn and takes the message from its inbox when the turn ends", "busy", seen
      end
      return nil, "its Claude Code session has no waiter for its inbox right now (one starts when its next turn ends, or within seconds after a turn)", "busy", seen
    end
    local ok, reason, code = inbox.hand(block_id, reg, entry.parts, opts.wait)
    if ok then
      return true, "inbox"
    end
    return nil, reason, code, seen
  end
  if claude and M.KEYBOARD_FOR_CLAUDE == false then
    return nil, "its Claude Code session has not registered its inbox, and Claude Code panes are not typed into", "busy"
  end
  -- Every pane that is typed into gets the last look: the first look above
  -- may not have seen Claude Code, or its registration, that is there by
  -- the time of the paste.
  local o, late = copy(opts), {}
  o.guard = function(expected_pid, expected_prog)
    return no_registration_now(block_id, late, expected_pid, expected_prog)
  end
  local ok, gwhy, code = agents.deliver(block_id, entry.body, o)
  if ok then
    return true, "typed"
  end
  return nil, gwhy, code, (late.pid or late.unread) and late or nil
end

-- What a caller that queues a message keeps with its entry: to_pid, to_born
-- and inbox_only. routed: deliver was asked about this message (false when
-- it went behind earlier queued ones without a look at the pane); seen:
-- deliver's fourth value. A registration that could not be read, then or
-- now, makes the entry inbox-only: it is never typed. Used by send and by
-- the watcher's notes, so that both queue alike.
function M.addressee(block_id, routed, seen)
  if type(seen) == "table" then
    if seen.unread then
      return nil, nil, true
    end
    if seen.pid ~= nil then
      return seen.pid, seen.born, nil
    end
  end
  if routed then
    return nil, nil, nil
  end
  local pid, born, unread = M.identity(block_id)
  if unread then
    return nil, nil, true
  end
  return pid, born, nil
end

return M
