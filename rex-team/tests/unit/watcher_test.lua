-- ==============================================================================
--  Title        : rex-team unit tests: which watcher is in service
--  File         : rex-team/tests/unit/watcher_test.lua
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
local spawn = require("rexteam.spawn")

return function(t)
  local f = spawn.watch_files()
  t.eq(f.version, util.state_dir() .. "/watch.version", "watch_files names watch.version")
  rex.exec({ "mkdir", "-p", util.state_dir() })
  local saved = {}
  for _, k in ipairs({ "owner", "beat", "version" }) do
    saved[k] = util.read_file(f[k])
  end
  local function set(owner, beat, version)
    local vals = { owner = owner, beat = beat, version = version }
    for _, k in ipairs({ "owner", "beat", "version" }) do
      local v = vals[k]
      if v then
        util.write_file(f[k], v)
      else
        os.remove(f[k])
      end
    end
  end
  local now = tostring(os.time())
  set("tok-1", now, nil)
  t.eq(spawn.watcher_current(), false, "a fresh heartbeat without watch.version (a 0.5.0 watcher): not current")
  set("tok-1", now, "0.5.0 tok-1")
  t.eq(spawn.watcher_current(), false, "another version: not current")
  set("tok-1", now, util.VERSION .. " tok-2")
  t.eq(spawn.watcher_current(), false, "this version but another token: not current")
  set("tok-1", now, util.VERSION .. " tok-1")
  t.eq(spawn.watcher_current(), true, "this version, the owner's token, a fresh heartbeat: current")
  set("tok-1", tostring(os.time() - 60), util.VERSION .. " tok-1")
  t.eq(spawn.watcher_current(), false, "an old heartbeat: not current")
  set(nil, now, util.VERSION .. " tok-1")
  t.eq(spawn.watcher_current(), false, "no owner: not current")
  set(saved.owner, saved.beat, saved.version)

  -- 0.6.0 (G3): has an older watcher left?
  local t0
  local savedlog, savedpid = util.read_file(f.log), util.read_file(f.pid)
  util.write_file(f.log, "2026-12-05 watcher tok-old leaves: superseded\n")
  t.eq(spawn.retired({ token = "tok-old" }), true, "retired: its leaving line is in watch.log")
  util.write_file(f.log, "")
  local dead = (rex.exec({ "sh", "-c", "echo $$" }).stdout or ""):match("(%d+)")
  t.eq(spawn.retired({ token = "tok-old", pid = dead }), true, "retired: its process has ended")
  local live = (rex.exec({ "sh", "-c", "echo $PPID" }).stdout or ""):match("(%d+)")
  t.eq(spawn.retired({ token = "tok-old", pid = live }), false, "not retired: no leaving line and its process is alive")
  t.eq(spawn.retired({}), false, "not retired: neither the token nor the process is known")
  t.eq(spawn.retired(nil), false, "not retired: nothing to go on")
  t0 = os.time()
  t.eq(spawn.await_retired({ token = "tok-old", pid = live }, 1), false, "await_retired: a live process without a leaving line is waited for until the limit")
  t.ok(os.time() - t0 >= 1, "await_retired: it waited")
  util.write_file(f.log, "2026-12-05 watcher tok-old leaves: superseded\n")
  t.eq(spawn.await_retired({ token = "tok-old", pid = dead }, 5), true, "await_retired: its leaving line and its process ended")
  t.eq({ spawn.await_retired({ token = "tok-old" }, 5) }, { true, "unverified" }, "await_retired: its leaving line, no process known: true, unverified")
  t0 = os.time()
  t.eq({ spawn.await_retired({ token = "tok-old", pid = live }, 1) }, { false }, "await_retired (H3): its leaving line but its process still alive at the limit: false")
  t.ok(os.time() - t0 >= 1, "await_retired (H3): it waited for the process")
  util.write_file(f.log, "")

  -- 0.6.0 (G3): ensure_watcher names the watcher it replaces, as it was
  -- before the new one started (rex.exec.start stubbed: nothing starts).
  local real_start = rex.exec.start
  local started = 0
  rex.exec.start = function()
    started = started + 1
    util.write_file(f.owner, "tok-new")
    util.write_file(f.pid, "99999")
    return {}
  end
  local okw, werr = pcall(function()
    set("tok-old", tostring(os.time()), "0.5.0 tok-old")
    util.write_file(f.pid, "4242")
    local r1 = { spawn.ensure_watcher() }
    t.eq(r1, { true, { token = "tok-old", pid = "4242" } }, "a fresh heartbeat of another version: started, and the old watcher named as it was")
    set("tok-old", tostring(os.time() - 60), "0.5.0 tok-old")
    local r2 = { spawn.ensure_watcher() }
    t.eq(r2, { true }, "no fresh heartbeat: started, no old watcher named")
    set(nil, nil, nil)
    local r3 = { spawn.ensure_watcher() }
    t.eq(r3, { true }, "no heartbeat at all: started, no old watcher named")
    local before = started
    set("tok-1", tostring(os.time()), util.VERSION .. " tok-1")
    local r4 = { spawn.ensure_watcher() }
    t.eq({ r4, started - before }, { { true }, 0 }, "a current watcher: nothing started, no old watcher named")
  end)
  rex.exec.start = real_start
  t.ok(okw, "the ensure_watcher checks ran: " .. tostring(werr))

  -- H3 (C16): a watcher whose heartbeat is old but whose process is alive
  -- and runs watch.lua is a predecessor too (rex.exec stubbed for pid 5151)
  local real_exec = rex.exec
  local X = { cmd = "rex do /x/lua/watch.lua --all lib=/x/lua\n", started = 0 }
  rex.exec = setmetatable({
    start = function()
      X.started = X.started + 1
      return {}
    end,
  }, {
    __call = function(_, argv, o)
      if argv[1] == "kill" and argv[3] == "5151" then
        return { ok = true, stdout = "" }
      elseif argv[1] == "ps" and argv[5] == "5151" then
        return { ok = true, stdout = X.cmd }
      end
      return real_exec(argv, o)
    end,
  })
  okw, werr = pcall(function()
    set("tok-old", tostring(os.time() - 600), "0.5.0 tok-old")
    util.write_file(f.pid, "5151")
    X.r1 = { spawn.ensure_watcher() }
    X.cmd = "/usr/bin/some-other-program\n"
    util.write_file(f.pid, "5151")
    X.r2 = { spawn.ensure_watcher() }
  end)
  rex.exec = real_exec
  t.eq(X.r1, { true, { token = "tok-old", pid = "5151" } }, "H3: an old heartbeat but a live watch.lua process: the predecessor is named")
  t.eq(X.r2, { true }, "H3: an old heartbeat and a live process that is not watch.lua: no predecessor")
  t.eq(X.started, 2, "H3: a new watcher was started each time")
  t.ok(okw, "the H3 predecessor checks ran: " .. tostring(werr))
  -- J2 (C16): a failed start with a known predecessor is reported, and
  -- tend_watcher (what spawn.launch and the command both call) says so and
  -- waits for a replaced watcher to leave. rex.exec and io.stderr stubbed.
  local real_stderr = io.stderr
  local J = { lines = {}, kills = 0, startok = false }
  io.stderr = { write = function(_, m) J.lines[#J.lines + 1] = m end }
  rex.exec = setmetatable({
    start = function()
      return J.startok and {} or nil
    end,
  }, {
    __call = function(_, argv, o)
      if argv[1] == "kill" and argv[3] == "6161" then
        J.kills = J.kills + 1
        return { ok = J.kills < 3, stdout = "" }
      end
      return real_exec(argv, o)
    end,
  })
  okw, werr = pcall(function()
    set("tok-old", tostring(os.time()), "0.5.0 tok-old")
    util.write_file(f.pid, "6161")
    J.r1 = { spawn.ensure_watcher() }
    J.r2 = spawn.tend_watcher()
    J.startok = true
    set("tok-old", tostring(os.time()), "0.5.0 tok-old")
    util.write_file(f.pid, "6161")
    J.n1 = #J.lines
    J.t0 = os.time()
    J.r3 = spawn.tend_watcher()
  end)
  rex.exec = real_exec
  io.stderr = real_stderr
  t.eq(J.r1, { false, "the watcher process could not be started", { token = "tok-old", pid = "6161" } }, "J2: a failed start with a known predecessor returns false, the reason and the predecessor")
  t.eq({ J.r2, J.lines[1] }, { false, "rex-team: could not start the " .. util.VERSION .. " watcher; the older watcher (pid 6161) is still running under its old rules\n" }, "J2: tend_watcher says on stderr that the older watcher is still running")
  t.eq({ J.r3, J.kills >= 3, J.lines[J.n1 + 1] }, { true, true, "rex-team: replaced a watcher of an older version\n" }, "J2: after a good start tend_watcher waits for the old watcher to leave, then says so")
  t.ok(okw, "the J2 checks ran: " .. tostring(werr))
  set(saved.owner, saved.beat, saved.version)
  for k, v in pairs({ log = savedlog, pid = savedpid }) do
    if v then util.write_file(f[k], v) else os.remove(f[k]) end
  end
end
