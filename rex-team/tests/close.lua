-- rex-team tests: closes a pane of this session, the way the operator would.
-- Usage: rex do close.lua block=<block id>
local r, err = rex.call("block.close", { block_id = rex.args.block, session_id = rex.session_id })
print(r and "closed" or ("failed: " .. tostring(err)))
rex.stop(r and 0 or 1)
