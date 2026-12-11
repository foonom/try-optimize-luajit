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
local ffi = require("ffi")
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

-- cast_rounds: round r (1-based) reads i + (r - 1) for i = 0..n-1, so the
-- total is rounds * n(n-1)/2 + n * rounds(rounds-1)/2. The model is plain
-- arithmetic over the documented loop, with no ffi call anywhere.
local function cast_ref(rounds, n)
  return rounds * n * (n - 1) / 2 + n * rounds * (rounds - 1) / 2
end

-- alloc_rounds: each step allocates a struct and adds i + (i + 1), so one
-- round contributes sum(2i + 1) for i = 1..n, i.e. n(n + 2).
local function alloc_ref(rounds, n)
  return rounds * n * (n + 2)
end

-- string_rounds: byte k of the buffer is 65 + (k % 26) and the copied window
-- starts at m = i % 16, so one step adds the 16 copied bytes plus the window's
-- first and last byte: 16 + (65 + m) + (65 + ((m + 15) % 26)).
local function string_ref(rounds, n)
  local s = 0
  for i = 1, n do
    local m = i % 16
    s = s + 16 + (65 + m) + (65 + ((m + 15) % 26))
  end
  return rounds * s
end

-- Pinned small values, including the zero-round and zero-element edges.
h.eq(ffi_bench.cast_rounds(0, 10), 0, "cast_rounds with no rounds is 0")
h.eq(ffi_bench.cast_rounds(1, 0), 0, "cast_rounds with no elements is 0")
h.eq(ffi_bench.cast_rounds(1, 1), 0, "cast_rounds of one element reads the initial 0")
h.eq(ffi_bench.cast_rounds(1, 2), 1, "cast_rounds of two elements reads 0 + 1")
h.eq(ffi_bench.cast_rounds(2, 2), 4, "cast_rounds reads the value before each store: 0+1+1+2")
h.eq(ffi_bench.cast_rounds(3, 10), 165, "cast_rounds of three rounds over ten elements is 165")
h.eq(ffi_bench.cast_rounds(2, 100), 10000, "cast_rounds of two rounds over 100 elements is 10000")

h.eq(ffi_bench.alloc_rounds(0, 5), 0, "alloc_rounds with no rounds is 0")
h.eq(ffi_bench.alloc_rounds(1, 0), 0, "alloc_rounds with no elements is 0")
h.eq(ffi_bench.alloc_rounds(1, 1), 3, "alloc_rounds of one struct sums x + y = 1 + 2")
h.eq(ffi_bench.alloc_rounds(1, 10), 120, "alloc_rounds of ten structs is 120")
h.eq(ffi_bench.alloc_rounds(2, 3), 30, "alloc_rounds of three structs, two rounds, is 30")
h.eq(ffi_bench.alloc_rounds(3, 100), 30600, "alloc_rounds of 100 structs, three rounds, is 30600")

h.eq(ffi_bench.string_rounds(0, 10), 0, "string_rounds with no rounds is 0")
h.eq(ffi_bench.string_rounds(1, 0), 0, "string_rounds with no steps is 0")
h.eq(ffi_bench.string_rounds(1, 1), 163, "string_rounds of one 16-byte window is 163")
h.eq(ffi_bench.string_rounds(1, 16), 2686, "string_rounds of one full 16-step window cycle is 2686")
h.eq(ffi_bench.string_rounds(1, 17), 2849, "string_rounds wraps the alphabet at byte 26 (step 17 is 163)")
h.eq(ffi_bench.string_rounds(2, 100), 33560, "string_rounds of 100 windows, two rounds, is 33560")

-- The last window of a 16-step cycle reads bytes 15..30, so the alphabet
-- really wraps: the naive "no wrap" model (161 + 2m) disagrees with it.
local no_wrap = 0
for i = 1, 16 do no_wrap = no_wrap + 161 + 2 * (i % 16) end
h.ok(no_wrap ~= ffi_bench.string_rounds(1, 16),
  "string_rounds' window really crosses the 26-letter alphabet")

-- Cross-check whole grids against the models above instead of another copy of
-- the loops. All three models are integer arithmetic, so every comparison is
-- exact.
local cast_mismatches, alloc_mismatches, string_mismatches = 0, 0, 0
for rounds = 0, 5 do
  for n = 0, 40 do
    if ffi_bench.cast_rounds(rounds, n) ~= cast_ref(rounds, n) then
      cast_mismatches = cast_mismatches + 1
    end
    if ffi_bench.alloc_rounds(rounds, n) ~= alloc_ref(rounds, n) then
      alloc_mismatches = alloc_mismatches + 1
    end
    if ffi_bench.string_rounds(rounds, n) ~= string_ref(rounds, n) then
      string_mismatches = string_mismatches + 1
    end
  end
end
h.eq(cast_mismatches, 0,
  "cast_rounds matches rounds*n(n-1)/2 + n*rounds(rounds-1)/2 for every rounds = 0..5, n = 0..40")
h.eq(alloc_mismatches, 0,
  "alloc_rounds matches rounds*n*(n+2) for every rounds = 0..5, n = 0..40")
h.eq(string_mismatches, 0,
  "string_rounds matches the byte model for every rounds = 0..5, n = 0..40")

-- JIT/interpreter parity at sizes large enough to be fully traced, with the
-- expected values from the models above.
h.eq(h.jit_consistent(ffi_bench.cast_rounds, "cast_rounds", 5, 20000), 1000150000,
  "cast_rounds of 5x20000 elements: JIT result matches the interpreter")
h.eq(h.jit_consistent(ffi_bench.alloc_rounds, "alloc_rounds", 5, 2000), 20020000,
  "alloc_rounds of 5x2000 structs: JIT result matches the interpreter")
h.eq(h.jit_consistent(ffi_bench.string_rounds, "string_rounds", 5, 20000), 16787500,
  "string_rounds of 5x20000 windows: JIT result matches the interpreter")

h.assert_traced(function() return ffi_bench.cast_rounds(20, 20000) end, "cast_rounds")
h.assert_traced(function() return ffi_bench.alloc_rounds(20, 2000) end, "alloc_rounds")
h.assert_traced(function() return ffi_bench.string_rounds(20, 20000) end, "string_rounds")

-- The three new workloads are only interesting if they really go through
-- ffi.cast / ffi.new / ffi.string. Counting wrappers keep every result and
-- observe exactly the documented number of calls (the wrappers are Lua
-- functions, so this deliberately runs the interpreted path: it pins *which*
-- library functions the workloads call, while assert_traced above pins that
-- the unwrapped versions compile).
local function counted(name)
  local original = ffi[name]
  local n = 0
  ffi[name] = function(...)
    n = n + 1
    return original(...)
  end
  return function()
    ffi[name] = original
    return n
  end
end

local done_cast = counted("cast")
h.eq(ffi_bench.cast_rounds(1, 10), 45, "cast_rounds with a counting ffi.cast keeps its result")
h.eq(done_cast(), 1, "cast_rounds calls ffi.cast exactly once")

local done_new = counted("new")
h.eq(ffi_bench.alloc_rounds(1, 10), 120, "alloc_rounds with a counting ffi.new keeps its result")
h.eq(done_new(), 10, "alloc_rounds calls ffi.new once per element")

local done_string = counted("string")
h.eq(ffi_bench.string_rounds(1, 10), 1720, "string_rounds with a counting ffi.string keeps its result")
h.eq(done_string(), 10, "string_rounds calls ffi.string once per step")

-- ffi.copy / ffi.fill: the recorder inlines a constant length below its
-- 16-entry unroll limit and falls back to one memcpy/memset call (plus an alias
-- barrier) above it. The models below are plain arithmetic over the documented
-- byte patterns and never call ffi.copy or ffi.fill.
--
-- copy_unroll: byte k of the source is 65 + (k % 26), so step i adds
-- 65 + ((i % 128) % 26).
local function copy_unroll_ref(n)
  local s = 0
  for i = 1, n do s = s + 65 + ((i % 128) % 26) end
  return s
end

-- copy_str: the 10-byte literal is copied with the implicit #s + 1, so byte k
-- of the destination is 97 + k for k = 0..9 and 0 for k = 10.
local function copy_str_ref(n)
  local s = 0
  for i = 1, n do
    local k = i % 11
    if k < 10 then s = s + 97 + k end
  end
  return s
end

-- copy_big: byte k of the source is k % 251, so step i adds (i % 4096) % 251.
local function copy_big_ref(n)
  local s = 0
  for i = 1, n do s = s + (i % 4096) % 251 end
  return s
end

-- fill_unroll / fill_big: every destination byte becomes the fill value
-- i % 253 + 1, so step i adds exactly that byte.
local function fill_ref(n)
  local s = 0
  for i = 1, n do s = s + i % 253 + 1 end
  return s
end

-- Pinned small values, including the zero-step and cycle-boundary edges.
h.eq(ffi_bench.copy_unroll(0), 0, "copy_unroll with no steps is 0")
h.eq(ffi_bench.copy_unroll(1), 66, "copy_unroll of one step copies byte 1 (65 + 1)")
h.eq(ffi_bench.copy_unroll(26), 2015, "copy_unroll of 26 steps wraps the alphabet")
h.eq(ffi_bench.copy_unroll(128), 9896, "copy_unroll of one full 128-byte cycle is 9896")

h.eq(ffi_bench.copy_str(0), 0, "copy_str with no steps is 0")
h.eq(ffi_bench.copy_str(1), 98, "copy_str of one step reads the second byte")
h.eq(ffi_bench.copy_str(10), 918, "copy_str's tenth step reads the copied NUL and adds 0")
h.eq(ffi_bench.copy_str(11), 1015, "copy_str of one 11-byte copy cycle is 1015")
h.eq(ffi_bench.copy_str(22), 2030, "copy_str of two 11-byte copy cycles is 2030")

h.eq(ffi_bench.copy_big(0), 0, "copy_big with no steps is 0")
h.eq(ffi_bench.copy_big(1), 1, "copy_big of one step reads source byte 1")
h.eq(ffi_bench.copy_big(251), 31375, "copy_big of 251 steps wraps the 251-byte pattern")
h.eq(ffi_bench.copy_big(4096), 505160, "copy_big of one 4096-byte cycle is 505160")

h.eq(ffi_bench.fill_unroll(0), 0, "fill_unroll with no steps is 0")
h.eq(ffi_bench.fill_unroll(1), 2, "fill_unroll of one step fills with byte 2")
h.eq(ffi_bench.fill_unroll(252), 32130, "fill_unroll of 252 steps sums fill bytes 2..253")
h.eq(ffi_bench.fill_unroll(253), 32131, "fill_unroll wraps back to fill byte 1 on step 253")

h.eq(ffi_bench.fill_big(0), 0, "fill_big with no steps is 0")
h.eq(ffi_bench.fill_big(1), 2, "fill_big of one step fills with byte 2")
h.eq(ffi_bench.fill_big(4096), 515320, "fill_big of one 4096-byte fill cycle is 515320")

-- Cross-check whole grids against the models above instead of another copy of
-- the loops. Every model is integer arithmetic, so the comparisons are exact.
local copy_unroll_mismatches, copy_str_mismatches, copy_big_mismatches = 0, 0, 0
local fill_unroll_mismatches, fill_big_mismatches = 0, 0
for n = 0, 40 do
  if ffi_bench.copy_unroll(n) ~= copy_unroll_ref(n) then
    copy_unroll_mismatches = copy_unroll_mismatches + 1
  end
  if ffi_bench.copy_str(n) ~= copy_str_ref(n) then
    copy_str_mismatches = copy_str_mismatches + 1
  end
  if ffi_bench.copy_big(n) ~= copy_big_ref(n) then
    copy_big_mismatches = copy_big_mismatches + 1
  end
  if ffi_bench.fill_unroll(n) ~= fill_ref(n) then
    fill_unroll_mismatches = fill_unroll_mismatches + 1
  end
  if ffi_bench.fill_big(n) ~= fill_ref(n) then
    fill_big_mismatches = fill_big_mismatches + 1
  end
end
h.eq(copy_unroll_mismatches, 0, "copy_unroll matches 65 + ((i % 128) % 26) for n = 0..40")
h.eq(copy_str_mismatches, 0, "copy_str matches the 11-byte copied pattern for n = 0..40")
h.eq(copy_big_mismatches, 0, "copy_big matches (i % 4096) % 251 for n = 0..40")
h.eq(fill_unroll_mismatches, 0, "fill_unroll matches i % 253 + 1 for n = 0..40")
h.eq(fill_big_mismatches, 0, "fill_big matches i % 253 + 1 for n = 0..40")

-- The cycle boundaries above are outside the 0..40 grid, so check them
-- directly against the same models.
h.ok(ffi_bench.copy_unroll(300) == copy_unroll_ref(300),
  "copy_unroll matches its model past two 128-byte cycles")
h.ok(ffi_bench.copy_str(1000) == copy_str_ref(1000),
  "copy_str matches its model over 90 full copy cycles")
h.ok(ffi_bench.copy_big(5000) == copy_big_ref(5000),
  "copy_big matches its model past one 4096-byte cycle")
h.ok(ffi_bench.fill_unroll(300) == fill_ref(300),
  "fill_unroll matches its model past one 253-step fill cycle")
h.ok(ffi_bench.fill_big(5000) == fill_ref(5000),
  "fill_big matches its model past one 253-step fill cycle")

-- The implicit string length includes the NUL terminator, and only that far:
-- the destination is poisoned first so the zero at index 2 must come from the
-- copy itself.
local sbuf = ffi.new("uint8_t[8]")
ffi.fill(sbuf, 8, 255)
ffi.copy(sbuf, "ab")
h.eq(sbuf[0], 97, "ffi.copy of \"ab\" writes the first byte")
h.eq(sbuf[1], 98, "ffi.copy of \"ab\" writes the second byte")
h.eq(sbuf[2], 0, "ffi.copy of a string copies the NUL terminator")
h.eq(sbuf[3], 255, "ffi.copy of a string stops after the NUL")

-- An explicit length copies exactly that many bytes, including zero.
local csrc = ffi.new("uint8_t[4]", 1, 2, 3, 4)
local cdst = ffi.new("uint8_t[4]", 9, 9, 9, 9)
ffi.copy(cdst, csrc, 2)
h.eq(cdst[0], 1, "ffi.copy with an explicit length writes the first byte")
h.eq(cdst[1], 2, "ffi.copy with an explicit length writes the second byte")
h.eq(cdst[2], 9, "ffi.copy with an explicit length writes no further bytes")
ffi.copy(cdst, csrc, 0)
h.eq(cdst[0], 1, "ffi.copy with a zero length copies nothing")

-- ffi.fill writes exactly the requested number of bytes and defaults the fill
-- byte to zero.
local fbuf = ffi.new("uint8_t[8]", 9, 9, 9, 9, 9, 9, 9, 9)
ffi.fill(fbuf, 2, 7)
h.eq(fbuf[0], 7, "ffi.fill writes the fill byte")
h.eq(fbuf[1], 7, "ffi.fill writes every requested byte")
h.eq(fbuf[2], 9, "ffi.fill writes no further bytes")
ffi.fill(fbuf, 2)
h.eq(fbuf[0], 0, "ffi.fill without a fill byte writes zero")
ffi.fill(fbuf, 0, 7)
h.eq(fbuf[0], 0, "ffi.fill with a zero length writes nothing")

-- The large workload really fills its whole 4096-byte buffer.
local big = ffi.new("uint8_t[4096]")
ffi.fill(big, 4096, 5)
h.eq(big[0], 5, "ffi.fill of 4096 bytes writes the first byte")
h.eq(big[4095], 5, "ffi.fill of 4096 bytes writes the last byte")

-- JIT/interpreter parity at sizes large enough to be fully traced, with the
-- expected values from the models above.
h.eq(h.jit_consistent(ffi_bench.copy_unroll, "copy_unroll", 5000), 386500,
  "copy_unroll of 5000 steps: JIT result matches the interpreter")
h.eq(h.jit_consistent(ffi_bench.copy_str, "copy_str", 20000), 1845467,
  "copy_str of 20000 steps: JIT result matches the interpreter")
h.eq(h.jit_consistent(ffi_bench.copy_big, "copy_big", 500), 62500,
  "copy_big of 500 steps: JIT result matches the interpreter")
h.eq(h.jit_consistent(ffi_bench.fill_unroll, "fill_unroll", 5000), 629403,
  "fill_unroll of 5000 steps: JIT result matches the interpreter")
h.eq(h.jit_consistent(ffi_bench.fill_big, "fill_big", 500), 63006,
  "fill_big of 500 steps: JIT result matches the interpreter")

-- Each driver must be compiled; otherwise the parity checks above only
-- exercised the interpreter.
h.assert_traced(function() return ffi_bench.copy_unroll(200000) end, "copy_unroll")
h.assert_traced(function() return ffi_bench.copy_str(200000) end, "copy_str")
h.assert_traced(function() return ffi_bench.copy_big(5000) end, "copy_big")
h.assert_traced(function() return ffi_bench.fill_unroll(200000) end, "fill_unroll")
h.assert_traced(function() return ffi_bench.fill_big(5000) end, "fill_big")

-- The five drivers only pin the recorder if they really call ffi.copy/ffi.fill
-- once per step: the checksums are reproducible with plain stores as well.
local done_copy = counted("copy")
h.eq(ffi_bench.copy_unroll(10), 705, "copy_unroll with a counting ffi.copy keeps its result")
h.eq(done_copy(), 10, "copy_unroll calls ffi.copy once per step")

done_copy = counted("copy")
h.eq(ffi_bench.copy_str(10), 918, "copy_str with a counting ffi.copy keeps its result")
h.eq(done_copy(), 10, "copy_str calls ffi.copy once per step")

done_copy = counted("copy")
h.eq(ffi_bench.copy_big(10), 55, "copy_big with a counting ffi.copy keeps its result")
h.eq(done_copy(), 10, "copy_big calls ffi.copy once per step")

local done_fill = counted("fill")
h.eq(ffi_bench.fill_unroll(10), 65, "fill_unroll with a counting ffi.fill keeps its result")
h.eq(done_fill(), 10, "fill_unroll calls ffi.fill once per step")

done_fill = counted("fill")
h.eq(ffi_bench.fill_big(10), 65, "fill_big with a counting ffi.fill keeps its result")
h.eq(done_fill(), 10, "fill_big calls ffi.fill once per step")

-- ffi.sizeof / ffi.alignof / ffi.offsetof / ffi.istype / ffi.abi / ffi.typeof:
-- the recorder folds the first five to record-time constants (LJ_POST_FIXCONST
-- / LJ_POST_FIXBOOL) and emits the ctype cdata for ffi.typeof. The models are
-- plain arithmetic over the documented struct layout and never call those
-- functions.
local function xof_ref(rounds, n)
  return rounds * n * 32  -- sizeof + alignof + offsetof + sizeof(point)
end

local function kind_ref(rounds, n)
  return rounds * n * 9   -- istype(true) + istype(false) + abi(false) + sizeof
end

-- Pin the struct layout the two models depend on.
h.eq(ffi.sizeof("bench_pair"), 8, "bench_pair is 8 bytes")
h.eq(ffi.alignof("bench_pair"), 4, "bench_pair alignment is 4")
h.eq(ffi.offsetof("bench_pair", "y"), 4, "bench_pair.y is at offset 4")
h.eq(ffi.sizeof("bench_point"), 16, "bench_point is 16 bytes")

h.eq(ffi_bench.xof_sum(0, 10), 0, "xof_sum with no rounds is 0")
h.eq(ffi_bench.xof_sum(1, 0), 0, "xof_sum with no steps is 0")
h.eq(ffi_bench.xof_sum(1, 1), 32, "xof_sum of one step is 32")
h.eq(ffi_bench.xof_sum(1, 10), 320, "xof_sum of ten steps is 320")
h.eq(ffi_bench.xof_sum(3, 7), 672, "xof_sum of seven steps, three rounds, is 672")

h.eq(ffi_bench.kind_sum(0, 10), 0, "kind_sum with no rounds is 0")
h.eq(ffi_bench.kind_sum(1, 0), 0, "kind_sum with no steps is 0")
h.eq(ffi_bench.kind_sum(1, 1), 9, "kind_sum of one step is 9")
h.eq(ffi_bench.kind_sum(1, 10), 90, "kind_sum of ten steps is 90")
h.eq(ffi_bench.kind_sum(3, 7), 189, "kind_sum of seven steps, three rounds, is 189")

-- Direct semantics the recorders must preserve: a matching cdata is true, a
-- plain table and a differently typed cdata are false, ffi.abi rejects an
-- unknown feature string, and the typeof ctype object still reports its size.
h.ok(ffi.istype("bench_pair", ffi_bench.kind_pair) == true,
  "ffi.istype accepts a cdata of the queried type")
h.ok(ffi.istype("bench_pair", ffi_bench.kind_tab) == false,
  "ffi.istype rejects a plain table")
h.ok(ffi.istype("bench_pair", ffi.new("bench_point")) == false,
  "ffi.istype rejects a cdata of another type")
h.ok(ffi.abi("bogus") == false, "ffi.abi of an unknown feature is false")
h.eq(ffi.sizeof(ffi.typeof(ffi_bench.kind_pair)), 8,
  "ffi.sizeof of the ffi.typeof ctype is 8")

local xof_mismatches, kind_mismatches = 0, 0
for rounds = 0, 3 do
  for n = 0, 40 do
    if ffi_bench.xof_sum(rounds, n) ~= xof_ref(rounds, n) then
      xof_mismatches = xof_mismatches + 1
    end
    if ffi_bench.kind_sum(rounds, n) ~= kind_ref(rounds, n) then
      kind_mismatches = kind_mismatches + 1
    end
  end
end
h.eq(xof_mismatches, 0, "xof_sum matches 32 * rounds * n for every rounds = 0..3, n = 0..40")
h.eq(kind_mismatches, 0, "kind_sum matches 9 * rounds * n for every rounds = 0..3, n = 0..40")

-- The drivers read their probe values from the module, so changing one must
-- change the result: a point cdata is not a bench_pair (first istype becomes
-- false, typeof size 16 instead of 8), and a bench_pair table entry makes the
-- second istype true.
local saved_pair, saved_tab = ffi_bench.kind_pair, ffi_bench.kind_tab
ffi_bench.kind_pair = ffi.new("bench_point")
h.eq(ffi_bench.kind_sum(1, 1), 16,
  "kind_sum with a point probe: 0 + 0 + 0 + sizeof(point)")
ffi_bench.kind_pair = saved_pair
ffi_bench.kind_tab = ffi.new("bench_pair")
h.eq(ffi_bench.kind_sum(1, 1), 10,
  "kind_sum with a matching cdata in the second slot: 1 + 1 + 0 + 8")
ffi_bench.kind_tab = saved_tab
h.eq(ffi_bench.kind_sum(1, 1), 9, "kind_sum with the original probes is restored")

h.eq(h.jit_consistent(ffi_bench.xof_sum, "xof_sum", 100, 400), 1280000,
  "xof_sum of 40000 steps: JIT result matches the interpreter")
h.eq(h.jit_consistent(ffi_bench.kind_sum, "kind_sum", 100, 400), 360000,
  "kind_sum of 40000 steps: JIT result matches the interpreter")

h.assert_traced(function() return ffi_bench.xof_sum(200, 2000) end, "xof_sum")
h.assert_traced(function() return ffi_bench.kind_sum(200, 2000) end, "kind_sum")

-- The two drivers only pin the recorders if they really call the functions:
-- the constant sums are reproducible with literal arithmetic as well.
local done_sizeof = counted("sizeof")
h.eq(ffi_bench.xof_sum(1, 4), 128, "xof_sum with a counting ffi.sizeof keeps its result")
h.eq(done_sizeof(), 8, "xof_sum calls ffi.sizeof twice per step")

local done_alignof = counted("alignof")
h.eq(ffi_bench.xof_sum(1, 4), 128, "xof_sum with a counting ffi.alignof keeps its result")
h.eq(done_alignof(), 4, "xof_sum calls ffi.alignof once per step")

local done_offsetof = counted("offsetof")
h.eq(ffi_bench.xof_sum(1, 4), 128, "xof_sum with a counting ffi.offsetof keeps its result")
h.eq(done_offsetof(), 4, "xof_sum calls ffi.offsetof once per step")

local done_istype = counted("istype")
h.eq(ffi_bench.kind_sum(1, 3), 27, "kind_sum with a counting ffi.istype keeps its result")
h.eq(done_istype(), 6, "kind_sum calls ffi.istype twice per step")

local done_abi = counted("abi")
h.eq(ffi_bench.kind_sum(1, 3), 27, "kind_sum with a counting ffi.abi keeps its result")
h.eq(done_abi(), 3, "kind_sum calls ffi.abi once per step")

local done_typeof = counted("typeof")
h.eq(ffi_bench.kind_sum(1, 3), 27, "kind_sum with a counting ffi.typeof keeps its result")
h.eq(done_typeof(), 3, "kind_sum calls ffi.typeof once per step")

h.done()
