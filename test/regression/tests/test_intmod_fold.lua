-- Regression: strength-reducing an int32 modulo by a constant divisor
-- (src/lj_opt_fold.c, simplify_intmod_k).
--
-- `x % k` with an integer k is rewritten at record time so the trace never
-- calls lj_vm_modi: powers of two (and one) become AND, -1 becomes 0, and
-- every other divisor uses a ceil-magic reciprocal
--
--   q = (int64_t)x * m >> (32+s);  r = x - q*|k|;  r in [0, |k|]
--
-- followed by a sign fixup that turns r into Lua's floor modulo (the result
-- follows the divisor, not the dividend). The fixup for a positive k is a
-- three-operation select: (r - |k|) >> 31 is -1 while r < |k| and 0 for the
-- exact-multiple value r == |k|, so r & that mask is r or 0.
--
-- These assertions pin every edge the rewrite has to get right:
--
--   * all divisors classes: 1, -1, powers of two (both signs, up to
--     INT_MIN), small non-power-of-two values, and the largest int32 values
--     where the magic multiplier sits near 2^32,
--   * dividends at the int32 boundaries, negatives, exact multiples and
--     near-multiples (the r == |k| fixup),
--   * Lua floor-modulo semantics for a negative divisor,
--   * JIT/interpreter parity plus an independent double-arithmetic model,
--   * the folded traces contain no IR_MOD and a variable divisor keeps one
--     (so the check cannot silently stop testing anything).
--
-- The dividends are loaded from an int32_t FFI array: an interpreted Lua
-- number stays a double, but an int32 load keeps the dividend an IRT_INT, so
-- the recorder really emits IR_MOD for `x % k`.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")
local ffi = require("ffi")
local bit = require("bit")

local INT_MAX = 2147483647
local INT_MIN = -2147483648

-- Divisor classes, positive and negative. Large entries pin the magic search
-- at its upper end (m <= 2^32) and the INT_MIN power-of-two special case.
local divs = {
  1, -1,
  2, -2, 4, -4, 8, -8, 16, -16, 256, -256, 65536, -65536,
  1073741824, -1073741824, INT_MIN,
  3, -3, 5, -5, 7, -7, 10, -10, 11, -11, 26, -26, 31, -31,
  100, -100, 251, -251, 253, -253, 1000, -1000,
  INT_MAX, -INT_MAX, 1000000007, -1000000007,
  715827883, -715827883, 1431655766, -1431655766, 536870911, -536870911,
}

-- Boundary values, exact multiples/near-multiples of the divisors above, and
-- a seeded random block. The multiples matter: r == |k| is the one value the
-- positive-k select maps to zero.
local vals = {
  0, 1, -1, 2, -2, 3, -3, 4, -4, 5, -5, 6, -6, 7, -7, 8, -8, 9, -9, 10,
  -10, 11, -11, 12, -12, 13, -13, 26, -26, 31, -31, 100, -100, 251, -251,
  253, -253, 1000, -1000,
  INT_MAX, INT_MAX - 1, -INT_MAX, INT_MIN, INT_MIN + 1,
  1073741824, -1073741824, 2147483646, -2147483646,
  1000000007, -1000000007, 715827883, -715827883,
  1431655766, -1431655766, 536870911, -536870911,
  1431655765, -1431655765, 2000000000, -2000000000,
}
do
  -- Exact multiples of a few divisors, in both signs, plus their neighbours.
  for _, k in ipairs({3, 7, 11, 26, 251, 253, 1000, 1000000007}) do
    local q = math.floor(INT_MAX / k)
    vals[#vals+1] = k * q
    vals[#vals+1] = -(k * q)
    vals[#vals+1] = k * q - 1
    vals[#vals+1] = -(k * q) + 1
    vals[#vals+1] = k
    vals[#vals+1] = -k
  end
  math.randomseed(20261214)
  for _ = 1, 200 do
    local u = math.random(0, 4294967295)
    vals[#vals+1] = u >= 2147483648 and u - 4294967296 or u
  end
end

local arr = ffi.new("int32_t[?]", #vals)
for i = 1, #vals do arr[i-1] = vals[i] end
local n = #vals

-- Independent floor-modulo model in plain double arithmetic. For int32
-- operands the quotient is within 1/|k| of an integer, which is far more
-- than the double rounding error of a/k (|a| < 2^31 < 2^53), so the integer
-- truncation below is exact.
local function refmod(a, k)
  local q = a / k
  q = q >= 0 and math.floor(q) or math.ceil(q)   -- truncation toward zero
  local r = a - q * k
  if r ~= 0 and ((r < 0) ~= (k < 0)) then r = r + k end  -- floor modulo
  return r
end

-- One flat loop per divisor: the loop index and the FFI load are int32, so
-- the trace records `int MOD` for x % k (before the fold). Two accumulators
-- (an exact sum and a mixed bit history) make a single wrong remainder very
-- unlikely to cancel out.
-- Keep every generated closure/prototype alive until the codegen contract
-- scan below. Otherwise GC timing could collect one between jit.flush() and
-- foreach_ir(), discarding traces before they are inspected.
local keep_make = {}
local function make(k)
  local src = "return function(p, n) local s, h = 0, 0 " ..
    "for i = 0, n-1 do local r = p[i] % " .. k ..
    " s = s + r h = bit.bxor(h, r * (i + 1)) end return s, h end"
  local f = assert(loadstring(src))()
  keep_make[#keep_make + 1] = f
  return f
end

local function model(p, nn, k)
  local s, h = 0, 0
  for i = 0, nn - 1 do
    local r = refmod(p[i], k)
    s = s + r
    h = bit.bxor(h, r * (i + 1))
  end
  return s, h
end

-- ---------------------------------------------------------------------------
-- JIT/interpreter parity and an independent model for every divisor class.
-- ---------------------------------------------------------------------------
for _, k in ipairs(divs) do
  local f = make(k)
  local got = h.jit_consistent(function(p, nn)
    local s, hh = f(p, nn)
    return s .. ":" .. hh
  end, "x % " .. k, arr, n)
  local ms, mh = model(arr, n, k)
  h.eq(got, ms .. ":" .. mh,
       "x % " .. k .. ": sum and mixed history match the floor-modulo model")
end

-- Direct pinned values (classic C-vs-Lua mistakes), evaluated in a hot loop
-- with constant dividends via the same int32 array.
do
  local cases = {
    {1, -2, -1}, {1, 2, 1}, {-1, 2, 1}, {-1, -2, -1},
    {-5, 3, 1}, {5, -3, -1}, {-5, -3, -2}, {5, 3, 2},
    {INT_MIN, 3, 1}, {INT_MAX, 3, 1}, {INT_MIN, -3, -2}, {INT_MAX, -3, -2},
    {INT_MIN, -1, 0}, {INT_MIN, 1, 0}, {INT_MIN, INT_MIN, 0},
    {INT_MAX, INT_MIN, -1}, {INT_MAX, INT_MAX, 0},
    {INT_MAX, 1000000007, 147483633}, {-INT_MAX, 1000000007, 852516374},
  }
  for _, c in ipairs(cases) do
    h.eq(refmod(c[1], c[2]), c[3], "model " .. c[1] .. " % " .. c[2])
  end
  for _, c in ipairs(cases) do
    local a, k, want = c[1], c[2], c[3]
    local one = ffi.new("int32_t[1]", a)
    local f = make(k)
    local got = h.jit_consistent(f, "pinned " .. a .. " % " .. k, one, 1)
    h.eq(got, want, a .. " % " .. k .. " == " .. want)
  end
end

-- ---------------------------------------------------------------------------
-- The codegen contract: constant divisors are gone from the IR, a variable
-- divisor still records IR_MOD. This is what makes the timing win real.
-- ---------------------------------------------------------------------------
local function load_vmdef()
  local exe = arg and arg[-1]
  local bindir = exe and exe:match("^(.*)[/\\]")
  local paths = { dir .. "/../../../src/jit/vmdef.lua" }
  if bindir then table.insert(paths, 1, bindir .. "/jit/vmdef.lua") end
  for _, path in ipairs(paths) do
    local chunk = loadfile(path)
    if chunk then
      local ok, vmdef = pcall(chunk)
      if ok and type(vmdef) == "table" and vmdef.irnames then
	return vmdef.irnames
      end
    end
  end
  return require("jit.vmdef").irnames
end

local function foreach_ir(fn)
  local ju = require("jit.util")
  local irnames = load_vmdef()
  local tr = 0
  while tr < 10000 do
    tr = tr + 1
    local info = ju.traceinfo(tr)
    if not info then break end
    for ins = 1, info.nins do
      local _, ot, op1, op2 = ju.traceir(tr, ins)
      local name = irnames:sub(6 * (ot >> 8) + 1, 6 * (ot >> 8) + 6)
      if name == "MOD   " then
	if fn(tr, ins, op1, op2) then return true end
      end
    end
  end
  return false
end

-- The magic fold itself is 64-bit only (a 32-bit build would need the split
-- pass and is deliberately left on the helper).
local is64 = jit.arch == "x64" or jit.arch:find("64", 1, true) ~= nil
if is64 then
  jit.flush()
  for _, k in ipairs(divs) do
    make(k)(arr, n)
  end
  h.ok(h.trace_count() > 0, "constant-divisor loops recorded traces")
  h.ok(not foreach_ir(function() return true end),
       "no IR_MOD is left for any constant-divisor loop")
end

-- Control: a variable divisor must still record IR_MOD, otherwise the check
-- above would pass on a build that simply did not record anything. The
-- divisor has to be an int32 load as well: `x % y` only narrows to IR_MOD
-- when both operands are already integer TRefs, and a Lua number parameter
-- would lower to num DIV/FLOOR/MUL/SUB instead.
do
  local divs_arr = ffi.new("int32_t[?]", n)
  for i = 1, n do divs_arr[i-1] = (i % 7) + 3 end
  local f = function(p, dv, nn)
    local s = 0
    for i = 0, nn - 1 do s = s + p[i] % dv[i] end
    return s
  end
  jit.flush()
  for rep = 1, 30 do
    f(arr, divs_arr, n)
  end
  local seen = foreach_ir(function() return true end)
  h.ok(seen, "a variable divisor still records IR_MOD")
  local want = 0
  for i = 0, n - 1 do want = want + refmod(arr[i], divs_arr[i]) end
  local got = h.jit_consistent(f, "variable divisor", arr, divs_arr, n)
  h.eq(got, want, "variable divisor result matches the model")
end

h.done()
