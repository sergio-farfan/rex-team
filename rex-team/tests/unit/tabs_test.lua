-- ==============================================================================
--  Title        : rex-team unit tests: tabs (one tab per child, tree labels)
--  File         : rex-team/tests/unit/tabs_test.lua
--  Author       : Sergio Farfan <sergio.farfan@gmail.com>
--  Version      : 0.8.0
--  Created      : 2026-12-12
--  Updated      : 2026-12-12
--  License      : MIT (see LICENSE)
--  Repository   : https://github.com/sergio-farfan/rex-team
--  Runtime      : Lua 5.1 under "rex do" (Rex CLI)
-- ==============================================================================
local tabs = require("rexteam.tabs")

-- a session view: each window is { id, label, blocks... }
local function view(spec)
  local v = { windows = {} }
  for _, w in ipairs(spec) do
    local blocks = {}
    for i = 3, #w do
      blocks[#blocks + 1] = { block_id = w[i] }
    end
    v.windows[#v.windows + 1] = { window_id = w[1], label = w[2], layers = { { blocks = blocks } } }
  end
  return v
end

return function(t)
  -- mode
  t.eq(tabs.mode(""), "tabs", "an empty REX_TEAM_LAYOUT: tabs")
  t.eq(tabs.mode("tabs"), "tabs", "tabs")
  t.eq(tabs.mode("shared"), "shared", "shared")
  local m, why = tabs.mode("grid")
  t.eq(m, nil, "an unknown layout is refused")
  t.ok(tostring(why):find("tabs", 1, true) ~= nil, "and the reason names the values")

  -- labels
  t.eq(tabs.label(1, 2, "a", 0), "├─ a", "first of two")
  t.eq(tabs.label(2, 2, "b", 0), "└─ b", "last of two")
  t.eq(tabs.label(1, 1, "a", 1), "\226\160\128\226\160\128\226\160\128└─ a", "depth 1 is indented with Braille blanks (Rex trims leading spaces)")

  local V = view({
    { "w1", "blog", "P" },
    { "w2", "├─ a", "A" },
    { "w3", "x", "B" },
    { "w4", "other", "O" },
  })
  local kids = {
    { block_id = "B", name = "p-b", short_name = "b", layout = "tabs", started_at = 20 },
    { block_id = "A", name = "p-a", short_name = "a", layout = "tabs", started_at = 10 },
    { block_id = "S", name = "p-s", short_name = "s", layout = "shared", started_at = 5 },
    { block_id = "G", name = "p-g", short_name = "g", layout = "tabs", started_at = 1 }, -- no tab any more
  }
  t.eq(tabs.plan_labels(V, kids, 0), { { window_id = "w3", label = "└─ b" } }, "only the tab whose label is wrong is changed; shared and gone children are left out")

  -- the order is the tabs' order, not the start time (two children can start in the same second)
  local V2 = view({ { "w1", "blog", "P" }, { "w2", "x", "A" }, { "w3", "y", "Z" } })
  local same = {
    { block_id = "Z", name = "p-two", short_name = "two", layout = "tabs", started_at = 5 },
    { block_id = "A", name = "p-three", short_name = "three", layout = "tabs", started_at = 5 },
  }
  t.eq(tabs.plan_labels(V2, same, 0), { { window_id = "w2", label = "├─ three" }, { window_id = "w3", label = "└─ two" } }, "glyphs follow the tabs' order")

  -- a child being closed drops out: its sibling becomes the last one
  local closing = {
    { block_id = "A", name = "p-a", short_name = "a", layout = "tabs", started_at = 10 },
    { block_id = "B", name = "p-b", short_name = "b", layout = "tabs", started_at = 20, closing = 99 },
  }
  t.eq(tabs.plan_labels(V, closing, 0), { { window_id = "w2", label = "└─ a" } }, "a closing child is left out and the other one becomes └─")

  -- a tab the operator split keeps its label
  local split = view({ { "w1", "blog", "P" }, { "w2", "mine", "A", "X" } })
  t.eq(tabs.plan_labels(split, { { block_id = "A", short_name = "a", layout = "tabs", started_at = 1 } }, 0), {}, "a tab with more than the child's pane is not relabelled")

  -- placement
  t.eq(tabs.before_for_new(V, "P", kids), "w4", "a new tab goes after the last sibling tab, before the next foreign tab")
  t.eq(tabs.before_for_new(V, "P", {}), "w2", "no tabbed children yet: right after the parent's tab")
  t.eq(tabs.before_for_new(view({ { "w1", "blog", "P" } }), "P", {}), nil, "the parent's tab is the last one: at the end")
  t.eq(tabs.before_for_new(V, "nobody", kids), false, "a parent outside the view: false")

  -- the subtree: a new child of R goes after A's own child G, not between them
  local tree = { R = { { block_id = "A", layout = "tabs" } }, A = { { block_id = "G", layout = "tabs" } } }
  local desc = tabs.descendants("R", function(id) return tree[id] end)
  t.eq(#desc, 2, "descendants: the child and the grandchild")
  local V3 = view({ { "w1", "R", "R" }, { "w2", "├─ a", "A" }, { "w3", "x", "G" }, { "w4", "other", "O" } })
  t.eq(tabs.before_for_new(V3, "R", desc), "w4", "a new child goes after the grandchild's tab")
  tree.G = { { block_id = "R", layout = "tabs" } } -- a loop
  t.eq(#tabs.descendants("R", function(id) return tree[id] end), 2, "a loop in the registry is cut")

  -- depth
  local recs = { C = { layout = "tabs", parent = "A" }, A = { layout = "tabs", parent = "P" } }
  local get = function(id) return recs[id] end
  t.eq(tabs.depth("P", get), 0, "a pane that is no tabbed child: depth 0")
  t.eq(tabs.depth("A", get), 1, "a tabbed child: depth 1")
  t.eq(tabs.depth("C", get), 2, "a tabbed grandchild: depth 2")
  recs.L = { layout = "tabs", parent = "L" }
  t.eq(tabs.depth("L", get), 8, "a record that is its own parent stops at 8")
end
