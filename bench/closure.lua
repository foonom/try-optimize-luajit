-- Closure microbenchmarks: upvalue counter and a Lua-closure generic-for.
-- The loops and the table builder live in bench/lib/closure.lua so
-- test/regression can exercise the benchmark's exact code (see
-- test/regression/tests/test_closure.lua).
--
--   upvalue  -> rounds * n          (the counter reaches n once per round)
--   iterator -> rounds * m * (m+1)  (even values 2..2m, m = n // 2)
-- Both are closed forms, so the checksums are not magic numbers.
--
-- The upvalue driver is one flat loop so it records a single root loop trace.
-- The iterator driver keeps its rounds loop: the inner for-in records a root
-- loop trace with a side trace, and the outer loop stays below the hot-loop
-- threshold (the same sizing rule the iter and comparator workloads use).
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local b = dofile(dir .. "/lib/bench.lua")
local closure = dofile(dir .. "/lib/closure.lua")

b.run("closure/upvalue", 24000000, function()
  return closure.upvalue_sum(2000000, 12)
end)

do
  local t = closure.range(2400000)
  b.run("closure/iterator", 17280014400000, function()
    return closure.iterator_sum(t, 12)
  end)
end
