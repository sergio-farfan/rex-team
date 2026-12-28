-- ==============================================================================
--  Title        : rexteam.util - shared helpers
--  File         : rex-team/lua/rexteam/util.lua
--  Description  : Small helpers shared by the rex-team commands. Holds the
--                 version.
--  Author       : Sergio Farfan <sergio.farfan@gmail.com>
--  Version      : 0.10.0
--  Created      : 2026-12-03
--  Updated      : 2026-12-28
--  License      : MIT (see LICENSE)
--  Repository   : https://github.com/sergio-farfan/rex-team
--  Runtime      : Lua 5.1: "rex do" scripts, and init.lua for the palette actions
-- ==============================================================================
-- rexteam.util: small helpers shared by the rex-team commands.
-- Runs inside Rex's Lua 5.1: "rex do" scripts, and init.lua for the palette
-- actions. No globals; every function is a field of M.
local M = {}

M.VERSION = "0.10.0"
M.TERM = "com.superlogical.terminal"
M.SHELL = "com.superlogical.terminal.shell"
M.MAX_CHILDREN = 10
M.MAX_MESSAGE = 4000 -- bytes
M.MAX_NAME = 40

function M.fail(msg)
  error("rex-team: " .. msg, 0)
end

-- True in a "rex do" script; false in init.lua (palette actions).
function M.in_script()
  return rex.stop ~= nil
end

-- A usage error: exit status 2 where the script can choose its status.
function M.usage(msg)
  if M.in_script() and io.stderr then
    io.stderr:write("rex-team: " .. msg .. "\n")
    rex.stop(2)
  end
  error("rex-team: " .. msg, 0)
end

-- A warning never goes to stdout: --json output must stay valid JSON.
function M.warn(msg)
  if M.in_script() and io.stderr then
    io.stderr:write("rex-team: warning: " .. msg .. "\n")
  elseif rex.log then
    rex.log("warn", "rex-team: " .. msg)
  end
end

function M.home()
  return os.getenv("HOME") or M.fail("HOME is not set")
end

-- The folder this copy of rex-team lives in (the one that holds lua/,
-- templates/ and the rex-team command), found from this file's own path, so
-- a second checkout runs its own watcher and templates.
local root
function M.root()
  if not root then
    local src = debug and debug.getinfo and debug.getinfo(1, "S").source or ""
    root = src:gsub("^@", ""):match("^(.*)/lua/rexteam/util%.lua$") or (M.home() .. "/bin/rex")
  end
  return root
end

-- The command as agents should type it: ~ for the home folder.
function M.command()
  local path = M.root() .. "/rex-team"
  local home = M.home()
  if path:sub(1, #home + 1) == home .. "/" then
    path = "~" .. path:sub(#home + 1)
  end
  return path
end

-- rex-team never reads or writes Herdr's files: refuse a state or template
-- folder that points into them. A check on the path as written (and see
-- real_ok below for links).
function M.not_herdr(path, what)
  local p = tostring(path):gsub("/+", "/")
  local low = p:lower() -- macOS volumes do not tell upper from lower case
  for _, bad in ipairs({ "/bin/herdr", "/.config/herdr", "/.local/state/herdr", "/.codex" }) do
    local root = (M.home() .. bad):lower()
    if low:sub(1, #root) == root then
      M.fail(what .. " points into Herdr's files (" .. p .. "): refused")
    end
  end
  if p:find("/%.%./") or p:match("/%.%.$") then
    M.fail(what .. " may not contain .. (" .. p .. ")")
  end
  return p
end

-- The rex-team command refuses such a folder before it lists anything (see
-- the wrapper) and passes where a folder really is, links followed
-- (rex.args.state_real, templates_real): that path is checked here too. Only
-- a check that passed is remembered. The watcher and the palette have only
-- the path as written.
local real_checked = {}
function M.real_ok(key, what)
  if real_checked[key] then
    return
  end
  local real = rex.args and rex.args[key]
  if type(real) == "string" and real ~= "" then
    M.not_herdr(real, what .. " (through a link)")
  end
  real_checked[key] = true
end

function M.state_dir()
  M.real_ok("state_real", "REX_TEAM_STATE")
  return M.not_herdr(os.getenv("REX_TEAM_STATE") or (M.home() .. "/.local/state/rex-team"), "REX_TEAM_STATE")
end

-- block:01a23e6e-62cc-7708-bd9b-7cf3dfcbd34f -> "cbd34f" (last 6 hex digits)
function M.short(id)
  local hex = tostring(id or ""):gsub("^%a+:", ""):gsub("%-", "")
  return hex:sub(-6)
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

function M.exists(path)
  local f = io.open(path, "r")
  if f then
    f:close()
    return true
  end
  return false
end

-- Is something at this path? Asked without opening it (a file that cannot
-- be opened is still there): os.rename(p, p) answers true when it is;
-- nil and a message ending in "no such file or directory" when it or its
-- folder is missing; nil and another message (permission denied) when the
-- folder cannot be entered (probed on Rex 1.0.1, 4 Dec 2026; see
-- runtime_test.lua). Returns true, false, or nil when it cannot be told.
function M.present(path)
  local ok, err = os.rename(path, path)
  if ok then
    return true
  end
  local e = tostring(err):lower()
  if e:find("no such file or directory", 1, true) then
    return false
  end
  if e:find("file exists", 1, true) then
    return true -- Rex 1.0.1 on macOS: a folder renamed onto itself says "file exists" (probed 17 Dec 2026)
  end
  return nil
end

-- A name no other writer uses: time, a per-process value and a counter.
local seq = 0
local salt = tostring({}):match("0x(%x+)") or tostring(os.clock()):gsub("%D", "")
function M.token()
  seq = seq + 1
  return string.format("%x-%s-%x", os.time(), salt, seq)
end

-- Write through a temporary file of its own and rename, so a reader never
-- sees half a file and two writers never share a temporary file. The file is
-- made 0600 before it gets its name (Lua has no umask or chmod: one chmod
-- process, about 35 ms), so the state never holds a file others can read.
function M.write_file(path, s)
  local tmp = path .. "." .. M.token() .. ".tmp"
  local f, err = io.open(tmp, "w")
  if not f then
    return nil, err
  end
  local wrote, werr = f:write(s)
  local closed, cerr = f:close()
  if not wrote or not closed then
    os.remove(tmp)
    return nil, tostring(werr or cerr)
  end
  local c = rex.exec({ "chmod", "600", tmp })
  if not c or not c.ok then
    os.remove(tmp)
    return nil, "chmod 600 failed: " .. tostring(c and c.stderr or "no answer")
  end
  local ok, rerr = os.rename(tmp, path)
  if not ok then
    os.remove(tmp)
    return nil, rerr
  end
  return true
end

-- Appends to a file; a file it creates is 0600 (made empty and chmodded
-- before the first write, so no text is ever in a file others can read).
function M.append_file(path, s)
  if M.present(path) == false then
    local f0, err0 = io.open(path, "a")
    if not f0 then
      return nil, err0
    end
    f0:close()
    local c = rex.exec({ "chmod", "600", path })
    if not c or not c.ok then
      os.remove(path)
      return nil, "chmod 600 failed: " .. tostring(c and c.stderr or "no answer")
    end
  end
  local f, err = io.open(path, "a")
  if not f then
    return nil, err
  end
  local wrote, werr = f:write(s)
  local closed, cerr = f:close()
  if not wrote or not closed then
    return nil, tostring(werr or cerr)
  end
  return true
end

-- A private folder: mode 0700, its files 0600. Starting a process costs 0.1
-- to 0.5 s on this kind of machine (measured 4 Dec 2026), so a folder is made
-- and tightened once and remembered with a marker file that holds its
-- version: a folder from before 0.9.0 has an empty marker, so it is tightened
-- once (itself and everything in it). The state folder itself may hold more
-- than rex-team's files (REX_TEAM_STATE=/tmp): its mode is changed only when
-- it did not exist, is empty, or already holds rex-team's marker or agents
-- folder; a folder that holds other things keeps its mode and gets no marker.
-- A folder inside the state folder makes the folders above it first, each
-- one private too ("mkdir -p -m" sets the mode of the last folder only).
-- 'st' (optional) names the state folder, for tests.
local made = {}
local PRIVATE = "700\n"

-- Forget which folders were checked (a folder may have been removed since).
function M.forget_dirs()
  made = {}
end

local function ours(st)
  if M.present(st) == false then
    return true
  end
  if M.read_file(st .. "/.keep") ~= nil or M.present(st .. "/agents") == true then
    return true
  end
  return #M.list_dir(st) == 0
end

function M.ensure_dir(path, st)
  if made[path] then
    return true
  end
  st = st or M.state_dir()
  if path ~= st and path:sub(1, #st + 1) == st .. "/" then
    local ok, err = M.ensure_dir(path:match("^(.*)/[^/]+$"), st) -- up to the state folder, each one private
    if not ok then
      return nil, err
    end
  end
  if M.read_file(path .. "/.keep") == PRIVATE then
    made[path] = true
    return true
  end
  local mine = path ~= st or ours(st)
  local r, err = rex.exec({ "mkdir", "-p", "-m", "700", path })
  if not r then
    return nil, err
  end
  if not r.ok then
    return nil, r.stderr
  end
  if not mine then
    made[path] = true -- other people's files in it: not ours to change
    return true
  end
  local mode = path == st and { "chmod", "700", path } or { "chmod", "-R", "u+rwX,go-rwx", path }
  local c = rex.exec(mode)
  if not c or not c.ok then
    return nil, "could not make " .. path .. " private: " .. tostring(c and c.stderr or "no answer")
  end
  M.write_file(path .. "/.keep", PRIVATE)
  made[path] = true
  return true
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

-- Split a command line into words: single quotes, double quotes and
-- backslashes as a POSIX shell reads them, except that inside double quotes
-- a backslash always takes the next character as it is. No expansion.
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

-- Remove control characters (ESC, CR, NUL, DEL included); keep newline and tab.
function M.strip_controls(s)
  return (s:gsub("[%z\1-\8\11-\31\127]", ""))
end

-- The running Rex server's instance id: it changes when the server restarts.
-- Read once per process; nil when the call fails.
local instance, asked = nil, false
function M.server_instance()
  if not asked then
    asked = true
    local ok, st = pcall(rex.call, "server.status", {})
    instance = ok and st and st.instance_id or nil
  end
  return instance
end

function M.split_list(s)
  local out = {}
  for w in tostring(s or ""):gmatch("[^,%s]+") do
    out[#out + 1] = w
  end
  return out
end

function M.contains(list, value)
  for _, v in ipairs(list or {}) do
    if v == value then
      return true
    end
  end
  return false
end

function M.percent_decode(s)
  return (tostring(s):gsub("%%(%x%x)", function(h)
    return string.char(tonumber(h, 16))
  end))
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
