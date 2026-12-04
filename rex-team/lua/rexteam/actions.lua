-- rexteam.actions: palette actions for init.lua. Load from init.lua with:
--   package.path = os.getenv("HOME") .. "/bin/rex/lua/?.lua;" .. package.path
--   require("rexteam.actions")
-- Code lives in ~/bin/rex (repo ~/projects/git/rex-team). Each action also
-- takes its answers as arguments, so it runs without the palette (rex do).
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
  local function child_items(parent)
    local items = {}
    for _, rec in ipairs(team.registry.children(parent)) do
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
      local items = child_items(ctx.block_id)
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
        cwd = p and p.pwd and p.pwd:gsub("^file://[^/]*", "") or nil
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
      local id = args.block_id or rex.ui.pick{ title = "Close which agent?", items = child_items(ctx.block_id), confirm = "Close" }
      if id == nil then return end
      local rec = team.registry.get(id)
      if not rec or rec.parent ~= ctx.block_id then
        error("not an agent of this pane", 0)
      end
      team.registry.remove(id)
      rex.call("block.close", { block_id = id, session_id = rec.session_id })
    end,
  }

  rex.bind("shift+cmd+a", "team_agents")
else
  rex.log("warn", "rex-team actions not loaded: " .. tostring(team))
end

return true
