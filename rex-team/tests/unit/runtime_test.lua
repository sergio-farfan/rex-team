-- ==============================================================================
--  Title        : rex-team unit tests: what the code relies on in Rex's Lua
--  File         : runtime_test.lua
--  Description  : Lua 5.1, run by run.lua under "rex do" (tests/run-unit.sh).
--  Author       : Sergio Farfan
--  Version      : 2.0.0
--  Created      : 2026-12-04
-- ==============================================================================

-- These pin down the runtime itself, exactly as it is in rex 0.1.0-preview.25.
-- If one fails after a Rex update, read the comment: either Rex fixed the
-- difference (then change the pin and say so in the notes), or the code may
-- be relying on the old behaviour.
return function(t)
  -- An error caught by pcall detaches the open upvalues of running functions
  -- (not Lua 5.1 behaviour; probed 4 Dec 2026, rex 0.1.0-preview.25). The
  -- code keeps shared state in tables because of it. If this reports 2,
  -- Rex fixed it; the tables stay correct either way.
  local n = 0
  local function inc() n = n + 1 end
  inc()
  pcall(error, "x")
  inc()
  t.eq(n, 1, "a local shared with a closure is cut loose by a caught error: 1 in Rex today (Lua 5.1 gives 2)")
  local S = { n = 0 }
  local function incS() S.n = S.n + 1 end
  incS()
  pcall(error, "x")
  incS()
  t.eq(S.n, 2, "a table field stays shared after a caught error")

  -- string.match gives no value at all on a miss (Lua 5.1 gives one nil), so
  -- a match is never passed straight to tonumber or tostring: spawn.lua's
  -- lock code did, and failed on a lock file without a time stamp.
  local count = select("#", ("abc"):match("x"))
  t.eq(count, 0, "a failed match gives no value in Rex today (Lua 5.1 gives one nil)")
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

  -- string.format with a zero-padded float (the outbox file names)
  t.eq(string.format("%015.0f-%06d", 1796371200123, 7), "001796371200123-000007", "zero-padded millisecond stamp")

  -- a script knows its session and pane; io.stderr exists
  t.ok(type(rex.session_id) == "string" and rex.session_id:match("^session:") ~= nil, "rex.session_id is set in a script")
  t.ok(io.stderr ~= nil, "io.stderr exists")
  t.ok(rex.stop ~= nil and rex.sleep ~= nil, "rex.stop and rex.sleep exist in a script")
end
