-- Regression: the sort/fib/matmul workloads used by bench/algorithms.lua must
-- keep their results against independent references and must produce identical
-- results when JIT compiled and when interpreted.
--
-- The workloads live in bench/lib/algorithms.lua so this test checks the
-- benchmark's exact code (same pattern as the sieve/quicksort/binary-search and
-- numeric/table/string/coroutine/ffi families). Small sizes are used here; the
-- benchmark checksums themselves are also pinned by test/bench_suite.lua.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")
local algorithms = dofile(dir .. "/../../../bench/lib/algorithms.lua")

-- sort_sum: the quicksort only permutes the array, so the checksum equals the
-- sum of the pseudo-random sequence. That is an independent model of the
-- result: a sort that drops, duplicates or truncates elements changes it.
local function lcg_sum(n)
  local x, s = 12345, 0
  for _ = 1, n do
    x = (x * 1103515245 + 12345) % 2147483648
    s = s + x
  end
  return s
end

h.eq(algorithms.sort_sum(0), 0, "sort_sum of 0 is the empty sum")
h.eq(algorithms.sort_sum(1), 1406932606, "sort_sum of 1 is the first LCG value")
h.eq(algorithms.sort_sum(2), 2061516414, "sort_sum of 2 is the first two LCG values")
h.eq(algorithms.sort_sum(3), 3419764350, "sort_sum of 3 is the first three LCG values")

local sort_mismatches = 0
for n = 0, 200 do
  if algorithms.sort_sum(n) ~= lcg_sum(n) then
    sort_mismatches = sort_mismatches + 1
  end
end
h.eq(sort_mismatches, 0,
  "sort_sum matches the LCG sum for every n up to 200")
h.eq(algorithms.sort_sum(10000), lcg_sum(10000),
  "sort_sum matches the LCG sum at n = 10000")

-- fib_sum: the inner loop runs the Fibonacci recurrence 50 times from (0, 1),
-- ending on F(50). The accumulator is reduced mod 1e9 each round, so `rounds`
-- rounds give (rounds * F(50)) % 1e9.
local a, c = 0, 1
for _ = 1, 50 do a, c = c, a + c end
h.eq(a, 12586269025, "fib_sum's inner loop ends on F(50)")
h.eq(c, 20365011074, "and leaves F(51) in the second slot")

h.eq(algorithms.fib_sum(0), 0, "fib_sum of 0 rounds is 0")
h.eq(algorithms.fib_sum(1), 586269025, "fib_sum of 1 round is F(50) mod 1e9")

local fib_mismatches = 0
for rounds = 0, 100 do
  if algorithms.fib_sum(rounds) ~= (rounds * a) % 1000000000 then
    fib_mismatches = fib_mismatches + 1
  end
end
h.eq(fib_mismatches, 0,
  "fib_sum matches (rounds * F(50)) % 1e9 for every rounds up to 100")

-- comparator_sort: table.sort with an explicit Lua comparator, checksummed as
-- the position-weighted sum of the sorted array, reduced mod 1e9+7 per round.
-- The reference below sorts the same LCG values with the *default* comparator
-- (a different comparison path from the workload, and a different code path in
-- table.sort), and separately with an insertion sort for small n so the order
-- is checked without relying on table.sort at all.
local COMP_MOD = 1000000007

local function lcg_values(n)
  local t = {}
  local x = 12345
  for i = 1, n do
    x = (x * 1103515245 + 12345) % 2147483648
    t[i] = x
  end
  return t
end

local function weighted_sum(t)
  local w = 0
  for i = 1, #t do w = w + i * t[i] end
  return w
end

local function comparator_reference(rounds, n)
  local ref = lcg_values(n)
  table.sort(ref)
  local w = weighted_sum(ref)
  local s = 0
  for _ = 1, rounds do s = (s + w) % COMP_MOD end
  return s
end

-- Independent order check for small n: insertion sort, no table.sort involved.
local function insertion_sorted(t)
  local out = {}
  for i = 1, #t do
    local v = t[i]
    local j = i - 1
    while j >= 1 and out[j] > v do
      out[j + 1] = out[j]
      j = j - 1
    end
    out[j + 1] = v
  end
  return out
end

h.eq(algorithms.comparator_sort(0, 5), 0,
  "comparator_sort with no rounds is 0")
h.eq(algorithms.comparator_sort(1, 0), 0,
  "comparator_sort of an empty array is 0")
h.eq(algorithms.comparator_sort(1, 1), 1406932606 % COMP_MOD,
  "comparator_sort of one element keeps the LCG value")
h.eq(algorithms.comparator_sort(1, 2), (654583808 + 2 * 1406932606) % COMP_MOD,
  "comparator_sort of two elements orders them ascending")

local comparator_bad = 0
for rounds = 0, 5 do
  for n = 0, 80 do
    if algorithms.comparator_sort(rounds, n) ~= comparator_reference(rounds, n) then
      comparator_bad = comparator_bad + 1
    end
  end
end
h.eq(comparator_bad, 0,
  "comparator_sort matches the default-comparator reference on a 0..5 x 0..80 grid")

-- The insertion-sort model proves the array really comes back ascending, not
-- just that two table.sort calls agree with each other.
local order_bad = 0
for n = 0, 200 do
  local expected = weighted_sum(insertion_sorted(lcg_values(n)))
  local got = algorithms.comparator_sort(1, n)
  if got ~= expected % COMP_MOD then order_bad = order_bad + 1 end
end
h.eq(order_bad, 0,
  "comparator_sort's order matches an insertion sort for every n up to 200")

-- JIT/interpreter parity at a size large enough to be fully traced, on a
-- workload small enough for 31 calls.
h.eq(h.jit_consistent(algorithms.comparator_sort, "comparator_sort", 5, 300),
  comparator_reference(5, 300),
  "comparator_sort 5 x 300: JIT result matches the interpreter")
h.assert_traced(function() return algorithms.comparator_sort(5, 300) end,
  "comparator_sort")

-- matmul: a[i][j] = (i + j) % 7 and the result returns c[1][1] + c[n][n].
-- The reference sums over k with k as the outer loop, i.e. the transpose of
-- the benchmark's loop order, so it is an independent evaluation.
local function matmul_ref_element(i, j, n)
  local s = 0
  for k = 1, n do s = s + ((i + k) % 7) * ((k + j) % 7) end
  return s
end

local function matmul_ref(n)
  return matmul_ref_element(1, 1, n) + matmul_ref_element(n, n, n)
end

h.eq(algorithms.matmul(1), 8, "matmul of a 1x1 matrix squares a[1][1] twice")
local matmul_mismatches = 0
for n = 1, 40 do
  if algorithms.matmul(n) ~= matmul_ref(n) then
    matmul_mismatches = matmul_mismatches + 1
  end
end
h.eq(matmul_mismatches, 0, "matmul matches the transposed reference for n up to 40")
h.eq(algorithms.matmul(200), 5212, "benchmark matmul checksum is unchanged")

-- JIT/interpreter parity at sizes large enough to be fully traced, with the
-- expected values supplied from the models above so a parity pass cannot hide
-- a wrong result.
h.eq(h.jit_consistent(algorithms.sort_sum, "sort_sum", 20000), lcg_sum(20000),
  "sort_sum of 20000: JIT result matches the interpreter")
h.eq(h.jit_consistent(algorithms.fib_sum, "fib_sum", 20000),
  (20000 * a) % 1000000000,
  "fib_sum of 20000: JIT result matches the interpreter")
h.eq(h.jit_consistent(algorithms.matmul, "matmul", 60), matmul_ref(60),
  "matmul of 60: JIT result matches the interpreter")

-- Pinned full-size benchmark checksums (also asserted by test_bench_suite.lua
-- through the BENCH output).
h.eq(algorithms.sort_sum(100000), 106426113807872,
  "benchmark sort_sum checksum is unchanged")
h.eq(algorithms.fib_sum(1000000), 25000000,
  "benchmark fib_sum checksum is unchanged")

-- All three workloads must actually be compiled; otherwise the parity checks
-- above only exercised the interpreter.
h.assert_traced(function() return algorithms.sort_sum(20000) end, "sort_sum")
h.assert_traced(function() return algorithms.fib_sum(20000) end, "fib_sum")
h.assert_traced(function() return algorithms.matmul(60) end, "matmul")

h.done()
