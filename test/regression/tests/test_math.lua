-- Regression: the math fast-function workloads used by bench/math.lua must
-- keep their results against independent models (integer arithmetic, plain
-- comparisons and repeated doubling, never math.floor/math.ceil/math.min/
-- math.max/math.sqrt/math.pow/math.ldexp), must produce identical results when
-- JIT compiled and when interpreted, and must actually be compiled.
--
-- The seeded-PRNG driver cannot have an independent model (reimplementing the
-- Tausworthe generator would only duplicate src/lib_math.c), so it is pinned by
-- value, checked for range/seed sensitivity, and compared against a reference
-- loop that calls the library directly.
--
-- The loops live in bench/lib/math.lua so this test exercises the benchmark's
-- exact code. Small sizes are used here; the benchmark checksums themselves are
-- pinned by test/bench_suite.lua.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")
local m = dofile(dir .. "/../../../bench/lib/math.lua")

-- Independent model of round_sum: floor(i / 2) and ceil(i / 4) computed with
-- integer arithmetic ((i - i % 2) / 2 and (i + 3 - (i + 3) % 4) / 4), so it
-- does not go through the math library at all.
local function round_model(rounds, n)
  local s = 0
  for i = 1, n * rounds do
    s = s + (i - i % 2) / 2 + (i + 3 - (i + 3) % 4) / 4
  end
  return s
end

-- Independent model of clamp_sum: the same sawtooth pair, clamped with plain
-- conditionals instead of math.min/math.max.
local function clamp_model(rounds, n)
  local s = 0
  for i = 1, n * rounds do
    local a = i % 100 + 1
    local b = 101 - a
    local lo, hi = a, b
    if hi < lo then lo, hi = hi, lo end
    if lo > 40 then lo = 40 end
    if hi < 60 then hi = 60 end
    s = s + lo + hi
  end
  return s
end

-- Independent model of sqrt_sum: floor(sqrt(d)) equals k for the 2k + 1 values
-- of d in [k^2, (k+1)^2 - 1], and one round visits d = 0 .. m*m - 1, so a round
-- sums k * (2k + 1) for k = 1 .. m - 1. No sqrt call is involved.
local function sqrt_model(rounds, mm)
  local per_round = 0
  for k = 1, mm - 1 do per_round = per_round + k * (2 * k + 1) end
  return rounds * per_round
end

-- Independent models of pow_sum and ldexp_sum: the two per-step values are
-- built by repeated doubling, so neither model calls math.pow or math.ldexp.
-- The pow exponent cycles 0 .. 19 and the ldexp exponent 0 .. 9, matching the
-- `i % 20` / `i % 10` in bench/lib/math.lua.
local pow2 = {}
do
  local v = 1
  for e = 0, 19 do
    pow2[e] = v
    v = v * 2
  end
end

local function pow_model(rounds, n)
  local s = 0
  for i = 1, n * rounds do
    s = s + pow2[i % 20]
  end
  return s
end

local scale = {}
do
  local v = 1.5
  for e = 0, 9 do
    scale[e] = v
    v = v * 2
  end
end

local function ldexp_model(rounds, n)
  local s = 0
  for i = 1, n * rounds do
    s = s + scale[i % 10]
  end
  return s
end

-- Shape reference for random_sum: the same count of math.random(1, 1000)
-- calls after the same reseed. It deliberately uses the library PRNG, because
-- the stream itself is what the benchmark checksum pins.
local function random_ref(rounds, n, seed)
  math.randomseed(seed or 42)
  local s = 0
  for i = 1, n * rounds do
    s = s + math.random(1, 1000)
  end
  return s
end

-- Pinned small values, including the zero-round and no-iteration edges.
h.eq(m.round_sum(0, 5), 0, "round_sum with no rounds is 0")
h.eq(m.round_sum(1, 0), 0, "round_sum with no iterations is 0")
h.eq(m.round_sum(1, 1), 1, "round_sum of one step is floor(0.5) + ceil(0.25)")
h.eq(m.round_sum(1, 2), 3, "round_sum of two steps is 3")
h.eq(m.round_sum(1, 4), 8, "round_sum of four steps is 8")
h.eq(m.round_sum(2, 2), 8, "round_sum of two rounds of two steps is 8")

h.eq(m.clamp_sum(0, 5), 0, "clamp_sum with no rounds is 0")
h.eq(m.clamp_sum(1, 0), 0, "clamp_sum with no iterations is 0")
h.eq(m.clamp_sum(1, 1), 101, "clamp_sum of one unclamped step is a + b")
h.eq(m.clamp_sum(1, 2), 202, "clamp_sum of two unclamped steps is 2 * 101")
-- k = 40 .. 59 is where the clamps bite (min(a, b) > 40 and max(a, b) < 60),
-- so the first 50 steps (k = 1 .. 50) contribute 5050 - 11 instead of 5050.
h.eq(m.clamp_sum(1, 50), 5039, "clamp_sum clamps eleven of the first fifty steps")
h.eq(m.clamp_sum(1, 100), 10080, "clamp_sum of a full period is 10080")

h.eq(m.sqrt_sum(0, 3), 0, "sqrt_sum with no rounds is 0")
h.eq(m.sqrt_sum(1, 0), 0, "sqrt_sum with no elements is 0")
h.eq(m.sqrt_sum(1, 1), 0, "sqrt_sum of one element is floor(sqrt(0))")
h.eq(m.sqrt_sum(1, 2), 3, "sqrt_sum of a 2x2 mirror is 1 + 1 + 0 + 1")
h.eq(m.sqrt_sum(1, 3), 13, "sqrt_sum of a 3x3 mirror is 13")
h.eq(m.sqrt_sum(2, 3), 26, "sqrt_sum of two rounds doubles")

h.eq(m.pow_sum(0, 5), 0, "pow_sum with no rounds is 0")
h.eq(m.pow_sum(1, 0), 0, "pow_sum with no iterations is 0")
h.eq(m.pow_sum(1, 1), 2, "pow_sum of one step is 2^1")
h.eq(m.pow_sum(1, 2), 6, "pow_sum of two steps is 2^1 + 2^2")
-- i % 20 visits exponents 1 .. 19 over the first 19 steps and wraps to 0 on
-- step 20, so a full period is 2^20 - 1 and step 21 adds 2^1 again.
h.eq(m.pow_sum(1, 19), 1048574, "pow_sum of 19 steps is 2^20 - 2")
h.eq(m.pow_sum(1, 20), 1048575, "pow_sum of a full exponent period is 2^20 - 1")
h.eq(m.pow_sum(1, 21), 1048577, "pow_sum wraps the exponent back to zero")
h.eq(m.pow_sum(2, 20), 2097150, "pow_sum of two periods doubles")

h.eq(m.ldexp_sum(0, 5), 0, "ldexp_sum with no rounds is 0")
h.eq(m.ldexp_sum(1, 0), 0, "ldexp_sum with no iterations is 0")
h.eq(m.ldexp_sum(1, 1), 3, "ldexp_sum of one step is 1.5 * 2^1")
h.eq(m.ldexp_sum(1, 2), 9, "ldexp_sum of two steps is 1.5 * (2^1 + 2^2)")
-- 1.5 * (2^0 + ... + 2^9) = 1.5 * 1023.
h.eq(m.ldexp_sum(1, 10), 1534.5, "ldexp_sum of a full exponent period is 1534.5")
h.eq(m.ldexp_sum(1, 19), 3067.5, "ldexp_sum of 19 steps is two periods minus 1.5 * 2^0")
h.eq(m.ldexp_sum(1, 29), 4602, "ldexp_sum of 29 steps is three periods minus 1.5")

h.eq(m.random_sum(0, 5, 42), 0, "random_sum with no rounds is 0")
h.eq(m.random_sum(1, 0, 42), 0, "random_sum with no iterations is 0")
-- Pinned prefix of the seed-42 stream; these catch a changed range, a changed
-- seed or an extra PRNG draw per step.
h.eq(m.random_sum(1, 1, 42), 957, "random_sum of the first seed-42 draw is 957")
h.eq(m.random_sum(1, 2, 42), 966, "random_sum of the first two seed-42 draws is 966")
h.eq(m.random_sum(1, 10, 42), 5403, "random_sum of the first ten seed-42 draws is 5403")
h.eq(m.random_sum(1, 10, 7), 6154, "random_sum of the first ten seed-7 draws is 6154")
h.eq(m.random_sum(2, 5, 42), m.random_sum(2, 5, 42),
  "random_sum reseeds its own driver, so repeated calls agree")
h.ok(m.random_sum(1, 50, 42) ~= m.random_sum(1, 50, 7),
  "random_sum follows the requested seed")

-- Model grids. The src walks up to a full period of the clamp sawtooth.
local round_bad, clamp_bad, sqrt_bad = 0, 0, 0
local pow_bad, ldexp_bad, random_bad, random_range_bad = 0, 0, 0, 0
for rounds = 0, 5 do
  for n = 0, 40 do
    if m.round_sum(rounds, n) ~= round_model(rounds, n) then
      round_bad = round_bad + 1
    end
    if m.clamp_sum(rounds, n) ~= clamp_model(rounds, n) then
      clamp_bad = clamp_bad + 1
    end
    if m.pow_sum(rounds, n) ~= pow_model(rounds, n) then
      pow_bad = pow_bad + 1
    end
    if m.ldexp_sum(rounds, n) ~= ldexp_model(rounds, n) then
      ldexp_bad = ldexp_bad + 1
    end
    local r = m.random_sum(rounds, n, 42)
    if r ~= random_ref(rounds, n, 42) then
      random_bad = random_bad + 1
    end
    -- Every draw is in 1 .. 1000, so the sum of steps draws is in
    -- [steps, 1000 * steps]; a driver that consumed the wrong count or
    -- bypassed the range check would leave this band.
    local steps = rounds * n
    if r < steps or r > 1000 * steps then
      random_range_bad = random_range_bad + 1
    end
  end
  for mm = 0, 12 do
    if m.sqrt_sum(rounds, mm) ~= sqrt_model(rounds, mm) then
      sqrt_bad = sqrt_bad + 1
    end
  end
end
h.eq(round_bad, 0, "round_sum matches the integer model on a 0..5 x 0..40 grid")
h.eq(clamp_bad, 0, "clamp_sum matches the conditional model on a 0..5 x 0..40 grid")
h.eq(sqrt_bad, 0, "sqrt_sum matches the mirror model on a 0..5 x 0..12 grid")
h.eq(pow_bad, 0, "pow_sum matches the repeated-doubling model on a 0..5 x 0..40 grid")
h.eq(ldexp_bad, 0, "ldexp_sum matches the repeated-doubling model on a 0..5 x 0..40 grid")
h.eq(random_bad, 0, "random_sum matches the reference loop on a 0..5 x 0..40 grid")
h.eq(random_range_bad, 0, "random_sum stays inside the 1..1000 draw range")

-- The workloads must stay sensitive to the operations they exist to cover:
--   * round_sum must not become plain arithmetic: floor and ceil differ, so
--     the sum is not simply the sum of i (which would be 15 for 1..5),
--   * clamp_sum must really clamp, not just add a + b,
--   * sqrt_sum must floor, and the mirror must really take the absolute value
--     (every value fed to sqrt is negative before math.abs).
h.eq(m.round_sum(1, 5), 12, "round_sum is not the plain sum of i (15)")
h.eq(m.clamp_sum(1, 50), 5039, "clamp_sum is not the unclamped 50 * 101")
h.eq(m.sqrt_sum(1, 4), 34, "sqrt_sum floors the square root")
h.eq(m.pow_sum(1, 20), 1048575, "pow_sum is not plain scaling (2 * sum(1..20) = 420)")
h.eq(m.ldexp_sum(1, 10), 1534.5, "ldexp_sum is not plain scaling (1.5 * 10 = 15)")

-- JIT/interpreter parity at sizes large enough to be fully traced.
h.eq(h.jit_consistent(m.round_sum, "round_sum", 5, 20000),
  round_model(5, 20000), "round_sum 5 x 20000: JIT result matches the interpreter")
h.eq(h.jit_consistent(m.clamp_sum, "clamp_sum", 5, 20000),
  clamp_model(5, 20000), "clamp_sum 5 x 20000: JIT result matches the interpreter")
h.eq(h.jit_consistent(m.sqrt_sum, "sqrt_sum", 3, 300),
  sqrt_model(3, 300), "sqrt_sum 3 x 300: JIT result matches the interpreter")
h.eq(h.jit_consistent(m.pow_sum, "pow_sum", 5, 20000),
  pow_model(5, 20000), "pow_sum 5 x 20000: JIT result matches the interpreter")
h.eq(h.jit_consistent(m.ldexp_sum, "ldexp_sum", 5, 20000),
  ldexp_model(5, 20000), "ldexp_sum 5 x 20000: JIT result matches the interpreter")
h.eq(h.jit_consistent(m.random_sum, "random_sum", 2, 2000, 42),
  random_ref(2, 2000, 42), "random_sum 2 x 2000: JIT result matches the interpreter")

-- All six loops must actually be compiled; otherwise the parity checks above
-- only exercised the interpreter.
h.assert_traced(function() return m.round_sum(5, 5000) end, "round_sum")
h.assert_traced(function() return m.clamp_sum(5, 5000) end, "clamp_sum")
h.assert_traced(function() return m.sqrt_sum(2, 200) end, "sqrt_sum")
h.assert_traced(function() return m.pow_sum(1, 5000) end, "pow_sum")
h.assert_traced(function() return m.ldexp_sum(1, 5000) end, "ldexp_sum")
h.assert_traced(function() return m.random_sum(1, 5000, 42) end, "random_sum")


h.done()
