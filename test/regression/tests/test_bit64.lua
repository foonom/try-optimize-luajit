-- Regression: the 64 bit bit.* workloads used by bench/bit64.lua must keep
-- their results against independent models, must produce identical results
-- when JIT compiled and when interpreted, and must actually be compiled.
--
-- These workloads pass *cdata* arguments to bit.band/bor/bxor/bnot/bswap,
-- bit.tobit, bit.lshift/rshift/arshift/rol/ror and bit.tohex, so they take the
-- "64 bit bit.* library functions" section of src/lj_crecord.c instead of the
-- 32 bit scalar paths covered by test_bit.lua. The models below are plain
-- integer arithmetic (division, modulo, byte/nibble extraction) and never call
-- the `bit` library, so a change in a bit fast function cannot move a model
-- with it. Every model term reads a *high* word of the 64 bit value, so a
-- lowering that silently truncated to 32 bits would fail the grid, not just an
-- optional assertion.
--
-- The loops live in bench/lib/bit64.lua so this test exercises the benchmark's
-- exact code. Small sizes are used here; the benchmark checksums themselves are
-- pinned by test/bench_suite.lua.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")
local m = dofile(dir .. "/../../../bench/lib/bit64.lua")
local bit = require("bit")
local ffi = require("ffi")

-- ---------------------------------------------------------------------------
-- Independent models (plain arithmetic only, no bit library).
-- ---------------------------------------------------------------------------

local function nibble(i, k) return math.floor(i / 2 ^ (4 * k)) % 16 end

local function lower_hex(i, k)
  local d = nibble(i, k)
  if d < 10 then return 48 + d end
  return 87 + d
end

local function upper_hex(i, k)
  local d = nibble(i, k)
  if d < 10 then return 48 + d end
  return 55 + d
end

-- mix_sum: the operand's high and low words are both i. The masks, the double
-- xor, the complement, the uint64 promotion, the byte swap and the tobit
-- narrowing each contribute a closed form:
--   3i + (i & 0xffff) + (0xff - (i & 0x0f)) + ((i >> 8) & 0xff)
local function mix_step(i)
  return 3 * i + (i % 65536) + 255 - (i % 16) + math.floor(i / 256) % 256
end

-- What a 32 bit-only lowering would contribute: only the bnot term survives,
-- because every other term reads the high word (or the high byte of a byte
-- swap of it).
local function mix_truncated_step(i) return 255 - (i % 16) end

local function mix_model(rounds, n, step)
  step = step or mix_step
  local s = 0
  for i = 1, n * rounds do s = s + step(i) end
  return s
end

-- shift_sum: the six terms are i, -(i + 1), i << 4, i, i, and the high word of
-- a variable shift. `(2i) >> k` folded back through the high word is
-- i >> (k - 1) for k >= 1 and 2i for k == 0.
local function shift_cross(i)
  local k = i % 64
  if k == 0 then return 2 * i end
  return math.floor(i / 2 ^ (k - 1))
end

local function shift_model(rounds, n)
  local s = 0
  for i = 1, n * rounds do
    s = s + i + -(i + 1) + 16 * i + i + i + shift_cross(i)
  end
  return s
end

-- tohex_sum: four lengths (16 + 8 + 4 + 4 bytes) plus six hex digits. The two
-- readings of the default 16-digit form come from the high word; the widened
-- form is lowercase and the negative width is uppercase.
local function tohex_step(i)
  return 32
    + lower_hex(i, 4) + lower_hex(i, 0)
    + upper_hex(i, 3) + lower_hex(i, 0)
    + lower_hex(i, 4) + lower_hex(i, 0)
end

local function tohex_model(rounds, n)
  local s = 0
  for i = 1, n * rounds do s = s + tohex_step(i) end
  return s
end

-- ---------------------------------------------------------------------------
-- Pinned values, including the zero-round and no-iteration edges.
-- ---------------------------------------------------------------------------

h.eq(m.mix_sum(0, 5), 0, "mix_sum with no rounds is 0")
h.eq(m.mix_sum(1, 0), 0, "mix_sum with no iterations is 0")
h.eq(m.mix_sum(1, 1), 258, "mix_sum of one step")
h.eq(m.mix_sum(1, 2), 519, "mix_sum of two steps")
h.eq(m.mix_sum(1, 5), 1320, "mix_sum of five steps")
h.eq(m.mix_sum(1, 10), 2715, "mix_sum of ten steps")
h.eq(m.mix_sum(2, 3), 1593, "mix_sum of two rounds of three steps")

h.eq(m.shift_sum(0, 5), 0, "shift_sum with no rounds is 0")
h.eq(m.shift_sum(1, 0), 0, "shift_sum with no iterations is 0")
h.eq(m.shift_sum(1, 1), 18, "shift_sum of one step")
h.eq(m.shift_sum(1, 2), 54, "shift_sum of two steps")
h.eq(m.shift_sum(1, 5), 267, "shift_sum of five steps")
h.eq(m.shift_sum(1, 10), 982, "shift_sum of ten steps")
h.eq(m.shift_sum(2, 3), 374, "shift_sum of two rounds of three steps")
h.eq(m.shift_sum(1, 20), 3762, "shift_sum of twenty steps")
h.eq(m.shift_sum(1, 100), 91059, "shift_sum of a hundred steps")

h.eq(m.tohex_sum(0, 5), 0, "tohex_sum with no rounds is 0")
h.eq(m.tohex_sum(1, 0), 0, "tohex_sum with no iterations is 0")
h.eq(m.tohex_sum(1, 1), 323, "tohex_sum of one step")
h.eq(m.tohex_sum(1, 2), 649, "tohex_sum of two steps")
h.eq(m.tohex_sum(1, 5), 1645, "tohex_sum of five steps")
h.eq(m.tohex_sum(1, 10), 3482, "tohex_sum of ten steps")
h.eq(m.tohex_sum(2, 3), 1983, "tohex_sum of two rounds of three steps")
h.eq(m.tohex_sum(1, 20), 7492, "tohex_sum of twenty steps")

-- ---------------------------------------------------------------------------
-- Model grids.
-- ---------------------------------------------------------------------------

local mix_bad, shift_bad, tohex_bad = 0, 0, 0
for rounds = 0, 3 do
  for n = 0, 40 do
    if m.mix_sum(rounds, n) ~= mix_model(rounds, n) then
      mix_bad = mix_bad + 1
    end
    if m.shift_sum(rounds, n) ~= shift_model(rounds, n) then
      shift_bad = shift_bad + 1
    end
    if m.tohex_sum(rounds, n) ~= tohex_model(rounds, n) then
      tohex_bad = tohex_bad + 1
    end
  end
end
h.eq(mix_bad, 0, "mix_sum matches the plain-arithmetic model on a 0..3 x 0..40 grid")
h.eq(shift_bad, 0, "shift_sum matches the plain-arithmetic model on a 0..3 x 0..40 grid")
h.eq(tohex_bad, 0, "tohex_sum matches the plain-arithmetic model on a 0..3 x 0..40 grid")

-- Sensitivity. The grid already fails a 32 bit-only lowering, because the high
-- word terms are non-zero there; these assertions say which operation would be
-- lost and make the failure message specific.
h.ok(m.mix_sum(1, 10) ~= mix_model(1, 10, mix_truncated_step),
  "mix_sum really reads the high word (a truncated lowering loses 3i + (i&0xffff) + (i>>8)&0xff)")
h.eq(m.mix_sum(1, 1) - m.mix_sum(1, 0), mix_step(1),
  "the first mix_sum step still depends on the 64 bit high word")
h.eq(m.shift_sum(1, 32) - m.shift_sum(1, 31), 575,
  "the variable shift amount is masked to six bits (a five-bit mask gives 639 at i = 32)")
h.ok(m.shift_sum(1, 10) ~= 10 * (-1), "shift_sum is not just the arithmetic-shift term")

-- ---------------------------------------------------------------------------
-- Direct recorder semantics, pinned against the interpreter.
-- ---------------------------------------------------------------------------

h.eq(tonumber(bit.lshift(1LL, 32)), 4294967296,
  "a cdata base really shifts the full 64 bits")
h.eq(tonumber(bit.arshift(bit.bnot(bit.lshift(1LL, 32)), 32)), -2,
  "arshift sign-extends a 64 bit value")
h.eq(tonumber(bit.band(4294967297LL, 0xffffffffLL)), 1,
  "band with an int64 operand masks 64 bits")
h.eq(tonumber(bit.band(bit.bnot(4294967297LL), 0xffLL)), 254,
  "the low byte of bnot(int64) is the complement")
h.eq(bit.tohex(bit.bswap(0x0102030405060708LL)), "0807060504030201",
  "bswap reverses all eight bytes of an int64")
h.eq(bit.tohex(bit.lshift(1LL, 32)), "0000000100000000",
  "the default hex width of a cdata argument is 16 digits")
h.eq(bit.tohex(bit.lshift(1LL, 32), 8), "00000000",
  "an explicit hex width masks the low 32 bits")
h.eq(bit.tohex(0xabcLL, -4), "0ABC",
  "a negative hex width formats uppercase")
h.eq(bit.tohex(0xabcLL, 4LL), "0abc",
  "a cdata hex width formats lowercase with that many digits")
h.eq(bit.tobit(bit.bor(bit.lshift(3LL, 32), 3)), 3,
  "tobit narrows an int64 to its low word")
h.ok(ffi.istype("uint64_t", bit.band(1LL, 0xffffffffffffffffULL)),
  "a uint64 argument promotes the result to uint64 (highest type rank wins)")
h.ok(not ffi.istype("uint64_t", bit.band(1LL, 0xffffffffffffLL)),
  "an int64 argument keeps the result int64")

-- ---------------------------------------------------------------------------
-- JIT/interpreter parity at sizes large enough to be fully traced, plus a
-- compiled-trace assertion for every driver.
-- ---------------------------------------------------------------------------

h.eq(h.jit_consistent(m.mix_sum, "mix_sum", 4, 5000),
  mix_model(4, 5000), "mix_sum 4 x 5000: JIT result matches the interpreter")
h.eq(h.jit_consistent(m.shift_sum, "shift_sum", 4, 2000),
  shift_model(4, 2000), "shift_sum 4 x 2000: JIT result matches the interpreter")
h.eq(h.jit_consistent(m.tohex_sum, "tohex_sum", 2, 500),
  tohex_model(2, 500), "tohex_sum 2 x 500: JIT result matches the interpreter")

h.assert_traced(function() return m.mix_sum(2, 2000) end, "mix_sum")
h.assert_traced(function() return m.shift_sum(2, 1000) end, "shift_sum")
h.assert_traced(function() return m.tohex_sum(1, 200) end, "tohex_sum")

h.done()
