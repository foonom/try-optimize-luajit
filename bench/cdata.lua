-- 64-bit cdata arithmetic microbenchmarks: int64 add/sub/mul with a
-- comparison, int64 division/remainder, and tonumber(cdata). These exercise
-- recff_cdata_arith (crec_arith_int64) and lj_crecord_tonumber, which the
-- 64-bit bit.* and FFI families never reach. The loops live in
-- bench/lib/cdata.lua so test/regression can exercise the benchmark's exact
-- code (see test/regression/tests/test_cdata.lua).
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local b = dofile(dir .. "/lib/bench.lua")
local cdata = dofile(dir .. "/lib/cdata.lua")

b.run("cdata/arith", 256467208000000, function() return cdata.arith_sum(1600, 20000) end)
b.run("cdata/divmod", 23497125644211, function() return cdata.divmod_sum(600, 10000) end)
b.run("cdata/tonumber", 38388128, function() return cdata.tonumber_sum(160, 20000) end)
