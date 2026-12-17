-- ==============================================================================
--  Title        : rexteam.tabs - one tab per child, drawn as a tree in the sidebar
--  File         : rex-team/lua/rexteam/tabs.lua
--  Description  : Where a child's own tab goes (right after its parent's tab and
--                 its older siblings' tabs) and the tree labels of those tabs
--                 ("├─ name", "└─ name"), kept right as children start and close.
--  Author       : Sergio Farfan <sergio.farfan@gmail.com>
--  Version      : 0.9.0
--  Created      : 2026-12-12
--  Updated      : 2026-12-17
--  License      : MIT (see LICENSE)
--  Repository   : https://github.com/sergio-farfan/rex-team
--  Runtime      : Lua 5.1: "rex do" scripts, and init.lua for the palette actions
-- ==============================================================================
-- The Rex sidebar lists a session's tabs in order and cannot nest them, so the
-- tree is drawn with the labels: each child gets a tab of its own, placed
-- after its parent's tab, labelled with a tree glyph and its short name.
-- The plan functions are pure (a session view and records in, labels out) so
-- they are tested without Rex; arrange() applies a plan.
local registry = require("rexteam.registry")

local M = {}

-- Rex trims leading white space from a tab label (spaces, no-break and
-- figure spaces alike; 12 Dec 2026), so the indent is the Braille blank
-- U+2800, which shows as empty and is kept.
M.MID, M.LAST, M.INDENT = "├─ ", "└─ ", "\226\160\128\226\160\128\226\160\128"

-- The layout for new children: "tabs" (one tab each, the default from 0.8.0)
-- or "shared" (one tab "agents <parent>" for all of them, as up to 0.7.0),
-- from REX_TEAM_LAYOUT. Anything else: nil and the reason.
function M.mode(value)
  local v = value
  if v == nil then
    v = os.getenv("REX_TEAM_LAYOUT")
  end
  if v == nil or v == "" or v == "tabs" then
    return "tabs"
  elseif v == "shared" then
    return "shared"
  end
  return nil, 'REX_TEAM_LAYOUT must be "tabs" or "shared", not "' .. tostring(v) .. '"'
end

-- The tree label of child number i of n (1-based, in start order) at a depth
-- (0 for a child of a pane that is not itself a tabbed child).
function M.label(i, n, short_name, depth)
  return string.rep(M.INDENT, depth or 0) .. (i == n and M.LAST or M.MID) .. tostring(short_name)
end

-- block id -> { index, window } for every block in the view's windows.
function M.index(view)
  local at = {}
  for i, w in ipairs((view and view.windows) or {}) do
    for _, layer in ipairs(w.layers or {}) do
      for _, b in ipairs(layer.blocks or {}) do
        if b.block_id then
          at[b.block_id] = { index = i, window = w }
        end
      end
    end
  end
  return at
end

-- A parent's tabbed children that still have a tab, in the order their tabs
-- stand in the sidebar (new tabs are placed in start order; a tab the
-- operator moved keeps the glyph its place calls for). Those being closed
-- are left out, so their siblings' glyphs are already right while the close
-- goes through.
function M.tabbed(view, children)
  local at, list = M.index(view), {}
  for _, c in ipairs(children or {}) do
    if c.layout == "tabs" and not c.closing and at[c.block_id] then
      list[#list + 1] = { rec = c, window = at[c.block_id].window, index = at[c.block_id].index }
    end
  end
  table.sort(list, function(a, b)
    return a.index < b.index
  end)
  return list
end

-- The label changes that make the parent's children read as a tree:
-- a list of { window_id, label } for the tabs whose label is not yet right.
-- A tab that holds more than the child's pane (the operator split it) keeps
-- its label: it is no longer only the child's.
function M.plan_labels(view, children, depth)
  local list, changes = M.tabbed(view, children), {}
  for i, e in ipairs(list) do
    local want = M.label(i, #list, e.rec.short_name or e.rec.name, depth)
    local count = 0
    for _, layer in ipairs(e.window.layers or {}) do
      count = count + #(layer.blocks or {})
    end
    if count == 1 and e.window.label ~= want then
      changes[#changes + 1] = { window_id = e.window.window_id, label = want }
    end
  end
  return changes
end

-- Every record under a parent, at any depth (children first, then theirs),
-- at most 8 levels deep so a damaged registry cannot loop.
function M.descendants(parent_id, children_of)
  children_of = children_of or registry.children
  local out, level, seen = {}, { parent_id }, { [parent_id] = true }
  for _ = 1, 8 do
    local nxt = {}
    for _, id in ipairs(level) do
      for _, c in ipairs(children_of(id) or {}) do
        if c.block_id and not seen[c.block_id] then
          seen[c.block_id] = true
          out[#out + 1] = c
          nxt[#nxt + 1] = c.block_id
        end
      end
    end
    if #nxt == 0 then
      break
    end
    level = nxt
  end
  return out
end

-- Where a new child's tab goes: right after the last of the parent's own tab
-- and the tabs of everything under it (children, and their children: a new
-- child never lands between a sibling and that sibling's own children).
-- 'records' is that subtree (M.descendants). Returns the window id to put it before, or
-- nil for the end of the session's tabs; and false when the parent is not in
-- this view.
function M.before_for_new(view, parent_id, records)
  local at = M.index(view)
  local p = at[parent_id]
  if not p then
    return false
  end
  local last = p.index
  for _, e in ipairs(M.tabbed(view, records)) do
    if e.index > last then
      last = e.index
    end
  end
  local nxt = view.windows[last + 1]
  return nxt and nxt.window_id or nil
end

-- How deep a parent sits: 0 for a pane that is not a tabbed child, one more
-- for each tabbed ancestor (at most 8, so a damaged registry cannot loop).
function M.depth(parent_id, get)
  get = get or registry.get
  local d, id = 0, parent_id
  for _ = 1, 8 do
    local r = id and get(id)
    if not r or r.layout ~= "tabs" then
      break
    end
    d = d + 1
    id = r.parent
  end
  return d
end

-- Apply the labels for one parent's children. Returns the number of tabs
-- relabelled, or nil and why. Never fails a caller: callers pcall it and
-- only warn.
function M.arrange(session_id, parent_id)
  if not session_id or not parent_id then
    return nil, "no session or parent"
  end
  local view, err = rex.session.view({ session_id = session_id })
  if not view then
    if tostring(err):find("session_not_found", 1, true) then
      return 0 -- the session is gone, and its tabs with it: nothing to label
    end
    return nil, "cannot read the session: " .. tostring(err)
  end
  local n = 0
  for _, ch in ipairs(M.plan_labels(view, registry.children(parent_id), M.depth(parent_id))) do
    local ok, lerr = rex.session.set_window_label({ session_id = session_id, window_id = ch.window_id, label = ch.label })
    if not ok then
      return nil, "cannot relabel a tab: " .. tostring(lerr)
    end
    n = n + 1
  end
  return n
end

-- Every parent with tabbed children, once (for the watcher's sweep).
function M.parents()
  local seen, out = {}, {}
  for _, r in ipairs(registry.all()) do
    if r.layout == "tabs" and r.parent and not seen[r.parent] then
      seen[r.parent] = true
      out[#out + 1] = { parent = r.parent, session_id = r.session_id }
    end
  end
  return out
end

return M
