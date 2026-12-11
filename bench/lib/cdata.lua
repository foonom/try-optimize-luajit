-- 64-bit cdata arithmetic workloads shared by bench/cdata.lua and
-- test/regression/tests/test_cdata.lua.
--
-- These are the recorder paths in "cdata arithmetic" (src/lj_crecord.c,
-- recff_cdata_arith -> crec_arith_int64) and "tonumber(cdata)"
-- (lj_crecord_tonumber). The rest of the suite times the 64-bit bit.* fast
-- functions (bench/lib/bit64.lua) and pointer arithmetic through a cast
-- (bench/lib/ffi.lua), but never numeric arithmetic on an int64 cdata value:
-- every operand here is an int64_t cdata, so the trace carries i64 MUL/ADD/SUB
-- (or DIV/MOD), an i64 comparison guard and a CNEWI allocation per result
-- instead of plain num arithmetic.
--
-- Keeping the benchmark's exact loops here means the regression test exercises
-- the same code that bench/cdata.lua times. All three drivers are flat loops
-- over positive values, so the results have closed forms that the test can
-- recompute with plain integer arithmetic (no cdata and no ffi):
--
--   * arith_raw multiplies, adds and subtracts int64 cdata and accumulates the
--     result only when it is positive (always true here), so step (r, i)
--     contributes r*i + i - r = r*(i-1) + i,
--   * divmod_raw divides and takes the remainder of an int64 value by
--     1000 + r, i.e. C integer division (truncated, which is the same as floor
--     for positive operands),
--   * tonumber_sum converts an int64 cdata to a number with tonumber(), which
--     the recorder lowers to a num CONV ... i64 instead of an interpreted C
--     call.
--
-- The two *_raw helpers return the cdata accumulator, so the regression test
-- can assert the result really is an int64 cdata; a rewrite to plain numbers
-- would pass the arith checksum unchanged and is only caught that way.

local ffi = require("ffi")

local I = ffi.typeof("int64_t")

local M = {}

-- Exposed so the test can pin the ctype it asserts against.
M.ctype = I

function M.arith_raw(rounds, n)
  local acc = I(0)
  for r = 1, rounds do
    local a = I(r)
    for i = 1, n do
      local b = I(i)
      local c = a * b + b - a
      if c > I(0) then acc = acc + c end
    end
  end
  return acc
end

function M.arith_sum(rounds, n)
  return tonumber(M.arith_raw(rounds, n))
end

function M.divmod_raw(rounds, n)
  local acc = I(0)
  for r = 1, rounds do
    local d = I(1000 + r)
    for i = 1, n do
      local v = I(i * 1000003 + r)
      acc = acc + v / d + v % d
    end
  end
  return acc
end

function M.divmod_sum(rounds, n)
  return tonumber(M.divmod_raw(rounds, n))
end

-- The converted values grow with i, so the sum is reduced modulo a prime to
-- stay an exact integer below 2^53 while the loop still runs long enough to
-- be timed. Every addend and partial sum is far below 2^53, so both the
-- addition and the remainder are exact in a double.
local TONUMBER_MOD = 1000000007
M.tonumber_mod = TONUMBER_MOD

function M.tonumber_sum(rounds, n)
  local acc = 0
  for r = 1, rounds do
    local a = I(1000003)
    for i = 1, n do
      acc = (acc + tonumber(a * I(i) + I(r))) % TONUMBER_MOD
    end
  end
  return acc
end

return M
