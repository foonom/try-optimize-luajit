-- Regression: the string case/order workloads used by bench/strops.lua must
-- keep their results against independent models and must produce identical
-- results when JIT compiled and when interpreted.
--
-- The loops live in bench/lib/strops.lua so this test exercises the
-- benchmark's exact code. Small sizes are used here; the benchmark checksums
-- themselves are pinned by test/bench_suite.lua.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")
local so = dofile(dir .. "/../../../bench/lib/strops.lua")

-- Models derived from the word table and from ASCII byte arithmetic only: the
-- case conversions are plain conditionals on the byte code, the reversal is an
-- index reversal, and string.lower / string.upper / string.reverse are never
-- called. A model that called the functions under test would agree with any
-- change to them.
local function lower_byte(c)
  if c >= 65 and c <= 90 then return c + 32 end
  return c
end

local function upper_byte(c)
  if c >= 97 and c <= 122 then return c - 32 end
  return c
end

local function word_at(i)
  return so.words[i % 8 + 1]
end

-- The three drivers accumulate `#w + byte(w, 1) + byte(w, 2)` of the
-- transformed word, so the models only have to map those two positions.
local function lower_model(rounds, n)
  local total = 0
  for i = 1, n * rounds do
    local w = word_at(i)
    total = total + #w + lower_byte(string.byte(w, 1)) + lower_byte(string.byte(w, 2))
  end
  return total
end

local function upper_model(rounds, n)
  local total = 0
  for i = 1, n * rounds do
    local w = word_at(i)
    total = total + #w + upper_byte(string.byte(w, 1)) + upper_byte(string.byte(w, 2))
  end
  return total
end

-- Reversing keeps the length and swaps the ends: position 1 of the result is
-- the last byte of the word and position 2 is the second-to-last byte.
local function reverse_model(rounds, n)
  local total = 0
  for i = 1, n * rounds do
    local w = word_at(i)
    total = total + #w + string.byte(w, #w) + string.byte(w, #w - 1)
  end
  return total
end

-- What the accumulator would see if the word were not transformed at all. The
-- drivers must all differ from this, and reverse_sum must differ from it *by
-- value*: `#w + first + last` would be symmetric and could not tell a reversed
-- word from an untouched one, which is why the second byte is read.
local function identity_model(rounds, n)
  local total = 0
  for i = 1, n * rounds do
    local w = word_at(i)
    total = total + #w + string.byte(w, 1) + string.byte(w, 2)
  end
  return total
end

-- The models above assume the word table's documented shape. Pin it, so a
-- rewritten table cannot silently make a model describe a workload the
-- benchmark no longer runs.
h.eq(#so.words, 8, "the workload uses eight words")
local shaped = 0
for k = 1, #so.words do
  local w = so.words[k]
  local alternating = #w == 10
  for j = 1, #w do
    local c = string.byte(w, j)
    local upper = c >= 65 and c <= 90
    local lower = c >= 97 and c <= 122
    if j % 2 == 1 then
      alternating = alternating and upper
    else
      alternating = alternating and lower
    end
  end
  if alternating then shaped = shaped + 1 end
end
h.eq(shaped, 8, "every word alternates upper-case and lower-case from an upper-case first letter")
h.eq(so.words[1], "AbCdEfGhIj", "the first word is the pinned literal")
h.eq(so.words[8], "StUvWxYzAb", "the last word is the pinned literal")

-- Pinned small values, including the zero-round and zero-step edges. One step
-- selects the second word "KlMnOpQrSt" (`i % 8 + 1` starts at 2): lower gives
-- 10 + 107 + 108, upper 10 + 75 + 76, and the reversal ends in 't' then 'S',
-- i.e. 10 + 116 + 83.
h.eq(so.lower_sum(0, 5), 0, "lower_sum with no rounds is 0")
h.eq(so.lower_sum(1, 0), 0, "lower_sum with no steps is 0")
h.eq(so.lower_sum(1, 1), 225, "lower_sum of one step is 225")
h.eq(so.upper_sum(0, 5), 0, "upper_sum with no rounds is 0")
h.eq(so.upper_sum(1, 0), 0, "upper_sum with no steps is 0")
h.eq(so.upper_sum(1, 1), 161, "upper_sum of one step is 161")
h.eq(so.reverse_sum(0, 5), 0, "reverse_sum with no rounds is 0")
h.eq(so.reverse_sum(1, 0), 0, "reverse_sum with no steps is 0")
h.eq(so.reverse_sum(1, 1), 209, "reverse_sum of one step is 209")

-- One full eight-word cycle, where the closed-form model is exact.
local cycle_lower = lower_model(1, 8)
local cycle_upper = upper_model(1, 8)
local cycle_reverse = reverse_model(1, 8)
h.eq(cycle_lower, 1836, "one word cycle under lower_sum is 1836")
h.eq(cycle_upper, 1324, "one word cycle under upper_sum is 1324")
h.eq(cycle_reverse, 1552, "one word cycle under reverse_sum is 1552")
h.eq(so.lower_sum(1, 8), cycle_lower, "lower_sum of one cycle matches its model")
h.eq(so.upper_sum(1, 8), cycle_upper, "upper_sum of one cycle matches its model")
h.eq(so.reverse_sum(1, 8), cycle_reverse, "reverse_sum of one cycle matches its model")

-- Every driver must move away from the accumulator's untouched value, and the
-- reversal must do so by value rather than by position only.
local cycle_identity = identity_model(1, 8)
h.eq(cycle_identity, 1580, "the untouched accumulator value of one cycle is 1580")
h.ok(cycle_lower ~= cycle_identity, "lower_sum changes the accumulator")
h.ok(cycle_upper ~= cycle_identity, "upper_sum changes the accumulator")
h.ok(cycle_reverse ~= cycle_identity, "reverse_sum changes the accumulator")
h.ok(cycle_lower ~= cycle_upper, "lower_sum and upper_sum are distinguishable")

-- Cross-check whole grids against the models rather than another copy of the
-- workload loops.
local lower_bad, upper_bad, reverse_bad = 0, 0, 0
for rounds = 0, 3 do
  for n = 0, 40 do
    if so.lower_sum(rounds, n) ~= lower_model(rounds, n) then
      lower_bad = lower_bad + 1
    end
    if so.upper_sum(rounds, n) ~= upper_model(rounds, n) then
      upper_bad = upper_bad + 1
    end
    if so.reverse_sum(rounds, n) ~= reverse_model(rounds, n) then
      reverse_bad = reverse_bad + 1
    end
  end
end
h.eq(lower_bad, 0, "lower_sum matches its model on a 0..3 x 0..40 grid")
h.eq(upper_bad, 0, "upper_sum matches its model on a 0..3 x 0..40 grid")
h.eq(reverse_bad, 0, "reverse_sum matches its model on a 0..3 x 0..40 grid")

-- JIT/interpreter parity at sizes large enough to be fully traced.
h.eq(h.jit_consistent(so.lower_sum, "lower_sum", 3, 2000), lower_model(3, 2000),
  "lower_sum 3 x 2000: JIT result matches the interpreter")
h.eq(h.jit_consistent(so.upper_sum, "upper_sum", 3, 2000), upper_model(3, 2000),
  "upper_sum 3 x 2000: JIT result matches the interpreter")
h.eq(h.jit_consistent(so.reverse_sum, "reverse_sum", 3, 2000), reverse_model(3, 2000),
  "reverse_sum 3 x 2000: JIT result matches the interpreter")

-- All three loops must actually be compiled; otherwise the parity checks above
-- only exercised the interpreter.
h.assert_traced(function() return so.lower_sum(3, 2000) end, "lower_sum")
h.assert_traced(function() return so.upper_sum(3, 2000) end, "upper_sum")
h.assert_traced(function() return so.reverse_sum(3, 2000) end, "reverse_sum")

-- Dispatch: the drivers must read the exposed word table instead of a private
-- copy, so replacing a word changes the result (and the models, which read the
-- same table, still agree).
local saved = so.words[1]
so.words[1] = "QqWwEeRrTt"
local replaced_lower = so.lower_sum(1, 8)
local replaced_upper = so.upper_sum(1, 8)
local replaced_reverse = so.reverse_sum(1, 8)
local expected_lower = lower_model(1, 8)
local expected_upper = upper_model(1, 8)
local expected_reverse = reverse_model(1, 8)
so.words[1] = saved
h.ok(replaced_lower ~= cycle_lower, "lower_sum reads the exposed word table")
h.ok(replaced_upper ~= cycle_upper, "upper_sum reads the exposed word table")
h.ok(replaced_reverse ~= cycle_reverse, "reverse_sum reads the exposed word table")
h.eq(replaced_lower, expected_lower, "the replaced word still matches the lower model")
h.eq(replaced_upper, expected_upper, "the replaced word still matches the upper model")
h.eq(replaced_reverse, expected_reverse, "the replaced word still matches the reverse model")

h.done()
