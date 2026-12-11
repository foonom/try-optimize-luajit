-- Bit library fast-function microbenchmarks: n-ary band/bor/bxor plus bnot,
-- variable shifts and rotates, and tobit/bswap/tohex in a loop.
-- The loops live in bench/lib/bit.lua so test/regression can exercise the
-- benchmark's exact code (see test/regression/tests/test_bit.lua).
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local b = dofile(dir .. "/lib/bench.lua")
local bitlib = dofile(dir .. "/lib/bit.lua")

b.run("bit/mix", 343364547264, function() return bitlib.mix_sum(4, 5500000) end)
b.run("bit/shift", 126242226395, function() return bitlib.shift_sum(4, 1400000) end)
b.run("bit/hex", 54308910816, function() return bitlib.hex_sum(2, 150000) end)
