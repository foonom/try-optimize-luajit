-- Regression: the string fast-function workloads used by bench/strfast.lua must
-- keep their results against independent models and must produce identical
-- results when JIT compiled and when interpreted.
--
-- The loops live in bench/lib/strfast.lua so this test exercises the
-- benchmark's exact code. Small sizes are used here; the benchmark checksums
-- themselves are pinned by test/bench_suite.lua.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")
local sf = dofile(dir .. "/../../../bench/lib/strfast.lua")

-- Models, derived from the documented workload descriptions in
-- bench/lib/strfast.lua and computed with plain arithmetic only (no
-- string.byte / string.char / string.sub / string.rep in the model):
--
--   * byte: "abcde" sums to 495, one byte per character of the string,
--   * char: one 4-byte string per step with bytes 65 + i % 26, 97 + (7i) % 26,
--     48 + i % 10 and 10, plus the length 4, i.e.
--     224 + i % 26 + (7i) % 26 + i % 10,
--   * sub: a five-byte window per start of a 5n-character string; the last
--     four starts truncate, so one round is 520 * n - 10 for n >= 1
--     (5 * (5n - 4) + 10 window lengths plus the 495 * n first bytes),
--   * rep: a 16-step cycle of 1..16 repetitions of "ab", i.e. 272 bytes per
--     cycle, so one step adds 2 * ((i % 16) + 1).
local BYTE_SUM = 495

-- Pin the constant above against the pattern itself, so a rewritten pattern in
-- bench/lib/strfast.lua cannot silently make the model agree with a workload
-- it no longer describes.
local pattern = "abcde"
local pattern_sum = 0
for i = 1, #pattern do pattern_sum = pattern_sum + string.byte(pattern, i) end
h.eq(pattern_sum, BYTE_SUM, "the byte workload pattern sums to 495")

local function byte_model(rounds, n)
  return BYTE_SUM * n * rounds
end

local function char_model(rounds, n)
  local total = 0
  for i = 1, n * rounds do
    total = total + 224 + i % 26 + (i * 7) % 26 + i % 10
  end
  return total
end

local function sub_model(rounds, n)
  if n == 0 then return 0 end
  return rounds * (520 * n - 10)
end

local function rep_model(rounds, n)
  local total = 0
  for i = 1, n * rounds do
    total = total + 2 * (i % 16 + 1)
  end
  return total
end

-- Pinned small values, including the zero-round and empty-input edges.
h.eq(sf.byte_sum(0, 5), 0, "byte_sum with no rounds is 0")
h.eq(sf.byte_sum(1, 0), 0, "byte_sum of an empty string is 0")
h.eq(sf.byte_sum(1, 1), 495, "byte_sum of one pattern is 495")
h.eq(sf.byte_sum(2, 3), 2970, "byte_sum of two rounds over three patterns")

h.eq(sf.char_sum(0, 5), 0, "char_sum with no rounds is 0")
h.eq(sf.char_sum(1, 1), 233, "char_sum of one step is 233")
h.eq(sf.char_sum(1, 26), char_model(1, 26), "char_sum of one full alphabet cycle")
h.eq(sf.char_sum(2, 13), char_model(2, 13), "char_sum of two half cycles")

h.eq(sf.sub_sum(0, 5), 0, "sub_sum with no rounds is 0")
h.eq(sf.sub_sum(1, 0), 0, "sub_sum of an empty string is 0")
h.eq(sf.sub_sum(1, 1), 510, "sub_sum of one pattern is 510")
h.eq(sf.sub_sum(2, 1), 1020, "sub_sum of two rounds is 1020")
h.eq(sf.sub_sum(1, 2), 1030, "sub_sum of two patterns is 1030")
-- The truncated windows are not decorative: an unclipped model would give
-- 520 per round for n = 1.
h.ok(sf.sub_sum(1, 1) ~= 520, "sub_sum includes the four truncated windows")

h.eq(sf.rep_sum(0, 16), 0, "rep_sum with no rounds is 0")
h.eq(sf.rep_sum(1, 0), 0, "rep_sum of no steps is 0")
h.eq(sf.rep_sum(1, 1), 4, "rep_sum of one step is 4 bytes")
h.eq(sf.rep_sum(1, 16), 272, "rep_sum of one full cycle is 272 bytes")
h.eq(sf.rep_sum(1, 32), 544, "rep_sum of two full cycles is 544 bytes")

-- Cross-check whole grids against the models rather than another copy of the
-- workload loops.
local byte_bad, char_bad, sub_bad, rep_bad = 0, 0, 0, 0
for rounds = 0, 3 do
  for n = 0, 20 do
    if sf.byte_sum(rounds, n) ~= byte_model(rounds, n) then
      byte_bad = byte_bad + 1
    end
    if sf.char_sum(rounds, n) ~= char_model(rounds, n) then
      char_bad = char_bad + 1
    end
    if sf.sub_sum(rounds, n) ~= sub_model(rounds, n) then
      sub_bad = sub_bad + 1
    end
  end
  for n = 0, 32 do
    if sf.rep_sum(rounds, n) ~= rep_model(rounds, n) then
      rep_bad = rep_bad + 1
    end
  end
end
h.eq(byte_bad, 0, "byte_sum matches its model on a 0..3 x 0..20 grid")
h.eq(char_bad, 0, "char_sum matches its model on a 0..3 x 0..20 grid")
h.eq(sub_bad, 0, "sub_sum matches its model on a 0..3 x 0..20 grid")
h.eq(rep_bad, 0, "rep_sum matches its model on a 0..3 x 0..32 grid")

-- JIT/interpreter parity at sizes large enough to be fully traced.
h.eq(h.jit_consistent(sf.byte_sum, "byte_sum", 5, 2000), byte_model(5, 2000),
  "byte_sum 5 x 2000: JIT result matches the interpreter")
h.eq(h.jit_consistent(sf.char_sum, "char_sum", 5, 2000), char_model(5, 2000),
  "char_sum 5 x 2000: JIT result matches the interpreter")
h.eq(h.jit_consistent(sf.sub_sum, "sub_sum", 3, 1000), sub_model(3, 1000),
  "sub_sum 3 x 1000: JIT result matches the interpreter")
h.eq(h.jit_consistent(sf.rep_sum, "rep_sum", 5, 1000), rep_model(5, 1000),
  "rep_sum 5 x 1000: JIT result matches the interpreter")

-- All four loops must actually be compiled; otherwise the parity checks above
-- only exercised the interpreter.
h.assert_traced(function() return sf.byte_sum(5, 2000) end, "byte_sum")
h.assert_traced(function() return sf.char_sum(5, 2000) end, "char_sum")
h.assert_traced(function() return sf.sub_sum(3, 1000) end, "sub_sum")
h.assert_traced(function() return sf.rep_sum(5, 1000) end, "rep_sum")

h.done()
