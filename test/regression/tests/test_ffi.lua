-- Regression: the FFI workloads used by bench/ffi.lua must keep their results
-- against independent references and must produce identical results when JIT
-- compiled and when interpreted.
--
-- The functions and the ffi.cdef live in bench/lib/ffi.lua so this test
-- exercises the benchmark's exact code, struct layout and C declaration. Small
-- sizes are used here; the benchmark checksums themselves are pinned by
-- test/bench_suite.lua.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")
local ffi_bench = dofile(dir .. "/../../../bench/lib/ffi.lua")

-- struct_sum writes x = i and y = i + 1 for i = 0..n-1 and sums both fields
-- over every round. Per round that is 2 * n(n - 1) / 2 + n = n^2.
local function struct_sum_ref(rounds, n)
  return rounds * n * n
end

-- memcpy_rounds copies a src buffer filled with i % 251 into a zeroed dst
-- buffer, then sums dst at every 1024th byte. With rounds = 0 nothing is
-- copied, so the sum is 0 (the fresh ffi.new buffer is zero-filled); with
-- rounds >= 1 the copies preserve the pattern, so the sum is the stepped
-- source sum above. The result must not depend on the number of copies.
local function memcpy_ref(rounds, size)
  if rounds == 0 then return 0 end
  local s = 0
  for i = 0, size - 1, 1024 do s = s + i % 251 end
  return s
end

-- Pinned small values, including the zero-round and zero-element edges.
h.eq(ffi_bench.struct_sum(0, 10), 0, "struct_sum with no rounds is 0")
h.eq(ffi_bench.struct_sum(1, 0), 0, "struct_sum with no elements is 0")
h.eq(ffi_bench.struct_sum(1, 1), 1, "struct_sum of one point is 1")
h.eq(ffi_bench.struct_sum(1, 10), 100, "struct_sum of ten points is 100")
h.eq(ffi_bench.struct_sum(2, 3), 18, "struct_sum of three points, two rounds, is 18")
h.eq(ffi_bench.struct_sum(3, 100), 30000, "struct_sum of 100 points, three rounds, is 30000")
h.eq(ffi_bench.struct_sum(30, 200), 1200000, "struct_sum of 200 points, 30 rounds, is 1200000")

h.eq(ffi_bench.memcpy_rounds(0, 4096), 0,
  "memcpy_rounds with no copies leaves the zeroed buffer: 0")
h.eq(ffi_bench.memcpy_rounds(1, 0), 0, "memcpy_rounds of an empty buffer is 0")
h.eq(ffi_bench.memcpy_rounds(1, 1), 0, "memcpy_rounds of one zero byte is 0")
h.eq(ffi_bench.memcpy_rounds(1, 1024), 0, "memcpy_rounds samples only byte 0 below 1025")
h.eq(ffi_bench.memcpy_rounds(1, 1025), 20, "memcpy_rounds of 1025 bytes samples byte 1024 = 20")
h.eq(ffi_bench.memcpy_rounds(1, 4096), 120, "memcpy_rounds of 4096 bytes is 120")
h.eq(ffi_bench.memcpy_rounds(2, 4096), 120, "memcpy_rounds is independent of the copy count")
h.eq(ffi_bench.memcpy_rounds(1, 10000), 900, "memcpy_rounds of 10000 bytes is 900")

-- Cross-check whole grids against the models above instead of another copy of
-- the loops. rounds * n^2 stays far below 2^53, and the byte sums are small
-- integers, so every comparison is exact.
local grid = { 0, 1, 1024, 1025, 2048, 4096, 8192, 10000 }
local struct_mismatches, memcpy_mismatches = 0, 0
for rounds = 0, 5 do
  for n = 0, 100 do
    if ffi_bench.struct_sum(rounds, n) ~= struct_sum_ref(rounds, n) then
      struct_mismatches = struct_mismatches + 1
    end
  end
  for _, size in ipairs(grid) do
    if ffi_bench.memcpy_rounds(rounds, size) ~= memcpy_ref(rounds, size) then
      memcpy_mismatches = memcpy_mismatches + 1
    end
  end
end
h.eq(struct_mismatches, 0,
  "struct_sum matches rounds * n^2 for every rounds = 0..5, n = 0..100")
h.eq(memcpy_mismatches, 0,
  "memcpy_rounds matches the stepped src sum for every rounds = 0..5 and grid size")

-- Every nonzero copy count must preserve the buffer, so the checksum may not
-- drift with rounding or partial copies.
local copy_mismatches = 0
for rounds = 1, 5 do
  if ffi_bench.memcpy_rounds(rounds, 4096) ~= 120 then
    copy_mismatches = copy_mismatches + 1
  end
end
h.eq(copy_mismatches, 0, "memcpy_rounds keeps the 4096-byte checksum at 120 for 1..5 copies")

-- JIT/interpreter parity at sizes large enough to be fully traced. The
-- expected values come from the models above.
h.eq(h.jit_consistent(ffi_bench.struct_sum, "struct_sum", 2, 5000), 50000000,
  "struct_sum of 2x5000 points: JIT result matches the interpreter")
h.eq(h.jit_consistent(ffi_bench.memcpy_rounds, "memcpy_rounds", 300, 10000), 900,
  "memcpy_rounds of 300x10000 bytes: JIT result matches the interpreter")

-- Both workloads must actually be compiled; otherwise the parity checks above
-- only exercised the interpreter.
h.assert_traced(function() return ffi_bench.struct_sum(5, 20000) end, "struct_sum")
h.assert_traced(function() return ffi_bench.memcpy_rounds(100, 4096) end, "memcpy_rounds")

h.done()
