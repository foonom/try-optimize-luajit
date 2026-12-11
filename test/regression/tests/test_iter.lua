-- Regression: the table-iteration workloads used by bench/iter.lua must keep
-- their results against closed forms built from plain numeric loops, must
-- really traverse tables through the Lua iteration protocol (pairs/ipairs/next
-- semantics, not a rewritten numeric walk), and must produce identical results
-- when JIT compiled and when interpreted.
--
-- The loops live in bench/lib/iter.lua so this test exercises the benchmark's
-- exact code. Small sizes are used here; the benchmark checksums themselves are
-- pinned by test/bench_suite.lua.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")
local iter = dofile(dir .. "/../../../bench/lib/iter.lua")

-- M.build is the fixture every model below assumes: a contiguous array part
-- t[i] = i and, when asked, a string-keyed hash part t["k"..i] = i.
local t = iter.build(3, true)
h.eq(t[1], 1, "build fills the array part with the index")
h.eq(t[3], 3, "build fills the end of the array part")
h.eq(t["k1"], 1, "build fills the hash part with the index")
h.eq(t["k3"], 3, "build fills the end of the hash part")
h.eq(#t, 3, "build leaves a contiguous array part")
local nohash = iter.build(4, false)
h.eq(#nohash, 4, "build without a hash part keeps the array part")
h.eq(nohash["k1"], nil, "build without a hash part adds no string keys")

-- Edges: no rounds, and an empty table has nothing to iterate.
h.eq(iter.pairs_sum({}, 5), 0, "pairs_sum of an empty table is 0")
h.eq(iter.ipairs_sum({}, 5), 0, "ipairs_sum of an empty table is 0")
h.eq(iter.next_sum({}, 5), 0, "next_sum of an empty table is 0")
h.eq(iter.pairs_sum(t, 0), 0, "pairs_sum with no rounds is 0")
h.eq(iter.ipairs_sum(t, 0), 0, "ipairs_sum with no rounds is 0")
h.eq(iter.next_sum(t, 0), 0, "next_sum with no rounds is 0")

-- Closed forms from plain numeric loops:
--   array sum           = n(n+1)/2
--   array + hash sum    = n(n+1), because the hash part holds the same values.
local pairs_bad, ipairs_bad, next_bad = 0, 0, 0
for rounds = 0, 5 do
  for n = 0, 40 do
    local tbl = iter.build(n, true)
    local total = rounds * n * (n + 1)
    local array = rounds * n * (n + 1) / 2
    if iter.pairs_sum(tbl, rounds) ~= total then pairs_bad = pairs_bad + 1 end
    if iter.ipairs_sum(tbl, rounds) ~= array then ipairs_bad = ipairs_bad + 1 end
    if iter.next_sum(tbl, rounds) ~= total then next_bad = next_bad + 1 end
  end
end
h.eq(pairs_bad, 0, "pairs_sum matches rounds * n * (n + 1) on a 0..5 x 0..40 grid")
h.eq(ipairs_bad, 0, "ipairs_sum matches rounds * n * (n + 1) / 2 on a 0..5 x 0..40 grid")
h.eq(next_bad, 0, "next_sum matches rounds * n * (n + 1) on a 0..5 x 0..40 grid")

-- Protocol semantics. These fail if a driver is "optimized" into a numeric
-- array walk with the same result on M.build's tables:
--   * pairs and next must visit hash keys too, ipairs must not,
--   * ipairs must stop at the first hole,
--   * none of them may follow an __index metamethod.
local hash_only = { a = 1, b = 2 }
h.eq(iter.pairs_sum(hash_only, 3), 9, "pairs_sum visits string-keyed entries")
h.eq(iter.next_sum(hash_only, 3), 9, "next_sum visits string-keyed entries")
h.eq(iter.ipairs_sum(hash_only, 3), 0, "ipairs_sum ignores string-keyed entries")

local holed = { [1] = 1, [3] = 3 }
h.eq(iter.ipairs_sum(holed, 2), 2, "ipairs_sum stops at the first nil")
h.eq(iter.pairs_sum(holed, 2), 8, "pairs_sum walks past a hole")
h.eq(iter.next_sum(holed, 2), 8, "next_sum walks past a hole")

local inherited = setmetatable({ 1, 2 }, { __index = function() return 100 end })
h.eq(iter.pairs_sum(inherited, 2), 6, "pairs_sum ignores inherited entries")
h.eq(iter.next_sum(inherited, 2), 6, "next_sum ignores inherited entries")
h.eq(iter.ipairs_sum(inherited, 1), 3, "ipairs_sum ignores inherited entries")

-- Mutating an entry must change the result by the value delta: pins that the
-- drivers read the table instead of returning a formula.
local mutable = iter.build(5, true)
h.eq(iter.pairs_sum(mutable, 2), 60, "pairs_sum of the 1..5 fixture is 60")
mutable[5] = 105
h.eq(iter.pairs_sum(mutable, 2), 260, "pairs_sum sees an array write")
h.eq(iter.ipairs_sum(mutable, 2), 230, "ipairs_sum sees an array write")
h.eq(iter.next_sum(mutable, 2), 260, "next_sum sees an array write")
mutable["k1"] = 1001
h.eq(iter.pairs_sum(mutable, 2), 2260, "pairs_sum sees a hash write")
h.eq(iter.ipairs_sum(mutable, 2), 230, "ipairs_sum does not see a hash write")
h.eq(iter.next_sum(mutable, 2), 2260, "next_sum sees a hash write")
mutable[5] = 5
mutable["k1"] = 1
h.eq(iter.pairs_sum(mutable, 2), 60, "restoring the fixture restores pairs_sum")

-- JIT/interpreter parity at sizes large enough to be fully traced.
local big = iter.build(300, true)
local ipbig = iter.build(600, false)
h.eq(h.jit_consistent(iter.pairs_sum, "pairs_sum", big, 5),
  5 * 300 * 301, "pairs_sum 5 x 300: JIT result matches the interpreter")
h.eq(h.jit_consistent(iter.ipairs_sum, "ipairs_sum", ipbig, 5),
  5 * 600 * 601 / 2, "ipairs_sum 5 x 600: JIT result matches the interpreter")
h.eq(h.jit_consistent(iter.next_sum, "next_sum", big, 5),
  5 * 300 * 301, "next_sum 5 x 300: JIT result matches the interpreter")

-- All three loops must actually be compiled; otherwise the parity checks above
-- only exercised the interpreter.
h.assert_traced(function() return iter.pairs_sum(big, 2) end, "pairs_sum")
h.assert_traced(function() return iter.ipairs_sum(ipbig, 2) end, "ipairs_sum")
h.assert_traced(function() return iter.next_sum(big, 2) end, "next_sum")

h.done()
