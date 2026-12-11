-- Regression: the numeric loops used by bench/numeric.lua must keep their
-- results against independent references and must produce identical results
-- when JIT compiled and when interpreted.
--
-- The loops live in bench/lib/numeric.lua so this test times and checks the
-- benchmark's exact code. Small sizes are used here; the benchmark checksums
-- themselves are pinned by test/bench_suite.lua.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")
local numeric = dofile(dir .. "/../../../bench/lib/numeric.lua")

-- Integer loop: pin the small values, then compare a whole range against the
-- closed form n * (n + 1) instead of another copy of the same loop.
h.eq(numeric.int_sum(0), 0, "int_sum of 0 is 0")
h.eq(numeric.int_sum(1), 2, "int_sum of 1 is 2")
h.eq(numeric.int_sum(2), 6, "int_sum of 2 is 6")
h.eq(numeric.int_sum(10), 110, "int_sum of 10 is 110")
h.eq(numeric.int_sum(1000), 1001000, "int_sum of 1000 is 1001000")

local int_mismatches = 0
for n = 0, 200 do
  if numeric.int_sum(n) ~= n * (n + 1) then int_mismatches = int_mismatches + 1 end
end
h.eq(int_mismatches, 0, "int_sum matches n * (n + 1) for every n up to 200")

-- Floating-point loop: all values are dyadic for these sizes, so the closed
-- form is exact and can be compared with ==.
local float_mismatches = 0
for n = 0, 200 do
  local want = math.floor(0.25 * n + 0.3125 * n * (n + 1))
  if numeric.float_mix(n) ~= want then float_mismatches = float_mismatches + 1 end
end
h.eq(float_mismatches, 0, "float_mix matches its closed form for every n up to 200")
h.eq(numeric.float_mix(1000), 313062, "float_mix of 1000 is 313062")

-- Bit loop: the pinned prefixes were computed from an independent 32-bit
-- rotate/xor/mask reference (Python integers), so this catches a wrong
-- rotation direction or a missing mask in the LuaJIT implementation.
local BIT_MIX = {
  [0] = 305419896,
  [1] = 1183502083,
  [2] = 1364844650,
  [3] = 725355849,
  [10] = 1384352098,
  [100] = 1925684424,
  [1000] = 2031702951,
  [2000] = 1902837500,
}
for n, want in pairs(BIT_MIX) do
  h.eq(numeric.bit_mix(n), want, "bit_mix of " .. n .. " matches the 32-bit reference")
end

-- JIT/interpreter parity at sizes large enough to be fully traced.
h.eq(h.jit_consistent(numeric.int_sum, "int_sum", 20000), 400020000,
  "int_sum of 20000: JIT result matches the interpreter")
h.eq(h.jit_consistent(numeric.float_mix, "float_mix", 20000),
  math.floor(0.25 * 20000 + 0.3125 * 20000 * 20001),
  "float_mix of 20000: JIT result matches the interpreter")
h.eq(h.jit_consistent(numeric.bit_mix, "bit_mix", 20000), 1060661285,
  "bit_mix of 20000: JIT result matches the interpreter")

-- All three loops must actually be compiled; otherwise the parity checks above
-- only exercised the interpreter.
h.assert_traced(function() return numeric.int_sum(20000) end, "int_sum")
h.assert_traced(function() return numeric.float_mix(20000) end, "float_mix")
h.assert_traced(function() return numeric.bit_mix(20000) end, "bit_mix")

h.done()
