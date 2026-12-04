-- rexteam.spawn: start one agent (or a plain program) as a child of a pane.
-- Shared by the rex-team CLI (rex do) and the palette actions in init.lua.
local util = require("rexteam.util")
local registry = require("rexteam.registry")
local agents = require("rexteam.agents")
local templates = require("rexteam.templates")

local M = {}

function M.name_of(block_id)
  local rec = registry.get(block_id)
  return rec and rec.name or ("p" .. util.short(block_id)), rec
end

local function placement(label)
  local view, err = rex.session.view({})
  if not view then
    util.fail("cannot read the session: " .. tostring(err))
  end
  for _, w in ipairs(view.windows or {}) do
    if w.label == label then
      local blocks = {}
      for _, layer in ipairs(w.layers or {}) do
        for _, b in ipairs(layer.blocks or {}) do
          blocks[#blocks + 1] = b.block_id
        end
      end
      if #blocks > 0 then
        return { anchor = blocks[#blocks], count = #blocks }
      end
    end
  end
  return { count = 0 }
end

-- p = { parent, session_id, kind, short_name, words (list), cwd, model,
--       effort, peers (list), here, dry_run, outlive_parent }
function M.spawn(p)
  if not p.kind or not p.short_name then
    util.fail("usage: spawn [options] <template> <name> <task...>, or spawn [options] cmd <name> -- <program...>")
  end
  if not p.short_name:match("^[%w_%-]+$") then
    util.fail("name may hold letters, digits, - and _ only")
  end
  local parent_name = M.name_of(p.parent)
  local full = parent_name .. "-" .. p.short_name
  local live = 0
  for _, c in ipairs(registry.children(p.parent)) do
    if agents.status(c.block_id) ~= "gone" then
      live = live + 1
      if c.name == full then
        util.fail(full .. " already exists; pick another name or rex-team kill it first")
      end
    end
  end
  if live >= util.MAX_CHILDREN then
    util.fail("already " .. live .. " live agents (limit " .. util.MAX_CHILDREN .. ")")
  end

  local words, peers = p.words or {}, p.peers or {}
  local command, task
  if p.kind == "cmd" then
    command = words
    if #command == 0 then
      util.fail("cmd needs a program: spawn cmd <name> -- <program> [args]")
    end
  else
    task = table.concat(words, " ")
    if task == "" then
      util.fail("put the whole task in the launch (a message to a booting agent can be lost)")
    end
    local t, err = templates.load(p.kind)
    if not t then
      util.fail(err)
    end
    command = t.argv
    if p.model then
      templates.set_flag(command, "--model", p.model)
    end
    if p.effort then
      templates.set_flag(command, "--effort", p.effort)
    end
    local tail = {
      "",
      "Your rex-team name is " .. full .. ". Your parent is " .. parent_name .. ".",
      "Report with: ~/bin/rex/rex-team send parent '<report>' when done or stuck (long content in a file; send its path).",
    }
    if #peers > 0 then
      local names = {}
      for _, n in ipairs(peers) do
        names[#names + 1] = parent_name .. "-" .. n
      end
      tail[#tail + 1] = "Your peers, whom you may message with ~/bin/rex/rex-team send <name> '<text>': " .. table.concat(names, ", ") .. "."
    end
    command[#command + 1] = (t.body or "") .. "\n" .. task .. "\n" .. table.concat(tail, "\n")
  end

  if p.dry_run then
    return { name = full, cwd = p.cwd, command = command, dry_run = true }
  end

  local options = { command = command, cwd = p.cwd }
  if p.kind == "cmd" then
    options.exit = { on_completion = false } -- keep the pane so its exit status stays readable
  end
  local layout = { block = { flavor = util.SHELL, label = full, options = options } }
  local res, err
  local where = placement("agents " .. parent_name)
  if p.here then
    res, err = rex.session.new_split({ session_id = p.session_id, anchor_id = p.parent, direction = "horizontal", side = "after", focus = false, layout = layout })
  elseif where.anchor then
    local dir = (where.count % 2 == 1) and "horizontal" or "vertical"
    res, err = rex.session.new_split({ session_id = p.session_id, anchor_id = where.anchor, direction = dir, side = "after", focus = false, layout = layout })
  else
    res, err = rex.session.new_window({ session_id = p.session_id, window_label = "agents " .. parent_name, focus = false, layout = layout })
  end
  if not res then
    util.fail("could not open the pane: " .. tostring(err))
  end
  local rec = {
    block_id = res.block_ids[1],
    name = full,
    short_name = p.short_name,
    kind = p.kind,
    parent = p.parent,
    parent_name = parent_name,
    session_id = p.session_id,
    cwd = p.cwd,
    task = task and task:sub(1, 200) or nil,
    peers = peers,
    outlive_parent = p.outlive_parent or nil,
    started_at = os.time(),
  }
  local ok, perr = registry.put(rec)
  if not ok then
    util.fail("pane opened but the registry write failed: " .. tostring(perr))
  end
  M.ensure_watcher()
  return rec
end

-- Start the watcher (notes to parents, children ending with their parent)
-- unless one is already running. It is a detached "rex do" script.
function M.ensure_watcher()
  if os.getenv("REX_TEAM_NO_WATCH") == "1" then
    return
  end
  local lock = util.state_dir() .. "/watch.lock"
  for _ = 1, 2 do
    local r = rex.exec({ "mkdir", lock }) -- atomic: only one caller wins
    if r and r.ok then
      local script = util.home() .. "/bin/rex/lua/watch.lua"
      local env = { REX_TEAM_STATE = util.state_dir(), REX_TEAM_EXTRA_AGENTS = os.getenv("REX_TEAM_EXTRA_AGENTS") or false }
      local h = rex.exec.start({ "rex", "do", script, "--all", "lib=" .. util.home() .. "/bin/rex/lua" }, { detach = true, env = env, stdout = false, stderr = false })
      if h then
        util.write_file(lock .. "/pid", tostring(h.pid))
      end
      return
    end
    local pid = util.read_file(lock .. "/pid")
    pid = pid and pid:match("%d+")
    local alive = pid and rex.exec({ "kill", "-0", pid })
    if alive and alive.ok then
      return
    end
    os.remove(lock .. "/pid") -- a dead watcher left its lock: clear it and try once more
    os.remove(lock)
  end
end

return M
