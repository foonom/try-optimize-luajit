-- String fast-function microbenchmarks: string.byte, string.char, string.sub
-- and string.rep, the string library calls the recorder lowers to IR instead
-- of a C call. See bench/lib/strfast.lua for the workloads.
--
-- The loops live in bench/lib/strfast.lua so test/regression can exercise the
-- benchmark's exact code (see test/regression/tests/test_strfast.lua).
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local b = dofile(dir .. "/lib/bench.lua")
local sf = dofile(dir .. "/lib/strfast.lua")

b.run("strfast/byte", 2970000000, function() return sf.byte_sum(30, 200000) end)
b.run("strfast/char", 253499944, function() return sf.char_sum(4, 250000) end)
b.run("strfast/sub", 311999980, function() return sf.sub_sum(2, 300000) end)
b.run("strfast/rep", 20400000, function() return sf.rep_sum(12, 100000) end)
