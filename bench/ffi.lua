-- FFI microbenchmarks: struct field access, C library calls, pointer casts,
-- per-step cdata allocation and C-buffer -> Lua-string copies.
-- The loops and the ffi.cdef live in bench/lib/ffi.lua so test/regression can
-- exercise the benchmark's exact code (see test/regression/tests/test_ffi.lua).
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local b = dofile(dir .. "/lib/bench.lua")
local ffi_bench = dofile(dir .. "/lib/ffi.lua")

b.run("ffi/struct_sum", 1200000000000, function() return ffi_bench.struct_sum(30, 200000) end)
b.run("ffi/memcpy", 120, function() return ffi_bench.memcpy_rounds(500000, 4096) end)
b.run("ffi/cast", 2000980000000, function() return ffi_bench.cast_rounds(100, 200000) end)
b.run("ffi/alloc", 2400024000000, function() return ffi_bench.alloc_rounds(60, 200000) end)
b.run("ffi/string", 335750000, function() return ffi_bench.string_rounds(20, 100000) end)
