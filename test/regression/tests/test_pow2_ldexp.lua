-- Regression: constant-base `2 ^ e` and `math.pow(2, e)` with an integer
-- exponent are lowered to IR_LDEXP, which synthesizes the exact power of two
-- without calling libm pow(). The interpreter still calls pow(), so the JIT
-- result must match it bit for bit across normal, subnormal, overflow and
-- full-int32 exponents, for both the runtime fast function and the `^`
-- operator. Plain `==` hides the sign of zero and treats every NaN as
-- different, so comparisons handle those two cases explicitly.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local function bits(v)
  if v ~= v then return "nan" end
  if v == 0 then return 1 / v < 0 and "-0" or "0" end
  return string.format("%a", v)
end

local function same_value(a, b)
  if a ~= a then return b ~= b end
  if a == 0 then return b == 0 and (1 / a) == (1 / b) end
  return a == b
end

local function pow_loop(n)
  local out = {}
  for i = 1, n do out[i] = math.pow(2, i % 2200 - 1100) end
  return out
end

local function oppow_loop(n)
  local out = {}
  for i = 1, n do out[i] = 2 ^ (i % 2200 - 1100) end
  return out
end

local function wide_pow(n)
  local out = {}
  for i = 1, n do
    out[i] = math.pow(2, bit.band(i * 1000003, 0x7fffffff) - 0x40000000)
  end
  return out
end

local function wide_op(n)
  local out = {}
  for i = 1, n do
    out[i] = 2 ^ (bit.band(i * 1000003, 0x7fffffff) - 0x40000000)
  end
  return out
end

local function other_base(n)
  local out = {}
  for i = 1, n do out[i] = math.pow(3, i % 20) end
  return out
end

local function check(fn, label, n)
  jit.flush()
  jit.off()
  local ref = fn(n)
  jit.on()
  jit.flush()
  local got
  for _ = 1, 30 do got = fn(n) end
  local nbad, first = 0, nil
  for i = 1, #ref do
    if not same_value(ref[i], got[i]) then
      nbad = nbad + 1
      if not first then first = i end
    end
  end
  h.eq(nbad, 0, label ..
    (first and (" (first mismatch at " .. first .. ": " ..
      bits(ref[first]) .. " vs " .. bits(got[first]) .. ")") or ""))
end

check(pow_loop, "math.pow(2, integer) matches interpreter", 2200)
check(oppow_loop, "2 ^ integer matches interpreter", 2200)
check(wide_pow, "math.pow(2, full int32 exponent) matches interpreter", 2000)
check(wide_op, "2 ^ full int32 exponent matches interpreter", 2000)
check(other_base, "non-power-of-two base still matches interpreter", 2000)

h.eq(math.pow(2, 10), 1024, "math.pow(2, 10) is 1024")
h.eq(2 ^ 10, 1024, "2 ^ 10 is 1024")
h.eq(math.pow(2, -1), 0.5, "math.pow(2, -1) is 0.5")
h.eq(bits(math.pow(2, -1074)), bits(2 ^ -1074), "smallest subnormal result")
h.eq(math.pow(2, -1075), 0, "below smallest subnormal underflows to zero")
h.eq(math.pow(2, 1023), 2 ^ 1023, "top normal power of two")
h.eq(bits(math.pow(2, 1024)), bits(1 / 0), "above top normal overflows")
h.eq(math.pow("2", 3), 8, "string base coercion still works")
h.eq(2 ^ "3", 8, "string exponent coercion still works")

-- Pin the lowering itself: without it the result checks above still pass
-- through libm pow(), but the IR_POW call comes back and the speedup vanishes.
if jit.arch == "x64" then
  local ju = require("jit.util")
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
  local function opname(o)
    return irnames:sub(6 * o + 1, 6 * o + 6)
  end
  local function count_ir(fn, want)
    jit.flush()
    for _ = 1, 40 do fn(300) end
    local nldexp, npow = 0, 0
    for tr = 1, 64 do
      local info = ju.traceinfo(tr)
      if not info then break end
      for ins = 1, info.nins do
        local _, ot = ju.traceir(tr, ins)
        local name = opname(ot >> 8)
        if name == "LDEXP " then nldexp = nldexp + 1 end
        if name == "POW   " or name == "POW " then npow = npow + 1 end
      end
    end
    h.ok(nldexp > 0, want .. ": compiled trace contains IR_LDEXP")
    h.eq(npow, 0, want .. ": compiled trace no longer emits IR_POW")
  end
  count_ir(pow_loop, "math.pow")
  count_ir(oppow_loop, "pow operator")
end

h.done()
