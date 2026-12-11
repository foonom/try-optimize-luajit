-- Regression: the string pattern workloads used by bench/pattern.lua must
-- keep their results against independent byte counts and must produce
-- identical results when JIT compiled and when interpreted.
--
-- The loops live in bench/lib/pattern.lua so this test exercises the
-- benchmark's exact code. Small sizes are used here; the benchmark checksums
-- themselves are pinned by test/bench_suite.lua.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")
local pat = dofile(dir .. "/../../../bench/lib/pattern.lua")

-- The length models below assume two things about the workload patterns. Pin
-- them directly, so a rewritten pattern in bench/lib/pattern.lua cannot make
-- the model agree with a workload it no longer describes:
--   * "x(%d+)" -> "<%1>" consumes the leading "x" and every digit, so each
--     token grows by exactly the two angle brackets;
--   * "%a+" is greedy, so "alpha"/"beta"/"gamma" are one capture each and
--     "(%d+)" never swallows the following comma.
h.eq(("x1,x2,x3"):gsub("x(%d+)", "<%1>"), "<1>,<2>,<3>",
  "gsub workload pattern rewrites every x<digits> token")
h.eq(select(2, ("x12x34"):gsub("x(%d+)", "<%1>")), 2,
  "gsub workload pattern stops each match at the next non-digit")
local words = {}
for name, number in ("alpha=1,beta=22,gamma=333"):gmatch("(%a+)=(%d+)") do
  words[#words + 1] = name .. ":" .. number
end
h.eq(table.concat(words, ","), "alpha:1,beta:22,gamma:333",
  "gmatch workload pattern splits each name=number pair")

-- Byte-length models, built from plain concatenation and tostring instead of
-- another copy of the same pattern calls.
local function gsub_len(n)
  if n == 0 then return 0 end
  local src = 0
  for i = 1, n do src = src + 1 + #tostring(i) end
  src = src + (n - 1)
  return src + n
end

local function gmatch_len(blocks)
  local line = string.rep("alpha=1,beta=22,gamma=333,", blocks)
  local len = 0
  local name, number = "", ""
  for pair in line:gmatch("[^,]*") do
    name, number = pair:match("([^=]+)=(.*)")
    if name then len = len + #name + #number end
  end
  return len
end

local function match_len(n)
  local len = 0
  for i = 1, n do
    len = len + #("k" .. tostring(i)) + #tostring(i * 7)
  end
  return len
end

-- Pinned small values, including the zero-round and empty-input edges.
h.eq(pat.gsub_rounds(0, 5), 0, "gsub_rounds with no rounds is 0")
h.eq(pat.gsub_rounds(1, 0), 0, "gsub_rounds of an empty line is 0")
h.eq(pat.gsub_rounds(1, 1), 3, "gsub_rounds of one token is 3 bytes")
h.eq(pat.gsub_rounds(1, 3), 11, "gsub_rounds of three tokens is 11 bytes")
h.eq(pat.gsub_rounds(2, 3), 22, "gsub_rounds of two rounds is 22 bytes")

h.eq(pat.gmatch_rounds(0, 1), 0, "gmatch_rounds with no rounds is 0")
h.eq(pat.gmatch_rounds(1, 0), 0, "gmatch_rounds of an empty line is 0")
h.eq(pat.gmatch_rounds(1, 1), 20, "gmatch_rounds of one block is 20 bytes")
h.eq(pat.gmatch_rounds(2, 1), 40, "gmatch_rounds of two scans is 40 bytes")

h.eq(pat.match_rounds(0, 5), 0, "match_rounds with no rounds is 0")
h.eq(pat.match_rounds(1, 0), 0, "match_rounds of no records is 0")
h.eq(pat.match_rounds(1, 1), 3, "match_rounds of one record is 3 bytes")
h.eq(pat.match_rounds(1, 10), 40, "match_rounds of ten records is 40 bytes")

-- Cross-check whole grids against the byte models rather than another copy of
-- the workload loops.
local gsub_bad, gmatch_bad, match_bad = 0, 0, 0
for rounds = 0, 5 do
  for n = 0, 100 do
    if pat.gsub_rounds(rounds, n) ~= rounds * gsub_len(n) then
      gsub_bad = gsub_bad + 1
    end
    if pat.match_rounds(rounds, n) ~= rounds * match_len(n) then
      match_bad = match_bad + 1
    end
  end
  for blocks = 0, 10 do
    if pat.gmatch_rounds(rounds, blocks) ~= rounds * gmatch_len(blocks) then
      gmatch_bad = gmatch_bad + 1
    end
  end
end
h.eq(gsub_bad, 0, "gsub_rounds matches its byte model on a 0..5 x 0..100 grid")
h.eq(gmatch_bad, 0, "gmatch_rounds matches its byte model on a 0..5 x 0..10 grid")
h.eq(match_bad, 0, "match_rounds matches its byte model on a 0..5 x 0..100 grid")

-- JIT/interpreter parity at sizes large enough to be fully traced.
h.eq(h.jit_consistent(pat.gsub_rounds, "gsub_rounds", 20, 200),
  20 * gsub_len(200), "gsub_rounds 20 x 200: JIT result matches the interpreter")
h.eq(h.jit_consistent(pat.gmatch_rounds, "gmatch_rounds", 20, 30),
  20 * gmatch_len(30), "gmatch_rounds 20 x 30: JIT result matches the interpreter")
h.eq(h.jit_consistent(pat.match_rounds, "match_rounds", 5, 500),
  5 * match_len(500), "match_rounds 5 x 500: JIT result matches the interpreter")

-- All three loops must actually be compiled; otherwise the parity checks above
-- only exercised the interpreter.
h.assert_traced(function() return pat.gsub_rounds(20, 200) end, "gsub_rounds")
h.assert_traced(function() return pat.gmatch_rounds(20, 30) end, "gmatch_rounds")
h.assert_traced(function() return pat.match_rounds(5, 500) end, "match_rounds")

h.done()
