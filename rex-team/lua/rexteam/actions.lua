-- ==============================================================================
--  Title        : rexteam.actions - palette actions
--  File         : rex-team/lua/rexteam/actions.lua
--  Description  : Start, go to and close an agent from the Rex palette or a key.
--                 Loaded by init.lua.
--  Author       : Sergio Farfan <sergio.farfan@gmail.com>
--  Version      : 0.5.0
--  Created      : 2026-12-03
--  Updated      : 2026-12-05
--  License      : MIT (see LICENSE)
--  Repository   : https://github.com/sergio-farfan/rex-team
--  Runtime      : Lua 5.1 in Rex's init.lua
-- ==============================================================================
-- rexteam.actions: palette actions for init.lua. Load from init.lua with:
--   package.path = os.getenv("HOME") .. "/bin/rex/lua/?.lua;" .. package.path
--   require("rexteam.actions")
-- Code lives in ~/bin/rex (repo ~/projects/git/rex-team). The actions that
-- start or close an agent act on the focused pane, so they run only from a
-- key or the palette: run with "rex do <action>" the pane would come from the
-- caller's environment, which is not checked the way the rex-team command
-- checks its caller.
local ok_team, team = pcall(function()
  return {
    util = require("rexteam.util"),
    registry = require("rexteam.registry"),
    agents = require("rexteam.agents"),
    templates = require("rexteam.templates"),
    spawn = require("rexteam.spawn"),
  }
end)

if ok_team then
  local function by_hand(ctx)
    if ctx.origin ~= "key" and ctx.origin ~= "palette" then
      error("rex-team: this action runs from the palette or its key only; in scripts use the rex-team command", 0)
    end
  end

  local function child_items(ctx)
    team.agents.learn(ctx.block_id, ctx.session_id)
    team.registry.refresh()
    local items = {}
    for _, rec in ipairs(team.registry.children(ctx.block_id)) do
      local state = team.agents.status(rec.block_id)
      if state ~= "gone" then
        items[#items + 1] = { id = rec.block_id, title = rec.short_name, subtitle = rec.kind, detail = state, icon = "terminal" }
      end
    end
    return items
  end

  rex.action{
    name = "team_agents",
    title = "Agents: Go to Agent…",
    category = "Agents",
    keywords = "rex-team children helpers",
    description = "Pick one of this pane's rex-team agents and focus it.",
    args = { block_id = "string?" },
    run = function(ctx, args)
      local items = child_items(ctx)
      if #items == 0 then
        error("no rex-team agents started from this pane", 0)
      end
      local id = args.block_id or rex.ui.pick{ title = "Agents of this pane", placeholder = "Filter agents", items = items }
      if id == nil then
        return
      end
      local r, err = rex.session.focus_block{ block_id = id }
      if not r then
        error(err, 0)
      end
    end,
  }

  rex.action{
    name = "team_spawn",
    title = "Agents: Start Agent…",
    category = "Agents",
    keywords = "rex-team spawn helper reviewer implementer",
    description = "Start a rex-team agent from a template as a child of this pane.",
    args = { template = "string?", name = "string?", task = "string?", cwd = "string?" },
    run = function(ctx, args)
      by_hand(ctx)
      team.agents.learn(ctx.block_id, ctx.session_id)
      team.registry.refresh()
      local tpl = args.template
      if not tpl then
        local items = {}
        for _, t in ipairs(team.templates.list()) do
          items[#items + 1] = { id = t.name, title = t.name, subtitle = t.description, icon = "person" }
        end
        tpl = rex.ui.pick{ title = "Template", items = items }
        if tpl == nil then return end
      end
      local name = args.name or rex.ui.input{ title = "Agent name", placeholder = "rev-login" }
      if name == nil or name == "" then return end
      local task = args.task or rex.ui.input{ title = "Task for " .. name, confirm = "Start agent" }
      if task == nil or task == "" then return end
      local cwd = args.cwd
      if not cwd then
        local p = team.agents.call("pwd", ctx.block_id)
        if p and p.pwd then
          cwd = team.util.percent_decode((p.pwd:gsub("^file://[^/]*", "")))
        end
      end
      local rec = team.spawn.spawn{ parent = ctx.block_id, session_id = ctx.session_id, kind = tpl, short_name = name, words = { task }, cwd = cwd }
      return { name = rec.name, block_id = rec.block_id }
    end,
  }

  rex.action{
    name = "team_kill",
    title = "Agents: Close Agent…",
    category = "Agents",
    description = "Pick one of this pane's rex-team agents and close its pane.",
    args = { block_id = "string?" },
    run = function(ctx, args)
      by_hand(ctx)
      local items = child_items(ctx)
      local id = args.block_id
      if not id then
        if #items == 0 then
          error("no rex-team agents started from this pane", 0)
        end
        id = rex.ui.pick{ title = "Close which agent?", items = items, confirm = "Close" }
      end
      if id == nil then return end
      local rec = team.registry.get(id)
      if not rec or rec.parent ~= ctx.block_id then
        error("not an agent of this pane", 0)
      end
      -- mark, close, and drop the record only when the pane is closed
      local marked = team.registry.update(id, function(r) r.closing = os.time() end)
      if not marked and not team.agents.is_gone(id) then
        error("could not mark " .. rec.name .. " as closing, so nothing was closed", 0)
      end
      if not team.agents.is_gone(id) then
        local ok, err = team.agents.close(id)
        if not ok and not team.agents.absent(err) then
          team.registry.update(id, function(r) r.closing = nil end)
          error("could not close " .. rec.name .. ": " .. tostring(err), 0)
        end
      end
      team.registry.remove(id)
    end,
  }

  rex.bind("shift+cmd+a", "team_agents")
else
  rex.log("warn", "rex-team actions not loaded: " .. tostring(team))
end

return true
