-- Bit library fast-function workloads shared by bench/bit.lua and
-- test/regression/tests/test_bit.lua.
--
-- The numeric family only reaches `bit.rol`, `bit.bxor` and `bit.band` inside
-- one mixed loop, so the rest of the recorder's bit fast functions were never
-- timed or trace-checked: src/lj_ffrecord.c ("Bit library fast functions")
-- lowers them to plain IR operations instead of a C call:
--
--   * bit.band / bit.bor / bit.bxor with any number of arguments
--     (recff_bit_nary) -> a folded chain of IR_BAND / IR_BOR / IR_BXOR,
--   * bit.bnot / bit.bswap (recff_bit_unary) -> one IR_BNOT / IR_BSWAP,
--   * bit.lshift / bit.rshift / bit.arshift / bit.rol / bit.ror
--     (recff_bit_shift) -> IR_BSHL / IR_BSHR / IR_BSAR / IR_BROL / IR_BROR,
--     with the shift amount masked to 5 bits when it is not a constant,
--   * bit.tobit (recff_bit_tobit) -> lj_opt_narrow_tobit,
--   * bit.tohex (recff_bit_tohex) -> a number-to-hex formatting buffer that
--     allocates a string inside the trace, like tostring in the conv family.
--
-- Each driver is one flat loop (n * rounds iterations, the numeric/math/
-- strfast shape) so it records a single root loop trace with no side traces.
-- Every driver masks its accumulator with 0x7fff / 0xffff so the checksums are
-- non-negative: bit.* results are signed 32-bit values, and a sum of signed
-- values would still be exact but the regression test's unsigned models would
-- have to convert every step.

local bit = require("bit")

local M = {}

-- 1. N-ary folds plus bnot: a is always in [0, 0xffff], so bor(a, 0x1234,
-- 0x8000) and bxor(b, i * 3, a) exercise the three-argument path of
-- recff_bit_nary (its argument loop), and bnot is the unary fast function.
-- The final band keeps the contribution in [0, 0x7fff].
function M.mix_sum(rounds, n)
  local s = 0
  for i = 1, n * rounds do
    local a = bit.band(i, 0xffff)
    local b = bit.bor(a, 0x1234, 0x8000)
    local c = bit.bxor(b, i * 3, a)
    s = s + bit.band(bit.bnot(c), 0x7fff)
  end
  return s
end

-- 2. Shifts and rotates with a varying amount. The amount i % 31 + 1 is not a
-- constant, so recff_bit_shift takes its non-constant path (the amount is
-- masked to 5 bits where the target needs it; on x64 the optimizer knows the
-- modulo range and folds the mask away). `k` reaching 31 also exercises
-- bit.rol / bit.ror away from their constant-amount path: on targets with
-- LJ_TARGET_UNIFYROT (x64) the recorder turns bit.ror into the flipped
-- IR_BROL with a negated amount, which the lshift + rshift model in the
-- regression test is independent of.
--
-- arshift is fed a value with bit 31 set, i.e. a negative int32, so it is a
-- real arithmetic shift rather than a duplicate of rshift. Its high half is
-- folded into the accumulator with bit.rshift(z, 16) precisely so the sign
-- extension is visible: a logical shift would zero those bits and change the
-- checksum, while bit.band(z, 0xffff) alone would hide the difference.
function M.shift_sum(rounds, n)
  local s = 0
  for i = 1, n * rounds do
    local a = bit.band(i, 0xffff)
    local k = i % 31 + 1
    local v = bit.lshift(a, k)
    local w = bit.rshift(v, 8)
    local r = bit.rol(w, k)
    local q = bit.ror(r, 3)
    local z = bit.arshift(bit.lshift(a, 20), k)
    s = s + bit.band(q, 0x7fff) + bit.band(bit.rshift(z, 16), 0x7fff)
  end
  return s
end

-- 3. Narrowing, byte swap and hex formatting: 2^32 + i is a double that wraps
-- to i when narrowed to int32, so bit.tobit really converts a double (the
-- tobit fast function, not the cdata path) with an exact, platform-independent
-- result. (A fractional argument such as i * 1.5 would depend on the
-- double-to-int32 conversion's rounding mode, which is why it is not used.)
-- bswap reverses the bytes of the low half, and bit.tohex formats the result
-- into a fresh 8-character string. Its length (always 8) is added to keep the
-- allocation alive, the narrowed value itself is added too so a dropped
-- bit.tobit would change the checksum, and the swapped value is mixed back in
-- so bswap cannot be dropped.
function M.hex_sum(rounds, n)
  local s = 0
  for i = 1, n * rounds do
    local a = bit.tobit(4294967296.0 + i)
    local b = bit.bswap(bit.band(i, 0xffff))
    local h = bit.tohex(b, 8)
    s = s + #h + a + bit.band(bit.bxor(a, b), 0xffff)
  end
  return s
end

return M
