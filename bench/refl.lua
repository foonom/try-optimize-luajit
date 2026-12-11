-- Base-library reflection microbenchmarks: type() (recff_type, a constant
-- fold keyed by the argument's IR type), getmetatable() (recff_getmetatable, a
-- metatable field load plus the __metatable guard), setmetatable()
-- (recff_setmetatable, a metatable field store plus the write barrier),
-- debug.getmetatable() (recff_debug_getmetatable, the raw metatable field load
-- that bypasses __metatable protection) and getfenv() (recff_getfenv, the
-- thread-environment reference and environment field load for the one
-- supported form, getfenv(0)). See bench/lib/refl.lua for the workloads.
--
-- The loops live in bench/lib/refl.lua so test/regression can exercise the
-- benchmark's exact code (see test/regression/tests/test_refl.lua).
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local b = dofile(dir .. "/lib/bench.lua")
local refl = dofile(dir .. "/lib/refl.lua")

b.run("refl/type", 12000000, function() return refl.type_sum(10, 400000) end)
b.run("refl/getmetatable", 70000000, function() return refl.mt_sum(10, 1000000) end)
b.run("refl/setmetatable", 72000042000000, function() return refl.setmt_sum(12, 1000000) end)
b.run("refl/debug_getmetatable", 21000000, function() return refl.dbgmt_sum(4, 1000000) end)
b.run("refl/getfenv", 10000110000000, function() return refl.getfenv_sum(20, 1000000) end)
