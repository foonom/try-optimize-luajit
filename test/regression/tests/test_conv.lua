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

-- tostring_kinds cycles i % 4: k = 1 is the string "abc" (3 bytes), k = 2 is
-- true ("true", 4 bytes), k = 3 is nil ("nil", 3 bytes) and k = 4 is the probe
-- object, whose __tostring returns "v" .. i (1 + digit_count(i) bytes). The
-- model uses only integer arithmetic, never tostring.
local function tostring_kinds_model(rounds, n)
  local total = 0
  for i = 1, n * rounds do
    local k = i % 4 + 1
    if k == 2 then
      total = total + 4
    elseif k == 4 then
      total = total + 1 + digit_count(i)
    else  -- k == 1 ("abc") or k == 3 ("nil")
      total = total + 3
    end
  end
  return total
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

-- The four kinds in cycle order: 1 is the string (3 bytes), 2 is true
-- ("true", 4), 3 is nil ("nil", 3), 4 is the object ("v" .. i). The first two
-- steps therefore are 4 + 3, and step 3 adds the two-byte "v3".
h.eq(conv.tostring_kinds(0, 5), 0, "tostring_kinds with no rounds is 0")
h.eq(conv.tostring_kinds(5, 0), 0, "tostring_kinds with no steps is 0")
h.eq(conv.tostring_kinds(1, 1), 4, "tostring_kinds step 1 converts true to a 4-byte string")
h.eq(conv.tostring_kinds(1, 2), 7, "tostring_kinds step 2 converts nil to a 3-byte string")
h.eq(conv.tostring_kinds(1, 3), 9, "tostring_kinds step 3 formats the object as \"v3\"")
h.eq(conv.tostring_kinds(1, 4), 12, "tostring_kinds step 4 passes the 3-byte string through")
h.eq(conv.tostring_kinds(1, 5), 16, "tostring_kinds wraps back to true on step 5")
h.eq(conv.tostring_kinds(1, 8), 24, "tostring_kinds of one full cycle pair is 24")
h.eq(conv.tostring_kinds(2, 6), 37, "tostring_kinds of 12 steps is 37")

-- Cross-check whole grids against the models rather than another copy of the
-- workload loops.
local tostring_bad, tonumber_bad, kinds_bad = 0, 0, 0
for rounds = 0, 3 do
  for n = 0, 40 do
    if conv.tostring_sum(rounds, n) ~= tostring_model(rounds, n) then
      tostring_bad = tostring_bad + 1
    end
    if conv.tonumber_sum(rounds, n) ~= tonumber_model(rounds, n) then
      tonumber_bad = tonumber_bad + 1
    end
    if conv.tostring_kinds(rounds, n) ~= tostring_kinds_model(rounds, n) then
      kinds_bad = kinds_bad + 1
    end
  end
end
h.eq(tostring_bad, 0, "tostring_sum matches its model on a 0..3 x 0..40 grid")
h.eq(tonumber_bad, 0, "tonumber_sum matches its model on a 0..3 x 0..40 grid")
h.eq(kinds_bad, 0, "tostring_kinds matches its model on a 0..3 x 0..40 grid")

-- JIT/interpreter parity at sizes large enough to be fully traced.
h.eq(h.jit_consistent(conv.tostring_sum, "tostring_sum", 5, 2000),
  tostring_model(5, 2000), "tostring_sum 5 x 2000: JIT result matches the interpreter")
h.eq(h.jit_consistent(conv.tonumber_sum, "tonumber_sum", 5, 2000),
  tonumber_model(5, 2000), "tonumber_sum 5 x 2000: JIT result matches the interpreter")
h.eq(h.jit_consistent(conv.tostring_kinds, "tostring_kinds", 5, 2000),
  tostring_kinds_model(5, 2000), "tostring_kinds 5 x 2000: JIT result matches the interpreter")

-- All loops must actually be compiled; otherwise the parity checks above only
-- exercised the interpreter.
h.assert_traced(function() return conv.tostring_sum(5, 2000) end, "tostring_sum")
h.assert_traced(function() return conv.tonumber_sum(5, 2000) end, "tonumber_sum")
h.assert_traced(function() return conv.tostring_kinds(5, 2000) end, "tostring_kinds")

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

-- The four probe slots must be the values the model assumes, and tostring()
-- must take each recorder branch: the string pass-through, the constant fold
-- for true/nil, and the __tostring tail call for the object.
h.eq(conv.probe_vals[1], "abc", "probe slot 1 is the string \"abc\"")
h.eq(conv.probe_vals[2], true, "probe slot 2 is true")
h.eq(conv.probe_vals[3], nil, "probe slot 3 is nil")
h.eq(conv.probe_vals[4], conv.probe_obj, "probe slot 4 is the probe object")
h.eq(tostring("abc"), "abc", "tostring() of a string is the same string")
h.eq(tostring(true), "true", "tostring() of true is \"true\"")
h.eq(tostring(nil), "nil", "tostring() of nil is \"nil\"")
local saved_v = conv.probe_obj.v
conv.probe_obj.v = 7
h.eq(tostring(conv.probe_obj), "v7", "tostring() of the probe object calls __tostring")
conv.probe_obj.v = saved_v

-- Dispatch assertion: the checksum cannot tell a tostring() that was folded
-- away from one that still runs, so a wrapped global must observe exactly one
-- call per loop step and keep the result.
local real_tostring2 = tostring
local probe_tostring_calls = 0
tostring = function(v)
  probe_tostring_calls = probe_tostring_calls + 1
  return real_tostring2(v)
end
local probe_result
local ok_probe, err_probe = pcall(function()
  probe_result = conv.tostring_kinds(1, 4)
end)
tostring = real_tostring2
h.ok(ok_probe, "tostring_kinds still runs with a wrapped tostring: " ..
  real_tostring(err_probe))
h.eq(probe_result, 12, "tostring_kinds of 1..4 with a wrapped tostring is 12")
h.eq(probe_tostring_calls, 4, "tostring_kinds calls tostring once per loop step")

-- The __tostring branch runs only on the fourth step of every cycle, so the
-- metamethod must be invoked exactly once for four steps. A record-time fold
-- of the whole object conversion would invoke it zero times.
local real_mt = conv.probe_mt.__tostring
local mt_calls = 0
conv.probe_mt.__tostring = function(self)
  mt_calls = mt_calls + 1
  return real_mt(self)
end
local obj_result
local ok_obj, err_obj = pcall(function()
  obj_result = conv.tostring_kinds(1, 4)
end)
conv.probe_mt.__tostring = real_mt
h.ok(ok_obj, "tostring_kinds still runs with a wrapped __tostring: " ..
  real_tostring(err_obj))
h.eq(obj_result, 12, "tostring_kinds of 1..4 with a wrapped __tostring is 12")
h.eq(mt_calls, 1, "tostring_kinds calls __tostring once per four-step cycle")

-- The driver must read the exposed probe table. Replacing the string slot with
-- a two-byte word changes the fourth step's contribution from 3 to 2.
local real_word = conv.probe_vals[1]
conv.probe_vals[1] = "zz"
local changed_result = conv.tostring_kinds(1, 4)
conv.probe_vals[1] = real_word
h.eq(changed_result, 11, "tostring_kinds reads the exposed probe values")

-- The originals are back in place.
h.eq(conv.tostring_sum(1, 5), 5, "tostring_sum is unchanged after the wrapper is removed")
h.eq(conv.tonumber_sum(1, 5), 150, "tonumber_sum is unchanged after the wrapper is removed")

h.done()
