-- Standard algorithm microbenchmarks: sieve, sort, matrix multiply and search.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local b = dofile(dir .. "/lib/bench.lua")

-- Sieve of Eratosthenes: its inner loop records as a clean trace. Shared with
-- test/regression so the benchmark's exact sieve is covered by parity tests.
local sieve = dofile(dir .. "/lib/sieve.lua")

-- Single-loop three-way partition: records as a root trace instead of
-- aborting on nested scan loops. Shared with test/regression so the
-- benchmark's exact sort is covered by the parity tests.
local quicksort = dofile(dir .. "/lib/quicksort.lua")

local function sort_sum(n)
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

local function fib_sum(rounds)
  local s = 0
  for _ = 1, rounds do
    local a, c = 0, 1
    for _ = 1, 50 do a, c = c, a + c end
    s = (s + a) % 1000000000
  end
  return s
end

local function matmul(n)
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

-- Binary search whose query driver is one flat loop: the search step and the
-- query transition share a single loop, so the function never nests loops and
-- never aborts a root trace. Shared with test/regression so the benchmark's
-- exact search is covered by parity tests.
local binary_search = dofile(dir .. "/lib/binary_search.lua")

b.run("algorithms/sieve", 216816, function() return sieve(3000000) end)
b.run("algorithms/quicksort", 106426113807872, function() return sort_sum(100000) end)
b.run("algorithms/fib", 25000000, function() return fib_sum(1000000) end)
b.run("algorithms/matmul", 5212, function() return matmul(200) end)
b.run("algorithms/search", 59994, function() return binary_search.count(10000, 120000) end)
