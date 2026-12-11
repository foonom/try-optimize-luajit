-- Standard algorithm microbenchmarks: sieve, sort, matrix multiply and search.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local b = dofile(dir .. "/lib/bench.lua")

-- Sieve of Eratosthenes: its inner loop records as a clean trace. Shared with
-- test/regression so the benchmark's exact sieve is covered by parity tests.
local sieve = dofile(dir .. "/lib/sieve.lua")

-- Binary search whose query driver is one flat loop: the search step and the
-- query transition share a single loop, so the function never nests loops and
-- never aborts a root trace. Shared with test/regression so the benchmark's
-- exact search is covered by parity tests.
local binary_search = dofile(dir .. "/lib/binary_search.lua")

-- Sort/fib/matmul workloads. Shared with test/regression so the benchmark's
-- exact loops are covered by parity and closed-form tests.
local algorithms = dofile(dir .. "/lib/algorithms.lua")

b.run("algorithms/sieve", 216816, function() return sieve(3000000) end)
b.run("algorithms/quicksort", 106426113807872, function()
  return algorithms.sort_sum(100000)
end)
b.run("algorithms/fib", 25000000, function()
  return algorithms.fib_sum(1000000)
end)
b.run("algorithms/matmul", 5212, function() return algorithms.matmul(200) end)
b.run("algorithms/search", 59994, function() return binary_search.count(10000, 120000) end)
-- table.sort driven by an explicit Lua comparator: the one hot C->Lua callback
-- path the default-comparator sort above does not exercise.
b.run("algorithms/comparator_sort", 963484782, function()
  return algorithms.comparator_sort(12, 3000)
end)
