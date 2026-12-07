-- ==============================================================================
--  Title        : rex-team unit tests: confirm (the operator's confirmation)
--  File         : rex-team/tests/unit/confirm_test.lua
--  Description  : Lua 5.1, run by run.lua under "rex do" (tests/run-unit.sh).
--  Author       : Sergio Farfan <sergio.farfan@gmail.com>
--  Version      : 0.6.0
--  Created      : 2026-12-05
--  Updated      : 2026-12-06
--  License      : MIT (see LICENSE)
--  Repository   : https://github.com/sergio-farfan/rex-team
--  Runtime      : Lua 5.1 under "rex do" (Rex CLI)
-- ==============================================================================

local util = require("rexteam.util")
local confirm = require("rexteam.confirm")

local OLD = "block:11111111-0000-4000-8000-0000000000aa"
local NEW = "block:22222222-0000-4000-8000-0000000000bb"
local PANE = "block:33333333-0000-4000-8000-0000000000cc"

return function(t)
  -- wording: Cancel first, so Return on the untouched list cancels
  for _, kind in ipairs({ "adopt" }) do
    local items = confirm.items(kind, { "p1-rev" })
    t.eq(#items, 2, kind .. ": two rows")
    t.eq(items[1].id, "cancel", kind .. ": Cancel is the first row")
    t.eq(items[1].title, "Cancel", kind .. ": its title")
    t.eq(items[1].subtitle, "Nothing changes", kind .. ": its subtitle")
    t.eq(items[2].id, confirm.YES, kind .. ": the confirming row is second")
  end
  t.eq(confirm.YES, "yes", "the confirming id")
  t.eq(confirm.TIMEOUT, 120, "a question waits 120 seconds")
  local a = confirm.items("adopt", { "p1-a", "p1-b" })
  t.eq(a[2].title, "Move them (not shown to be the same conversation)", "adopt: the confirming row's wording")
  t.eq(a[2].subtitle, "p1-a, p1-b", "adopt: the names in the subtitle")
  t.eq(confirm.items("silent", { "p1-mute" }), nil, "silent: no rows (typing into a program that reports no state cannot be confirmed)")
  t.eq(confirm.title("silent", { pane = PANE, prog = "codex" }), nil, "silent: no title")
  t.eq(confirm.items("other", {}), nil, "no rows for an unknown kind")
  local ids = { OLD, NEW, PANE }
  t.eq(confirm.title("adopt", { count = 2, old = confirm.label(OLD, ids), new = confirm.label(NEW, ids) }), "rex-team: move 2 agent(s) from pane 0000aa to pane 0000bb?", "adopt title: count and short pane ids")
  -- labels: the full id when another pane has the same short form (F3)
  local TW1 = "block:aaaaaaaa-0000-4000-8000-000000abcdef"
  local TW2 = "block:bbbbbbbb-0000-4000-8000-000000abcdef"
  local tw = { TW1, TW2, OLD }
  t.eq(confirm.label(TW1, tw), TW1, "a pane whose short form another pane shares: its full id")
  t.eq(confirm.label(OLD, tw), "0000aa", "another pane: still the short form")
  t.eq(confirm.label(TW1, { TW1 }), "abcdef", "itself alone: the short form")
  t.eq(confirm.title("adopt", { count = 1, old = confirm.label(TW1, tw), new = confirm.label(TW2, tw) }), "rex-team: move 1 agent(s) from pane " .. TW1 .. " to pane " .. TW2 .. "?", "two panes with the same last six digits: both full ids in the title")

  -- same_children (F8): the command's side of a yes
  t.eq(confirm.same_children({ "a", "b" }, { "b", "a" }, { "a", "b" }), true, "all three the same ids")
  t.eq(confirm.same_children({ "a", "b" }, { "a" }, { "a", "b" }), false, "the reply showed one fewer")
  t.eq(confirm.same_children({ "a", "b", "c" }, { "a", "b" }, { "a", "b" }), false, "a child was added after the reply")
  t.eq(confirm.same_children({ "a" }, { "a" }, { "a", "b" }), false, "a child went away since before the question")
  t.eq(confirm.same_children({ "a" }, nil, { "a" }), false, "reply kids missing")
  t.eq(confirm.same_children({ "a" }, "a", { "a" }), false, "reply kids not a list")
  t.eq(confirm.same_children({ "a", "a" }, { "a", "b" }, { "a", "a" }), false, "duplicates are not another id")

  -- names: controls stripped, each cut to 24, the line to 120
  t.eq(confirm.names_line({ "a\27]0;x\7b", "c\nd\te" }), "a]0;xb, cde", "control characters (newline and tab too) are removed")
  local long = string.rep("n", 40)
  local one = confirm.names_line({ long })
  t.eq(#one, 24, "one name is cut to 24 characters")
  local many = {}
  for i = 1, 20 do
    many[#many + 1] = string.rep(string.char(96 + i), 20)
  end
  t.eq(#confirm.names_line(many), 120, "the whole line is cut to 120 characters")
  t.eq(confirm.names_line(nil), "", "no names: an empty line")

  -- answer: only the confirming id is a yes
  t.eq({ confirm.answer("yes") }, { true }, "the confirming id is a yes")
  t.eq({ confirm.answer("cancel") }, { false, "cancelled" }, "Cancel")
  t.eq({ confirm.answer(nil, "cancelled") }, { false, "cancelled" }, "cancelled")
  t.eq({ confirm.answer(nil, "timeout") }, { false, "timeout" }, "timeout")
  t.eq({ confirm.answer(nil, "no_client") }, { false, "no_client" }, "no client")
  t.eq({ confirm.answer(nil, "unsupported") }, { false, "unsupported" }, "unsupported")
  t.eq({ confirm.answer(nil, "busy") }, { false, "busy" }, "busy")
  t.eq({ confirm.answer(nil, "failed") }, { false, "failed" }, "failed")
  t.eq({ confirm.answer(nil) }, { false, "cancelled" }, "nil without a reason")
  t.eq({ confirm.answer({ text = "yes" }) }, { false, "other" }, "a typed text, even 'yes', is no yes")
  t.eq({ confirm.answer({ "yes" }) }, { false, "other" }, "a list is no yes")
  t.eq({ confirm.answer("YES") }, { false, "other" }, "another string is no yes")
  t.eq({ confirm.answer("yes ") }, { false, "other" }, "nor one with a space")
  t.eq({ confirm.answer(true) }, { false, "other" }, "nor true")
  t.eq({ confirm.answer(nil, "strange") }, { false, "other" }, "an unknown reason")

  -- same_set
  t.eq(confirm.same_set({ "a", "b" }, { "b", "a" }), true, "same strings in another order")
  t.eq(confirm.same_set({}, {}), true, "two empty lists")
  t.eq(confirm.same_set({ "a" }, { "a", "b" }), false, "one more")
  t.eq(confirm.same_set({ "a", "a" }, { "a", "b" }), false, "a repeat is not another string")
  t.eq(confirm.same_set({ "a" }, nil), false, "nil is no list")
  t.eq(confirm.same_set({ 1 }, { 1 }), false, "numbers are not strings")

  -- nonce: letters, digits and hyphens, 16 to 80 characters; also without /dev/urandom
  local n1, n2 = confirm.nonce(), confirm.nonce()
  local m1 = n1:match("^[%x]+$")
  t.ok(m1 ~= nil and #n1 == 32, "32 hex digits from /dev/urandom: " .. n1)
  t.ok(n1 ~= n2, "two nonces differ")
  do
    local real_open = io.open
    local N = {}
    io.open = function(p, m)
      if p == "/dev/urandom" then
        return nil, "stubbed away"
      end
      return real_open(p, m)
    end
    local okn, nerr = pcall(function()
      N.a = confirm.nonce()
      N.b = confirm.nonce()
    end)
    io.open = real_open
    t.ok(okn, "the fallback ran: " .. tostring(nerr))
    local ma = tostring(N.a):match("^[%w%-]+$")
    t.ok(ma ~= nil and #N.a >= 16 and #N.a <= 80, "the fallback is what the action accepts: " .. tostring(N.a))
    t.ok(N.a ~= N.b, "and two of them differ")
  end

  -- ask: granted only for the exact reply
  do
    local real_call = rex.call
    local C = { calls = {} }
    rex.call = function(method, args)
      C.calls[#C.calls + 1] = { method = method, args = args }
      return C.reply(args)
    end
    local function granted(args, change)
      local a2 = args.args
      local r = { granted = true, kind = a2.kind, nonce = a2.nonce, old = a2.old, new = a2.new, kids = { "block:1" } }
      for k, v in pairs(change or {}) do
        r[k] = v
      end
      return { result = r }
    end
    local okc, cerr = pcall(function()
      C.reply = function(args) return granted(args) end
      C.r1 = { confirm.ask("adopt", { old = OLD, new = NEW }) }
      C.first = C.calls[1]
      C.reply = function(args) return granted(args) end
      C.calls_before = #C.calls
      C.silent = { confirm.ask("silent", { pane = PANE }) }
      C.unknown = { confirm.ask("allow", { pane = PANE }) }
      C.nokind = { confirm.ask(nil, {}) }
      C.calls_after = #C.calls
      C.reply = function(args) return granted(args, { nonce = "0123456789abcdef0123" }) end
      C.wrong_nonce = { confirm.ask("adopt", { old = OLD, new = NEW }) }
      C.reply = function(args) return granted(args, { kind = "silent" }) end
      C.wrong_kind = { confirm.ask("adopt", { old = OLD, new = NEW }) }
      C.reply = function(args) return granted(args, { new = PANE }) end
      C.changed_id = { confirm.ask("adopt", { old = OLD, new = NEW }) }
      C.reply = function(args) return granted(args, { old = PANE }) end
      C.changed_old = { confirm.ask("adopt", { old = OLD, new = NEW }) }
      C.reply = function(args) return granted(args, { granted = "true" }) end
      C.not_true = { confirm.ask("adopt", { old = OLD, new = NEW }) }
      C.reply = function(args) return granted(args, { granted = 1 }) end
      C.one = { confirm.ask("adopt", { old = OLD, new = NEW }) }
      C.reply = function() return { result = { granted = false, why = "state" } } end
      C.refused = { confirm.ask("adopt", { old = OLD, new = NEW }) }
      C.reply = function() return nil, "stream response from client.action failed: boom (status=500 code=internal)" end
      C.err = { confirm.ask("adopt", { old = OLD, new = NEW }) }
      C.reply = function() return nil, 'stream response "control-3" failed: action team_confirm not found (status=404 code=not_found)' end
      C.notfound = { confirm.ask("adopt", { old = OLD, new = NEW }) }
      C.reply = function() return nil, 'stream response "control-3" failed: rex-team: block call: code=not_found in the middle (status=500 code=internal)' end
      C.midfound = { confirm.ask("adopt", { old = OLD, new = NEW }) }
      C.reply = function() return nil, 'stream response "control-3" failed: session gone (status=404 code=session_not_found)' end
      C.nosession = { confirm.ask("adopt", { old = OLD, new = NEW }) }
      C.reply = function() return nil, 'stream response "control-3" failed: not attached (status=409 code=conflict)' end
      C.conflict = { confirm.ask("adopt", { old = OLD, new = NEW }) }
      C.reply = function() return nil, string.rep("x", 400) end
      C.long = { confirm.ask("adopt", { old = OLD, new = NEW }) }
      C.reply = function() return {} end
      C.empty = { confirm.ask("adopt", { old = OLD, new = NEW }) }
      C.reply = function() error("raised") end
      C.raised = { confirm.ask("adopt", { old = OLD, new = NEW }) }
    end)
    rex.call = real_call
    t.ok(okc, "the ask checks ran: " .. tostring(cerr))
    t.eq(C.first and C.first.method, "client.action", "ask calls client.action")
    local a1 = C.first and C.first.args or {}
    t.eq(a1.action, "team_confirm", "for the team_confirm action")
    t.eq(a1.args and a1.args.kind, "adopt", "with the kind")
    t.eq(a1.args and a1.args.old, OLD, "the old pane")
    t.eq(a1.args and a1.args.new, NEW, "the new pane")
    t.eq(a1.args and a1.args.state, util.state_dir(), "and this command's state folder")
    t.eq(a1.session_id, nil, "no session_id in the call (Rex would want this connection attached to it)")
    t.eq(a1.args and a1.args.session, rex.session_id, "the caller's session goes as an argument")
    t.ok(type(C.r1[1]) == "table" and C.r1[1].granted == true, "the exact reply grants an adopt")
    t.eq(C.silent[1], nil, "ask(silent) is no yes")
    t.ok(type(C.silent[2]) == "string" and C.silent[2] ~= "", "ask(silent) gives a reason")
    t.eq({ C.unknown[1], C.nokind[1] }, {}, "ask of an unknown kind or no kind is no yes")
    t.eq(C.calls_after, C.calls_before, "ask(silent) and the other kinds call nothing (no rex.call)")
    t.eq(C.wrong_nonce, { nil, "the answer was not for this question" }, "a wrong nonce is no yes")
    t.eq(C.wrong_kind, { nil, "the answer was not for this question" }, "a wrong kind is no yes")
    t.eq(C.changed_id[1], nil, "a changed new pane is no yes")
    t.eq(C.changed_old[1], nil, "a changed old pane is no yes")
    t.eq(C.not_true, { nil, "not granted" }, "granted must be exactly true, not 'true'")
    t.eq(C.one[1], nil, "nor 1")
    t.eq(C.refused, { nil, "state" }, "the action's reason is passed on")
    t.ok(C.err[1] == nil and tostring(C.err[2]):find("boom", 1, true) ~= nil, "an error is no yes, and its text is shown")
    t.ok(C.notfound[1] == nil and tostring(C.notfound[2]):find("does not have rex-team's team_confirm action", 1, true) ~= nil, "not_found as Rex's code at the end: the server lacks the action")
    t.ok(C.midfound[1] == nil and tostring(C.midfound[2]):find("does not have", 1, true) == nil and tostring(C.midfound[2]):find("code=internal", 1, true) ~= nil, "code=not_found in the middle of an action error is passed on as it is")
    t.ok(C.nosession[1] == nil and tostring(C.nosession[2]):find("session_not_found", 1, true) ~= nil and tostring(C.nosession[2]):find("does not have", 1, true) == nil, "session_not_found is passed on, not read as a missing action")
    t.ok(C.conflict[1] == nil and tostring(C.conflict[2]):find("code=conflict", 1, true) ~= nil, "conflict is passed on")
    t.ok(C.long[1] == nil and #C.long[2] == 160, "a long error is cut to 160 characters")
    t.eq(C.empty[1], nil, "a reply without a result is no yes")
    t.eq(C.raised[1], nil, "a call that raises is no yes")
  end
end
