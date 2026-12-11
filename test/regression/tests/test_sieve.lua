-- Regression: the sieve used by bench/algorithms.lua must keep its prime
-- counts, must agree with an independent trial-division reference, and must
-- produce identical results when JIT compiled and when interpreted.
--
-- The shape matters too: `bench/lib/sieve.lua` keeps the inner
-- `for j = i * i, n, i` loop free of data-dependent branches so it records as
-- a clean trace instead of aborting (see the Phase 2 audit in BENCH_LOG.md).
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")
local sieve = dofile(dir .. "/../../../bench/lib/sieve.lua")

-- Known values of pi(n) for the small ranges that exercise the loop bounds.
h.eq(sieve(0), 0, "sieve of 0 has no primes")
h.eq(sieve(1), 0, "sieve of 1 has no primes")
h.eq(sieve(2), 1, "sieve of 2 finds one prime")
h.eq(sieve(3), 2, "sieve of 3 finds {2, 3}")
h.eq(sieve(4), 2, "sieve of 4 excludes the first composite")
h.eq(sieve(10), 4, "sieve of 10 finds four primes")
h.eq(sieve(100), 25, "sieve of 100 finds 25 primes")
h.eq(sieve(1000), 168, "sieve of 1000 finds 168 primes")
h.eq(sieve(10000), 1229, "sieve of 10000 finds 1229 primes")

-- Independent reference: trial division. This catches a wrongly pinned
-- constant above as well as a sieve that marks the wrong multiples.
local function naive_count(n)
  local count = 0
  for i = 2, n do
    local is_prime = true
    for d = 2, i - 1 do
      if i % d == 0 then
        is_prime = false
        break
      end
    end
    if is_prime then count = count + 1 end
  end
  return count
end

local mismatches = 0
for n = 0, 400 do
  if sieve(n) ~= naive_count(n) then mismatches = mismatches + 1 end
end
h.eq(mismatches, 0, "sieve matches trial division for every n up to 400")

-- JIT/interpreter parity for a range large enough to be fully traced.
h.eq(h.jit_consistent(sieve, "sieve", 50000), 5133,
  "sieve of 50000: JIT result matches the reference count")

-- The benchmark's real workload must keep its checksum.
h.eq(sieve(3000000), 216816, "benchmark sieve checksum is unchanged")

-- Make sure the inner marking loop is actually compiled, otherwise the parity
-- check above would silently only exercise the interpreter.
h.assert_traced(function() return sieve(20000) end, "sieve")

h.done()
