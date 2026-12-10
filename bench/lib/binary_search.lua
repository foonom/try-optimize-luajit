-- Binary search shared by bench/algorithms.lua and the regression suite.
--
-- `search` is a plain ascending-array binary search. `count` is the benchmark
-- workload: it runs `searches` queries against the array 2, 4, ..., 2n.
--
-- `count` drives the queries with a tail-recursive helper and keeps the search
-- `while` loop inline in that helper. That way the search loop is the only loop
-- in the traced function and records as a root trace, instead of aborting a
-- driver `for` loop with "inner loop in root trace" (BENCH_LOG.md, Phase 2
-- optimization 2).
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

-- The search loop is deliberately inlined here (instead of calling M.search)
-- so no function-call boundary encloses it: the recorder then starts the root
-- trace at this loop. The duplicate of the lookup logic is exercised against
-- M.search by test/regression/tests/test_binary_search.lua.
local function search_queries(t, i, searches, modulus, n, hits)
  if i > searches then return hits end
  local want = (i * 7919) % modulus
  local lo, hi = 1, n
  while lo <= hi do
    local mid = (lo + hi) >> 1
    local v = t[mid]
    if v == want then
      return search_queries(t, i + 1, searches, modulus, n, hits + 1)
    elseif v < want then
      lo = mid + 1
    else
      hi = mid - 1
    end
  end
  return search_queries(t, i + 1, searches, modulus, n, hits)
end

-- Benchmark workload: `searches` queries against 2, 4, ..., 2n.
function M.count(n, searches)
  local t = {}
  for i = 1, n do t[i] = i * 2 end
  return search_queries(t, 1, searches, n * 2, n, 0)
end

return M
