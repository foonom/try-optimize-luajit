-- Call-boundary microbenchmarks: vararg forwarding, protected calls, the
-- assert pass-through, xpcall and tail calls. The loops live in
-- bench/lib/call.lua so test/regression can exercise the benchmark's exact
-- code (see test/regression/tests/test_call.lua).
--
--   vararg_sum -> rounds * 3 * n * (n + 5) / 2
--   pcall_sum  -> rounds * n * (n + 1)
--   assert_sum -> rounds * 3 * n * (n + 3) / 2
--   xpcall_sum -> rounds * (28*(n//8) + (n%8)*((n%8)+1)/2)
--   tail_sum   -> rounds * n * (n + 1) / 2
--
-- Rounds stay below the hot-loop threshold and the work happens in the inner
-- loop, so each driver records its own root trace (the same sizing rule the
-- comparator and iteration workloads use).
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local b = dofile(dir .. "/lib/bench.lua")
local call = dofile(dir .. "/lib/call.lua")

b.run("call/vararg", 46080144000000, function() return call.vararg_sum(12, 1600000) end)
b.run("call/pcall", 23520016800000, function() return call.pcall_sum(12, 1400000) end)
b.run("call/assert", 6480032400000, function() return call.assert_sum(12, 600000) end)
b.run("call/xpcall", 84000000, function() return call.xpcall_sum(12, 2000000) end)
b.run("call/tailcall", 8640007200000, function() return call.tail_sum(12, 1200000) end)
