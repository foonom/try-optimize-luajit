-- FFI microbenchmarks: struct field access and C library calls.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local b = dofile(dir .. "/lib/bench.lua")
local ffi = require("ffi")

ffi.cdef[[
typedef struct { double x, y; } bench_point;
void *memcpy(void *dst, const void *src, size_t n);
]]

local function struct_sum(rounds, n)
  local p = ffi.new("bench_point[?]", n)
  local s = 0
  for _ = 1, rounds do
    for i = 0, n - 1 do
      p[i].x = i
      p[i].y = i + 1
    end
    for i = 0, n - 1 do s = s + p[i].x + p[i].y end
  end
  return s
end

local function memcpy_rounds(rounds, size)
  local src = ffi.new("uint8_t[?]", size)
  local dst = ffi.new("uint8_t[?]", size)
  for i = 0, size - 1 do src[i] = i % 251 end
  for _ = 1, rounds do ffi.C.memcpy(dst, src, size) end
  local s = 0
  for i = 0, size - 1, 1024 do s = s + dst[i] end
  return s
end

b.run("ffi/struct_sum", 1200000000000, function() return struct_sum(30, 200000) end)
b.run("ffi/memcpy", 120, function() return memcpy_rounds(500000, 4096) end)
