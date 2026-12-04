-- rexteam.agents: what an agent pane is doing, read from Rex itself
-- (OSC 7501 program status and the terminal's process table).
local util = require("rexteam.util")

local M = {}

-- Programs that count as agents for messaging (never a plain shell).
M.PROGRAMS = { claude = true, codex = true, opencode = true, pi = true, hermes = true, grok = true, kimi = true }

local function call(method, block_id, args)
  args = args or {}
  args.block_id = block_id
  return rex.block.call(util.TERM, method, args)
end
M.call = call

-- Returns the root status record's state ("working", "idle", "blocked", ...),
-- "none" when the program reported nothing, or "gone" when the pane is closed.
function M.status(block_id)
  local st, err = call("program_status", block_id)
  if not st then
    return "gone", nil, err
  end
  local root, latest
  for _, r in ipairs(st.records or {}) do
    if r.id == nil then
      root = r
    end
    if not latest or (r.updated_at or "") > (latest.updated_at or "") then
      latest = r
    end
  end
  local rec = root or latest
  return rec and rec.state or "none", rec
end

function M.process(block_id)
  return call("process", block_id)
end

-- The program in the foreground, by the name it was started as (claude, codex, ...).
function M.program(proc)
  local fg = proc and proc.foreground
  if not fg then
    return nil
  end
  local name = fg.argv0 or fg.name or ""
  return (name:gsub("^%-", ""):match("([^/]+)$"))
end

function M.is_agent(block_id)
  local proc = M.process(block_id)
  local prog = M.program(proc)
  if prog and M.PROGRAMS[prog] then
    return true, prog
  end
  local extra = os.getenv("REX_TEAM_EXTRA_AGENTS")
  if prog and extra then
    for _, p in ipairs(util.split_list(extra)) do
      if p == prog then
        return true, prog
      end
    end
  end
  return false, prog
end

-- The caller proves it runs in the pane it names: the pane's foreground
-- process must be the caller itself or one of its ancestors (passed in by the
-- rex-team wrapper from its own process tree, never from the environment).
function M.verify_caller(block_id, pids)
  local proc, err = M.process(block_id)
  if not proc then
    return false, "cannot read pane " .. tostring(block_id) .. ": " .. tostring(err)
  end
  local fg = proc.foreground and proc.foreground.pid
  for _, p in ipairs(util.split_list(pids)) do
    if tonumber(p) == fg then
      return true
    end
  end
  return false, "this process is not running in pane " .. util.short(block_id)
end

function M.bracketed_paste(block_id)
  local m = call("modes", block_id)
  for _, mode in ipairs((m and m.modes) or {}) do
    if mode.name == "bracketed_paste" then
      return mode.set == true
    end
  end
  return false
end

-- Type a message into an agent pane: one bracketed paste when the program
-- turned that mode on (keeps the lines), else one line; then Enter.
-- 'wait' pauses before Enter (rex.sleep in scripts; config actions have none).
function M.deliver(block_id, body)
  local data
  if M.bracketed_paste(block_id) then
    data = "\27[200~" .. body .. "\27[201~"
  else
    data = (body:gsub("\n", " | "))
  end
  local ok, err = call("write", block_id, { data = data })
  if not ok then
    return nil, err
  end
  if rex.sleep then
    rex.sleep(0.3)
  end
  return call("write", block_id, { data = "\r" })
end

return M
