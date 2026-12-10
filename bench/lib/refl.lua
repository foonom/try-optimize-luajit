-- Base-library type/metatable reflection workloads shared by bench/refl.lua
-- and test/regression/tests/test_refl.lua.
--
-- src/lj_ffrecord.c records the three base-library fast functions timed here:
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
--     constructor is compiled rather than stub-called.
--
-- No other family timed any of the three. `oop` exercises metamethod dispatch
-- (method calls, prototype reads, __add) and `raw` the metamethod *bypass*, but
-- nothing called type()/getmetatable()/setmetatable() inside a traced loop, so
-- a regression that turned one of them into an untraced C call -- or that broke
-- the constant fold -- would have been invisible.
--
-- All three drivers are single flat loops and return exact integers below 2^53.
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

return M
