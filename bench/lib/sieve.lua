-- Sieve of Eratosthenes used by bench/algorithms.lua and guarded by
-- test/regression/tests/test_sieve.lua.
--
-- The inner `for j = i * i, n, i do composite[j] = true end` loop is recorded
-- cleanly: its bound is loop-invariant and the body has no data-dependent
-- branch, so the recorder emits a single trace with no aborts (see the Phase 2
-- audit in BENCH_LOG.md). Keep the shape simple; regression tests pin the
-- prime counts, the benchmark checksum and JIT/interpreter parity.

local function sieve(n)
  local composite = {}
  local count = 0
  for i = 2, n do
    if not composite[i] then
      count = count + 1
      for j = i * i, n, i do composite[j] = true end
    end
  end
  return count
end

return sieve
