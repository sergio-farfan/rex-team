-- rex-team watcher: a long-running "rex do --all" script, started by spawn.
-- Notes a parent when its child is blocked, in error, or ends; closes a
-- parent's children when the parent's pane closes (unless --outlive-parent).
package.path = rex.args.lib .. "/?.lua;" .. package.path

local util = require("rexteam.util")
local registry = require("rexteam.registry")
local agents = require("rexteam.agents")

local lock = util.state_dir() .. "/watch.lock"
local last = {}   -- block_id -> last state noted, so a state is noted once
local idle_since = nil

local function note(rec, kind, text)
  local parent = rec.parent
  if not parent or agents.status(parent) == "gone" then
    return
  end
  local ok = agents.is_agent(parent)
  if not ok then
    return
  end
  local body = string.format('<rex-team note="%s" child="%s">\n%s\n</rex-team>', kind, rec.name, text)
  agents.deliver(parent, body)
end

rex.on("terminal.program_status_changed", function(ctx, ev)
  local rec = ctx.block_id and registry.get(ctx.block_id)
  if not rec or (ev.record and ev.record.id) then
    return
  end
  local state = ev.record and ev.record.state
  if not state or state == last[ctx.block_id] then
    return
  end
  last[ctx.block_id] = state
  if state == "blocked" or state == "error" then
    local why = ev.record.kind and (" (" .. tostring(ev.record.kind):gsub("[^%w_]", "") .. ")") or ""
    note(rec, state, rec.name .. " is " .. state .. why .. ". Look with: ~/bin/rex/rex-team read " .. rec.short_name .. " --lines 40")
  end
end)

rex.on("terminal.child_exited", function(ctx, ev)
  local rec = ctx.block_id and registry.get(ctx.block_id)
  if rec then
    last[ctx.block_id] = "ended"
    note(rec, "ended", rec.name .. " ended (exit " .. tostring(ev.exit_code) .. "). Read it with: ~/bin/rex/rex-team read " .. rec.short_name)
  end
end)

rex.on("block_closed", function(ctx, ev)
  local id = ev.block_id
  if not id then
    return
  end
  local rec = registry.get(id)
  if rec then
    if last[id] ~= "ended" then
      note(rec, "closed", rec.name .. "'s pane was closed.")
    end
    registry.remove(id)
  end
  -- Children end with their parent.
  for _, child in ipairs(registry.children(id)) do
    if not child.outlive_parent then
      registry.remove(child.block_id)
      rex.call("block.close", { block_id = child.block_id, session_id = child.session_id })
    end
  end
end)

-- Leave when no agent has been registered for ten minutes.
rex.every(60, function()
  if #registry.all() > 0 then
    idle_since = nil
    return
  end
  idle_since = idle_since or os.time()
  if os.time() - idle_since >= 600 then
    os.remove(lock .. "/pid")
    os.remove(lock)
    rex.stop(0)
  end
end)
