-- FFI workloads shared by bench/ffi.lua and
-- test/regression/tests/test_ffi.lua.
--
-- Keeping the benchmark's exact loops here means the regression test exercises
-- the same code that bench/ffi.lua times (the sieve/quicksort/binary-search,
-- numeric, table, string and coroutine pattern from Phase 2/3). Both functions
-- are deterministic primitives:
--
--   * struct_sum writes x = i, y = i + 1 for i = 0..n-1 and sums all fields
--     over `rounds` passes, i.e. rounds * n^2 (two triangular sums plus n),
--   * memcpy_rounds fills a byte buffer with i % 251, copies it `rounds` times
--     with the C memcpy, then sums every 1024th byte.
--
-- The cdef lives here as well, so the test gets the same struct layout and the
-- same C symbol declaration as the benchmark.

local ffi = require("ffi")

ffi.cdef[[
typedef struct { double x, y; } bench_point;
void *memcpy(void *dst, const void *src, size_t n);
]]

local M = {}

function M.struct_sum(rounds, n)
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

function M.memcpy_rounds(rounds, size)
  local src = ffi.new("uint8_t[?]", size)
  local dst = ffi.new("uint8_t[?]", size)
  for i = 0, size - 1 do src[i] = i % 251 end
  for _ = 1, rounds do ffi.C.memcpy(dst, src, size) end
  local s = 0
  for i = 0, size - 1, 1024 do s = s + dst[i] end
  return s
end

return M
