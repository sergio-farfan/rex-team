-- ==============================================================================
--  Title        : rex-team unit tests: templates (agent roles)
--  File         : rex-team/tests/unit/templates_test.lua
--  Description  : Lua 5.1, run by run.lua under "rex do" (tests/run-unit.sh).
--  Author       : Sergio Farfan <sergio.farfan@gmail.com>
--  Version      : 2.0.0
--  Created      : 2026-12-04
--  Updated      : 2026-12-05
--  License      : MIT (see LICENSE)
--  Repository   : https://github.com/sergio-farfan/rex-team
--  Runtime      : Lua 5.1 under "rex do" (Rex CLI)
-- ==============================================================================

local templates = require("rexteam.templates")
local util = require("rexteam.util")

return function(t)
  -- run-unit.sh copies tests/unit/fixtures/templates into the state folder
  local dir = os.getenv("REX_TEAM_TEMPLATES")
  t.eq(templates.dir(), dir, "REX_TEAM_TEMPLATES names the folder")

  local good, err = templates.load("good")
  t.ok(good ~= nil, "good template loads: " .. tostring(err))
  if good then
    t.eq(good.name, "good", "name comes from the file name")
    t.eq(good.description, "A good template for tests.", "description")
    t.eq(good.argv, { "claude", "--model", "sonnet", "--system-prompt", "two words" }, "argv split with quotes")
    t.ok(good.body:find("Body line one.", 1, true) ~= nil, "body kept")
    t.ok(good.body:find("Body line two.", 1, true) ~= nil, "body has the second line")
  end

  local r, e = templates.load("nosuchtemplate")
  t.eq(r, nil, "missing file returns nil")
  t.ok(e:find("no template named nosuchtemplate", 1, true) ~= nil, "missing file message")
  r, e = templates.load("nofm")
  t.eq(r, nil, "no front matter returns nil")
  t.ok(e:find("has no front matter", 1, true) ~= nil, "no front matter message")
  r, e = templates.load("nocmd")
  t.eq(r, nil, "no command returns nil")
  t.ok(e:find("has no command", 1, true) ~= nil, "no command message")
  r, e = templates.load("unclosed")
  t.eq(r, nil, "unclosed quote returns nil")
  t.ok(e:find("unclosed single quote", 1, true) ~= nil, "unclosed quote message")
  for _, bad in ipairs({ "../good", "a/b", "good.md", "", "a b", "x;y" }) do
    r, e = templates.load(bad)
    t.eq(r, nil, "bad name refused: " .. bad)
    t.ok(e:find("bad template name", 1, true) ~= nil, "bad name message: " .. bad)
  end

  -- {{rex-team}} becomes this copy's command, in the command line and in the body
  util.write_file(dir .. "/placed.md", '---\ndescription: placeholder\ncommand: claude --append-system-prompt "run {{rex-team}} whoami"\n---\nReport with {{rex-team}} send parent.\n')
  local p = templates.load("placed")
  t.ok(p ~= nil, "template with placeholders loads")
  if p then
    t.eq(p.argv[3], "run " .. util.command() .. " whoami", "placeholder replaced in the command")
    t.ok(p.body:find(util.command() .. " send parent", 1, true) ~= nil, "placeholder replaced in the body")
    t.eq(p.body:find("{{", 1, true), nil, "no placeholder left")
  end

  -- Windows line ends; keys other than description and command are ignored
  util.write_file(dir .. "/crlf.md", "---\r\nname: other\r\nargv: evil\r\nbody: evil\r\ndescription: with CRLF\r\ncommand: claude --model haiku\r\n---\r\nBody.\r\n")
  local c = templates.load("crlf")
  t.ok(c ~= nil, "template with CRLF line ends loads")
  if c then
    t.eq(c.argv, { "claude", "--model", "haiku" }, "no carriage return left in the command")
    t.eq(c.description, "with CRLF", "description without carriage return")
    t.eq(c.name, "crlf", "the name comes from the file, not from a name: line")
    t.eq(c.body, "Body.\n", "a body: line in the front matter does not replace the body")
  end

  -- list
  local listed = {}
  for _, x in ipairs(templates.list()) do
    listed[x.name] = x.description
  end
  t.eq(listed.good, "A good template for tests.", "list shows a good template")
  t.eq(listed.nocmd, "(unreadable)", "list marks a template it cannot load")

  -- program_index
  t.eq(templates.program_index({ "claude", "--model", "x" }), 1, "program is the first word")
  t.eq(templates.program_index({ "env", "A=1", "B_2=x y", "claude", "--model" }), 4, "program after env and its variables")
  t.eq(templates.program_index({ "env", "claude" }), 2, "env without variables")
  t.eq(templates.program_index({ "env", "A=1" }), 1, "env with nothing after its variables")

  -- set_flag
  t.eq(templates.set_flag({ "claude", "--model", "opus", "--x" }, "--model", "sonnet"), { "claude", "--model", "sonnet", "--x" }, "set_flag replaces an existing value")
  t.eq(templates.set_flag({ "claude", "--x", "y" }, "--effort", "high"), { "claude", "--effort", "high", "--x", "y" }, "set_flag adds a missing flag right after the program")
  t.eq(templates.set_flag({ "env", "A=1", "claude", "--x" }, "--model", "m"), { "env", "A=1", "claude", "--model", "m", "--x" }, "set_flag adds after the program, not after env")
  t.eq(templates.set_flag({ "claude" }, "--model", "m"), { "claude", "--model", "m" }, "set_flag on a bare program")
end
