-- 64 bit bit.* library microbenchmarks: n-ary/unary operations on int64 and
-- uint64 cdata, cross-half shifts and rotates, and cdata hex formatting.
-- The loops live in bench/lib/bit64.lua so test/regression can exercise the
-- benchmark's exact code (see test/regression/tests/test_bit64.lua).
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local b = dofile(dir .. "/lib/bench.lua")
local bit64 = dofile(dir .. "/lib/bit64.lua")

b.run("bit64/mix", 37664636827360, function() return bit64.mix_sum(5, 1000000) end)
b.run("bit64/shift", 144500031632188, function() return bit64.shift_sum(4, 1000000) end)
b.run("bit64/tohex", 22156836, function() return bit64.tohex_sum(2, 40000) end)
