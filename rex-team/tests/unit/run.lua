-- ==============================================================================
--  Title        : rex-team unit tests: harness
--  File         : rex-team/tests/unit/run.lua
--  Description  : Loads each test file and counts its assertions. Run by
--                 tests/run-unit.sh under "rex do" (Rex's own Lua 5.1).
--  Author       : Sergio Farfan <sergio.farfan@gmail.com>
--  Version      : 0.10.0
--  Created      : 2026-12-04
--  Updated      : 2026-12-28
--  License      : MIT (see LICENSE)
--  Repository   : https://github.com/sergio-farfan/rex-team
--  Runtime      : Lua 5.1 under "rex do" (Rex CLI)
-- ==============================================================================

-- The tests write and delete in the state folder, so it must be a scratch
-- one: tests/run-unit.sh makes it. Never the real one.
do
  local st = os.getenv("REX_TEAM_STATE") or ""
  local real = (os.getenv("HOME") or "") .. "/.local/state/rex-team"
  if st == "" or st:sub(1, #real) == real or not (rex.args and rex.args.lib and rex.args.dir) then
    io.stderr:write("run the unit tests with tests/run-unit.sh (REX_TEAM_STATE must name a scratch folder)\n")
    rex.stop(2)
  end
end

package.path = rex.args.lib .. "/?.lua;" .. package.path
local util = require("rexteam.util")

-- The guard binds to the folder the runner made (tests/scratch.lua): the
-- marker holds that folder's resolved path, and the registry lies inside it.
do
  local why = dofile(util.root() .. "/tests/scratch.lua")(util.state_dir(), os.getenv("REX_TEAM_TEMPLATES") or "")
  if why then
    io.stderr:write("run the unit tests with tests/run-unit.sh (" .. why .. ")\n")
    rex.stop(2)
  end
end
local dir = rex.args.dir

local FILES = { "util_test", "message_test", "templates_test", "registry_test", "agents_test", "confirm_test", "actions_test", "watcher_test", "guard_test", "outbox_test", "inbox_test", "runtime_test", "tabs_test", "board_test" }
FILES[#FILES + 1] = "parity_test"

-- The counters live in a table, not in plain locals: in Rex's Lua an error
-- caught by pcall cuts the link between this chunk's locals and the closures
-- made before it (see runtime_test.lua), and t.fails catches errors.
local S = { pass = 0, fail = 0, skip = 0, current = "?" }

local function show(v)
  if type(v) ~= "table" then
    return type(v) == "string" and string.format("%q", v) or tostring(v)
  end
  local keys = {}
  for k in pairs(v) do
    keys[#keys + 1] = k
  end
  table.sort(keys, function(a, b)
    return tostring(a) < tostring(b)
  end)
  local parts = {}
  for _, k in ipairs(keys) do
    parts[#parts + 1] = tostring(k) .. "=" .. show(v[k])
  end
  return "{" .. table.concat(parts, ", ") .. "}"
end

local function same(a, b)
  if type(a) ~= type(b) then
    return false
  end
  if type(a) ~= "table" then
    return a == b
  end
  for k, v in pairs(a) do
    if not same(v, b[k]) then
      return false
    end
  end
  for k in pairs(b) do
    if a[k] == nil then
      return false
    end
  end
  return true
end

local t = {}

local function record(okay, label, detail)
  if okay then
    S.pass = S.pass + 1
  else
    S.fail = S.fail + 1
    print("FAIL " .. S.current .. ": " .. tostring(label) .. (detail and (" -- " .. detail) or ""))
  end
end

function t.eq(got, want, label)
  record(same(got, want), label, "got " .. show(got) .. ", want " .. show(want))
end

-- A check that cannot run here (outside a Rex pane): one clear line, counted.
function t.skip(why)
  S.skip = S.skip + 1
  print("SKIP " .. S.current .. ": " .. tostring(why))
end

function t.ok(cond, label)
  record(cond and true or false, label, "condition is " .. tostring(cond))
end

-- fn must raise an error whose message matches the Lua pattern.
function t.fails(fn, pattern, label)
  local okay, err = pcall(fn)
  if okay then
    record(false, label, "no error raised")
  else
    record(tostring(err):find(pattern) ~= nil, label, "error was " .. tostring(err) .. ", want match " .. pattern)
  end
end

for _, name in ipairs(FILES) do
  S.current = name
  local chunk, err = loadfile(dir .. "/" .. name .. ".lua")
  if not chunk then
    record(false, "load", tostring(err))
  else
    local okay, fn = pcall(chunk)
    if not okay or type(fn) ~= "function" then
      record(false, "file must return a function", tostring(fn))
    else
      local ran, rerr = pcall(fn, t)
      if not ran then
        record(false, "test file crashed", tostring(rerr))
      end
    end
  end
end

print(string.format("UNIT pass=%d fail=%d skip=%d", S.pass, S.fail, S.skip))
rex.stop(S.fail > 0 and 1 or 0)
