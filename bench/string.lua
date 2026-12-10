-- String microbenchmarks: concatenation, searching and formatting.
-- The loops live in bench/lib/string.lua so test/regression can exercise the
-- benchmark's exact code (see test/regression/tests/test_string.lua).
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local b = dofile(dir .. "/lib/bench.lua")
local str = dofile(dir .. "/lib/string.lua")

b.run("string/concat", 4735200, function() return str.concat_rounds(600, 1000) end)
b.run("string/find", 12000000, function() return str.find_rounds(2000) end)
b.run("string/format", 3866680, function() return str.format_rounds(200000) end)
