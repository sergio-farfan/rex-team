-- rexteam.spawn: start one agent (or a plain program) as a child of a pane,
-- and keep the watcher running. Shared by the rex-team CLI (rex do) and the
-- palette actions in init.lua.
local util = require("rexteam.util")
local registry = require("rexteam.registry")
local agents = require("rexteam.agents")
local templates = require("rexteam.templates")

local M = {}

function M.name_of(block_id)
  local rec = registry.get(block_id)
  return rec and rec.name or ("p" .. util.short(block_id)), rec
end

local function leaves(node, out)
  if type(node) ~= "table" then
    return out
  end
  if node.block_id and type(node.rect) == "table" then
    out[#out + 1] = { id = node.block_id, w = node.rect[3] or 0, h = node.rect[4] or 0 }
  end
  if type(node.split) == "table" then
    leaves(node.split.before, out)
    leaves(node.split.after, out)
  end
  return out
end

-- Where the next pane goes: in the tab "agents <parent>", next to its
-- largest pane, split along that pane's longer side (a window is taken as
-- 1.6 times wider than tall), so ten children make a grid, not slivers.
local function placement(label, session_id)
  local view, err = rex.session.view({ session_id = session_id })
  if not view then
    util.fail("cannot read the session: " .. tostring(err))
  end
  for _, w in ipairs(view.windows or {}) do
    if w.label == label then
      local best, last, count = nil, nil, 0
      for _, layer in ipairs(w.layers or {}) do
        for _, b in ipairs(layer.blocks or {}) do
          last = b.block_id
          count = count + 1
        end
        for _, leaf in ipairs(leaves(layer.layout, {})) do
          if not best or leaf.w * leaf.h >= best.w * best.h then
            best = leaf
          end
        end
      end
      if best then
        return { anchor = best.id, direction = (best.w * 1.6 >= best.h) and "horizontal" or "vertical" }
      elseif last then
        return { anchor = last, direction = (count % 2 == 1) and "horizontal" or "vertical" }
      end
    end
  end
  return {}
end

-- Claude Code children start one at a time: started together, Rex's
-- SessionStart hook reported none of three (4 Dec 2026), and a child without
-- a resume record does not come back after a Rex restart. The lock is a
-- folder holding its owner's token and time. Only the owner removes it, and
-- the owner renews the time while it waits for the child; a lock whose time
-- is over two minutes old is taken as left behind by a launch that died.
local function lock_dir()
  return util.state_dir() .. "/launch.lock"
end

local function acquire()
  local lock = lock_dir()
  local mine = util.token()
  util.ensure_dir(util.state_dir())
  local t0, told = os.time(), os.time()
  local blind -- since when the lock has shown no readable owner
  while true do
    local r = rex.exec({ "mkdir", lock })
    if r and r.ok then
      local wrote, werr = util.write_file(lock .. "/owner", mine .. " " .. os.time())
      if not wrote then
        os.remove(lock)
        util.fail("the launch lock could not be written (" .. tostring(werr) .. ")")
      end
      return mine
    end
    local owner = util.read_file(lock .. "/owner")
    -- (a failed match gives no value at all in Rex's Lua, so it is never
    -- passed straight to tonumber)
    local stamp = owner and owner:match(" (%d+)%s*$") or nil
    local since = stamp and tonumber(stamp) or nil
    if since then
      blind = nil
    else
      blind = blind or os.time()
    end
    -- stale: its owner's time is over two minutes old, or it has shown no
    -- readable owner for 15 seconds (a new lock gets its owner at once)
    local stale = (since and os.time() - since > 120) or (not since and os.time() - blind > 15)
    if stale then
      -- remove it only if it is still the lock that was judged stale
      if util.read_file(lock .. "/owner") == owner then
        os.remove(lock .. "/owner")
        os.remove(lock)
      end
    elseif os.time() - t0 > 900 then
      util.fail("the launch queue did not free up in 15 minutes (" .. lock .. ")")
    else
      if os.time() - told >= 30 then
        told = os.time()
        util.warn("waiting for the launch queue (" .. (os.time() - t0) .. " s): Claude children start one at a time")
      end
      rex.sleep(1)
    end
  end
end

local function holds(mine)
  local owner = util.read_file(lock_dir() .. "/owner")
  return owner ~= nil and owner:sub(1, #mine + 1) == mine .. " "
end

-- The owner says it is still at work (a long wait must not look like a dead launch).
local function renew(mine)
  if holds(mine) then
    util.write_file(lock_dir() .. "/owner", mine .. " " .. os.time())
  end
end

local function release(mine)
  if holds(mine) then
    os.remove(lock_dir() .. "/owner")
    os.remove(lock_dir())
  end
end

-- The record Rex would use to start the pane's program again after a
-- restart (it marks that one "chosen"), and whether it is for the program
-- that was launched.
local function resume_record(block_id, program)
  local rr = agents.call("program_resume_records", block_id)
  for _, r in ipairs((rr and rr.records) or {}) do
    if r.chosen == true then
      return r, r.program == program
    end
  end
  return nil
end

-- The name is free and the parent is under its limit, as the registry stands now.
local function room(p, full)
  local live = 0
  for _, c in ipairs(registry.children(p.parent)) do
    if agents.status(c.block_id) ~= "gone" then
      live = live + 1
      if c.name == full or c.short_name == p.short_name then
        util.fail(c.name .. " already exists; pick another name or rex-team kill it first")
      end
    end
  end
  if live >= util.MAX_CHILDREN then
    util.fail("already " .. live .. " children (limit " .. util.MAX_CHILDREN .. "): rex-team kill the ones whose work is accepted")
  end
end

local function launch(p, full, parent_name, command, program, task, peers, queue, held)
  if queue then
    -- under the launch lock: look again, another launch may have registered meanwhile
    registry.refresh()
    room(p, full)
  end
  -- What the record says about the parent is read before the pane opens, so
  -- the record can be written straight after.
  local about = {
    server_instance = util.server_instance(),
    was_agent = agents.is_agent(p.parent) and true or false,
    conversation = agents.conversation(p.parent),
  }
  local options = { command = command, cwd = p.cwd, exit = { on_completion = false } } -- keep the pane: its last screen and exit status stay readable
  local layout = { block = { flavor = util.SHELL, label = full, options = options } }
  local res, err
  if p.here then
    res, err = rex.session.new_split({ session_id = p.session_id, anchor_id = p.parent, direction = "horizontal", side = "after", focus = false, layout = layout })
  else
    local where = placement("agents " .. parent_name, p.session_id)
    if where.anchor then
      res, err = rex.session.new_split({ session_id = p.session_id, anchor_id = where.anchor, direction = where.direction, side = "after", focus = false, layout = layout })
    else
      res, err = rex.session.new_window({ session_id = p.session_id, window_label = "agents " .. parent_name, focus = false, layout = layout })
    end
  end
  local block = res and res.block_ids and res.block_ids[1]
  if not block then
    util.fail("could not open the pane: " .. tostring(err))
  end
  agents.learn(block, p.session_id)
  local rec = {
    block_id = block,
    name = full,
    short_name = p.short_name,
    kind = p.kind,
    program = program,
    server_instance = about.server_instance,
    parent = p.parent,
    parent_name = parent_name,
    parent_session = p.session_id,
    parent_was_agent = about.was_agent,
    parent_conversation = about.conversation,
    session_id = p.session_id,
    cwd = p.cwd,
    task = task and task:sub(1, 200) or nil,
    peers = peers,
    outlive_parent = p.outlive_parent or nil,
    started_at = os.time(),
  }
  -- The record is written before anything else waits: the watcher and the
  -- child's own first report need it.
  local ok, perr = registry.put(rec)
  if not ok then
    -- never leave an agent nobody tracks
    local closed, cerr = agents.close(block)
    util.fail("the registry could not be written (" .. tostring(perr) .. "); the new pane " .. util.short(block)
      .. (closed and " was closed" or (" could not be closed either (" .. tostring(cerr) .. "): close it by hand")))
  end
  M.ensure_watcher()
  if queue then
    local budget = tonumber(os.getenv("REX_TEAM_RESUME_WAIT")) or 40
    local t0, found, same, at_prompt = os.time(), nil, false, false
    while not found and not at_prompt and os.time() - t0 < budget do
      found, same = resume_record(block, program)
      if not found then
        -- a child at a prompt or a dialog (folder trust) writes no record
        -- until that is answered: the queue does not wait for it
        at_prompt = agents.status(block) == "blocked"
        if not at_prompt then
          if held then
            renew(held)
          end
          rex.sleep(0.5)
        end
      end
    end
    local waited = os.time() - t0
    local note
    if at_prompt then
      note = "at a prompt"
      util.warn(full .. " is waiting on a prompt or a dialog (look with rex-team read " .. p.short_name .. ", ask the operator); it has no resume record yet, so until that is answered it will not come back by itself after a Rex restart")
    elseif not found then
      note = "none"
      util.warn("no resume record for " .. full .. " after " .. waited .. " s: it will not come back by itself after a Rex restart")
    elseif not same then
      note = "for another program (" .. tostring(found.program) .. ")"
      util.warn("the resume record Rex would use for " .. full .. " is " .. note .. ": it will not come back as " .. tostring(program) .. " after a Rex restart")
    elseif found.trusted ~= true then
      note = "untrusted" .. (found.untrusted_reason and (": " .. tostring(found.untrusted_reason)) or "")
      util.warn("Rex does not trust the resume record of " .. full .. " (" .. note .. "): after a restart Rex will ask before it starts it again")
    end
    rec = registry.update(block, function(r)
      r.resumable = found ~= nil and same and found.trusted == true
      r.resume_wait_s = waited
      r.resume_note = note
    end) or rec
  end
  return rec
end

-- p = { parent, session_id, kind, short_name, words (list), cwd, model,
--       effort, peers (list), here, dry_run, outlive_parent }
function M.spawn(p)
  if not p.kind or not p.short_name then
    util.usage("usage: spawn [options] <template> <name> <task...>, or spawn [options] cmd <name> -- <program...>")
  end
  if not p.short_name:match("^[%w_%-]+$") or #p.short_name > util.MAX_NAME then
    util.fail("a name may hold letters, digits, - and _ only, " .. util.MAX_NAME .. " at most")
  end
  if p.short_name == "parent" then
    util.fail('"parent" is not a name a child can have: send uses it for the parent')
  end
  if p.cwd and not util.exists(p.cwd) then
    util.fail("no such folder: " .. p.cwd)
  end
  local parent_name = M.name_of(p.parent)
  local full = parent_name .. "-" .. p.short_name
  room(p, full)

  local words, peers = p.words or {}, p.peers or {}
  for _, n in ipairs(peers) do
    if not n:match("^[%w_%-]+$") then
      util.fail("bad peer name: " .. n)
    end
  end
  local command, task
  if p.kind == "cmd" then
    command = words
    if #command == 0 then
      util.usage("cmd needs a program: spawn cmd <name> -- <program> [args]")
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
    local cmd = util.command()
    local tail = {
      "",
      "Your rex-team name is " .. full .. ". Your parent is " .. parent_name .. ".",
      "Report when done or stuck. One short line: " .. cmd .. ' send parent "<line>". Anything longer, or with quotes, backticks or $ signs: write it to a file and run ' .. cmd .. " send parent --file <path> (4000 bytes at most; longer content stays in a result file whose path you send).",
      'If send answers "queued", the parent is at a prompt and gets the message when that is answered: do not send it again.',
    }
    if #peers > 0 then
      local names = {}
      for _, n in ipairs(peers) do
        names[#names + 1] = parent_name .. "-" .. n
      end
      tail[#tail + 1] = "Your peers, whom you may message with " .. cmd .. ' send <name> "<text>": ' .. table.concat(names, ", ") .. "."
    end
    command[#command + 1] = (t.body or "") .. "\n" .. task .. "\n" .. table.concat(tail, "\n")
  end

  if p.dry_run then
    return { name = full, cwd = p.cwd, command = command, dry_run = true }
  end

  local at = (p.kind == "cmd") and 1 or templates.program_index(command)
  local program = command[at] and command[at]:match("([^/]+)$") or nil
  local queue = p.kind ~= "cmd"
    and util.in_script()
    and os.getenv("REX_TEAM_PARALLEL") ~= "1"
    and (program == "claude" or util.contains(util.split_list(os.getenv("REX_TEAM_QUEUE")), program))
  local held = queue and acquire() or nil
  local ok, rec = pcall(launch, p, full, parent_name, command, program, task, peers, queue, held)
  if held then
    release(held)
  end
  if not ok then
    error(rec, 0)
  end
  return rec
end

function M.watch_files()
  local dir = util.state_dir()
  return { owner = dir .. "/watch.owner", beat = dir .. "/watch.beat", pid = dir .. "/watch.pid", log = dir .. "/watch.log" }
end

-- Start the watcher (notes to parents, queued messages, children ending
-- with their parent) unless one is alive. Alive means it wrote its heartbeat
-- file in the last 20 seconds: no pid is trusted, so a pid reused after a
-- reboot cannot pass for a watcher. Several callers may start one at the
-- same moment; the watchers settle which one stays (see watch.lua).
function M.ensure_watcher()
  if os.getenv("REX_TEAM_NO_WATCH") == "1" then
    return false
  end
  local beat = tonumber(util.read_file(M.watch_files().beat) or "")
  if beat and os.time() - beat < 20 then
    return true
  end
  util.ensure_dir(util.state_dir())
  local lib = util.root() .. "/lua"
  local env = {
    REX_TEAM_STATE = util.state_dir(),
    REX_TEAM_EXTRA_AGENTS = os.getenv("REX_TEAM_EXTRA_AGENTS") or false,
    REX_TEAM_SWEEP_S = os.getenv("REX_TEAM_SWEEP_S") or false,
  }
  local h = rex.exec.start({ "rex", "do", lib .. "/watch.lua", "--all", "lib=" .. lib }, { detach = true, env = env, stdout = false, stderr = false })
  return h ~= nil
end

return M
