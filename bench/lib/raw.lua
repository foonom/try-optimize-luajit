-- Raw table-access fast-function workloads shared by bench/raw.lua and
-- test/regression/tests/test_raw.lua.
--
-- src/lj_ffrecord.c records rawget/rawset through lj_record_idx (IR_ALOAD /
-- IR_ASTORE, or IR_HLOAD / IR_HSTORE on the hash part) and rawequal through
-- lj_record_objcmp (a raw identity/value comparison), i.e. the same IR that
-- plain indexing and comparison emit but with the metamethod lookup and the
-- __eq dispatch removed. Nothing in the suite used any of the three, so a
-- regression that quietly routed them through the metamethod path (or turned
-- them into an untraced C call) would have been invisible.
--
-- Both drivers are one flat loop, the shape the numeric/math/conv families use,
-- and both return exact integers well below 2^53.
--
-- rawlen() is not part of this family: the default (Lua 5.1) build registers it
-- only under LJ_52, so `rawlen == nil` here. It stays uncovered rather than
-- making the benchmark build-dependent.

local M = {}

-- 1. rawget/rawset round trip over an array part. Every full cycle of n steps
-- increments each slot once, so one step adds the value the slot held before
-- the store: cycle c adds c per slot, i.e. n * rounds(rounds - 1)/2 in total.
-- The table is built inside the call so repeated calls always start from zero
-- and the warm-up and timed call agree.
function M.access(rounds, n)
  local s = 0
  local t = {}
  for i = 1, n do t[i] = 0 end
  for step = 1, rounds * n do
    local i = (step - 1) % n + 1
    local v = rawget(t, i)
    rawset(t, i, v + 1)
    s = s + v
  end
  return s
end

-- 2. rawequal over two arrays that hold the same kinds of values at the same
-- index: a shared table, an interned string, a plain number and two distinct
-- objects whose metatable has an __eq that returns true. rawequal() is true for
-- the first three kinds and false for the (o1, o2) pair, while `==` would be
-- true for all four -- that difference is what lets the checksum distinguish a
-- raw comparison from a metamethod dispatch.
function M.equal(rounds, n)
  local s = 0
  local eqmt = {__eq = function() return true end}
  local o1, o2, shared = setmetatable({}, eqmt), setmetatable({}, eqmt), {}
  local a, b = {}, {}
  for i = 1, n do
    local m = i % 4
    if m == 0 then
      a[i], b[i] = shared, shared
    elseif m == 1 then
      a[i], b[i] = "abc", "abc"
    elseif m == 2 then
      a[i], b[i] = o1, o2
    else
      a[i], b[i] = i, i
    end
  end
  for step = 1, rounds * n do
    local i = (step - 1) % n + 1
    if rawequal(a[i], b[i]) then s = s + 1 end
  end
  return s
end

return M
