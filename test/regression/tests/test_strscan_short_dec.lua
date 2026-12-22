-- Regression: lj_strscan_scan() has a fast path for plain unsigned decimal
-- integers of 1..9 digits. It must produce the same TValue value and format as
-- the general scanner for tonumber(), numeric coercion, the lexer and cparse,
-- while all non-plain forms (leading zero/hex/octal/binary, sign, dot,
-- exponent, whitespace, suffixes, inf/nan, embedded NUL and malformed input)
-- must keep their exact fallback semantics.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local function negzero(v)
  return v == 0 and 1 / v < 0
end

-- Values accepted by the short plain-decimal path, including the 1/9-digit
-- boundaries and the last value under 1e9.
local accepted = {
  "1", "2", "7", "9", "10", "11", "42", "99", "100", "123", "1000",
  "9999", "12345", "99999", "123456", "999999", "1234567", "9999999",
  "12345678", "99999999", "123456789", "987654321", "999999999",
  "2147483647", "2147483648", "4294967295", "4294967296", "1234567890",
  "78", "87", "98", "89", "68", "86", "79", "97", "19", "28", "37", "46",
  "167", "678", "769", "879", "9876", "8765", "7654", "6543", "4321",
}
for i = 1, #accepted do
  local s = accepted[i]
  local v = tonumber(s)
  h.eq(type(v), "number", "tonumber(" .. s .. ") is a number")
  h.eq(v ~= nil and tonumber(s) == v, true, "tonumber(" .. s .. ") is stable")
  -- Compare against the decimal value computed digit by digit by hand, so a
  -- broken parser cannot agree with a broken fast path by construction.
  local model = 0
  for j = 1, #s do
    local d = string.byte(s, j) - 48
    if j == 1 or model > 0 then model = model * 10 + d end
  end
  h.eq(v, model, "plain decimal " .. s .. " matches digit model")
end

-- All single decimal digits and every short fixed digit run.
for d = 0, 9 do
  local s = tostring(d)
  h.eq(tonumber(s), d, "single digit " .. s)
end
for n = 1, 8 do
  local ones = string.rep("1", n)
  local nines = string.rep("9", n)
  local model_ones = 0
  local model_nines = 0
  for _ = 1, n do
    model_ones = model_ones * 10 + 1
    model_nines = model_nines * 10 + 9
  end
  h.eq(tonumber(ones), model_ones, n .. " repeated ones")
  h.eq(tonumber(nines), model_nines, n .. " repeated nines")
end

-- Sign, zeros, dot, exponent, base prefixes and whitespace stay on the
-- general path and retain their exact values.
local equal_cases = {
  {"0", 0}, {"00", 0}, {"000000000", 0}, {"0123", 123},
  {"0000123", 123}, {"-123456789", -123456789}, {"+123456789", 123456789},
  {"-999999999", -999999999}, {" 42 ", 42}, {"\t42\n", 42},
  {"\n 123456789 \t", 123456789}, {"0x10", 16}, {"0XfF", 255},
  {"0b101", 5}, {"0B11", 3}, {"0x7fffffff", 2147483647},
  {"0xffffffff", 4294967295}, {"1.5", 1.5}, {"1.", 1}, {"1.e2", 100},
  {".5", 0.5}, {"1e2", 100}, {"1e+2", 100}, {"1E-2", 0.01},
  {"0x1p4", 16}, {"123456789.0", 123456789}, {"123456789e0", 123456789},
}
for i = 1, #equal_cases do
  local s, want = equal_cases[i][1], equal_cases[i][2]
  h.eq(tonumber(s), want, "fallback numeric " .. string.format("%q", s))
end

-- Negative zero must stay negative (and only the sign/dot paths produce it).
h.ok(negzero(tonumber("-0")), "-0 parses as negative zero")
h.ok(negzero(tonumber("-0.0")), "-0.0 parses as negative zero")
h.ok(negzero(tonumber("-1e-999")), "-1e-999 underflows to negative zero")
h.ok(not negzero(tonumber("0")), "0 is positive zero")
h.ok(not negzero(tonumber("+0")), "+0 is positive zero")

-- Infinities and NaN.
h.eq(tonumber("inf"), math.huge, "inf")
h.eq(tonumber("INF"), math.huge, "INF")
h.eq(tonumber("+Infinity"), math.huge, "+Infinity")
h.eq(tonumber("-inf"), -math.huge, "-inf")
h.eq(tonumber("-Infinity"), -math.huge, "-Infinity")
h.eq(tonumber("1e999"), math.huge, "positive overflow to inf")
h.eq(tonumber("-1e999"), -math.huge, "negative overflow to -inf")
h.ok(not negzero(tonumber("1e-999")), "positive underflow to +0")
h.ok(negzero(tonumber("-1e-999")), "negative underflow to -0")
do
  local nan = tonumber("nan")
  h.ok(type(nan) == "number" and nan ~= nan, "nan parses as NaN")
  local nan2 = tonumber("-NaN")
  h.ok(type(nan2) == "number" and nan2 ~= nan2, "-NaN parses as NaN")
end

-- Rejected inputs keep returning nil (including embedded NULs and NULs that
-- follow a valid short decimal prefix).
local rejected = {
  "", " ", "  ", "+", "-", ".", "e1", "12a", "1e", "0x", "0b", "--1",
  "1.2.3", "1e+", "1e-", "123 456", "123\0", "123\0abc", "999999999\0",
  "0\0", "  \0", "123u", "123U", "123L", "123LL", "123ULL", "123i",
  "1i", "999999999x", "12.3.4", "nanx", "infx",
}
for i = 1, #rejected do
  local s = rejected[i]
  h.eq(tonumber(s), nil, "rejects " .. string.format("%q", s))
end

-- Numeric coercion paths that call lj_strscan_number/lj_strscan_num.
h.eq("42" + 1, 43, "string arithmetic coercion")
h.eq("123456789" * 2, 246913578, "long string arithmetic coercion")
h.eq(string.rep("x", "3"), "xxx", "string.rep integer argument coercion")
h.eq(string.sub("abcdefghij", "2", "4"), "bcd", "string.sub integer coercion")
do
  local s = 0
  for i = "1", "3" do s = s + i end
  h.eq(s, 6, "for-loop bounds from decimal strings")
end

-- Lexer: short decimal literals and the non-decimal/suffix forms it shares
-- lj_strscan_scan() with.
h.eq((loadstring("return 123456789")()), 123456789, "decimal literal")
h.eq((loadstring("return 999999999")()), 999999999, "9-digit literal")
h.eq((loadstring("return 1000000000")()), 1000000000, "10-digit literal")
h.eq((loadstring("return 0x10")()), 16, "hex literal")
h.eq((loadstring("return 0b101")()), 5, "binary literal")
h.eq((loadstring("return 4294967295")()), 4294967295, "u32-range literal")
h.eq(tostring((loadstring("return 0x10ULL")())), "16ULL", "U64 suffix literal")

-- cparse uses STRSCAN_OPT_C: decimal fast-path values, unsigned suffixes,
-- hex/octal fallback and malformed suffix rejection must all agree.
do
  local ffi = require("ffi")
  ffi.cdef[[
    enum {
      SCAN_DEC_FAST = 123456789,
      SCAN_DEC_SMALL = 42,
      SCAN_HEX_FALLBACK = 0x1234,
      SCAN_OCT_FALLBACK = 0123,
      SCAN_C_SUFFIX = 999999999U,
      SCAN_C_SUFFIX_LOWER = 123u,
      SCAN_HEX_SUFFIX = 0xffffffffU
    };
  ]]
  h.eq(ffi.C.SCAN_DEC_FAST, 123456789, "cparse decimal fast path")
  h.eq(ffi.C.SCAN_DEC_SMALL, 42, "cparse small decimal fast path")
  h.eq(ffi.C.SCAN_HEX_FALLBACK, 4660, "cparse hex fallback")
  h.eq(ffi.C.SCAN_OCT_FALLBACK, 83, "cparse octal fallback")
  h.eq(ffi.C.SCAN_C_SUFFIX, 999999999, "cparse U suffix")
  h.eq(ffi.C.SCAN_C_SUFFIX_LOWER, 123, "cparse lowercase u suffix")
  h.eq(ffi.C.SCAN_HEX_SUFFIX, 4294967295, "cparse hex U suffix")
  h.ok(not pcall(ffi.cdef, "enum { SCAN_BAD_SUFFIX = 123L };"),
       "cparse rejects non-C suffix L")
end

-- Hot loop through tonumber() (IR_STRTO in the JIT and the C fallback when
-- interpreted), with both builds of the parsed values summed.
local samples, sample_sum = {}, 0
for i = 1, 300 do
  local v = i * 123456
  local s = string.format("%d", v)
  samples[i] = s
  sample_sum = sample_sum + v
end
local function parse_sum(rounds)
  local acc = 0
  for _ = 1, rounds do
    for i = 1, #samples do
      acc = acc + tonumber(samples[i])
    end
  end
  return acc
end
h.eq(parse_sum(19), sample_sum * 19, "hot parse checksum")
h.jit_consistent(parse_sum, "hot tonumber parse loop", 19)

h.done()
