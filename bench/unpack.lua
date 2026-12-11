-- unpack() microbenchmarks: default bounds with the results spread into a
-- call, and an explicit constant window read into locals. The loops live in
-- bench/lib/unpack.lua so test/regression can exercise the benchmark's exact
-- code (see test/regression/tests/test_unpack.lua).
--
--   spread -> rounds * n * (n + 19) / 2        (12 x 500000)
--   window -> rounds * n * (n + 261) / 2      (12 x 700000)
--
-- Rounds stay below the hot-loop threshold and the work happens in the inner
-- loop, so each driver records its own root trace (the same sizing rule the
-- call and iteration workloads use).
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local b = dofile(dir .. "/lib/bench.lua")
local unpack = dofile(dir .. "/lib/unpack.lua")

b.run("unpack/spread", 1500057000000, function() return unpack.spread(12, 500000) end)
b.run("unpack/window", 2941096200000, function() return unpack.window(12, 700000) end)
