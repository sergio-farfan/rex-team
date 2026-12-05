-- ==============================================================================
--  Title        : rex-team unit tests: util
--  File         : rex-team/tests/unit/util_test.lua
--  Description  : Lua 5.1, run by run.lua under "rex do" (tests/run-unit.sh).
--  Author       : Sergio Farfan <sergio.farfan@gmail.com>
--  Version      : 2.0.0
--  Created      : 2026-12-04
--  Updated      : 2026-12-05
--  License      : MIT (see LICENSE)
--  Repository   : https://github.com/sergio-farfan/rex-team
--  Runtime      : Lua 5.1 under "rex do" (Rex CLI)
-- ==============================================================================

local util = require("rexteam.util")

return function(t)
  -- short: last 6 hex digits of the id without prefix and dashes
  t.eq(util.short("block:01a23e6e-62cc-7708-bd9b-7cf3dfcbd34f"), "cbd34f", "short of a block id")
  t.eq(util.short("0123456789abcdef"), "abcdef", "short without prefix")
  t.eq(util.short("ab-cd"), "abcd", "short of fewer than 6 digits keeps all")
  t.eq(util.short(nil), "", "short of nil")

  -- shell_words
  t.eq(util.shell_words("a b  c"), { "a", "b", "c" }, "plain words")
  t.eq(util.shell_words("  a  "), { "a" }, "surrounding space")
  t.eq(util.shell_words(""), {}, "empty line")
  t.eq(util.shell_words("a 'b c' d"), { "a", "b c", "d" }, "single quotes")
  t.eq(util.shell_words('a "b c" d'), { "a", "b c", "d" }, "double quotes")
  t.eq(util.shell_words("'a \\b'"), { "a \\b" }, "backslash literal in single quotes")
  t.eq(util.shell_words('"a \\"b\\" c"'), { 'a "b" c' }, "escaped double quote inside double quotes")
  t.eq(util.shell_words('"a\\\\b"'), { "a\\b" }, "escaped backslash inside double quotes")
  t.eq(util.shell_words("a\\ b c"), { "a b", "c" }, "backslash escapes a space")
  t.eq(util.shell_words("x\\\"y"), { 'x"y' }, "backslash escapes a double quote outside quotes")
  t.eq(util.shell_words("''"), { "" }, "empty single quotes make an empty word")
  t.eq(util.shell_words('""'), { "" }, "empty double quotes make an empty word")
  t.eq(util.shell_words("a'b c'd"), { "ab cd" }, "quotes inside a word join")
  t.eq(util.shell_words("--flag='x y'"), { "--flag=x y" }, "quote after equals sign")
  t.eq(util.shell_words('a "$HOME" `x`'), { "a", "$HOME", "`x`" }, "no expansion")
  local w, err = util.shell_words("a 'b c")
  t.eq(w, nil, "unclosed single quote returns nil")
  t.eq(err, "unclosed single quote", "unclosed single quote message")
  w, err = util.shell_words('a "b c')
  t.eq(w, nil, "unclosed double quote returns nil")
  t.eq(err, "unclosed double quote", "unclosed double quote message")
  w, err = util.shell_words('"abc\\')
  t.eq(w, nil, "double quote ending in a backslash is unclosed")
  -- Not POSIX, and said so in util.lua: inside double quotes a backslash
  -- always takes the next character as it is.
  t.eq(util.shell_words('"a\\nb"'), { "anb" }, "backslash before n inside double quotes is dropped")
  t.eq(util.shell_words("a\\"), { "a\\" }, "trailing backslash kept")

  -- strip_controls
  t.eq(util.strip_controls("a\27[31mb"), "a[31mb", "ESC removed, the rest stays")
  t.eq(util.strip_controls("a\rb"), "ab", "CR removed")
  t.eq(util.strip_controls("a\0b"), "ab", "NUL removed")
  t.eq(util.strip_controls("a\127b"), "ab", "DEL removed")
  t.eq(util.strip_controls("a\nb\tc"), "a\nb\tc", "newline and tab kept")
  t.eq(util.strip_controls("\1\2\8\11\12\31x"), "x", "other C0 controls removed")
  t.eq(util.strip_controls(""), "", "empty string")

  -- split_list, contains, percent_decode, age
  t.eq(util.split_list("a,b,c"), { "a", "b", "c" }, "commas")
  t.eq(util.split_list("a, b  c"), { "a", "b", "c" }, "commas and spaces")
  t.eq(util.split_list(",,a,,"), { "a" }, "empty items dropped")
  t.eq(util.split_list(nil), {}, "nil")
  t.ok(util.contains({ "a", "b" }, "b"), "contains finds a value")
  t.ok(not util.contains({ "a", "b" }, "c"), "contains misses a value")
  t.ok(not util.contains(nil, "c"), "contains of nil")
  t.eq(util.percent_decode("/Users/x/My%20Folder/a%2Bb"), "/Users/x/My Folder/a+b", "percent_decode")
  t.eq(util.percent_decode("plain"), "plain", "percent_decode leaves plain text")
  t.eq(util.age(0), "0s", "age 0")
  t.eq(util.age(89), "89s", "age 89 s")
  t.eq(util.age(90), "1m", "age 90 s")
  t.eq(util.age(5399), "89m", "age just under 90 min")
  t.eq(util.age(5400), "1h", "age 90 min")
  t.eq(util.age(-5), "0s", "negative age clamps to 0")

  -- fail
  t.fails(function() util.fail("boom") end, "^rex%-team: boom$", "fail prefixes and has no position")

  -- root and command: found from the file's own path
  t.ok(util.exists(util.root() .. "/lua/main.lua"), "root is the folder that holds lua/main.lua: " .. util.root())
  t.eq(util.root() .. "/lua", rex.args.lib, "and it is the tree these tests were started from, not a fallback")
  t.ok(util.exists(util.root() .. "/rex-team"), "root holds the rex-team command")
  t.ok(util.command():match("/rex%-team$") ~= nil, "command ends in /rex-team")
  t.ok(util.command():sub(1, #util.home()) ~= util.home(), "command writes the home folder as ~ (or lies outside it)")

  -- the Herdr boundary
  local home = util.home()
  t.fails(function() util.not_herdr(home .. "/bin/herdr/x", "X") end, "Herdr", "a path in ~/bin/herdr is refused")
  t.fails(function() util.not_herdr(home .. "/.config/herdr-core/state", "X") end, "Herdr", "a path in ~/.config/herdr-* is refused")
  t.fails(function() util.not_herdr(home .. "//bin//herdr", "X") end, "Herdr", "doubled slashes do not get past")
  t.fails(function() util.not_herdr(home .. "/.codex/x", "X") end, "Herdr", "a path in ~/.codex is refused")
  t.fails(function() util.not_herdr(home .. "/x/../bin/herdr", "X") end, "%.%.", "a path with .. is refused")
  t.fails(function() util.not_herdr(home .. "/BIN/Herdr/x", "X") end, "Herdr", "upper case does not get past (macOS volumes ignore case)")
  t.fails(function() util.not_herdr(home:upper() .. "/.CONFIG/HERDR-CORE", "X") end, "Herdr", "nor does an upper-case home folder")
  t.eq(util.not_herdr(home .. "/bin/rex", "X"), home .. "/bin/rex", "~/bin/rex passes")
  t.eq(util.not_herdr(home .. "/bin/herdsman", "X"), home .. "/bin/herdsman", "a folder that merely starts with herd passes")

  -- token, write_file, ensure_dir
  local seen, dup = {}, false
  for _ = 1, 200 do
    local k = util.token()
    dup = dup or seen[k] ~= nil
    seen[k] = true
  end
  t.ok(not dup, "200 tokens are all different")
  local dir = os.getenv("REX_TEAM_STATE") .. "/utiltest"
  t.ok(util.ensure_dir(dir), "ensure_dir makes the folder")
  t.ok(util.exists(dir .. "/.keep"), "ensure_dir leaves its marker")
  t.ok(util.ensure_dir(dir), "ensure_dir again is fine")
  t.ok(util.write_file(dir .. "/a.txt", "one"), "write_file writes")
  t.ok(util.write_file(dir .. "/a.txt", "two"), "write_file overwrites")
  t.eq(util.read_file(dir .. "/a.txt"), "two", "read_file reads it back")
  local left = {}
  for _, f in ipairs(util.list_dir(dir)) do
    if f:match("%.tmp$") then
      left[#left + 1] = f
    end
  end
  t.eq(left, {}, "write_file leaves no temporary file")
  local okw, werr = util.write_file(dir .. "/no/such/folder/a.txt", "x")
  t.eq(okw, nil, "write_file into a missing folder returns nil")
  t.ok(werr ~= nil, "and says why")
  t.eq(util.read_file(dir .. "/missing"), nil, "read_file of a missing file is nil")
  t.ok(util.append_file(dir .. "/log", "a\n") and util.append_file(dir .. "/log", "b\n"), "append_file appends")
  t.eq(util.read_file(dir .. "/log"), "a\nb\n", "appended lines are both there")
end
