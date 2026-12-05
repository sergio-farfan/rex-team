-- ==============================================================================
--  Title        : rexteam.templates - agent roles
--  File         : rex-team/lua/rexteam/templates.lua
--  Description  : Reads role templates: Markdown files with front matter (name,
--                 description, command) and the role's instructions.
--  Author       : Sergio Farfan <sergio.farfan@gmail.com>
--  Version      : 0.5.0
--  Created      : 2026-12-03
--  Updated      : 2026-12-05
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

-- Where the program is in a command: after a leading "env" and its VAR=value words.
function M.program_index(argv)
  local i = 1
  if argv[1] == "env" then
    i = 2
    while argv[i] and argv[i]:match("^[%a_][%w_]*=") do
      i = i + 1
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
