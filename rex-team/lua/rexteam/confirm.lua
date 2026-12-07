-- ==============================================================================
--  Title        : rexteam.confirm - the operator's confirmation in the Rex app
--  File         : rex-team/lua/rexteam/confirm.lua
--  Description  : The fixed wording of the question (adopt --force), the
--                 check of an answer, and the command side of the question: it asks
--                 the team_confirm action of the Rex server and checks its reply.
--  Author       : Sergio Farfan <sergio.farfan@gmail.com>
--  Version      : 0.6.0
--  Created      : 2026-12-05
--  Updated      : 2026-12-06
--  License      : MIT (see LICENSE)
--  Repository   : https://github.com/sergio-farfan/rex-team
--  Runtime      : Lua 5.1: "rex do" scripts, and init.lua for the palette actions
-- ==============================================================================
-- rexteam.confirm: the only "yes" rex-team takes for adopt --force is the
-- reply of the init.lua action team_confirm after a person chose the
-- confirming row in a Rex app. (Typing into a program that reports no state
-- to Rex has no question: it is refused, always.)
-- No argument, option, environment variable or file answers the question.
-- This module needs util only. Code that runs in the Rex server keeps to the
-- two rules in the README: shared state in tables, and a string.match result
-- is assigned to a local before it is used.
local util = require("rexteam.util")

local M = {}

M.YES = "yes"
M.TIMEOUT = 120 -- seconds a question waits for an answer

-- The reasons Rex gives when a question gets no answer.
local REASONS = { cancelled = true, timeout = true, no_client = true, unsupported = true, busy = true, failed = true }

-- One line of text: control characters (newline and tab included) removed.
local function one_line(s)
  return (tostring(s or ""):gsub("[%z\1-\31\127]", ""))
end

local function cut(s, n)
  if #s > n then
    return s:sub(1, n - 3) .. "..."
  end
  return s
end

-- The names under the confirming row: names chosen by whoever ran spawn,
-- so they only ever appear here, each cut to 24 characters, the whole line
-- to 120.
function M.names_line(names)
  local parts = {}
  for _, n in ipairs(type(names) == "table" and names or {}) do
    parts[#parts + 1] = cut(one_line(n), 24)
  end
  return cut(table.concat(parts, ", "), 120)
end

-- How a pane is named in a question: its short form (the last six hex
-- digits), unless another pane in 'ids' has the same short form: then the
-- full block id, so that two panes never look the same in a dialog.
function M.label(id, ids)
  local s = util.short(id)
  for _, other in ipairs(type(ids) == "table" and ids or {}) do
    if other ~= id and util.short(other) == s then
      return tostring(id)
    end
  end
  return s
end

-- The question's title. fields.old and fields.new are labels
-- (see M.label), not block ids.
function M.title(kind, fields)
  fields = fields or {}
  if kind == "adopt" then
    return string.format("rex-team: move %d agent(s) from pane %s to pane %s?", tonumber(fields.count) or 0, one_line(fields.old), one_line(fields.new))
  end
  return nil
end

-- Cancel comes first, so Return on the untouched list cancels.
function M.items(kind, names)
  local cancel = { id = "cancel", title = "Cancel", subtitle = "Nothing changes" }
  if kind == "adopt" then
    return { cancel, { id = M.YES, title = "Move them (not shown to be the same conversation)", subtitle = M.names_line(names) } }
  end
  return nil
end

-- True only for the confirming row's id. Anything else (a typed text
-- { text = ... }, a list, another id, no answer) is false, with a reason word.
function M.answer(id, why)
  if type(id) == "string" and id == M.YES then
    return true
  end
  if type(why) == "string" and REASONS[why] then
    return false, why
  end
  if id == nil and why == nil then
    return false, "cancelled"
  end
  if type(id) == "string" and id == "cancel" then
    return false, "cancelled"
  end
  return false, "other"
end

-- Do two lists hold the same strings (each as often)?
function M.same_set(a, b)
  if type(a) ~= "table" or type(b) ~= "table" or #a ~= #b then
    return false
  end
  local count = {}
  for _, v in ipairs(a) do
    if type(v) ~= "string" then
      return false
    end
    count[v] = (count[v] or 0) + 1
  end
  for _, v in ipairs(b) do
    if type(v) ~= "string" or not count[v] or count[v] == 0 then
      return false
    end
    count[v] = count[v] - 1
  end
  return true
end

-- The command's side of an adopt after a yes: the children it now finds
-- (now), the ones the action showed and returned (reply_kids) and the ones
-- it saw before asking (seen) must be the same ids. A reply_kids that is not
-- a list of strings is false.
function M.same_children(now, reply_kids, seen)
  return M.same_set(now, reply_kids) and M.same_set(now, seen)
end

-- A value the reply has to carry back: 32 hex digits from /dev/urandom, or,
-- when that cannot be read, a token of this process with the clock's digits.
-- Always letters, digits and hyphens, 16 to 80 characters (what the action
-- accepts).
function M.nonce()
  local f = io.open("/dev/urandom", "rb")
  if f then
    local bytes = f:read(16)
    f:close()
    if type(bytes) == "string" and #bytes == 16 then
      return (bytes:gsub(".", function(c)
        return string.format("%02x", c:byte())
      end))
    end
  end
  local clock = tostring(os.clock()):gsub("%D", "")
  local n = (util.token() .. "-" .. clock):gsub("[^%w%-]", "")
  if #n < 16 then
    n = n .. string.rep("0", 16 - #n)
  end
  return n:sub(1, 80)
end

local NOT_LOADED = "the Rex server does not have rex-team's team_confirm action (add the actions to init.lua, then rex config reload)"

-- No session_id in the call: Rex then needs this connection attached to
-- that session (else "conflict"), and an init.lua action may leave it out.
-- team_confirm gets the caller's session as an argument instead.
local function call_action(name, args)
  local ok, r, err = pcall(rex.call, "client.action", { action = name, args = args })
  if not ok then
    return nil, tostring(r)
  end
  return r, err
end

-- Command side: ask the operator, through the team_confirm action, and
-- return its reply only when it grants exactly what was asked. Otherwise
-- nil and a reason. Only kind "adopt" (fields old, new) is asked: any other
-- kind gets nil and a reason, and nothing is called.
function M.ask(kind, fields)
  if kind ~= "adopt" then
    return nil, "only adopt --force can be confirmed"
  end
  fields = fields or {}
  local nonce = M.nonce()
  local args = { kind = kind, nonce = nonce, state = util.state_dir(), session = rex.session_id }
  args.old, args.new = fields.old, fields.new
  local r, err = call_action("team_confirm", args)
  if not r then
    local e = tostring(err)
    -- only Rex's own code at the end of the text, as Rex prints it:
    -- '... (status=<n> code=not_found)'; session_not_found and the rest
    -- are passed on as they are
    local code = e:match("%(status=%d+ code=([%w_]+)%)%s*$")
    if code == "not_found" then
      return nil, NOT_LOADED
    end
    return nil, cut(one_line(e), 160)
  end
  local res = type(r) == "table" and r.result or nil
  if type(res) ~= "table" then
    return nil, "the Rex server gave no answer to the question"
  end
  if res.granted ~= true then
    local why = type(res.why) == "string" and cut(one_line(res.why), 40) or "not granted"
    return nil, why
  end
  local same = res.kind == kind and res.nonce == nonce and res.old == fields.old and res.new == fields.new
  if not same then
    return nil, "the answer was not for this question"
  end
  return res
end

return M
