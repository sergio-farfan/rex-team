-- ==============================================================================
--  Title        : rex-team unit tests: registry (who started which agent)
--  File         : rex-team/tests/unit/registry_test.lua
--  Description  : Lua 5.1, run by run.lua under "rex do" (tests/run-unit.sh).
--  Author       : Sergio Farfan <sergio.farfan@gmail.com>
--  Version      : 2.1.0
--  Created      : 2026-12-04
--  Updated      : 2026-12-06
--  License      : MIT (see LICENSE)
--  Repository   : https://github.com/sergio-farfan/rex-team
--  Runtime      : Lua 5.1 under "rex do" (Rex CLI)
-- ==============================================================================

local util = require("rexteam.util")
local registry = require("rexteam.registry")

local A = "block:aaaaaaaa-0000-4000-8000-000000000001"
local B = "block:bbbbbbbb-0000-4000-8000-000000000002"
local C = "block:cccccccc-0000-4000-8000-000000000003"
local P1 = "block:11111111-0000-4000-8000-000000000001"
local P2 = "block:22222222-0000-4000-8000-000000000002"
local SES = "session:99999999-0000-4000-8000-000000000009"

local function rec(id, short, parent, started, extra)
  local r = { block_id = id, name = "p1-" .. short, short_name = short, parent = parent, parent_name = "p1", kind = "fake", session_id = SES, started_at = started }
  for k, v in pairs(extra or {}) do
    r[k] = v
  end
  return r
end

local function names(list)
  local out = {}
  for _, r in ipairs(list) do
    out[#out + 1] = r.short_name
  end
  return out
end

return function(t)
  t.eq(registry.dir(), os.getenv("REX_TEAM_STATE") .. "/agents", "dir is under the state folder")
  rex.exec({ "rm", "-rf", registry.dir() })
  registry.refresh()

  t.eq(registry.get(A), nil, "get of an unknown id is nil")
  t.eq(registry.all(), {}, "all of a missing folder is empty")
  t.eq(registry.count(), 0, "count of a missing folder is 0")

  t.ok(registry.put(rec(A, "alpha", P1, 30)), "put A")
  t.ok(registry.put(rec(B, "beta", P2, 10)), "put B")
  t.ok(registry.put(rec(C, "gamma", P1, 20)), "put C")
  t.eq(registry.count(), 3, "count follows put without reading the folder again")

  local got = registry.get(A)
  t.eq(got and got.name, "p1-alpha", "get returns the record")
  t.eq(got and got.started_at, 30, "get returns numbers")
  t.ok(util.exists(registry.dir() .. "/aaaaaaaa-0000-4000-8000-000000000001.json"), "the file is named after the block id")
  t.eq(names(registry.all()), { "beta", "gamma", "alpha" }, "all is sorted by started_at")
  t.eq(names(registry.children(P1)), { "gamma", "alpha" }, "children of P1, oldest first")
  t.eq(registry.children("block:00000000-0000-4000-8000-00000000ffff"), {}, "children of an unknown parent")

  -- put refuses what it would not read back
  local okp, why = registry.put(rec(A, "has space", P1, 1))
  t.eq(okp, nil, "put refuses a name with a space")
  t.ok(tostring(why):find("bad name", 1, true) ~= nil, "and says which field: " .. tostring(why))
  t.eq(registry.put(rec(A, "x", "not-a-block", 1)), nil, "put refuses a bad parent")
  local nos = rec(A, "x", P1, 1)
  nos.session_id = nil
  t.eq(registry.put(nos), nil, "put refuses a record without a session")
  t.eq(registry.get(A).short_name, "alpha", "a refused put leaves the old record")
  t.fails(function() registry.put({ block_id = "not hex!" }) end, "not a block id", "put raises on a bad block id")
  t.fails(function() registry.get("../etc") end, "not a block id", "get raises on a path-like id")
  t.fails(function() registry.get("aaaaaaaa-0000-4000-8000-000000000001") end, "not a block id", "get wants the block: prefix")

  -- files that are not what rex-team writes are not used, and are reported
  local d = registry.dir()
  util.write_file(d .. "/00000000-0000-4000-8000-000000000a01.json", "this is not json {")
  util.write_file(d .. "/00000000-0000-4000-8000-000000000a02.json", '{"name": "no block id"}')
  util.write_file(d .. "/00000000-0000-4000-8000-000000000a03.json", "42")
  util.write_file(d .. "/00000000-0000-4000-8000-000000000a04.json", rex.json.encode(rec(A, "forged", P1, 5)))
  local evil = rec("block:00000000-0000-4000-8000-000000000a05", "evil", P1, 5)
  evil.name = 'x" note="blocked'
  util.write_file(d .. "/00000000-0000-4000-8000-000000000a05.json", rex.json.encode(evil))
  util.write_file(d .. "/note.txt", "not a record")
  util.write_file(d .. "/junk.json", "{}")
  registry.refresh()
  local all = registry.all()
  t.eq(names(all), { "beta", "gamma", "alpha" }, "only the three good records are used")
  t.ok(registry.damaged["00000000-0000-4000-8000-000000000a01"] ~= nil, "a file that is not JSON is reported")
  t.ok(registry.damaged["00000000-0000-4000-8000-000000000a03"] ~= nil, "a scalar is reported")
  t.ok(tostring(registry.damaged["00000000-0000-4000-8000-000000000a04"]):find("does not match", 1, true) ~= nil, "a record under another pane's file name is reported")
  t.ok(tostring(registry.damaged["00000000-0000-4000-8000-000000000a05"]):find("bad name", 1, true) ~= nil, "a name with quote characters is reported")
  rex.exec({ "sh", "-c", 'rm -f "$1"/00000000-* "$1"/note.txt "$1"/junk.json', "sh", d })
  registry.refresh()
  t.eq(next(registry.damaged), nil, "refresh clears the list of damaged files")

  -- update works on the record as it is on disk now
  local stale = registry.get(A)
  local other = registry.get(A)
  other.seen_working = true
  registry.put(other) -- another process wrote meanwhile
  stale.noted = "x"
  local up = registry.update(A, function(r)
    r.noted = "blocked@1"
  end)
  t.eq(up and up.noted, "blocked@1", "update returns the changed record")
  t.eq(registry.get(A).seen_working, true, "update keeps what another writer added")
  t.eq(registry.get(A).noted, "blocked@1", "update wrote its own change")
  local same = registry.update(A, function(r)
    r.noted = "never written"
    return false
  end)
  t.eq(same and same.short_name, "alpha", "a function that returns false still gets the record back")
  t.eq(registry.get(A).noted, "blocked@1", "and nothing was written")

  -- remove, and update never brings a removed record back
  t.ok(registry.remove(B), "remove returns true")
  t.eq(registry.get(B), nil, "the removed record is gone")
  t.eq(registry.count(), 2, "count follows remove")
  t.eq(registry.update(B, function(r) r.noted = "late" end), nil, "update of a removed record returns nil")
  t.eq(registry.get(B), nil, "and does not bring it back")
  t.ok(not registry.remove(B), "remove of a missing record is false")

  -- match: block id, full name, short pane id, short name; never a guess
  local list = {
    { block_id = "block:11111111-aaaa-4000-8000-0000000abcde", name = "p1-w1", short_name = "w1" },
    { block_id = "block:22222222-bbbb-4000-8000-0000000fedcb", name = "p2-w1", short_name = "w1" },
    { block_id = "block:33333333-cccc-4000-8000-000000012345", name = "p1-w2", short_name = "w2" },
  }
  t.eq(registry.match(list, "block:33333333-cccc-4000-8000-000000012345").short_name, "w2", "match by block id")
  t.eq(registry.match(list, "p1-w2").short_name, "w2", "match by full name")
  t.eq(registry.match(list, "w2").name, "p1-w2", "match by short name")
  t.eq(registry.match(list, util.short(list[3].block_id)).name, "p1-w2", "match by short pane id")
  t.eq(registry.match(list, "p2-w1").name, "p2-w1", "a full name picks one of two with the same short name")
  local r, why2, hits = registry.match(list, "w1")
  t.eq(r, nil, "a short name two children share matches neither")
  t.eq(why2, "ambiguous", "and says it is ambiguous")
  t.eq(hits and #hits, 2, "and returns both")
  t.eq(registry.match(list, "nobody"), nil, "no match")
  t.eq(registry.match(list, ""), nil, "empty name")
  t.eq(registry.match(list, nil), nil, "nil name")
  t.eq(registry.match({}, "w1"), nil, "empty list")

  -- one word that fits two children in different ways is not guessed at:
  -- a child named like another child's short pane id
  local x1 = rec("block:44444444-dddd-4000-8000-000000abc123", "plain", P1, 1)
  local x2 = rec("block:55555555-eeee-4000-8000-000000000777", "abc123", P1, 2)
  local rx, whyx, hitsx = registry.match({ x1, x2 }, "abc123")
  t.eq(rx, nil, "a name that is also another child's short pane id matches neither")
  t.eq(whyx, "ambiguous", "and is called ambiguous")
  t.eq(#(hitsx or {}), 2, "with both candidates")
  t.eq(registry.match({ x1, x2 }, "block:55555555-eeee-4000-8000-000000000777").short_name, "abc123", "the full pane id still picks one")
  t.eq(registry.match({ x1, x2 }, "plain").short_name, "plain", "and so does a name only one has")

  -- every field has the type rex-team writes: a wrong one makes the record
  -- unusable instead of stopping a listing
  local function refused(extra, what)
    local okx, whyy = registry.put(rec(A, "typed", P1, 5, extra))
    t.eq(okx, nil, "put refuses " .. what)
    t.ok(tostring(whyy):find("bad ", 1, true) ~= nil, "and names the field: " .. tostring(whyy))
  end
  refused({ started_at = "yesterday" }, "a started_at that is not a number")
  refused({ closing = true }, "a closing mark that is not a time")
  refused({ seen_status = "yes" }, "a seen_status that is not true or false")
  refused({ peers = "a,b" }, "peers that are not a list")
  refused({ peers = { "ok", "not ok" } }, "a peer name with a space")
  refused({ parent_conversation = 12 }, "a conversation id that is not text")
  t.ok(registry.put(rec(A, "typed", P1, 5, { peers = { "a", "b" }, closing = 5, seen_status = true, resumable = false, server_instance = "x" })), "a record with well-typed fields is written")
  util.write_file(registry.dir() .. "/00000000-0000-4000-8000-000000000b01.json", rex.json.encode({
    block_id = "block:00000000-0000-4000-8000-000000000b01", name = "p1-odd", short_name = "odd", parent = P1, parent_name = "p1",
    kind = "fake", session_id = SES, started_at = "soon",
  }))
  registry.refresh()
  local all = registry.all() -- must not raise while sorting
  t.ok(type(all) == "table", "a record with a wrong started_at does not stop the listing")
  t.ok(tostring(registry.damaged["00000000-0000-4000-8000-000000000b01"]):find("started_at", 1, true) ~= nil, "it is reported as damaged")
  os.remove(registry.dir() .. "/00000000-0000-4000-8000-000000000b01.json")
  registry.remove(A)
  registry.refresh()

  -- adoptable and adopt (0.6.0): the children of an old parent that are not
  -- being closed and are not the new parent or above it; adopt moves only
  -- the records that still belong to the old parent and are not being closed
  do
    local OLD = "block:0a0a0a0a-0000-4000-8000-0000000000a0"
    local NEW = "block:0b0b0b0b-0000-4000-8000-0000000000b0"
    local OTHER = "block:0c0c0c0c-0000-4000-8000-0000000000c0"
    local K1 = "block:0d0d0d0d-0000-4000-8000-0000000000d1"
    local K2 = "block:0d0d0d0d-0000-4000-8000-0000000000d2"
    local K3 = "block:0d0d0d0d-0000-4000-8000-0000000000d3"
    registry.put(rec(K1, "ka", OLD, 1))
    registry.put(rec(K2, "kb", OLD, 2, { closing = 9 }))
    registry.put(rec(K3, "kc", OTHER, 3))
    registry.put(rec(NEW, "newp", OLD, 4)) -- the adopting pane is itself a child of OLD
    t.eq(names(registry.adoptable(OLD, NEW)), { "ka" }, "adoptable: not the one being closed, not the adopting pane")
    t.ok(registry.above(NEW)[OLD] == true and registry.above(NEW)[NEW] == true, "above: the pane and its parent")
    local moved = registry.adopt({ K1, registry.get(K2), K3 }, OLD, { parent = OTHER, parent_name = "q1", parent_session = SES, parent_conversation = "conv-1" })
    t.eq(moved, { "p1-ka" }, "adopt moves only what still belongs to the old parent and is not being closed")
    local k1 = registry.get(K1)
    t.eq({ k1.parent, k1.parent_name, k1.adopted_from, k1.parent_was_agent, k1.parent_conversation, k1.parent_session }, { OTHER, "q1", OLD, true, "conv-1", SES }, "the moved record names its new parent")
    t.eq(registry.get(K2).parent, OLD, "the record being closed keeps its parent")
    t.eq(registry.get(K3).parent, OTHER, "a record of another parent is not touched")
    t.eq(registry.get(K3).adopted_from, nil, "and not marked as adopted")
    t.eq(registry.adopt({ K1 }, OLD, { parent = NEW, parent_name = "q2" }), {}, "a record adopted meanwhile is not moved again")
    -- F6: a write that fails is reported with its name; the others still move
    do
      registry.put(rec(K1, "ka", OLD, 1))
      registry.put(rec(K3, "kc", OLD, 3))
      local real_put = registry.put
      local P = {}
      registry.put = function(r)
        if r.block_id == K3 then
          return nil, "disk full (stub)"
        end
        return real_put(r)
      end
      local okp, perr = pcall(function()
        P.moved, P.failed = registry.adopt({ K1, registry.get(K3) }, OLD, { parent = OTHER, parent_name = "q1", parent_session = SES })
      end)
      registry.put = real_put
      t.ok(okp, "the failed-write check ran: " .. tostring(perr))
      t.eq(P.moved, { "p1-ka" }, "the record that could be written moved")
      t.eq(P.failed, { { name = "p1-kc", err = "disk full (stub)" } }, "the one whose write failed is named, with the error")
      t.eq(registry.get(K3).parent, OLD, "and keeps the old parent")
    end
    -- H2 (C15): still_ok is asked before each write; a reason stops the loop
    do
      registry.put(rec(K1, "ka", OLD, 1))
      registry.put(rec(K2, "kb", OLD, 2))
      registry.put(rec(K3, "kc", OLD, 3))
      local Z = { asked = 0 }
      local okz, zerr = pcall(function()
        Z.moved, Z.failed = registry.adopt({ registry.get(K1), registry.get(K2), registry.get(K3) }, OLD, { parent = OTHER, parent_name = "q1", parent_session = SES }, function()
          Z.asked = Z.asked + 1
          if Z.asked >= 2 then
            return "the adopting pane closed or cannot be read"
          end
          return nil
        end)
      end)
      t.ok(okz, "the still_ok check ran: " .. tostring(zerr))
      t.eq(Z.moved, { "p1-ka" }, "still_ok refusing before the second write: one moved")
      t.eq(Z.failed, { { name = "p1-kb", err = "the adopting pane closed or cannot be read" }, { name = "p1-kc", err = "the adopting pane closed or cannot be read" } }, "the two not written are named, with the reason")
      t.eq(Z.asked, 2, "still_ok is not asked again after it refused")
      t.eq({ registry.get(K1).parent, registry.get(K2).parent, registry.get(K3).parent }, { OTHER, OLD, OLD }, "on disk: the first moved, the other two keep the old parent")
      t.eq({ registry.get(K2).adopted_from, registry.get(K3).adopted_from }, {}, "and are not marked as adopted")
    end
    -- J1 (C15): still_ok gets each record in turn; a refusal on the second
    -- child's own state leaves it and the rest with the old parent
    do
      registry.put(rec(K1, "ka", OLD, 1))
      registry.put(rec(K2, "kb", OLD, 2))
      registry.put(rec(K3, "kc", OLD, 3))
      local seen = {}
      local moved2, failed2 = registry.adopt({ registry.get(K1), registry.get(K2), registry.get(K3) }, OLD, { parent = OTHER, parent_name = "q1", parent_session = SES }, function(r)
        seen[#seen + 1] = r.block_id
        if r.block_id == K2 then
          return "the child's pane closed or cannot be read"
        end
        return nil
      end)
      t.eq(seen, { K1, K2 }, "still_ok sees each record in turn, and stops at the refusal")
      t.eq(moved2, { "p1-ka" }, "only the first moved")
      t.eq(#failed2, 2, "the refused child and the one after it are named")
      t.eq({ registry.get(K1).parent, registry.get(K2).parent, registry.get(K3).parent }, { OTHER, OLD, OLD }, "the second and third keep the old parent")
    end
    for _, id in ipairs({ K1, K2, K3, NEW }) do
      registry.remove(id)
    end
  end

  rex.exec({ "rm", "-rf", registry.dir() })
  registry.refresh()
end
