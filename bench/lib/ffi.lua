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
--     last byte,
--   * copy_unroll copies 128 bytes (the recorder's 16-entry unroll limit) from
--     a byte pattern and sums the copied byte at i % 128,
--   * copy_str copies a 10-byte string literal with the implicit length, so the
--     NUL terminator is copied too; the destination is poisoned with 255
--     first, so a copy that dropped the NUL would add 255 at i % 11 == 10,
--   * copy_big copies 4096 bytes, past the unroll limit, so the recorder emits
--     one memcpy call plus a barrier, and sums dst[i % 4096],
--   * fill_unroll fills 128 bytes (again the unroll limit) with i % 253 + 1 and
--     reads a byte back,
--   * fill_big fills 4096 bytes (one memset call, past the unroll limit) and
--     reads a byte back,
--   * xof_sum calls ffi.sizeof, ffi.alignof, ffi.offsetof and ffi.sizeof again,
--     which the recorder folds to record-time constants,
--   * kind_sum calls ffi.istype/ffi.abi (folded to constants) and
--     ffi.sizeof(ffi.typeof(...)), where ffi.typeof emits the ctype cdata in
--     the trace and the sizeof folds back to a constant.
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

-- ffi.copy with a constant length inside the unroll limit: the recorder emits
-- 16 u64 loads and stores instead of a memcpy call. Byte k of the source is
-- 65 + (k % 26), so step i adds 65 + ((i % 128) % 26).
function M.copy_unroll(n)
  local src = ffi.new("uint8_t[128]")
  local dst = ffi.new("uint8_t[128]")
  for k = 0, 127 do src[k] = 65 + (k % 26) end
  local s = 0
  for i = 1, n do
    ffi.copy(dst, src, 128)
    s = s + dst[i % 128]
  end
  return s
end

-- ffi.copy with the implicit string length. "abcdefghij" is 10 bytes, so the
-- recorder passes #s + 1 and the NUL is copied as well: byte k of the
-- destination is 97 + k for k = 0..9 and 0 for k = 10. The destination starts
-- out as 255, so it is the copy (not the fresh allocation) that supplies the
-- zero at index 10 — a copy that dropped the NUL would sum 255 every 11 steps.
function M.copy_str(n)
  local dst = ffi.new("uint8_t[64]")
  ffi.fill(dst, 64, 255)
  local s = 0
  for i = 1, n do
    ffi.copy(dst, "abcdefghij")
    s = s + dst[i % 11]
  end
  return s
end

-- ffi.copy past the unroll limit: one memcpy call plus an alias barrier. Byte
-- k of the source is k % 251, so step i adds (i % 4096) % 251.
function M.copy_big(n)
  local src = ffi.new("uint8_t[4096]")
  local dst = ffi.new("uint8_t[4096]")
  for k = 0, 4095 do src[k] = k % 251 end
  local s = 0
  for i = 1, n do
    ffi.copy(dst, src, 4096)
    s = s + dst[i % 4096]
  end
  return s
end

-- ffi.fill with a constant length inside the unroll limit: the recorder emits
-- 16 u64 stores of a byte-spread fill value instead of a memset call. Every
-- destination byte is the fill value, so step i adds i % 253 + 1.
function M.fill_unroll(n)
  local dst = ffi.new("uint8_t[128]")
  local s = 0
  for i = 1, n do
    ffi.fill(dst, 128, i % 253 + 1)
    s = s + dst[i % 128]
  end
  return s
end

-- ffi.fill past the unroll limit: one memset call plus an alias barrier. Every
-- destination byte is the fill value, so step i adds i % 253 + 1.
function M.fill_big(n)
  local dst = ffi.new("uint8_t[4096]")
  local s = 0
  for i = 1, n do
    ffi.fill(dst, 4096, i % 253 + 1)
    s = s + dst[i % 4096]
  end
  return s
end

-- ffi.sizeof / ffi.alignof / ffi.offsetof: recff_ffi_xof resolves all three at
-- record time and emits no IR for the arguments, so every call is a constant
-- fold (LJ_POST_FIXCONST). bench_pair is { int32_t x, y } (size 8, alignment 4,
-- offsetof("y") = 4) and bench_point is { double x, y } (size 16), so one step
-- adds 8 + 4 + 4 + 16 = 32.
function M.xof_sum(rounds, n)
  local s = 0
  for _ = 1, rounds do
    for _ = 1, n do
      s = s + ffi.sizeof("bench_pair") + ffi.alignof("bench_pair") +
          ffi.offsetof("bench_pair", "y") + ffi.sizeof("bench_point")
    end
  end
  return s
end

-- ffi.istype / ffi.abi / ffi.typeof: a matching cdata is folded to true and a
-- non-cdata to false (LJ_POST_FIXBOOL), ffi.abi("bogus") is folded to false
-- behind an EQ guard on the ABI string, and ffi.typeof emits the ctype cdata
-- (IR_CNEWI) whose ffi.sizeof folds back to 8. One step therefore adds
-- 1 + 0 + 0 + 8 = 9. The two probe values stay reachable as M.kind_pair and
-- M.kind_tab so a test can change which branch fires.
M.kind_pair = ffi.new("bench_pair")
M.kind_tab = {}

function M.kind_sum(rounds, n)
  local s = 0
  for _ = 1, rounds do
    for _ = 1, n do
      local ok = ffi.istype("bench_pair", M.kind_pair)
      local no = ffi.istype("bench_pair", M.kind_tab)
      local ab = ffi.abi("bogus")
      local sz = ffi.sizeof(ffi.typeof(M.kind_pair))
      s = s + (ok and 1 or 0) + (no and 1 or 0) + (ab and 1 or 0) + sz
    end
  end
  return s
end

return M
