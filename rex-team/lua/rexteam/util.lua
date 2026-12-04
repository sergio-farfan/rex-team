-- rexteam.util: small helpers shared by the rex-team commands.
-- Runs inside Rex's Lua 5.1 (rex do). No globals; every function is local to M.
local M = {}

M.TERM = "com.superlogical.terminal"
M.SHELL = "com.superlogical.terminal.shell"
M.MAX_CHILDREN = 10
M.MAX_MESSAGE = 4000

function M.fail(msg)
  error("rex-team: " .. msg, 0)
end

function M.home()
  return os.getenv("HOME") or M.fail("HOME is not set")
end

function M.state_dir()
  return os.getenv("REX_TEAM_STATE") or (M.home() .. "/.local/state/rex-team")
end

-- block:01a23e6e-62cc-7708-bd9b-7cf3dfcbd34f -> "dcbd34f"-style short id (last 6 hex digits)
function M.short(id)
  local hex = tostring(id or ""):gsub("^%a+:", ""):gsub("%-", "")
  return hex:sub(-6)
end

function M.mkdir_p(path)
  local r, err = rex.exec({ "mkdir", "-p", path })
  if not r then
    return nil, err
  end
  if not r.ok then
    return nil, r.stderr
  end
  return true
end

function M.read_file(path)
  local f = io.open(path, "r")
  if not f then
    return nil
  end
  local s = f:read("*a")
  f:close()
  return s
end

-- Write through a temporary file and rename, so a reader never sees half a file.
function M.write_file(path, s)
  local tmp = path .. ".tmp"
  local f, err = io.open(tmp, "w")
  if not f then
    return nil, err
  end
  f:write(s)
  f:close()
  return os.rename(tmp, path)
end

function M.list_dir(path)
  local r = rex.exec({ "ls", "-1", path })
  local out = {}
  if r and r.ok then
    for line in r.stdout:gmatch("[^\n]+") do
      out[#out + 1] = line
    end
  end
  return out
end

-- Split a command line the way a POSIX shell would for words, single quotes,
-- double quotes and backslashes. No expansion of any kind.
function M.shell_words(s)
  local words, cur, inword = {}, {}, false
  local i, n = 1, #s
  while i <= n do
    local c = s:sub(i, i)
    if c == '"' then
      inword = true
      i = i + 1
      while i <= n and s:sub(i, i) ~= '"' do
        local d = s:sub(i, i)
        if d == "\\" and i < n then
          i = i + 1
          d = s:sub(i, i)
        end
        cur[#cur + 1] = d
        i = i + 1
      end
      if i > n then
        return nil, "unclosed double quote"
      end
    elseif c == "'" then
      inword = true
      local j = s:find("'", i + 1, true)
      if not j then
        return nil, "unclosed single quote"
      end
      cur[#cur + 1] = s:sub(i + 1, j - 1)
      i = j
    elseif c == "\\" and i < n then
      inword = true
      i = i + 1
      cur[#cur + 1] = s:sub(i, i)
    elseif c:match("%s") then
      if inword then
        words[#words + 1] = table.concat(cur)
        cur, inword = {}, false
      end
    else
      inword = true
      cur[#cur + 1] = c
    end
    i = i + 1
  end
  if inword then
    words[#words + 1] = table.concat(cur)
  end
  return words
end

-- Remove control characters (ESC included) but keep newlines and tabs.
function M.strip_controls(s)
  return (s:gsub("[%z\1-\8\11-\31\127]", ""))
end

-- The running Rex server's instance id: it changes when the server restarts.
function M.server_instance()
  local st = rex.call("server.status", {})
  return st and st.instance_id or nil
end

function M.split_list(s)
  local out = {}
  for w in tostring(s or ""):gmatch("[^,%s]+") do
    out[#out + 1] = w
  end
  return out
end

function M.age(seconds)
  seconds = math.max(0, seconds)
  if seconds < 90 then
    return string.format("%ds", seconds)
  elseif seconds < 5400 then
    return string.format("%dm", math.floor(seconds / 60))
  end
  return string.format("%dh", math.floor(seconds / 3600))
end

return M
