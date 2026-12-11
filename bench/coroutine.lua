-- Coroutine microbenchmarks: resume/yield and wrap overhead.
-- The loops live in bench/lib/coroutine.lua so test/regression can exercise the
-- benchmark's exact code (see test/regression/tests/test_coroutine.lua).
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local b = dofile(dir .. "/lib/bench.lua")
local co = dofile(dir .. "/lib/coroutine.lua")

b.run("coroutine/resume", 80000200000, function() return co.resume_sum(400000) end)
b.run("coroutine/wrap", 320000400000, function() return co.wrap_sum(800000) end)
