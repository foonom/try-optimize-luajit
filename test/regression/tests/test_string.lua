-- Regression: the string workloads used by bench/string.lua must keep their
-- results against independent byte-length calculations and must produce
-- identical results when JIT compiled and when interpreted.
--
-- The loops live in bench/lib/string.lua so this test exercises the
-- benchmark's exact code. Small sizes are used here; the benchmark checksums
-- themselves are pinned by test/bench_suite.lua.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")
local str = dofile(dir .. "/../../../bench/lib/string.lua")

-- The shared haystack is part of the workload; pin it so a changed block
-- count or needle cannot quietly change the search total.
h.eq(str.haystack, string.rep("abc123xyz,", 1000),
  "find haystack is 1000 copies of the abc123xyz, block")
h.eq(#str.haystack, 10000, "find haystack is 10000 bytes")

-- Independent byte-length model for the concatenation workload: for n >= 1 a
-- joined list is 4 bytes per "item" + the decimal digits of 1..n + n - 1
-- separators; the empty list is empty.
local function concat_len(n)
  if n == 0 then return 0 end
  local digits = 0
  for i = 1, n do digits = digits + #tostring(i) end
  return 4 * n + digits + (n - 1)
end

-- Independent byte-length model for the format workload. "%.2f" renders
-- i * 0.5 as floor(i / 2) plus ".00" or ".50", so every record is
-- #i + 6 + #floor(i / 2) + 3 bytes.
local function format_len(n)
  local len = 0
  for i = 1, n do
    len = len + #tostring(i) + #tostring(math.floor(i / 2)) + 9
  end
  return len
end

-- Pinned small values for the concatenation loop.
h.eq(str.concat_rounds(0, 10), 0, "concat_rounds with no rounds is 0")
h.eq(str.concat_rounds(1, 0), 0, "concat_rounds of no items is 0")
h.eq(str.concat_rounds(1, 1), 5, "concat_rounds of one item is 5 bytes")
h.eq(str.concat_rounds(1, 10), 60, "concat_rounds of items 1..10 is 60 bytes")
h.eq(str.concat_rounds(2, 10), 120, "concat_rounds of two rounds of items 1..10 is 120 bytes")

-- Every "abc123xyz," block holds exactly one 6-byte "123xyz" match.
h.eq(str.find_rounds(0), 0, "find_rounds with no rounds is 0")
h.eq(str.find_rounds(1), 6000, "find_rounds of one full scan is 6000 bytes")
h.eq(str.find_rounds(2), 12000, "find_rounds of two full scans is 12000 bytes")

-- Pinned small values for the formatting loop.
h.eq(str.format_rounds(0), 0, "format_rounds with no records is 0")
h.eq(str.format_rounds(1), 11, "format_rounds of one record is 11 bytes")
h.eq(str.format_rounds(2), 22, "format_rounds of two records is 22 bytes")
h.eq(str.format_rounds(10), 111, "format_rounds of ten records is 111 bytes")

-- Cross-check whole (rounds, n) ranges against the byte-length models
-- instead of another copy of the same loops.
local concat_mismatches, find_mismatches, format_mismatches = 0, 0, 0
for rounds = 0, 5 do
  for n = 0, 100 do
    if str.concat_rounds(rounds, n) ~= rounds * concat_len(n) then
      concat_mismatches = concat_mismatches + 1
    end
  end
  if str.find_rounds(rounds) ~= rounds * 6000 then
    find_mismatches = find_mismatches + 1
  end
end
for n = 0, 300 do
  if str.format_rounds(n) ~= format_len(n) then
    format_mismatches = format_mismatches + 1
  end
end
h.eq(concat_mismatches, 0, "concat_rounds matches its byte-length model on a 0..5 x 0..100 grid")
h.eq(find_mismatches, 0, "find_rounds matches rounds * 6000 on 0..5 rounds")
h.eq(format_mismatches, 0, "format_rounds matches its byte-length model for 0..300 records")

-- JIT/interpreter parity at sizes large enough to be fully traced. The
-- expected values come from the models above.
h.eq(h.jit_consistent(str.concat_rounds, "concat_rounds", 5, 300), 11455,
  "concat_rounds of 5 rounds x 300: JIT result matches the interpreter")
h.eq(h.jit_consistent(str.find_rounds, "find_rounds", 3), 18000,
  "find_rounds of 3 scans: JIT result matches the interpreter")
h.eq(h.jit_consistent(str.format_rounds, "format_rounds", 2000), 30676,
  "format_rounds of 2000 records: JIT result matches the interpreter")

-- All three loops must actually be compiled; otherwise the parity checks above
-- only exercised the interpreter.
h.assert_traced(function() return str.concat_rounds(5, 300) end, "concat_rounds")
h.assert_traced(function() return str.find_rounds(3) end, "find_rounds")
h.assert_traced(function() return str.format_rounds(2000) end, "format_rounds")

h.done()
