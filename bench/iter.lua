-- Table-iteration microbenchmarks: pairs, ipairs and next.
-- The loops and the table builder live in bench/lib/iter.lua so
-- test/regression can exercise the benchmark's exact code (see
-- test/regression/tests/test_iter.lua).
--
-- Each table mixes an array part t[i] = i with (for pairs/next) a
-- string-keyed hash part t["k"..i] = i, so every driver sums known values:
--   pairs  -> rounds * n * (n + 1)      (array sum + hash sum, both n(n+1)/2)
--   ipairs -> rounds * n * (n + 1) / 2  (array part only)
--   next   -> rounds * n * (n + 1)      (whole table, one builtin call at a time)
-- The ipairs array is larger because that iterator is much cheaper per element.
-- Rounds stay below the hot-loop threshold, so each inner loop records its own
-- root trace (the same sizing rule the comparator workload uses).
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local b = dofile(dir .. "/lib/bench.lua")
local iter = dofile(dir .. "/lib/iter.lua")

do
  local t = iter.build(200000, true)
  b.run("iter/pairs", 400002000000, function() return iter.pairs_sum(t, 10) end)
end

do
  local t = iter.build(1000000, false)
  b.run("iter/ipairs", 12500012500000, function() return iter.ipairs_sum(t, 25) end)
end

do
  local t = iter.build(80000, true)
  b.run("iter/next", 64000800000, function() return iter.next_sum(t, 10) end)
end
