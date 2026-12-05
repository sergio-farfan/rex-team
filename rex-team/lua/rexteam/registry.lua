-- ==============================================================================
--  Title        : rexteam.registry - who started which agent
--  File         : rex-team/lua/rexteam/registry.lua
--  Description  : One validated JSON record per agent pane, named after the pane's
--                 block id.
--  Author       : Sergio Farfan <sergio.farfan@gmail.com>
--  Version      : 0.5.0
--  Created      : 2026-12-03
--  Updated      : 2026-12-05
--  License      : MIT (see LICENSE)
--  Repository   : https://github.com/sergio-farfan/rex-team
--  Runtime      : Lua 5.1: "rex do" scripts, and init.lua for the palette actions
-- ==============================================================================
-- rexteam.registry: who started which agent. One JSON file per agent pane,
-- named after the pane's block id, so parallel launches never write the same
-- file. The files are the only source: a record that is not what rex-team
-- itself would have written is not used.
local util = require("rexteam.util")
local agents = require("rexteam.agents")

local M = {}

-- file key -> why the record was not used (shown by rex-team ls).
M.damaged = {}

function M.dir()
  return util.state_dir() .. "/agents"
end

local function key_of(block_id)
  local key = tostring(block_id):match("^block:([%x%-]+)$")
  if not key then
    util.fail("not a block id: " .. tostring(block_id))
  end
  return key
end

local NAME = "^[%w_%-]+$"

local TYPES = {
  program = "string", cwd = "string", task = "string", noted = "string", resume_note = "string",
  parent_conversation = "string", adopted_from = "string", status_mark = "string",
  closing = "number", task_sent_at = "number", resume_wait_s = "number",
  seen_status = "boolean", seen_working = "boolean", ended_noted = "boolean", outlive_parent = "boolean",
  resumable = "boolean", parent_was_agent = "boolean",
}

local function valid(rec, key)
  if type(rec) ~= "table" then
    return false, "not a JSON object"
  end
  if rec.block_id ~= "block:" .. key then
    return false, "block_id does not match the file name"
  end
  for _, f in ipairs({ "name", "short_name", "parent_name", "kind" }) do
    local v = rec[f]
    if type(v) ~= "string" or #v > 120 or not v:match(NAME) then
      return false, "bad " .. f
    end
  end
  if type(rec.parent) ~= "string" or not rec.parent:match("^block:[%x%-]+$") then
    return false, "bad parent"
  end
  for _, f in ipairs({ "session_id", "parent_session" }) do
    local v = rec[f]
    if (f == "session_id" or v ~= nil) and (type(v) ~= "string" or not v:match("^session:[%x%-]+$")) then
      return false, "bad " .. f
    end
  end
  if type(rec.started_at) ~= "number" then
    return false, "bad started_at"
  end
  -- the other fields, when present, have the type rex-team writes
  for f, want in pairs(TYPES) do
    local v = rec[f]
    if v ~= nil and type(v) ~= want then
      return false, "bad " .. f
    end
  end
  if rec.server_instance ~= nil and type(rec.server_instance) ~= "string" and type(rec.server_instance) ~= "number" then
    return false, "bad server_instance"
  end
  if rec.peers ~= nil then
    if type(rec.peers) ~= "table" then
      return false, "bad peers"
    end
    for _, n in pairs(rec.peers) do
      if type(n) ~= "string" or not n:match(NAME) then
        return false, "bad peers"
      end
    end
  end
  return true
end

local function load(key)
  local s = util.read_file(M.dir() .. "/" .. key .. ".json")
  if not s then
    return nil
  end
  local rec = rex.json.decode(s)
  local ok, why = valid(rec, key)
  if not ok then
    M.damaged[key] = why
    return nil
  end
  agents.learn(rec.block_id, rec.session_id)
  agents.learn(rec.parent, rec.parent_session or rec.session_id)
  return rec
end

-- The folder is listed once per process: by the rex-team wrapper, which
-- passes the names in (no process to start), or with one "ls". put and
-- remove keep the list current; refresh reads the folder again.
local keys
local function listing(force)
  if keys and not force then
    return keys
  end
  local given = (not force) and rex.args and rex.args.records
  local files = type(given) == "table" and given or util.list_dir(M.dir())
  keys = {}
  for _, f in ipairs(files) do
    local key = tostring(f):match("^([%x%-]+)%.json$")
    if key then
      keys[#keys + 1] = key
    end
  end
  return keys
end

function M.refresh()
  M.damaged = {}
  return listing(true)
end

function M.count()
  return #listing()
end

function M.put(rec)
  local ok, err = util.ensure_dir(M.dir())
  if not ok then
    return nil, err
  end
  local key = key_of(rec.block_id)
  local fine, why = valid(rec, key) -- never write a record that would not be read back
  if not fine then
    return nil, "the record is not valid: " .. why
  end
  local wrote, werr = util.write_file(M.dir() .. "/" .. key .. ".json", rex.json.encode(rec, { indent = true }))
  if not wrote then
    return nil, werr
  end
  if keys and not util.contains(keys, key) then
    keys[#keys + 1] = key
  end
  agents.learn(rec.block_id, rec.session_id)
  agents.learn(rec.parent, rec.parent_session or rec.session_id)
  return true
end

function M.get(block_id)
  return load(key_of(block_id))
end

function M.remove(block_id)
  local key = key_of(block_id)
  if keys then
    for i = #keys, 1, -1 do
      if keys[i] == key then
        table.remove(keys, i)
      end
    end
  end
  return os.remove(M.dir() .. "/" .. key .. ".json")
end

-- Change fields of a record as it is on disk now. A record that is gone is
-- not brought back: returns nil. fn may return false to write nothing.
function M.update(block_id, fn)
  local rec = M.get(block_id)
  if not rec then
    return nil
  end
  if fn(rec) == false then
    return rec
  end
  local ok, err = M.put(rec)
  if not ok then
    return nil, err
  end
  return rec
end

function M.all()
  local out = {}
  for _, key in ipairs(listing()) do
    local rec = load(key)
    if rec then
      out[#out + 1] = rec
    end
  end
  table.sort(out, function(a, b)
    if (a.started_at or 0) ~= (b.started_at or 0) then
      return (a.started_at or 0) < (b.started_at or 0)
    end
    return a.block_id < b.block_id
  end)
  return out
end

function M.children(parent)
  local out = {}
  for _, rec in ipairs(M.all()) do
    if rec.parent == parent then
      out[#out + 1] = rec
    end
  end
  return out
end

-- Find one of 'list' by its full pane id (exact, so it always wins), or by
-- full name, short pane id or short name. A word that fits two of them, in
-- whatever way (one child's name is another's short pane id), is never
-- guessed between: returns nil, "ambiguous" and the matches.
function M.match(list, who)
  if not who or who == "" then
    return nil
  end
  local hits = {}
  for _, rec in ipairs(list) do
    if rec.block_id == who then
      return rec
    end
    if rec.name == who or util.short(rec.block_id) == who or rec.short_name == who then
      hits[#hits + 1] = rec
    end
  end
  if #hits == 1 then
    return hits[1]
  elseif #hits > 1 then
    return nil, "ambiguous", hits
  end
  return nil
end

return M
