-- 64 bit bit.* workloads shared by bench/bit64.lua and
-- test/regression/tests/test_bit64.lua.
--
-- The `bit` library family in bench/lib/bit.lua times 32 bit scalar arguments,
-- which take the plain IR_BAND/IR_BSHL/... paths in src/lj_ffrecord.c. An
-- integer *cdata* argument instead takes the "64 bit bit.* library functions"
-- section of src/lj_crecord.c: recff_bit64_nary (band/bor/bxor with a type
-- rank promotion to uint64), recff_bit64_unary (bnot/bswap), recff_bit64_tobit,
-- recff_bit64_shift (lshift/rshift/arshift/rol/ror, including a cdata shift
-- amount) and recff_bit64_tohex. None of those were timed before.
--
-- Keeping the benchmark's exact loops here means the regression test exercises
-- the same code that bench/bit64.lua times (the pattern used by every other
-- family since Phase 2). Every loop builds the 64 bit operand as
--
--   x = bor(lshift(bor(i, 0LL), 32), i)
--
-- so the high word is i and the low word is i. The `bor(i, 0LL)` is what makes
-- the operand a real int64 cdata: `bit.lshift(i, 32)` on a plain number stays
-- on the 32 bit path (the recorder picks the 64 bit path from the *base*
-- argument's type) and would silently shift to zero. That makes each observed value
-- a plain closed form of i, while still depending on the *high* word: if the
-- recorder silently narrowed the operation to 32 bits, the high word would be
-- zero and every checksum below would change. The `tonumber` calls narrow the
-- small cdata results back to plain numbers (values stay far below 2^53, so
-- the sums are exact), and `bit.tobit` takes the 64 -> 32 bit narrowing path.
--
-- The loops are flat on purpose (one inner loop, no nested rounds loop): a
-- hot helper or a second loop would record its own root trace and make the
-- trace gate's exact counts depend on inlining. Each driver is read as
-- `M.<name>` inside the benchmark call, exactly like the 32 bit family, so the
-- regression test can swap it to prove the benchmark really calls it.

local bit = require("bit")

local lshift, rshift, arshift, rol, ror =
  bit.lshift, bit.rshift, bit.arshift, bit.rol, bit.ror
local band, bor, bxor, bnot = bit.band, bit.bor, bit.bxor, bit.bnot
local bswap = bit.bswap
local tobit, tohex = bit.tobit, bit.tohex
local tonumber = tonumber

local M = {}

-- 1. N-ary and unary operations on int64/uint64 cdata. All six terms are
-- closed forms of i:
--
--   bor(band(x, A), band(x, B))  masks the two words together, so shifting the
--                                result down 32 bits yields i & 0xffff (zero
--                                if the operation were 32 bit only).
--   bxor(bxor(x, C), C)          is x again; its high word is i.
--   bnot(band(x, 0x0f0f...))     is a negative int64; the low byte of its
--                                complement is 0xff - (i & 0x0f). Observing
--                                the band and not band(bnot(x), 0xffff) keeps
--                                this term from cancelling the first one.
--   band(x, 0xffff...ffffULL)    promotes the mix to uint64 (the highest type
--                                rank wins), so its high word is i again.
--   bswap(x)                     swaps all eight bytes, so the high word is
--                                bswap32(i); its byte 2 is (i >> 8) & 0xff.
--   tobit(x)                     narrows the int64 back to the low word, i.
--
-- The total per step is 3i + (i & 0xffff) + 0xff - (i & 0x0f) + ((i >> 8) & 0xff).
function M.mix_sum(rounds, n)
  local s = 0
  for i = 1, n * rounds do
    local x = bor(lshift(bor(i, 0LL), 32), i)
    local y = bor(band(x, 0x00000000ffffffffLL), band(x, 0x0000ffff00000000LL))
    local z = bxor(bxor(x, 0x123456789abcdef0LL), 0x123456789abcdef0LL)
    local b = bnot(band(x, 0x0f0f0f0f0f0f0f0fLL))
    local u = band(x, 0xffffffffffffffffULL)
    local w = bswap(x)
    s = s + tonumber(rshift(y, 32)) + tonumber(rshift(z, 32))
        + tonumber(band(b, 0xffLL)) + tonumber(rshift(u, 32))
        + tonumber(band(rshift(w, 48), 0xffLL)) + tobit(x)
  end
  return s
end

-- 2. Shifts and rotates across the two 32 bit halves, every one a closed form:
--
--   rshift(x, 32)                i                  (the high word)
--   arshift(bnot(x), 32)         -(i + 1)           (bnot is -x-1 and the
--                                                   value is negative, so a
--                                                   logical shift would give a
--                                                   large positive number)
--   rshift(rol(x, 4), 32)        i << 4             (rotate the whole 64 bit
--                                                   value, then read the high
--                                                   word, so bits really cross
--                                                   the half boundary)
--   band(ror(x, 32), 0xffffffff) i                  (a rotate by half a word
--                                                   swaps the halves)
--   rshift(lshift(x, 8LL), 40)   i                  (a *cdata* shift amount
--                                                   takes the recff_bit64_shift
--                                                   `tref_iscdata` branch)
--   rshift(lshift(x, 33), i%64)  (2i) >> (i%64) when i%64 < 32, else 0
--                                                   (a non-constant amount;
--                                                   the recorder must mask it
--                                                   to six bits, not five)
--
-- The last term reads the high word after the variable shift, so a 64 bit
-- shift that used the 32 bit mask would produce a non-zero value where the
-- model expects zero.
function M.shift_sum(rounds, n)
  local s = 0
  for i = 1, n * rounds do
    local x = bor(lshift(bor(i, 0LL), 32), i)
    local k = i % 64
    local a = rshift(x, 32)
    local b = arshift(bnot(x), 32)
    local c = rshift(rol(x, 4), 32)
    local d = band(ror(x, 32), 0xffffffffLL)
    local e = rshift(lshift(x, 8LL), 40)
    local f = rshift(lshift(x, 33), k)
    s = s + tonumber(a) + tonumber(b) + tonumber(c) + tonumber(d)
        + tonumber(e) + tonumber(rshift(f, 32))
  end
  return s
end

-- 3. Hex formatting of a 64 bit value: the default width (16 digits, the
-- recff_bit64_tohex default for a cdata argument), an explicit width of 8
-- (which masks with (1 << 32) - 1), a negative width of 4 (uppercase) and a
-- *cdata* width of 4 (the lj_carith_check64 branch plus a specialize guard).
-- The four lengths are constant per step (32 bytes), while the six sampled
-- hex digits are functions of i:
--
--   byte(tohex(x, 8), 4)   = (i >> 16) & 0xf  (lowercase, low word)
--   byte(tohex(x, 8), 8)   = i & 0xf          (lowercase, low word)
--   byte(tohex(x, -4), 1)  = (i >> 12) & 0xf  (uppercase)
--   byte(tohex(x, 4LL), 4) = i & 0xf          (lowercase, cdata width)
--   byte(tohex(x), 4)      = (i >> 16) & 0xf  (high word)
--   byte(tohex(x), 8)      = i & 0xf          (high word)
--
-- The uppercase sample is what tells -4 from 4: the same nibble, a different
-- ASCII case. The two default-width samples are read from the *high* word, so
-- a 64 bit value that was truncated to 32 bits would shorten the string (16 ->
-- 8 bytes) and lose those digits.
function M.tohex_sum(rounds, n)
  local s = 0
  for i = 1, n * rounds do
    local x = bor(lshift(bor(i, 0LL), 32), i)
    local h1 = tohex(x)
    local h2 = tohex(x, 8)
    local h3 = tohex(x, -4)
    local h4 = tohex(x, 4LL)
    s = s + #h1 + #h2 + #h3 + #h4
        + string.byte(h2, 4) + string.byte(h2, 8)
        + string.byte(h3, 1) + string.byte(h4, 4)
        + string.byte(h1, 4) + string.byte(h1, 8)
  end
  return s
end

return M
