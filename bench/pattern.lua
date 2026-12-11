-- String pattern-matching microbenchmarks: gsub, gmatch and match.
-- The loops live in bench/lib/pattern.lua so test/regression can exercise the
-- benchmark's exact code (see test/regression/tests/test_pattern.lua).
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local b = dofile(dir .. "/lib/bench.lua")
local pat = dofile(dir .. "/lib/pattern.lua")

b.run("pattern/gsub", 1011850, function() return pat.gsub_rounds(350, 500) end)
b.run("pattern/gmatch", 1200000, function() return pat.gmatch_rounds(1500, 40) end)
b.run("pattern/match", 432700, function() return pat.match_rounds(25, 2000) end)
