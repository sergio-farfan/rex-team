-- ==============================================================================
--  Title        : rexteam.templates - agent roles
--  File         : rex-team/lua/rexteam/templates.lua
--  Description  : Reads role templates: Markdown files with front matter (name,
--                 description, command) and the role's instructions.
--  Author       : Sergio Farfan <sergio.farfan@gmail.com>
--  Version      : 0.9.0
--  Created      : 2026-12-03
--  Updated      : 2026-12-17 (0.9.0: profile credential filter, token from keychain or environment)
--  License      : MIT (see LICENSE)
--  Repository   : https://github.com/sergio-farfan/rex-team
--  Runtime      : Lua 5.1: "rex do" scripts, and init.lua for the palette actions
-- ==============================================================================
-- rexteam.templates: agent roles as Markdown files with front matter
-- (name, description, command), the same shape herdr-core uses, kept in
-- rex-team's own folder. The body is the role's instructions. In both,
-- {{rex-team}} is replaced by the path of the rex-team command.
local util = require("rexteam.util")

local M = {}

function M.dir()
  util.real_ok("templates_real", "REX_TEAM_TEMPLATES")
  return util.not_herdr(os.getenv("REX_TEAM_TEMPLATES") or (util.root() .. "/templates"), "REX_TEAM_TEMPLATES")
end

function M.load(name)
  if not tostring(name):match("^[%w_%-]+$") then
    return nil, "bad template name: " .. tostring(name)
  end
  local text = util.read_file(M.dir() .. "/" .. name .. ".md")
  if not text then
    return nil, "no template named " .. name .. " (rex-team templates lists them)"
  end
  text = text:gsub("\r\n", "\n")
  -- {{rex-team}} stands for this copy's command, so a second checkout's
  -- agents report through their own copy
  text = text:gsub("{{rex%-team}}", function()
    return util.command()
  end)
  local fm, body = text:match("^%-%-%-\n(.-)\n%-%-%-\n?(.*)$")
  if not fm then
    return nil, "template " .. name .. " has no front matter"
  end
  local t = { name = name, body = body }
  for line in fm:gmatch("[^\n]+") do
    local k, v = line:match("^([%w_]+):%s*(.*)$")
    if k == "description" or k == "command" then
      t[k] = v
    end
  end
  if not t.command or t.command == "" then
    return nil, "template " .. name .. " has no command"
  end
  local argv, err = util.shell_words(t.command)
  if not argv then
    return nil, "template " .. name .. ": " .. err
  end
  if #argv == 0 then
    return nil, "template " .. name .. " has no command"
  end
  t.argv = argv
  return t
end

-- Where the program is in a command: after a leading "env" and its VAR=value
-- words, and after the profile launcher (bin/profile-exec <keychain|env> <name>)
-- that a profile with a token source puts in front of the program.
function M.program_index(argv)
  local i = 1
  if argv[1] == "env" then
    i = 2
    while argv[i] and argv[i]:match("^[%a_][%w_]*=") do
      i = i + 1
    end
    if argv[i] and argv[i]:match("([^/]+)$") == "profile-exec" and argv[i + 3] then
      i = i + 3
    end
  end
  return argv[i] and i or 1
end

-- Replace the value after a flag, or add the flag and its value right after
-- the program when the command lacks it.
function M.set_flag(argv, flag, value)
  for i = 1, #argv - 1 do
    if argv[i] == flag then
      argv[i + 1] = value
      return argv
    end
  end
  local at = M.program_index(argv) + 1
  table.insert(argv, at, value)
  table.insert(argv, at, flag)
  return argv
end

-- Launch profiles: a file <dir>/<name>.env of KEY=value lines (blank lines
-- and # comments allowed) that a Claude Code child gets as its environment
-- through a leading "env", for example to run it against another
-- Anthropic-compatible endpoint (ANTHROPIC_BASE_URL, ANTHROPIC_MODEL, ...).
-- dir: REX_TEAM_PROFILES, else ~/.config/agent-profiles. The values end up
-- on the command line (ps, rex-team spawn --dry-run), so a profile never
-- holds a secret: a credential-like key (a _-separated part of its name is
-- KEY, APIKEY, TOKEN, SECRET, PASSWORD, PASSWD, PASSPHRASE, AUTH, BEARER,
-- CREDENTIAL(S) or HEADERS) is refused unless its value is empty, "none" or
-- "not-needed", and so is any value with a URL user:password@ or a Bearer or
-- Basic authorisation. Values are taken verbatim (no quote handling).
-- Set ANTHROPIC_API_KEY= (empty) in a profile so a key in the parent's
-- environment is not sent to the profile's endpoint. Keys starting with PROFILE_ are settings of
-- the profile, not variables: PROFILE_EFFORT sets --effort unless the caller gave
-- --effort (for an endpoint that does not accept every Claude Code effort level).
-- Any other PROFILE_ key is refused.
-- An endpoint that needs a token: the profile names where the token comes from,
-- never the token. PROFILE_TOKEN_KEYCHAIN=<service> reads it at launch from the
-- macOS keychain (security find-generic-password -s <service> -w) and
-- PROFILE_TOKEN_ENV=<VAR> from the parent's environment; one of them, and the
-- child gets it as ANTHROPIC_AUTH_TOKEN. The child's command becomes
-- bin/profile-exec, which reads the token and starts claude with it in its
-- environment, so the token is on no command line, registry, log or capture.
function M.profiles_dir()
  return os.getenv("REX_TEAM_PROFILES") or ((os.getenv("HOME") or "") .. "/.config/agent-profiles")
end

local PLACEHOLDER = { [""] = true, none = true, ["not-needed"] = true }
local SECRET_PART = { KEY = true, APIKEY = true, TOKEN = true, SECRET = true, PASSWORD = true, PASSWD = true, PASSPHRASE = true, AUTH = true, BEARER = true, CREDENTIAL = true, CREDENTIALS = true, HEADERS = true }

-- A value that carries a secret whatever its variable is called: a URL with
-- user:password@, a Bearer or an Authorization Basic value, a URL query key
-- that names a credential (?api_key=, &token=), or a value that starts like
-- a credential (sk-..., sk-ant-..., a JWT eyJ...).
local QUERY_SECRET = { "key", "token", "secret", "password", "auth" }

local function secret_value(v)
  local lv = v:lower()
  if v:match("://[^/@%s]+:[^/@%s]*@") or lv:find("bearer ", 1, true) then
    return true
  end
  -- "basic " is a credential only as an Authorization value, not as a word
  if lv:match("^basic%s") or lv:match("authorization[%s:=]+basic%s") then
    return true
  end
  for k in v:gmatch("[?&]([^=&%s#]+)=") do
    local lk = k:lower()
    for _, w in ipairs(QUERY_SECRET) do
      if lk:find(w, 1, true) then
        return true
      end
    end
  end
  return lv:sub(1, 3) == "sk-" or v:match("^eyJ[%w_%-]+%.[%w_%-]+") ~= nil
end

local function credential_like(k)
  for part in k:upper():gmatch("[^_]+") do
    if SECRET_PART[part] then
      return true
    end
  end
  return false
end

-- Returns { name, path, env = { "K=v", ... }, model = ANTHROPIC_MODEL or nil, effort = PROFILE_EFFORT or nil,
-- token_keychain = service or nil, token_env = variable or nil }, or nil and a message.
function M.load_profile(name, dir)
  if not tostring(name):match("^[%w_%-]+$") then
    return nil, "bad profile name: " .. tostring(name)
  end
  local path = (dir or M.profiles_dir()) .. "/" .. name .. ".env"
  local text = util.read_file(path)
  if not text then
    return nil, "no profile named " .. name .. " (" .. path .. ")"
  end
  local env, model, effort, n = {}, nil, nil, 0
  local tok_keychain, tok_env
  for line in (text:gsub("\r\n", "\n") .. "\n"):gmatch("([^\n]*)\n") do
    n = n + 1
    local l = line:match("^%s*(.-)%s*$")
    if l ~= "" and l:sub(1, 1) ~= "#" then
      local k, v = l:match("^([%a_][%w_]*)=(.*)$")
      if not k then
        return nil, path .. ":" .. n .. ": not a KEY=value line"
      end
      local token_src = (k == "PROFILE_TOKEN_KEYCHAIN" or k == "PROFILE_TOKEN_ENV")
      if token_src then
        -- names where the token is, not a token: only a plain name is taken
        local ok = (k == "PROFILE_TOKEN_KEYCHAIN") and v:match("^[%w][%w._%-]*$") or (k == "PROFILE_TOKEN_ENV") and v:match("^[%a_][%w_]*$")
        if not ok or secret_value(v) then
          return nil, path .. ":" .. n .. ": " .. k .. " must name " .. (k == "PROFILE_TOKEN_ENV" and "an environment variable" or "a keychain service") .. " (letters, digits, . _ -), not hold a token"
        end
        if k == "PROFILE_TOKEN_ENV" then
          tok_env = v
        else
          tok_keychain = v
        end
      elseif (credential_like(k) and not PLACEHOLDER[v]) or secret_value(v) then
        return nil, path .. ":" .. n .. ": " .. k .. " looks like a credential; a profile's values are visible on the command line, so it may only hold none or not-needed"
      end
      if token_src then
        -- recorded above
      elseif k == "PROFILE_EFFORT" then
        if not v:match("^[%w]+$") then
          return nil, path .. ":" .. n .. ": PROFILE_EFFORT must be one word"
        end
        effort = v
      elseif k:sub(1, 8) == "PROFILE_" then
        return nil, path .. ":" .. n .. ": unknown profile setting " .. k
      else
        env[#env + 1] = k .. "=" .. v
        if k == "ANTHROPIC_MODEL" and v ~= "" then
          model = v
        end
      end
    end
  end
  if #env == 0 then
    return nil, path .. ": no KEY=value lines"
  end
  if tok_keychain and tok_env then
    return nil, path .. ": PROFILE_TOKEN_KEYCHAIN and PROFILE_TOKEN_ENV are both set; name one source"
  end
  return { name = name, path = path, env = env, model = model, effort = effort, token_keychain = tok_keychain, token_env = tok_env }
end

-- Put a profile's variables in front of the program (after any env words the
-- template already has, so the profile wins) and, unless the caller gave
-- --model, set --model to the profile's ANTHROPIC_MODEL (and --effort to its
-- PROFILE_EFFORT unless the caller gave --effort).
function M.apply_profile(argv, profile, model_given, effort_given)
  if profile.model and not model_given then
    M.set_flag(argv, "--model", profile.model)
  end
  if profile.effort and not effort_given then
    M.set_flag(argv, "--effort", profile.effort)
  end
  local at
  if argv[1] == "env" then
    at = M.program_index(argv)
  else
    table.insert(argv, 1, "env")
    at = 2
  end
  -- a token source: the launcher goes right before the program and reads the
  -- token itself; it is named here, never held
  local src, what
  if profile.token_keychain then
    src, what = "keychain", profile.token_keychain
  elseif profile.token_env then
    src, what = "env", profile.token_env
  end
  if src then
    table.insert(argv, at, what)
    table.insert(argv, at, src)
    table.insert(argv, at, util.root() .. "/bin/profile-exec")
  end
  for i, kv in ipairs(profile.env) do
    table.insert(argv, at + i - 1, kv)
  end
  return argv
end

function M.list()
  local out = {}
  for _, f in ipairs(util.list_dir(M.dir())) do
    local name = f:match("^(.-)%.md$")
    if name then
      local t = M.load(name)
      out[#out + 1] = { name = name, description = t and t.description or "(unreadable)" }
    end
  end
  return out
end

return M
