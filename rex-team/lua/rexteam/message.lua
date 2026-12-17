-- ==============================================================================
--  Title        : rexteam.message - what may be sent, and how it is wrapped
--  File         : rex-team/lua/rexteam/message.lua
--  Description  : Checks a message (size, forged tags) and builds the rex-team
--                 tag around it. Pure functions.
--  Author       : Sergio Farfan <sergio.farfan@gmail.com>
--  Version      : 0.9.0
--  Created      : 2026-12-04
--  Updated      : 2026-12-17 (0.9.0: more wrapper tags)
--  License      : MIT (see LICENSE)
--  Repository   : https://github.com/sergio-farfan/rex-team
--  Runtime      : Lua 5.1: "rex do" scripts, and init.lua for the palette actions
-- ==============================================================================
-- rexteam.message: what may be typed into another pane, and how it is wrapped.
-- Pure functions, so they can be tested without a pane.
local util = require("rexteam.util")

local M = {}

-- Text that imitates a tag a receiving agent gives authority to.
-- hooks/inbox_hook.py checks the same way, and tests/vectors/forged.json
-- holds the cases both must agree on. Before it is matched, in lower case,
-- the fullwidth and small forms of ASCII signs are read as those signs
-- (U+FF01 to U+FF5E, and U+FE63, U+FE64, U+FE65 as "-", "<", ">"), a list
-- of other signs that look like "<", ">" and "[" is read as those, and
-- each run of other non-ASCII characters becomes one mark. A mark may
-- stand anywhere inside a tag: between two letters of a word, where it
-- counts as nothing (a zero-width character), and where the pattern has
-- white space, where it counts as that (a no-break space; Lua's %s knows
-- ASCII spaces only). So a tag is caught whichever of the two each of its
-- non-ASCII characters is; a mark may also stand for the hyphen of a word.
-- Not covered: letters of another script that look like Latin ones, and
-- look-alike signs that are not in the list.
local MARK = "\1" -- not in a text: strip_controls has removed it
local GAP = "[%s" .. MARK .. "]"
local OPEN = "<" .. GAP .. "*/?" .. GAP .. "*"

-- A word with an optional mark between every two of its characters.
local function word(w)
  local parts = {}
  for i = 1, #w do
    local c = w:sub(i, i)
    -- a hyphen may be one of its look-alikes (U+2010, U+2011, U+2212, ...), which are marks here
    parts[#parts + 1] = c == "-" and ("[%-" .. MARK .. "]") or c
  end
  return table.concat(parts, MARK .. "?")
end

local TAGS = {
  { OPEN .. word("rex-team"), "a rex-team tag" },
  { OPEN .. word("hc") .. "[%s>/" .. MARK .. "]", "an hc tag" },
  { OPEN .. word("hc") .. "$", "an hc tag" },
  { OPEN .. word("system-reminder"), "a system-reminder tag" },
  -- the other wrappers a Claude Code session gives authority to
  { OPEN .. word("task-notification"), "a task-notification tag" },
  { OPEN .. word("command-name"), "a command-name tag" },
  { OPEN .. word("command-message"), "a command-message tag" },
  { OPEN .. word("command-args"), "a command-args tag" },
  { OPEN .. word("local-command-stdout"), "a local-command-stdout tag" },
  { OPEN .. word("local-command-stderr"), "a local-command-stderr tag" },
  { OPEN .. word("user-prompt-submit-hook"), "a user-prompt-submit-hook tag" },
  { "%[" .. GAP .. "*" .. word("agent") .. GAP .. "+" .. word("message") .. GAP .. "+" .. word("from"), "a herdr-msg line" },
}

-- Other signs that look like "<", ">" and "[", by their UTF-8 bytes. The
-- list is not complete and cannot be: see README, limits.
local LOOKS = {
  ["\226\128\185"] = "<", ["\226\128\186"] = ">", -- U+2039, U+203A
  ["\227\128\136"] = "<", ["\227\128\137"] = ">", -- U+3008, U+3009
  ["\226\159\168"] = "<", ["\226\159\169"] = ">", -- U+27E8, U+27E9
  ["\226\140\169"] = "<", ["\226\140\170"] = ">", -- U+2329, U+232A
  ["\226\157\172"] = "<", ["\226\157\173"] = ">", -- U+276C, U+276D
  ["\226\157\174"] = "<", ["\226\157\175"] = ">", -- U+276E, U+276F
  ["\226\157\176"] = "<", ["\226\157\177"] = ">", -- U+2770, U+2771
  ["\203\130"] = "<", ["\203\131"] = ">",           -- U+02C2, U+02C3
  ["\225\144\184"] = "<", ["\225\144\179"] = ">", -- U+1438, U+1433
  ["\225\154\178"] = "<",                           -- U+16B2
  ["\226\159\166"] = "[", ["\227\128\154"] = "[", ["\226\129\133"] = "[", -- U+27E6, U+301A, U+2045
}

-- The fullwidth and small forms as the ASCII signs they look like, by
-- their UTF-8 bytes: U+FF01 to U+FF3F are EF BC 81 to BF, U+FF40 to U+FF5E
-- are EF BD 80 to 9E.
local function ascii_forms(s)
  s = s:gsub("\239\188([\129-\191])", function(c)
    return string.char(c:byte() - 0x60)
  end)
  s = s:gsub("\239\189([\128-\158])", function(c)
    return string.char(c:byte() - 0x20)
  end)
  s = s:gsub("\239\185\163", "-"):gsub("\239\185\164", "<"):gsub("\239\185\165", ">")
  -- one character at a time: a lead byte and its continuation bytes
  s = s:gsub("[\194-\244][\128-\191]*", LOOKS)
  return s
end

-- Returns the text as it may be sent, or nil and the reason it is refused.
function M.check(text)
  text = util.strip_controls(tostring(text or ""))
  -- ASCII white space only: a text of no-break spaces is not empty
  text = text:gsub("^[ \t\r\n\f\v]+", ""):gsub("[ \t\r\n\f\v]+$", "")
  if text == "" then
    return nil, "the message is empty"
  end
  if #text > util.MAX_MESSAGE then
    return nil, "the message is longer than " .. util.MAX_MESSAGE .. " bytes: put it in a file and send the path"
  end
  local marked = ascii_forms(text):gsub("[\128-\255]+", MARK):lower()
  for _, t in ipairs(TAGS) do
    if marked:find(t[1]) then
      return nil, "the message imitates " .. t[2]
    end
  end
  return text
end

-- Names reach a tag attribute only as letters, digits, - and _.
function M.clean_name(s)
  local c = tostring(s or ""):gsub("[^%w_%-]", "")
  return c ~= "" and c or "unknown"
end

function M.from(name, pane, text)
  return string.format('<rex-team from="%s" pane="%s">\n%s\n</rex-team>', M.clean_name(name), M.clean_name(pane), text)
end

function M.note(kind, child, text)
  return string.format('<rex-team note="%s" child="%s">\n%s\n</rex-team>', M.clean_name(kind), M.clean_name(child), text)
end

return M
