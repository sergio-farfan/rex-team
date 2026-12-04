-- rex-team: Herdr-style agent teams for Rex, run with rex do through ~/bin/rex/rex-team.
-- Commands: spawn, ls, wait, send, read, kill, whoami, templates.
package.path = rex.args.lib .. "/?.lua;" .. package.path

local util = require("rexteam.util")
local registry = require("rexteam.registry")
local agents = require("rexteam.agents")
local templates = require("rexteam.templates")
local spawn = require("rexteam.spawn")

local argv = rex.args.argv or {}
local me = rex.block_id
local cmd = table.remove(argv, 1)

local function out(v)
  if rex.args.json then
    print(rex.json.encode(v, { indent = true }))
  end
  return v
end

-- Parse --flag value / --switch options; returns opts and the remaining words.
local function parse(spec)
  local opts, rest = {}, {}
  local i = 1
  while i <= #argv do
    local a = argv[i]
    local name = a:match("^%-%-([%w%-]+)$")
    if a == "--" then
      rest[#rest + 1] = "--"
      for j = i + 1, #argv do
        rest[#rest + 1] = argv[j]
      end
      break
    elseif name and spec[name] == "value" then
      if i == #argv then
        util.fail("--" .. name .. " needs a value")
      end
      opts[name] = argv[i + 1]
      i = i + 1
    elseif name and spec[name] == "switch" then
      opts[name] = true
    elseif name then
      util.fail("unknown option --" .. name)
    else
      rest[#rest + 1] = a
    end
    i = i + 1
  end
  return opts, rest
end

local function need_me()
  if #util.list_dir(registry.dir()) > 0 then
    pcall(spawn.ensure_watcher) -- a server restart ends the watcher; start it again
  end
  if not me then
    util.fail("REX_BLOCK is not set: run rex-team inside a Rex pane")
  end
  local ok, err = agents.verify_caller(me, rex.args.pids)
  if not ok then
    util.fail(err)
  end
  return me
end

-- Drop registry records of this pane's children whose panes are gone
-- (closed by hand), so names can be reused and wait does not count them.
local function prune(list)
  local live = {}
  for _, rec in ipairs(list) do
    if rec.kind ~= "cmd" and agents.status(rec.block_id) == "gone" then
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

-- A child's effective state for waiting: working | blocked | stopped | exited.
local function effective(rec)
  if rec.kind == "cmd" then
    local proc = agents.process(rec.block_id)
    if not proc then
      return "exited", "gone"
    end
    if type(proc.last_exit) == "table" then
      return "exited", "exit " .. tostring(proc.last_exit.code or proc.last_exit.exit_code or "?")
    end
    -- After a server restart a plain program does not come back: its pane
    -- opens a shell instead, which never exits on its own. Only after a
    -- restart: a running shell script also shows a shell in the foreground.
    local SHELLS = { zsh = true, bash = true, sh = true, fish = true, dash = true, ksh = true }
    local prog = agents.program(proc)
    local restarted = rec.server_instance == nil or rec.server_instance ~= util.server_instance()
    if restarted and prog and SHELLS[prog] then
      return "exited", "came back as a shell"
    end
    return "working", "running"
  end
  local state, srec = agents.status(rec.block_id)
  if state == "gone" then
    return "exited", state
  end
  if state == "working" then
    if not rec.seen_working then
      rec.seen_working = true
      registry.put(rec)
    end
    return "working", state
  end
  if state == "blocked" or state == "error" then
    return "blocked", state
  end
  -- idle, done or nothing reported: the launch task counts as pending until
  -- the agent has been seen working, for up to three minutes after launch.
  -- A done (or error) record written after the task was sent means the turn
  -- ended, even when no poll saw it working (a fast turn).
  if state == "done" and srec and srec.updated_at ~= rec.status_mark then
    return "stopped", state
  end
  if rec.task and not rec.seen_working and os.time() - (rec.task_sent_at or rec.started_at or 0) < 180 then
    return "working", (state == "none" and "starting" or state .. " (task pending)")
  end
  return "stopped", state
end

local function line(rec, eff, raw)
  return string.format("%-28s %-8s %-22s %-12s %s", rec.name, eff, raw, rec.kind or "-", util.age(os.time() - (rec.started_at or os.time())))
end

local commands = {}

function commands.templates()
  local list = templates.list()
  if not rex.args.json then
    for _, t in ipairs(list) do
      print(string.format("%-18s %s", t.name, t.description))
    end
  end
  return out(list)
end

function commands.whoami()
  need_me()
  local name, rec = my_name()
  local r = { block_id = me, name = name, agent = rec ~= nil, parent = rec and rec.parent, parent_name = rec and rec.parent_name, peers = rec and rec.peers }
  if not rex.args.json then
    print(string.format("%s (%s)%s", name, me, rec and ("  parent " .. tostring(rec.parent_name)) or "  (not started by rex-team)"))
  end
  return out(r)
end

function commands.spawn()
  local opts, rest = parse({ cwd = "value", model = "value", effort = "value", peers = "value", ["dry-run"] = "switch", here = "switch", ["outlive-parent"] = "switch" })
  need_me()
  local words = {}
  for i = 3, #rest do
    if not (i == 3 and rest[i] == "--") then
      words[#words + 1] = rest[i]
    end
  end
  local rec = spawn.spawn({
    parent = me, session_id = rex.session_id, kind = rest[1], short_name = rest[2], words = words,
    cwd = opts.cwd or rex.args.cwd, model = opts.model, effort = opts.effort,
    peers = util.split_list(opts.peers), here = opts.here, dry_run = opts["dry-run"],
    outlive_parent = opts["outlive-parent"],
  })
  if not rex.args.json then
    print(rec.dry_run and rex.json.encode(rec, { indent = true }) or string.format("started %s in %s", rec.name, rec.block_id))
  end
  return out(rec)
end

-- adopt <pane>: take over the children of a pane that no longer runs an agent
-- (for example after a restart, when the parent was resumed in another tab).
-- Refused while that pane still runs an agent. Without <pane>, lists candidates.
function commands.adopt()
  local _, rest = parse({})
  need_me()
  local groups = {}
  for _, rec in ipairs(registry.all()) do
    if rec.parent ~= me then
      groups[rec.parent] = groups[rec.parent] or { name = rec.parent_name, kids = {} }
      table.insert(groups[rec.parent].kids, rec)
    end
  end
  local who = rest[1]
  if not who then
    local list = {}
    for parent, g in pairs(groups) do
      local alive = agents.status(parent) ~= "gone"
      local is_agent = alive and agents.is_agent(parent)
      list[#list + 1] = { parent = parent, name = g.name, children = #g.kids, parent_runs_agent = is_agent and true or false }
      if not rex.args.json then
        print(string.format("%-10s %-44s %d children%s", g.name, parent, #g.kids, is_agent and "  (still runs an agent: cannot adopt)" or ""))
      end
    end
    return out(list)
  end
  local old
  for parent, g in pairs(groups) do
    if parent == who or g.name == who or util.short(parent) == who then
      old = parent
    end
  end
  if not old then
    util.fail("no rex-team children belong to " .. who)
  end
  if agents.status(old) ~= "gone" and agents.is_agent(old) then
    util.fail("refused: " .. groups[old].name .. " still runs an agent; only its own session can hand its children over")
  end
  local myname = my_name()
  local moved = {}
  for _, rec in ipairs(groups[old].kids) do
    rec.parent = me
    rec.parent_name = myname
    rec.adopted_from = old
    registry.put(rec)
    moved[#moved + 1] = rec.name
  end
  spawn.ensure_watcher()
  if not rex.args.json then
    print("adopted " .. table.concat(moved, ", "))
  end
  return out({ adopted = moved, from = old })
end

function commands.ls()
  local opts = parse({ all = "switch" })
  need_me()
  local rows = {}
  local list = opts.all and registry.all() or prune(registry.children(me))
  for _, rec in ipairs(list) do
    local eff, raw = effective(rec)
    rows[#rows + 1] = { name = rec.name, block_id = rec.block_id, state = eff, status = raw, kind = rec.kind, parent = rec.parent_name, started_at = rec.started_at }
    if not rex.args.json then
      print(line(rec, eff, raw))
    end
  end
  return out(rows)
end

-- wait [--any] [--timeout S]: exit 0 when none is working (with --any, when
-- one stopped), 3 on timeout, 4 at once when one is blocked or in error.
function commands.wait()
  local opts = parse({ any = "switch", timeout = "value" })
  need_me()
  local kids = prune(registry.children(me))
  local set = {}
  for _, k in ipairs(kids) do
    set[k.block_id] = true
  end
  local deadline = os.time() + (tonumber(opts.timeout) or 540)
  local before = {}
  while true do
    local working, blocked, rows, changed = 0, {}, {}, false
    for _, rec in ipairs(kids) do
      local eff, raw = effective(rec)
      rows[#rows + 1] = { name = rec.name, state = eff, status = raw }
      if eff == "working" then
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
      if rex.args.json then
        print(rex.json.encode({ code = code, verdict = verdict, children = rows }, { indent = true }))
      else
        for _, r in ipairs(rows) do
          print(string.format("%-28s %-8s %s", r.name, r.state, r.status))
        end
        print(verdict)
      end
      rex.stop(code)
    end
    if #blocked > 0 then
      finish(4, "BLOCKED: " .. table.concat(blocked, ", ") .. " needs attention (rex-team read <name>, ask the operator)")
    elseif working == 0 then
      finish(0, #kids == 0 and "NO CHILDREN" or "DONE: none is working; read the reports and result files")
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

-- send <to> <text>: to = parent, a child, or a sibling (same parent).
function commands.send()
  local _, rest = parse({})
  local to = table.remove(rest, 1)
  local text = table.concat(rest, " ")
  if not to or text == "" then
    util.fail("usage: rex-team send <parent|name> <text>")
  end
  need_me()
  local my, myrec = my_name()
  local target
  if to == "parent" or (myrec and (to == myrec.parent or to == myrec.parent_name)) then
    if not myrec then
      util.fail("this pane was not started by rex-team, so it has no parent")
    end
    target = { block_id = myrec.parent, name = myrec.parent_name }
  else
    target = registry.match(prune(registry.children(me)), to) or registry.match(prune(registry.children(me)), my .. "-" .. to)
    if not target and myrec then
      local sibs = registry.children(myrec.parent)
      local sib = registry.match(sibs, to) or registry.match(sibs, myrec.parent_name .. "-" .. to)
      if sib and sib.block_id ~= me then
        target = sib
      end
    end
  end
  if not target then
    util.fail("refused: " .. to .. " is not this pane's parent, child or sibling")
  end
  -- Like hc: a send to an agent that has not reported any status yet (still
  -- booting) waits up to 60 seconds for its first report.
  for _ = 1, (target.parent == me) and 60 or 0 do
    if agents.status(target.block_id) ~= "none" then
      break
    end
    rex.sleep(1)
  end
  local is_agent, prog = agents.is_agent(target.block_id)
  if not is_agent then
    util.fail("refused: " .. target.name .. " is running " .. tostring(prog) .. ", not an agent")
  end
  text = util.strip_controls(text)
  if #text > util.MAX_MESSAGE then
    util.fail("message longer than " .. util.MAX_MESSAGE .. " characters: put it in a file and send the path")
  end
  if text:match("^%s*[!/]") then
    util.fail("refused: a message may not start with ! or /")
  end
  if text:find("<%s*/?%s*rex%-team") or text:find("<%s*/?%s*hc[%s>]") then
    util.fail("refused: the message imitates a rex-team or hc tag")
  end
  local body = string.format('<rex-team from="%s" pane="%s">\n%s\n</rex-team>', my, util.short(me), text)
  local ok, err = agents.deliver(target.block_id, body)
  if not ok then
    util.fail("not delivered: " .. tostring(err))
  end
  -- A message to one's own child is a new task: wait counts the child as
  -- working until it is seen working again.
  if target.parent == me then
    target.task = target.task or text:sub(1, 200)
    target.task_sent_at = os.time()
    target.seen_working = false
    local _, srec = agents.status(target.block_id)
    target.status_mark = srec and srec.updated_at or ""
    registry.put(target)
  end
  if not rex.args.json then
    print("sent to " .. target.name)
  end
  return out({ sent = true, to = target.name })
end

function commands.read()
  local opts, rest = parse({ lines = "value" })
  need_me()
  local kids = prune(registry.children(me))
  local rec = registry.match(kids, rest[1] or "") or registry.match(kids, my_name() .. "-" .. (rest[1] or ""))
  if not rec then
    util.fail("read covers this pane's own children only")
  end
  local r, err = agents.call("format", rec.block_id, { trim = true, unwrap = true })
  if not r then
    util.fail(tostring(err))
  end
  local text = r.content or r.text or ""
  local n = tonumber(opts.lines) or 60
  local lines = {}
  for l in (text .. "\n"):gmatch("(.-)\n") do
    lines[#lines + 1] = l
  end
  local shown = table.concat(lines, "\n", math.max(1, #lines - n + 1), #lines)
  if not rex.args.json then
    print(shown)
  end
  return out({ name = rec.name, text = shown })
end

function commands.kill()
  local _, rest = parse({})
  need_me()
  local kids = prune(registry.children(me))
  local rec = registry.match(kids, rest[1] or "") or registry.match(kids, my_name() .. "-" .. (rest[1] or ""))
  if not rec then
    util.fail("kill covers this pane's own children only")
  end
  registry.remove(rec.block_id) -- first, so the watcher does not note this close
  if agents.status(rec.block_id) ~= "gone" then
    local ok, err = rex.call("block.close", { block_id = rec.block_id, session_id = rec.session_id })
    if not ok then
      registry.put(rec)
      util.fail("could not close " .. rec.name .. ": " .. tostring(err))
    end
  end
  if not rex.args.json then
    print("closed " .. rec.name)
  end
  return out({ closed = rec.name })
end

local fn = commands[cmd or ""]
if not fn then
  util.fail("usage: rex-team <spawn|ls|wait|send|read|kill|adopt|whoami|templates> ... (rex-team help)")
end
fn()
