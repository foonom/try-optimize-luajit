-- Base-library type/metatable reflection workloads shared by bench/refl.lua
-- and test/regression/tests/test_refl.lua.
--
-- src/lj_ffrecord.c records the five base-library fast functions timed here:
--
--   * recff_type replaces type(v) with a constant string chosen from the
--     argument's IR type at record time, so a traced type() dispatch keeps one
--     guard per value kind and the call itself disappears (the trace shows a
--     HREFK for the "number"/"string"/"table"/"function"/"boolean" key, plus
--     the `fun EQ type` identity guard, and never a CALL),
--   * recff_getmetatable lowers getmetatable(v) to the object's metatable
--     field load (FLOAD ... tab.meta) plus the __metatable protection guard,
--   * recff_setmetatable lowers setmetatable(t, mt) to a metatable field store
--     (FREF/FSTORE ... tab.meta) plus the write barrier, so a class-style
--     constructor is compiled rather than stub-called,
--   * recff_debug_getmetatable lowers debug.getmetatable(v) to the raw
--     metatable field load (tab.meta for tables, udata.meta for userdata) and
--     deliberately *bypasses* __metatable protection. Unlike getmetatable it
--     has no metamethod lookup, and for every other value kind (string,
--     number, ...) the metatable is a GC constant resolved at record time, so
--     the call disappears from the trace entirely,
--   * recff_getfenv lowers the one argument form it supports, getfenv(0), to a
--     thread-environment reference plus the environment field load
--     (LREF -> FLOAD thread.env), so reading a field through getfenv(0) is
--     compiled like a global read. Every other argument (getfenv(1),
--     getfenv(f), a non-constant argument) is NYI in the recorder
--     (`recff_nyiu`), so only the thread form can be benchmarked.
--
-- No other family timed any of them. `oop` exercises metamethod dispatch
-- (method calls, prototype reads, __add) and `raw` the metamethod *bypass*, but
-- nothing called type()/getmetatable()/setmetatable()/debug.getmetatable()
-- inside a traced loop, so a regression that turned one of them into an
-- untraced C call -- or that broke the constant fold -- would have been
-- invisible.
--
-- All five drivers are single flat loops and return exact integers below 2^53.
-- getmetatable() is timed over objects that share one metatable on purpose: the
-- lowering guards the metatable identity, not the object identity, so one root
-- trace covers both objects.

local M = {}

-- 1. type() over a five-kind probe array. The codes are the dispatch result a
-- typical type-dispatch loop would compute; one full cycle of five steps sums
-- 1+2+3+4+5 = 15, so the total is 3 * rounds * n.
local TYPE_CODE = {number = 1, string = 2, table = 3, ["function"] = 4, boolean = 5}

function M.type_sum(rounds, n)
  local probe = {0, "s", {}, print, true}
  local s = 0
  for step = 1, rounds * n do
    local v = probe[(step - 1) % 5 + 1]
    s = s + TYPE_CODE[type(v)]
  end
  return s
end

-- 2. getmetatable() over two objects that share one metatable. The per-step
-- read of the metatable's tag makes the result depend on the metatable being
-- fetched, not just on the object; every step adds 7.
function M.mt_sum(rounds, n)
  local mt = {tag = 7}
  local objs = {setmetatable({}, mt), setmetatable({}, mt)}
  local s = 0
  for step = 1, rounds * n do
    local v = objs[(step - 1) % 2 + 1]
    s = s + getmetatable(v).tag
  end
  return s
end

-- 3. setmetatable() on a freshly allocated table per step, the shape of a
-- class constructor. Each step stores `step` in the table and adds it plus the
-- newly attached metatable's tag (3), so the total is
-- rounds*n*(rounds*n + 1)/2 + 3*rounds*n.
function M.setmt_sum(rounds, n)
  local mt = {tag = 3}
  local s = 0
  for step = 1, rounds * n do
    local t = {step}
    setmetatable(t, mt)
    s = s + t[1] + getmetatable(t).tag
  end
  return s
end

-- 4. debug.getmetatable() over a four-kind probe, covering all three recorder
-- branches:
--
--   * a table whose metatable carries __metatable protection. debug.getmetatable
--     returns the real metatable (tag 7) where getmetatable would return the
--     lock string, so a lowering that respected the protection would add 2.
--   * a userdata (newproxy(true)) with a tagged metatable (udata.meta, tag 11),
--   * a string and a number: the recorder resolves their metatables at record
--     time, so a step adds 2 (the string metatable has no tag) and 1 (a number
--     has no metatable) respectively.
--
-- One full cycle of four steps adds 7+11+2+1 = 21, so the total is
-- 21 * rounds * n / 4 for multiples of four.
function M.dbgmt_sum(rounds, n)
  local mt = {tag = 7, __metatable = "locked"}
  local t = setmetatable({}, mt)
  local u = newproxy(true)
  getmetatable(u).tag = 11
  local probe = {t, u, "s", 42}
  local s = 0
  for step = 1, rounds * n do
    local mtv = debug.getmetatable(probe[(step - 1) % 4 + 1])
    if mtv == nil then
      s = s + 1                 -- number: no metatable
    elseif mtv.tag == nil then
      s = s + 2                 -- string metatable: no tag
    else
      s = s + mtv.tag           -- table (7) or userdata (11)
    end
  end
  return s
end

-- 5. getfenv(0) over the thread environment. getfenv(0) returns the
-- environment table of the running thread -- the globals table -- and the
-- recorder lowers it to a thread reference plus FLOAD thread.env, so a field
-- read through it compiles to the same guarded HREFK/HLOAD as a global read.
-- The probe installs one numeric field in that table (exposed as M.env_marker
-- so the test can change it) and adds it plus the step counter, so the total is
-- rounds * (n * env_marker + n * (n + 1) / 2).
M.env_marker = 5
getfenv(0)["refl_env_marker"] = M.env_marker

function M.getfenv_sum(rounds, n)
  local s = 0
  for r = 1, rounds do
    for i = 1, n do
      local G = getfenv(0)
      s = s + G.refl_env_marker + i
    end
  end
  return s
end

return M
