-- Regression: math.ldexp() must return exactly what the interpreter returns,
-- for every exponent the optimized trace path can see.
--
-- On x86-64 a compiled math.ldexp(m, e) whose exponent is a narrowed integer
-- (IR_CONV num.int) is assembled as a MULSD by a synthesized power of two,
-- with a branch to the generic x87 FSCALE sequence for exponents outside the
-- normal double range (-1022 .. 1023). Both paths must agree with the
-- interpreter bit for bit, including the subnormal, overflow, signed zero,
-- infinity and NaN edges. Plain `==` hides the sign of zero and treats every
-- NaN as different, so the comparison handles those two cases explicitly;
-- every other pair of double values compares equal only when the bit patterns
-- are identical.
--
-- The exponent shapes below (i % k arithmetic, bit.* results) stay integers in
-- the recorder, which is what makes IR_LDEXP take the optimized path. The
-- fractional and table-load shapes intentionally keep the x87 path, so the
-- fallback is covered even if the fast path disappears.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

-- Fingerprint of one double: identical bits compare identical.
local function bits(v)
  if v ~= v then return "nan" end
  if v == 0 then return 1 / v < 0 and "-0" or "0" end
  return string.format("%a", v)
end

-- Bit-exact equality of two doubles: `==` distinguishes every pair of values
-- except the NaN family and the two zeros, which are checked explicitly.
local function same_value(a, b)
  if a ~= a then return b ~= b end
  if a == 0 then return b == 0 and (1 / a) == (1 / b) end
  return a == b
end

-- Exponent shapes. `fast` stays inside the normal range; `boundary` and
-- `mixed` straddle both range limits, so the fast and slow code paths both run
-- inside one trace; `far` only ever leaves the range and `frac` is not an
-- integer at all, keeping the x87 sequence alive.
local function fast(m, n)
  local out = {}
  for i = 1, n do out[i] = math.ldexp(m, i % 2000 - 1000) end
  return out
end

local function mixed(m, n)
  local out = {}
  for i = 1, n do out[i] = math.ldexp(m, bit.bxor(i * 37, -i)) end
  return out
end

local function boundary(m, n)
  local out = {}
  for i = 1, n do out[i] = math.ldexp(m, i % 4000 - 2000) end
  return out
end

local function wide(m, n)
  local out = {}
  for i = 1, n do
    out[i] = math.ldexp(m, bit.band(i * 1000003, 0x7fffffff) - 0x40000000)
  end
  return out
end

local function far(m, n)
  local out = {}
  for i = 1, n do out[i] = math.ldexp(m, i % 4000 + 100000) end
  return out
end

local tbl = {}
for i = 1, 4096 do tbl[i] = i * 3 - 6000 end
local function tabled(m, n)
  local out = {}
  for i = 1, n do out[i] = math.ldexp(m, tbl[i]) end
  return out
end

local function frac(m, n)
  local out = {}
  for i = 1, n do out[i] = math.ldexp(m, i / 4) end
  return out
end

-- Interpreter reference (jit.off) vs a compiled trace. Reports the first
-- differing exponent instead of dumping the whole sequence.
local traced = false
local function same(fn, label, ...)
  jit.flush()
  jit.off()
  local ref = fn(...)
  jit.on()
  jit.flush()
  local got = ref
  for _ = 1, 30 do got = fn(...) end
  if h.trace_count() > 0 then traced = true end
  local nbad, first = 0, nil
  for i = 1, #ref do
    if not same_value(ref[i], got[i]) then
      nbad = nbad + 1
      if not first then first = i end
    end
  end
  h.eq(nbad, 0, label ..
    (first and (" (first mismatch at index " .. first .. ": " ..
      bits(ref[first]) .. " vs " .. bits(got[first]) .. ")") or ""))
end

-- Mantissas at the interesting edges: normal, subnormal, zero, infinity, NaN,
-- and values whose scaling overflows or underflows at the range boundaries.
local mants = {
  1.5, -1.5, 1, -1, 0.1, 1e308, -1e308, 2.2250738585072014e-308,
  5e-324, -5e-324, 3e-322, 1.7976931348623157e308,
  0, -0, 1 / 0, -1 / 0, 0 / 0, 2 ^ -1022, 2 ^ -1074, 2 ^ 1023,
}
for _, x in ipairs(mants) do
  local tag = bits(x)
  same(fast, "ldexp fast path in range: " .. tag, x, 2000)
  same(boundary, "ldexp across both range limits: " .. tag, x, 4000)
  same(mixed, "ldexp alternating in/out of range: " .. tag, x, 2000)
  same(wide, "ldexp full int32 exponent range: " .. tag, x, 2000)
  same(far, "ldexp slow path only: " .. tag, x, 4000)
  same(tabled, "ldexp loaded integer exponent: " .. tag, x, 3000)
  -- Fractional exponents keep the x87 truncation behaviour.
  same(frac, "ldexp fractional exponent: " .. tag, x, 400)
end

-- Pinned values at the boundaries of the synthesized power of two.
h.eq(math.ldexp(1.5, 0), 1.5, "ldexp with a zero exponent is the mantissa")
h.eq(math.ldexp(1.5, 1023), 1.5 * 2 ^ 1023, "ldexp at the top of the in-range exponents")
h.eq(math.ldexp(1.5, -1022), 1.5 * 2 ^ -1022, "ldexp at the bottom of the in-range exponents")
h.eq(math.ldexp(1, 1024), 1 / 0, "ldexp one above the fast path overflows")
h.eq(math.ldexp(1, -1074), 2 ^ -1074, "ldexp to the smallest subnormal")
h.eq(math.ldexp(1, -1075), 0, "ldexp below the smallest subnormal underflows")
h.eq(bits(math.ldexp(-0, 5)), "-0", "ldexp keeps the sign of a negative zero")
h.eq(bits(math.ldexp(-1, 5000)), "-inf", "ldexp overflows to negative infinity")
h.eq(math.ldexp(0, -5000), 0, "ldexp of zero stays zero")
h.eq(bits(math.ldexp(1 / 0, -5000)), "inf", "ldexp of infinity stays infinity")
h.eq(bits(math.ldexp(0 / 0, 5)), "nan", "ldexp of NaN stays NaN")

-- Guard the codegen itself: the x86-64 assembler must emit the MOVQ+MULSD fast
-- path next to the FSCALE fallback for the IR_LDEXP traces. Without this the
-- result checks above would still pass if the optimization silently stopped
-- being applied (the x87 sequence is correct, just slow).
if jit.arch == "x64" then
  local ju = require("jit.util")
  -- The generated opcode table is not on the default package.path: load it
  -- from the tree (or next to the interpreter) like the other IR-pinning
  -- regression tests do.
  local function load_vmdef()
    local exe = arg and arg[-1]
    local bindir = exe and exe:match("^(.*)[/\\]")
    local paths = { dir .. "/../../../src/jit/vmdef.lua" }
    if bindir then table.insert(paths, 1, bindir .. "/jit/vmdef.lua") end
    for _, path in ipairs(paths) do
      local chunk = loadfile(path)
      if chunk then
        local ok2, vmdef = pcall(chunk)
        if ok2 and type(vmdef) == "table" and vmdef.irnames then return vmdef end
      end
    end
    return require("jit.vmdef")
  end
  local irnames = load_vmdef().irnames
  local function hex(mc)
    return (mc:gsub(".", function(c) return string.format("%02x", c:byte()) end))
  end
  jit.flush()
  for _ = 1, 40 do fast(1.5, 300) end
  local nldexp, nfast, nslow = 0, 0, 0
  for tr = 1, 64 do
    local info = ju.traceinfo(tr)
    if not info then break end
    local mc = ju.tracemc(tr)
    if mc then
      local has_ldexp = false
      for ins = 1, info.nins do
        local _, ot = ju.traceir(tr, ins)
        local o = ot >> 8
        if irnames:sub(6 * o + 1, 6 * o + 6) == "LDEXP " then
          has_ldexp = true
        end
      end
      if has_ldexp then
        nldexp = nldexp + 1
        local s = hex(mc)
        -- movq to an FPR from a GPR (66 REX.W 0F 6E) right before a MULSD.
        if s:find("664[89abcdef]0f6e..f20f59") then nfast = nfast + 1 end
        if s:find("d9fd") then nslow = nslow + 1 end  -- fscale
      end
    end
  end
  h.ok(nldexp > 0, "ldexp: compiled traces contain IR_LDEXP")
  h.eq(nfast, nldexp, "ldexp: every IR_LDEXP trace uses the MOVQ+MULSD fast path")
  h.eq(nslow, nldexp, "ldexp: every IR_LDEXP trace keeps the FSCALE fallback")
end

h.ok(traced, "ldexp sequences were compiled by the JIT")
h.done()
