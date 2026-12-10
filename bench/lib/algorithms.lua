-- Remaining algorithms.lua workloads: sort checksum, Fibonacci sum and matrix
-- multiply. Shared with test/regression so the benchmark's exact code is
-- covered by parity and closed-form tests, following the sieve/quicksort and
-- binary-search pattern.
local src = debug.getinfo(1, "S").source:match("^@(.*)$") or "algorithms.lua"
local here = src:match("^(.*)[/\\]") or "."
local quicksort = dofile(here .. "/quicksort.lua")

local M = {}

-- Builds a pseudo-random array, sorts it in place and sums it. Sorting does
-- not change the sum, so the checksum is also an independent LCG-sum model.
function M.sort_sum(n)
  local t = {}
  local x = 12345
  for i = 1, n do
    x = (x * 1103515245 + 12345) % 2147483648
    t[i] = x
  end
  quicksort(t, 1, n)
  local s = 0
  for i = 1, n do s = s + t[i] end
  return s
end

-- Explicit Lua comparator. table.sort calls it from C, which is the hot
-- C->Lua callback path that sort_sum (default comparator) does not cover.
local function ascending(a, b) return a < b end

-- Sorts a fresh pseudo-random array with the Lua comparator and returns the
-- order-weighted sum of every sorted array, reduced mod 1e9+7 per round.
--
-- The weight is the position i, so unlike sort_sum's plain sum the checksum
-- depends on the sorted order: a comparator that reverses, drops or duplicates
-- elements changes it. One round's weight sum is ~6.5e15 at n = 3000, below
-- 2^53, so it accumulates exactly in a double; the per-round reduction then
-- keeps the running total bounded no matter how many rounds are asked for.
--
-- The benchmark sizes this so the build and weight loops get hot on the first
-- round and record as their own root traces, with table.sort's C->Lua callback
-- stitched into the surrounding trace. With a tiny n and many rounds the
-- rounds loop becomes the hot trace instead and aborts at the inner loops, so
-- the health gate only pins the benchmark configuration.
function M.comparator_sort(rounds, n)
  local s = 0
  for _ = 1, rounds do
    local t = {}
    local x = 12345
    for i = 1, n do
      x = (x * 1103515245 + 12345) % 2147483648
      t[i] = x
    end
    table.sort(t, ascending)
    local w = 0
    for i = 1, n do w = w + i * t[i] end
    s = (s + w) % 1000000007
  end
  return s
end

-- Iterates the Fibonacci recurrence 50 times from (0, 1), so it ends on
-- F(50) = 12586269025, then accumulates that value mod 1e9 per round.
function M.fib_sum(rounds)
  local s = 0
  for _ = 1, rounds do
    local a, c = 0, 1
    for _ = 1, 50 do a, c = c, a + c end
    s = (s + a) % 1000000000
  end
  return s
end

-- c = a*a with a[i][j] = (i + j) % 7; returns the top-left plus the
-- bottom-right element.
function M.matmul(n)
  local a, c = {}, {}
  for i = 1, n do
    a[i], c[i] = {}, {}
    for j = 1, n do a[i][j] = (i + j) % 7 end
  end
  for i = 1, n do
    for j = 1, n do
      local s = 0
      for k = 1, n do s = s + a[i][k] * a[k][j] end
      c[i][j] = s
    end
  end
  return c[1][1] + c[n][n]
end

return M
