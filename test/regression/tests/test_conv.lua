-- Regression: the conversion fast-function workloads used by bench/conv.lua
-- must keep their results against independent models and must produce identical
-- results when JIT compiled and when interpreted.
--
-- The loops live in bench/lib/conv.lua so this test exercises the benchmark's
-- exact code. Small sizes are used here; the benchmark checksums themselves are
-- pinned by test/regression/tests/test_bench_suite.lua.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")
local conv = dofile(dir .. "/../../../bench/lib/conv.lua")

-- Models, derived from the documented workload descriptions in
-- bench/lib/conv.lua and computed with plain integer arithmetic only (no
-- tostring / tonumber in the model):
--
--   * tostring_sum: one step adds the decimal length of i for every
--     i = 1 .. n * rounds. digit_count() counts digits with repeated integer
--     division, so it does not call the conversion it is modelling.
--   * tonumber_sum: one step parses back the formatted number with a zero
--     appended, i.e. 10 * i, so the result is 10 * N (N + 1) / 2 with
--     N = n * rounds.
local function digit_count(v)
  local d = 1
  while v >= 10 do
    v = math.floor(v / 10)
    d = d + 1
  end
  return d
end

local function tostring_model(rounds, n)
  local total = 0
  for i = 1, n * rounds do
    total = total + digit_count(i)
  end
  return total
end

local function tonumber_model(rounds, n)
  local steps = n * rounds
  return 5 * steps * (steps + 1)
end

-- Pin the model helper itself against hand-computed digit lengths, so a broken
-- model cannot silently agree with a broken workload.
h.eq(digit_count(1), 1, "digit_count(1) is 1")
h.eq(digit_count(9), 1, "digit_count(9) is 1")
h.eq(digit_count(10), 2, "digit_count(10) is 2")
h.eq(digit_count(999), 3, "digit_count(999) is 3")
h.eq(digit_count(1000), 4, "digit_count(1000) is 4")

-- Pinned small values, including the zero-round and zero-step edges and the
-- power-of-ten boundaries where a digit is added.
h.eq(conv.tostring_sum(0, 5), 0, "tostring_sum with no rounds is 0")
h.eq(conv.tostring_sum(5, 0), 0, "tostring_sum with no steps is 0")
h.eq(conv.tostring_sum(1, 1), 1, "tostring_sum of the single digit 1 is 1")
h.eq(conv.tostring_sum(1, 9), 9, "tostring_sum of 1..9 is 9")
h.eq(conv.tostring_sum(1, 10), 11, "tostring_sum of 1..10 adds the two digits of 10")
h.eq(conv.tostring_sum(1, 99), 189, "tostring_sum of 1..99 is 189")
h.eq(conv.tostring_sum(1, 100), 192, "tostring_sum of 1..100 adds the three digits of 100")
h.eq(conv.tostring_sum(1, 1000), 2893, "tostring_sum of 1..1000 is 2893")

h.eq(conv.tonumber_sum(0, 5), 0, "tonumber_sum with no rounds is 0")
h.eq(conv.tonumber_sum(5, 0), 0, "tonumber_sum with no steps is 0")
h.eq(conv.tonumber_sum(1, 1), 10, "tonumber_sum of one step is 10")
h.eq(conv.tonumber_sum(1, 5), 150, "tonumber_sum of 1..5 is 150")
h.eq(conv.tonumber_sum(1, 10), 550, "tonumber_sum of 1..10 is 550")
-- The appended zero is not decorative: an unappended round trip would sum to
-- 55 for n = 10.
h.ok(conv.tonumber_sum(1, 10) ~= 55, "tonumber_sum includes the appended zero")

-- Cross-check whole grids against the models rather than another copy of the
-- workload loops.
local tostring_bad, tonumber_bad = 0, 0
for rounds = 0, 3 do
  for n = 0, 40 do
    if conv.tostring_sum(rounds, n) ~= tostring_model(rounds, n) then
      tostring_bad = tostring_bad + 1
    end
    if conv.tonumber_sum(rounds, n) ~= tonumber_model(rounds, n) then
      tonumber_bad = tonumber_bad + 1
    end
  end
end
h.eq(tostring_bad, 0, "tostring_sum matches its model on a 0..3 x 0..40 grid")
h.eq(tonumber_bad, 0, "tonumber_sum matches its model on a 0..3 x 0..40 grid")

-- JIT/interpreter parity at sizes large enough to be fully traced.
h.eq(h.jit_consistent(conv.tostring_sum, "tostring_sum", 5, 2000),
  tostring_model(5, 2000), "tostring_sum 5 x 2000: JIT result matches the interpreter")
h.eq(h.jit_consistent(conv.tonumber_sum, "tonumber_sum", 5, 2000),
  tonumber_model(5, 2000), "tonumber_sum 5 x 2000: JIT result matches the interpreter")

-- Both loops must actually be compiled; otherwise the parity checks above only
-- exercised the interpreter.
h.assert_traced(function() return conv.tostring_sum(5, 2000) end, "tostring_sum")
h.assert_traced(function() return conv.tonumber_sum(5, 2000) end, "tonumber_sum")

-- Dispatch assertions: the checksums alone cannot prove the conversions still
-- happen (tonumber of a formatted number could in principle be replaced by the
-- number itself, and both sides of a string round trip are value-preserving).
-- Wrapping the library functions must keep the results and must observe exactly
-- one call per loop step.
local real_tostring = tostring
local tostring_calls = 0
tostring = function(v)
  tostring_calls = tostring_calls + 1
  return real_tostring(v)
end
local wrapped_tostring
local ok_tostring, err_tostring = pcall(function()
  wrapped_tostring = conv.tostring_sum(1, 5)
end)
tostring = real_tostring
h.ok(ok_tostring, "tostring_sum still runs with a wrapped tostring: " ..
  real_tostring(err_tostring))
h.eq(wrapped_tostring, 5, "tostring_sum of 1..5 with a wrapped tostring is 5")
h.eq(tostring_calls, 5, "tostring_sum calls tostring once per loop step")

local real_tonumber = tonumber
local tonumber_calls = 0
tonumber = function(s, base)
  tonumber_calls = tonumber_calls + 1
  return real_tonumber(s, base)
end
local wrapped_tonumber
local ok_tonumber, err_tonumber = pcall(function()
  wrapped_tonumber = conv.tonumber_sum(1, 5)
end)
tonumber = real_tonumber
h.ok(ok_tonumber, "tonumber_sum still runs with a wrapped tonumber: " ..
  real_tostring(err_tonumber))
h.eq(wrapped_tonumber, 150, "tonumber_sum of 1..5 with a wrapped tonumber is 150")
h.eq(tonumber_calls, 5, "tonumber_sum calls tonumber once per loop step")

-- The originals are back in place.
h.eq(conv.tostring_sum(1, 5), 5, "tostring_sum is unchanged after the wrapper is removed")
h.eq(conv.tonumber_sum(1, 5), 150, "tonumber_sum is unchanged after the wrapper is removed")

h.done()
