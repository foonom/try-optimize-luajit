-- Regression: the 64-bit cdata division/modulo pair in crec_arith_int64.
--
-- When a trace computes both `a / b` and `a % b` on the same 64 bit operands,
-- the recorder now reuses the quotient (a % b ==> a - (a/b)*b) instead of
-- calling lj_carith_modi64, which saves one hardware division per iteration.
-- The identity only holds for a non-zero divisor, so the recorder guards
-- `b ~= 0` and lets the interpreter produce the FFI zero-divisor result on a
-- side exit. These assertions pin every edge of that rewrite:
--
--   * sign combinations and truncation toward zero (C semantics),
--   * a zero divisor reached *inside* a compiled loop (the guard/side exit),
--   * INT64_MIN / -1 and INT64_MIN % -1 (the helpers' overflow special case),
--   * unsigned operands, where the same arithmetic identity must wrap,
--   * remainder-first and far-apart operand orders, which must keep working,
--   * JIT/interpreter parity and that the loops actually compile.
--
-- The models are plain Lua number arithmetic (no cdata), so a change in the
-- recorder cannot move them.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")
local ffi = require("ffi")
local bit = require("bit")

local I = ffi.typeof("int64_t")
local U = ffi.typeof("uint64_t")
local INT64_MIN = "-9223372036854775808LL"
local UINT64_HIGH = "9223372036854775808ULL"

-- Truncating quotient and remainder, computed with plain numbers (all inputs
-- in the small range used below stay exact in a double).
local function model(a, b)
  local q = a / b
  q = q < 0 and math.ceil(q) or math.floor(q)
  return q, a - q * b
end

-- Keeps a loop sum bounded and exact: the FFI zero-divisor results are the
-- sign bit pattern, whose low 16 bits are 0, so a wrapping fold still checks
-- every other result bit that fits. The exact bit patterns are pinned by the
-- direct `tostring` assertions below.
local function fold(v)
  return bit.band(v, 0xffff)
end

-- One combined division/modulo step on cdata; returns the plain numbers.
local function step_i64(a, b)
  return tonumber(a / b), tonumber(a % b)
end
local function step_u64(a, b)
  return tonumber(a / b), tonumber(a % b)
end

-- Loops whose divisor sequence contains 0, so a zero divisor is hit while the
-- trace is running: the guard must exit and the interpreter must still return
-- the documented FFI result.
local function pair_loop_i64(n, first_mod)
  local acc = 0
  for i = 1, n do
    local a = I(i * 37 - 100)
    local b = I(i % 7 - 3)  -- -3 .. 3, hits 0 at every 7th value
    if first_mod then
      local r = tonumber(a % b)
      local q = tonumber(a / b)
      acc = acc + fold(q) + fold(r)
    else
      local q = tonumber(a / b)
      local r = tonumber(a % b)
      acc = acc + fold(q) + fold(r)
    end
  end
  return acc
end

local function pair_loop_u64(n)
  local acc = 0
  for i = 1, n do
    local a = U(i * 37)
    local b = U(i % 5)  -- 0 .. 4, hits 0 every 5th value
    acc = acc + fold(tonumber(a / b)) + fold(tonumber(a % b))
  end
  return acc
end

local function pair_loop_model(n, unsigned)
  local acc = 0
  for i = 1, n do
    local a = unsigned and i * 37 or i * 37 - 100
    local b = unsigned and i % 5 or i % 7 - 3
    if b == 0 then  -- FFI div/mod by zero yields the sign bit pattern in both:
      acc = acc + fold(0) + fold(0)  -- its low 16 bits are 0.
    else
      local q, r = model(a, b)
      acc = acc + fold(q) + fold(r)
    end
  end
  return acc
end

-- ---------------------------------------------------------------------------
-- Direct edge cases.
-- ---------------------------------------------------------------------------

local cases = {
  { 7, 2 }, { 7, -2 }, { -7, 2 }, { -7, -2 },
  { 1, 1 }, { -1, 1 }, { 0, 5 }, { 0, -5 },
  { 1000003, 1000 }, { 1000003, -1000 },
  { 4294967296, 3 }, { -4294967296, 3 },  -- past int32
  { 1099511627776, 7 }, { -1099511627776, 7 },
}
for _, c in ipairs(cases) do
  local a, b = c[1], c[2]
  local q, r = step_i64(I(a), I(b))
  local mq, mr = model(a, b)
  h.eq(q, mq, "int64 quotient of " .. a .. " / " .. b)
  h.eq(r, mr, "int64 remainder of " .. a .. " % " .. b)
  h.eq(q * b + r, a, "int64 quotient*divisor + remainder == dividend for "
       .. a .. " / " .. b)
end

-- The helper special cases: INT64_MIN / -1 saturates, INT64_MIN % -1 is 0.
local min = ffi.new("int64_t", -9223372036854775807LL - 1)
h.eq(tostring(min / I(-1)), INT64_MIN,
  "INT64_MIN / -1 saturates to INT64_MIN")
h.eq(tostring(min % I(-1)), "0LL", "INT64_MIN % -1 is 0")
h.eq(tostring(min / I(1)), INT64_MIN, "INT64_MIN / 1 is INT64_MIN")
h.eq(tostring(min % I(1)), "0LL", "INT64_MIN % 1 is 0")

-- Zero divisors keep the FFI result for both operations and both signs.
for _, a in ipairs({ 5, -5 }) do
  local q, r = step_i64(I(a), I(0))
  h.eq(q, -2^63, "int64 " .. a .. " / 0 yields the sign bit pattern")
  h.eq(r, -2^63, "int64 " .. a .. " % 0 yields the sign bit pattern")
end

-- Unsigned semantics, including the zero divisor and a high-bit dividend.
local uq, ur = step_u64(U(10), U(3))
h.eq(uq, 3, "uint64 quotient of 10 / 3")
h.eq(ur, 1, "uint64 remainder of 10 % 3")
h.eq(tostring(U(5) / U(0)), UINT64_HIGH, "uint64 / 0 yields the high bit")
h.eq(tostring(U(5) % U(0)), UINT64_HIGH, "uint64 % 0 yields the high bit")
h.eq(tostring(U(18446744073709551615ULL) / U(3)), "6148914691236517205ULL",
  "uint64 division keeps the full 64 bit quotient")
h.eq(tostring(U(18446744073709551615ULL) % U(3)), "0ULL",
  "uint64 remainder of the maximum value")

-- ---------------------------------------------------------------------------
-- Compiled loops: zero divisors inside the trace, both operand orders.
-- ---------------------------------------------------------------------------

local n = 4000
h.eq(pair_loop_i64(n, false), pair_loop_model(n, false),
  "compiled int64 div-then-mod loop matches the model, zero divisors included")
h.eq(pair_loop_i64(n, true), pair_loop_model(n, false),
  "compiled int64 mod-then-div loop matches the model, zero divisors included")
h.eq(pair_loop_u64(n), pair_loop_model(n, true),
  "compiled uint64 div/mod loop matches the model, zero divisors included")

-- The interpreter path must agree with the compiled path on these loops, and
-- the loops must really be traced (otherwise the rewrite is never reached).
h.eq(h.jit_consistent(pair_loop_i64, "pair_loop_i64", n, false),
  pair_loop_model(n, false),
  "int64 div/mod loop: JIT result matches the interpreter")
h.eq(h.jit_consistent(pair_loop_i64, "pair_loop_i64 mod-first", n, true),
  pair_loop_model(n, false),
  "int64 mod/div loop: JIT result matches the interpreter")
h.eq(h.jit_consistent(pair_loop_u64, "pair_loop_u64", n),
  pair_loop_model(n, true),
  "uint64 div/mod loop: JIT result matches the interpreter")
h.assert_traced(function() return pair_loop_i64(200, false) end,
  "pair_loop_i64")
h.assert_traced(function() return pair_loop_u64(200) end, "pair_loop_u64")

-- A far-apart pair (more than the 16 instruction reuse window) must stay
-- correct rather than sharing a distant quotient: the recorder falls back to
-- the ordinary modulo. The twenty interleaved mul/add ops push the division
-- out of the window.
local function far_apart(n_)
  local acc = 0
  for i = 1, n_ do
    local a = I(i * 13)
    local b = I(i % 4 + 1)
    local q = tonumber(a / b)
    local w = q
    w = w * 3 + 1
    w = w * 3 + 2
    w = w * 3 + 3
    w = w * 3 + 4
    w = w * 3 + 5
    w = w * 3 + 6
    w = w * 3 + 7
    w = w * 3 + 8
    w = w * 3 + 9
    w = w * 3 + 10
    local r = tonumber(a % b)
    acc = acc + q + r + w
  end
  return acc
end

local function far_apart_model(n_)
  local acc = 0
  for i = 1, n_ do
    local a = i * 13
    local b = i % 4 + 1
    local q, r = model(a, b)
    local w = q
    w = w * 3 + 1
    w = w * 3 + 2
    w = w * 3 + 3
    w = w * 3 + 4
    w = w * 3 + 5
    w = w * 3 + 6
    w = w * 3 + 7
    w = w * 3 + 8
    w = w * 3 + 9
    w = w * 3 + 10
    acc = acc + q + r + w
  end
  return acc
end

h.eq(far_apart(2000), far_apart_model(2000),
  "far-apart quotient/remainder pair matches the model")
h.eq(h.jit_consistent(far_apart, "far_apart", 2000), far_apart_model(2000),
  "far-apart quotient/remainder pair: JIT result matches the interpreter")

h.done()
