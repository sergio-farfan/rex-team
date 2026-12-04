-- rexteam.templates: agent roles as Markdown files with front matter
-- (name, description, command), the same shape herdr-core uses, kept in
-- rex-team's own folder. The body is the role's instructions.
local util = require("rexteam.util")

local M = {}

function M.dir()
  return os.getenv("REX_TEAM_TEMPLATES") or (util.home() .. "/bin/rex/templates")
end

function M.load(name)
  if not tostring(name):match("^[%w_%-]+$") then
    return nil, "bad template name: " .. tostring(name)
  end
  local text = util.read_file(M.dir() .. "/" .. name .. ".md")
  if not text then
    return nil, "no template named " .. name .. " (rex-team templates lists them)"
  end
  local fm, body = text:match("^%-%-%-\n(.-)\n%-%-%-\n?(.*)$")
  if not fm then
    return nil, "template " .. name .. " has no front matter"
  end
  local t = { name = name, body = body }
  for line in fm:gmatch("[^\n]+") do
    local k, v = line:match("^([%w_]+):%s*(.*)$")
    if k then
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
  t.argv = argv
  return t
end

-- Replace the value after a flag, or add the flag when the command lacks it.
function M.set_flag(argv, flag, value)
  for i = 1, #argv - 1 do
    if argv[i] == flag then
      argv[i + 1] = value
      return argv
    end
  end
  table.insert(argv, 2, value)
  table.insert(argv, 2, flag)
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
