-- Regression: decimal digit-group writers in lj_strfmt_putfxint().
--
-- strfmt_wdec32rev() now hands values with more than six digits to a
-- digit-pair helper whose quotients are computed independently, and
-- strfmt_wdec64rev() emits eight-digit groups via strfmt_wdec8zrev() before
-- finishing with the 32-bit writer. These checks pin every boundary of those
-- splits (1e4/1e6/1e8 powers and 32/64-bit transitions), signed and unsigned
-- prefixes/flags/width/precision, zero/precision suppression, 64-bit cdata
-- values up to UINT64_MAX/INT64_MIN, and JIT/interpreter parity.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local ffi = require("ffi")
local format = string.format
local u64 = function(x) return ffi.new("uint64_t", x) end
local i64 = function(x) return ffi.new("int64_t", x) end
local ZERO = u64(0)
local TEN = u64(10)

-- Independent decimal writers: value-to-digits only, no string.format.
local function digits_u32(v)
  if v == 0 then return "0" end
  local t = {}
  while v > 0 do
    local d = v % 10
    t[#t + 1] = string.char(48 + d)
    v = (v - d) / 10
  end
  return string.reverse(table.concat(t))
end

local function digits_u64(v)
  local t = {}
  repeat
    local q = v / TEN
    local r = v - q * TEN
    t[#t + 1] = string.char(48 + tonumber(r))
    v = q
  until v == ZERO
  return string.reverse(table.concat(t))
end

local function digits_i64(v)
  if v < 0 then
    local mag = ffi.cast("uint64_t", -(v + 1)) + 1
    return "-" .. digits_u64(mag)
  end
  return digits_u64(ffi.cast("uint64_t", v))
end

-- Reference decimal padding with flags/width/precision for %d/%i/%u.
local function ref_dec(spec, digits, neg)
  local flags, width, prec = spec:match("^%%([%-+ 0]*)(%d*)(%.?%d*)[diu]$")
  assert(flags, "bad decimal spec " .. spec)
  local left = flags:find("-", 1, true) ~= nil
  local zero = flags:find("0", 1, true) ~= nil
  local plus = flags:find("+", 1, true) ~= nil
  local space = flags:find(" ", 1, true) ~= nil
  local w = width ~= "" and tonumber(width) or 0
  local p = nil
  if prec ~= "" then
    p = prec == "." and 0 or tonumber(prec:sub(2))
    zero = false
  end
  if digits == "0" and p == 0 then digits = "" end
  if p and #digits < p then digits = string.rep("0", p - #digits) .. digits end
  local prefix = ""
  if neg then prefix = "-"
  elseif plus then prefix = "+"
  elseif space then prefix = " " end
  local body = prefix .. digits
  if #body >= w then return body end
  if left then return body .. string.rep(" ", w - #body) end
  if zero then return prefix .. string.rep("0", w - #body) .. digits end
  return string.rep(" ", w - #body) .. body
end

local checked, mismatches = 0, 0
local function check(spec, got, want, label)
  checked = checked + 1
  if got ~= want then
    if mismatches < 5 then
      io.stderr:write(("mismatch %s %s: [%s] vs [%s]\n"):format(
        spec, label, got, want))
    end
    mismatches = mismatches + 1
  end
end

-- Decimal range boundaries for the inline loop, the >=1e6 helper, and the
-- 32-bit/64-bit split, plus signed counterparts.
local u32_edges = {
  0, 1, 2, 9, 10, 11, 98, 99, 100, 101, 998, 999, 1000, 1001,
  9998, 9999, 10000, 10001, 99998, 99999, 100000, 100001,
  999998, 999999, 1000000, 1000001, 9999998, 9999999, 10000000, 10000001,
  99999998, 99999999, 100000000, 100000001, 999999998, 999999999,
  1000000000, 1000000001, 2147483647,
}
local u32_specs = {
  "%u", "%d", "%012u", "%012d", "%-16u", "%-16d", "%+16d", "% 16d",
  "%.0u", "%.3u", "%.12u", "%016.8u", "%016.8d",
}
for _, v in ipairs(u32_edges) do
  local ud, sd = digits_u32(v), digits_u32(v)
  for _, spec in ipairs(u32_specs) do
    local conv = spec:sub(-1)
    local want = ref_dec(spec, conv == "u" and ud or sd, false)
    check(spec, format(spec, v), want, tostring(v))
  end
  if v > 0 then
    local neg = -v
    for _, spec in ipairs({ "%d", "%012d", "%-16d", "%+16d", "% 16d",
                            "%.12d", "%016.8d" }) do
      check(spec, format(spec, neg),
        ref_dec(spec, digits_u32(v), true), tostring(neg))
    end
  end
end

-- 32-bit max and zero/sign/precision suppression corners.
check("%u", format("%u", u64(4294967295ULL)), "4294967295", "2^32-1")
check("%u", format("%u", u64(4294967296ULL)), "4294967296", "2^32")
check("%.0d", format("%.0d", 0), "", "%.0d suppresses zero")
check("%+.0d", format("%+.0d", 0), "+", "%+.0d keeps prefix")
check("% .0d", format("% .0d", 0), " ", "% .0d keeps space prefix")
check("%05.0d", format("%05.0d", 0), "     ", "%05.0d pads width only")
check("%.0u", format("%.0u", 0), "", "%.0u suppresses zero")

-- 64-bit cdata values crossing the eight-digit writer, 1e8/1e16 boundaries
-- and the signed extremes. Compare both unsigned and signed views.
local u64_values = {
  4294967295ULL, 4294967296ULL, 9999999999ULL, 10000000000ULL,
  999999999999ULL, 1000000000000ULL, 9999999999999999ULL,
  10000000000000000ULL, 100000000000000000ULL, 999999999999999999ULL,
  1000000000000000000ULL, 9223372036854775807ULL,
  9223372036854775808ULL, 18446744073709551615ULL,
  0x123456789abcdef0ULL, 0xfedcba9876543210ULL,
}
for _, v in ipairs(u64_values) do
  local d = digits_u64(v)
  check("%u", format("%u", u64(v)), d, d)
  check("%024u", format("%024u", u64(v)), ref_dec("%024u", d, false), d)
  check("%-24u", format("%-24u", u64(v)), ref_dec("%-24u", d, false), d)
  check("%.25u", format("%.25u", u64(v)), ref_dec("%.25u", d, false), d)
  -- Signed decimal view (values above 2^63-1 print negative two's complement).
  local want_s
  local neg = v >= 9223372036854775808ULL
  if neg then
    local mag = u64(0) - v
    want_s = "-" .. digits_u64(mag)
  else
    want_s = d
  end
  check("%d", format("%d", u64(v)), want_s, d)
  check("%+025d", format("%+025d", u64(v)),
    ref_dec("%+025d", want_s:gsub("^-", ""), neg), d)
end

local i64_values = {
  0LL, 1LL, -1LL, 9LL, -9LL, 999999LL, -999999LL,
  1000000LL, -1000000LL, 99999999LL, -99999999LL,
  100000000LL, -100000000LL, 2147483647LL, -2147483648LL,
  4294967295LL, -4294967296LL, 1234567890123456LL, -1234567890123456LL,
  9223372036854775807LL, -9223372036854775807LL - 1,
}
for _, v in ipairs(i64_values) do
  local d = digits_i64(v)
  local neg = d:sub(1, 1) == "-"
  local mag = neg and d:sub(2) or d
  check("%d", format("%d", i64(v)), d, d)
  check("%+025d", format("%+025d", i64(v)),
    ref_dec("%+025d", mag, neg), d)
  check("% 025d", format("% 025d", i64(v)),
    ref_dec("% 025d", mag, neg), d)
  check("%-24d", format("%-24d", i64(v)),
    ref_dec("%-24d", mag, neg), d)
  check("%012.8d", format("%012.8d", i64(v)),
    ref_dec("%012.8d", mag, neg), d)
end

h.eq(checked > 900, true, "decimal boundary/format grid is nontrivial")
h.eq(mismatches, 0, "every decimal format matches the reference model")

-- JIT/interpreter parity over mixed 32-bit and 64-bit boundary formatting.
local bvals = {
  u64(999999999ULL), u64(1000000000ULL), u64(99999999999ULL),
  u64(100000000000ULL), u64(9999999999999999ULL),
  u64(10000000000000000ULL), u64(1234567890123456789ULL),
  u64(18446744073709551615ULL),
}
local function fmt_loop(n)
  local acc = 0
  for i = 1, n do
    local v = (i * 7919) % 1000000000
    local s = format("%012d|%020u|%.3d|%+d|%-18d",
      v, bvals[i % #bvals + 1], v, -v, v)
    acc = acc + #s + s:byte(1) + s:byte(#s)
  end
  return acc
end
h.jit_consistent(fmt_loop, "decimal group loop", 200)
h.assert_traced(function() return fmt_loop(200) end, "decimal group loop")

h.done()
