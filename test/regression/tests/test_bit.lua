-- Regression: the bit fast-function workloads used by bench/bit.lua must keep
-- their results against independent models, must produce identical results
-- when JIT compiled and when interpreted, and must actually be compiled.
--
-- The models below implement 32-bit bitwise arithmetic with plain integer
-- arithmetic only (per-bit folds, doubling/division by powers of two, byte
-- extraction) and never call the `bit` library, so a change in a bit fast
-- function cannot move the model with it.
--
-- The loops live in bench/lib/bit.lua so this test exercises the benchmark's
-- exact code. Small sizes are used here; the benchmark checksums themselves
-- are pinned by test/bench_suite.lua.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")
local m = dofile(dir .. "/../../../bench/lib/bit.lua")

-- ---------------------------------------------------------------------------
-- Independent 32-bit model helpers (no bit library involved).
-- ---------------------------------------------------------------------------

local TWO32 = 0x100000000

local function u32(x) return x % TWO32 end

local function to_int32(x)
  x = u32(x)
  if x >= 0x80000000 then return x - TWO32 end
  return x
end

-- Folds one 32-bit operation over two or more operands, bit by bit, by
-- repeatedly taking the low bit of each operand. The operands are unsigned
-- here; callers that need bit.*'s signed results convert at the end.
local function fold(op, ...)
  local args = { ... }
  local r = u32(args[1])
  for k = 2, #args do
    local b = u32(args[k])
    local rr, place = 0, 1
    for _ = 1, 32 do
      local ab, bb = r % 2, b % 2
      local take
      if op == "and" then
        take = ab == 1 and bb == 1
      elseif op == "or" then
        take = ab == 1 or bb == 1
      else
        take = ab ~= bb
      end
      if take then rr = rr + place end
      r, b = (r - ab) / 2, (b - bb) / 2
      place = place * 2
    end
    r = rr
  end
  return r
end

local function band(...) return fold("and", ...) end
local function bor(...) return fold("or", ...) end
local function bxor(...) return fold("xor", ...) end

local function bnot(a) return 0xffffffff - u32(a) end

-- Left shift by repeated exact doubling modulo 2^32 (a * 2^31 would exceed
-- 2^53 for large a, so a single multiplication is not exact).
local function shl(a, k)
  a = u32(a)
  for _ = 1, k do a = (a * 2) % TWO32 end
  return a
end

-- Logical right shift: the unsigned value divided by 2^k (2^31 is exact).
local function shr(a, k) return math.floor(u32(a) / 2 ^ k) end

-- Arithmetic right shift: floor division of the signed value. For negative
-- values floor division keeps the sign bits, which is what bit.arshift does.
local function sar(a, k) return math.floor(to_int32(a) / 2 ^ k) end

local function rotl(a, k)
  k = k % 32
  if k == 0 then return u32(a) end
  return bor(shl(a, k), shr(a, 32 - k))
end

local function rotr(a, k) return rotl(a, (32 - k % 32) % 32) end

-- Byte swap by extracting the four bytes from the low end and rebuilding the
-- value from the high end.
local function bswap(a)
  a = u32(a)
  local r = 0
  for _ = 1, 4 do
    local b = a % 256
    a = (a - b) / 256
    r = r * 256 + b
  end
  return r
end

-- ---------------------------------------------------------------------------
-- Models of the three workloads.
-- ---------------------------------------------------------------------------

-- mix_sum: band(i, 0xffff), three-argument bor and bxor, bnot, final band.
local function mix_model(rounds, n)
  local s = 0
  for i = 1, n * rounds do
    local a = band(i, 0xffff)
    local b = bor(a, 0x1234, 0x8000)
    local c = bxor(b, i * 3, a)
    s = s + band(bnot(c), 0x7fff)
  end
  return s
end

-- shift_sum: variable-amount lshift/rshift/rol/ror plus arshift of a negative
-- value. `arith` selects the arshift model (true) or a plain logical shift
-- (false), so the test can prove the workload really shifts arithmetically.
local function shift_model(rounds, n, arith)
  local s = 0
  for i = 1, n * rounds do
    local a = band(i, 0xffff)
    local k = i % 31 + 1
    local v = shl(a, k)
    local w = shr(v, 8)
    local r = rotl(w, k)
    local q = rotr(r, 3)
    local z = shl(a, 20)
    if arith == false then
      z = shr(z, k)
    else
      z = sar(z, k)
    end
    s = s + band(q, 0x7fff) + band(shr(z, 16), 0x7fff)
  end
  return s
end

-- hex_sum: bit.tobit(2^32 + i) narrows the double to i, bswap reverses the
-- bytes of the low half, bit.tohex always produces 8 characters, the narrowed
-- value is added to the sum, and the swapped value is xored back in.
local function hex_model(rounds, n)
  local s = 0
  for i = 1, n * rounds do
    local a = to_int32(i) -- tobit(2^32 + i) wraps to i
    local b = bswap(band(i, 0xffff))
    s = s + 8 + a + band(bxor(a, b), 0xffff)
  end
  return s
end

-- ---------------------------------------------------------------------------
-- Pinned values, including the zero-round and no-iteration edges.
-- ---------------------------------------------------------------------------

h.eq(m.mix_sum(0, 5), 0, "mix_sum with no rounds is 0")
h.eq(m.mix_sum(1, 0), 0, "mix_sum with no iterations is 0")
h.eq(m.mix_sum(1, 1), 28104, "mix_sum of one step")
h.eq(m.mix_sum(1, 2), 56213, "mix_sum of two steps")
h.eq(m.mix_sum(1, 5), 140506, "mix_sum of five steps")
h.eq(m.mix_sum(1, 10), 281097, "mix_sum of ten steps")
h.eq(m.mix_sum(2, 3), 168631, "mix_sum of two rounds of three steps")

h.eq(m.shift_sum(0, 5), 0, "shift_sum with no rounds is 0")
h.eq(m.shift_sum(1, 0), 0, "shift_sum with no iterations is 0")
h.eq(m.shift_sum(1, 1), 4, "shift_sum of one step")
h.eq(m.shift_sum(1, 2), 8, "shift_sum of two steps")
h.eq(m.shift_sum(1, 5), 22, "shift_sum of five steps")
h.eq(m.shift_sum(1, 10), 26406, "shift_sum of ten steps")
h.eq(m.shift_sum(2, 3), 70, "shift_sum of two rounds of three steps")
h.eq(m.shift_sum(1, 20), 50994, "shift_sum of twenty steps")
h.eq(m.shift_sum(1, 100), 345838, "shift_sum of a hundred steps")
-- i = 2048 makes a << 20 negative (bit 31 set), so the shifted high half of
-- `z` is only non-zero when arshift sign-extends.
h.eq(m.shift_sum(1, 2048), 10857935, "shift_sum of 2048 steps")

h.eq(m.hex_sum(0, 5), 0, "hex_sum with no rounds is 0")
h.eq(m.hex_sum(1, 0), 0, "hex_sum with no iterations is 0")
h.eq(m.hex_sum(1, 1), 10, "hex_sum of one step is 8 hex chars plus one plus one")
h.eq(m.hex_sum(1, 2), 22, "hex_sum of two steps")
h.eq(m.hex_sum(1, 5), 70, "hex_sum of five steps")
h.eq(m.hex_sum(1, 10), 190, "hex_sum of ten steps")
h.eq(m.hex_sum(2, 3), 90, "hex_sum of two rounds of three steps")
h.eq(m.hex_sum(1, 20), 580, "hex_sum of twenty steps")

-- ---------------------------------------------------------------------------
-- Model grids.
-- ---------------------------------------------------------------------------

local mix_bad, shift_bad, hex_bad = 0, 0, 0
for rounds = 0, 3 do
  for n = 0, 40 do
    if m.mix_sum(rounds, n) ~= mix_model(rounds, n) then
      mix_bad = mix_bad + 1
    end
    if m.shift_sum(rounds, n) ~= shift_model(rounds, n, true) then
      shift_bad = shift_bad + 1
    end
    if m.hex_sum(rounds, n) ~= hex_model(rounds, n) then
      hex_bad = hex_bad + 1
    end
  end
end
h.eq(mix_bad, 0, "mix_sum matches the per-bit model on a 0..3 x 0..40 grid")
h.eq(shift_bad, 0, "shift_sum matches the arithmetic-shift model on a 0..3 x 0..40 grid")
h.eq(hex_bad, 0, "hex_sum matches the byte-swap model on a 0..3 x 0..40 grid")

-- Sensitivity: the 0..40 grid never reaches a negative z (that needs i >=
-- 2048), so compare both shift models at the pinned 2048-step size. If they
-- agreed, the arshift in the workload could be silently replaced by rshift.
h.eq(shift_model(1, 2048, false), 10833359,
  "the logical-shift variant of the model is 10833359")
h.ok(shift_model(1, 2048, true) ~= shift_model(1, 2048, false),
  "shift_sum differs from a logical-shift model (the arshift is live)")

-- The workloads must stay sensitive to the operations they exist to cover.
-- Each assertion below is what a specific simplification would change.
h.eq(m.mix_sum(1, 5), 140506,
  "mix_sum really applies bnot (a dropped bnot changes the sum)")
h.eq(m.hex_sum(1, 5), 70,
  "hex_sum really formats eight hex digits, swaps bytes and narrows the double")
h.eq(m.hex_sum(1, 2), 22, "hex_sum of two steps adds two 8-character strings")

-- ---------------------------------------------------------------------------
-- JIT/interpreter parity at sizes large enough to be fully traced, plus a
-- compiled-trace assertion for every driver.
-- ---------------------------------------------------------------------------

h.eq(h.jit_consistent(m.mix_sum, "mix_sum", 4, 5000),
  mix_model(4, 5000), "mix_sum 4 x 5000: JIT result matches the interpreter")
h.eq(h.jit_consistent(m.shift_sum, "shift_sum", 4, 2000),
  shift_model(4, 2000, true), "shift_sum 4 x 2000: JIT result matches the interpreter")
h.eq(h.jit_consistent(m.hex_sum, "hex_sum", 2, 500),
  hex_model(2, 500), "hex_sum 2 x 500: JIT result matches the interpreter")

h.assert_traced(function() return m.mix_sum(2, 2000) end, "mix_sum")
h.assert_traced(function() return m.shift_sum(2, 1000) end, "shift_sum")
h.assert_traced(function() return m.hex_sum(1, 200) end, "hex_sum")

h.done()
