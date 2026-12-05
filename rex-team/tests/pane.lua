-- ==============================================================================
--  Title        : rex-team tests: is a pane open
--  File         : rex-team/tests/pane.lua
--  Description  : Prints open, closed or unknown for a pane of this session.
--  Author       : Sergio Farfan <sergio.farfan@gmail.com>
--  Version      : 1.0.0
--  Created      : 2026-12-04
--  Updated      : 2026-12-05
--  License      : MIT (see LICENSE)
--  Repository   : https://github.com/sergio-farfan/rex-team
--  Runtime      : Lua 5.1 under "rex do" (Rex CLI)
-- ==============================================================================
-- rex-team tests: prints open, closed or unknown for a pane of this session.
-- Usage: rex do pane.lua block=<block id>
local r, err = rex.block.call("com.superlogical.terminal", "program_status", { block_id = rex.args.block })
if r then
  print("open")
elseif tostring(err):find("code=not_found", 1, true) then
  print("closed")
else
  print("unknown")
end
rex.stop(0)
