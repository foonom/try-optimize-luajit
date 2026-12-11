-- I/O library fast-function microbenchmarks: fp:write() over the recorder's
-- one-byte fputc special case and its fwrite fallback, and fp:flush() over the
-- fflush lowering. The loops live in bench/lib/io.lua so test/regression can
-- exercise the benchmark's exact code (see test/regression/tests/test_io.lua).
--
--   write -> 9 * rounds * n      (8 x 400000: one-byte + eight-byte write)
--   flush -> rounds * n          (12 x 600000)
--
-- Rounds stay below the hot-loop threshold and the work happens in the inner
-- loop, so each driver records its own root trace (the same sizing rule the
-- call and unpack workloads use).
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local b = dofile(dir .. "/lib/bench.lua")
local io_lib = dofile(dir .. "/lib/io.lua")

b.run("io/write", 28800000, function() return io_lib.write_sum(8, 400000) end)
b.run("io/flush", 7200000, function() return io_lib.flush_sum(12, 600000) end)
