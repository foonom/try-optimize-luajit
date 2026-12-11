-- Regression: the 64-bit cdata arithmetic workloads used by bench/cdata.lua
-- must keep their results against independent models, must produce identical
-- results when JIT compiled and when interpreted, and must actually be
-- compiled.
--
-- These workloads operate on int64_t *cdata* values, so they reach
-- recff_cdata_arith (crec_arith_int64: i64 add/sub/mul, div/mod and the
-- comparison guard) and lj_crecord_tonumber (num CONV ... i64) in
-- src/lj_crecord.c. The bit64 family only reaches the cdata bit.* recorders and
-- the ffi family only reaches pointer arithmetic through a cast, so this is the
-- only coverage of numeric cdata arithmetic.
--
-- The models below are plain Lua number arithmetic and never build a cdata, so
-- a change in the recorder cannot move a model with it. `arith_raw` and
-- `divmod_raw` return the int64 accumulator and are asserted to really be
-- cdata: the arith checksum is unchanged by a plain-number rewrite (the values
-- are small exact integers), so only the type assertion catches it.
--
-- The loops live in bench/lib/cdata.lua so this test exercises the benchmark's
-- exact code. Small sizes are used here; the benchmark checksums themselves are
-- pinned by test_bench_suite.lua.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")
local m = dofile(dir .. "/../../../bench/lib/cdata.lua")
local ffi = require("ffi")

-- ---------------------------------------------------------------------------
-- Independent models (plain number arithmetic only, no cdata).
-- ---------------------------------------------------------------------------

-- arith_raw: step (r, i) adds a*b + b - a with a = r, b = i, i.e.
-- r*i + i - r = r*(i-1) + i, which is always positive, so the comparison never
-- filters a step. With S = n(n+1)/2 and T = rounds(rounds+1)/2:
--   sum_r sum_i (r*(i-1) + i) = S*(T + rounds) - n*T.
local function arith_model(rounds, n)
  local S = n * (n + 1) / 2
  local T = rounds * (rounds + 1) / 2
  return S * (T + rounds) - n * T
end

-- divmod_raw: v = i*1000003 + r, d = 1000 + r, and both are positive, so C
-- integer division truncating toward zero is the same as floor division.
local function divmod_model(rounds, n)
  local t = 0
  for r = 1, rounds do
    local d = 1000 + r
    for i = 1, n do
      local v = i * 1000003 + r
      local q = math.floor(v / d)
      t = t + q + (v - q * d)
    end
  end
  return t
end

-- tonumber_sum: the converted values grow with i, so the accumulator is
-- reduced modulo m.tonumber_mod. Every partial sum is an exact integer below
-- 2^53, so both the addition and the remainder are exact.
local function tonumber_model(rounds, n)
  local t = 0
  for r = 1, rounds do
    for i = 1, n do
      t = (t + 1000003 * i + r) % m.tonumber_mod
    end
  end
  return t
end

-- ---------------------------------------------------------------------------
-- Pinned values, including the zero-round and no-iteration edges.
-- ---------------------------------------------------------------------------

h.eq(m.arith_sum(0, 5), 0, "arith_sum with no rounds is 0")
h.eq(m.arith_sum(1, 0), 0, "arith_sum with no iterations is 0")
h.eq(m.arith_sum(1, 1), 1, "arith_sum of one step")
h.eq(m.arith_sum(1, 2), 4, "arith_sum of two steps")
h.eq(m.arith_sum(1, 5), 25, "arith_sum of five steps")
h.eq(m.arith_sum(1, 10), 100, "arith_sum of ten steps")
h.eq(m.arith_sum(2, 3), 21, "arith_sum of two rounds of three steps")
h.eq(m.arith_sum(1, 100), 10000, "arith_sum of a hundred steps")

h.eq(m.divmod_sum(0, 5), 0, "divmod_sum with no rounds is 0")
h.eq(m.divmod_sum(1, 0), 0, "divmod_sum with no iterations is 0")
h.eq(m.divmod_sum(1, 1), 1004, "divmod_sum of one step")
h.eq(m.divmod_sum(1, 2), 3011, "divmod_sum of two steps")
h.eq(m.divmod_sum(1, 5), 15050, "divmod_sum of five steps")
h.eq(m.divmod_sum(1, 10), 55175, "divmod_sum of ten steps")
h.eq(m.divmod_sum(2, 3), 12057, "divmod_sum of two rounds of three steps")
h.eq(m.divmod_sum(1, 100), 5065250, "divmod_sum of a hundred steps")

h.eq(m.tonumber_sum(0, 5), 0, "tonumber_sum with no rounds is 0")
h.eq(m.tonumber_sum(1, 0), 0, "tonumber_sum with no iterations is 0")
h.eq(m.tonumber_sum(1, 1), 1000004, "tonumber_sum of one step")
h.eq(m.tonumber_sum(1, 2), 3000011, "tonumber_sum of two steps")
h.eq(m.tonumber_sum(1, 5), 15000050, "tonumber_sum of five steps")
h.eq(m.tonumber_sum(1, 10), 55000175, "tonumber_sum of ten steps")
h.eq(m.tonumber_sum(2, 3), 12000045, "tonumber_sum of two rounds of three steps")
h.eq(m.tonumber_sum(1, 100), 50015215,
  "tonumber_sum reduces the growing sum modulo the prime")

-- ---------------------------------------------------------------------------
-- Model grids.
-- ---------------------------------------------------------------------------

local arith_bad, divmod_bad, tonumber_bad = 0, 0, 0
for rounds = 0, 3 do
  for n = 0, 40 do
    if m.arith_sum(rounds, n) ~= arith_model(rounds, n) then
      arith_bad = arith_bad + 1
    end
    if m.divmod_sum(rounds, n) ~= divmod_model(rounds, n) then
      divmod_bad = divmod_bad + 1
    end
    if m.tonumber_sum(rounds, n) ~= tonumber_model(rounds, n) then
      tonumber_bad = tonumber_bad + 1
    end
  end
end
h.eq(arith_bad, 0, "arith_sum matches the plain-arithmetic model on a 0..3 x 0..40 grid")
h.eq(divmod_bad, 0, "divmod_sum matches the plain-arithmetic model on a 0..3 x 0..40 grid")
h.eq(tonumber_bad, 0, "tonumber_sum matches the plain-arithmetic model on a 0..3 x 0..40 grid")

-- Sensitivity. The model grid already fails a truncating or float rewrite;
-- these assertions name the operation that would be lost.
h.eq(m.arith_sum(2, 1), 2,
  "each arith round contributes b - a = 0 at i = 1")
h.eq(m.arith_sum(2, 1) ~= 3, true,
  "arith_sum includes the -a term (r*i + i alone would give 3)")
h.eq(m.divmod_sum(1, 1) - m.divmod_sum(1, 0), 1004,
  "divmod adds both the quotient (1000) and the remainder (4)")
h.eq(m.tonumber_sum(1, 100), (1000003 * 5050 + 100) % m.tonumber_mod,
  "tonumber_sum wraps at the prime (the unreduced sum is larger than the modulus)")
h.ok(m.tonumber_sum(1, 100) ~= 1000003 * 5050 + 100,
  "tonumber_sum is not the unreduced integer sum")

-- ---------------------------------------------------------------------------
-- The accumulators really are int64 cdata.
-- ---------------------------------------------------------------------------

h.ok(ffi.istype("int64_t", m.arith_raw(1, 1)),
  "arith_raw accumulates int64 cdata, not plain numbers")
h.ok(ffi.istype("int64_t", m.divmod_raw(1, 1)),
  "divmod_raw accumulates int64 cdata, not plain numbers")
h.eq(tonumber(m.arith_raw(1, 5)), 25, "the arith accumulator converts back to 25")
h.eq(tonumber(m.divmod_raw(1, 3)), 6021, "the divmod accumulator converts back to 6021")
h.eq(tonumber(m.ctype(7)), 7, "the exposed ctype builds an int64 value")

-- ---------------------------------------------------------------------------
-- Direct recorder semantics: int64 division truncates and the remainder takes
-- the dividend's sign (C semantics, unlike a floor-division rewrite).
-- ---------------------------------------------------------------------------

h.eq(tonumber(m.ctype(7) / m.ctype(-2)), -3,
  "cdata division truncates toward zero (floor division gives -4)")
h.eq(tonumber(m.ctype(-7) / m.ctype(2)), -3,
  "cdata division truncates a negative dividend toward zero")
h.eq(tonumber(m.ctype(7) % m.ctype(-2)), 1,
  "cdata remainder follows the dividend's sign")
h.eq(tonumber(m.ctype(-7) % m.ctype(2)), -1,
  "cdata remainder of a negative dividend is negative")
h.eq(tonumber(m.ctype(7) / m.ctype(2)), 3, "int64 division of two positives")
h.eq(tonumber(m.ctype(7) % m.ctype(2)), 1, "int64 remainder of two positives")
-- Past the 32 bit range, so a lowering that narrowed to int32 loses the high
-- word: 2^32 / 2 = 2^31 (which does not fit an int32) and 2^40 % 7 = 2.
h.eq(tonumber(m.ctype(4294967296) / m.ctype(2)), 2147483648,
  "cdata division keeps the full 64 bit quotient")
h.eq(tonumber(m.ctype(1099511627776) % m.ctype(7)), 2,
  "cdata remainder keeps the full 64 bit value")

-- ---------------------------------------------------------------------------
-- tonumber(cdata): the driver really calls tonumber once per step.
-- ---------------------------------------------------------------------------

local real_tonumber = tonumber
local calls = 0
_G.tonumber = function(v)
  calls = calls + 1
  return real_tonumber(v)
end
local converted = m.tonumber_sum(2, 3)
_G.tonumber = real_tonumber
h.eq(calls, 6, "tonumber_sum calls the global tonumber once per step")
h.eq(converted, 12000045, "the wrapped tonumber keeps the tonumber_sum result")

-- ---------------------------------------------------------------------------
-- JIT/interpreter parity at sizes large enough to be fully traced, plus a
-- compiled-trace assertion for every driver.
-- ---------------------------------------------------------------------------

h.eq(h.jit_consistent(m.arith_sum, "arith_sum", 4, 2000),
  arith_model(4, 2000), "arith_sum 4 x 2000: JIT result matches the interpreter")
h.eq(h.jit_consistent(m.divmod_sum, "divmod_sum", 4, 500),
  divmod_model(4, 500), "divmod_sum 4 x 500: JIT result matches the interpreter")
h.eq(h.jit_consistent(m.tonumber_sum, "tonumber_sum", 4, 2000),
  tonumber_model(4, 2000), "tonumber_sum 4 x 2000: JIT result matches the interpreter")

h.assert_traced(function() return m.arith_sum(2, 2000) end, "arith_sum")
h.assert_traced(function() return m.divmod_sum(2, 500) end, "divmod_sum")
h.assert_traced(function() return m.tonumber_sum(2, 2000) end, "tonumber_sum")

h.done()
