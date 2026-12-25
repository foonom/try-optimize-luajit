-- Regression: direct width/zero/left/alternate hex emission in
-- lj_strfmt_putfxint().
--
-- %x/%X with only width, zero-padding, left-alignment and alternate-form
-- flags (and default precision) now write the nibbles straight into the
-- output buffer from the byte-pair table with padding around the optional 0x
-- prefix. These checks pin the padding order, case, width no-truncation,
-- 64-bit cdata, and that precision still takes the general formatter unchanged.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local ffi = require("ffi")
local format = string.format

local function hex_digits(v, upper)
  if v == 0 then return "0" end
  local alpha = upper and "0123456789ABCDEF" or "0123456789abcdef"
  local out = {}
  while v > 0 do
    local d = v % 16
    out[#out + 1] = alpha:sub(d + 1, d + 1)
    v = (v - d) / 16
  end
  return table.concat(out):reverse()
end

local function ref_hex(spec, v)
  local flags, width, conv = spec:match("^%%([%-0#]*)(%d*)([xX])$")
  assert(flags, "bad hex spec " .. spec)
  local left = flags:find("-", 1, true) ~= nil
  local zero = flags:find("0", 1, true) ~= nil
  local alt = flags:find("#", 1, true) ~= nil
  local w = width ~= "" and tonumber(width) or 0
  local digits = hex_digits(v, conv == "X")
  -- LuaJIT omits the alternate-form prefix for a zero value.
  local prefix = (alt and v ~= 0) and ("0" .. conv) or ""
  local total = #prefix + #digits
  if total >= w then return prefix .. digits end
  local pad = w - total
  if left then return prefix .. digits .. string.rep(" ", pad) end
  if zero then return prefix .. string.rep("0", pad) .. digits end
  return string.rep(" ", pad) .. prefix .. digits
end

local values = {
  0, 1, 2, 9, 10, 15, 16, 17, 255, 256, 257, 4095, 4096,
  65535, 65536, 1048575, 1048576, 16777215, 16777216,
  268435455, 2147483647, 42, 12345, 87654321,
}
local specs = {
  "%x", "%X", "%0x", "%-x", "%1x", "%2x", "%4x", "%8x", "%12x",
  "%16x", "%20x", "%08x", "%08X", "%016x", "%04X", "%02x",
  "%-8x", "%-8X", "%-04x", "%-12x", "%32x",
  "%#x", "%#X", "%#0x", "%#-x", "%#4x", "%#8x", "%#12x", "%#16x",
  "%#08x", "%#08X", "%#016x", "%#-8x", "%#-8X", "%#-12X", "%#32x",
  "%-#08x", "%#-12x", "%-0#8x",
}

local mismatches, checked = 0, 0
for _, v in ipairs(values) do
  for _, spec in ipairs(specs) do
    local got = format(spec, v)
    local want = ref_hex(spec, v)
    checked = checked + 1
    if got ~= want then
      if mismatches < 5 then
        io.stderr:write(("mismatch %s %d: [%s] vs [%s]\n"):format(
          spec, v, got, want))
      end
      mismatches = mismatches + 1
    end
  end
end
h.ok(checked > 400, "hex width grid is nontrivial")
h.eq(mismatches, 0, "every width/zero/left hex format matches the model")

-- Direct output pins at the boundary where padding kicks in and stops.
h.eq(format("%08x", 0), "00000000", "%08x pads zero")
h.eq(format("%08x", 255), "000000ff", "%08x pads lowercase digits")
h.eq(format("%08X", 171), "000000AB", "%08X pads uppercase digits")
h.eq(format("%4x", 0x1dead), "1dead", "%4x does not truncate wider digits")
h.eq(format("%8x", 0x1dead), "   1dead", "%8x space-pads on the left")
h.eq(format("%-8x", 0x1dead), "1dead   ", "%-8x left-aligns spaces")
h.eq(format("%-08x", 0x1dead), "1dead   ", "%-08x left wins over zero")
h.eq(format("%08x", -1), "ffffffffffffffff", "%08x negative int sign-extends")
h.eq(format("%010x", -2), "fffffffffffffffe", "%010x wide negative int")
h.eq(format("%020x", 1), "00000000000000000001", "%020x long zero padding")
h.eq(format("%#12x", 0x1a), "        0x1a", "%#12x space-pads before prefix")
h.eq(format("%#012x", 0x1a), "0x000000001a", "%#012x zero-pads after prefix")
h.eq(format("%#-08X", 0x1a), "0X1A    ", "%#-08X left wins over zero")
h.eq(format("%#x", 0), "0", "%#x omits prefix for zero")
h.eq(format("%#12x", 0), "           0", "%#12x width includes bare zero")

-- 64-bit cdata values cross the 32-bit split and long width fields.
local u64 = function(x) return ffi.new("uint64_t", x) end
local i64 = function(x) return ffi.new("int64_t", x) end
local pins = {
  { "%08x", u64(0x1234abcdULL), "1234abcd" },
  { "%016x", u64(0x1234abcdULL), "000000001234abcd" },
  { "%016X", u64(0x123456789abcdef0ULL), "123456789ABCDEF0" },
  { "%020x", u64(0x123456789abcdef0ULL), "0000123456789abcdef0" },
  { "%-20X", u64(255ULL), "FF                  " },
  { "%08x", u64(0xffffffffffffffffULL), "ffffffffffffffff" },
  { "%24x", u64(0xffffffffffffffffULL), "        ffffffffffffffff" },
  { "%020x", i64(-9223372036854775807LL - 1), "00008000000000000000" },
  { "%#08x", u64(255ULL), "0x0000ff" },
  { "%#08X", u64(255ULL), "0X0000FF" },
  { "%#-12X", u64(255ULL), "0XFF        " },
  { "%10.6x", 0x1a, "    00001a" },
  { "%.6x", 0x1a, "00001a" },
  { "%.0x", 0, "" },
  { "%#.0x", 0, "" },
  { "%#x", 0, "0" },
}
for _, c in ipairs(pins) do
  h.eq(format(c[1], c[2]), c[3],
    ("%s cdata/fallback pin"):format(c[1]))
end

-- JIT/interpreter parity and trace coverage for a loop with padded hex.
local function hex_loop(n)
  local acc = 0
  for i = 1, n do
    local s = format("%08x|%-8X|%4x|%08X|%12x|%#08x|%.6x",
      i, i * 257, i, i * 65537, i * 17, i * 257, i)
    acc = acc + #s + s:byte(1) + s:byte(#s)
  end
  return acc
end
local loop_want = hex_loop(500)
jit.off()
local loop_interp = hex_loop(500)
jit.on()
h.jit_consistent(hex_loop, "hex width loop", 500)
h.eq(loop_interp, loop_want, "hex width loop interpreter value")
h.assert_traced(function() return hex_loop(500) end, "hex width loop")

h.done()
