-- Metamethod / object-dispatch microbenchmarks: method calls through
-- `__index`, a multi-level prototype chain and `__add` arithmetic.
-- The loops live in bench/lib/oop.lua so test/regression can exercise the
-- benchmark's exact code (see test/regression/tests/test_oop.lua).
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local b = dofile(dir .. "/lib/bench.lua")
local oop = dofile(dir .. "/lib/oop.lua")

b.run("oop/method", 46080028800000, function() return oop.method_rounds(12, 1600000) end)
b.run("oop/chain", 60000000, function() return oop.chain_rounds(12, 500000) end)
b.run("oop/arith", 16800000, function() return oop.arith_rounds(12, 1400000) end)
