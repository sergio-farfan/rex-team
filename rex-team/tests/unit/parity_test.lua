-- ==============================================================================
--  Title        : rex-team unit tests: child hook state and settings (0.9.0)
--  File         : rex-team/tests/unit/parity_test.lua
--  Description  : Lua 5.1, run by run.lua under "rex do" (tests/run-unit.sh).
--                 The child hook's settings entries, the state file ls and wait
--                 read, and how a recorded state shows.
--  Author       : Sergio Farfan <sergio.farfan@gmail.com>
--  Version      : 0.9.0
--  Created      : 2026-12-17
--  Updated      : 2026-12-17
--  License      : MIT (see LICENSE)
--  Repository   : https://github.com/sergio-farfan/rex-team
--  Runtime      : Lua 5.1 under "rex do" (Rex CLI)
-- ==============================================================================

local spawn = require("rexteam.spawn")
local util = require("rexteam.util")

local P = "block:eeeeeeee-0000-4000-8000-000000000009"
local KEY = "eeeeeeee-0000-4000-8000-000000000009"

return function(t)
  -- the settings file a child is started with holds the child hook
  local text = spawn.hooks_text("/opt/rex-team")
  local s = rex.json.decode(text)
  t.ok(type(s) == "table" and type(s.hooks) == "table", "the settings text is JSON")
  local function commands(event)
    local list = {}
    for _, g in ipairs(s.hooks[event] or {}) do
      for _, h in ipairs(g.hooks) do
        list[#list + 1] = h.command
      end
    end
    return list
  end
  local helper = "python3 -I -B '/opt/rex-team/hooks/helper_hook.py'"
  t.eq(commands("StopFailure"), { helper }, "StopFailure runs the child hook")
  t.eq(commands("Notification"), { helper }, "Notification runs the child hook")
  t.ok(s.hooks.Notification[1].matcher:find("quota_auto_resume_fired", 1, true) ~= nil, "Notification is limited to the quota notifications")
  t.eq(commands("Stop"), { "'/opt/rex-team/hooks/inbox-hook'", helper }, "Stop keeps the inbox hook and adds the child hook")
  t.eq(commands("SessionStart"), { "'/opt/rex-team/hooks/inbox-hook'" }, "SessionStart is the inbox hook alone")
  t.eq(s.hooks.StopFailure[1].hooks[1].async, true, "the child hook never holds a turn up (async)")
  t.eq(s.hooks.Stop[1].hooks[1].asyncRewake, true, "the inbox hook keeps asyncRewake")
  t.eq(spawn.hooks_text("/a b/it's"):find("helper_hook.py", 1, true) ~= nil, true, "a path with a space and a quote still builds")
  t.ok(rex.json.decode(spawn.hooks_text("/a b/it's")) ~= nil, "and the text stays JSON")

  -- the state file the hook writes
  local dir = util.state_dir() .. "/helper"
  rex.exec({ "rm", "-rf", dir })
  t.eq(spawn.helper_state(P), nil, "no file: no state")
  t.eq(spawn.helper_state("nonsense"), nil, "no state for something that is no block id")
  rex.exec({ "mkdir", "-p", dir })
  util.write_file(dir .. "/" .. KEY .. ".json", '{"kind":"limit","detail":"3:45pm","at":' .. os.time() .. '}')
  local h = spawn.helper_state(P)
  t.eq(h and h.kind, "limit", "a limit record is read")
  t.eq(h and h.detail, "3:45pm", "with its reset time")
  util.write_file(dir .. "/" .. KEY .. ".json", '{"kind":"other"}')
  t.eq(spawn.helper_state(P), nil, "a record of another kind is not used")
  util.write_file(dir .. "/" .. KEY .. ".json", "not json")
  t.eq(spawn.helper_state(P), nil, "a damaged record is not used")
  util.write_file(dir .. "/" .. KEY .. ".json", '{"kind":"stopped","detail":"bad<tag>\\u0007x"}')
  t.eq(spawn.helper_state(P).detail, "badtagx", "the detail is cut down to plain characters")
  -- F3: a limit record with no time, or older than 26 hours, is not used
  util.write_file(dir .. "/" .. KEY .. ".json", '{"kind":"limit","detail":"3:45pm","at":' .. (os.time() - spawn.LIMIT_MAX_AGE - 60) .. '}')
  t.eq(spawn.helper_state(P), nil, "a limit record older than 26 hours is ignored")
  util.write_file(dir .. "/" .. KEY .. ".json", '{"kind":"limit","detail":"3:45pm","at":' .. (os.time() - 3600) .. '}')
  t.eq(spawn.helper_state(P).kind, "limit", "one an hour old is used")
  util.write_file(dir .. "/" .. KEY .. ".json", '{"kind":"limit","detail":"3:45pm"}')
  t.eq(spawn.helper_state(P), nil, "a limit record without a time is ignored")
  util.write_file(dir .. "/" .. KEY .. ".json", '{"kind":"stopped","detail":"x","at":1}')
  t.eq(spawn.helper_state(P).kind, "stopped", "a stopped record has no age limit (the next turn end clears it)")
  rex.exec({ "rm", "-rf", dir })

  -- how a record shows in ls and decides wait
  local e, r = spawn.helper_effect({ kind = "limit", detail = "3:45pm" }, "idle")
  t.eq({ e, r }, { "waiting", "waiting for a usage limit (resets 3:45pm)" }, "a usage limit waits, with its reset time")
  e, r = spawn.helper_effect({ kind = "limit", detail = "unknown" }, "none")
  t.eq({ e, r }, { "waiting", "waiting for a usage limit" }, "a limit with no known reset says no time")
  e, r = spawn.helper_effect({ kind = "limit", detail = "3pm" }, "working")
  t.eq(e, "waiting", "a limit counts even while the pane reports working")
  e, r = spawn.helper_effect({ kind = "stopped", detail = "rate_limit" }, "none")
  t.eq({ e, r }, { "blocked", "stopped: rate_limit" }, "an API error stops the child, naming the error (wait returns 4)")
  e, r = spawn.helper_effect({ kind = "stopped", detail = "limit-reset" }, "idle")
  t.eq({ e, r }, { "blocked", "stopped: limit-reset" }, "a stale limit wait is a stop that needs a follow-up")
  t.eq(spawn.helper_effect({ kind = "stopped", detail = "x" }, "working"), nil, "a child that works again is working")
  t.eq(spawn.helper_effect(nil, "idle"), nil, "no record: the pane's own state decides")
  -- F3: a pane that waits for a person wins over a limit record
  t.eq(spawn.helper_effect({ kind = "limit", detail = "3pm" }, "blocked"), nil, "a blocked pane under a limit record is blocked (wait returns 4)")
  t.eq(spawn.helper_effect({ kind = "limit", detail = "3pm" }, "error"), nil, "an error pane under a limit record is in error")
  t.eq(spawn.helper_effect({ kind = "limit", detail = "3pm" }, "gone"), nil, "a gone pane shows no limit wait")
  e = spawn.helper_effect({ kind = "limit", detail = "3pm" }, "idle")
  t.eq(e, "waiting", "an idle pane under a limit record still waits")
  -- F4: the watcher stays silent for what the hook told, in any state; not for a limit
  t.ok(spawn.watcher_silent({ kind = "stopped", detail = "x" }, "error"), "stopped record, error pane: the watcher is silent")
  t.ok(spawn.watcher_silent({ kind = "stopped", detail = "limit-reset" }, "blocked"), "stopped record, blocked pane (stale/disabled quota notification): silent too")
  t.ok(not spawn.watcher_silent({ kind = "limit", detail = "3pm" }, "blocked"), "limit record, blocked pane: the watcher notes it")
  t.ok(not spawn.watcher_silent(nil, "blocked"), "no record: the watcher notes it")
  -- F8: a stopped record is silent only while the pane has no newer blocked or error event
  local at = 1800000000 -- 2027-01-15T08:00:00Z
  local rec = { kind = "stopped", detail = "rate_limit", at = at }
  local older = { updated_at = "2027-01-15T07:59:00Z" }
  local newer = { updated_at = "2027-01-15T08:10:00Z" }
  local offset = { updated_at = "2027-01-15T09:10:00+01:00" } -- 08:10Z
  t.ok(spawn.watcher_silent(rec, "error", older), "stopped record, error pane with an older stamp: silent")
  t.ok(spawn.watcher_silent(rec, "blocked", older), "stopped record, blocked pane with an older stamp: silent")
  t.ok(not spawn.watcher_silent(rec, "blocked", newer), "a permission prompt after the stop: the watcher notes it")
  t.ok(not spawn.watcher_silent(rec, "error", newer), "a newer error event: noted")
  t.ok(not spawn.watcher_silent(rec, "blocked", offset), "a stamp with an offset is compared in UTC")
  t.ok(not spawn.watcher_silent(rec, "idle", older), "an idle pane is nothing to note (state is used)")
  t.ok(spawn.watcher_silent(rec, "blocked", nil), "no pane stamp: the record keeps its say")
  e, r = spawn.helper_effect(rec, "blocked", newer)
  t.eq(e, nil, "ls and wait: a newer permission prompt shows as the pane's own blocked state")
  e, r = spawn.helper_effect(rec, "blocked", older)
  t.eq({ e, r }, { "blocked", "stopped: rate_limit" }, "an older pane stamp: still stopped")
  e, r = spawn.helper_effect(rec, "idle", newer)
  t.eq({ e, r }, { "blocked", "stopped: rate_limit" }, "an idle pane keeps the stopped label")
end
