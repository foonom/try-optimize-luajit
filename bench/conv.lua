-- Conversion fast-function microbenchmarks: tostring(number) (IR_TOSTR),
-- tonumber(string) (IR_STRTO) and tostring() over a string/boolean/nil/
-- __tostring-table probe, the remaining branches of the same recorder. See
-- bench/lib/conv.lua for the workloads.
--
-- The loops live in bench/lib/conv.lua so test/regression can exercise the
-- benchmark's exact code (see test/regression/tests/test_conv.lua).
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local b = dofile(dir .. "/lib/bench.lua")
local conv = dofile(dir .. "/lib/conv.lua")

b.run("conv/tostring", 1688895, function() return conv.tostring_sum(3, 100000) end)
b.run("conv/tonumber", 450001500000, function() return conv.tonumber_sum(2, 150000) end)
b.run("conv/tostring_kinds", 2012223, function() return conv.tostring_kinds(12, 40000) end)
