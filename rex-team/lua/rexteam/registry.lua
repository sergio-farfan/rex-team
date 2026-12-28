-- ==============================================================================
--  Title        : rexteam.registry - who started which agent
--  File         : rex-team/lua/rexteam/registry.lua
--  Description  : One validated JSON record per agent pane, named after the pane's
--                 block id.
--  Author       : Sergio Farfan <sergio.farfan@gmail.com>
--  Version      : 0.10.0
--  Created      : 2026-12-03
--  Updated      : 2026-12-28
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
  resumable = "boolean", parent_was_agent = "boolean", board = "boolean",
  layout = "string",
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
  -- who hears of a cascade close: a malformed id is dropped, not the record
  -- (a record that fails here hides a live pane from ls, kill and the watcher)
  for _, f in ipairs({ "report_to", "grandparent" }) do
    local v = rec[f]
    if v ~= nil and (type(v) ~= "string" or not v:match("^block:[%x%-]+$")) then
      rec[f] = nil
    end
  end
  -- layout: any string; only "tabs" gets tree labels, anything else is left alone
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

-- The cached key list (tests only).
function M._keys_for_test()
  return listing()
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

-- A record's lock: a folder next to the record (<key>.lock, made by mkdir,
-- which is atomic) holding its owner's token and time, as the launch lock in
-- spawn.lua does. update and remove hold it for the read-change-write, so a
-- writer never works from a copy another writer has already changed:
-- `closing` is never lost and a removed record never comes back. A lock
-- whose time is over M.LOCK_STALE seconds old, or that shows no readable
-- owner for 5 seconds, was left by a process that died and is taken over:
-- the stale folder is renamed to a name of its own (rename is atomic, so one
-- contender wins), checked to be the lock that was judged, and deleted. Only
-- an existing lock folder is waited for or taken over: any other failure of
-- mkdir (no agents folder, permission, disk) is returned at once, after one
-- try at making the folder again. Waits up to M.LOCK_WAIT seconds (tests set
-- 0: one try); every pass that did not win the lock checks that deadline and
-- sleeps. Returns the token, or nil and why. (put alone takes no lock: it
-- makes a record, and the callers that change one go through update.)
M.LOCK_WAIT = 10
M.LOCK_STALE = 30
M._judged = nil -- tests only: called between judging a lock stale and taking it over

local function lock_path(key)
  return M.dir() .. "/" .. key .. ".lock"
end

local function owner_of(path)
  local owner = util.read_file(path .. "/owner")
  local stamp = owner and owner:match(" (%d+)%s*$") or nil -- a failed match gives no value in Rex's Lua
  return owner, stamp and tonumber(stamp) or nil
end

-- Take over the lock folder 'path' that was judged stale with this owner text
-- (nil: no owner file). true when this process removed it.
local function take_over(path, owner)
  if M._judged then
    M._judged(path)
  end
  local gone = path .. ".stale-" .. util.token()
  if not os.rename(path, gone) then
    return false -- another contender got it, or it is gone
  end
  if util.read_file(gone .. "/owner") ~= owner then
    -- the lock was replaced by a live one between the judgement and the
    -- rename: put it back when nothing has taken its place
    if util.present(path) == false then
      os.rename(gone, path)
    end
    return false
  end
  os.remove(gone .. "/owner")
  os.remove(gone)
  return true
end

local function lock(key)
  local ok, err = util.ensure_dir(M.dir())
  if not ok then
    return nil, err
  end
  local path, mine = lock_path(key), util.token()
  local t0, blind, remade = os.time(), nil, false
  while true do
    local r = rex.exec({ "mkdir", "-m", "700", path })
    if r and r.ok then
      local f = io.open(path .. "/owner", "w")
      if not f then
        os.remove(path)
        return nil, "the record lock could not be written (" .. path .. ")"
      end
      f:write(mine .. " " .. os.time())
      f:close()
      local c = rex.exec({ "chmod", "600", path .. "/owner" })
      if not c or not c.ok then
        os.remove(path .. "/owner")
        os.remove(path)
        return nil, "the record lock could not be made private (" .. path .. ")"
      end
      return mine
    end
    local why = tostring(r and r.stderr or "no answer")
    if not why:find("File exists", 1, true) and util.present(path) ~= true then
      -- not "the lock is there": the folder is missing, or mkdir fails for good
      if not remade and why:find("No such file", 1, true) then
        remade = true
        util.forget_dirs()
        ok, err = util.ensure_dir(M.dir())
        if not ok then
          return nil, err
        end
      else
        return nil, "cannot make the record lock (" .. path .. "): " .. why:gsub("%s+$", "")
      end
    else
      local took = false
      if util.present(path) == true then
        local owner, since = owner_of(path)
        if since then
          blind = nil
        else
          blind = blind or os.time()
        end
        if (since and os.time() - since > M.LOCK_STALE) or (not since and os.time() - blind > 5) then
          took = take_over(path, owner)
        end
      end
      if not took then
        if os.time() - t0 >= M.LOCK_WAIT then
          return nil, "locked: another writer holds the record (" .. path .. ")"
        end
        if rex.sleep then
          rex.sleep(0.1)
        end
      end
    end
  end
end

local function unlock(key, mine)
  local path = lock_path(key)
  local owner = util.read_file(path .. "/owner")
  if owner and owner:sub(1, #mine + 1) == mine .. " " then
    os.remove(path .. "/owner")
    os.remove(path)
  end
end

-- Run fn under the record's lock and always let go of it, also when fn
-- raises an error.
local function locked(key, fn)
  local mine, err = lock(key)
  if not mine then
    return nil, err
  end
  local res = { pcall(fn) }
  unlock(key, mine)
  if not res[1] then
    error(res[2], 0)
  end
  return res[2], res[3]
end

-- Remove a record, under its lock. The cached key is dropped, and the
-- child's hook record (helper/<pane>.json) deleted, only when the record is
-- really gone: not when the lock was not got or the removal failed. Every
-- caller (kill, the watcher's sweep, adopt, the palette) comes here.
function M.remove(block_id)
  local key = key_of(block_id)
  local res, err = locked(key, function()
    return os.remove(M.dir() .. "/" .. key .. ".json")
  end)
  if res or util.present(M.dir() .. "/" .. key .. ".json") == false then
    for i = #(keys or {}), 1, -1 do
      if keys[i] == key then
        table.remove(keys, i)
      end
    end
    os.remove(util.state_dir() .. "/helper/" .. key .. ".json")
  end
  return res, err
end

-- Change fields of a record as it is on disk now, under the record's lock.
-- A record that is gone is not brought back: returns nil. fn may return
-- false to write nothing. nil and why when the lock was not got in time or
-- the write failed.
function M.update(block_id, fn)
  local key = key_of(block_id)
  return locked(key, function()
    local rec = M.get(block_id)
    if not rec then
      return nil
    end
    if fn(rec) == false then
      return rec
    end
    local ok, perr = M.put(rec)
    if not ok then
      return nil, perr
    end
    return rec
  end)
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

-- The panes adopt never takes children from: this pane and the panes above
-- it (no pane becomes its own ancestor). A set of block ids.
function M.above(pane)
  local above, depth = { [pane] = true }, 0
  local at = M.get(pane)
  while at and depth < 50 do
    above[at.parent] = true
    at = M.get(at.parent)
    depth = depth + 1
  end
  return above
end

-- The children of 'old' that 'new' could adopt: their parent is 'old', they
-- are not being closed, and none is 'new' or a pane above it. The one
-- definition used by the adopt command and by the team_confirm action, so
-- both count the same children. Oldest first.
function M.adoptable(old, new)
  local above = M.above(new)
  local out = {}
  for _, rec in ipairs(M.all()) do
    if rec.parent == old and not rec.closing and not above[rec.block_id] then
      out[#out + 1] = rec
    end
  end
  return out
end

-- Move the given children (records or block ids) from 'from' to the parent
-- in 'fields' (parent, parent_name, parent_session, parent_conversation).
-- Each record is changed as it is on disk now, and only when it still
-- belongs to 'from' and is not being closed. Returns the names moved, and
-- a list of { name, err } for the records whose write failed or that
-- still_ok (optional, asked before each write) stopped (they keep the old
-- parent).
function M.adopt(kids, from, fields, still_ok)
  local moved, failed = {}, {}
  kids = kids or {}
  for i, k in ipairs(kids) do
    local id = type(k) == "table" and k.block_id or k
    -- still_ok, when given, is asked before each write: a reason stops the
    -- loop, and this record and the ones after it stay with the old parent
    -- (it gets the record about to be written, as it is on disk now)
    local stop = type(still_ok) == "function" and still_ok(type(k) == "table" and (M.get(id) or k) or M.get(id) or { block_id = id }) or nil
    if stop then
      for j = i, #kids do
        local kj = kids[j]
        failed[#failed + 1] = { name = type(kj) == "table" and kj.name or tostring(kj), err = tostring(stop) }
      end
      break
    end
    local rec, err = M.update(id, function(r)
      if r.parent ~= from or r.closing then
        return false -- adopted by someone else meanwhile, or being closed
      end
      r.adopted_from = from
      r.parent = fields.parent
      r.parent_name = fields.parent_name
      r.parent_session = fields.parent_session
      r.parent_was_agent = true
      r.parent_conversation = fields.parent_conversation
    end)
    if rec and rec.parent == fields.parent and rec.adopted_from == from then
      moved[#moved + 1] = rec.name
    elseif not rec and err then
      failed[#failed + 1] = { name = type(k) == "table" and k.name or tostring(id), err = tostring(err) }
    end
  end
  return moved, failed
end

return M
