-- FFI microbenchmarks: struct field access and C library calls.
-- The loops and the ffi.cdef live in bench/lib/ffi.lua so test/regression can
-- exercise the benchmark's exact code (see test/regression/tests/test_ffi.lua).
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local b = dofile(dir .. "/lib/bench.lua")
local ffi_bench = dofile(dir .. "/lib/ffi.lua")

b.run("ffi/struct_sum", 1200000000000, function() return ffi_bench.struct_sum(30, 200000) end)
b.run("ffi/memcpy", 120, function() return ffi_bench.memcpy_rounds(500000, 4096) end)
