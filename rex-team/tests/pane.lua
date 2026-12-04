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
