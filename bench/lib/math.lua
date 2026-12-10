-- Math library fast-function workloads shared by bench/math.lua and
-- test/regression/tests/test_math.lua.
--
-- The numeric family only does plain arithmetic and every other family either
-- calls C library code generically or walks VM paths (iteration, calls,
-- closures). The recorder's math fast functions were never timed: they are the
-- part of src/lj_ffrecord.c ("Math library fast functions") that turns a
-- library call into a single IR operation instead of a call:
--
--   * math.floor / math.ceil -> IR_FPMATH floor/ceil, plus a guarded int
--     narrowing when the result fits an int32,
--   * math.min / math.max    -> IR_MIN / IR_MAX, folded over every argument,
--   * math.abs / math.sqrt   -> IR_ABS / IR_FPMATH sqrt.
--
-- Each driver is one flat loop (n * rounds iterations) so it records a single
-- root loop trace with no nested-loop side traces, the same shape the numeric
-- and closure families use. All results are exact integers well below 2^53, so
-- the checksums are comparable across runs and builds.

local M = {}

-- 1. Rounding: one step accumulates floor(i / 2) + ceil(i / 4). floor and ceil
-- on a non-integer both become one IR_FPMATH, and the guarded conversion back
-- to int is the second half of recff_math_round.
--
-- floor(i / 2) = (i - i % 2) / 2 and ceil(i / 4) = (i + 3 - (i + 3) % 4) / 4,
-- so the regression test can model the result with integer arithmetic only.
function M.round_sum(rounds, n)
  local s = 0
  for i = 1, n * rounds do
    s = s + math.floor(i * 0.5) + math.ceil(i * 0.25)
  end
  return s
end

-- 2. Clamping: a sawtooth pair a = i % 100 + 1 and b = 101 - a (so a + b is
-- always 101 and one of them is <= 50), clamped with three-argument min/max.
-- The third argument is not decorative: min(a, b, 40) really clamps (min(a, b)
-- reaches 50) and max(a, b, 60) really clamps (max(a, b) drops to 51), so both
-- recff_math_minmax argument loops are exercised. The regression test models
-- this with plain comparisons, so a min/max swap or a dropped clamp changes
-- the result.
function M.clamp_sum(rounds, n)
  local s = 0
  for i = 1, n * rounds do
    local a = i % 100 + 1
    local b = 101 - a
    s = s + math.min(a, b, 40) + math.max(a, b, 60)
  end
  return s
end

-- 3. Absolute value plus square root: the value is mirrored around `last` so
-- math.abs cannot be folded away, then math.sqrt feeds math.floor. For
-- span = m * m the mirrored sequence covers d = 0 .. span - 1 exactly once per
-- round, and floor(sqrt(d)) = k for the 2k + 1 values d in [k^2, (k+1)^2 - 1].
-- One round is therefore sum(k * (2k + 1)) for k = 1 .. m - 1, which the
-- regression test computes without calling sqrt at all.
function M.sqrt_sum(rounds, m)
  local span = m * m
  local last = span - 1
  local s = 0
  for i = 1, rounds * span do
    s = s + math.floor(math.sqrt(math.abs(i % span - last)))
  end
  return s
end

return M
