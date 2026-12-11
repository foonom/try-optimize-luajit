-- FFI microbenchmarks: struct field access, C library calls, pointer casts,
-- per-step cdata allocation, C-buffer -> Lua-string copies, the optimized
-- ffi.copy/ffi.fill memory moves and the ffi.sizeof/alignof/offsetof,
-- ffi.istype/abi and ffi.typeof recorders.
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
b.run("ffi/copy", 386562440, function() return ffi_bench.copy_unroll(5000000) end)
b.run("ffi/copy_str", 461363675, function() return ffi_bench.copy_str(5000000) end)
b.run("ffi/copy_big", 49330201, function() return ffi_bench.copy_big(400000) end)
b.run("ffi/fill", 571492261, function() return ffi_bench.fill_unroll(4500000) end)
b.run("ffi/fill_big", 50799146, function() return ffi_bench.fill_big(400000) end)
b.run("ffi/xof", 192000000, function() return ffi_bench.xof_sum(300, 20000) end)
b.run("ffi/typeof", 54000000, function() return ffi_bench.kind_sum(300, 20000) end)
