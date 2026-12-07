-- ==============================================================================
--  Title        : rex-team unit tests: outbox (messages that wait for a prompt to be answered)
--  File         : rex-team/tests/unit/outbox_test.lua
--  Description  : Lua 5.1, run by run.lua under "rex do" (tests/run-unit.sh).
--  Author       : Sergio Farfan <sergio.farfan@gmail.com>
--  Version      : 2.0.0
--  Created      : 2026-12-04
--  Updated      : 2026-12-06
--  License      : MIT (see LICENSE)
--  Repository   : https://github.com/sergio-farfan/rex-team
--  Runtime      : Lua 5.1 under "rex do" (Rex CLI)
-- ==============================================================================

local outbox = require("rexteam.outbox")
local util = require("rexteam.util")

local A = "block:aaaaaaaa-0000-4000-8000-000000000001"
local B = "block:bbbbbbbb-0000-4000-8000-000000000002"
local C = "block:cccccccc-0000-4000-8000-000000000003"

return function(t)
  rex.exec({ "rm", "-rf", outbox.dir(), outbox.undelivered_path(), util.state_dir() .. "/outbox.pending", util.state_dir() .. "/outbox.flushing" })
  t.eq(outbox.pending(), false, "nothing pending at the start")
  t.eq(outbox.busy(), false, "and no flush running")
  t.eq(outbox.has_for(A), false, "nothing queued for A")
  t.eq(outbox.undelivered_count(), 0, "nothing undelivered")

  t.ok(outbox.put({ to = A, to_name = "a", body = "a1", from = "x", kind = "message" }), "put a1")
  t.ok(outbox.put({ to = B, to_name = "b", body = "b1", from = "x", kind = "note" }), "put b1")
  t.ok(outbox.put({ to = A, to_name = "a", body = "a2", from = "x", kind = "message" }), "put a2")
  t.eq(outbox.pending(), true, "pending after put")
  t.eq(outbox.has_for(A), true, "a message for A is queued")
  t.eq(outbox.has_for(C), false, "none for C")

  -- A is at a prompt: its two messages wait, in order; B's is typed
  local calls = {}
  local left, waiting = outbox.flush(function(e)
    calls[#calls + 1] = e.body
    if e.to == A then
      return nil, "it is waiting on a prompt", "blocked"
    end
    return true
  end)
  t.eq(calls, { "a1", "b1" }, "one try for A (its second message is not tried), one for B")
  t.eq(left, 2, "two are still queued")
  t.eq(waiting, { [A] = true }, "they wait for A")
  t.eq(outbox.pending(), true, "still pending")

  -- the prompt is answered: both go, oldest first
  calls = {}
  left = outbox.flush(function(e)
    calls[#calls + 1] = e.body
    return true
  end)
  t.eq(calls, { "a1", "a2" }, "A's messages are typed in the order they were sent")
  t.eq(left, 0, "nothing left")
  t.eq(outbox.pending(), false, "the pending mark is removed")
  t.eq(outbox.has_for(A), false, "nothing queued for A any more")

  -- what may wait and what is given up at once
  t.ok(outbox.may_wait("blocked") and outbox.may_wait("blocked_mid") and outbox.may_wait("unknown"), "blocked and unreadable panes may be waited for")
  t.ok(outbox.may_wait("silent"), "so may a program that has not reported its state yet")
  t.ok(outbox.may_wait("not_agent") and outbox.may_wait("write"), "and, for a grace period, a pane that shows no agent or cannot be written to")
  t.ok(not outbox.may_wait("gone") and not outbox.may_wait("mute") and not outbox.may_wait("enter"), "closed panes and programs that never report are not")
  outbox.put({ to = A, to_name = "a", body = "gone-msg", from = "x", kind = "message" })
  outbox.put({ to = B, to_name = "b", body = "mute-msg", from = "x", kind = "note" })
  local told = {}
  left = outbox.flush(function(e)
    if e.to == A then
      return nil, "its pane is closed", "gone"
    end
    return nil, "codex reports no state to Rex", "mute"
  end, function(e, why)
    told[#told + 1] = e.body .. ": " .. why
  end)
  t.eq(left, 0, "neither waits")
  t.eq(outbox.undelivered_count(), 2, "both are written to the undelivered log")
  t.eq(told, { "gone-msg: its pane is closed", "mute-msg: codex reports no state to Rex" }, "and the caller hears of each")
  local logged = util.read_file(outbox.undelivered_path()) or ""
  t.ok(logged:find("gone-msg", 1, true) ~= nil and logged:find("mute-msg", 1, true) ~= nil, "with their text")
  t.ok(logged:find("reports no state", 1, true) ~= nil, "and the reason")

  -- A day for a prompt, counted from when the message was queued. For a
  -- pane that cannot be read (ten minutes) or shows no agent (two), the
  -- time counts from the first such answer, not from when it was queued.
  outbox.put({ to = A, to_name = "a", body = "old-blocked", from = "x", kind = "message", created_at = os.time() - outbox.MAX_AGE - 5 })
  outbox.put({ to = B, to_name = "b", body = "long-unknown", from = "x", kind = "message", created_at = os.time() - 5000, refused_at = os.time() - outbox.GRACE.unknown - 5 })
  outbox.put({ to = C, to_name = "c", body = "queued-long-ago-unknown-only-now", from = "x", kind = "message", created_at = os.time() - 5000 })
  left, waiting = outbox.flush(function(e)
    if e.to == A then
      return nil, "it is waiting on a prompt", "blocked"
    end
    return nil, "its pane cannot be read", "unknown"
  end)
  t.eq(left, 1, "only the one whose pane became unreadable just now still waits")
  t.eq(waiting, { [C] = true }, "for C")
  t.eq(outbox.undelivered_count(), 4, "the other two are given up")
  -- the same entry now shows "no agent there": it is waited for (its two minutes start with this answer)
  left = outbox.flush(function()
    return nil, "it is running zsh, not an agent", "not_agent"
  end)
  t.eq(left, 1, "a pane that shows no agent is waited for (an agent may be starting again)")
  left = outbox.flush(function(e)
    return true
  end)
  t.eq(left, 0, "and the message is typed when the agent is back")
  outbox.put({ to = C, to_name = "c", body = "no-agent-for-long", from = "x", kind = "message", refused_at = os.time() - outbox.GRACE.not_agent - 5 })
  left = outbox.flush(function()
    return nil, "it is running zsh, not an agent", "not_agent"
  end)
  t.eq(left, 0, "after the grace period it is given up")
  t.eq(outbox.undelivered_count(), 5, "and written down")

  -- a message queued while a flush runs is not left behind without a marker
  outbox.put({ to = A, to_name = "a", body = "first", from = "x", kind = "message" })
  local during = {}
  left = outbox.flush(function(e)
    if e.body == "first" then
      during.pending, during.busy = outbox.pending(), outbox.busy()
      outbox.put({ to = B, to_name = "b", body = "queued-meanwhile", from = "x", kind = "message" })
    end
    return true
  end)
  t.eq(during.pending, false, "the marker is off while a flush runs")
  t.eq(during.busy, true, "but a sender still learns that entries may be queued")
  t.eq(outbox.pending(), true, "the marker is set although the flush itself left nothing")
  calls = {}
  left = outbox.flush(function(e)
    calls[#calls + 1] = e.body
    return true
  end)
  t.eq(calls, { "queued-meanwhile" }, "the next flush types it")
  t.eq(outbox.pending(), false, "and then nothing is pending")

  -- a message that cannot be written to the undelivered log is kept
  local saved = util.read_file(outbox.undelivered_path()) or ""
  os.remove(outbox.undelivered_path())
  rex.exec({ "mkdir", outbox.undelivered_path() }) -- a folder in its place: appending fails
  outbox.put({ to = A, to_name = "a", body = "cannot-be-logged", from = "x", kind = "message" })
  left = outbox.flush(function()
    return nil, "its pane is closed", "gone"
  end)
  t.eq(left, 1, "it stays queued while it cannot be written down")
  os.remove(outbox.undelivered_path())
  util.write_file(outbox.undelivered_path(), saved)
  left = outbox.flush(function()
    return nil, "its pane is closed", "gone"
  end)
  t.eq(left, 0, "and is dropped once it can")
  t.eq(outbox.undelivered_count(), 6, "written down")

  -- an entry with a wrong field is set aside and does not stop the others
  util.write_file(outbox.dir() .. "/000000000000002-000001-badtime.json", rex.json.encode({ to = A, body = "x", created_at = "yesterday" }))
  util.write_file(outbox.dir() .. "/000000000000003-000001-badpane.json", rex.json.encode({ to = "not-a-pane", body = "x", created_at = 1 }))
  outbox.put({ to = A, to_name = "a", body = "after-bad-fields", from = "x", kind = "message" })
  calls = {}
  left = outbox.flush(function(e)
    calls[#calls + 1] = e.body
    return true
  end)
  t.eq(calls, { "after-bad-fields" }, "the good entry is typed")
  t.ok(util.exists(outbox.dir() .. "/000000000000002-000001-badtime.json.bad") and util.exists(outbox.dir() .. "/000000000000003-000001-badpane.json.bad"), "both bad entries are renamed .bad")

  -- a file that is not an entry is set aside, not retried for ever
  util.write_file(outbox.dir() .. "/000000000000001-000001-junk.json", "not json {")
  outbox.put({ to = A, to_name = "a", body = "after-junk", from = "x", kind = "message" })
  calls = {}
  left = outbox.flush(function(e)
    calls[#calls + 1] = e.body
    return true
  end)
  t.eq(calls, { "after-junk" }, "the good entry is still typed")
  t.eq(left, 0, "nothing left")
  t.ok(util.exists(outbox.dir() .. "/000000000000001-000001-junk.json.bad"), "the junk file is renamed .bad")

  -- more than fifteen in one second keep their order (the counter is zero-padded)
  for i = 1, 20 do
    outbox.put({ to = A, to_name = "a", body = "n" .. i, from = "x", kind = "message" })
  end
  calls = {}
  outbox.flush(function(e)
    calls[#calls + 1] = e.body
    return true
  end)
  local want = {}
  for i = 1, 20 do
    want[i] = "n" .. i
  end
  t.eq(calls, want, "twenty messages put in a row come out in the same order")

  -- C61: an entry put with an older clock (a watcher note: whole seconds,
  -- no start time from the wrapper) sorts after one already queued
  do
    local args = rex.args
    local saved = args.now
    args.now = "2000000000.400"
    outbox.put({ to = A, to_name = "a", body = "sent-first", from = "x", kind = "message" })
    args.now = "2000000000"
    outbox.put({ to = A, to_name = "a", body = "noted-later", from = "watcher", kind = "note" })
    args.now = "1000000000"
    outbox.put({ to = A, to_name = "a", body = "noted-last", from = "watcher", kind = "note" })
    args.now = saved
    local names = {}
    for _, f in ipairs(util.list_dir(outbox.dir())) do
      if f:match("%.json$") then
        names[#names + 1] = f:match("^(%d+)%-")
      end
    end
    table.sort(names)
    t.eq(names, { "002000000000400", "002000000000401", "002000000000402" }, "each new entry gets a stamp one more than the highest queued one")
    calls = {}
    outbox.flush(function(e)
      calls[#calls + 1] = e.body
      return true
    end)
    t.eq(calls, { "sent-first", "noted-later", "noted-last" }, "an entry put with an older clock is delivered after the one queued before it")
    args.now = "1000000000"
    outbox.put({ to = A, to_name = "a", body = "alone", from = "x", kind = "message" })
    args.now = saved
    local stamp
    for _, f in ipairs(util.list_dir(outbox.dir())) do
      stamp = f:match("^(%d+)%-") or stamp
    end
    t.eq(stamp, "001000000000000", "with nothing queued the clock is used as it is")
    outbox.flush(function() return true end)
  end

  -- to_pid and to_born, when there, must be a number and a string
  util.write_file(outbox.dir() .. "/000000000000004-000001-badpid.json", rex.json.encode({ to = A, body = "x", created_at = 1, to_pid = "123" }))
  util.write_file(outbox.dir() .. "/000000000000005-000001-badborn.json", rex.json.encode({ to = A, body = "x", created_at = 1, to_pid = 123, to_born = 5 }))
  outbox.put({ to = A, to_name = "a", body = "with-identity", from = "x", kind = "message", to_pid = 123, to_born = "Fri Dec 4 21:13:55 2026" })
  calls = {}
  outbox.flush(function(e)
    calls[#calls + 1] = e.body .. ":" .. tostring(e.to_pid) .. ":" .. tostring(e.to_born)
    return true
  end)
  t.eq(calls, { "with-identity:123:Fri Dec 4 21:13:55 2026" }, "an entry keeps the process it was queued for")
  t.ok(util.exists(outbox.dir() .. "/000000000000004-000001-badpid.json.bad") and util.exists(outbox.dir() .. "/000000000000005-000001-badborn.json.bad"), "an identity of the wrong type is a damaged entry")

  -- C68: an entry whose marker cannot be written is taken back, and the caller told
  do
    local realw = util.write_file
    util.write_file = function(p, s)
      if p:match("outbox%.pending$") then
        return nil, "no room"
      end
      return realw(p, s)
    end
    local put, perr = outbox.put({ to = A, to_name = "a", body = "no-marker", from = "x", kind = "message" })
    util.write_file = realw
    t.eq(put, nil, "an entry without its marker is not queued")
    t.ok(tostring(perr):find("queue marker", 1, true) ~= nil, "and the caller is told why: " .. tostring(perr))
    local left = 0
    for _, f in ipairs(util.list_dir(outbox.dir())) do
      if f:match("%.json$") then
        left = left + 1
      end
    end
    t.eq(left, 0, "nothing of it is left in the outbox")
    -- A60: when the entry cannot be taken back either, the caller learns that it may still be delivered
    local realr = os.remove
    util.write_file = function(p, s)
      if p:match("outbox%.pending$") then
        return nil, "no room"
      end
      return realw(p, s)
    end
    os.remove = function() return nil, "not permitted" end
    put, perr = outbox.put({ to = A, to_name = "a", body = "stays", from = "x", kind = "message" })
    util.write_file = realw
    os.remove = realr
    t.eq(put, nil, "A60: an entry that cannot be taken back is still not reported as queued")
    t.ok(tostring(perr):find("may still be delivered", 1, true) ~= nil, "A60: and the caller learns that it may still be delivered: " .. tostring(perr))
    for _, f in ipairs(util.list_dir(outbox.dir())) do
      if f:match("%.json$") then
        os.remove(outbox.dir() .. "/" .. f)
      end
    end
    -- inbox_only, when there, must be true or false
    util.write_file(outbox.dir() .. "/000000000000006-000001-badonly.json", rex.json.encode({ to = A, body = "x", created_at = 1, inbox_only = "yes" }))
    outbox.put({ to = A, to_name = "a", body = "only", from = "x", kind = "message", inbox_only = true })
    local got = {}
    outbox.flush(function(e)
      got[#got + 1] = e.body .. ":" .. tostring(e.inbox_only)
      return true
    end)
    t.eq(got, { "only:true" }, "an entry keeps its inbox-only mark")
    t.ok(util.exists(outbox.dir() .. "/000000000000006-000001-badonly.json.bad"), "a mark of the wrong type is a damaged entry")
  end

  -- H5 (C18): a kept entry keeps what the delivery learned about the
  -- pane's inbox registration (post.deliver's fourth value)
  do
    rex.exec({ "rm", "-rf", outbox.dir() })
    rex.exec({ "mkdir", "-p", outbox.dir() })
    local function only_entry()
      for _, f in ipairs(util.list_dir(outbox.dir())) do
        if f:match("%.json$") then
          return rex.json.decode(util.read_file(outbox.dir() .. "/" .. f))
        end
      end
    end
    local BORN = "Sat Dec 5 10:00:00 2026"
    outbox.put({ to = A, to_name = "a", body = "learn a pid", from = "x", kind = "message" })
    outbox.flush(function() return nil, "registered while typed", "blocked_mid", { pid = 4242, born = BORN } end)
    local e1 = only_entry() or {}
    t.eq({ e1.to_pid, e1.to_born, e1.inbox_only }, { 4242, BORN }, "H5: an unbound entry kept with a seen pid: bound to that process on disk")
    outbox.flush(function() return nil, "another one", "busy", { pid = 5555, born = "Sun Dec 6 10:00:00 2026" } end)
    local e2 = only_entry() or {}
    t.eq({ e2.to_pid, e2.to_born, e2.inbox_only }, { 4242, BORN }, "H5: an entry already bound is not changed")
    rex.exec({ "rm", "-rf", outbox.dir() })
    rex.exec({ "mkdir", "-p", outbox.dir() })
    outbox.put({ to = A, to_name = "a", body = "unread", from = "x", kind = "message" })
    outbox.flush(function() return nil, "cannot be read", "write", { unread = true } end)
    local e3 = only_entry() or {}
    t.eq({ e3.to_pid, e3.to_born, e3.inbox_only }, { nil, nil, true }, "H5: kept with seen.unread: inbox-only on disk")
    outbox.flush(function() return nil, "registered", "busy", { pid = 4242, born = BORN } end)
    local e4 = only_entry() or {}
    t.eq({ e4.to_pid, e4.inbox_only }, { nil, true }, "H5: an inbox-only entry is not changed")
    rex.exec({ "rm", "-rf", outbox.dir() })
    rex.exec({ "mkdir", "-p", outbox.dir() })
    outbox.put({ to = A, to_name = "a", body = "plain", from = "x", kind = "message" })
    outbox.flush(function() return nil, "at a prompt", "blocked" end)
    local e5 = only_entry() or {}
    t.eq({ e5.to_pid, e5.inbox_only }, {}, "H5: kept without a seen value: unbound as before")
    -- J3 (C20): the binding cannot be written: kept queued, file unchanged, one line to the log callback
    rex.exec({ "rm", "-rf", outbox.dir() })
    rex.exec({ "mkdir", "-p", outbox.dir() })
    outbox.put({ to = A, to_name = "a", body = "bind fails", from = "x", kind = "message" })
    local before = util.read_file(outbox.dir() .. "/" .. (util.list_dir(outbox.dir())[1] or "")) 
    local realw3 = util.write_file
    util.write_file = function(p, s)
      if p:match("/outbox/.*%.json$") then
        return nil, "no room"
      end
      return realw3(p, s)
    end
    local J3 = { lines = {} }
    local okj, jerr = pcall(function()
      J3.left = outbox.flush(function() return nil, "registered while typed", "blocked_mid", { pid = 4242, born = BORN } end, nil, function(e, text)
        J3.lines[#J3.lines + 1] = text
      end)
    end)
    util.write_file = realw3
    t.ok(okj, "J3 flush ran: " .. tostring(jerr))
    t.eq(J3.left, 1, "J3: the entry stays queued")
    t.eq(util.read_file(outbox.dir() .. "/" .. (util.list_dir(outbox.dir())[1] or "")), before, "J3: the file is unchanged")
    t.eq(#J3.lines, 1, "J3: one line logged")
    t.ok(tostring(J3.lines[1]):find("no room", 1, true) ~= nil, "J3: the line names the error")
  end

  rex.exec({ "rm", "-rf", outbox.dir(), outbox.undelivered_path(), util.state_dir() .. "/outbox.pending", util.state_dir() .. "/outbox.flushing" })
end
