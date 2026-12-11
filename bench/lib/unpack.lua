-- unpack() workloads shared by bench/unpack.lua and
-- test/regression/tests/test_unpack.lua.
--
-- `unpack` is the recorder's multi-result fast function (`recff_unpack` in
-- src/lj_ffrecord.c). Two of its bounds paths are exercised here:
--
--   * spread  calls `unpack(t)` with the default start and end. The recorder
--             therefore computes the end from `#t`, emits `IR_ALEN` plus a
--             length guard, and spreads the four results into a four-argument
--             call. This is the argument-spreading shape ordinary code uses
--             to forward a table to a fixed-arity function.
--   * window  calls `unpack(t, 6, 8)` with constant bounds, so the recorder
--             narrows both arguments instead of reading the length and
--             records a three-result window in the middle of a larger array.
--
-- Both drivers are flat loops, so each records a single root loop trace and
-- nothing else. Keeping the exact loops here means the regression test runs
-- the same code that bench/unpack.lua times (the pattern used by every other
-- family since Phase 2).
--
-- Each driver mutates one element before unpacking it, so the loads cannot be
-- folded to constants and the result depends on every loop iteration.

local M = {}

-- Spread helper: four arguments, so `f(unpack(t))` really passes four
-- results. It is exported so the regression test can swap it for a vararg
-- function that reports `select('#', ...)`: that proves the workload spreads
-- four values into the call instead of computing the result itself.
local function add4(a, b, c, d) return a + b + c + d end
M.add4 = add4

-- Each step adds i + 2 + 3 + 4 = i + 9, so one round is
-- n(n + 1)/2 + 9n = n(n + 19)/2.
function M.spread(rounds, n)
  local f = M.add4
  local t = {1, 2, 3, 4}
  local s = 0
  for _ = 1, rounds do
    for i = 1, n do
      t[1] = i
      s = s + f(unpack(t))
    end
  end
  return s
end

-- Each step adds 60 + 70 + i = i + 130, so one round is
-- n(n + 1)/2 + 130n = n(n + 261)/2.
function M.window(rounds, n)
  local t = {10, 20, 30, 40, 50, 60, 70, 80}
  local s = 0
  for _ = 1, rounds do
    for i = 1, n do
      t[8] = i
      local a, b, c = unpack(t, 6, 8)
      s = s + a + b + c
    end
  end
  return s
end

return M
