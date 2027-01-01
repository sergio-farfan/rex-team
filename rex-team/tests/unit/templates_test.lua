-- ==============================================================================
--  Title        : rex-team unit tests: templates (agent roles)
--  File         : rex-team/tests/unit/templates_test.lua
--  Description  : Lua 5.1, run by run.lua under "rex do" (tests/run-unit.sh).
--  Author       : Sergio Farfan <sergio.farfan@gmail.com>
--  Version      : 0.9.0
--  Created      : 2026-12-04
--  Updated      : 2026-12-17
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

  -- launch profiles (load_profile with an explicit folder; apply_profile)
  local pdir = dir .. "/profiles"
  util.ensure_dir(pdir)
  util.write_file(pdir .. "/gpu.env", "# a comment\n\nANTHROPIC_BASE_URL=http://gpu.example:8000\r\nANTHROPIC_AUTH_TOKEN=not-needed\n  ANTHROPIC_MODEL=m-1  \nCLAUDE_CODE_MAX_CONTEXT_TOKENS=1000\n")
  local pr, pe = templates.load_profile("gpu", pdir)
  t.ok(pr ~= nil, "profile loads: " .. tostring(pe))
  if pr then
    t.eq(pr.env, { "ANTHROPIC_BASE_URL=http://gpu.example:8000", "ANTHROPIC_AUTH_TOKEN=not-needed", "ANTHROPIC_MODEL=m-1", "CLAUDE_CODE_MAX_CONTEXT_TOKENS=1000" }, "profile lines, comments and blanks skipped, CRLF and spaces trimmed")
    t.eq(pr.model, "m-1", "profile model from ANTHROPIC_MODEL")
    local a = templates.apply_profile({ "claude", "--model", "sonnet", "--effort", "medium" }, pr, false)
    t.eq(a, { "env", "ANTHROPIC_BASE_URL=http://gpu.example:8000", "ANTHROPIC_AUTH_TOKEN=not-needed", "ANTHROPIC_MODEL=m-1", "CLAUDE_CODE_MAX_CONTEXT_TOKENS=1000", "claude", "--model", "m-1", "--effort", "medium" }, "env words in front, --model set to the profile's")
    t.eq(templates.program_index(a), 6, "the program is still found after the profile's env words")
    a = templates.apply_profile({ "claude", "--model", "chosen" }, pr, true)
    t.eq(a[#a], "chosen", "a --model the caller gave stays")
    a = templates.apply_profile({ "env", "A=1", "claude" }, pr, false)
    t.eq({ a[1], a[2], a[3], a[7], a[8] }, { "env", "A=1", "ANTHROPIC_BASE_URL=http://gpu.example:8000", "claude", "--model" }, "a template's own env words stay first, the profile's follow")
  end
  util.write_file(pdir .. "/eff.env", "ANTHROPIC_MODEL=m-2\nPROFILE_EFFORT=high\n")
  local ef = templates.load_profile("eff", pdir)
  t.ok(ef ~= nil and ef.effort == "high", "PROFILE_EFFORT read")
  if ef then
    t.eq(ef.env, { "ANTHROPIC_MODEL=m-2" }, "PROFILE_ keys are not exported")
    local a2 = templates.apply_profile({ "claude", "--effort", "medium" }, ef, false, false)
    t.eq(a2, { "env", "ANTHROPIC_MODEL=m-2", "claude", "--model", "m-2", "--effort", "high" }, "PROFILE_EFFORT replaces the template's effort")
    a2 = templates.apply_profile({ "claude", "--effort", "low" }, ef, false, true)
    t.eq(a2[#a2], "low", "an --effort the caller gave stays")
  end
  util.write_file(pdir .. "/unk.env", "PROFILE_COLOR=red\n")
  t.eq(templates.load_profile("unk", pdir), nil, "an unknown PROFILE_ setting is refused")
  util.write_file(pdir .. "/effbad.env", "PROFILE_EFFORT=high; rm\n")
  t.eq(templates.load_profile("effbad", pdir), nil, "PROFILE_EFFORT must be one word")
  util.write_file(pdir .. "/leak.env", "ANTHROPIC_AUTH_TOKEN=sk-real\n")
  local lr, le = templates.load_profile("leak", pdir)
  t.eq(lr, nil, "a credential-like value is refused")
  t.ok(le and le:find("looks like a credential", 1, true) ~= nil, "credential message")
  util.write_file(pdir .. "/apikey.env", "MY_API_KEY=x\n")
  t.eq(templates.load_profile("apikey", pdir), nil, "any KEY-named variable with a value is refused")
  util.write_file(pdir .. "/pass.env", "DB_PASSWORD=x\n")
  t.eq(templates.load_profile("pass", pdir), nil, "a PASSWORD part is refused")
  util.write_file(pdir .. "/tokens.env", "MAX_OUTPUT_TOKENS=8000\nKEYBOARD=us\n")
  t.ok(templates.load_profile("tokens", pdir) ~= nil, "TOKENS and KEYBOARD are not credential parts")
  util.write_file(pdir .. "/hdr.env", "ANTHROPIC_CUSTOM_HEADERS=X: 1\n")
  t.eq(templates.load_profile("hdr", pdir), nil, "a HEADERS variable with a value is refused")
  util.write_file(pdir .. "/url.env", "ANTHROPIC_BASE_URL=http://u:pw@h:1\n")
  t.eq(templates.load_profile("url", pdir), nil, "a URL with user:password@ is refused")
  util.write_file(pdir .. "/bearer.env", "X_OPTS=Authorization: Bearer abc\n")
  t.eq(templates.load_profile("bearer", pdir), nil, "a Bearer value is refused under any name")
  util.write_file(pdir .. "/okurl.env", "ANTHROPIC_BASE_URL=http://h.example:8000/v1\nANTHROPIC_API_KEY=\n")
  t.ok(templates.load_profile("okurl", pdir) ~= nil, "a plain URL and an empty key pass")
  util.write_file(pdir .. "/bad.env", "ANTHROPIC_MODEL m\n")
  local br, be = templates.load_profile("bad", pdir)
  t.eq(br, nil, "a line that is not KEY=value is refused")
  t.ok(be and be:find("bad.env:1: not a KEY=value line", 1, true) ~= nil, "bad line message names file and line")
  util.write_file(pdir .. "/empty.env", "# nothing\n")
  t.eq(templates.load_profile("empty", pdir), nil, "a profile with no lines is refused")
  t.eq(templates.load_profile("missing", pdir), nil, "a missing profile is refused")
  for _, bad in ipairs({ "../gpu", "a/b", "", "x;y" }) do
    local r2, e2 = templates.load_profile(bad, pdir)
    t.eq(r2, nil, "bad profile name refused: " .. bad)
    t.ok(e2:find("bad profile name", 1, true) ~= nil, "bad profile name message: " .. bad)
  end

  -- R5 (0.9.0): URL query keys, credential-looking prefixes, "basic " as a word
  local function profile_with(name, line)
    util.write_file(pdir .. "/" .. name .. ".env", line .. "\n")
    return templates.load_profile(name, pdir)
  end
  t.eq(profile_with("q1", "ANTHROPIC_BASE_URL=https://h/v1?api_key=abc"), nil, "a ?api_key= query is refused")
  t.eq(profile_with("q2", "ANTHROPIC_BASE_URL=https://h/v1?a=1&token=abc"), nil, "a &token= query is refused")
  t.eq(profile_with("q3", "ANTHROPIC_BASE_URL=https://h/v1?X-Secret=abc"), nil, "a secret query key is refused, any case")
  t.eq(profile_with("q4", "ANTHROPIC_BASE_URL=https://h/v1?password=abc"), nil, "a password query key is refused")
  t.eq(profile_with("q5", "ANTHROPIC_BASE_URL=https://h/v1?oauth2=abc"), nil, "an auth query key is refused")
  t.ok(profile_with("q6", "ANTHROPIC_BASE_URL=https://h/v1?region=eu&model=big") ~= nil, "a query with plain keys passes")
  t.ok(profile_with("q7", "ANTHROPIC_BASE_URL=https://h/v1?q=the+token+bucket") ~= nil, "the word token in a query value is no key")
  t.eq(profile_with("p1", "MY_NOTE=sk-ant-api03-abcdef"), nil, "sk-ant- under any name is refused")
  t.eq(profile_with("p2", "MY_NOTE=sk-abcdef"), nil, "sk- under any name is refused")
  t.eq(profile_with("p3", "MY_NOTE=eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxIn0.sig"), nil, "a JWT under any name is refused")
  t.ok(profile_with("p4", "MY_NOTE=ask-me-later") ~= nil, "sk- inside a word is not a prefix")
  t.ok(profile_with("p5", "MY_NOTE=eyJ") ~= nil, "eyJ alone is not a JWT")
  t.eq(profile_with("b1", "ANTHROPIC_CUSTOM=Authorization: Basic dXNlcjpwdw=="), nil, "an Authorization: Basic value is refused")
  t.eq(profile_with("b2", "MY_NOTE=Basic dXNlcjpwdw=="), nil, "a value that starts with Basic and a space is refused")
  t.ok(profile_with("b3", "ANTHROPIC_MODEL=my basic model") ~= nil, "the word basic in a model alias passes")
  t.ok(profile_with("b4", "ANTHROPIC_MODEL=basic-v2") ~= nil, "basic- passes")

  -- R5 (0.9.0): a token source instead of a token
  local kc, kce = profile_with("kc", "ANTHROPIC_BASE_URL=http://gpu.example:8000\nANTHROPIC_MODEL=m-1\nPROFILE_TOKEN_KEYCHAIN=gpu-endpoint.token")
  t.ok(kc ~= nil and kc.token_keychain == "gpu-endpoint.token", "PROFILE_TOKEN_KEYCHAIN is read: " .. tostring(kce))
  if kc then
    t.eq(kc.env, { "ANTHROPIC_BASE_URL=http://gpu.example:8000", "ANTHROPIC_MODEL=m-1" }, "PROFILE_TOKEN_ keys are not exported as they are")
    local a = templates.apply_profile({ "claude", "--effort", "medium" }, kc, false, false)
    local launcher = util.root() .. "/bin/profile-exec"
    t.eq(a, { "env", "ANTHROPIC_BASE_URL=http://gpu.example:8000", "ANTHROPIC_MODEL=m-1", launcher, "keychain", "gpu-endpoint.token", "claude", "--model", "m-1", "--effort", "medium" }, "env words, the launcher with the source, then claude")
    t.eq(a[templates.program_index(a)], "claude", "program_index skips the launcher and its two words")
    t.eq(templates.set_flag(a, "--effort", "high")[#a], "high", "set_flag still finds claude's flags")
    local joined = table.concat(a, " ")
    t.ok(joined:find("ANTHROPIC_AUTH_TOKEN", 1, true) == nil, "no token variable on the command line")
    -- a template that already had env words keeps them first
    local b = templates.apply_profile({ "env", "A=1", "claude" }, kc, true, true)
    t.eq({ b[1], b[2], b[3], b[4], b[5] }, { "env", "A=1", "ANTHROPIC_BASE_URL=http://gpu.example:8000", "ANTHROPIC_MODEL=m-1", launcher }, "template env words first, profile words, launcher")
    t.eq(b[templates.program_index(b)], "claude", "program found after a template's env words too")
  end
  local te = profile_with("te", "ANTHROPIC_BASE_URL=http://gpu.example:8000\nPROFILE_TOKEN_ENV=GPU_TOKEN\nANTHROPIC_AUTH_TOKEN=not-needed")
  t.ok(te ~= nil and te.token_env == "GPU_TOKEN", "PROFILE_TOKEN_ENV is read, with a placeholder token line")
  if te then
    local a = templates.apply_profile({ "claude" }, te, true, true)
    t.eq({ a[4]:match("[^/]+$"), a[5], a[6], a[7] }, { "profile-exec", "env", "GPU_TOKEN", "claude" }, "env source goes to the launcher")
  end
  t.eq(profile_with("tx", "PROFILE_TOKEN_ENV=sk-abcdef123"), nil, "a token pasted into PROFILE_TOKEN_ENV is refused")
  t.eq(profile_with("ty", "PROFILE_TOKEN_KEYCHAIN=a b"), nil, "a keychain service with a space is refused")
  t.eq(profile_with("tz", "PROFILE_TOKEN_ENV=1BAD"), nil, "a variable name that does not start with a letter is refused")
  t.eq(profile_with("tw", "ANTHROPIC_MODEL=m\nPROFILE_TOKEN_ENV=A\nPROFILE_TOKEN_KEYCHAIN=b"), nil, "two token sources are refused")
  t.eq(profile_with("tv", "ANTHROPIC_MODEL=m\nPROFILE_TOKEN_ENV="), nil, "an empty token source is refused")
  t.eq(profile_with("tu", "ANTHROPIC_AUTH_TOKEN=tok-real\nPROFILE_TOKEN_ENV=A"), nil, "a real token line stays refused beside a token source")
  t.eq(profile_with("ts", "PROFILE_TOKEN=x"), nil, "other PROFILE_ keys stay refused")

  -- The roles that are shipped: what their own texts forbid is denied too. Reviewers keep Agent: a security review starts subagents.
  local real_dir = templates.dir
  templates.dir = function()
    return util.root() .. "/templates"
  end
  local shipped = {}
  for _, role in ipairs(templates.list()) do
    shipped[#shipped + 1] = role.name
    -- as spawn builds it: options are put in before and after, and the task comes last
    local argv = templates.load(role.name).argv
    templates.set_flag(argv, "--model", "m")
    templates.set_flag(argv, "--settings", "/s.json")
    local denied, at = {}, nil
    for i, word in ipairs(argv) do
      if word == "--disallowedTools" then
        at = i + 1
      end
    end
    while at and argv[at] and argv[at]:sub(1, 1) ~= "-" do
      denied[argv[at]] = true
      at = at + 1
    end
    t.ok(at ~= nil and argv[at] ~= nil, role.name .. ": an option follows the rules, or they would take the task as one more")
    local want = { ["mcp__*git__git_*"] = true, ["mcp__*github*"] = true, Workflow = true }
    for _, command in ipairs({ "git commit", "git push", "git reset", "git stash", "git rebase", "git merge", "git checkout", "git restore", "git clean", "gh pr create", "gh pr merge", "gh issue create", "gh release create" }) do
      want["Bash(" .. command .. " *)"] = true
    end
    want["Agent"] = not role.name:find("review", 1, true) or nil
    want["Edit(/**)"] = not role.name:find("^implementer") or nil
    t.eq(denied, want, role.name .. ": what it denies")
  end
  t.eq(#shipped, 8, "all eight roles were looked at")
  templates.dir = real_dir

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
