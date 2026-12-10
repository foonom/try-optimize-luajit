-- Regression: the binary search used by bench/algorithms.lua must stay
-- correct on misses and on both range edges, and must produce identical
-- results when JIT compiled and when interpreted.
--
-- The shape matters too: `bench/lib/binary_search.lua` drives queries with a
-- tail-recursive helper so the search `while` loop records as a root trace
-- rather than aborting an enclosing `for` ("inner loop in root trace", see
-- BENCH_LOG.md, Phase 2 optimization 2).
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")
local bs = dofile(dir .. "/../../../bench/lib/binary_search.lua")

local N = 101
local t = {}
for i = 1, N do t[i] = i * 2 end

-- Exact lookups at both ends and in the middle.
h.eq(bs.search(t, 2, N), 1, "search finds the first element")
h.eq(bs.search(t, 2 * N, N), N, "search finds the last element")
h.eq(bs.search(t, 2 * 50, N), 50, "search finds a middle element")

-- Misses: below the range, above the range, and in a hole (odd value).
h.eq(bs.search(t, 0, N), nil, "search misses below the range")
h.eq(bs.search(t, 2 * N + 2, N), nil, "search misses above the range")
h.eq(bs.search(t, 7, N), nil, "search misses a value between elements")

-- Empty array and default upper bound (#t).
h.eq(bs.search({}, 1, 0), nil, "search handles an empty array")
h.eq(bs.search(t, 2), 1, "search defaults hi to #t")

-- The benchmark checksum is the number of successful lookups. Compare the
-- tail-recursive driver against a naive linear scan and against the
-- interpreter, then require that it is actually compiled.
local function naive_count(n, searches)
  local arr = {}
  for i = 1, n do arr[i] = i * 2 end
  local hits = 0
  for i = 1, searches do
    local want = (i * 7919) % (n * 2)
    for j = 1, n do
      if arr[j] == want then
        hits = hits + 1
        break
      end
    end
  end
  return hits
end

local n, searches = 257, 5000
local want_hits = naive_count(n, searches)
h.eq(bs.count(n, searches), want_hits, "search count matches a linear scan")
h.eq(h.jit_consistent(bs.count, "search count", n, searches), want_hits,
  "search count JIT result matches the reference count")

-- The benchmark's real workload must keep its checksum.
h.eq(bs.count(10000, 120000), 59994, "benchmark search checksum is unchanged")

h.assert_traced(function() return bs.count(2000, 5000) end, "search count")
h.assert_traced(function() return bs.search(t, 2 * 50, N) end, "search")

h.done()
