-- Regression: signed/unsigned integer conversions in string.format
-- (src/lj_strfmt.c lj_strfmt_putfxint).
--
-- The decimal and hexadecimal digit writers emit digit pairs through the
-- shared two-digit table and the field padding/copy helpers store short
-- widths without libc calls. These checks pin every observable formatting
-- rule against a local reference model: sign/plus/space prefixes, the '-',
-- '0' and '#' flags, width and precision interaction, zero, decimal digit
-- boundaries, hex byte boundaries and 64-bit cdata values. They also check
-- JIT/interpreter parity and that the benchmark loop actually compiles.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local ffi = require("ffi")
local format = string.format

-- Reference integer formatter for the conversions putfxint serves. Values
-- passed in this grid are nonnegative for %u/%x/%X/%o and fit in an exact
-- Lua number, so the model can use ordinary integer arithmetic.
local function ref_int(spec, v)
  local flags, width, prec, conv =
    spec:match("^%%([%-+ 0#]*)(%d*)(%.?%d*)([dixXuo])$")
  assert(flags, "bad test spec " .. spec)
  local left = flags:find("-", 1, true) ~= nil
  local zero = flags:find("0", 1, true) ~= nil
  local plus = flags:find("+", 1, true) ~= nil
  local space = flags:find(" ", 1, true) ~= nil
  local alt = flags:find("#", 1, true) ~= nil
  local w = width ~= "" and tonumber(width) or 0
  local p = nil
  if prec ~= "" then
    p = prec == "." and 0 or tonumber(prec:sub(2))
    zero = false
  end
  local signed = conv == "d" or conv == "i"
  local neg = signed and v < 0
  if neg then v = -v end
  local nonzero = v ~= 0
  local digits
  if not nonzero then
    if conv == "o" and alt then
      digits = "0"
    elseif p == nil or p ~= 0 then
      digits = "0"
    else
      digits = ""
    end
  else
    local base = (conv == "x" or conv == "X") and 16
      or (conv == "o" and 8 or 10)
    local alphabet = conv == "X" and "0123456789ABCDEF"
      or "0123456789abcdef"
    local out = {}
    while v > 0 do
      local d = v % base
      out[#out + 1] = alphabet:sub(d + 1, d + 1)
      v = (v - d) / base
    end
    digits = table.concat(out):reverse()
    if conv == "o" and alt then digits = "0" .. digits end
  end
  if p and #digits < p then digits = string.rep("0", p - #digits) .. digits end
  local prefix = ""
  if signed then
    if neg then prefix = "-"
    elseif plus then prefix = "+"
    elseif space then prefix = " " end
  elseif alt and (conv == "x" or conv == "X") and nonzero then
    prefix = conv == "X" and "0X" or "0x"
  end
  local body = prefix .. digits
  if #body >= w then return body end
  if left then
    return body .. string.rep(" ", w - #body)
  elseif zero then
    return prefix .. string.rep("0", w - #body) .. digits
  else
    return string.rep(" ", w - #body) .. body
  end
end

-- Decimal boundaries around every pair/width threshold, plus negatives.
local values = {
  0, 1, 2, 9, 10, 11, 98, 99, 100, 101, 998, 999, 1000, 1001,
  9998, 9999, 10000, 10001, 65535, 65536, 99999, 100000,
  999999, 1000000, 9999999, 10000000, 99999999, 100000000,
  999999999, 1000000000, 1234567890, 2147483647,
  -1, -9, -10, -99, -100, -999, -1000, -9999, -10000,
  -123456, -2147483647, -2147483648,
}

local specs = {
  "%d", "%i", "%u", "%x", "%X", "%o",
  "%08d", "%08u", "%08x", "%08X", "%08o",
  "%3d", "%12d", "%-12d", "%-12x", "%-12X",
  "%+d", "%+12d", "% d", "% 12d",
  "%#x", "%#X", "%#o", "%#012x", "%#-12X", "%#08o",
  "%.0d", "%.1d", "%.5d", "%.20d", "%.5x", "%.16X", "%.20o",
  "%10.5d", "%-10.5d", "%+10.5d", "% 10.5d", "%#16.8x",
}

local mismatches, checked = 0, 0
for _, v in ipairs(values) do
  for _, spec in ipairs(specs) do
    local conv = spec:sub(-1)
    local signed = conv == "d" or conv == "i"
    if signed or v >= 0 then
      local got = format(spec, v)
      local want = ref_int(spec, v)
      checked = checked + 1
      if got ~= want then
        if mismatches < 5 then
          io.stderr:write(("mismatch %s %s: [%s] vs [%s]\n"):format(
            spec, tostring(v), got, want))
        end
        mismatches = mismatches + 1
      end
    end
  end
end
h.ok(checked > 1000, "integer formatting grid is nontrivial")
h.eq(mismatches, 0, "every integer format matches the reference model")

-- Pin the edge cases where zero precision suppresses the digits, including
-- prefix-only and zero-padded results.
h.eq(format("%.0d", 0), "", "%.0d suppresses a zero")
h.eq(format("%+.0d", 0), "+", "%+.0d keeps the plus prefix")
h.eq(format("% .0d", 0), " ", "% .0d keeps the space prefix")
h.eq(format("%#.0o", 0), "0", "%#.0o keeps one zero")
h.eq(format("%#.0x", 0), "", "%#.0x suppresses a zero")
h.eq(format("%5.0d", 0), "     ", "zero precision still pads width")
h.eq(format("%-5.0d", 0), "     ", "left zero precision still pads")
h.eq(format("%05.0d", 0), "     ", "zero precision ignores the zero flag")
h.eq(format("%#x", 0), "0", "%#x of zero has no prefix")
h.eq(format("%#o", 0), "0", "%#o of zero has one zero")

-- Exact output of the benchmark's three specifiers across pair boundaries.
for _, case in ipairs({
  { 0, "00000000:0:0" }, { 9, "00000009:9:9" },
  { 10, "00000010:a:A" }, { 99, "00000099:63:63" },
  { 100, "00000100:64:64" }, { 255, "00000255:ff:FF" },
  { 256, "00000256:100:100" }, { 65535, "00065535:ffff:FFFF" },
  { 65536, "00065536:10000:10000" },
  { 123456789, "123456789:75bcd15:75BCD15" },
}) do
  h.eq(format("%08d:%x:%X", case[1], case[1], case[1]), case[2],
    "benchmark format for " .. case[1])
end

-- 64-bit cdata paths: decimal pair writing and hex byte-pair writing across
-- the 32-bit split and every byte boundary, including signed INT64_MIN.
local i64 = function(x) return ffi.new("int64_t", x) end
local u64 = function(x) return ffi.new("uint64_t", x) end
local cdata_pins = {
  { "%d", i64(-9223372036854775807LL - 1), "-9223372036854775808" },
  { "%u", i64(-9223372036854775807LL - 1), "9223372036854775808" },
  { "%x", i64(-9223372036854775807LL - 1), "8000000000000000" },
  { "%X", i64(-1234567890123456789LL), "EEDDEF0B82167EEB" },
  { "%d", i64(1234567890123456789LL), "1234567890123456789" },
  { "%u", i64(-1234567890123456789LL), "17212176183586094827" },
  { "%o", i64(-1234567890123456789LL), "1673357360560205477353" },
  { "%d", u64(18446744073709551615ULL), "-1" },
  { "%u", u64(18446744073709551615ULL), "18446744073709551615" },
  { "%x", u64(18446744073709551615ULL), "ffffffffffffffff" },
  { "%X", u64(0x123456789abcdef0ULL), "123456789ABCDEF0" },
  { "%#x", u64(0x123456789abcdef0ULL), "0x123456789abcdef0" },
  { "%020x", u64(0x123456789abcdef0ULL), "0000123456789abcdef0" },
  { "%#X", u64(255ULL), "0XFF" },
}
for _, c in ipairs(cdata_pins) do
  h.eq(format(c[1], c[2]), c[3],
    ("64-bit %s cdata formats exactly"):format(c[1]))
end

-- Pair boundaries inside 64-bit decimal/hex conversion: powers of two and
-- values around decimal pair boundaries above 32 bits.
local function check_u64pin(v, dec, hex, oct)
  h.eq(format("%u", u64(v)), dec, "u64 decimal " .. dec)
  h.eq(format("%x", u64(v)), hex, "u64 hex " .. hex)
  h.eq(format("%o", u64(v)), oct, "u64 octal " .. oct)
end
check_u64pin(0x100000000ULL, "4294967296", "100000000", "40000000000")
check_u64pin(0xffffffffULL, "4294967295", "ffffffff", "37777777777")
check_u64pin(10000000000ULL, "10000000000", "2540be400", "112402762000")
check_u64pin(999999999999ULL, "999999999999", "e8d4a50fff", "16432451207777")
check_u64pin(1000000000000ULL, "1000000000000", "e8d4a51000", "16432451210000")

-- JIT/interpreter parity and trace coverage for an integer format loop.
local function fmt_loop(n)
  local acc = 0
  for i = 1, n do
    local s = format("%08d|%x|%X|%o|%.10d|%-12u|%+9d|%#x|%.6x",
      i, i * 65537, i * 257, i, i, i, -i, i * 65537, i)
    acc = acc + #s + s:byte(1) + s:byte(#s)
  end
  return acc
end
local loop_want = fmt_loop(500)
jit.off()
local loop_interp = fmt_loop(500)
jit.on()
h.jit_consistent(fmt_loop, "integer format loop", 500)
h.eq(loop_interp, loop_want, "integer format loop interpreter value")
h.assert_traced(function() return fmt_loop(500) end, "integer format loop")

h.done()
