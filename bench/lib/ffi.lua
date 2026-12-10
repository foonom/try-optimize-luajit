-- FFI workloads shared by bench/ffi.lua and
-- test/regression/tests/test_ffi.lua.
--
-- Keeping the benchmark's exact loops here means the regression test exercises
-- the same code that bench/ffi.lua times (the sieve/quicksort/binary-search,
-- numeric, table, string and coroutine pattern from Phase 2/3). All functions
-- are deterministic primitives:
--
--   * struct_sum writes x = i, y = i + 1 for i = 0..n-1 and sums all fields
--     over `rounds` passes, i.e. rounds * n^2 (two triangular sums plus n),
--   * memcpy_rounds fills a byte buffer with i % 251, copies it `rounds` times
--     with the C memcpy, then sums every 1024th byte,
--   * cast_rounds allocates a byte buffer, casts it to int32_t * and runs
--     `rounds` read-modify-write passes over the typed pointer,
--   * alloc_rounds allocates a fresh struct with ffi.new on every step (the
--     per-call cdata allocation path, not an array element),
--   * string_rounds copies a 16-byte window out of a char buffer with
--     ffi.string (C buffer -> Lua string) and reads the window's first and
--     last byte.
--
-- The cdef lives here as well, so the test gets the same struct layout and the
-- same C symbol declaration as the benchmark.

local ffi = require("ffi")

ffi.cdef[[
typedef struct { double x, y; } bench_point;
typedef struct { int32_t x, y; } bench_pair;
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

-- ffi.cast + typed pointer indexing. The byte buffer is filled once through
-- the cast int32_t pointer, then every round advances every element by one
-- while summing the value read before the store. Round r (1-based) therefore
-- sums i + (r - 1) over i = 0..n-1, i.e. n(n-1)/2 + (r-1)n, so the total is
--   rounds * n(n-1)/2 + n * rounds(rounds-1)/2.
function M.cast_rounds(rounds, n)
  local buf = ffi.new("uint8_t[?]", n * 4)
  local ip = ffi.cast("int32_t *", buf)
  for i = 0, n - 1 do ip[i] = i end
  local s = 0
  for _ = 1, rounds do
    for i = 0, n - 1 do
      local v = ip[i]
      ip[i] = v + 1
      s = s + v
    end
  end
  return s
end

-- ffi.new per step: a fresh struct is allocated, both fields written and read
-- back. Step i contributes (i) + (i + 1), so the total is rounds * n * (n + 2).
function M.alloc_rounds(rounds, n)
  local s = 0
  for _ = 1, rounds do
    for i = 1, n do
      local q = ffi.new("bench_pair")
      q.x = i
      q.y = i + 1
      s = s + q.x + q.y
    end
  end
  return s
end

-- ffi.string: copy a 16-byte window starting at byte i % 16 out of a char
-- buffer whose byte k is 65 + (k % 26) (all values stay below 128), then add
-- the copied length and the window's first and last byte. With m = i % 16 one
-- step adds 16 + (65 + m) + (65 + ((m + 15) % 26)), i.e.
-- 146 + m + ((m + 15) % 26); the modulo matters because the window can run
-- past the 26-letter alphabet.
function M.string_rounds(rounds, n)
  local buf = ffi.new("char[?]", 64)
  for i = 0, 63 do buf[i] = 65 + (i % 26) end
  local s = 0
  for _ = 1, rounds do
    for i = 1, n do
      local t = ffi.string(buf + (i % 16), 16)
      s = s + #t + t:byte(1) + t:byte(-1)
    end
  end
  return s
end

return M
