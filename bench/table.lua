-- Table microbenchmarks: array access, hash access and object allocation.
-- The loops live in bench/lib/table.lua so test/regression can exercise the
-- benchmark's exact code (see test/regression/tests/test_table.lua).
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local b = dofile(dir .. "/lib/bench.lua")
local tab = dofile(dir .. "/lib/table.lua")

b.run("table/array_sum", 200010000000, function() return tab.array_sum(1000, 20000) end)
b.run("table/hash_sum", 800400000, function() return tab.hash_sum(400, 2000) end)
b.run("table/alloc_sum", 2000040000000, function() return tab.alloc_sum(200, 100000) end)
