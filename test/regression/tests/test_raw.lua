-- Regression: the raw table-access fast-function workloads used by
-- bench/raw.lua must keep their results against independent models, must keep
-- bypassing metamethods, and must produce identical results when JIT compiled
-- and when interpreted.
--
-- The loops live in bench/lib/raw.lua so this test exercises the benchmark's
-- exact code. Small sizes are used here; the benchmark checksums themselves are
-- pinned by test/regression/tests/test_bench_suite.lua.
--
-- rawget/rawset/rawequal are recorded by src/lj_ffrecord.c as the same
-- IR_ALOAD/IR_ASTORE and comparison IR that plain indexing emits, minus the
-- metamethod lookup. The semantic assertions below are the contract that makes
-- that lowering valid, so they are the part a "raw is just a normal read"
-- regression would break.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")
local raw = dofile(dir .. "/../../../bench/lib/raw.lua")

-- Models, built from the documented workload descriptions in bench/lib/raw.lua
-- with plain arithmetic only (no rawget/rawset/rawequal in either model):
--
--   * access: every full cycle of n steps increments each slot once, so cycle
--     c adds c per slot and the total is n * rounds(rounds - 1)/2.
--   * equal: the arrays hold a shared table, an interned string, two distinct
--     objects and a plain number, so a raw comparison is true except for the
--     object pair. The model gives every distinct value an identity id and
--     compares ids, which restates "same table" / "same object" without
--     calling rawequal.
local function access_model(rounds, n)
  return n * rounds * (rounds - 1) / 2
end

local function equal_model(rounds, n)
  local count = 0
  for i = 1, n do
    local m = i % 4
    local a_id, b_id
    if m == 0 then
      a_id, b_id = 10, 10      -- the shared table, same identity
    elseif m == 1 then
      a_id, b_id = 20, 20      -- the interned string, same identity
    elseif m == 2 then
      a_id, b_id = 30, 31      -- o1 and o2: distinct identities, __eq equal
    else
      a_id, b_id = i, i        -- numbers compare by value
    end
    if a_id == b_id then count = count + 1 end
  end
  return rounds * count
end

-- Pinned small values, including the zero-round and zero-element edges.
h.eq(raw.access(0, 10), 0, "access with no rounds is 0")
h.eq(raw.access(10, 0), 0, "access with no slots is 0")
h.eq(raw.access(1, 10), 0, "access reads the freshly zeroed slot on the first cycle")
h.eq(raw.access(2, 10), 10, "access of two cycles reads the first increment once")
h.eq(raw.access(3, 10), 30, "access of three cycles reads 0 + 1 per slot")
h.eq(raw.access(2, 1), 1, "access of one slot and two cycles is 1")
h.eq(raw.access(40, 100), 78000, "access 40 x 100 is n * rounds(rounds-1)/2")

h.eq(raw.equal(0, 8), 0, "equal with no rounds is 0")
h.eq(raw.equal(1, 0), 0, "equal with no slots is 0")
h.eq(raw.equal(1, 1), 1, "equal of the single interned-string slot is 1")
h.eq(raw.equal(1, 2), 1, "equal of the object pair slot is 0, total 1")
h.eq(raw.equal(1, 3), 2, "equal of a number slot is 1, total 2")
h.eq(raw.equal(1, 4), 3, "equal of a shared-table slot is 1, total 3")
h.eq(raw.equal(1, 8), 6, "equal of eight slots is 6")
h.eq(raw.equal(1, 10), 7, "equal of ten slots is 7")
h.eq(raw.equal(2, 4), 6, "equal of two cycles over four slots is 6")
-- The (o1, o2) pair is the pin for a *raw* comparison: with `==` the metatable
-- __eq makes it true and every slot would count, so this value would be 4.
h.ok(raw.equal(1, 4) ~= 4,
  "equal does not count the __eq-equal object pair as raw-equal")

-- Cross-check whole grids against the models rather than another copy of the
-- workload loop.
local access_bad, equal_bad = 0, 0
for rounds = 0, 3 do
  for n = 0, 40 do
    if raw.access(rounds, n) ~= access_model(rounds, n) then
      access_bad = access_bad + 1
    end
    if raw.equal(rounds, n) ~= equal_model(rounds, n) then
      equal_bad = equal_bad + 1
    end
  end
end
h.eq(access_bad, 0, "access matches its model on a 0..3 x 0..40 grid")
h.eq(equal_bad, 0, "equal matches its model on a 0..3 x 0..40 grid")

-- The semantic contract the lowering depends on: raw access and raw comparison
-- must not dispatch to metamethods.
local reads, writes = 0, 0
local proxy = setmetatable({}, {
  __index = function() reads = reads + 1; return 100 end,
  __newindex = function(t, k, v) writes = writes + 1; rawset(t, k, v * 2) end,
})
h.eq(rawget(proxy, "k"), nil, "rawget bypasses __index")
h.eq(reads, 0, "rawget did not call __index")
h.eq(proxy.k, 100, "a plain read still goes through __index")
h.eq(reads, 1, "a plain read calls __index once")

rawset(proxy, "k", 5)
h.eq(rawget(proxy, "k"), 5, "rawset stores directly instead of calling __newindex")
h.eq(writes, 0, "rawset did not call __newindex")
-- __newindex only fires for an absent key, so the plain write uses another one
-- (the rawset above already created "k").
proxy.other = 7
h.eq(rawget(proxy, "other"), 14, "a plain write still goes through __newindex")
h.eq(writes, 1, "a plain write calls __newindex once")

local eqmt = {__eq = function() return true end}
local o1, o2 = setmetatable({}, eqmt), setmetatable({}, eqmt)
h.ok(not rawequal(o1, o2), "rawequal ignores __eq for two distinct tables")
h.ok(o1 == o2, "__eq still makes two distinct tables compare equal")
h.ok(rawequal(o1, o1), "rawequal of a table with itself is true")
h.ok(rawequal("a", "a"), "rawequal of equal interned strings is true")
h.ok(not rawequal("a", "b"), "rawequal of different strings is false")
h.ok(rawequal(1, 1.0), "rawequal compares numbers by value across subtypes")
h.ok(not rawequal(1, "1"), "rawequal of a number and a string is false")
h.ok(rawequal(nil, nil), "rawequal of two nils is true")
h.ok(not rawequal(nil, false), "rawequal of nil and false is false")

-- JIT/interpreter parity at sizes large enough to be fully traced.
h.eq(h.jit_consistent(raw.access, "access", 4, 1000),
  access_model(4, 1000), "access 4 x 1000: JIT result matches the interpreter")
h.eq(h.jit_consistent(raw.equal, "equal", 4, 1000),
  equal_model(4, 1000), "equal 4 x 1000: JIT result matches the interpreter")

-- Both loops must actually be compiled; otherwise the parity checks above only
-- exercised the interpreter.
h.assert_traced(function() return raw.access(4, 1000) end, "access")
h.assert_traced(function() return raw.equal(4, 1000) end, "equal")

-- Dispatch assertions: the checksums alone cannot prove rawget/rawset/rawequal
-- are still called (a plain index and a plain comparison give the same result
-- on a table without metatable hooks). Wrapping the three globals must keep the
-- results and must observe exactly one call per loop step.
local get_calls, set_calls, eq_calls = 0, 0, 0
local real_get, real_set, real_eq = rawget, rawset, rawequal
rawget = function(t, k) get_calls = get_calls + 1; return real_get(t, k) end
rawset = function(t, k, v) set_calls = set_calls + 1; return real_set(t, k, v) end
rawequal = function(a, b) eq_calls = eq_calls + 1; return real_eq(a, b) end
local ok, access_v, equal_v = pcall(function()
  return raw.access(2, 5), raw.equal(1, 8)
end)
rawget, rawset, rawequal = real_get, real_set, real_eq
h.ok(ok, "the workloads still run with wrapped raw functions")
h.eq(access_v, 5, "access of 2 x 5 with wrapped raw functions is 5")
h.eq(get_calls, 10, "access calls rawget once per loop step")
h.eq(set_calls, 10, "access calls rawset once per loop step")
h.eq(equal_v, 6, "equal of eight slots with a wrapped rawequal is 6")
h.eq(eq_calls, 8, "equal calls rawequal once per loop step")

-- The originals are back in place.
h.eq(raw.access(2, 5), 5, "access is unchanged after the wrappers are removed")
h.eq(raw.equal(1, 8), 6, "equal is unchanged after the wrappers are removed")

h.done()
