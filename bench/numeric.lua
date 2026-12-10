-- Numeric loop microbenchmarks: integer arithmetic, floating point and bit ops.
-- The loops live in bench/lib/numeric.lua so test/regression can exercise the
-- benchmark's exact code (see test/regression/tests/test_numeric.lua).
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local b = dofile(dir .. "/lib/bench.lua")
local numeric = dofile(dir .. "/lib/numeric.lua")

b.run("numeric/int_sum", 400000020000000, function() return numeric.int_sum(20000000) end)
b.run("numeric/float_mix", 125000011250000, function() return numeric.float_mix(20000000) end)
b.run("numeric/bit_mix", 377065184, function() return numeric.bit_mix(25000000) end)
