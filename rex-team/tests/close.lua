-- ==============================================================================
--  Title        : rex-team tests: close a pane
--  File         : rex-team/tests/close.lua
--  Description  : Closes a pane of this session, the way the operator would.
--  Author       : Sergio Farfan <sergio.farfan@gmail.com>
--  Version      : 1.0.0
--  Created      : 2026-12-04
--  Updated      : 2026-12-05
--  License      : MIT (see LICENSE)
--  Repository   : https://github.com/sergio-farfan/rex-team
--  Runtime      : Lua 5.1 under "rex do" (Rex CLI)
-- ==============================================================================
-- rex-team tests: closes a pane of this session, the way the operator would.
-- Usage: rex do close.lua block=<block id>
local r, err = rex.call("block.close", { block_id = rex.args.block, session_id = rex.session_id })
print(r and "closed" or ("failed: " .. tostring(err)))
rex.stop(r and 0 or 1)
