-- Regression: narrowing of numeric modulo in src/lj_opt_narrow.c.
--
-- A `%` with a constant integral number divisor, or with a runtime number
-- divisor observed as a nonzero int32, is lowered to integer IR_MOD instead of
-- num DIV/FLOOR/MUL/SUB. A runtime divisor is specialized with an equality
-- guard and an integral number dividend is narrowed with a checked conversion
-- (or recovered from its CONV.num.int). The checks below pin:
--
--   * JIT/interpreter parity and independent floor-modulo results for constant
--     and runtime integral divisors (positive/negative, power-of-two and
--     non-power-of-two, int32 boundaries),
--   * guard exits when the divisor changes between or within calls, when the
--     divisor is fractional/zero/huge, and when the dividend changes from
--     integral to fractional,
--   * sign, -0.0, zero-divisor NaN, infinity, string-coercion and out-of-int32
--     fallback semantics,
--   * the IR contract: integral divisor traces have no DIV/FPMATH, while a
--     fractional dividend keeps the FP fallback.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local INT_MIN = -2147483648
local INT_MAX = 2147483647

-- Independent floor-modulo model in double arithmetic; never uses `%`.
local function refmod(a, b)
  local q = a / b
  q = q >= 0 and math.floor(q) or math.ceil(q)
  local r = a - q * b
  if r ~= 0 and ((r < 0) ~= (b < 0)) then r = r + b end
  return r
end

-- Constant number divisor with a Lua arithmetic dividend: `i * 7 - 100` is a
-- num in the single-number build, so the constant divisor must itself be
-- narrowed before the dividend can use the int32 modulo fold.
local function const_scaled(n)
  local s = 0
  for i = 1, n do
    local x = i * 7 - 100
    s = s + (x % 26)
  end
  return s
end

local function const_model(n, d)
  local s = 0
  for i = 1, n do s = s + refmod(i * 7 - 100, d) end
  return s
end

local function runtime_scaled(n, d)
  local s = 0
  for i = 1, n do
    local x = i * 7 - 100
    s = s + (x % d)
  end
  return s
end

h.eq(const_scaled(0), 0, "const_scaled with no iterations is 0")
h.eq(const_scaled(1000), const_model(1000, 26),
     "constant divisor matches the floor-modulo model")
h.eq(h.jit_consistent(const_scaled, "const_scaled", 1000),
     const_model(1000, 26), "const_scaled JIT matches model")

local runtime_divs = {
  1, -1, 2, -2, 3, -3, 7, -7, 26, -26, 255, -255,
  1000000007, -1000000007, INT_MAX, -INT_MAX, INT_MIN,
}
for _, d in ipairs(runtime_divs) do
  local want = const_model(400, d)
  h.eq(runtime_scaled(400, d), want,
       "runtime divisor " .. d .. " matches the model")
  h.eq(h.jit_consistent(runtime_scaled, "runtime divisor " .. d, 400, d),
       want, "runtime divisor " .. d .. ": JIT matches the model")
end

-- Constant INT_MIN divisor pins the negative power-of-two sign fixup with a
-- positive dividend: every 0 < i < 2^31 maps to i - 2^31.
local function const_intmin(n)
  local s = 0
  for i = 1, n do s = s + (i % INT_MIN) end
  return s
end
h.eq(const_intmin(100), -214748359750,
     "positive values under INT_MIN divisor")
h.eq(h.jit_consistent(const_intmin, "const_intmin", 100), -214748359750,
     "const_intmin JIT matches interpreter")

-- A divisor that changes between calls and within a loop must take its guard
-- exit and still produce exact interpreter results.
local function varying_runs(n)
  local s = 0
  for r = 1, 40 do
    local d = (r % 2 == 0) and 7 or -7
    for i = 1, n do s = s + ((i * 3 - 40) % d) end
  end
  return s
end
local function varying_runs_model(n)
  local s = 0
  for r = 1, 40 do
    local d = (r % 2 == 0) and 7 or -7
    for i = 1, n do s = s + refmod(i * 3 - 40, d) end
  end
  return s
end
h.eq(h.jit_consistent(varying_runs, "varying runs", 20),
     varying_runs_model(20), "changing divisor across traces matches model")

local function divisor_table(n, ds)
  local s = 0
  for i = 1, n do
    local d = ds[(i - 1) % #ds + 1]
    s = s + ((i * 5 - 20) % d)
  end
  return s
end
local ds = { 7, -7, 3, 1, 26, -26, 2, 9 }
local function divisor_table_model(n)
  local s = 0
  for i = 1, n do
    local d = ds[(i - 1) % #ds + 1]
    s = s + refmod(i * 5 - 20, d)
  end
  return s
end
h.eq(h.jit_consistent(divisor_table, "divisor table", 400, ds),
     divisor_table_model(400), "changing integral divisor matches model")

-- Integral observed dividend followed by fractional/negative side exits.
local function lhs_changes(n)
  local s = 0
  for i = 1, n do
    local x = i
    if i % 7 == 0 then x = i + 0.25 end
    if i % 11 == 0 then x = -i end
    s = s + (x % 13)
  end
  return s
end
local function lhs_changes_model(n)
  local s = 0
  for i = 1, n do
    local x = i
    if i % 7 == 0 then x = i + 0.25 end
    if i % 11 == 0 then x = -i end
    s = s + refmod(x, 13)
  end
  return s
end
h.eq(h.jit_consistent(lhs_changes, "lhs changes", 600),
     lhs_changes_model(600), "integer/fractional dividend changes match model")

-- Fractional dividend with an integral divisor must stay on the FP path.
local function frac_mod(n)
  local s = 0
  for i = 1, n do s = s + ((i + 0.3) % 7) end
  return s
end
local function frac_mod_model(n)
  local s = 0
  for i = 1, n do s = s + refmod(i + 0.3, 7) end
  return s
end
h.eq(h.jit_consistent(frac_mod, "frac_mod", 600), frac_mod_model(600),
     "fractional dividend matches model")

-- Special values: zero divisor NaN, infinities, int32 edges, out-of-range
-- integers, negative zero and string operands.
local function one_mod(a, b, n)
  local s = 0
  for i = 1, n do s = s + (a % b) end
  return s
end
local special_cases = {
  {-0.0, 7}, {0.0, -7}, {-0.0, -7}, {7, 0}, {-7, 0}, {0, 0}, {1, 0},
  {0, -0.0}, {INT_MAX, 7}, {INT_MAX + 1.0, 7},
  {INT_MIN, 7}, {INT_MIN - 1.0, 7},
  {INT_MAX, INT_MIN}, {INT_MIN, INT_MIN},
  {math.huge, 7}, {-math.huge, 7}, {math.huge, -7},
  {7, math.huge}, {7, -math.huge}, {math.huge, math.huge},
  {math.huge - math.huge, 7}, {16, 2.5}, {-16, -2.5},
}
for _, c in ipairs(special_cases) do
  local a, b = c[1], c[2]
  h.jit_consistent(one_mod, "special " .. tostring(a) .. " % " .. tostring(b),
                   a, b, 30)
end
h.ok(one_mod(-0.0, 7, 30) == 0 and 1 / one_mod(-0.0, 7, 30) == math.huge,
     "-0.0 % 7 produces positive zero")

local function string_mod(a, b, n)
  local s = 0
  for i = 1, n do s = s + (a % b) end
  return s
end
h.eq(h.jit_consistent(string_mod, "string 17 % 5", "17", "5", 80), 160,
     "string operands 17 % 5")
h.eq(h.jit_consistent(string_mod, "string -17 % 5", "-17", "5", 80), 240,
     "string operands -17 % 5")
h.eq(h.jit_consistent(string_mod, "string 17 % -5", "17", "-5", 80), -240,
     "string operands 17 % -5")
h.eq(h.jit_consistent(string_mod, "string 17.5 % 5", "17.5", "5", 80), 200,
     "fractional string operands 17.5 % 5")

-- IR contract: after flushing, integral constant/runtime divisor loops emit
-- no DIV or FPMATH; the fractional dividend fallback still emits both.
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

local function count_ir()
  local ju = require("jit.util")
  local irnames = load_vmdef()
  local counts = {}
  local tr = 0
  while tr < 64 do
    tr = tr + 1
    local info = ju.traceinfo(tr)
    if not info then break end
    for ins = 1, info.nins do
      local _, ot = ju.traceir(tr, ins)
      local name = irnames:sub(6 * (ot >> 8) + 1, 6 * (ot >> 8) + 6)
      counts[name] = (counts[name] or 0) + 1
    end
  end
  return counts
end

jit.flush()
for _ = 1, 40 do
  const_scaled(500)
  runtime_scaled(500, 26)
end
h.ok(h.trace_count() > 0, "integral divisor loops recorded traces")
local int_counts = count_ir()
h.eq(int_counts["DIV   "] or 0, 0, "integral divisor traces contain no DIV")
h.eq(int_counts["FPMATH"] or 0, 0,
     "integral divisor traces contain no FPMATH")

jit.flush()
for _ = 1, 40 do frac_mod(500) end
h.ok(h.trace_count() > 0, "fractional dividend loop recorded traces")
local fp_counts = count_ir()
h.ok((fp_counts["DIV   "] or 0) > 0, "fractional divisor fallback keeps DIV")
h.ok((fp_counts["FPMATH"] or 0) > 0,
     "fractional divisor fallback keeps FPMATH")

h.done()
