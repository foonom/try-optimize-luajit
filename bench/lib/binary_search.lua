-- Binary search shared by bench/algorithms.lua and the regression suite.
--
-- `search` is a plain ascending-array binary search. `count` is the benchmark
-- workload: it runs `searches` queries against the array 2, 4, ..., 2n.
--
-- `count` drives the queries from a single flat loop that interleaves the
-- search step and the query transition. That way the function contains exactly
-- one loop, so there is no enclosing loop that a nested one could abort with
-- "inner loop in root trace", and no tail-recursive transition either (which
-- could abort with "leaving loop in root trace"). See BENCH_LOG.md, Phase 2
-- optimization 2 and Phase 3.
local M = {}

-- Returns the index of `want` in the ascending sub-array t[1..n], or nil.
function M.search(t, want, n)
  local lo, hi = 1, n or #t
  while lo <= hi do
    local mid = (lo + hi) >> 1
    local v = t[mid]
    if v == want then return mid end
    if v < want then lo = mid + 1 else hi = mid - 1 end
  end
  return nil
end

-- One flat loop: `lo <= hi` selects the search step, otherwise the query
-- transition advances to the next lookup and resets the bounds. Keeping both
-- in a single loop means the function has exactly one loop to record, so the
-- two residual abort families of the tail-recursive driver disappear.
-- The lookup logic is a duplicate of M.search; test/regression/tests/
-- test_binary_search.lua cross-checks both against a linear scan.
function M.count(n, searches)
  local t = {}
  for j = 1, n do t[j] = j * 2 end

  local modulus = n * 2
  local i, hits = 1, 0
  local lo, hi = 1, n
  local want = (i * 7919) % modulus
  while i <= searches do
    if lo <= hi then
      local mid = (lo + hi) >> 1
      local v = t[mid]
      if v == want then
        hits = hits + 1
        i = i + 1
        lo, hi = 1, n
        want = (i * 7919) % modulus
      elseif v < want then
        lo = mid + 1
      else
        hi = mid - 1
      end
    else
      i = i + 1
      lo, hi = 1, n
      want = (i * 7919) % modulus
    end
  end
  return hits
end

return M
