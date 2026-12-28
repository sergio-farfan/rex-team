-- ==============================================================================
--  Title        : rexteam.spawn - start an agent or a program as a child
--  File         : rex-team/lua/rexteam/spawn.lua
--  Description  : Starts one child of a pane from a template or a command line,
--                 with the launch queue and the hook settings file. Shared by the
--                 rex-team command and the palette actions.
--  Author       : Sergio Farfan <sergio.farfan@gmail.com>
--  Version      : 0.10.0
--  Created      : 2026-12-03
--  Updated      : 2026-12-28
--  License      : MIT (see LICENSE)
--  Repository   : https://github.com/sergio-farfan/rex-team
--  Runtime      : Lua 5.1: "rex do" scripts, and init.lua for the palette actions
-- ==============================================================================
-- rexteam.spawn: start one agent (or a plain program) as a child of a pane,
-- and keep the watcher running. Shared by the rex-team CLI (rex do) and the
-- palette actions in init.lua.
local util = require("rexteam.util")
local registry = require("rexteam.registry")
local agents = require("rexteam.agents")
local templates = require("rexteam.templates")
local inbox = require("rexteam.inbox")
local tabs = require("rexteam.tabs")

local M = {}

-- The Claude Code hook entries that give a session the inbox: one waiter
-- started when the session starts and when a turn ends, and with rearm one
-- more after each tool call, so that a second message in the same turn also
-- arrives at the next tool call. As a table for a settings file.
function M.hook_settings(rearm)
  local hook = "'" .. (util.root() .. "/hooks/inbox-hook"):gsub("'", "'\\''") .. "'"
  local function entry(cmd)
    -- the waiter lives as long as the session: the time limit is 30 days
    return { { hooks = { { type = "command", command = cmd, asyncRewake = true, timeout = 2592000 } } } }
  end
  local hooks = { SessionStart = entry(hook), Stop = entry(hook) }
  if rearm then
    hooks.PostToolUse = entry(hook .. " rearm")
  end
  return { hooks = hooks }
end

-- Adler-32 of a text as 8 hex digits.
local function adler32(s)
  local a, b = 1, 0
  for i = 1, #s do
    a = (a + s:byte(i)) % 65521
    b = (b + a) % 65521
  end
  return string.format("%04x%04x", b, a)
end

-- x XOR y for two numbers from 0 to 255 (Lua 5.1 has no bit operators).
local function xor8(x, y)
  local r, bit = 0, 1
  for _ = 1, 8 do
    local xb, yb = x % 2, y % 2
    if xb ~= yb then
      r = r + bit
    end
    x, y, bit = (x - xb) / 2, (y - yb) / 2, bit * 2
  end
  return r
end

-- FNV-1a 32 of a text as 8 hex digits. Lua's numbers are doubles, so the
-- multiplication by the prime (16777619 = 256 * 65536 + 403) modulo 2^32 is
-- done in two 16-bit halves, where every product stays exact.
local function fnv1a32(s)
  local h = 2166136261
  for i = 1, #s do
    local low = h % 256
    h = h - low + xor8(low, s:byte(i))
    local hi, lo = math.floor(h / 65536), h % 65536
    h = (lo * 403 + ((hi * 403 + lo * 256) % 65536) * 65536) % 4294967296
  end
  return string.format("%04x%04x", math.floor(h / 65536), h % 65536)
end
M.adler32, M.fnv1a32 = adler32, fnv1a32

-- The text of the settings file for a copy of rex-team installed at root.
-- It is built here, not by the JSON encoder, so that it is the same text
-- every time.
function M.hooks_text(root)
  local hook = "'" .. (root .. "/hooks/inbox-hook"):gsub("'", "'\\''") .. "'"
  -- the child hook (hooks/helper_hook.py): API errors and usage-limit waits, to the parent and to ls/wait
  local helper = "python3 -I -B '" .. (root .. "/hooks/helper_hook.py"):gsub("'", "'\\''") .. "'"
  local function entry(cmd)
    return '[{"hooks": [{"type": "command", "command": ' .. rex.json.encode(cmd) .. ', "asyncRewake": true, "timeout": 2592000}]}]'
  end
  local function quick(cmd, matcher)
    return '[{' .. (matcher and ('"matcher": ' .. rex.json.encode(matcher) .. ', ') or "") .. '"hooks": [{"type": "command", "command": ' .. rex.json.encode(cmd) .. ', "timeout": 30, "async": true}]}]'
  end
  return '{"hooks": {\n  "SessionStart": ' .. entry(hook) .. ',\n  "Stop": ' .. entry(hook):sub(1, -2) .. ", " .. quick(helper):sub(2) .. ',\n  "PostToolUse": ' .. entry(hook .. " rearm")
    .. ',\n  "StopFailure": ' .. quick(helper)
    .. ',\n  "Notification": ' .. quick(helper, "quota_auto_resume_fired|quota_auto_resume_stale|quota_auto_resume_disabled")
    .. '\n}}\n'
end

-- The file name for that text: hooks-<adler32>-<fnv1a32>-<length in bytes>.json.
-- Two texts that differ only in the install path can share one checksum
-- (/tmp/aca and /tmp/bab do for Adler-32), not all three.
function M.hooks_name(text)
  return "hooks-" .. adler32(text) .. "-" .. fnv1a32(text) .. "-" .. #text .. ".json"
end

-- The state folder as an absolute path: a relative one is where the
-- wrapper found it (rex.args.state_real), else under the command's folder
-- (rex.args.cwd). nil when neither is known.
local function absolute_state()
  local st = util.state_dir()
  if st:sub(1, 1) == "/" then
    return st
  end
  local real = rex.args and rex.args.state_real
  if type(real) == "string" and real:sub(1, 1) == "/" then
    return real
  end
  local cwd = rex.args and rex.args.cwd
  if type(cwd) == "string" and cwd:sub(1, 1) == "/" then
    return cwd .. "/" .. st:gsub("^%./", "")
  end
  return nil
end

-- The settings file a Claude Code child is started with (claude --settings
-- <file>): the hook entries with rearm. The user's own settings are not
-- changed. It is a file because a terminal only has to accept a resume
-- report of 2048 bytes (Program Resume, "Limits"): with the entries inline, two real
-- children had no resume record (4 Dec 2026). The file has a folder of its
-- own, <state>/claude/, apart from the messages; it is named after its
-- content (two checksums and the length), so another installed copy
-- (another hook path) writes another file; and every launch compares it
-- with what it should hold before it is used: a file that differs is
-- written again, with a warning. The path is always absolute (the child
-- may start in another folder). Returns the path, or nil when the inbox is
-- switched off or the hook is not there, or nil and why it could not be
-- written. dry: nothing is written.
function M.hooks_file(dry)
  if inbox.off() or not util.exists(util.root() .. "/hooks/inbox-hook") then
    return nil
  end
  local text = M.hooks_text(util.root())
  local st = absolute_state()
  if not st then
    return nil, "the state folder " .. util.state_dir() .. " is not an absolute path and the folder it is in is not known"
  end
  local dir = st .. "/claude"
  local path = dir .. "/" .. M.hooks_name(text)
  if not dry then
    local old = util.read_file(path)
    if old ~= text then
      local existed = old ~= nil or util.present(path) ~= false
      local ok, err = util.ensure_dir(dir)
      if ok then
        ok, err = util.write_file(path, text)
      end
      if not ok then
        return nil, tostring(err)
      end
      if existed then
        util.warn("the hook settings file " .. path .. " did not hold what it should and was written again")
      end
    end
  end
  return path
end

-- What the child hook (hooks/helper_hook.py) recorded for a pane:
-- { kind = "limit" | "stopped", detail, at }, or nil. "limit": the child waits
-- for a usage limit (detail: the reset time); "stopped": its turn ended on an
-- API error (detail: the error type) or a usage-limit wait that did not
-- continue. The hook clears the file when the next turn ends.
M.LIMIT_MAX_AGE = 26 * 3600 -- a usage-limit wait is over within a day; an older record is stale
function M.helper_state(block_id)
  local key = tostring(block_id or ""):match("^block:([%x%-]+)$")
  if not key then
    return nil
  end
  local text = util.read_file(util.state_dir() .. "/helper/" .. key .. ".json")
  if not text then
    return nil
  end
  local ok, rec = pcall(rex.json.decode, text)
  if not ok or type(rec) ~= "table" or (rec.kind ~= "limit" and rec.kind ~= "stopped") then
    return nil
  end
  if rec.kind == "limit" and (type(rec.at) ~= "number" or os.time() - rec.at > M.LIMIT_MAX_AGE) then
    return nil -- no time, or older than any limit wait: it must not hide the pane's own state for ever
  end
  rec.detail = tostring(rec.detail or ""):gsub("[^%w%s%.:,_%-%+/]", "")
  return rec
end

-- A pane record's time (updated_at: an ISO 8601 text, or a number) as epoch
-- seconds, or nil when it cannot be read.
local function epoch(v)
  if type(v) == "number" then
    return v > 1e11 and v / 1000 or v
  end
  local y, mo, d, h, mi, sec, rest = tostring(v or ""):match("^(%d%d%d%d)%-(%d%d)%-(%d%d)[T ](%d%d):(%d%d):(%d%d)(.*)$")
  if not y then
    return nil
  end
  y, mo, d = tonumber(y), tonumber(mo), tonumber(d)
  local yy = mo <= 2 and y - 1 or y
  local era = math.floor(yy / 400)
  local yoe = yy - era * 400
  local doy = math.floor((153 * (mo + (mo > 2 and -3 or 9)) + 2) / 5) + d - 1
  local doe = yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy
  local t = (era * 146097 + doe - 719468) * 86400 + tonumber(h) * 3600 + tonumber(mi) * 60 + tonumber(sec)
  local sign, oh, om = rest:match("([%+%-])(%d%d):?(%d%d)$")
  if sign then
    t = t - (sign == "+" and 1 or -1) * (tonumber(oh) * 3600 + tonumber(om) * 60)
  end
  return t
end

M.STOP_SLACK = 2 -- seconds: the pane's own error event just before the hook writes its record is the same stop

-- Is the pane's blocked or error event newer than the stopped record? Then a
-- new event (a permission prompt in the turn after a follow-up) has happened
-- since, and the record no longer describes the pane. A time that cannot be
-- read counts as not newer (the record keeps its say, as before).
local function pane_newer(help, srec)
  local pane, at = epoch(srec and srec.updated_at), tonumber(help and help.at)
  return pane ~= nil and at ~= nil and pane > at + M.STOP_SLACK
end

-- How ls and wait show a recorded state (helper_state), given the pane's own
-- reported state and its status record (srec): "waiting", text for a usage
-- limit (wait goes on); "blocked", "stopped: <error>" for an API error that
-- ended the turn (wait returns 4 and names it), unless the child works again
-- ("working") or the pane reports a blocked or error event newer than the
-- record; nil for neither. A pane that is blocked or in error, or gone, wins
-- over a limit record: the record says the child waits, the pane says it waits
-- for a person.
function M.helper_effect(help, state, srec)
  if not help then
    return nil
  end
  if help.kind == "limit" then
    if state == "blocked" or state == "error" or state == "gone" then
      return nil
    end
    local d = help.detail or ""
    return "waiting", "waiting for a usage limit" .. ((d ~= "" and d ~= "unknown") and (" (resets " .. d .. ")") or "")
  elseif help.kind == "stopped" and state ~= "working" then
    if (state == "blocked" or state == "error") and pane_newer(help, srec) then
      return nil -- a newer event: the pane's own state decides
    end
    return "blocked", "stopped: " .. ((help.detail or "") ~= "" and help.detail or "error")
  end
  return nil
end

-- Does the child's own hook already tell the parent about this pane state, so
-- the watcher stays silent? An API error or a failed limit wait (kind
-- "stopped") is told by the hook when the pane is blocked or in error with no
-- newer event than the record; a newer one (a permission prompt after a
-- follow-up) is noted. A usage-limit record is not told: a blocked or error
-- pane is the operator's case (helper_effect), and the watcher says so.
function M.watcher_silent(help, state, srec)
  if help == nil or help.kind ~= "stopped" then
    return false
  end
  if state ~= "blocked" and state ~= "error" then
    return false
  end
  return not pane_newer(help, srec)
end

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
-- False when the lock is no longer this launch's (another launch took it
-- as stale) or its time could not be written.
local function renew(mine)
  if not holds(mine) then
    return false
  end
  return util.write_file(lock_dir() .. "/owner", mine .. " " .. os.time()) == true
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
M.resume_record = resume_record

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
  local on_board = p.with_board ~= nil and p.with_board() or nil
  -- What the record says about the parent is read before the pane opens, so
  -- the record can be written straight after.
  local about = {
    server_instance = util.server_instance(),
    was_agent = agents.is_agent(p.parent) and true or false,
    conversation = agents.conversation(p.parent),
    -- who hears about this child if its parent closes while no watcher runs
    grandparent = (registry.get(p.parent) or {}).parent,
  }
  local options = { command = command, cwd = p.cwd, exit = { on_completion = false } } -- keep the pane: its last screen and exit status stay readable
  local layout = { block = { flavor = util.SHELL, label = full, options = options } }
  local res, err
  local mode = p.here and "here" or p.layout
  if mode == "here" then
    res, err = rex.session.new_split({ session_id = p.session_id, anchor_id = p.parent, direction = "horizontal", side = "after", focus = false, layout = layout })
  elseif mode == "tabs" then
    -- a tab of its own, labelled as the last child for now (arrange() below
    -- fixes the glyphs of all of them once the record is written), placed
    -- right after the parent's tab and its older siblings' tabs
    local view = rex.session.view({ session_id = p.session_id })
    local before = view and tabs.before_for_new(view, p.parent, tabs.descendants(p.parent))
    res, err = rex.session.new_window({ session_id = p.session_id, window_label = tabs.label(1, 1, p.short_name, tabs.depth(p.parent)), focus = false, layout = layout })
    if res and res.window_id and before ~= false and view then
      local moved, merr = rex.session.move_window({ session_id = p.session_id, window_id = res.window_id, before_window_id = before })
      if not moved then
        util.warn("the tab of " .. full .. " stays at the end of the tabs: it could not be moved next to its parent (" .. tostring(merr) .. ")")
      end
    end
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
    layout = mode,
    grandparent = about.grandparent,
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
    board = on_board or nil,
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
  if mode == "tabs" then
    local ok2, n, aerr = pcall(tabs.arrange, p.session_id, p.parent)
    if not ok2 or n == nil then
      util.warn("the tree labels of the children's tabs could not be set (" .. tostring(ok2 and aerr or n) .. ")")
    end
  end
  if not M.tend_watcher() and os.getenv("REX_TEAM_NO_WATCH") ~= "1" then
    util.warn("the watcher could not be started: no notes about " .. full .. " until a rex-team command starts it (rex-team ls does)")
  end
  if queue then
    local budget = tonumber(os.getenv("REX_TEAM_RESUME_WAIT")) or 40
    local t0, found, same, at_prompt, lost = os.time(), nil, false, false, false
    while not found and not at_prompt and not lost and os.time() - t0 < budget do
      found, same = resume_record(block, program)
      if not found then
        -- a child at a prompt or a dialog (folder trust) writes no record
        -- until that is answered: the queue does not wait for it
        at_prompt = agents.status(block) == "blocked"
        if not at_prompt then
          -- without the lock this launch must not hold up the queue, and
          -- another Claude child may be starting beside this one
          lost = held ~= nil and not renew(held)
          if not lost then
            rex.sleep(0.5)
          end
        end
      end
    end
    local waited = os.time() - t0
    local note
    if at_prompt then
      note = "at a prompt"
      util.warn(full .. " is waiting on a prompt or a dialog (look with rex-team read " .. p.short_name .. ", ask the operator); it has no resume record yet, so until that is answered it will not come back by itself after a Rex restart")
    elseif lost then
      note = "the launch queue was lost"
      util.warn("another launch took the launch queue while " .. full .. " was starting, so its resume record was not waited for: rex-team ls --json shows whether it is resumable")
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

-- The shared board of a team: a separate program (agent-wall). "invite" opens the parent's board if there is none and
-- prints the sentences a child's task needs. Switched on with the word "on" in ~/.config/rex-team/board. A template with
-- "review" in its name is left out unless --board is given: on the board reviewers would read each other's findings.
function M.board_wanted(p)
  if p.kind == "cmd" or p.board == false or not util.in_script() then
    return false -- a palette action runs in the server, where the board could not tell whose child it is
  end
  if p.board then
    return true
  end
  local word = (util.read_file(util.home() .. "/.config/rex-team/board") or ""):match("^%s*(%S*)")
  return word == "on" and not p.kind:lower():find("review", 1, true)
end

-- The sentences, or nil when there is no board to be had: a note then, never a reason not to start the child.
local function invitation(dry_run)
  local program = os.getenv("REX_TEAM_BOARD_CMD") or (util.home() .. "/.local/share/agent-wall/agent-wall")
  local words = { program, "invite" }
  if dry_run then
    words[3] = "--dry-run"
  end
  local r = rex.exec(words, { timeout = 30 }) -- seconds; the launch queue waits meanwhile
  local said = r and r.stderr or ""
  if said ~= "" then
    io.stderr:write(said) -- as the program words it: who is on which board, or why there is none
  end
  if not r or not r.ok or (r.stdout or "") == "" then
    util.warn("this child starts without the board")
    return nil
  end
  return (r.stdout:gsub("%s+$", ""))
end

-- p = { parent, session_id, kind, short_name, words (list), cwd, model,
--       effort, profile, peers (list), here, dry_run, outlive_parent, board (true, false or nil) }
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
  if not p.here then
    local mode, merr = tabs.mode()
    if not mode then
      util.fail(merr)
    end
    p.layout = mode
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
  if p.profile and p.kind == "cmd" then
    util.fail("--profile is for agent templates (it sets a Claude Code child's environment), not for cmd")
  end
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
    if p.profile then
      local pr, perr = templates.load_profile(p.profile)
      if not pr then
        util.fail(perr)
      end
      local pg = command[templates.program_index(command)] or ""
      if pg:match("([^/]+)$") ~= "claude" then
        util.fail("--profile sets a Claude Code child's environment; the template " .. p.kind .. " runs " .. pg)
      end
      if not pr.model and not p.model then
        util.fail("profile " .. p.profile .. " sets no ANTHROPIC_MODEL; pass --model")
      end
      templates.apply_profile(command, pr, p.model ~= nil, p.effort ~= nil)
    end
    -- a Claude Code child takes messages through the inbox hook, given for this launch only
    local prog = command[templates.program_index(command)] or ""
    if prog:match("([^/]+)$") == "claude" then
      if util.contains(command, "--settings") then
        if not inbox.off() then
          util.warn("the template " .. p.kind .. " has its own --settings, so the inbox hook is not added: messages for " .. full .. ' are typed unless those settings hold the entries that "rex-team hooks --rearm" prints')
        end
      else
        local file, err = M.hooks_file(p.dry_run)
        if file then
          templates.set_flag(command, "--settings", file)
        elseif err then
          util.warn("the inbox hook settings could not be written (" .. err .. "): " .. full .. " is started without the hook, so messages for it are typed")
        end
      end
    end
    local cmd = util.command()
    local tail = {
      "",
      "Your rex-team name is " .. full .. ". Your parent is " .. parent_name .. ".",
      "Report when done or stuck. One short line: " .. cmd .. ' send parent "<line>". Anything longer, or with quotes, backticks or $ signs: write it to a file and run ' .. cmd .. " send parent --file <path> (4000 bytes at most; longer content stays in a result file whose path you send).",
      'If send answers "queued", the parent is at a prompt or in the middle of a turn and gets the message afterwards: do not send it again.',
    }
    if #peers > 0 then
      local names = {}
      for _, n in ipairs(peers) do
        names[#names + 1] = parent_name .. "-" .. n
      end
      tail[#tail + 1] = "Your peers, whom you may message with " .. cmd .. ' send <name> "<text>": ' .. table.concat(names, ", ") .. "."
    end
    local work, text = (t.body or "") .. "\n" .. task, table.concat(tail, "\n")
    if M.board_wanted(p) then
      -- asked for by the launch itself, once nothing can refuse it any more
      p.with_board = function()
        local said = invitation(p.dry_run)
        if said then
          command[#command] = work .. "\n" .. said .. "\n" .. text
        end
        return said ~= nil
      end
    end
    command[#command + 1] = work .. "\n" .. text
  end

  if p.dry_run then
    if p.with_board then
      p.with_board()
    end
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
  if p.profile then
    -- Rex resumes a Claude child from Claude Code's own record (claude --resume <id>),
    -- which does not carry the env words the profile added
    util.warn(full .. " runs with profile " .. p.profile .. ": after a Rex restart it would come back without that environment (on Claude Code's default API); close it with rex-team kill instead of letting it resume")
  end
  return rec
end

function M.watch_files()
  local dir = util.state_dir()
  return { owner = dir .. "/watch.owner", beat = dir .. "/watch.beat", pid = dir .. "/watch.pid", log = dir .. "/watch.log", version = dir .. "/watch.version" }
end

-- Is the watcher in service one of this version? Pure reads: true only when
-- its heartbeat is fresh (written in the last 20 seconds), watch.version's
-- first word is this version and its second word is exactly the token in
-- watch.owner. A watcher of an older version (which runs the code and the
-- environment it was started with) writes no watch.version, or another one.
function M.watcher_current()
  local f = M.watch_files()
  local beat = tonumber(util.read_file(f.beat) or "")
  if not beat or os.time() - beat >= 20 then
    return false
  end
  local ver = util.read_file(f.version) or ""
  local v, tok = ver:match("^(%S+) (%S+)%s*$")
  local owner = util.read_file(f.owner)
  return v ~= nil and v == util.VERSION and tok == owner
end

-- Start the watcher (notes to parents, queued messages, children ending
-- with their parent) unless one of this version is alive (watcher_current):
-- its heartbeat is fresh, so no pid is trusted, and a pid reused after a
-- reboot cannot pass for a watcher. A watcher of an older version is
-- replaced: the new one writes watch.owner and the old one leaves ("another
-- watcher took over"). Several callers may start one at the same moment;
-- the watchers settle which one stays (see watch.lua).
function M.ensure_watcher()
  if os.getenv("REX_TEAM_NO_WATCH") == "1" then
    return false
  end
  if M.watcher_current() then
    return true
  end
  -- The watcher it replaces, read BEFORE the new one starts (which rewrites
  -- watch.owner and watch.pid).
  local old = M.predecessor()
  util.ensure_dir(util.state_dir())
  local lib = util.root() .. "/lua"
  local env = {
    REX_TEAM_STATE = util.state_dir(),
    REX_TEAM_EXTRA_AGENTS = os.getenv("REX_TEAM_EXTRA_AGENTS") or false,
    REX_TEAM_SWEEP_S = os.getenv("REX_TEAM_SWEEP_S") or false,
  }
  local h = rex.exec.start({ "rex", "do", lib .. "/watch.lua", "--all", "lib=" .. lib }, { detach = true, env = env, stdout = false, stderr = false })
  if h ~= nil and old then
    return true, old
  end
  if h == nil and old then
    -- the older watcher stays in service under its old rules: say so
    return false, "the watcher process could not be started", old
  end
  return h ~= nil
end

-- The watcher, through one place (the rex-team command and spawn.launch):
-- ensure_watcher, then, when it replaced a watcher of an older version,
-- wait up to 10 seconds for that one to leave and say on stderr how it
-- went; when the new one could not be started and an older one is still
-- there, say that. It never ends that process itself. The wait and the
-- lines only in a script (never in an action under the server's time
-- limit). Returns whether a watcher of this version was started.
function M.tend_watcher()
  local started, why, old = M.ensure_watcher()
  local say = function(msg)
    if util.in_script() and io.stderr then
      io.stderr:write("rex-team: " .. msg .. "\n")
    elseif rex.log then
      rex.log("warn", "rex-team: " .. msg)
    end
  end
  if started == false and old then
    say("could not start the " .. util.VERSION .. " watcher; the older watcher (pid " .. tostring(old.pid or "unknown") .. ") is still running under its old rules")
    return false
  end
  if type(why) == "table" then
    old = why
  end
  if started and old and util.in_script() then
    local gone, how = M.await_retired(old, 10)
    if gone and how == "unverified" then
      say("replaced a watcher of an older version (its leaving line is in watch.log; its process could not be checked)")
    elseif gone then
      say("replaced a watcher of an older version")
    elseif old.pid then
      say("a watcher of an older version has not left yet (process " .. old.pid .. "); until it has, it delivers queued messages by its old rules. If 'ps -p " .. old.pid .. "' still shows rex do .../watch.lua, end it: kill " .. old.pid)
    else
      say("a watcher of an older version has not left yet (its process is not known); until it has, it delivers queued messages by its old rules. Look for rex do .../watch.lua in ps and end it")
    end
  end
  return started
end

-- Is a process with this pid alive and running watch.lua?
local function watch_process(pid)
  local r = rex.exec({ "kill", "-0", pid })
  if not (r and r.ok) then
    return false
  end
  local ps = rex.exec({ "ps", "-o", "command=", "-p", pid })
  local cmd = ps and ps.ok and tostring(ps.stdout or "") or ""
  return cmd:find("watch.lua", 1, true) ~= nil
end

-- A watcher that may be in service, as { token, pid }: one with a fresh
-- heartbeat, or one whose watch.pid names a live process that runs
-- watch.lua, whatever the age of its heartbeat (a busy or stalled one).
-- Nil when there is none. Not a test of its version (watcher_current).
function M.predecessor()
  local f = M.watch_files()
  local token = (util.read_file(f.owner) or ""):match("^%s*(%S+)%s*$")
  local pid = (util.read_file(f.pid) or ""):match("^%s*(%d+)%s*$")
  local beat = tonumber(util.read_file(f.beat) or "")
  if (beat and os.time() - beat < 20) or (pid and watch_process(pid)) then
    return { token = token, pid = pid }
  end
  return nil
end

-- Has the watcher 'old' ({ token, pid }, from ensure_watcher) left? True
-- when watch.log holds its leaving line, or its process id is known and no
-- process has it any more. False when neither can be told.
function M.retired(old)
  if type(old) ~= "table" then
    return false
  end
  if type(old.token) == "string" and old.token ~= "" then
    local log = util.read_file(M.watch_files().log) or ""
    if log:find("watcher " .. old.token .. " leaves", 1, true) then
      return true
    end
  end
  local pid = type(old.pid) == "string" and old.pid:match("^(%d+)$") or nil
  if pid then
    local r = rex.exec({ "kill", "-0", pid })
    if r and r.ok == false then
      return true
    end
  end
  return false
end

-- Wait up to 'seconds' for the watcher 'old' to leave, looking every 0.25 s.
-- When its process id is known, true only once no process has it (its
-- leaving line alone is not enough: it is written just before the process
-- ends). When it is not known, true on its leaving line in watch.log, with
-- "unverified" as a second value. False at the limit.
-- For the rex-team command only: never in an action (the palette's start
-- action calls ensure_watcher inside the Rex server, under a time limit).
function M.await_retired(old, seconds)
  local deadline = os.time() + (seconds or 10)
  local pid = type(old) == "table" and type(old.pid) == "string" and old.pid:match("^(%d+)$") or nil
  while true do
    if pid then
      local r = rex.exec({ "kill", "-0", pid })
      if r and r.ok == false then
        return true
      end
    elseif M.retired(old) then
      return true, "unverified"
    end
    if os.time() >= deadline then
      return false
    end
    rex.sleep(0.25)
  end
end

return M
