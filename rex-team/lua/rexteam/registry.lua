-- rexteam.registry: who started which agent. One JSON file per agent pane,
-- named after the pane's block id, so parallel launches never write the same file.
local util = require("rexteam.util")

local M = {}

function M.dir()
  return util.state_dir() .. "/agents"
end

local function path_for(block_id)
  local key = tostring(block_id):gsub("^block:", "")
  if not key:match("^[%x%-]+$") then
    util.fail("not a block id: " .. tostring(block_id))
  end
  return M.dir() .. "/" .. key .. ".json"
end

function M.put(rec)
  local ok, err = util.mkdir_p(M.dir())
  if not ok then
    return nil, err
  end
  return util.write_file(path_for(rec.block_id), rex.json.encode(rec, { indent = true }))
end

function M.get(block_id)
  local s = util.read_file(path_for(block_id))
  if not s then
    return nil
  end
  return rex.json.decode(s)
end

function M.remove(block_id)
  return os.remove(path_for(block_id))
end

function M.all()
  local out = {}
  for _, f in ipairs(util.list_dir(M.dir())) do
    if f:match("%.json$") then
      local s = util.read_file(M.dir() .. "/" .. f)
      local rec = s and rex.json.decode(s)
      if type(rec) == "table" and rec.block_id then
        out[#out + 1] = rec
      end
    end
  end
  table.sort(out, function(a, b)
    return (a.started_at or 0) < (b.started_at or 0)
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

-- Find one of 'list' by block id, full name or short name. Newest first, so a
-- name reused after its pane was closed by hand finds the new pane.
function M.match(list, who)
  for i = #list, 1, -1 do
    local rec = list[i]
    if rec.block_id == who or rec.name == who or rec.short_name == who or util.short(rec.block_id) == who then
      return rec
    end
  end
  return nil
end

return M
