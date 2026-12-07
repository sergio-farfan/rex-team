-- ==============================================================================
--  Title        : rex-team unit tests: the guard of the test-only scripts
--  File         : rex-team/tests/unit/guard_test.lua
--  Description  : Lua 5.1, run by run.lua under "rex do" (tests/run-unit.sh).
--  Author       : Sergio Farfan <sergio.farfan@gmail.com>
--  Version      : 0.6.0
--  Created      : 2026-12-05
--  Updated      : 2026-12-05
--  License      : MIT (see LICENSE)
--  Repository   : https://github.com/sergio-farfan/rex-team
--  Runtime      : Lua 5.1 under "rex do" (Rex CLI)
-- ==============================================================================

local util = require("rexteam.util")

return function(t)
  local check = dofile(util.root() .. "/tests/scratch.lua")
  t.eq(check(util.state_dir()), nil, "the unit run's own state folder passes")
  local base = util.state_dir() .. "/guard"
  local function sh(script, ...)
    return rex.exec({ "sh", "-c", script, "sh", ... })
  end
  sh('rm -rf "$1" && mkdir -p "$1/a" "$1/b" "$1/outside"', base)
  local real_a = (sh('cd "$1" && pwd -P', base .. "/a").stdout or ""):match("^%s*(.-)%s*$")
  local M = base .. "/a/.rex-team-test-scratch"

  t.ok(tostring(check(base .. "/a")):find("no .rex-team-test-scratch marker", 1, true) ~= nil, "no marker: refused")

  sh('printf "%s\n" "$2" >"$1/elsewhere-marker" && ln -s "$1/elsewhere-marker" "$3"', base, real_a, M)
  t.ok(tostring(check(base .. "/a")):find("not a link", 1, true) ~= nil, "a marker that is a link: refused")
  os.remove(M)

  sh('printf "%s\n" "$2" >"$1"', M, "/some/other/folder")
  t.ok(tostring(check(base .. "/a")):find("names another folder", 1, true) ~= nil, "a marker naming another path: refused")

  sh('printf "%s\n" "$2" >"$1"', M, real_a)
  t.eq(check(base .. "/a"), nil, "a good folder passes")

  sh('ln -s "$1/a" "$1/alink"', base)
  t.eq(check(base .. "/alink"), nil, "the same folder reached through a link passes (it is the same scratch folder)")

  sh('ln -s "$1/outside" "$1/a/agents"', base)
  t.ok(tostring(check(base .. "/a")):find("leads outside the state folder", 1, true) ~= nil, "agents as a link to a folder outside: refused")
  os.remove(base .. "/a/agents")
  sh('mkdir -p "$1/a/agents"', base)
  t.eq(check(base .. "/a"), nil, "an agents folder inside passes")

  -- H4 (C17): the templates folder the unit runner gives
  t.eq(check(util.state_dir(), os.getenv("REX_TEAM_TEMPLATES") or ""), nil, "the unit run's own templates folder passes")
  t.ok(tostring(check(base .. "/a", "")):find("REX_TEAM_TEMPLATES is not set", 1, true) ~= nil, "templates unset: refused")
  t.ok(tostring(check(base .. "/a", base .. "/outside")):find("not the runner's", 1, true) ~= nil, "templates elsewhere: refused")
  sh('mkdir -p "$1/templates"', base)
  t.eq(check(base .. "/a", base .. "/templates"), nil, "templates as the runner lays it out (beside the state folder): passes")
  t.eq(check(base .. "/a"), nil, "no templates given (adopt-apply.lua): not checked")

  t.ok(tostring(check(base .. "/missing")):find("cannot be entered", 1, true) ~= nil, "a folder that does not exist: refused")
  t.ok(check("") ~= nil, "no folder: refused")
  sh('rm -rf "$1"', base)
end
