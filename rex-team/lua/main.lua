-- ==============================================================================
--  Title        : rex-team commands
--  File         : rex-team/lua/main.lua
--  Description  : The commands of rex-team (spawn, ls, wait, send, read,
--                 kill, adopt, whoami, templates, hooks, version), run with "rex do"
--                 through the rex-team wrapper.
--  Author       : Sergio Farfan <sergio.farfan@gmail.com>
--  Version      : 0.10.0
--  Created      : 2026-12-03
--  Updated      : 2026-12-28
--  License      : MIT (see LICENSE)
--  Repository   : https://github.com/sergio-farfan/rex-team
--  Runtime      : Lua 5.1 under "rex do" (Rex CLI)
-- ==============================================================================
-- rex-team: Herdr-style agent teams for Rex, run with "rex do" through the
-- rex-team wrapper. Commands: spawn, ls, wait, send, read, kill,
-- adopt, whoami, templates, hooks, version.
package.path = rex.args.lib .. "/?.lua;" .. package.path

local util = require("rexteam.util")
local registry = require("rexteam.registry")
local agents = require("rexteam.agents")
local templates = require("rexteam.templates")
local message = require("rexteam.message")
local outbox = require("rexteam.outbox")
local inbox = require("rexteam.inbox")
local post = require("rexteam.post")
local spawn = require("rexteam.spawn")
local confirm = require("rexteam.confirm")

local argv = rex.args.argv or {}
local me = rex.block_id
-- State that a running function and its closures both use is kept in a
-- table, never in a plain local: in Rex's Lua (0.1.0-preview.25) an error
-- caught by pcall cuts the link between a running function's locals and the
-- closures made before it, so each side goes on with its own copy (probed
-- 4 Dec 2026). A table is one object, so it stays shared.
local O = { json = false }

while argv[1] == "--json" do -- "rex-team --json ls" works like "rex-team ls --json"
  O.json = true
  table.remove(argv, 1)
end
local cmd = table.remove(argv, 1)

-- Prints v as JSON when --json was given. An empty list prints as [] (Rex's
-- encoder turns an empty table into {}).
local function out(v, is_list)
  if O.json then
    if is_list and #v == 0 then
      print("[]")
    else
      print(rex.json.encode(v, { indent = true }))
    end
  end
  return v
end

-- A path as the caller typed it, made absolute against the caller's folder
-- (the script itself runs elsewhere).
local function abs(path)
  if not path or path == "" or path:sub(1, 1) == "/" then
    return path
  end
  if path:sub(1, 2) == "~/" then
    return util.home() .. path:sub(2)
  end
  local full = (rex.args.cwd or ".") .. "/" .. path
  return (full:gsub("/%./", "/"):gsub("/%.$", ""))
end

local function say(text)
  if not O.json then
    print(text)
  end
end

-- Parse --flag value and --switch options; returns opts and the other words.
-- A word that is exactly one of the command's options (or --json) is read as
-- an option wherever it stands, up to a "--" word: everything after "--" is
-- taken as it is. 'text' is for the commands that carry free text (send,
-- spawn): there a "--word" that is not an option is part of the text, where
-- other commands refuse it; and when 'text' is a function, the options end
-- as soon as it returns true for the words read so far (spawn cmd: after the
-- name, so the program's own arguments are never touched).
local function parse(spec, text)
  local opts, rest = {}, {}
  local i, open = 1, true
  while i <= #argv do
    local a = argv[i]
    local name = open and a:match("^%-%-([%w%-]+)$") or nil
    if open and a == "--" then
      open = false
    elseif name == "json" then
      O.json = true
    elseif name and spec[name] == "value" then
      if i == #argv then
        util.usage("--" .. name .. " needs a value")
      end
      opts[name] = argv[i + 1]
      i = i + 1
    elseif name and spec[name] == "switch" then
      opts[name] = true
    elseif name and not text then
      util.usage("unknown option --" .. name)
    else
      rest[#rest + 1] = a
      if type(text) == "function" and text(rest) then
        open = false
      end
    end
    i = i + 1
  end
  return opts, rest
end

-- The watcher, through one place: spawn.ensure_watcher starts one unless
-- one of this version is in service. When it replaced a watcher of an older
-- version (which delivers by its old rules), this command waits up to 10
-- seconds for that one to leave and says on stderr how it went. It never
-- ends that process itself.
local function look_after_watcher()
  return spawn.tend_watcher()
end

-- The caller check alone: this pane is the caller's and the caller runs in
-- it. It never waits.
local function check_me()
  if not me then
    util.usage("REX_BLOCK is not set: run rex-team inside a Rex pane")
  end
  agents.learn(me, rex.session_id)
  local ok, err = agents.verify_caller(me, rex.args.pids, rex.args.ps_ok)
  if not ok then
    util.fail(err)
  end
  return me
end

-- The caller is checked before anything else happens; only then is the
-- watcher looked after (a server restart ends it): when there is work for
-- one, or a watcher that is not of this version is alive (it is replaced
-- and waited for here, so that spawn's own start finds the current one).
local function need_me()
  check_me()
  if registry.count() > 0 or outbox.pending() or (not spawn.watcher_current() and spawn.predecessor()) then
    pcall(look_after_watcher)
  end
  return me
end

-- Drop the records of children whose panes Rex confirms are closed, so
-- names can be reused and wait does not count them. A pane that merely
-- cannot be read keeps its record.
local function prune(list)
  local live = {}
  for _, rec in ipairs(list) do
    if agents.is_gone(rec.block_id) then
      registry.remove(rec.block_id)
    else
      live[#live + 1] = rec
    end
  end
  return live
end

local function my_name()
  return spawn.name_of(me)
end

local SHELLS = { zsh = true, bash = true, sh = true, fish = true, dash = true, ksh = true }

-- A child's state for waiting: working | blocked | stopped | exited | unknown,
-- and the text shown beside it. Only the child's own parent writes what it
-- learns back to the record.
local function effective(rec)
  local own = rec.parent == me
  local proc = agents.process(rec.block_id)
  if not proc then
    if agents.status(rec.block_id) == "gone" then
      return "exited", "pane closed"
    end
    return "unknown", "pane cannot be read"
  end
  if type(proc.last_exit) == "table" then
    return "exited", "exit " .. tostring(proc.last_exit.exit_code or "?")
  end
  if rec.kind == "cmd" then
    -- After a server restart a plain program does not come back: its pane
    -- opens a shell instead, which never exits on its own. Only after a
    -- restart, and only when both instance ids are known: a running shell
    -- script also shows a shell in the foreground.
    local now = util.server_instance()
    if own and rec.server_instance == nil and now then
      registry.update(rec.block_id, function(r)
        r.server_instance = now
      end)
    end
    local restarted = rec.server_instance ~= nil and now ~= nil and rec.server_instance ~= now
    local prog = agents.program(proc)
    if restarted and prog and SHELLS[prog] then
      return "exited", "came back as a shell"
    end
    return "working", "running"
  end
  local state, srec = agents.status(rec.block_id)
  if state == "gone" then
    return "exited", "pane closed"
  elseif state == "unknown" then
    return "unknown", "pane cannot be read"
  end
  if own and state ~= "none" and not rec.seen_status then
    rec.seen_status = true
    registry.update(rec.block_id, function(r)
      r.seen_status = true
    end)
  end
  -- What the child's own hook recorded (hooks/helper_hook.py). A usage-limit
  -- wait is not an end: wait goes on. An API error that ended the turn is
  -- reported as stopped, with its type, unless the child is working again.
  local heff, hraw = spawn.helper_effect(spawn.helper_state(rec.block_id), state, srec)
  if heff then
    return heff, hraw
  end
  if state == "working" then
    if own and not rec.seen_working then
      rec.seen_working = true
      registry.update(rec.block_id, function(r)
        r.seen_working = true
      end)
    end
    return "working", state
  end
  if state == "blocked" then
    return "blocked", "blocked" .. ((srec and srec.kind) and (" (" .. tostring(srec.kind):gsub("[^%w_]", "") .. ")") or "")
  elseif state == "error" then
    return "blocked", "error"
  end
  local age = os.time() - (rec.task_sent_at or rec.started_at or 0)
  if state == "none" then
    -- Never reported anything. A Claude Code child reports within seconds
    -- of starting its task, so a silent one is most likely at a dialog
    -- (folder trust): that needs the operator, like a blocked child.
    if rec.seen_status then
      return "stopped", "no status (since a restart)"
    elseif rec.program == "claude" and age >= 60 then
      return "blocked", "no status (a dialog?)"
    elseif age < 180 then
      return "working", "starting"
    end
    return "stopped", "no status"
  end
  -- idle or done. A done record written after the task was sent means the
  -- turn ended, even when no poll saw it working (a fast turn). Otherwise the
  -- task counts as pending until the agent was seen working, for 3 minutes.
  if state == "done" and srec and srec.updated_at ~= rec.status_mark then
    return "stopped", state
  end
  if rec.task and not rec.seen_working and age < 180 then
    return "working", state .. " (task pending)"
  end
  return "stopped", state
end

local function line(rec, eff, raw)
  return string.format("%-28s %-8s %-24s %-12s %s", rec.name, eff, raw, rec.kind or "-", util.age(os.time() - (rec.started_at or os.time())))
end

local function ambiguous(who, hits)
  local names = {}
  for _, h in ipairs(hits or {}) do
    names[#names + 1] = h.name .. " (" .. util.short(h.block_id) .. ")"
  end
  util.fail("refused: " .. tostring(who) .. " names more than one child: " .. table.concat(names, ", ") .. "; use the full name or the pane id in brackets")
end

-- One of this pane's own children, by block id, name or short name.
local function own_child(who)
  local kids = prune(registry.children(me))
  local rec, why, hits = registry.match(kids, who)
  if not rec and why ~= "ambiguous" and who and who ~= "" then
    rec, why, hits = registry.match(kids, my_name() .. "-" .. who)
  end
  if why == "ambiguous" then
    ambiguous(who, hits)
  end
  return rec, kids
end

local commands = {}

function commands.version()
  parse({})
  say("rex-team " .. util.VERSION)
  return out({ version = util.VERSION })
end

-- hooks [--rearm]: the Claude Code hook entries that give a session the
-- inbox, as JSON for a settings file (rex-team children get them per launch).
-- The agent-mux SessionStart hook (rex-team/agent-mux, installed at
-- ~/.local/share/agent-mux/agent-mux). herdr-team registers this exact
-- command too, and Claude Code runs an identical hook command once, so the
-- text must stay the same in both kits.
local AGENT_MUX_HOOK = [[/bin/sh -c 'f="$HOME/.local/share/agent-mux/agent-mux"; [ -x "$f" ] || exit 0; exec "$f" hook']]

function commands.hooks()
  local opts = parse({ rearm = "switch" })
  local s = spawn.hook_settings(opts.rearm == true)
  table.insert(s.hooks.SessionStart, 1, { hooks = { { type = "command", command = AGENT_MUX_HOOK, timeout = 10 } } })
  print(rex.json.encode(s, { indent = true }))
end

function commands.templates()
  parse({})
  local list = templates.list()
  for _, t in ipairs(list) do
    say(string.format("%-18s %s", t.name, t.description))
  end
  return out(list, true)
end

-- The multiplexer agent-mux reports for this session and its reason; "unknown"
-- and why when agent-mux cannot be run. Never fails.
local function mux_report()
  local cmd = os.getenv("AGENT_MUX_CMD")
  if not cmd or cmd == "" then
    cmd = util.home() .. "/.local/share/agent-mux/agent-mux"
    if not util.exists(cmd) then
      cmd = util.root() .. "/agent-mux"
    end
  end
  local okr, r = pcall(rex.exec, { cmd, "--json" })
  if not okr or not r or not r.ok then
    return "unknown", "agent-mux could not be run (" .. cmd .. ")"
  end
  local okj, d = pcall(rex.json.decode, tostring(r.stdout))
  if not okj or type(d) ~= "table" or type(d.multiplexer) ~= "string" then
    return "unknown", "agent-mux printed no answer"
  end
  return d.multiplexer:gsub("[^%w]", ""), util.strip_controls(tostring(d.why or "")):sub(1, 200)
end

function commands.whoami()
  local opts = parse({ quiet = "switch" })
  if opts.quiet then
    -- agent-mux's check: exit 0 when this process runs in the pane REX_BLOCK
    -- names, else fail; nothing printed, no watcher looked after.
    check_me()
    return
  end
  need_me()
  local name, rec = my_name()
  -- which multiplexer agent-mux reports, and why (AGENT_MUX_CMD overrides the
  -- command, as the inbox hook reads it)
  local mux, why = mux_report()
  local r = { block_id = me, name = name, agent = rec ~= nil, parent = rec and rec.parent, parent_name = rec and rec.parent_name, peers = rec and rec.peers, multiplexer = mux, multiplexer_why = why }
  say(string.format("%s (%s)%s", name, me, rec and ("  parent " .. tostring(rec.parent_name)) or "  (not started by rex-team)"))
  say("multiplexer: " .. mux .. " (" .. why .. ")")
  return out(r)
end

function commands.spawn()
  local opts, rest = parse({ cwd = "value", model = "value", effort = "value", profile = "value", peers = "value", ["dry-run"] = "switch", here = "switch", ["outlive-parent"] = "switch", board = "switch", ["no-board"] = "switch" }, function(words)
    return words[1] == "cmd" and #words >= 2
  end)
  if opts.board and opts["no-board"] then
    util.usage("--board and --no-board exclude each other")
  end
  need_me()
  local words = {}
  for i = 3, #rest do
    if not (i == 3 and rest[i] == "--") then
      words[#words + 1] = rest[i]
    end
  end
  local rec = spawn.spawn({
    parent = me, session_id = rex.session_id, kind = rest[1], short_name = rest[2], words = words,
    cwd = abs(opts.cwd) or rex.args.cwd, model = opts.model, effort = opts.effort, profile = opts.profile,
    peers = util.split_list(opts.peers), here = opts.here, dry_run = opts["dry-run"],
    outlive_parent = opts["outlive-parent"],
    board = opts.board or (not opts["no-board"] and nil), -- true, false, or nil: as the switch file says
  })
  say(rec.dry_run and rex.json.encode(rec, { indent = true }) or string.format("started %s in %s", rec.name, rec.block_id))
  return out(rec)
end

-- adopt [<old pane>] [--force]: take over the children of a pane that can no
-- longer look after them, for example after a restart resumed the parent in
-- another pane. Without <old pane>, lists the groups and whether each can be
-- adopted. Never while the old pane still runs an agent or cannot be read.
-- Otherwise allowed when the children were started by an agent there, in the
-- conversation this pane now runs (Claude Code's "claude --resume" id, the
-- only identity Rex records). --force is for the operator: it skips those
-- two checks, for children with no recorded conversation, and only after the
-- operator has confirmed it in the Rex app (confirm.ask, the init.lua action
-- team_confirm). No option, variable or file stands in for that answer.
function commands.adopt()
  local opts, rest = parse({ force = "switch" })
  need_me()
  -- this pane and the panes above it are never adopted (no pane becomes its
  -- own ancestor), nor a child that is being closed: the same children as
  -- registry.adoptable, which the confirmation in the Rex app counts
  local above = registry.above(me)
  local groups, order = {}, {}
  for _, rec in ipairs(registry.all()) do
    if rec.parent ~= me and not above[rec.block_id] and not rec.closing then
      if not groups[rec.parent] then
        groups[rec.parent] = { parent = rec.parent, name = rec.parent_name, kids = {} }
        order[#order + 1] = groups[rec.parent]
      end
      table.insert(groups[rec.parent].kids, rec)
    end
  end
  local conv = {} -- conv.mine: this pane's conversation id, or false when Rex has none
  local function verdict(g)
    local state, _, err = agents.status(g.parent)
    if state == "unknown" then
      return false, "its pane cannot be read (" .. tostring(err):sub(1, 80) .. ")"
    end
    if state ~= "gone" then
      local is_agent, prog, perr, proc = agents.is_agent(g.parent)
      if perr or type(proc) ~= "table" or type(proc.foreground) ~= "table" then
        return false, "what runs in its pane cannot be read (" .. tostring(perr or "Rex names no foreground program"):sub(1, 80) .. ")"
      elseif is_agent then
        return false, "it still runs an agent (" .. tostring(prog) .. ")"
      end
      -- an agent that has handed the terminal to a tool is still there
      local above = agents.agent_above(proc)
      if above then
        return false, "it still runs an agent (" .. above .. ", with " .. tostring(prog) .. " in front)"
      end
      -- Rex leaves that list out when it is longer than 16 or one of its
      -- processes has exited: then an agent among them cannot be ruled out
      if agents.parents_unknown(proc) then
        return false, "the programs above its foreground program (" .. tostring(prog) .. ") cannot be listed, so an agent among them cannot be ruled out"
      end
    elseif not agents.is_gone(g.parent) then
      return false, "its pane could not be confirmed closed"
    end
    if not opts.force then
      -- Without --force the children must be shown to be this conversation's
      -- own: started by an agent, in the conversation this pane now runs.
      for _, k in ipairs(g.kids) do
        if k.parent_was_agent ~= true then
          return false, k.name .. " was not started by an agent there (only the operator can decide otherwise: adopt --force asks in the Rex app)"
        end
        local theirs = k.parent_conversation
        if not theirs then
          return false, k.name .. " has no recorded conversation, so this pane cannot show it is the same one (only the operator can decide otherwise: adopt --force asks in the Rex app)"
        end
        if conv.mine == nil then
          conv.mine = agents.conversation(me) or false
        end
        if not conv.mine then
          return false, "this pane has no resume record yet, so it cannot show it is the same conversation: try again in a minute (only the operator can decide otherwise: adopt --force asks in the Rex app)"
        elseif conv.mine ~= theirs then
          return false, k.name .. " was started by another conversation (only the operator can decide otherwise: adopt --force asks in the Rex app)"
        end
      end
    end
    return true
  end
  local who = rest[1]
  if not who then
    local list = {}
    for _, g in ipairs(order) do
      local ok, why = verdict(g)
      list[#list + 1] = { parent = g.parent, name = g.name, children = #g.kids, adoptable = ok, why = why }
      say(string.format("%-10s %-44s %d children  %s", g.name, g.parent, #g.kids, ok and "can be adopted" or ("no: " .. why)))
    end
    return out(list, true)
  end
  local found = {}
  for _, g in ipairs(order) do
    if g.parent == who or g.name == who or util.short(g.parent) == who then
      found[#found + 1] = g
    end
  end
  if #found == 0 then
    util.fail("no rex-team children belong to " .. who)
  elseif #found > 1 then
    util.fail("refused: " .. who .. " names more than one old parent; use the full block id (rex-team adopt lists them)")
  end
  local g = found[1]
  local ok, why = verdict(g)
  if not ok then
    util.fail("refused: " .. g.name .. ": " .. why)
  end
  local myname
  if not opts.force then
    if conv.mine == nil then
      conv.mine = agents.conversation(me) or false
    end
    myname = my_name()
  else
    -- Only a person's click in the Rex app answers this; then everything is
    -- read and checked again, and exactly the children shown are adopted.
    local function ids(list)
      local out = {}
      for _, k in ipairs(list) do
        out[#out + 1] = k.block_id
      end
      return out
    end
    local seen = ids(g.kids)
    local reply, cwhy = confirm.ask("adopt", { old = g.parent, new = me })
    if not reply then
      util.fail("refused: " .. g.name .. ": not confirmed in the Rex app (" .. tostring(cwhy) .. "). Nothing was adopted.")
    end
    -- this pane's own facts for the records, read after the answer
    conv.mine = agents.conversation(me) or false
    myname = my_name()
    -- fresh reads: the children (each must be readable), the old pane ...
    registry.refresh()
    g.kids = registry.adoptable(g.parent, me)
    local now = ids(g.kids)
    local unsure = false
    for _, k in ipairs(g.kids) do
      local kst = agents.status(k.block_id)
      if kst == "gone" or kst == "unknown" then
        unsure = true
      end
    end
    if unsure or not confirm.same_children(now, reply.kids, seen) then
      util.fail("refused: " .. g.name .. ": its children changed or cannot be read while the question was open. Nothing was adopted.")
    end
    ok, why = verdict(g)
    if not ok then
      util.fail("refused: " .. g.name .. ": " .. why .. ". Nothing was adopted.")
    end
    -- ... and last the caller and this pane, directly before the writes
    -- (check_me never waits; the watcher is looked after once they are done)
    check_me()
    local mine_now = agents.status(me)
    if mine_now == "gone" or mine_now == "unknown" then
      util.fail("refused: " .. g.name .. ": this pane cannot be read any more. Nothing was adopted.")
    end
  end
  -- this pane is read again before each record write: once it has closed
  -- or cannot be read, the children not yet moved stay with the old parent
  local function still_ok(rec)
    local st = agents.status(me)
    if st == "gone" or st == "unknown" then
      return "the adopting pane closed or cannot be read"
    end
    local okc = pcall(check_me)
    if not okc then
      return "the adopting pane no longer passes the caller check"
    end
    local kst = agents.status(rec.block_id)
    if kst == "gone" or kst == "unknown" then
      return "the child's pane closed or cannot be read"
    end
    return nil
  end
  local moved, failed = registry.adopt(g.kids, g.parent, {
    parent = me, parent_name = myname, parent_session = rex.session_id, parent_conversation = conv.mine or nil,
  }, still_ok)
  look_after_watcher()
  if #failed > 0 then
    local left = {}
    for _, f in ipairs(failed) do
      left[#left + 1] = f.name .. " (" .. tostring(f.err) .. ")"
    end
    util.fail("adopted " .. (#moved > 0 and table.concat(moved, ", ") or "none") .. "; left with the old parent: " .. table.concat(left, ", "))
  end
  if #moved > 0 then
    -- tabbed children keep their tabs where they are; their glyphs are set again under this pane
    local okay, n, terr = pcall(require("rexteam.tabs").arrange, rex.session_id, me)
    if not okay or n == nil then
      util.warn("the tree labels of the adopted children's tabs could not be set (" .. tostring(okay and terr or n) .. ")")
    end
  end
  say(#moved > 0 and ("adopted " .. table.concat(moved, ", ")) or "nothing adopted")
  return out({ adopted = moved, from = g.parent })
end

-- The inbox hook's sweep (hooks/inbox_hook.py, loaded by a python3 of its
-- own, not started as a hook): what the inbox folders still hold for Claude
-- Code processes that have ended is written to undelivered.log and removed.
-- Run by ls once the caller is known to be in its pane and its options are
-- read. Returns how many were written down and how many set-aside files
-- lie in the inbox folders; 0, 0 when it cannot run.
local function sweep_inbox()
  local hook = util.root() .. "/hooks/inbox_hook.py"
  local state = util.state_dir()
  if state:sub(1, 1) ~= "/" or not util.exists(hook) then
    return 0, 0
  end
  local r = rex.exec({ "python3", "-I", "-B", "-c",
    'import runpy, sys\ntry:\n    n, b = runpy.run_path(sys.argv[1], run_name="rexteam_sweep")["sweep"](sys.argv[2])\nexcept BaseException:\n    n, b = 0, 0\nprint(int(n), int(b))',
    hook, state })
  local n, b
  if r and r.ok then
    n, b = tostring(r.stdout):match("^(%d+) (%d+)")
  end
  return tonumber(n) or 0, tonumber(b) or 0
end

local function trouble(swept, bad_inbox)
  for key, why in pairs(registry.damaged) do
    util.warn("the record " .. registry.dir() .. "/" .. key .. ".json is not used: " .. why)
  end
  local bad = (tonumber(rex.args.bad_files) or 0) + (bad_inbox or 0)
  if bad > 0 then
    util.warn(bad .. " damaged file(s) were set aside under " .. util.state_dir() .. " (inbox/*/*.bad, outbox/*.bad): look at them, then delete them")
  end
  -- the sweep has already added its lines to the log, so its count only
  -- matters when the log cannot be read
  local n = math.max(outbox.undelivered_count(), swept or 0)
  if n > 0 then
    util.warn(n .. " message(s) could never be delivered: see " .. outbox.undelivered_path() .. " (delete the file once read)")
  end
end

function commands.ls()
  local opts = parse({ all = "switch" })
  need_me()
  -- only now, with the options read and the caller in its pane: what the
  -- inbox folders still hold for Claude Code processes that have ended is
  -- written down; trouble() below reports it with the other counts
  local swept, bad_inbox = sweep_inbox()
  local rows = {}
  local list = opts.all and registry.all() or prune(registry.children(me))
  for _, rec in ipairs(list) do
    local eff, raw = effective(rec)
    -- A child that was at a dialog when it was started had no resume record
    -- then. Once it is past the dialog, its own parent looks again.
    local later = rec.resume_note == "at a prompt" or rec.resume_note == "the launch queue was lost" or rec.resume_note == "none"
    if rec.parent == me and later and (eff == "working" or eff == "stopped") then
      local found, same = spawn.resume_record(rec.block_id, rec.program)
      if found then
        rec = registry.update(rec.block_id, function(r)
          r.resumable = same and found.trusted == true
          r.resume_note = (not same and ("for another program (" .. tostring(found.program) .. ")")) or (found.trusted ~= true and "untrusted") or nil
        end) or rec
      end
    end
    rows[#rows + 1] = { name = rec.name, block_id = rec.block_id, parent_id = rec.parent, parent_was_agent = rec.parent_was_agent, program = rec.program, state = eff, status = raw, kind = rec.kind, parent = rec.parent_name, started_at = rec.started_at, resumable = rec.resumable }
    if rec.kind ~= "cmd" and eff ~= "gone" then
      -- How a message reaches it now: "inbox" when its Claude Code session
      -- has registered the hook (it is then never typed into), and "waiter"
      -- says whether that hook can take a message this moment; else "typed".
      local agent, prog, _, proc = agents.is_agent(rec.block_id)
      local reg, unreadable
      if agent and prog == "claude" then
        reg, unreadable = inbox.live(rec.block_id, proc)
      end
      if reg or unreadable then
        rows[#rows].delivery = "inbox"
        rows[#rows].waiter = reg ~= nil and inbox.beating(rec.block_id, reg)
      else
        rows[#rows].delivery = "typed"
      end
    end
    say(line(rec, eff, raw) .. (opts.all and ("  parent " .. tostring(rec.parent_name)) or ""))
  end
  trouble(swept, bad_inbox)
  return out(rows, true)
end

-- wait [--any] [--ignore-blocked] [--timeout S]: exit 0 when none is working
-- (with --any, as soon as one that was working during this call stops), 3 on
-- timeout, 4 at once when a child is blocked, in error, stopped on an API
-- error (named), or silent at what may be a dialog. A child waiting for a
-- usage limit counts as working. --ignore-blocked waits for the others and lists the blocked ones.
function commands.wait()
  local opts = parse({ any = "switch", timeout = "value", ["ignore-blocked"] = "switch" })
  need_me()
  local timeout = 540
  if opts.timeout then
    timeout = tonumber(opts.timeout) or util.usage("--timeout needs a number of seconds")
  end
  local deadline = os.time() + timeout
  local before, round = {}, 0
  while true do
    round = round + 1
    if round % 6 == 0 then
      registry.refresh() -- a child started or adopted meanwhile
    end
    local kids = prune(registry.children(me))
    local set = {}
    local working, blocked, rows, changed = 0, {}, {}, false
    for _, rec in ipairs(kids) do
      set[rec.block_id] = true
      local eff, raw = effective(rec)
      rows[#rows + 1] = { name = rec.name, state = eff, status = raw }
      if eff == "working" or eff == "unknown" or eff == "waiting" then
        working = working + 1
      elseif eff == "blocked" then
        blocked[#blocked + 1] = rec.name .. (raw:match("^stopped: ") and (" (" .. raw .. ")") or "")
      end
      local as = eff == "waiting" and "working" or eff -- a usage-limit wait is no stop
      if before[rec.block_id] == "working" and as ~= "working" then
        changed = true
      end
      before[rec.block_id] = as
    end
    local function finish(code, verdict)
      if O.json then
        print(rex.json.encode({ code = code, verdict = verdict, children = rows }, { indent = true }))
      else
        for _, r in ipairs(rows) do
          print(string.format("%-28s %-8s %s", r.name, r.state, r.status))
        end
        print(verdict)
      end
      rex.stop(code)
    end
    local needs = #blocked > 0 and (table.concat(blocked, ", ") .. (#blocked == 1 and " needs" or " need") .. " attention (rex-team read <name>, ask the operator)") or nil
    if needs and not opts["ignore-blocked"] then
      finish(4, "BLOCKED: " .. needs)
    elseif working == 0 then
      if #kids == 0 then
        finish(0, "NO CHILDREN")
      elseif needs then
        finish(4, "BLOCKED: the others are done; " .. needs)
      end
      finish(0, "DONE: none is working; read the reports and result files")
    elseif opts.any and changed then
      finish(0, "ONE STOPPED: run rex-team wait again for the rest")
    elseif os.time() >= deadline then
      finish(3, "STILL WORKING: run rex-team wait again")
    end
    rex.wait("block_event", function(ev)
      return set[ev.block_id] == true
    end, math.max(1, math.min(5, deadline - os.time())))
  end
end

-- Two siblings may write to each other when their parent named them as peers, or put both on the shared board.
local function peers_of(a, b)
  return util.contains(a.peers, b.short_name) or util.contains(b.peers, a.short_name) or (a.board == true and b.board == true)
end

-- Who "to" names for send: the parent, one of this pane's children,
-- or a peer sibling. A word that fits more than one of them is never guessed
-- at. Returns the target (a record, or { block_id, name } for the parent),
-- this pane's name and its own record.
local function resolve(to)
  local my, myrec = my_name()
  local found = {}
  local full_id = to:match("^block:[%x%-]+$") ~= nil
  if to == "parent" or (myrec and (to == myrec.parent or to == myrec.parent_name)) then
    if not myrec then
      util.fail("this pane was not started by rex-team, so it has no parent")
    end
    agents.learn(myrec.parent, myrec.parent_session or myrec.session_id)
    found[#found + 1] = { what = "the parent", rec = { block_id = myrec.parent, name = myrec.parent_name } }
  end
  if to ~= "parent" then
    local child = own_child(to)
    if child then
      found[#found + 1] = { what = "a child", rec = child }
    end
    if myrec then
      -- Only siblings named as peers can be meant: one that is no peer
      -- never makes a word ambiguous, it only gets a plainer refusal.
      local peers, others = {}, {}
      for _, s in ipairs(registry.children(myrec.parent)) do
        if s.block_id ~= me then
          local is_peer = peers_of(myrec, s)
          local list = is_peer and peers or others
          list[#list + 1] = s
        end
      end
      local function among(list)
        local sib, why, hits = registry.match(list, to)
        if not sib and why ~= "ambiguous" then
          sib, why, hits = registry.match(list, myrec.parent_name .. "-" .. to)
        end
        return sib, why, hits
      end
      local sib, why, hits = among(peers)
      if why == "ambiguous" then
        ambiguous(to, hits)
      end
      if sib then
        found[#found + 1] = { what = "a peer", rec = sib, sibling = true }
      elseif #found == 0 then
        local other, owhy = among(others)
        if other or owhy == "ambiguous" then
          util.fail("refused: " .. (other and other.name or to) .. " is a sibling but not a peer (the parent names peers with spawn --peers)")
        end
      end
    end
  end
  if #found == 0 then
    util.fail("refused: " .. to .. " is not this pane's parent, child or peer")
  elseif #found > 1 and not full_id then
    local kinds = {}
    for _, f in ipairs(found) do
      kinds[#kinds + 1] = f.what .. " (" .. f.rec.name .. ", " .. util.short(f.rec.block_id) .. ")"
    end
    util.fail("refused: " .. to .. " fits " .. table.concat(kinds, " and ") .. "; use the pane id in brackets")
  end
  local target = found[1].rec
  if found[1].sibling and not peers_of(myrec, target) then
    util.fail("refused: " .. target.name .. " is a sibling but not a peer (the parent names peers with spawn --peers)")
  end
  return target, my, myrec
end

-- REX_TEAM_SILENT_OK allowed typing into a program that reports no state
-- before 0.6.0; nothing reads it now.
local function warn_silent_ok()
  local v = os.getenv("REX_TEAM_SILENT_OK")
  if v and v ~= "" then
    util.warn("REX_TEAM_SILENT_OK is no longer read (0.6.0): rex-team does not type into a program that reports no state to Rex")
  end
end

-- send <to> <text...> | send <to> --file <path>: to = parent, a child, or a
-- peer sibling (same parent, named with --peers on either side).
function commands.send()
  local opts, rest = parse({ file = "value" }, true)
  local to = table.remove(rest, 1)
  local file = opts.file
  if file and #rest > 0 then
    util.usage("send takes either text or --file <path>, not both")
  end
  if not to or (not file and #rest == 0) then
    util.usage('usage: rex-team send <parent|name> "<text>"   or   rex-team send <parent|name> --file <path>')
  end
  need_me() -- the caller is checked before any file is opened
  warn_silent_ok()
  local text
  if file then
    local path = util.not_herdr(abs(file), "--file")
    -- the wrapper has followed links and looked at where the path really
    -- leads; what is read is that place, not the path as written
    local real = rex.args.file_real
    if rex.args.file_arg ~= file or type(real) ~= "string" or real == "" then
      util.fail("the --file path could not be checked for links, so it was not read (" .. path .. ")")
    end
    util.not_herdr(real, "--file (through a link)")
    text = util.read_file(real) or util.fail("cannot read " .. path)
  else
    text = table.concat(rest, " ")
  end
  if text == "" then
    util.usage('usage: rex-team send <parent|name> "<text>"   or   rex-team send <parent|name> --file <path>')
  end
  local target, my = resolve(to)
  local clean, why = message.check(text)
  if not clean then
    util.fail("refused: " .. why)
  end
  local own = target.parent == me
  -- Like hc: a send to an own child that is still booting waits up to 60
  -- seconds for its first status report.
  if own and target.kind ~= "cmd" and not target.seen_status then
    for _ = 1, 60 do
      if agents.status(target.block_id) ~= "none" then
        break
      end
      rex.sleep(1)
    end
  end
  local body = message.from(my, util.short(me), clean)
  local parts = { kind = "message", from = my, pane = util.short(me), text = clean, to_name = target.name }
  local _, before = agents.status(target.block_id) -- the mark is taken before anything is typed
  local ok, reason, code, seen
  local routed = false
  local strict = (own and target.program == "claude" and not target.seen_status) or nil
  -- has the target's program been seen to report a state? (its own record says so)
  local trec = registry.get(target.block_id)
  local reported = trec ~= nil and trec.seen_status == true
  if outbox.busy() and outbox.has_for(target.block_id) then
    -- earlier messages for this pane are still queued: this one goes behind them
    ok, reason, code = nil, "earlier messages for it are still queued", "blocked"
  else
    routed = true
    ok, reason, code, seen = post.deliver(target.block_id, { body = body, parts = parts }, { require_status = strict, reported = reported })
  end
  local via = ok and reason or nil -- "inbox": its Claude Code session took it; "typed"
  local queued = false
  if not ok and (code == "blocked" or code == "blocked_mid" or code == "silent" or code == "busy") then
    -- Never typed into a prompt or a dialog. The watcher delivers it once the pane can take it.
    if os.getenv("REX_TEAM_NO_WATCH") == "1" then
      util.fail("not delivered: " .. target.name .. ": " .. reason .. " (and the watcher is off, so it cannot be queued)")
    end
    -- The entry is for one Claude Code process only: the one the routing
    -- decision above was made for (not one looked up again afterwards).
    -- When nothing was routed (earlier messages are queued), the one that is
    -- registered now; and when that cannot be read, the entry is marked so
    -- that it is never typed.
    local to_pid, to_born, inbox_only = post.addressee(target.block_id, routed, seen)
    local put, perr = outbox.put({
      to = target.block_id, to_session = agents.session(target.block_id), to_name = target.name,
      body = body, parts = parts, from = my, kind = "message", require_status = strict,
      to_pid = to_pid, to_born = to_born, inbox_only = inbox_only,
    })
    if not put then
      util.fail("not delivered: " .. target.name .. ": " .. reason .. "; and it could not be queued (" .. tostring(perr) .. ")")
    end
    if not look_after_watcher() then
      util.warn("the message is queued, but the watcher that delivers it could not be started; the next rex-team command tries again")
    end
    queued = true
  elseif not ok then
    util.fail("not delivered: " .. target.name .. ": " .. reason .. (code == "enter" and "" or ". Nothing was typed."))
  end
  -- A message to one's own child is a new task: wait counts the child as
  -- working until it is seen working again.
  if own then
    registry.update(target.block_id, function(r)
      r.task = r.task or clean:sub(1, 200)
      r.task_sent_at = os.time()
      r.seen_working = false
      r.status_mark = before and before.updated_at or ""
    end)
  end
  if queued then
    say("queued for " .. target.name .. ": " .. reason .. ". It is delivered as soon as that pane can take it: do not send it again.")
  else
    say("sent to " .. target.name)
  end
  return out({ sent = not queued, queued = queued, to = target.name, via = via })
end

function commands.read()
  local opts, rest = parse({ lines = "value" })
  if not rest[1] then
    util.usage("usage: rex-team read <name> [--lines N]")
  end
  need_me()
  local rec = own_child(rest[1])
  if not rec then
    util.fail("read covers this pane's own children only (rex-team ls lists them)")
  end
  local n = 60
  if opts.lines then
    n = tonumber(opts.lines) or util.usage("--lines needs a number")
  end
  -- A long scrollback does not fit one reply: ask for a part, and when more
  -- remains read the end of it, which is the part a parent wants.
  local r, err = agents.call("format", rec.block_id, { trim = true, unwrap = true, max_bytes = 262144 })
  if not r then
    util.fail("cannot read " .. rec.name .. ": " .. tostring(err))
  end
  local text = r.content or ""
  if r.id and r.total and r.total > #text then
    -- A reply can be shorter than asked for (max_bytes counts the text once
    -- it is JSON-encoded), so read on until Rex says this is the end.
    local offset, parts, whole, terr = math.max(0, r.total - 131072), {}, false, nil
    for _ = 1, 8 do
      local part
      part, terr = agents.call("blob_read", rec.block_id, { id = r.id, offset = offset, max_bytes = 262144 })
      if not (part and type(part.data) == "string") then
        break
      end
      parts[#parts + 1] = part.data
      offset = offset + #part.data
      if part.eof then
        whole = true
        break
      end
      if #part.data == 0 then
        break
      end
    end
    if #parts > 0 then
      text = (table.concat(parts):gsub("^[^\n]*\n", "", 1)) -- the first line may be cut
      if not whole then
        util.warn("the end of " .. rec.name .. "'s screen may be missing (" .. tostring(terr or "more text than was read") .. ")")
      end
    else
      util.warn("only the start of " .. rec.name .. "'s screen could be read (" .. tostring(terr) .. ")")
    end
  end
  local lines = {}
  for l in (text .. "\n"):gmatch("(.-)\n") do
    lines[#lines + 1] = l
  end
  while #lines > 0 and lines[#lines] == "" do
    lines[#lines] = nil
  end
  local shown = table.concat(lines, "\n", math.max(1, #lines - n + 1), #lines)
  say(shown)
  return out({ name = rec.name, text = shown })
end

-- Close one child. The record is marked first, so the watcher sends no
-- "closed" note for it, and removed only once the pane is closed.
local function close_child(rec)
  local marked, merr = registry.update(rec.block_id, function(r)
    r.closing = os.time()
  end)
  if not marked then
    if merr then
      return nil, "its record could not be marked, so nothing was closed (" .. tostring(merr) .. ")"
    end
    -- No record any more. Either the watcher saw the pane close meanwhile,
    -- or the record can no longer be read: only Rex can say which.
    if agents.is_gone(rec.block_id) then
      return true
    end
    return nil, "its record could not be read any more, so nothing was closed (rex-team ls says what is wrong with it)"
  end
  if not agents.is_gone(rec.block_id) then
    local ok, err = agents.close(rec.block_id)
    if not ok and not agents.absent(err) then
      registry.update(rec.block_id, function(r)
        r.closing = nil
      end)
      return nil, err
    end
  end
  registry.remove(rec.block_id)
  return true
end

-- The panes under one child, deepest first, that end with it: not those
-- started with --outlive-parent (nor what is under them), not those already
-- being closed. At most 8 levels.
local function branch(id, acc, depth)
  if depth > 8 then
    return acc
  end
  for _, c in ipairs(registry.children(id)) do
    if not c.outlive_parent and not c.closing then
      branch(c.block_id, acc, depth + 1)
      acc[#acc + 1] = c
    end
  end
  return acc
end

-- kill <name> | kill --all [--dry-run]: closes the child and the whole branch
-- under it. --dry-run lists every pane that would be closed (children first,
-- the child last) and their number, and closes nothing.
function commands.kill()
  local opts, rest = parse({ all = "switch", ["dry-run"] = "switch" })
  if not opts.all and not rest[1] then
    util.usage("usage: rex-team kill <name> [--dry-run]   or   rex-team kill --all [--dry-run]")
  end
  need_me()
  local targets = {}
  if opts.all then
    targets = prune(registry.children(me))
  else
    local rec = own_child(rest[1])
    if not rec then
      util.fail("kill covers this pane's own children only (rex-team ls lists them)")
    end
    targets = { rec }
  end
  if opts["dry-run"] then
    local would = {}
    for _, rec in ipairs(targets) do
      for _, d in ipairs(branch(rec.block_id, {}, 1)) do
        would[#would + 1] = d
      end
      would[#would + 1] = rec
    end
    local names = {}
    for _, d in ipairs(would) do
      names[#names + 1] = d.name
      say(string.format("would close %s (%s)%s", d.name, d.block_id, d.parent == me and "" or ("  under " .. tostring(d.parent_name))))
    end
    say("dry run: " .. #would .. " pane(s) would be closed, none was")
    local rows = {}
    for _, d in ipairs(would) do
      rows[#rows + 1] = { name = d.name, block_id = d.block_id, parent = d.parent_name }
    end
    return out({ dry_run = true, would_close = rows, count = #would })
  end
  local closed, failed = {}, {}
  for _, rec in ipairs(targets) do
    -- what is under it goes first, at every depth: no pane outlives its
    -- parent (unless started with --outlive-parent); kill's own output is
    -- the report, so these get no "closed" note
    for _, d in ipairs(branch(rec.block_id, {}, 1)) do
      local dok, derr = close_child(d)
      if dok then
        closed[#closed + 1] = d.name
      else
        failed[#failed + 1] = d.name .. " (" .. tostring(derr) .. ")"
      end
    end
    local ok, err = close_child(rec)
    if ok then
      closed[#closed + 1] = rec.name
    else
      failed[#failed + 1] = rec.name .. " (" .. tostring(err) .. ")"
    end
  end
  if #failed > 0 then
    util.fail("could not close " .. table.concat(failed, ", ") .. (#closed > 0 and ("; closed " .. #closed .. ": " .. table.concat(closed, ", ")) or ""))
  end
  if #closed > 0 then
    -- the remaining tabbed children's glyphs (the watcher does it too, a moment later)
    local tabs = require("rexteam.tabs")
    local okay, n, terr = pcall(tabs.arrange, rex.session_id, me)
    if not okay or n == nil then
      util.warn("the tree labels of the remaining tabs could not be set (" .. tostring(okay and terr or n) .. ")")
    end
  end
  say(#closed > 0 and ("closed " .. #closed .. " pane(s): " .. table.concat(closed, ", ")) or "nothing to close")
  return out({ closed = closed, count = #closed }, false)
end

local fn = commands[cmd or ""]
if not fn then
  util.usage("unknown command " .. tostring(cmd) .. ": rex-team <spawn|ls|wait|send|read|kill|adopt|whoami|templates|hooks|version|doctor|snapshot> ... (rex-team help)")
end
fn()
