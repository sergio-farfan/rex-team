-- ==============================================================================
--  Title        : rex-team tests: adopt without the operator's confirmation
--  File         : rex-team/tests/adopt-apply.lua
--  Description  : Test code only: moves an old parent's children to a pane with
--                 the module's adopt function, in a scratch state folder, so
--                 that e2e.sh can test what follows an adopt (adopt --force
--                 itself asks the operator in the Rex app, which a test
--                 cannot answer). Not reachable from the rex-team command.
--  Author       : Sergio Farfan <sergio.farfan@gmail.com>
--  Version      : 0.6.0
--  Created      : 2026-12-05
--  Updated      : 2026-12-05
--  License      : MIT (see LICENSE)
--  Repository   : https://github.com/sergio-farfan/rex-team
--  Runtime      : Lua 5.1 under "rex do" (Rex CLI)
-- ==============================================================================
-- Usage: REX_TEAM_STATE=<scratch> rex do adopt-apply.lua lib=<lua dir> old=<block id> new=<block id>
-- Never on the real state folder.
do
  local st = os.getenv("REX_TEAM_STATE") or ""
  local real = (os.getenv("HOME") or "") .. "/.local/state/rex-team"
  if st == "" or st:sub(1, #real) == real or not (rex.args and rex.args.lib and rex.args.old and rex.args.new) then
    io.stderr:write("adopt-apply.lua: test code only; needs a scratch REX_TEAM_STATE and lib=, old=, new=\n")
    rex.stop(2)
  end
end
package.path = rex.args.lib .. "/?.lua;" .. package.path
local util = require("rexteam.util")
-- The guard binds to the folder the runner made (tests/scratch.lua), before
-- any other rexteam module is loaded.
do
  local why = dofile(util.root() .. "/tests/scratch.lua")(util.state_dir())
  if why then
    io.stderr:write("adopt-apply.lua: test code only; " .. why .. "\n")
    rex.stop(2)
  end
end
local registry = require("rexteam.registry")
local spawn = require("rexteam.spawn")
local old, new = rex.args.old, rex.args.new
registry.refresh()
local moved, failed = registry.adopt(registry.adoptable(old, new), old, {
  parent = new, parent_name = spawn.name_of(new), parent_session = rex.session_id,
})
print(#moved > 0 and ("adopted " .. table.concat(moved, ", ")) or "nothing adopted")
for _, f in ipairs(failed) do
  print("not adopted: " .. f.name .. " (" .. f.err .. ")")
end
rex.stop((#moved > 0 and #failed == 0) and 0 or 1)
