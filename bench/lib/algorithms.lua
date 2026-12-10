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
