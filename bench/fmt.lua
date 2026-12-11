-- string.format conversion microbenchmarks: non-shortcut integer, string and
-- character conversions. The loops live in bench/lib/fmt.lua so
-- test/regression can exercise the benchmark's exact code (see
-- test/regression/tests/test_fmt.lua).
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local b = dofile(dir .. "/lib/bench.lua")
local fmtlib = dofile(dir .. "/lib/fmt.lua")

b.run("fmt/int", 4215240, function() return fmtlib.int_sum(12, 20000) end)
b.run("fmt/str", 18125000, function() return fmtlib.str_sum(25, 20000) end)
b.run("fmt/char", 133997300, function() return fmtlib.char_sum(50, 20000) end)
