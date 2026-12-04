-- rexteam.message: what may be typed into another pane, and how it is wrapped.
-- Pure functions, so they can be tested without a pane.
local util = require("rexteam.util")

local M = {}

-- Text that imitates a tag a receiving agent gives authority to. Matched on
-- the lower-cased text, so <REX-TEAM ...> is caught too.
local TAGS = {
  { "<%s*/?%s*rex%-team", "a rex-team tag" },
  { "<%s*/?%s*hc[%s>/]", "an hc tag" },
  { "<%s*/?%s*hc$", "an hc tag" },
  { "<%s*/?%s*system%-reminder", "a system-reminder tag" },
  { "%[agent message from", "a herdr-msg line" },
}

-- Returns the text as it may be sent, or nil and the reason it is refused.
function M.check(text)
  text = util.strip_controls(tostring(text or ""))
  text = text:gsub("^%s+", ""):gsub("%s+$", "")
  if text == "" then
    return nil, "the message is empty"
  end
  if #text > util.MAX_MESSAGE then
    return nil, "the message is longer than " .. util.MAX_MESSAGE .. " bytes: put it in a file and send the path"
  end
  local low = text:lower()
  for _, t in ipairs(TAGS) do
    if low:find(t[1]) then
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
