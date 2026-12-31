-- Regression: buffer-chain folds for lj_strfmt_putfxint() length/bytes.
--
-- string.format() with width-padded decimal or hex specifiers and
-- bit.tohex() record IRCALL_lj_strfmt_putfxint. When only #out or constant
-- string.byte() positions are observed, the optimizer now folds:
--   * plain %x/%X -> lj_strfmt_hex_len()
--   * fixed-fits %.Nx/%.NX (including bit.tohex) -> constant length + nibble
--     extraction for folded byte reads
--   * 32-bit width/ZERO decimal (%08d etc) -> lj_strfmt_int_len() + MAX(width)
-- These checks pin every shape against the interpreter and require the folded
-- traces to contain no buffer ops or putfxint call.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")
local bit = require("bit")
local band, bor, bxor, lshift, rshift, arshift =
  bit.band, bit.bor, bit.bxor, bit.lshift, bit.rshift, bit.arshift
local tohex = bit.tohex

local vals = {
  -2147483648, -2147483647, -1000000000, -65536, -32769, -256, -255,
  -129, -128, -17, -16, -15, -10, -9, -2, -1, 0, 1, 2, 9, 10, 15, 16, 17,
  99, 100, 255, 256, 1000, 9999, 10000, 65535, 65536, 12345678,
  2147483646, 2147483647,
}

-- Exercise the decimal and hex putfxint shapes over the whole value table,
-- including INT32_MIN, negatives whose sign-extended hex is 16 digits, zero,
-- precision smaller than the value (must not assume fixed precision), and
-- precision larger than the value (zero padding).
local fmt_specs = {
  "%08d", "%8d", "%9d", "%10d", "%11d", "%0d", "%3d", "%012d", "%-8d", "%+08d",
  "%x", "%X", "%08x", "%-8x", "%#x", "%+x", "% x",
  "%.0x", "%.1x", "%.2x", "%.4x", "%.8x", "%.8X", "%.15x", "%.16x",
  "%.20x", "%.0X", "%.4X", "%.16X",
}
for _, spec in ipairs(fmt_specs) do
  local function f(n)
    local s = 0
    local nv = #vals
    for i = 1, n do
      local str = string.format(spec, vals[(i - 1) % nv + 1])
      local l = #str
      if l > 0 then
        s = s + l * 100 + str:byte(1) + str:byte(math.floor((l + 1) / 2)) * 3
            + str:byte(l) * 7
      end
    end
    return s
  end
  h.eq(h.jit_consistent(f, "format " .. spec, 160), f(160),
    spec .. " JIT result matches interpreter")
end

-- Direct formatted values (not just sums) pin the exact zero/sign/padding
-- and upper/lowercase rules.
local fmt_cases = {
  { "%08d", -2147483648, "-2147483648" },
  { "%10d", -2147483648, "-2147483648" },
  { "%11d", -2147483648, "-2147483648" },
  { "%012d", -2147483648, "-02147483648" },
  { "%08d", 1234, "00001234" },
  { "%8d", 1234, "    1234" },
  { "%x", 0, "0" },
  { "%X", 0x1234abcd, "1234ABCD" },
  { "%x", -1, "ffffffffffffffff" },
  { "%.8x", 0, "00000000" },
  { "%.8x", 0x1234, "00001234" },
  { "%.2x", 0x1234, "1234" },
  { "%.16X", -1, "FFFFFFFFFFFFFFFF" },
  { "%.0x", 0, "" },
  { "%.0x", 1, "1" },
}
for _, c in ipairs(fmt_cases) do
  local spec, v, want = c[1], c[2], c[3]
  local function one(x) return string.format(spec, x) end
  h.eq(one(v), want, spec .. " interpreter value")
  h.eq(h.jit_consistent(one, spec .. " case", v), want,
    spec .. " case matches interpreter under JIT")
end

-- A positive loop lets SCEV prove nonnegative and drop the sign-extension of
-- the decimal/hex argument. Mixed %.8x and %.16X exercise static precision
-- length and string.byte nibble extraction (including the leading zero fill
-- of -i); %X/%x use the dynamic hex length helper.
local function fmt_bytes(n)
  local s = 0
  for i = 1, n do
    local a = string.format("pre[%08d]mid[%.8x]%.16X:%x:%X", i, i, -i, i, i)
    local l = #a
    s = s + l * 3 + a:byte(1) + a:byte(4) + a:byte(6) + a:byte(13) + a:byte(16)
        + a:byte(22) + a:byte(24) + a:byte(l) + (a:byte(-1) or 0)
  end
  return s
end
h.eq(h.jit_consistent(fmt_bytes, "format byte folding loop", 300),
  fmt_bytes(300), "formatted decimal/hex byte folding loop matches")

-- bit.tohex widths: default 8, zero width (empty only for zero), widths
-- below/above 8, padding above 16, negative widths for uppercase and the
-- 254 clamp. Both length-only (static constant) and byte reads are tested.
local widths = { false, 0, 1, 2, 3, 4, 7, 8, 9, 15, 16, 17, 20, 254 }
for _, w in ipairs(widths) do
  local function f(n)
    local s = 0
    local nv = #vals
    for i = 1, n do
      local v = vals[(i - 1) % nv + 1]
      local hx = w == false and tohex(v) or tohex(v, w)
      local l = #hx
      if l > 0 then
        s = s + l * 100 + hx:byte(1) + hx:byte(math.floor((l + 1) / 2)) * 3
            + hx:byte(l) * 7
      end
    end
    return s
  end
  h.eq(h.jit_consistent(f, "scalar tohex width " .. tostring(w), 100),
    f(100), "scalar bit.tohex width " .. tostring(w) .. " matches")
  if w ~= false and w ~= 0 then
    local function fn(n)
      local s = 0
      local nv = #vals
      for i = 1, n do
        local v = vals[(i - 1) % nv + 1]
        local hx = tohex(v, -w)
        local l = #hx
        s = s + l * 100 + hx:byte(1) + hx:byte(math.floor((l + 1) / 2)) * 3
            + hx:byte(l) * 7
      end
      return s
    end
    h.eq(h.jit_consistent(fn, "scalar tohex neg width " .. w, 100),
      fn(100), "scalar bit.tohex negative width " .. w .. " matches")
  end
end

-- Values built by masking/shifting exercise the static-fit bit bound: %.
-- specs whose bound exceeds 4*precision must fall back, while masks that fit
-- can fold. Byte reads verify the selected nibble and ASCII case.
local hex_forms = {
  function(v) return band(v, 255) end,
  function(v) return band(v, 4095) end,
  function(v) return band(v, 65535) end,
  function(v) return bor(band(v, 255), 16) end,
  function(v) return bxor(band(v, 1023), 255) end,
  function(v) return rshift(v, 24) end,
  function(v) return band(rshift(v, 16), 255) end,
  function(v) return band(lshift(v, 4), 4095) end,
  function(v) return band(arshift(v, 12), 255) end,
  function(v) return bor(lshift(band(v, 15), 8), band(rshift(v, 4), 15)) end,
  function(v) return v end,
}
for fi, op in ipairs(hex_forms) do
  for _, spec in ipairs({"%.2x", "%.3X", "%.4x", "%.8X", "%x", "%X", "%08d"}) do
    local function f(n)
      local s = 0
      local nv = #vals
      for i = 1, n do
        local str = string.format(spec, op(vals[(i - 1) % nv + 1]))
        local l = #str
        if l > 0 then
          s = s + l * 131 + str:byte(1) * 3
              + str:byte(math.floor((l + 1) / 2)) * 5 + str:byte(l) * 7
        end
      end
      return s
    end
    h.eq(h.jit_consistent(f, "form " .. fi .. " " .. spec, 120),
      f(120), "masked/shifted form " .. fi .. " " .. spec .. " matches")
  end
end

-- 64-bit cdata bit.tohex: default 16, masks for widths < 16, widths > 16
-- with leading zero fill (shift >= 64 nibble extraction), uppercase and
-- width 0/edge cases.
local cvals = {
  0LL, 1LL, -1LL, 0x0123456789abcdefLL, -0x0123456789abcdefLL,
  0xffffffffLL, 0x100000000LL, 0x8000000000000000LL, 0x7fffffffffffffffLL,
  0xffffffffffffffffLL,
}
local cwidths = { false, 0, 1, 2, 4, 7, 8, 9, 15, 16, 17, 20, 64, 254 }
for _, w in ipairs(cwidths) do
  local function f(n)
    local s = 0
    local nv = #cvals
    for i = 1, n do
      local v = cvals[(i - 1) % nv + 1]
      local hx = w == false and tohex(v) or tohex(v, w)
      local l = #hx
      if l > 0 then
        s = s + l * 100 + hx:byte(1) + hx:byte(math.floor((l + 1) / 2)) * 3
            + hx:byte(l) * 7
      end
    end
    return s
  end
  h.eq(h.jit_consistent(f, "cdata tohex width " .. tostring(w), 100),
    f(100), "cdata bit.tohex width " .. tostring(w) .. " matches")
  if w ~= false and w ~= 0 then
    local function fn(n)
      local s = 0
      local nv = #cvals
      for i = 1, n do
        local v = cvals[(i - 1) % nv + 1]
        local hx = tohex(v, -w)
        local l = #hx
        s = s + l * 100 + hx:byte(1) + hx:byte(math.floor((l + 1) / 2)) * 3
            + hx:byte(l) * 7
      end
      return s
    end
    h.eq(h.jit_consistent(fn, "cdata tohex neg width " .. w, 100),
      fn(100), "cdata bit.tohex negative width " .. w .. " matches")
  end
end

-- 64-bit cdata width 4 with a cdata width and uppercase negative width:
-- verify exact nibble bytes (uppercase flag and mask width).
local function cdata_bytes(n)
  local s = 0
  for i = 1, n do
    local x = bor(lshift(bor(i, 0LL), 32), i)
    local h1 = tohex(x)
    local h2 = tohex(x, 8)
    local h3 = tohex(x, -4)
    local h4 = tohex(x, 4LL)
    s = s + #h1 + #h2 + #h3 + #h4
        + h2:byte(4) + h2:byte(8) + h3:byte(1) + h4:byte(4)
        + h1:byte(4) + h1:byte(8) + h1:byte(16)
  end
  return s
end
h.eq(h.jit_consistent(cdata_bytes, "cdata nibble folding loop", 300),
  cdata_bytes(300), "cdata hex byte folding matches")

-- cdata string.format hex/decimal (64-bit value not converted to int32).
local cformats = { "%x", "%X", "%.8x", "%.16X", "%08x", "%d", "%08d" }
for _, spec in ipairs(cformats) do
  local function f(n)
    local s = 0
    local nv = #cvals
    for i = 1, n do
      local str = string.format(spec, cvals[(i - 1) % nv + 1])
      local l = #str
      if l > 0 then
        s = s + l * 131 + str:byte(1) * 3
            + str:byte(math.floor((l + 1) / 2)) * 5 + str:byte(l) * 7
      end
    end
    return s
  end
  h.eq(h.jit_consistent(f, "cdata format " .. spec, 120), f(120),
    "cdata string.format " .. spec .. " matches")
end

-- Keep the result string live: the optimized fold must not remove a live
-- buffer when the whole formatted string is used.
local keep = function(s) return s end
local function live_fmt(n)
  local s = 0
  for i = 1, n do
    local out = keep(string.format("<%08d|%.8x|%X>", i, i, i))
    s = s + #out + out:byte(1) * 3 + out:byte(-1)
  end
  return s
end
h.eq(h.jit_consistent(live_fmt, "live format result", 200), live_fmt(200),
  "live formatted result remains correct")

h.assert_traced(function() return fmt_bytes(300) end, "fmt_bytes")
h.assert_traced(function() return cdata_bytes(300) end, "cdata_bytes")
h.assert_traced(function()
  local s = 0
  for i = 1, 300 do s = s + #tohex(i, 8) + #string.format("%08d", i) end
  return s
end, "contract loops")

-- IR contract: when only the length/constant bytes are observed, these
-- traces must contain no buffer construction or putfxint call.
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
local vmdef = load_vmdef()
local irnames = vmdef.irnames
local function op_name(ot)
  local o = ot >> 8
  return irnames:sub(6 * o + 1, 6 * o + 6)
end

local function contract_fmt(n)
  local s = 0
  for i = 1, n do
    s = s + #string.format("%08d:%x:%X:%.8x", i, i, i, i)
  end
  return s
end
local function contract_hex(n)
  local s = 0
  for i = 1, n do
    local h = tohex(i, 8)
    s = s + #h + h:byte(1) + h:byte(8)
  end
  return s
end
local ju = require("jit.util")
jit.flush()
for _ = 1, 40 do
  contract_fmt(50)
  contract_hex(50)
end
local counts, ntr = {}, 0
for tr = 1, 128 do
  local info = ju.traceinfo(tr)
  if not info then break end
  ntr = ntr + 1
  for ins = 1, info.nins do
    local _, ot = ju.traceir(tr, ins)
    local name = op_name(ot)
    counts[name] = (counts[name] or 0) + 1
  end
end
h.ok(ntr > 0, "contract loops created at least one trace")
for _, name in ipairs({"BUFHDR", "BUFPUT", "BUFSTR", "CALLL "}) do
  h.eq(counts[name] or 0, 0,
    "contract traces have no " .. name:match("^%s*(.-)%s*$"))
end
h.assert_traced(function() return contract_fmt(500) end, "contract_fmt")
h.assert_traced(function() return contract_hex(500) end, "contract_hex")

-- Width-fold guards: values just inside/outside every decimal-width boundary
-- (including INT32_MIN's 11-byte representation) must match the interpreter,
-- and widths >= 11 fold every int32 to a constant width. Both the length and
-- first/last byte reads are checked.
local dec_vals = {
  -2147483648, -1000000001, -1000000000, -999999999, -100000000,
  -99999999, -10000000, -9999999, -1000000, -999999, -100000, -99999,
  -10000, -9999, -1000, -999, -100, -99, -10, -9, -1, 0, 1, 9, 10, 99, 100,
  999, 1000, 9999, 10000, 99999, 100000, 999999, 1000000, 9999999, 10000000,
  99999999, 100000000, 999999999, 1000000000, 1000000001, 2147483646,
  2147483647,
}
for _, spec in ipairs({"%0d", "%1d", "%2d", "%8d", "%08d", "%9d", "%10d",
                       "%11d", "%012d", "%18d"}) do
  local function f(n)
    local s = 0
    for i = 1, n do
      local str = string.format(spec, dec_vals[(i - 1) % #dec_vals + 1])
      s = s + #str * 131 + str:byte(1) * 3 + str:byte(#str) * 7
    end
    return s
  end
  h.eq(h.jit_consistent(f, "dec width " .. spec, 180), f(180),
    spec .. " decimal width guard matches")
end

h.done()
