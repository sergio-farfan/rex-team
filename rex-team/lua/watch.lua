-- ==============================================================================
--  Title        : rex-team watcher
--  File         : rex-team/lua/watch.lua
--  Description  : One long-running "rex do" script per state folder: notes a
--                 parent about its children, delivers what waits in the outbox,
--                 closes a closed parent's children and sweeps the registry.
--  Author       : Sergio Farfan <sergio.farfan@gmail.com>
--  Version      : 0.9.0
--  Created      : 2026-12-03
--  Updated      : 2026-12-17
--  License      : MIT (see LICENSE)
--  Repository   : https://github.com/sergio-farfan/rex-team
--  Runtime      : Lua 5.1 under "rex do" (Rex CLI)
-- ==============================================================================
-- rex-team watcher: a long-running "rex do --all" script, started by any
-- rex-team command that finds none alive. It
--   * notes a parent when its child is blocked, in error, ends or is closed
--     (an API error the child's hook already told is not noted twice);
--   * types the messages that had to wait because their pane was at a prompt;
--   * closes a closed parent's children (unless --outlive-parent);
--   * keeps the tree labels of tabbed children right when one closes;
--   * sweeps the registry at start and every minute, so what happened while
--     no watcher ran (a Rex restart, a crash) is still handled.
-- One watcher per state folder: each writes its token to watch.owner, and a
-- watcher that finds another token there does nothing more and leaves.
package.path = rex.args.lib .. "/?.lua;" .. package.path

local util = require("rexteam.util")
local registry = require("rexteam.registry")
local agents = require("rexteam.agents")
local message = require("rexteam.message")
local outbox = require("rexteam.outbox")
local post = require("rexteam.post")
local spawn = require("rexteam.spawn")
local tabs = require("rexteam.tabs")

agents.all_sessions = true

local files = spawn.watch_files()
local token = util.token()

-- The watcher's state is one table, never plain locals: in Rex's Lua an
-- error caught by pcall cuts the link between a running function's locals
-- and the closures made before it (probed 4 Dec 2026).
local S = {
  active = false, -- true once this watcher is the one that stays
  quit = false,
  waiting = {}, -- panes that have queued messages
  told = {}, -- pane -> the last reason logged for not typing its queued message
  idle_since = nil,
  ticks = 0,
  again = false, -- a second look at the queue is already due
}

-- level: "error" (something did not work) or "info" (what the watcher did).
local function log(level, text)
  local size = #(util.read_file(files.log) or "")
  if size > 200000 then
    os.rename(files.log, files.log .. ".1")
  end
  util.append_file(files.log, os.date("!%Y-%m-%dT%H:%M:%SZ ") .. level .. ": " .. text .. "\n")
end

local function mine()
  return util.read_file(files.owner) == token
end

-- A handler or timer never ends the watcher: its error is written to the
-- log. A watcher that is not (or no longer) the owner handles nothing, so
-- two watchers never type the same note.
local function safely(name, fn)
  return function(...)
    if not S.active or not mine() then
      return
    end
    local ok, err = pcall(fn, ...)
    if not ok then
      log("error", name .. ": " .. tostring(err))
    end
  end
end

-- Has the program in this pane been seen to report a state? (A child's
-- record says so; a pane with no record of its own is not known to.)
local function reported(block_id)
  local rec = registry.get(block_id)
  return rec ~= nil and rec.seen_status == true
end

local function flush()
  local left, still = outbox.flush(function(e)
    agents.learn(e.to, e.to_session)
    local ok, why, code, seen = post.deliver(e.to, { body = e.body, parts = e.parts, to_pid = e.to_pid, to_born = e.to_born, inbox_only = e.inbox_only }, { require_status = e.require_status == true, reported = reported(e.to), wait = 0.5 })
    if ok then
      S.told[e.to] = nil
    elseif outbox.GRACE[code] and S.told[e.to] ~= why then
      S.told[e.to] = why
      log("info", "queued " .. tostring(e.kind) .. " for " .. tostring(e.to_name) .. " not delivered yet: " .. tostring(why))
    end
    return ok, why, code, seen
  end, function(e, why)
    S.told[e.to] = nil
    log("info", "gave up on a queued " .. tostring(e.kind) .. " for " .. tostring(e.to_name) .. " (written to undelivered.log): " .. tostring(why))
  end, function(e, text)
    log("error", "queued " .. tostring(e.kind) .. " for " .. tostring(e.to_name) .. ": " .. tostring(text))
  end)
  S.waiting = still
  return left
end

-- Type a note into the parent's pane, or queue it when the parent is at a
-- prompt or still has queued messages (they keep their order).
local function note(rec, kind, text)
  if not rec.parent then
    return
  end
  local body = message.note(kind, rec.name, text)
  local parts = { kind = "note", note = kind, child = rec.name, text = text, to_name = rec.parent_name }
  local ok, why, code, seen
  local routed = false
  if S.waiting[rec.parent] or (outbox.pending() and outbox.has_for(rec.parent)) then
    ok, why, code = nil, "earlier messages for it are still queued", "blocked"
  else
    routed = true
    ok, why, code, seen = post.deliver(rec.parent, { body = body, parts = parts }, { reported = reported(rec.parent), wait = 0.5 })
  end
  if ok then
    return true
  end
  if code == "gone" then
    return false -- nobody is left to tell
  end
  if not outbox.may_wait(code) then
    -- a program that reports no state, or a failed Enter: not typed later
    outbox.give_up({ to = rec.parent, to_name = rec.parent_name, from = "watcher", kind = "note", body = body }, why)
    return false
  end
  -- for the Claude Code process the routing decision was made for; when
  -- nothing was routed, for the one registered now, and when that cannot be
  -- read the entry is marked so that it is never typed (as in send)
  local to_pid, to_born, inbox_only = post.addressee(rec.parent, routed, seen)
  local put, perr = outbox.put({
    to = rec.parent, to_session = agents.session(rec.parent), to_name = rec.parent_name,
    body = body, parts = parts, from = "watcher", kind = "note", to_pid = to_pid, to_born = to_born, inbox_only = inbox_only,
  })
  if put then
    S.waiting[rec.parent] = true
  else
    -- not queued: written down, so that "ls" tells the operator
    local noted = outbox.give_up({ to = rec.parent, to_name = rec.parent_name, from = "watcher", kind = "note", body = body }, tostring(why) .. "; and it could not be queued (" .. tostring(perr) .. ")")
    log("error", "note " .. kind .. " for " .. tostring(rec.parent_name) .. " not queued (" .. (noted and "written to undelivered.log" or "and it could not be written to undelivered.log") .. "): " .. tostring(why) .. "; queue: " .. tostring(perr))
  end
  return false
end

local cmd = util.command()

-- A sweep every minute (every SWEEP ticks of 5 s); REX_TEAM_SWEEP_S shortens it for tests.
local SWEEP = math.max(1, math.floor((tonumber(os.getenv("REX_TEAM_SWEEP_S")) or 60) / 5))

-- Each note is sent once. Rex runs this script's handlers and timers one at
-- a time (probed 4 Dec 2026), so inside one watcher nothing overlaps. Two
-- watchers can be alive for a moment, though, while one takes over from the
-- other, and both may look at the same child: so "was it noted?" is asked
-- and answered in one step on the record as it is on disk, and a note
-- counts as new only when that record was written.
local function first_time(block_id, mark)
  local won = {}
  local rec, err = registry.update(block_id, function(r)
    if mark(r) == false then
      return false
    end
    won.it = true
  end)
  if not rec and err then
    log("error", "a note about " .. util.short(block_id) .. " was not sent: its record could not be written (" .. tostring(err) .. ")")
  end
  return rec ~= nil and won.it == true
end

local function note_state(rec, state, srec)
  -- the child's own hook tells the parent about an API error, or a limit wait
  -- that did not continue (hooks/helper_hook.py): with the error type, in any
  -- blocked or error state. A pane blocked under a usage-limit record is told here.
  local help = spawn.helper_state(rec.block_id)
  if spawn.watcher_silent(help, state, srec) then
    return
  end
  local stamp = state .. "@" .. tostring(srec and srec.updated_at or "")
  if not first_time(rec.block_id, function(r)
    if r.noted == stamp then
      return false
    end
    r.noted = stamp
    r.seen_status = true
  end) then
    return
  end
  local why = (srec and srec.kind) and (" (" .. tostring(srec.kind):gsub("[^%w_]", "") .. ")") or ""
  note(rec, state, rec.name .. " is " .. state .. why .. ". Look with: " .. cmd .. " read " .. rec.short_name .. " --lines 40")
end

local function note_ended(rec, code)
  if not first_time(rec.block_id, function(r)
    if r.ended_noted then
      return false
    end
    r.ended_noted = true
  end) then
    return
  end
  note(rec, "ended", rec.name .. " ended (exit " .. tostring(code) .. "). Its pane is kept: " .. cmd .. " read " .. rec.short_name .. ", then " .. cmd .. " kill " .. rec.short_name)
end

-- The tree labels of one parent's tabbed children (a sibling closed).
local function relabel(session_id, parent_id)
  local n, err = tabs.arrange(session_id, parent_id)
  if n == nil then
    log("error", "tab labels for " .. util.short(parent_id) .. ": " .. tostring(err))
  end
end

-- The pane of 'rec' is closed: drop the record and tell its parent, unless
-- the close was asked for. Whoever removes the record sends the note, so it
-- is sent once.
local function closed(rec)
  local now = registry.get(rec.block_id)
  if not now then
    return
  end
  if registry.remove(rec.block_id) then
    if not now.closing then
      note(now, "closed", now.name .. "'s pane was closed.")
    elseif now.report_to and now.report_to ~= now.parent and not agents.is_gone(now.report_to) then
      -- closed because an ancestor closed: the nearest one still there hears of it
      note({ parent = now.report_to, parent_name = spawn.name_of(now.report_to), name = now.name }, "closed",
        now.name .. " was closed because its parent " .. tostring(now.parent_name) .. " closed.")
    end
  end
  if now.layout == "tabs" then
    relabel(now.session_id, now.parent)
  end
end

-- Children end with their parent, at every depth: each child closed here
-- closes its own children in turn (block_closed). The record is marked first
-- and removed only when Rex confirms the pane is closed; a failed close is
-- tried again at the next sweep. report_to: the nearest ancestor still there,
-- told about each child closed this way (closed() sends the note).
local function close_children_of(parent_id, fresh, report_to)
  if not fresh then
    registry.refresh() -- a child may have been started since the last look
  end
  for _, child in ipairs(registry.children(parent_id)) do
    if not child.outlive_parent then
      -- the nearest ancestor still there: as passed down, else the one
      -- recorded at spawn (the parent's record may be gone already). Asked of
      -- Rex before the record is locked, never inside the update.
      local to = report_to
      if not to and child.grandparent and not agents.is_gone(child.grandparent) then
        to = child.grandparent
      end
      local rec = registry.update(child.block_id, function(r)
        if r.parent ~= parent_id then
          return false -- adopted meanwhile: it stays
        end
        r.closing = os.time()
        r.report_to = to
      end)
      if rec and rec.parent == parent_id then
        local ok, err = agents.close(child.block_id)
        if not ok and not agents.absent(err) then
          log("error", "could not close " .. child.name .. " after its parent closed: " .. tostring(err))
        end
      end
    end
  end
end

-- What happened while nobody listened: closed panes, blocked or ended
-- children, parents that are gone.
local function sweep()
  registry.refresh()
  local parents_gone = {}
  for _, rec in ipairs(registry.all()) do
    if agents.is_gone(rec.block_id) then
      closed(rec)
    else
      local state, srec = agents.status(rec.block_id)
      if state == "blocked" or state == "error" then
        note_state(rec, state, srec)
      end
      local proc = agents.process(rec.block_id)
      if proc and type(proc.last_exit) == "table" then
        note_ended(rec, proc.last_exit.exit_code)
      end
      if not rec.outlive_parent and parents_gone[rec.parent] == nil then
        parents_gone[rec.parent] = agents.is_gone(rec.parent)
      end
    end
  end
  for parent, gone in pairs(parents_gone) do
    if gone then
      -- the gone parent's own record, if it was a child too, names who hears of it
      local prec = registry.get(parent)
      local report_to = prec and ((prec.parent and not agents.is_gone(prec.parent)) and prec.parent or prec.report_to) or nil
      close_children_of(parent, true, report_to)
    end
  end
  for _, e in ipairs(tabs.parents()) do
    relabel(e.session_id, e.parent) -- a tab closed while nobody watched
  end
  flush() -- the outbox is listed at every sweep, whatever its marker says
end

rex.on("terminal.program_status_changed", safely("status", function(ctx, ev)
  local id = ctx.block_id
  if not id or (ev.record and ev.record.id) then
    return
  end
  local state = ev.record and ev.record.state
  if S.waiting[id] and state ~= "blocked" then
    flush() -- a pane with queued messages left its prompt, or reported for the first time
    -- When a turn has just ended, the pane's next inbox waiter needs a
    -- moment to start: look once more soon, not only at the next 5 s tick.
    if S.waiting[id] and not S.again then
      S.again = true
      rex.after(2, function()
        S.again = false
        if S.active and mine() and outbox.pending() then
          local ok, err = pcall(flush)
          if not ok then
            log("error", "retry: " .. tostring(err))
          end
        end
      end)
    end
  end
  local rec = registry.get(id)
  if not rec or not state then
    return
  end
  if state == "blocked" or state == "error" then
    note_state(rec, state, ev.record)
  elseif not rec.seen_status then
    registry.update(id, function(r)
      r.seen_status = true
    end)
  end
end))

rex.on("terminal.child_exited", safely("exited", function(ctx, ev)
  local rec = ctx.block_id and registry.get(ctx.block_id)
  if rec then
    note_ended(rec, ev.exit_code)
  end
end))

rex.on("block_closed", safely("closed", function(ctx, ev)
  local id = ev.block_id
  if not id then
    return
  end
  agents.learn(id, ctx.session_id)
  local rec = registry.get(id)
  -- who hears about this pane's children: its parent when that is still
  -- there, else whoever was to hear about this pane itself
  local report_to
  if rec then
    if rec.parent and not agents.is_gone(rec.parent) then
      report_to = rec.parent
    else
      report_to = rec.report_to
    end
    closed(rec)
  end
  close_children_of(id, nil, report_to)
end))

local function leave(why)
  log("info", "watcher " .. token .. " leaves: " .. why)
  if mine() then
    os.remove(files.owner)
    os.remove(files.beat)
    os.remove(files.pid)
  end
  rex.stop(0)
end

-- Start: end a watcher left by rex-team 0.3.0 (it kept its pid in
-- watch.lock/pid and would type every note a second time), then claim the
-- state folder.
util.ensure_dir(util.state_dir())
do
  local old = util.state_dir() .. "/watch.lock"
  local pid = (util.read_file(old .. "/pid") or ""):match("^%s*(%d+)%s*$")
  if pid then
    local r = rex.exec({ "ps", "-o", "command=", "-p", pid })
    if r and r.ok and r.stdout:find("watch.lua", 1, true) then
      rex.exec({ "kill", pid })
      log("info", "ended the rex-team 0.3.0 watcher (pid " .. pid .. ")")
    end
    os.remove(old .. "/pid")
    os.remove(old)
  end
end
util.write_file(files.owner, token)
-- which version holds watch.owner: an older watcher is replaced by the next
-- rex-team command (spawn.watcher_current). Written only while watch.owner
-- still holds this watcher's token (read back), so a watcher that has
-- already lost the start does not write over the winner's version. What is
-- left: a loser that stops for more than a second between that read and its
-- write; the winner writes the file again after a second (below), and at
-- worst the next command starts one unneeded replacement.
if mine() then
  util.write_file(files.version, util.VERSION .. " " .. token)
end
util.write_file(files.beat, tostring(os.time()))

-- Several watchers may have started at the same moment: the last one to
-- write watch.owner stays, the others see a foreign token and leave.
rex.after(1, function()
  if not mine() then
    rex.stop(0) -- another watcher started at the same moment and stays
  end
  S.active = true
  -- the watcher that stays writes its version again (two that started at the
  -- same moment may have written watch.owner and watch.version in another order)
  util.write_file(files.version, util.VERSION .. " " .. token)
  -- only the watcher that stays writes its pid (for the operator and the tests; nothing trusts it)
  local r = rex.exec({ "sh", "-c", "echo $PPID" })
  local pid = r and r.ok and (r.stdout:match("%d+") or "") or ""
  util.write_file(files.pid, pid)
  log("info", "watcher " .. token .. " started (pid " .. pid .. ")")
  local ok, err = pcall(sweep)
  if not ok then
    log("error", "first sweep: " .. tostring(err))
  end
end)

rex.every(5, function()
  if not S.active then
    return
  end
  if S.quit then
    leave("nothing registered or queued for ten minutes")
  elseif not mine() then
    leave("another watcher took over")
  end
  S.ticks = S.ticks + 1
  util.write_file(files.beat, tostring(os.time()))
  local ok, err = pcall(function()
    if S.ticks % SWEEP == 0 then
      sweep()
    elseif outbox.pending() then
      flush()
    end
    -- Leave when nothing has been registered or queued for ten minutes.
    if registry.count() > 0 or outbox.pending() then
      S.idle_since = nil
    else
      S.idle_since = S.idle_since or os.time()
      if os.time() - S.idle_since >= 600 then
        S.quit = true
      end
    end
  end)
  if not ok then
    log("error", "tick: " .. tostring(err))
  end
end)
