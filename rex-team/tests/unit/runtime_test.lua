-- ==============================================================================
--  Title        : rex-team unit tests: what the code relies on in Rex's Lua
--  File         : rex-team/tests/unit/runtime_test.lua
--  Description  : Lua 5.1, run by run.lua under "rex do" (tests/run-unit.sh).
--  Author       : Sergio Farfan <sergio.farfan@gmail.com>
--  Version      : 0.9.0
--  Created      : 2026-12-04
--  Updated      : 2026-12-17
--  License      : MIT (see LICENSE)
--  Repository   : https://github.com/sergio-farfan/rex-team
--  Runtime      : Lua 5.1 under "rex do" (Rex CLI)
-- ==============================================================================

-- These pin down the runtime itself. If one fails after a Rex update, read
-- the comment: either Rex changed (then change the pin and say so in the
-- notes), or the code may be relying on the old behaviour.
-- 4 Dec 2026: the Rex update of that day ("rex version": 1.0.1, API revision
-- 31) removed the two differences from Lua 5.1 that 0.1.0-preview.25 had, and
-- the first and the third pin below were changed to Lua 5.1's behaviour. On
-- the older Rex those two fail; the code works on both.
return function(t)
  -- In rex 0.1.0-preview.25 an error caught by pcall detached the open
  -- upvalues of running functions (not Lua 5.1 behaviour; probed 4 Dec 2026):
  -- this gave 1. The code keeps shared state in tables because of it, and
  -- the tables are correct on both.
  local n = 0
  local function inc() n = n + 1 end
  inc()
  pcall(error, "x")
  inc()
  t.eq(n, 2, "a local shared with a closure stays shared after a caught error, as in Lua 5.1 (rex 0.1.0-preview.25 gave 1)")
  local S = { n = 0 }
  local function incS() S.n = S.n + 1 end
  incS()
  pcall(error, "x")
  incS()
  t.eq(S.n, 2, "a table field stays shared after a caught error")

  -- In rex 0.1.0-preview.25 string.match gave no value at all on a miss
  -- (Lua 5.1 gives one nil), so a match is never passed straight to tonumber
  -- or tostring: spawn.lua's lock code did, and failed on a lock file
  -- without a time stamp. Assigning it to a local first is right on both.
  local count = select("#", ("abc"):match("x"))
  t.eq(count, 1, "a failed match gives one nil, as in Lua 5.1 (rex 0.1.0-preview.25 gave no value)")
  local miss = ("abc"):match("(%d+)")
  t.eq(miss, nil, "assigned to a local, a failed match is nil")
  t.eq(("abc"):match("(%d+)") or "none", "none", "and 'or' sees it as nil")
  t.eq(tonumber(nil), nil, "tonumber(nil) is nil")

  -- rex.json.decode answers nil and a message for bad input; it does not raise
  local okay, v, msg = pcall(rex.json.decode, "not json {")
  t.ok(okay, "json.decode does not raise on bad input")
  t.eq(v, nil, "json.decode of bad input is nil")
  t.ok(msg ~= nil, "json.decode of bad input gives a message")
  t.eq(rex.json.decode("42"), 42, "json.decode of a scalar")

  -- an empty table encodes as {} (so main.lua prints [] itself for empty lists)
  t.eq(rex.json.encode({}), "{}", "an empty table encodes as an object")

  -- os.remove deletes an empty folder (the launch lock is one) and refuses a full one
  local d = os.getenv("REX_TEAM_STATE") .. "/rmtest"
  rex.exec({ "mkdir", "-p", d .. "/sub" })
  local f = io.open(d .. "/sub/file", "w")
  f:write("x")
  f:close()
  t.ok(not os.remove(d .. "/sub"), "os.remove refuses a folder that is not empty")
  t.ok(os.remove(d .. "/sub/file"), "os.remove removes a file")
  t.ok(os.remove(d .. "/sub"), "os.remove removes an empty folder")
  os.remove(d)

  -- os.rename(p, p) tells whether something is at a path without opening it
  -- (util.present; contract 8, probed on the updated Rex 4 Dec 2026): true
  -- for a file, also one that cannot be opened; nil and "no such file or
  -- directory" when it or its folder is missing; nil and "permission
  -- denied" when its folder cannot be entered. No error number is returned.
  do
    local util = require("rexteam.util")
    local base = os.getenv("REX_TEAM_STATE") .. "/renametest"
    rex.exec({ "mkdir", "-p", base .. "/locked" })
    local fh = io.open(base .. "/closed", "w")
    fh:write("x")
    fh:close()
    fh = io.open(base .. "/locked/inside", "w")
    fh:write("x")
    fh:close()
    rex.exec({ "chmod", "000", base .. "/closed" })
    rex.exec({ "chmod", "000", base .. "/locked" })
    local R = {}
    local okp, perr = pcall(function()
      R.opened = io.open(base .. "/closed", "r") ~= nil
      R.closed = { os.rename(base .. "/closed", base .. "/closed") }
      R.missing = { os.rename(base .. "/nothing", base .. "/nothing") }
      R.nofolder = { os.rename(base .. "/nofolder/x", base .. "/nofolder/x") }
      R.locked = { os.rename(base .. "/locked/inside", base .. "/locked/inside") }
      R.present = { util.present(base .. "/closed"), util.present(base .. "/nothing"), util.present(base .. "/nofolder/x"), util.present(base .. "/locked/inside") }
    end)
    rex.exec({ "chmod", "700", base .. "/locked" })
    rex.exec({ "chmod", "600", base .. "/closed" })
    rex.exec({ "rm", "-rf", base })
    t.ok(okp, "the rename probes ran: " .. tostring(perr))
    t.eq(R.opened, false, "a file of mode 000 cannot be opened (the test means something)")
    t.eq(R.closed and R.closed[1], true, "os.rename(p, p) is true for a file that cannot be opened")
    t.ok(R.missing and R.missing[1] == nil and tostring(R.missing[2]):lower():find("no such file or directory", 1, true) ~= nil, "a missing file: nil and no such file or directory (" .. tostring(R.missing and R.missing[2]) .. ")")
    t.ok(R.nofolder and R.nofolder[1] == nil and tostring(R.nofolder[2]):lower():find("no such file or directory", 1, true) ~= nil, "a missing folder: the same (" .. tostring(R.nofolder and R.nofolder[2]) .. ")")
    t.ok(R.locked and R.locked[1] == nil and tostring(R.locked[2]):lower():find("permission denied", 1, true) ~= nil, "a folder that cannot be entered: nil and permission denied (" .. tostring(R.locked and R.locked[2]) .. ")")
    t.eq(R.locked and type(R.locked[3]), "nil", "and no error number")
    t.eq(R.present and { R.present[1], R.present[2], R.present[3], R.present[4] == nil }, { true, false, false, true }, "util.present: there, missing, missing, cannot be told")
  end

  -- %s is ASCII white space only: byte 160 (the second byte of a no-break
  -- space in UTF-8) is not matched, so message.check maps such runs itself
  t.eq(("\160"):find("%s"), nil, "%s does not match byte 160")
  t.eq(("\194\160"):match("^%s+$"), nil, "nor a no-break space")

  -- string.format with a zero-padded float (the outbox file names)
  t.eq(string.format("%015.0f-%06d", 1796371200123, 7), "001796371200123-000007", "zero-padded millisecond stamp")

  -- a script knows its session and pane; io.stderr exists
  if rex.session_id then
    t.ok(type(rex.session_id) == "string" and rex.session_id:match("^session:") ~= nil, "rex.session_id is set in a script")
  else
    t.skip("not in a Rex pane (no rex.session_id): the session id check was not run")
  end
  t.ok(io.stderr ~= nil, "io.stderr exists")
  t.ok(rex.stop ~= nil and rex.sleep ~= nil, "rex.stop and rex.sleep exist in a script")
end
