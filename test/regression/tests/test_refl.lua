-- Regression: the base-library reflection workloads used by bench/refl.lua must
-- keep their results against independent models, must keep calling the five
-- base-library functions they are named after, and must produce identical
-- results when JIT compiled and when interpreted.
--
-- The loops live in bench/lib/refl.lua so this test exercises the benchmark's
-- exact code. Small sizes are used here; the benchmark checksums themselves are
-- pinned by test/regression/tests/test_bench_suite.lua.
--
-- src/lj_ffrecord.c records all five: type() as a constant string chosen from
-- the argument's IR type at record time, getmetatable() as a metatable field
-- load plus the __metatable protection guard, setmetatable() as a metatable
-- field store plus the write barrier, debug.getmetatable() as the raw
-- metatable field load that bypasses __metatable protection (with strings and
-- numbers resolved to a constant at record time), and getfenv(0) as a thread
-- environment reference plus the environment field load. The models below
-- never call any of the five, so a workload that stopped calling them (or a
-- dispatch that silently became a constant) cannot hide behind its own model.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")
local refl = dofile(dir .. "/../../../bench/lib/refl.lua")

-- Models, built from the documented workload descriptions in bench/lib/refl.lua
-- with plain arithmetic only:
--
--   * type: the probe holds a number, a string, a table, a function and a
--     boolean, coded 1..5, so a full cycle of five steps adds 15 and every step
--     adds ((step - 1) % 5) + 1.
--   * getmetatable: every step adds the shared metatable's tag, 7.
--   * setmetatable: each step adds the stored slot value `step` plus the newly
--     attached metatable's tag, 3.
--   * debug.getmetatable: the four-probe cycle adds the protected table's real
--     metatable tag (7), the userdata's metatable tag (11), 2 for the string
--     metatable (it has no tag) and 1 for a number (no metatable), i.e. 21 per
--     full cycle.
--   * getfenv: every step adds the environment field value (5) plus the step
--     counter, so the total is rounds * (n * 5 + n * (n + 1) / 2).
local function type_model(rounds, n)
  local s = 0
  for step = 1, rounds * n do
    s = s + (step - 1) % 5 + 1
  end
  return s
end

local function mt_model(rounds, n)
  return 7 * rounds * n
end

local function setmt_model(rounds, n)
  local steps = rounds * n
  return steps * (steps + 1) / 2 + 3 * steps
end

local function dbgmt_model(rounds, n)
  local steps = rounds * n
  local tail = {7, 11, 2, 1}
  local s = ((steps - steps % 4) / 4) * 21
  for i = 1, steps % 4 do
    s = s + tail[i]
  end
  return s
end

-- The environment field the getfenv driver reads. bench/lib/refl.lua installs
-- it as a global at load time (getfenv(0) returns the globals table), so the
-- model does not depend on the module's own bookkeeping.
local ENV_MARKER = 5

local function getfenv_model(rounds, n)
  return rounds * (n * ENV_MARKER + n * (n + 1) / 2)
end

-- Pinned small values, including the zero-round and zero-element edges.
h.eq(refl.type_sum(0, 10), 0, "type with no rounds is 0")
h.eq(refl.type_sum(10, 0), 0, "type with no elements is 0")
h.eq(refl.type_sum(1, 1), 1, "the number element codes as 1")
h.eq(refl.type_sum(1, 2), 3, "the string element codes as 2")
h.eq(refl.type_sum(1, 3), 6, "the table element codes as 3")
h.eq(refl.type_sum(1, 4), 10, "the function element codes as 4")
h.eq(refl.type_sum(1, 5), 15, "one full cycle of the five kinds is 1+2+3+4+5")
h.eq(refl.type_sum(1, 6), 16, "the sixth element cycles back to the number")
h.eq(refl.type_sum(2, 10), 60, "two cycles of ten elements is 4 * 15")

h.eq(refl.mt_sum(0, 10), 0, "getmetatable with no rounds is 0")
h.eq(refl.mt_sum(10, 0), 0, "getmetatable with no objects is 0")
h.eq(refl.mt_sum(1, 1), 7, "one object adds its metatable's tag")
h.eq(refl.mt_sum(1, 2), 14, "two objects sharing the metatable add two tags")
h.eq(refl.mt_sum(1, 5), 35, "five objects add five tags")
h.eq(refl.mt_sum(3, 4), 84, "three cycles of four objects is 12 * 7")

h.eq(refl.setmt_sum(0, 10), 0, "setmetatable with no rounds is 0")
h.eq(refl.setmt_sum(10, 0), 0, "setmetatable with no objects is 0")
h.eq(refl.setmt_sum(1, 1), 4, "one constructed object adds its slot (1) and the tag (3)")
h.eq(refl.setmt_sum(1, 2), 9, "two objects add 1+2 plus two tags")
h.eq(refl.setmt_sum(1, 10), 85, "ten objects add 55 plus ten tags")
h.eq(refl.setmt_sum(2, 5), 85, "two cycles over five steps is the same total")

h.eq(refl.dbgmt_sum(0, 10), 0, "debug.getmetatable with no rounds is 0")
h.eq(refl.dbgmt_sum(10, 0), 0, "debug.getmetatable with no steps is 0")
h.eq(refl.dbgmt_sum(1, 1), 7, "the protected table adds its real metatable's tag, not the lock")
h.eq(refl.dbgmt_sum(1, 2), 18, "the userdata adds 7 + its metatable's tag (11)")
h.eq(refl.dbgmt_sum(1, 3), 20, "the string adds 2 for the tag-less string metatable")
h.eq(refl.dbgmt_sum(1, 4), 21, "the number adds 1 for having no metatable")
h.eq(refl.dbgmt_sum(1, 8), 42, "two cycles over the four probes add 42")
h.eq(refl.dbgmt_sum(2, 6), 63, "three cycles is the same total regardless of grouping")

h.eq(refl.getfenv_sum(0, 10), 0, "getfenv with no rounds is 0")
h.eq(refl.getfenv_sum(10, 0), 0, "getfenv with no steps is 0")
h.eq(refl.getfenv_sum(1, 1), 6, "one step adds the environment field (5) plus the counter (1)")
h.eq(refl.getfenv_sum(1, 2), 13, "two steps add 2 * 5 plus 1 + 2")
h.eq(refl.getfenv_sum(1, 10), 105, "ten steps add 10 * 5 plus 55")
h.eq(refl.getfenv_sum(3, 4), 90, "three cycles of four steps is 3 * (20 + 10)")

-- The driver reads a field of the thread environment, so the field must really
-- be installed in it (and be the value the model assumes).
h.ok(getfenv(0) == getfenv(1),
  "getfenv(0) is the environment of the calling function at top level")
h.eq(getfenv(0).refl_env_marker, ENV_MARKER,
  "the getfenv probe installed its field in the thread environment")
h.eq(refl.env_marker, ENV_MARKER, "the driver exposes the installed marker value")

-- Cross-check whole grids against the models rather than another copy of the
-- workload loop.
local type_bad, mt_bad, setmt_bad, dbgmt_bad, getfenv_bad = 0, 0, 0, 0, 0
for rounds = 0, 3 do
  for n = 0, 40 do
    if refl.type_sum(rounds, n) ~= type_model(rounds, n) then
      type_bad = type_bad + 1
    end
    if refl.mt_sum(rounds, n) ~= mt_model(rounds, n) then
      mt_bad = mt_bad + 1
    end
    if refl.setmt_sum(rounds, n) ~= setmt_model(rounds, n) then
      setmt_bad = setmt_bad + 1
    end
    if refl.dbgmt_sum(rounds, n) ~= dbgmt_model(rounds, n) then
      dbgmt_bad = dbgmt_bad + 1
    end
    if refl.getfenv_sum(rounds, n) ~= getfenv_model(rounds, n) then
      getfenv_bad = getfenv_bad + 1
    end
  end
end
h.eq(type_bad, 0, "type matches its model on a 0..3 x 0..40 grid")
h.eq(mt_bad, 0, "getmetatable matches its model on a 0..3 x 0..40 grid")
h.eq(setmt_bad, 0, "setmetatable matches its model on a 0..3 x 0..40 grid")
h.eq(dbgmt_bad, 0, "debug.getmetatable matches its model on a 0..3 x 0..40 grid")
h.eq(getfenv_bad, 0, "getfenv matches its model on a 0..3 x 0..40 grid")

-- The semantic contract the four lowerings depend on. type() must report the
-- kind the trace folds to, getmetatable() must return the attached table and
-- honour __metatable, setmetatable() must attach a metatable (returning its
-- argument) and refuse a protected or non-table one, and debug.getmetatable()
-- must bypass __metatable and still report metatables for tables and userdata.
h.eq(type(0), "number", "type of an integer is number")
h.eq(type(0.5), "number", "type of a float is number")
h.eq(type("s"), "string", "type of a string is string")
h.eq(type({}), "table", "type of a table is table")
h.eq(type(print), "function", "type of a function is function")
h.eq(type(true), "boolean", "type of a boolean is boolean")
h.eq(type(nil), "nil", "type of nil is nil")
h.eq(type(coroutine.create(function() end)), "thread", "type of a coroutine is thread")
h.eq(type(io.stdout), "userdata", "type of a file handle is userdata")
local ffi = require("ffi")
h.eq(type(ffi.new("int")), "cdata", "type of a cdata value is cdata")

local mt = {tag = 7}
local obj = setmetatable({}, mt)
h.ok(getmetatable(obj) == mt, "getmetatable returns the attached metatable")
h.eq(getmetatable({}), nil, "a plain table has no metatable")
h.eq(getmetatable(1), nil, "a number has no metatable by default")
h.eq(type(getmetatable("")), "table", "strings have a shared metatable")

local lock = {}
local prot = setmetatable({}, {__metatable = lock})
h.ok(getmetatable(prot) == lock, "getmetatable respects __metatable protection")
h.ok(not pcall(setmetatable, prot, {}), "setmetatable refuses a protected metatable")

-- debug.getmetatable() is the deliberate protection bypass, and it also covers
-- the value kinds the recorder resolves to a constant.
local prot_mt = {__metatable = lock}
local prot2 = setmetatable({}, prot_mt)
h.ok(getmetatable(prot2) == lock, "getmetatable still returns the lock string")
h.ok(debug.getmetatable(prot2) == prot_mt, "debug.getmetatable bypasses __metatable")
h.eq(debug.getmetatable(1), nil, "debug.getmetatable of a number is nil")
h.ok(debug.getmetatable("") == getmetatable(""),
  "debug.getmetatable of a string is the shared string metatable")
local proxy = newproxy(true)
h.ok(debug.getmetatable(proxy) == getmetatable(proxy),
  "debug.getmetatable of a userdata returns its metatable")
h.ok(debug.getmetatable(proxy) ~= nil, "the newproxy userdata really has a metatable")

local t = {}
h.ok(setmetatable(t, mt) == t, "setmetatable returns its first argument")
h.ok(getmetatable(t) == mt, "the metatable is attached")
h.ok(setmetatable(t, nil) == t, "setmetatable with nil returns the table")
h.eq(getmetatable(t), nil, "setmetatable(t, nil) removes the metatable")
h.ok(not pcall(setmetatable, 1, {}), "setmetatable rejects a non-table target")
h.ok(not pcall(setmetatable, {}, 1), "setmetatable rejects a non-table metatable")
local indexed = setmetatable({}, {__index = function() return 42 end})
h.eq(indexed.missing, 42, "an attached metatable still drives __index dispatch")

-- JIT/interpreter parity at sizes large enough to be fully traced.
h.eq(h.jit_consistent(refl.type_sum, "type_sum", 4, 1000),
  type_model(4, 1000), "type_sum 4 x 1000: JIT result matches the interpreter")
h.eq(h.jit_consistent(refl.mt_sum, "mt_sum", 4, 1000),
  mt_model(4, 1000), "mt_sum 4 x 1000: JIT result matches the interpreter")
h.eq(h.jit_consistent(refl.setmt_sum, "setmt_sum", 4, 1000),
  setmt_model(4, 1000), "setmt_sum 4 x 1000: JIT result matches the interpreter")
h.eq(h.jit_consistent(refl.dbgmt_sum, "dbgmt_sum", 4, 1000),
  dbgmt_model(4, 1000), "dbgmt_sum 4 x 1000: JIT result matches the interpreter")
h.eq(h.jit_consistent(refl.getfenv_sum, "getfenv_sum", 4, 1000),
  getfenv_model(4, 1000), "getfenv_sum 4 x 1000: JIT result matches the interpreter")

-- All five loops must actually be compiled; otherwise the parity checks above
-- only exercised the interpreter.
h.assert_traced(function() return refl.type_sum(4, 1000) end, "type_sum")
h.assert_traced(function() return refl.mt_sum(4, 1000) end, "mt_sum")
h.assert_traced(function() return refl.setmt_sum(4, 1000) end, "setmt_sum")
h.assert_traced(function() return refl.dbgmt_sum(4, 1000) end, "dbgmt_sum")
h.assert_traced(function() return refl.getfenv_sum(4, 1000) end, "getfenv_sum")

-- Dispatch assertions: the checksums alone cannot prove type()/getmetatable()/
-- setmetatable() are still called (a dispatch table indexed by a constant, a
-- literal 7 and a literal 3 would reproduce every value above). Wrapping the
-- three globals must keep the results and must observe one call per step; a
-- setmetatable() that stopped attaching the metatable would make the following
-- getmetatable() fail outright, which the "still run" assertion catches.
local type_calls, get_calls, set_calls = 0, 0, 0
local real_type, real_get, real_set = type, getmetatable, setmetatable
type = function(v) type_calls = type_calls + 1; return real_type(v) end
getmetatable = function(v) get_calls = get_calls + 1; return real_get(v) end
setmetatable = function(t, m) set_calls = set_calls + 1; return real_set(t, m) end

local ok1, tv = pcall(function() return refl.type_sum(2, 5) end)
h.ok(ok1, "type_sum still runs with a wrapped type")
h.eq(tv, 30, "type of 2 x 5 with a wrapped type is 30")
h.eq(type_calls, 10, "type_sum calls type once per loop step")

local ok2, mv = pcall(function() return refl.mt_sum(1, 8) end)
h.ok(ok2, "mt_sum still runs with a wrapped getmetatable")
h.eq(mv, 56, "getmetatable of one cycle over eight objects is 56")
h.eq(get_calls, 8, "mt_sum calls getmetatable once per loop step")
h.eq(set_calls, 2, "mt_sum's builder attaches the shared metatable to both objects")

get_calls, set_calls = 0, 0
local ok3, sv = pcall(function() return refl.setmt_sum(1, 4) end)
h.ok(ok3, "setmt_sum still runs with a wrapped setmetatable")
h.eq(sv, 22, "setmetatable of four objects is 22")
h.eq(set_calls, 4, "setmt_sum calls setmetatable once per loop step")
h.eq(get_calls, 4, "setmt_sum reads the attached metatable back once per loop step")

type, getmetatable, setmetatable = real_type, real_get, real_set

-- debug.getmetatable is looked up as a field of the debug table, so it gets its
-- own wrapper. One call per step plus the same total catches a workload that
-- inlined the tag arithmetic (the checksum alone cannot tell).
local dbg_calls = 0
local real_dbg = debug.getmetatable
debug.getmetatable = function(v) dbg_calls = dbg_calls + 1; return real_dbg(v) end
local ok4, dv = pcall(function() return refl.dbgmt_sum(3, 4) end)
debug.getmetatable = real_dbg
h.ok(ok4, "dbgmt_sum still runs with a wrapped debug.getmetatable")
h.eq(dv, 63, "three cycles of four probes with a wrapped debug.getmetatable is 63")
h.eq(dbg_calls, 12, "dbgmt_sum calls debug.getmetatable once per loop step")

-- The originals are back in place.
h.eq(refl.type_sum(2, 5), 30, "type is unchanged after the wrappers are removed")
h.eq(refl.mt_sum(1, 8), 56, "getmetatable is unchanged after the wrappers are removed")
h.eq(refl.setmt_sum(1, 4), 22, "setmetatable is unchanged after the wrappers are removed")
h.eq(refl.dbgmt_sum(1, 4), 21, "debug.getmetatable is unchanged after its wrapper is removed")

-- getfenv is a global as well, and its checksum is not self-evident either:
-- reading the same field straight from the globals table reproduces every
-- value above. Wrapping it must keep the results and observe one call per loop
-- step, always with the thread argument 0 (getfenv(1)/getfenv(f) are NYI in the
-- recorder, so the workload must not use them).
local gf_calls, gf_badarg = 0, 0
local real_getfenv = getfenv
getfenv = function(lvl)
  gf_calls = gf_calls + 1
  if lvl ~= 0 then gf_badarg = gf_badarg + 1 end
  return real_getfenv(lvl)
end
local ok5, gv = pcall(function() return refl.getfenv_sum(2, 5) end)
getfenv = real_getfenv
h.ok(ok5, "getfenv_sum still runs with a wrapped getfenv")
h.eq(gv, getfenv_model(2, 5), "getfenv of 2 x 5 with a wrapped getfenv keeps the total")
h.eq(gf_calls, 10, "getfenv_sum calls getfenv once per loop step")
h.eq(gf_badarg, 0, "getfenv_sum always asks for the thread environment (getfenv(0))")

-- The driver must read the environment field instead of a baked constant
-- (the checksum alone cannot tell getfenv(0).x from a plain global read).
local thread_env = getfenv(0)
local saved_marker = thread_env.refl_env_marker
thread_env.refl_env_marker = 9
local muted = refl.getfenv_sum(1, 4)
thread_env.refl_env_marker = saved_marker
h.eq(muted, 4 * 9 + 10, "changing the environment field changes the getfenv total")
h.eq(refl.getfenv_sum(1, 4), getfenv_model(1, 4),
  "restoring the environment field restores the getfenv total")

h.done()
