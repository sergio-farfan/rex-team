-- rex-team: Herdr-style agent teams for Rex, run with "rex do" through the
-- rex-team wrapper. Commands: spawn, ls, wait, send, read, kill, adopt,
-- whoami, templates, version.
package.path = rex.args.lib .. "/?.lua;" .. package.path

local util = require("rexteam.util")
local registry = require("rexteam.registry")
local agents = require("rexteam.agents")
local templates = require("rexteam.templates")
local message = require("rexteam.message")
local outbox = require("rexteam.outbox")
local spawn = require("rexteam.spawn")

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

-- The caller is checked before anything else happens; only then is the
-- watcher looked after (a server restart ends it).
local function need_me()
  if not me then
    util.usage("REX_BLOCK is not set: run rex-team inside a Rex pane")
  end
  agents.learn(me, rex.session_id)
  local ok, err = agents.verify_caller(me, rex.args.pids, rex.args.ps_ok)
  if not ok then
    util.fail(err)
  end
  if registry.count() > 0 or outbox.pending() then
    pcall(spawn.ensure_watcher)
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

function commands.templates()
  parse({})
  local list = templates.list()
  for _, t in ipairs(list) do
    say(string.format("%-18s %s", t.name, t.description))
  end
  return out(list, true)
end

function commands.whoami()
  parse({})
  need_me()
  local name, rec = my_name()
  local r = { block_id = me, name = name, agent = rec ~= nil, parent = rec and rec.parent, parent_name = rec and rec.parent_name, peers = rec and rec.peers }
  say(string.format("%s (%s)%s", name, me, rec and ("  parent " .. tostring(rec.parent_name)) or "  (not started by rex-team)"))
  return out(r)
end

function commands.spawn()
  local opts, rest = parse({ cwd = "value", model = "value", effort = "value", peers = "value", ["dry-run"] = "switch", here = "switch", ["outlive-parent"] = "switch" }, function(words)
    return words[1] == "cmd" and #words >= 2
  end)
  need_me()
  local words = {}
  for i = 3, #rest do
    if not (i == 3 and rest[i] == "--") then
      words[#words + 1] = rest[i]
    end
  end
  local rec = spawn.spawn({
    parent = me, session_id = rex.session_id, kind = rest[1], short_name = rest[2], words = words,
    cwd = abs(opts.cwd) or rex.args.cwd, model = opts.model, effort = opts.effort,
    peers = util.split_list(opts.peers), here = opts.here, dry_run = opts["dry-run"],
    outlive_parent = opts["outlive-parent"],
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
-- only identity Rex records). --force is for the operator (typed by hand):
-- it skips those two checks, for children with no recorded conversation.
function commands.adopt()
  local opts, rest = parse({ force = "switch" })
  need_me()
  -- this pane and the panes above it are never adopted (no pane becomes its own ancestor)
  local above, at, depth = { [me] = true }, registry.get(me), 0
  while at and depth < 50 do
    above[at.parent] = true
    at = registry.get(at.parent)
    depth = depth + 1
  end
  local groups, order = {}, {}
  for _, rec in ipairs(registry.all()) do
    if rec.parent ~= me and not above[rec.block_id] then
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
      local is_agent, prog, perr = agents.is_agent(g.parent)
      if perr then
        return false, "what runs in its pane cannot be read (" .. tostring(perr):sub(1, 80) .. ")"
      elseif is_agent then
        return false, "it still runs an agent (" .. tostring(prog) .. ")"
      end
    elseif not agents.is_gone(g.parent) then
      return false, "its pane could not be confirmed closed"
    end
    if not opts.force then
      -- Without --force the children must be shown to be this conversation's
      -- own: started by an agent, in the conversation this pane now runs.
      for _, k in ipairs(g.kids) do
        if k.parent_was_agent ~= true then
          return false, k.name .. " was not started by an agent there (the operator can add --force)"
        end
        local theirs = k.parent_conversation
        if not theirs then
          return false, k.name .. " has no recorded conversation, so this pane cannot show it is the same one (the operator can add --force)"
        end
        if conv.mine == nil then
          conv.mine = agents.conversation(me) or false
        end
        if not conv.mine then
          return false, "this pane has no resume record yet, so it cannot show it is the same conversation: try again in a minute (the operator can add --force)"
        elseif conv.mine ~= theirs then
          return false, k.name .. " was started by another conversation (the operator can add --force)"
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
  local myname = my_name()
  if conv.mine == nil then
    conv.mine = agents.conversation(me) or false
  end
  local moved = {}
  for _, k in ipairs(g.kids) do
    -- change the record as it is on disk now, and only if it still belongs to the old parent
    local rec = registry.update(k.block_id, function(r)
      if r.parent ~= g.parent or r.closing then
        return false -- adopted by someone else meanwhile, or being closed
      end
      r.adopted_from = g.parent
      r.parent = me
      r.parent_name = myname
      r.parent_session = rex.session_id
      r.parent_was_agent = true
      r.parent_conversation = conv.mine or nil
    end)
    if rec and rec.parent == me then
      moved[#moved + 1] = rec.name
    end
  end
  spawn.ensure_watcher()
  say(#moved > 0 and ("adopted " .. table.concat(moved, ", ")) or "nothing adopted")
  return out({ adopted = moved, from = g.parent })
end

local function trouble()
  for key, why in pairs(registry.damaged) do
    util.warn("the record " .. registry.dir() .. "/" .. key .. ".json is not used: " .. why)
  end
  local n = outbox.undelivered_count()
  if n > 0 then
    util.warn(n .. " message(s) could never be delivered: see " .. outbox.undelivered_path() .. " (delete the file once read)")
  end
end

function commands.ls()
  local opts = parse({ all = "switch" })
  need_me()
  local rows = {}
  local list = opts.all and registry.all() or prune(registry.children(me))
  for _, rec in ipairs(list) do
    local eff, raw = effective(rec)
    rows[#rows + 1] = { name = rec.name, block_id = rec.block_id, state = eff, status = raw, kind = rec.kind, parent = rec.parent_name, started_at = rec.started_at, resumable = rec.resumable }
    say(line(rec, eff, raw) .. (opts.all and ("  parent " .. tostring(rec.parent_name)) or ""))
  end
  trouble()
  return out(rows, true)
end

-- wait [--any] [--ignore-blocked] [--timeout S]: exit 0 when none is working
-- (with --any, as soon as one that was working during this call stops), 3 on
-- timeout, 4 at once when a child is blocked, in error, or silent at what may
-- be a dialog. --ignore-blocked waits for the others and lists the blocked ones.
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
      if eff == "working" or eff == "unknown" then
        working = working + 1
      elseif eff == "blocked" then
        blocked[#blocked + 1] = rec.name
      end
      if before[rec.block_id] == "working" and eff ~= "working" then
        changed = true
      end
      before[rec.block_id] = eff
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
  local text
  if file then
    local path = util.not_herdr(abs(file), "--file")
    text = util.read_file(path) or util.fail("cannot read " .. path)
  else
    text = table.concat(rest, " ")
  end
  if text == "" then
    util.usage('usage: rex-team send <parent|name> "<text>"   or   rex-team send <parent|name> --file <path>')
  end
  local my, myrec = my_name()
  -- Who "to" names: the parent, one of this pane's children, or a peer
  -- sibling. A word that fits more than one of them is never guessed at.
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
      local sibs = {}
      for _, s in ipairs(registry.children(myrec.parent)) do
        if s.block_id ~= me then
          sibs[#sibs + 1] = s
        end
      end
      local sib, why, hits = registry.match(sibs, to)
      if not sib and why ~= "ambiguous" then
        sib, why, hits = registry.match(sibs, myrec.parent_name .. "-" .. to)
      end
      if why == "ambiguous" then
        ambiguous(to, hits)
      end
      if sib then
        found[#found + 1] = { what = "a sibling", rec = sib, sibling = true }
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
  if found[1].sibling and not (util.contains(myrec.peers, target.short_name) or util.contains(target.peers, myrec.short_name)) then
    util.fail("refused: " .. target.name .. " is a sibling but not a peer (the parent names peers with spawn --peers)")
  end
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
  local _, before = agents.status(target.block_id) -- the mark is taken before anything is typed
  local ok, reason, code
  local strict = (own and target.program == "claude" and not target.seen_status) or nil
  -- has the target's program been seen to report a state? (its own record says so)
  local trec = registry.get(target.block_id)
  local reported = trec ~= nil and trec.seen_status == true
  if outbox.busy() and outbox.has_for(target.block_id) then
    -- earlier messages for this pane are still queued: this one goes behind them
    ok, reason, code = nil, "earlier messages for it are still queued", "blocked"
  else
    ok, reason, code = agents.deliver(target.block_id, body, { require_status = strict, reported = reported })
  end
  local queued = false
  if not ok and (code == "blocked" or code == "blocked_mid" or code == "silent") then
    -- Never typed into a prompt or a dialog. The watcher types it once the pane can take it.
    if os.getenv("REX_TEAM_NO_WATCH") == "1" then
      util.fail("not delivered: " .. target.name .. ": " .. reason .. " (and the watcher is off, so it cannot be queued)")
    end
    local put, perr = outbox.put({
      to = target.block_id, to_session = agents.session(target.block_id), to_name = target.name,
      body = body, from = my, kind = "message", require_status = strict,
    })
    if not put then
      util.fail("not delivered: " .. target.name .. ": " .. reason .. "; and it could not be queued (" .. tostring(perr) .. ")")
    elseif perr then
      util.warn(perr)
    end
    if not spawn.ensure_watcher() then
      util.warn("the message is queued, but the watcher that types it could not be started; the next rex-team command tries again")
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
    say("queued for " .. target.name .. ": " .. reason .. ". It is typed as soon as that pane can take it: do not send it again.")
  else
    say("sent to " .. target.name)
  end
  return out({ sent = not queued, queued = queued, to = target.name })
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

function commands.kill()
  local opts, rest = parse({ all = "switch" })
  if not opts.all and not rest[1] then
    util.usage("usage: rex-team kill <name>   or   rex-team kill --all")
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
  local closed, failed = {}, {}
  for _, rec in ipairs(targets) do
    local ok, err = close_child(rec)
    if ok then
      closed[#closed + 1] = rec.name
    else
      failed[#failed + 1] = rec.name .. " (" .. tostring(err) .. ")"
    end
  end
  if #failed > 0 then
    util.fail("could not close " .. table.concat(failed, ", ") .. (#closed > 0 and ("; closed " .. table.concat(closed, ", ")) or ""))
  end
  say(#closed > 0 and ("closed " .. table.concat(closed, ", ")) or "nothing to close")
  return out({ closed = closed }, false)
end

local fn = commands[cmd or ""]
if not fn then
  util.usage("unknown command " .. tostring(cmd) .. ": rex-team <spawn|ls|wait|send|read|kill|adopt|whoami|templates|version> ... (rex-team help)")
end
fn()
