-- ==============================================================================
--  Title        : rex-team tests: is this state folder a test's own
--  File         : rex-team/tests/scratch.lua
--  Description  : The guard of the test-only scripts (tests/unit/run.lua,
--                 tests/adopt-apply.lua): returns nil for a state folder the
--                 test runner made, else the reason.
--  Author       : Sergio Farfan <sergio.farfan@gmail.com>
--  Version      : 0.6.0
--  Created      : 2026-12-05
--  Updated      : 2026-12-05
--  License      : MIT (see LICENSE)
--  Repository   : https://github.com/sergio-farfan/rex-team
--  Runtime      : Lua 5.1 under "rex do" (Rex CLI)
-- ==============================================================================
-- Usage: local why = dofile(util.root() .. "/tests/scratch.lua")(util.state_dir() [, templates])
-- A folder is a test's own when, with links followed (pwd -P):
--   * it is not the real state folder ($HOME/.local/state/rex-team) and
--     neither lies inside the other;
--   * its marker .rex-team-test-scratch is a plain file, not a link, and
--     holds exactly the folder's resolved path (the runner writes it);
--   * its agents folder, when there is one, leads to a place inside it;
--   * when a templates folder is given (the unit runner gives
--     REX_TEAM_TEMPLATES, "" when unset), it is set and resolves to exactly
--     <the resolved parent of the state folder>/templates, the layout of
--     tests/run-unit.sh.
-- It stops a wrong path, another spelling and a link; not a program that
-- plants its own marker or links inside the scratch folder (such a program
-- can change the registry files directly anyway).
local SCRIPT = [[
s=$(cd "$1" 2>/dev/null && pwd -P) || { echo "the state folder cannot be entered"; exit 0; }
r=""
if [ -d "$HOME/.local/state/rex-team" ]; then
  r=$(cd "$HOME/.local/state/rex-team" 2>/dev/null && pwd -P) || r=""
fi
if [ -n "$r" ]; then
  case "$s/" in "$r/"*) echo "the state folder is the real one or lies inside it ($r)"; exit 0 ;; esac
  case "$r/" in "$s/"*) echo "the real state folder ($r) lies inside the state folder"; exit 0 ;; esac
fi
m="$1/.rex-team-test-scratch"
if [ ! -f "$m" ] || [ -L "$m" ]; then
  echo "the state folder has no .rex-team-test-scratch marker as a plain file (not a link)"; exit 0
fi
c=$(cat "$m")
if [ "$c" != "$s" ]; then
  echo "the marker names another folder than this one ($s)"; exit 0
fi
if [ -e "$1/agents" ] || [ -L "$1/agents" ]; then
  a=$(cd "$1/agents" 2>/dev/null && pwd -P) || { echo "the agents folder cannot be entered"; exit 0; }
  case "$a" in "$s"/*) ;; *) echo "the agents folder leads outside the state folder ($a)"; exit 0 ;; esac
fi
if [ "$2" = check ]; then
  [ -n "$3" ] || { echo "REX_TEAM_TEMPLATES is not set"; exit 0; }
  p=$(cd "$s/.." 2>/dev/null && pwd -P) || { echo "the parent of the state folder cannot be entered"; exit 0; }
  tp=$(cd "$3" 2>/dev/null && pwd -P) || { echo "the templates folder cannot be entered"; exit 0; }
  [ "$tp" = "$p/templates" ] || { echo "the templates folder is not the runner's ($tp, not $p/templates)"; exit 0; }
fi
echo OK
]]

return function(state_dir, templates)
  if type(state_dir) ~= "string" or state_dir == "" then
    return "no state folder"
  end
  local argv = { "sh", "-c", SCRIPT, "sh", state_dir }
  if templates ~= nil then
    argv[#argv + 1] = "check"
    argv[#argv + 1] = tostring(templates)
  end
  local r = rex.exec(argv)
  if not r or not r.ok then
    return "the check of the state folder could not run"
  end
  local said = tostring(r.stdout or ""):match("^%s*(.-)%s*$")
  if said == "OK" then
    return nil
  end
  return said ~= "" and said or "the check of the state folder said nothing"
end
