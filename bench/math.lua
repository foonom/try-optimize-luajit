-- Math fast-function microbenchmarks: rounding (floor/ceil), clamping
-- (three-argument min/max), abs + sqrt, constant-base power, scaling and the
-- seeded PRNG in a loop.
-- The loops live in bench/lib/math.lua so test/regression can exercise the
-- benchmark's exact code (see test/regression/tests/test_math.lua).
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local b = dofile(dir .. "/lib/bench.lua")
local m = dofile(dir .. "/lib/math.lua")

b.run("math/round", 96000008000000, function() return m.round_sum(80, 200000) end)
b.run("math/clamp", 604800000, function() return m.clamp_sum(30, 200000) end)
b.run("math/sqrt", 5329332000, function() return m.sqrt_sum(8, 1000) end)
b.run("math/pow", 104857500000, function() return m.pow_sum(20, 100000) end)
b.run("math/ldexp", 920700000, function() return m.ldexp_sum(60, 100000) end)
b.run("math/random", 2001687077, function() return m.random_sum(40, 100000) end)
