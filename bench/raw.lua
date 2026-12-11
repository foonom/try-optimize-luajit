-- Raw table-access microbenchmarks: rawget/rawset (IR_ALOAD/IR_ASTORE through
-- lj_record_idx) and rawequal (a raw comparison through lj_record_objcmp), the
-- three base-library fast functions that bypass metamethods. See
-- bench/lib/raw.lua for the workloads.
--
-- The loops live in bench/lib/raw.lua so test/regression can exercise the
-- benchmark's exact code (see test/regression/tests/test_raw.lua).
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local b = dofile(dir .. "/lib/bench.lua")
local raw = dofile(dir .. "/lib/raw.lua")

b.run("raw/access", 156000000, function() return raw.access(40, 200000) end)
b.run("raw/equal", 1500000, function() return raw.equal(20, 100000) end)
