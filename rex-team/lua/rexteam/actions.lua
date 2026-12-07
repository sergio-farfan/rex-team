-- ==============================================================================
--  Title        : rexteam.actions - palette actions
--  File         : rex-team/lua/rexteam/actions.lua
--  Description  : Start, go to and close an agent from the Rex palette or a key,
--                 and the action behind the operator's confirmation
--                 (team_confirm). Loaded by init.lua.
--  Author       : Sergio Farfan <sergio.farfan@gmail.com>
--  Version      : 0.6.0
--  Created      : 2026-12-03
--  Updated      : 2026-12-06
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
-- checks its caller. Start and close always show their pickers: no argument
-- skips them.
--
-- team_confirm asks the operator a question for the rex-team command
-- (adopt --force only) and only reads, asks and answers: the command does
-- the step itself, after checking again. There is no action that allows typing
-- into a program that reports no state to Rex: that is refused, always.
-- It runs in the Rex server, whose Lua (0.1.0-preview.25) differs from Lua
-- 5.1 in two ways (README): state shared between calls lives in a table that
-- is made once and changed in place, and a string.match result is assigned
-- to a local before it is used. rex.ui.pick is called directly in the run
-- function, never under pcall or from a helper.
--
-- The run functions are also in M.run, so the unit tests can drive them.
local M = { run = {} }

local ok_team, team = pcall(function()
  return {
    util = require("rexteam.util"),
    registry = require("rexteam.registry"),
    agents = require("rexteam.agents"),
    templates = require("rexteam.templates"),
    spawn = require("rexteam.spawn"),
    confirm = require("rexteam.confirm"),
  }
end)

if ok_team then
  -- Every action's run function is kept in M.run as well (for the unit tests).
  local function define(spec)
    M.run[spec.name] = spec.run
    rex.action(spec)
  end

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

  define{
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

  define{
    name = "team_spawn",
    title = "Agents: Start Agent…",
    category = "Agents",
    keywords = "rex-team spawn helper reviewer implementer",
    description = "Start a rex-team agent from a template as a child of this pane.",
    args = {},
    run = function(ctx)
      by_hand(ctx)
      team.agents.learn(ctx.block_id, ctx.session_id)
      team.registry.refresh()
      local items = {}
      for _, t in ipairs(team.templates.list()) do
        items[#items + 1] = { id = t.name, title = t.name, subtitle = t.description, icon = "person" }
      end
      local tpl = rex.ui.pick{ title = "Template", items = items }
      if type(tpl) ~= "string" then return end
      local name = rex.ui.input{ title = "Agent name", placeholder = "rev-login" }
      if type(name) ~= "string" or name == "" then return end
      local task = rex.ui.input{ title = "Task for " .. name, confirm = "Start agent" }
      if type(task) ~= "string" or task == "" then return end
      local cwd
      local p = team.agents.call("pwd", ctx.block_id)
      if p and type(p.pwd) == "string" then
        cwd = team.util.percent_decode((p.pwd:gsub("^file://[^/]*", "")))
      end
      local rec = team.spawn.spawn{ parent = ctx.block_id, session_id = ctx.session_id, kind = tpl, short_name = name, words = { task }, cwd = cwd }
      return { name = rec.name, block_id = rec.block_id }
    end,
  }

  define{
    name = "team_kill",
    title = "Agents: Close Agent…",
    category = "Agents",
    description = "Pick one of this pane's rex-team agents and close its pane.",
    args = {},
    run = function(ctx)
      by_hand(ctx)
      local items = child_items(ctx)
      if #items == 0 then
        error("no rex-team agents started from this pane", 0)
      end
      local id = rex.ui.pick{ title = "Close which agent?", items = items, confirm = "Close" }
      if type(id) ~= "string" then return end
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

  local function is_block(v)
    if type(v) ~= "string" then
      return false
    end
    local m = v:match("^block:[%x%-]+$")
    return m ~= nil
  end

  local function ids_of(list)
    local out = {}
    for _, rec in ipairs(list) do
      out[#out + 1] = rec.block_id
    end
    table.sort(out)
    return out
  end

  local function names_of(list)
    local out = {}
    for _, rec in ipairs(list) do
      out[#out + 1] = rec.name
    end
    return out
  end

  local function refuse(why)
    return { granted = false, why = why }
  end

  -- Every pane the registry knows (children and their parents) and the
  -- panes of the question: the set a label must be told apart in.
  local function known_panes(extra)
    local out = {}
    for _, rec in ipairs(team.registry.all()) do
      out[#out + 1] = rec.block_id
      out[#out + 1] = rec.parent
    end
    for _, id in ipairs(extra) do
      out[#out + 1] = id
    end
    return out
  end

  local function is_session(v)
    if type(v) ~= "string" then
      return false
    end
    local m = v:match("^session:[%x%-]+$")
    return m ~= nil
  end

  define{
    name = "team_confirm",
    title = "Agents: Confirm (asked by the rex-team command)",
    category = "Agents",
    description = "Asks the operator to confirm adopt --force for the rex-team command. Run by that command, not from the palette.",
    args = { kind = "string", old = "string?", new = "string?", nonce = "string", state = "string", session = "string?" },
    run = function(ctx, args)
      -- No check of ctx.origin: the click in the Rex app is the check.
      ctx = type(ctx) == "table" and ctx or {}
      args = type(args) == "table" and args or {}
      local kind, nonce = args.kind, args.nonce
      if kind ~= "adopt" then
        return refuse("args")
      end
      if type(nonce) ~= "string" or #nonce < 16 or #nonce > 80 then
        return refuse("args")
      end
      local nonce_ok = nonce:match("^[%w%-]+$")
      if not nonce_ok then
        return refuse("args")
      end
      if not (is_block(args.old) and is_block(args.new) and args.old ~= args.new) then
        return refuse("args")
      end
      if args.session ~= nil and not is_session(args.session) then
        return refuse("args")
      end
      -- A question about another state folder would describe another registry.
      if type(args.state) ~= "string" or args.state ~= team.util.state_dir() then
        return refuse("state")
      end
      team.registry.refresh()
      local old, new = args.old, args.new
      local kids = team.registry.adoptable(old, new)
      if #kids == 0 then
        return refuse("no_children")
      end
      -- the caller's session, sent by the command, only when the registry
      -- has not given one; it is kept only when the pane can be read with
      -- it (a wrong one is forgotten again, so that the next request with
      -- the right one is not refused)
      local learned = false
      if not team.agents.session(new) and args.session then
        team.agents.learn(new, args.session)
        learned = true
      end
      local st = team.agents.status(new)
      if st == "gone" or st == "unknown" then
        if learned then
          team.agents.forget(new)
        end
        return refuse("pane")
      end
      local shown = ids_of(kids)
      local id, pwhy = rex.ui.pick{
        title = team.confirm.title("adopt", {
          count = #kids,
          old = team.confirm.label(old, known_panes({ old, new })),
          new = team.confirm.label(new, known_panes({ old, new })),
        }),
        items = team.confirm.items("adopt", names_of(kids)),
        timeout = team.confirm.TIMEOUT,
      }
      local yes, reason = team.confirm.answer(id, pwhy)
      if not yes then
        return refuse(reason)
      end
      team.registry.refresh()
      -- read again: the same children, and the new pane still readable
      if not team.confirm.same_set(ids_of(team.registry.adoptable(old, new)), shown) then
        return refuse("changed")
      end
      local st2 = team.agents.status(new)
      if st2 == "gone" or st2 == "unknown" then
        return refuse("changed")
      end
      return { granted = true, kind = "adopt", old = old, new = new, nonce = nonce, kids = shown }
    end,
  }

  rex.bind("shift+cmd+a", "team_agents")
else
  rex.log("warn", "rex-team actions not loaded: " .. tostring(team))
end

return M
