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
--     cycle, so one step adds 2 * ((i % 16) + 1),
--   * bytes: a four-byte window per start of a 5n-character string, stops at
--     len - 3 so every window is full; each byte is covered by four windows
--     except within three bytes of either end,
--   * byte_neg: every byte read once through a negative index, so the total is
--     the same 495 * n * rounds as byte_sum,
--   * rep_sep: a 16-step cycle of 1..16 repetitions of "ab" joined by "-", i.e.
--     3k - 1 bytes per step and 392 bytes per cycle.
local BYTE_SUM = 495

-- Pin the constant above against the pattern itself, so a rewritten pattern in
-- bench/lib/strfast.lua cannot silently make the model agree with a workload
-- it no longer describes.
local pattern = "abcde"
local pattern_sum = 0
for i = 1, #pattern do pattern_sum = pattern_sum + string.byte(pattern, i) end
h.eq(pattern_sum, BYTE_SUM, "the byte workload pattern sums to 495")

-- The bytes model needs the individual pattern bytes, not just their sum.
local PATTERN_BYTES = {}
for i = 1, #pattern do PATTERN_BYTES[i] = string.byte(pattern, i) end

local function byte_model(rounds, n)
  return BYTE_SUM * n * rounds
end

local function bytes_model(rounds, n)
  local len = #pattern * n
  local total = 0
  for i = 1, len - 3 do
    for k = 0, 3 do
      local p = i + k
      total = total + PATTERN_BYTES[(p - 1) % #pattern + 1]
    end
  end
  return total * rounds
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

local function rep_sep_model(rounds, n)
  local total = 0
  for i = 1, n * rounds do
    total = total + 3 * (i % 16 + 1) - 1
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

h.eq(sf.bytes_sum(0, 5), 0, "bytes_sum with no rounds is 0")
h.eq(sf.bytes_sum(1, 0), 0, "bytes_sum of an empty string is 0")
h.eq(sf.bytes_sum(1, 1), 792, "bytes_sum of one pattern is 792 (two full windows)")
h.eq(sf.bytes_sum(1, 4), bytes_model(1, 4), "bytes_sum of four patterns")

h.eq(sf.byte_neg_sum(0, 5), 0, "byte_neg_sum with no rounds is 0")
h.eq(sf.byte_neg_sum(1, 0), 0, "byte_neg_sum of an empty string is 0")
h.eq(sf.byte_neg_sum(1, 1), 495, "byte_neg_sum of one pattern is 495")
h.eq(sf.byte_neg_sum(2, 3), 2970, "byte_neg_sum of two rounds over three patterns")

h.eq(sf.rep_sep_sum(0, 16), 0, "rep_sep_sum with no rounds is 0")
h.eq(sf.rep_sep_sum(1, 0), 0, "rep_sep_sum of no steps is 0")
h.eq(sf.rep_sep_sum(1, 1), 5, "rep_sep_sum of one step is 'ab-ab' = 5 bytes")
h.eq(sf.rep_sep_sum(1, 16), 392, "rep_sep_sum of one full cycle is 392 bytes")
h.eq(sf.rep_sep_sum(1, 32), 784, "rep_sep_sum of two full cycles is 784 bytes")
-- A dropped separator would give the plain rep cycle (272, not 392).
h.ok(sf.rep_sep_sum(1, 16) ~= sf.rep_sum(1, 16), "rep_sep_sum really adds separators")

-- Cross-check whole grids against the models rather than another copy of the
-- workload loops.
local byte_bad, bytes_bad, byte_neg_bad, char_bad, sub_bad, rep_bad,
  rep_sep_bad = 0, 0, 0, 0, 0, 0, 0
for rounds = 0, 3 do
  for n = 0, 20 do
    if sf.byte_sum(rounds, n) ~= byte_model(rounds, n) then
      byte_bad = byte_bad + 1
    end
    if sf.bytes_sum(rounds, n) ~= bytes_model(rounds, n) then
      bytes_bad = bytes_bad + 1
    end
    if sf.byte_neg_sum(rounds, n) ~= byte_model(rounds, n) then
      byte_neg_bad = byte_neg_bad + 1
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
    if sf.rep_sep_sum(rounds, n) ~= rep_sep_model(rounds, n) then
      rep_sep_bad = rep_sep_bad + 1
    end
  end
end
h.eq(byte_bad, 0, "byte_sum matches its model on a 0..3 x 0..20 grid")
h.eq(bytes_bad, 0, "bytes_sum matches its model on a 0..3 x 0..20 grid")
h.eq(byte_neg_bad, 0, "byte_neg_sum matches its model on a 0..3 x 0..20 grid")
h.eq(char_bad, 0, "char_sum matches its model on a 0..3 x 0..20 grid")
h.eq(sub_bad, 0, "sub_sum matches its model on a 0..3 x 0..20 grid")
h.eq(rep_bad, 0, "rep_sum matches its model on a 0..3 x 0..32 grid")
h.eq(rep_sep_bad, 0, "rep_sep_sum matches its model on a 0..3 x 0..32 grid")

-- JIT/interpreter parity at sizes large enough to be fully traced.
h.eq(h.jit_consistent(sf.byte_sum, "byte_sum", 5, 2000), byte_model(5, 2000),
  "byte_sum 5 x 2000: JIT result matches the interpreter")
h.eq(h.jit_consistent(sf.bytes_sum, "bytes_sum", 3, 1000), bytes_model(3, 1000),
  "bytes_sum 3 x 1000: JIT result matches the interpreter")
h.eq(h.jit_consistent(sf.byte_neg_sum, "byte_neg_sum", 5, 2000),
  byte_model(5, 2000),
  "byte_neg_sum 5 x 2000: JIT result matches the interpreter")
h.eq(h.jit_consistent(sf.char_sum, "char_sum", 5, 2000), char_model(5, 2000),
  "char_sum 5 x 2000: JIT result matches the interpreter")
h.eq(h.jit_consistent(sf.sub_sum, "sub_sum", 3, 1000), sub_model(3, 1000),
  "sub_sum 3 x 1000: JIT result matches the interpreter")
h.eq(h.jit_consistent(sf.rep_sum, "rep_sum", 5, 1000), rep_model(5, 1000),
  "rep_sum 5 x 1000: JIT result matches the interpreter")
h.eq(h.jit_consistent(sf.rep_sep_sum, "rep_sep_sum", 5, 1000),
  rep_sep_model(5, 1000),
  "rep_sep_sum 5 x 1000: JIT result matches the interpreter")

-- All seven loops must actually be compiled; otherwise the parity checks above
-- only exercised the interpreter.
h.assert_traced(function() return sf.byte_sum(5, 2000) end, "byte_sum")
h.assert_traced(function() return sf.bytes_sum(3, 1000) end, "bytes_sum")
h.assert_traced(function() return sf.byte_neg_sum(5, 2000) end, "byte_neg_sum")
h.assert_traced(function() return sf.char_sum(5, 2000) end, "char_sum")
h.assert_traced(function() return sf.sub_sum(3, 1000) end, "sub_sum")
h.assert_traced(function() return sf.rep_sum(5, 1000) end, "rep_sum")
h.assert_traced(function() return sf.rep_sep_sum(5, 1000) end, "rep_sep_sum")

-- Focused edge cases for string.rep's buffer fill (lj_buf_putstr_rep): the
-- optimized path copies the pattern into exponentially growing chunks
-- (len, 2*len, 4*len, ...), so chunk boundaries must not duplicate or drop a
-- byte. Compare plain and separator repetitions against a table.concat model
-- for empty/one-byte/long patterns, every prefix length, zero/negative reps,
-- and reps on both sides of a power of two. The model never calls string.rep.
local function rep_expected(s, k, sep)
  if k <= 0 then return "" end
  local parts = {}
  for i = 1, k do parts[i] = s end
  return sep and table.concat(parts, sep) or table.concat(parts)
end

local rep_patterns = {
  "", "a", "ab", "abc", "abcd", "abcde", "abcdef", "abcdefg",
  "abcdefgh", "abcdefghi", "abcdefghij", "abcdefghijklmnopqrstuvwxyz"
}
do
  local chars = {}
  for i = 1, 257 do chars[i] = string.char(65 + (i * 37) % 26) end
  rep_patterns[#rep_patterns + 1] = table.concat(chars)
end

local rep_edge_bad, rep_edge_cases = 0, 0
local function check_rep(s, k, sep)
  rep_edge_cases = rep_edge_cases + 1
  if string.rep(s, k, sep) ~= rep_expected(s, k, sep) then
    rep_edge_bad = rep_edge_bad + 1
  end
end
for _, s in ipairs(rep_patterns) do
  for k = 0, 40 do
    check_rep(s, k)
    check_rep(s, k, "-")
  end
  for _, k in ipairs({64, 127, 128, 129, 500}) do
    check_rep(s, k)
  end
end
h.eq(rep_edge_bad, 0,
  "string.rep matches table.concat across chunked-copy edge cases")
h.ok(rep_edge_cases > 1000, "the string.rep edge-case grid actually ran")

-- Dispatch assertions: a rewrite that calls the library differently but still
-- returns the same checksum must not pass. Wrapping the global tables also
-- pins the argument shapes the recorder branches on.
do
  local orig_byte = string.byte
  local calls, bad_args, bad_results = 0, 0, 0
  string.byte = function(...)
    calls = calls + 1
    local n = select("#", ...)
    if n ~= 3 or select(2, ...) ~= select(3, ...) - 3 then bad_args = bad_args + 1 end
    local r1, r2, r3, r4 = orig_byte(...)
    if r1 == nil or r2 == nil or r3 == nil or r4 == nil then
      bad_results = bad_results + 1
    end
    return r1, r2, r3, r4
  end
  sf.bytes_sum(1, 2)
  string.byte = orig_byte
  h.eq(calls, 7, "bytes_sum calls string.byte once per full window (len - 3)")
  h.eq(bad_args, 0, "bytes_sum passes a three-byte window (start, start + 3)")
  h.eq(bad_results, 0, "bytes_sum receives four results per window")

  local calls_neg, bad_neg = 0, 0
  string.byte = function(...)
    calls_neg = calls_neg + 1
    local idx = select(2, ...)
    if type(idx) ~= "number" or idx >= 0 then bad_neg = bad_neg + 1 end
    return orig_byte(...)
  end
  local neg_sum = sf.byte_neg_sum(1, 2)
  string.byte = orig_byte
  h.eq(calls_neg, 10, "byte_neg_sum calls string.byte once per byte")
  h.eq(bad_neg, 0, "byte_neg_sum always passes a negative index")
  h.eq(neg_sum, 990, "byte_neg_sum of two patterns is still 990")

  local orig_rep = string.rep
  local calls_rep, bad_sep, bad_len = 0, 0, 0
  string.rep = function(s, k, sep)
    calls_rep = calls_rep + 1
    if s ~= "ab" or sep ~= "-" then bad_sep = bad_sep + 1 end
    local out = orig_rep(s, k, sep)
    if #out ~= 3 * k - 1 then bad_len = bad_len + 1 end
    return out
  end
  local sep_bytes = sf.rep_sep_sum(1, 16)
  string.rep = orig_rep
  h.eq(calls_rep, 16, "rep_sep_sum calls string.rep once per step")
  h.eq(bad_sep, 0, "rep_sep_sum always passes the '-' separator")
  h.eq(bad_len, 0, "each '-'-joined repetition is 3k - 1 bytes long")
  h.eq(sep_bytes, 392, "rep_sep_sum of one cycle is 392 bytes")
end

h.done()
