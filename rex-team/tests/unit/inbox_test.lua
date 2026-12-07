-- ==============================================================================
--  Title        : rex-team unit tests: inbox and post (messages through the Claude Code hook)
--  File         : rex-team/tests/unit/inbox_test.lua
--  Description  : Lua 5.1, run by run.lua under "rex do" (tests/run-unit.sh).
--  Author       : Sergio Farfan <sergio.farfan@gmail.com>
--  Version      : 1.0.0
--  Created      : 2026-12-04
--  Updated      : 2026-12-06
--  License      : MIT (see LICENSE)
--  Repository   : https://github.com/sergio-farfan/rex-team
--  Runtime      : Lua 5.1 under "rex do" (Rex CLI)
-- ==============================================================================

local inbox = require("rexteam.inbox")
local post = require("rexteam.post")
local agents = require("rexteam.agents")
local outbox = require("rexteam.outbox")
local spawn = require("rexteam.spawn")
local util = require("rexteam.util")

local P = "block:dddddddd-0000-4000-8000-000000000004"
local KEY = "dddddddd-0000-4000-8000-000000000004"

return function(t)
  local root = inbox.root()
  rex.exec({ "rm", "-rf", root })
  local dir = inbox.dir(P)
  t.eq(dir, root .. "/" .. KEY, "a pane's inbox folder is named after its id")
  t.eq(inbox.dir("nonsense"), nil, "no folder for something that is no block id")
  t.eq(inbox.off(), false, "children get the hook unless REX_TEAM_NO_INBOX=1")
  local proc = { foreground = { pid = 4242, argv0 = "claude" } }
  local R = { v = 1, pid = 4242, born = "Fri Dec 4 12:00:00 2026", waiter = 4300, session = "s", at = os.time() }
  t.eq(inbox.live(P, proc), nil, "no registration: not live")
  t.eq(inbox.beating(P, R), false, "no heartbeat file: no waiter")
  local path, err = inbox.put(P, R, { kind = "message", from = "a", pane = "b", text = "x" })
  t.eq(path, nil, "nothing is written for a pane that has no inbox (" .. tostring(err) .. ")")

  -- the registration the hook writes
  rex.exec({ "mkdir", "-p", dir })
  util.write_file(dir .. "/reg.json", rex.json.encode(R))
  local reg, unreadable = inbox.live(P, proc)
  t.ok(type(reg) == "table" and reg.waiter == 4300 and unreadable == nil, "the registration for the pane's foreground process is live")
  do -- REX_TEAM_NO_INBOX where a message is sent from does not make the pane one that is typed into
    local off = inbox.off
    inbox.off = function() return true end
    local r2 = inbox.live(P, proc)
    inbox.off = off
    t.ok(type(r2) == "table" and r2.pid == 4242, "the sender's REX_TEAM_NO_INBOX is not asked: the registration is still live")
  end
  t.eq({ inbox.live(P, { foreground = { pid = 999 } }) }, {}, "another process in the foreground: not live")
  t.eq(inbox.live(P, { foreground = {} }), nil, "no foreground pid: not live")
  t.eq(inbox.live(P, nil), nil, "no process record: not live")
  util.write_file(dir .. "/reg.json", rex.json.encode({ v = 2, pid = 4242, born = "x" }))
  reg, unreadable = inbox.live(P, proc)
  t.eq({ reg == nil, unreadable }, { true, "unreadable" }, "a registration of another version cannot be read: nobody can tell, so the pane is not typed into")
  util.write_file(dir .. "/reg.json", "not json")
  reg, unreadable = inbox.live(P, proc)
  t.eq({ reg == nil, unreadable }, { true, "unreadable" }, "a damaged registration: the same")
  util.write_file(dir .. "/reg.json", rex.json.encode({ v = 1, pid = 4242, waiter = 4300 }))
  reg, unreadable = inbox.live(P, proc)
  t.eq({ reg == nil, unreadable }, { true, "unreadable" }, "one that does not say when its process started: the same")
  util.write_file(dir .. "/reg.json", rex.json.encode(R))

  -- the heartbeat: a time and the process it is for
  local beat = root .. "/" .. KEY .. ".beat"
  util.write_file(beat, os.time() .. " 4242")
  t.eq(inbox.beating(P, R), true, "a fresh heartbeat for the registered process: the waiter is there")
  util.write_file(beat, os.time() .. " 999")
  t.eq(inbox.beating(P, R), false, "a fresh heartbeat for another process: not this registration's waiter")
  util.write_file(beat, (os.time() - 60) .. " 4242")
  t.eq(inbox.beating(P, R), false, "a heartbeat a minute old: no waiter")
  util.write_file(beat, tostring(os.time()))
  t.eq(inbox.beating(P, R), false, "a heartbeat that names no process: no waiter")
  util.write_file(beat, "soon")
  t.eq(inbox.beating(P, R), false, "a heartbeat that is no time: no waiter")
  t.eq(inbox.beating(P, nil), false, "no registration: no waiter")
  t.eq(inbox.arming, nil, "there is no \"waiter is starting\" timer any more")

  local function left(pattern)
    local out = {}
    for _, f in ipairs(util.list_dir(dir)) do
      if f:match(pattern) then
        out[#out + 1] = f
      end
    end
    return out
  end

  -- put: the message as fields, in a file the hook reads, for the registered process
  path = inbox.put(P, R, { kind = "message", from = "p1-a", pane = "abc123", text = "hello", to_name = "p1-b" })
  t.ok(type(path) == "string" and path:match("%.msg$") ~= nil, "put leaves a .msg file")
  local d = rex.json.decode(util.read_file(path) or "") or {}
  t.eq({ d.v, d.to, d.kind, d.from, d.pane, d.text, d.to_name }, { 1, P, "message", "p1-a", "abc123", "hello", "p1-b" }, "with the message as fields")
  t.eq({ d.for_pid, d.for_born }, { 4242, R.born }, "and the Claude Code process it is for")
  t.eq(#left("%.tmp$"), 0, "and no temporary file")
  os.remove(path)

  -- hand: nobody takes it
  local ok, why, code = inbox.hand(P, R, { kind = "message", from = "a", pane = "b", text = "x" }, 0.3)
  t.eq(ok, nil, "a message nobody takes is not delivered")
  t.eq(code, "busy", "it is busy: " .. tostring(why))
  t.eq(#left("%.msg") + #left("%.back$"), 0, "and it is taken back: nothing is left in the inbox")

  -- hand: the hook takes it (a shell stands in for the hook)
  rex.exec.start({ "sh", "-c", 'sleep 0.4; for f in "$1"/*.msg; do mv "$f" "${f%.msg}.handed-4242-4343"; done', "sh", dir })
  ok, why, code = inbox.hand(P, R, { kind = "message", from = "a", pane = "b", text = "taken", to_name = "kid" }, 8)
  t.eq(ok, true, "a message the hook takes is delivered (" .. tostring(why) .. ")")
  t.eq(#left("%.handed%-4242%-4343$"), 1, "the hook has it")

  -- hand: the hook sets it aside
  rex.exec.start({ "sh", "-c", 'sleep 0.4; for f in "$1"/*.msg; do mv "$f" "$f.bad"; done', "sh", dir })
  ok, why, code = inbox.hand(P, R, { kind = "message", from = "a", pane = "b", text = "refused" }, 8)
  t.eq(ok, nil, "a message the hook sets aside is not delivered")
  t.eq(code, "refused", "it is refused: " .. tostring(why))

  -- inbox.sweep is gone (contract 3): the wrapper's Python sweep writes down
  -- what is left for an ended process, and ls only reports the counts
  t.eq(inbox.sweep, nil, "no sweep on the Lua side")
  rex.exec({ "sh", "-c", 'rm -f "$1"/*.handed-* "$1"/*.bad', "sh", dir })

  -- post.deliver: which way a message goes. A pane with the hook is never typed into.
  local real = { is_agent = agents.is_agent, status = agents.status, deliver = agents.deliver, live = inbox.live, beating = inbox.beating, hand = inbox.hand, off = inbox.off }
  local S = { agent = true, prog = "claude", live = true, unreadable = false, beating = true, hand = { true }, state = "idle", typed = 0, handed = 0, off = false }
  agents.is_agent = function() return S.agent, S.prog, nil, proc end
  agents.status = function() return S.state end
  agents.deliver = function() S.typed = S.typed + 1 return true end
  inbox.live = function()
    if S.unreadable then
      return nil, "unreadable"
    end
    return S.live and R or nil
  end
  inbox.beating = function() return S.beating end
  inbox.hand = function() S.handed = S.handed + 1 return S.hand[1], S.hand[2], S.hand[3] end
  inbox.off = function() return S.off end
  local entry = { body = "typed text", parts = { kind = "message", from = "a", pane = "b", text = "x" } }
  local function go(e)
    S.typed, S.handed = 0, 0
    local a, b, c = post.deliver(P, e or entry, {})
    return tostring(a) .. "/" .. tostring(b) .. "/" .. tostring(c) .. " typed=" .. S.typed .. " handed=" .. S.handed
  end
  local okp, perr = pcall(function()
    t.eq(go(), "true/inbox/nil typed=0 handed=1", "Claude Code with a waiter: through the inbox, nothing typed")
    S.hand = { nil, "not taken", "busy" }
    t.eq(go(), "nil/not taken/busy typed=0 handed=1", "not taken in time: busy, nothing typed")
    S.hand = { nil, "set aside", "refused" }
    t.eq(go(), "nil/set aside/refused typed=0 handed=1", "refused by the hook: that is final, it is not typed")
    t.eq(outbox.may_wait("refused"), false, "and a refused message does not wait in the queue: it is written down")
    S.hand = { nil, "disk full", "write" }
    t.eq(go(), "nil/disk full/write typed=0 handed=1", "the inbox file cannot be written: not typed")
    S.hand = { true }
    S.beating, S.state = false, "working"
    t.ok(go():match("^nil/.*turn ends/busy typed=0 handed=0$") ~= nil, "no waiter while a turn runs: busy, nothing typed (" .. go() .. ")")
    -- the reviewers' case: a hand-over, then no waiter and no turn reported yet,
    -- then a long turn, then the moment after it. Whenever it is looked at: busy.
    for _, st in ipairs({ "idle", "done", "working", "idle", "blocked", "none", "error" }) do
      S.state = st
      t.ok(go():match("^nil/.*/busy typed=0 handed=0$") ~= nil, "no waiter, state " .. st .. ": busy, never typed (" .. go() .. ")")
    end
    S.state, S.beating = "idle", true
    t.ok(go({ body = "typed text" }):match("^nil/.*without the fields.*/refused typed=0 handed=0$") ~= nil, "an entry without fields (queued by 0.4.0) for a pane with the hook: refused, not typed")
    S.unreadable = true
    t.ok(go():match("^nil/.*cannot be read.*/write typed=0 handed=0$") ~= nil, "a registration that cannot be read: not typed")
    S.unreadable, S.live = false, false
    t.eq(go(), "true/typed/nil typed=1 handed=0", "no registration: the typing gate, as for every pane without the hook")
    t.eq(go({ body = "typed text" }), "true/typed/nil typed=1 handed=0", "and there an entry without fields is typed, as in 0.4.0")
    S.live, S.prog = true, "codex"
    t.eq(go(), "true/typed/nil typed=1 handed=0", "another program: typed")
    S.prog, S.agent = "claude", false
    t.eq(go(), "true/typed/nil typed=1 handed=0", "no agent: the typing gate decides")
    -- REX_TEAM_NO_INBOX on the sender's side is not asked: the pane is not typed into
    S.agent, S.off = true, true
    t.eq(go(), "true/inbox/nil typed=0 handed=1", "a sender with REX_TEAM_NO_INBOX=1: still the inbox, nothing typed")
    S.beating = false
    t.ok(go():match("^nil/.*/busy typed=0 handed=0$") ~= nil, "and without a waiter: busy, not typed (" .. go() .. ")")
    S.off, S.beating = false, true
    -- the operator's variant: Claude Code panes only through the inbox
    S.live = false
    post.KEYBOARD_FOR_CLAUDE = false
    t.ok(go():match("^nil/.*not typed into/busy typed=0 handed=0$") ~= nil, "KEYBOARD_FOR_CLAUDE false: a Claude Code pane without a registration waits, the typing gate is not asked (" .. go() .. ")")
    S.prog = "codex"
    t.eq(go(), "true/typed/nil typed=1 handed=0", "and another program is still typed")
    S.prog = "claude"
    post.KEYBOARD_FOR_CLAUDE = true
    t.eq(go(), "true/typed/nil typed=1 handed=0", "read at each call: back to true, the typing gate again")
    S.live = true
    agents.deliver = function() return nil, "at a prompt", "blocked" end
    S.live = false
    t.eq(go(), "nil/at a prompt/blocked typed=0 handed=0", "what the typing gate answers is passed on")
  end)
  agents.is_agent, agents.status, agents.deliver = real.is_agent, real.status, real.deliver
  inbox.live, inbox.beating, inbox.hand, inbox.off = real.live, real.beating, real.hand, real.off
  post.KEYBOARD_FOR_CLAUDE = true
  t.ok(okp, "the routing checks ran to the end: " .. tostring(perr))
  t.eq(outbox.may_wait("busy"), true, "a busy message may wait in the outbox")

  -- post.deliver through the real inbox.live, with the registration on disk
  do
    local real2 = { is_agent = agents.is_agent, process = agents.process, status = agents.status, deliver = agents.deliver, beating = inbox.beating, hand = inbox.hand }
    local regp = dir .. "/reg.json"
    local Q = { prog = "claude", proc = { foreground = { pid = 4242, argv0 = "claude" } }, state = "idle", typed = 0, handed = 0 }
    agents.is_agent = function() return Q.prog ~= nil, Q.prog, nil, Q.proc end
    agents.process = function() return Q.proc end
    agents.status = function() return Q.state end
    agents.deliver = function(_, _, o)
      if Q.before then
        Q.before()
      end
      local stop, scode
      if o and o.guard then
        stop, scode = o.guard()
      end
      if stop then
        return nil, stop, scode or "busy"
      end
      Q.typed = Q.typed + 1
      return true
    end
    inbox.beating = function() return Q.beat ~= false end
    inbox.hand = function() Q.handed = Q.handed + 1 return true end
    local function go2(e)
      Q.typed, Q.handed = 0, 0
      local a, b, c = post.deliver(P, e or { body = "typed text", parts = { kind = "message", from = "a", pane = "b", text = "x" } }, {})
      return tostring(a) .. "/" .. tostring(b) .. "/" .. tostring(c) .. " typed=" .. Q.typed .. " handed=" .. Q.handed
    end
    local function bound(pid, born)
      return { body = "typed text", parts = { kind = "message", from = "a", pane = "b", text = "x" }, to_pid = pid, to_born = born }
    end
    local okr, rerr = pcall(function()
      -- C52a: the pane registers between post.deliver's look and the paste
      os.remove(regp)
      Q.before = function() util.write_file(regp, rex.json.encode(R)) end
      t.ok(go2():match("^nil/.*registered its inbox.*/busy typed=0 handed=0$") ~= nil, "C52a: a registration that appears before the paste: nothing typed, busy (" .. go2() .. ")")
      os.remove(regp)
      Q.before = function()
        util.write_file(regp, rex.json.encode(R))
        rex.exec({ "chmod", "000", regp })
      end
      t.ok(go2():match("^nil/.*cannot be read.*/write typed=0 handed=0$") ~= nil, "C52a: one that appears and cannot be read: nothing typed (" .. go2() .. ")")
      rex.exec({ "chmod", "600", regp })
      os.remove(regp)
      Q.before = function() Q.proc = { foreground = {} } end
      t.ok(go2():match("^nil/.*process cannot be read.*/unknown typed=0 handed=0$") ~= nil, "C52a: the pane's process cannot be read at the last look: nothing typed (" .. go2() .. ")")
      Q.before = nil
      Q.proc = { foreground = { pid = 4242, argv0 = "claude" } }
      t.eq(go2(), "true/typed/nil typed=1 handed=0", "no registration at either look: the typing gate types it")

      -- C52b: a registration that is there but cannot be opened
      util.write_file(regp, rex.json.encode(R))
      rex.exec({ "chmod", "000", regp })
      t.eq({ inbox.live(P, Q.proc) }, { nil, "unreadable" }, "C52b: reg.json of mode 000 is unreadable, not missing")
      t.ok(go2():match("^nil/.*cannot be read.*/write typed=0 handed=0$") ~= nil, "C52b: and the pane is not typed into (" .. go2() .. ")")
      rex.exec({ "chmod", "600", regp })
      rex.exec({ "chmod", "000", dir })
      local lr = { inbox.live(P, Q.proc) }
      local gr = go2()
      rex.exec({ "chmod", "700", dir })
      t.eq(lr, { nil, "unreadable" }, "C52b: an inbox folder that cannot be entered: unreadable")
      t.ok(gr:match("^nil/.*/write typed=0 handed=0$") ~= nil, "C52b: and not typed into (" .. gr .. ")")
      os.remove(regp)
      t.eq({ inbox.live(P, Q.proc) }, {}, "a registration that is not there: nil, nothing more")

      -- C54: post.identity and entries queued for one process
      util.write_file(regp, rex.json.encode(R))
      t.eq({ post.identity(P) }, { 4242, R.born }, "identity: the pid and start time of the live registration")
      t.eq(go2(bound(4242, R.born)), "true/inbox/nil typed=0 handed=1", "C54: an entry for the registered process goes through the inbox")
      t.ok(go2(bound(4242, "Thu Dec 3 10:00:00 2026")):match("^nil/.*no longer the one.*/refused typed=0 handed=0$") ~= nil, "C54: same pid, another start time: refused")
      t.ok(go2(bound(1111, R.born)):match("^nil/.*no longer the one.*/refused typed=0 handed=0$") ~= nil, "C54: another pid: refused")
      t.ok(go2({ body = "t", to_pid = 1111 }):match("^nil/.*no longer the one.*/refused typed=0 handed=0$") ~= nil, "C54: only a pid is an identity too")
      os.remove(regp)
      t.eq(post.identity(P), nil, "identity: none without a registration")
      t.ok(go2(bound(4242, R.born)):match("^nil/.*no live inbox registration.*/busy typed=0 handed=0$") ~= nil, "C54: no registration now: busy, the typing gate is not asked")
      util.write_file(regp, rex.json.encode({ v = 1, pid = 4242, born = R.born, waiter = 1 }))
      Q.proc = { foreground = { pid = 5555, argv0 = "claude" } }
      t.ok(go2(bound(4242, R.born)):match("^nil/.*/busy typed=0 handed=0$") ~= nil, "C54: a new Claude Code that has not registered: busy, not typed")
      util.write_file(regp, rex.json.encode({ v = 1, pid = 5555, born = "Fri Dec 4 22:00:00 2026", waiter = 1 }))
      t.ok(go2(bound(4242, R.born)):match("^nil/.*no longer the one.*/refused typed=0 handed=0$") ~= nil, "C54: a new Claude Code that has registered: refused, written down by the flush")
      util.write_file(regp, "not json")
      t.ok(go2(bound(4242, R.born)):match("^nil/.*/write typed=0 handed=0$") ~= nil, "C54: a registration that cannot be read: write, not typed")
      os.remove(regp)
      Q.prog = "codex"
      t.ok(go2(bound(4242, R.born)):match("^nil/.*/busy typed=0 handed=0$") ~= nil, "C54: another program in the pane now: busy, never typed")
      Q.prog, Q.state = nil, "gone"
      t.ok(go2(bound(4242, R.born)):match("^nil/its pane is closed/gone typed=0 handed=0$") ~= nil, "C54: the pane is closed: gone, written down at once")
      Q.prog, Q.state = "claude", "idle"
      Q.proc = { foreground = { pid = 4242, argv0 = "claude" } }

      -- C64: the process a failed delivery decided on comes back as a fourth
      -- value, so that the caller queues the message for that process
      util.write_file(regp, rex.json.encode(R))
      Q.beat = false
      local r4 = { post.deliver(P, { body = "t", parts = { kind = "message", from = "a", pane = "b", text = "x" } }, {}) }
      Q.beat = nil
      t.eq({ r4[1], r4[3], r4[4] }, { nil, "busy", { pid = 4242, born = R.born } }, "C64: busy for a registered process names that process")
      os.remove(regp)
      Q.before = function() util.write_file(regp, rex.json.encode(R)) end
      r4 = { post.deliver(P, { body = "t", parts = { kind = "message", from = "a", pane = "b", text = "x" } }, {}) }
      Q.before = nil
      t.eq({ r4[1], r4[3], r4[4] }, { nil, "busy", { pid = 4242, born = R.born } }, "C64: and so does a registration the guard finds before the paste")
      os.remove(regp)
      Q.state = "blocked"
      local realdeliver = agents.deliver
      agents.deliver = function() return nil, "at a prompt", "blocked" end
      r4 = { post.deliver(P, { body = "t" }, {}) }
      agents.deliver = realdeliver
      Q.state = "idle"
      t.eq({ r4[3], r4[4] }, { "blocked" }, "C64: a pane without a registration names no process")
      util.write_file(regp, "not json")
      t.eq({ post.identity(P) }, { nil, nil, "unreadable" }, "C64: identity says when the registration cannot be read")
      os.remove(regp)
      -- an entry queued while the registration could not be read: an inbox only, never the keyboard
      local only = { body = "typed text", parts = { kind = "message", from = "a", pane = "b", text = "x" }, inbox_only = true }
      t.ok(go2(only):match("^nil/.*through an inbox only.*/busy typed=0 handed=0$") ~= nil, "C64: an inbox-only entry and no registration: busy, not typed (" .. go2(only) .. ")")
      util.write_file(regp, rex.json.encode(R))
      t.eq(go2(only), "true/inbox/nil typed=0 handed=1", "C64: an inbox-only entry and a live registration: the inbox")
      os.remove(regp)

      -- A59: a registration that cannot be read comes back as { unread = true }
      -- (from the first look and from the guard), and addressee, which send
      -- and the watcher's notes both use, makes the queued entry inbox-only
      util.write_file(regp, "not json")
      r4 = { post.deliver(P, { body = "t", parts = { kind = "message", from = "a", pane = "b", text = "x" } }, {}) }
      t.eq({ r4[1], r4[3], r4[4] }, { nil, "write", { unread = true } }, "A59: a registration that cannot be read at the first look: the fourth value says so")
      t.eq({ post.addressee(P, true, r4[4]) }, { nil, nil, true }, "A59: and the entry queued for it is inbox-only, for no process")
      os.remove(regp)
      Q.before = function() util.write_file(regp, "not json") end
      r4 = { post.deliver(P, { body = "t", parts = { kind = "message", from = "a", pane = "b", text = "x" } }, {}) }
      Q.before = nil
      t.eq({ r4[1], r4[3], r4[4] }, { nil, "write", { unread = true } }, "A59: the same when the guard cannot read it before the paste")
      os.remove(regp)
      t.eq({ post.addressee(P, true, { pid = 4242, born = R.born }) }, { 4242, R.born }, "addressee: the process the delivery decided on")
      t.eq({ post.addressee(P, true, nil) }, {}, "addressee: routed and no process seen: the entry is for no process")
      util.write_file(regp, rex.json.encode(R))
      t.eq({ post.addressee(P, false, nil) }, { 4242, R.born }, "addressee: nothing routed: the process registered now")
      util.write_file(regp, "not json")
      t.eq({ post.addressee(P, false, nil) }, { nil, nil, true }, "addressee: nothing routed and the registration cannot be read: inbox-only")
      os.remove(regp)

      -- C63: with KEYBOARD_FOR_CLAUDE false, a pane that ran another program
      -- at the first look and runs Claude Code at the guard is not typed into
      post.KEYBOARD_FOR_CLAUDE = false
      Q.prog = "codex"
      Q.before = function() Q.prog = "claude" end
      local late = go2()
      Q.before = nil
      Q.prog = "codex"
      local other = go2()
      post.KEYBOARD_FOR_CLAUDE = true
      Q.prog = "claude"
      t.ok(late:match("^nil/.*not typed into/busy typed=0 handed=0$") ~= nil, "C63: KEYBOARD_FOR_CLAUDE false and Claude Code there by the time of the paste: not typed (" .. late .. ")")
      t.eq(other, "true/typed/nil typed=1 handed=0", "C63: another program all along is typed")
    end)
    post.KEYBOARD_FOR_CLAUDE = true
    Q.before = nil
    rex.exec({ "chmod", "700", dir })
    rex.exec({ "sh", "-c", 'chmod 600 "$1"/reg.json 2>/dev/null; true', "sh", dir })
    agents.is_agent, agents.process, agents.status, agents.deliver = real2.is_agent, real2.process, real2.status, real2.deliver
    inbox.beating, inbox.hand = real2.beating, real2.hand
    t.ok(okr, "the checks with files on disk ran to the end: " .. tostring(rerr))
    util.write_file(regp, rex.json.encode(R))

    -- H1 (C14): the guard's own read of the process in front must be the
    -- process the typing gate approved; another one: nothing written then
    os.remove(regp)
    local realH = { is_agent = agents.is_agent, process = agents.process, status = agents.status, call = rex.block.call }
    local H = {}
    agents.is_agent = function() return true, "codex", nil, { foreground = { pid = 7 } } end
    agents.status = function() return "idle" end
    agents.process = function()
      H.n = H.n + 1
      return { foreground = { pid = H.pids[math.min(H.n, #H.pids)], name = (H.progs or {})[math.min(H.n, #(H.progs or {}))] or "codex" } }
    end
    rex.block.call = function(_, method)
      if method == "modes" then
        return { modes = { { name = "bracketed_paste", set = true } } }
      elseif method == "write" then
        H.writes = H.writes + 1
        return true
      end
      return nil, "not stubbed: " .. tostring(method)
    end
    local okh, herr = pcall(function()
      H.n, H.writes, H.pids = 0, 0, { 8 }
      H.before = { post.deliver(P, { body = "t" }, {}) }
      H.before_writes = H.writes
      H.n, H.writes, H.pids = 0, 0, { 7, 8 }
      H.enter = { post.deliver(P, { body = "t" }, {}) }
      H.enter_writes = H.writes
      H.n, H.writes, H.pids = 0, 0, { 7 }
      H.same = { post.deliver(P, { body = "t" }, {}) }
      H.same_writes = H.writes
      -- J4 (C21): the same process id, another program
      H.n, H.writes, H.pids, H.progs = 0, 0, { 7 }, { "opencode" }
      H.otherp = { post.deliver(P, { body = "t" }, {}) }
      H.otherp_writes = H.writes
      H.n, H.writes, H.pids, H.progs = 0, 0, { 7, 7 }, { "codex", "opencode" }
      H.otherp2 = { post.deliver(P, { body = "t" }, {}) }
      H.otherp2_writes = H.writes
      H.progs = nil
    end)
    agents.is_agent, agents.process, agents.status, rex.block.call = realH.is_agent, realH.process, realH.status, realH.call
    t.ok(okh, "the H1 checks ran: " .. tostring(herr))
    t.eq({ H.before and H.before[3], H.before_writes }, { "busy", 0 }, "H1: the guard reads another process before the paste: nothing typed")
    t.ok(tostring(H.before and H.before[2]):find("program in front changed", 1, true) ~= nil, "H1: and says so (" .. tostring(H.before and H.before[2]) .. ")")
    t.eq({ H.enter and H.enter[3], H.enter_writes }, { "blocked_mid", 1 }, "H1: the guard reads another process before Enter: the text only, Enter withheld")
    t.eq({ H.same and H.same[1], H.same_writes }, { true, 2 }, "H1: the same process at both reads: typed")
    t.eq({ H.otherp and H.otherp[3], H.otherp_writes }, { "busy", 0 }, "J4: the guard reads the same pid but another program before the paste: nothing typed")
    t.eq({ H.otherp2 and H.otherp2[3], H.otherp2_writes }, { "blocked_mid", 1 }, "J4: the same before Enter: the text only, Enter withheld")
  end

  -- the hook entries for a settings file
  local s = spawn.hook_settings(false)
  local h = s.hooks.Stop[1].hooks[1]
  t.eq({ h.type, h.asyncRewake, h.timeout }, { "command", true, 2592000 }, "Stop: a command hook that can wake the session, with a long time limit")
  t.ok(h.command:match("^'/.*/hooks/inbox%-hook'$") ~= nil, "its command is the quoted path of the hook: " .. tostring(h.command))
  t.eq(s.hooks.SessionStart[1].hooks[1].command, h.command, "SessionStart runs the same command")
  t.eq(s.hooks.PostToolUse, nil, "no entry after tool calls unless asked")
  local r = spawn.hook_settings(true)
  t.eq(r.hooks.PostToolUse[1].hooks[1].command, h.command .. " rearm", "with rearm: one more after each tool call")

  -- the settings file children are started with: a folder of its own, named after its content
  local sdir = util.state_dir() .. "/claude"
  rex.exec({ "rm", "-rf", sdir })
  local dryp = spawn.hooks_file(true)
  local X8 = string.rep("%x", 8)
  t.ok(type(dryp) == "string" and dryp:match("/claude/hooks%-" .. X8 .. "%-" .. X8 .. "%-%d+%.json$") ~= nil, "the settings file is <state>/claude/hooks-<adler32>-<fnv1a32>-<length>.json: " .. tostring(dryp))
  t.eq(dryp:sub(1, 1), "/", "an absolute path")
  t.eq(util.exists(dryp), false, "a dry run writes nothing")
  local sp1 = spawn.hooks_file(false)
  t.eq(sp1, dryp, "a launch names the same file")
  local st = rex.json.decode(util.read_file(sp1) or "") or {}
  t.eq(st.hooks and st.hooks.Stop and st.hooks.Stop[1].hooks[1].command, h.command, "it holds the hook entries")
  t.eq(st.hooks and st.hooks.PostToolUse and st.hooks.PostToolUse[1].hooks[1].command, h.command .. " rearm", "with the entry after tool calls")
  t.eq(st.hooks and st.hooks.SessionStart and st.hooks.SessionStart[1].hooks[1].asyncRewake, true, "as hooks that can wake the session")
  local held = util.read_file(sp1)
  t.eq(#held, tonumber(sp1:match("%-(%d+)%.json$")), "the name ends in the length of the text in bytes")
  local warned = {}
  local realwarn = util.warn
  util.warn = function(m) warned[#warned + 1] = m end
  spawn.hooks_file(false)
  local quiet = #warned
  util.write_file(sp1, held .. " ")
  local again = spawn.hooks_file(false)
  util.warn = realwarn
  t.eq(quiet, 0, "a file that holds what it should: no warning")
  t.eq(again, sp1, "a file that does not hold what it should is written again")
  t.eq(util.read_file(sp1), held, "with the entries, before it is used")
  t.eq(warned, { "the hook settings file " .. sp1 .. " did not hold what it should and was written again" }, "and spawn warns that it was")

  -- C60a: the checksums of the name
  t.eq({ spawn.fnv1a32(""), spawn.fnv1a32("a"), spawn.fnv1a32("foobar") }, { "811c9dc5", "e40c292c", "bf9cf968" }, "FNV-1a 32 of three known texts (python3, the same algorithm)")
  t.eq(spawn.adler32("Wikipedia"), "11e60398", "Adler-32 of a known text")
  local ta, tb = spawn.hooks_text("/tmp/aca"), spawn.hooks_text("/tmp/bab")
  t.eq(spawn.adler32(ta), spawn.adler32(tb), "the texts for /tmp/aca and /tmp/bab have the same Adler-32 (the reviewers' case)")
  t.ok(spawn.hooks_name(ta) ~= spawn.hooks_name(tb), "but different file names: " .. spawn.hooks_name(ta) .. " " .. spawn.hooks_name(tb))

  -- C60c: a relative state folder still gives an absolute path
  do
    local realsd, args = util.state_dir, rex.args
    local saved = { real = args.state_real, cwd = args.cwd }
    local paths = {}
    local okc, cerr = pcall(function()
      util.state_dir = function() return "rel/state" end
      args.state_real, args.cwd = "/where/it/really/is", "/the/cwd"
      paths[1] = spawn.hooks_file(true)
      args.state_real = nil
      paths[2] = spawn.hooks_file(true)
      args.cwd = nil
      paths[3] = { spawn.hooks_file(true) }
    end)
    util.state_dir = realsd
    args.state_real, args.cwd = saved.real, saved.cwd
    t.ok(okc, "the relative-folder checks ran: " .. tostring(cerr))
    t.ok(type(paths[1]) == "string" and paths[1]:sub(1, #"/where/it/really/is/claude/hooks-") == "/where/it/really/is/claude/hooks-", "a relative state folder: under the folder the wrapper found (" .. tostring(paths[1]) .. ")")
    t.ok(type(paths[2]) == "string" and paths[2]:sub(1, #"/the/cwd/rel/state/claude/hooks-") == "/the/cwd/rel/state/claude/hooks-", "without it: under the command's folder (" .. tostring(paths[2]) .. ")")
    t.ok(paths[3] and paths[3][1] == nil and tostring(paths[3][2]):find("not an absolute path", 1, true) ~= nil, "with neither: no path, and why (" .. tostring(paths[3] and paths[3][2]) .. ")")
  end
  rex.exec({ "rm", "-rf", root })
  rex.exec({ "rm", "-rf", sdir })
end
