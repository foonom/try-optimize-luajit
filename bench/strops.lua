-- String case/order microbenchmarks: string.lower, string.upper and
-- string.reverse, i.e. the whole-string transformations that record as
-- IRCALL_lj_buf_putstr_{lower,upper,reverse} + IR_BUFSTR.
-- The loops live in bench/lib/strops.lua so test/regression can exercise the
-- benchmark's exact code (see test/regression/tests/test_strops.lua).
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local b = dofile(dir .. "/lib/bench.lua")
local strops = dofile(dir .. "/lib/strops.lua")

b.run("strops/lower", 275400000, function() return strops.lower_sum(3, 400000) end)
b.run("strops/upper", 198600000, function() return strops.upper_sum(3, 400000) end)
b.run("strops/reverse", 232800000, function() return strops.reverse_sum(3, 400000) end)
