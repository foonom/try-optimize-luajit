-- Regression: lj_strscan_scan() now accumulates plain 10..19-digit unsigned
-- decimal integers and longer plain decimals in 4-digit chunks. The fast paths
-- must preserve exact nearest-even double rounding, existing format handling
-- for non-TONUM callers (lexer/cparse), and the general scanner's fallback
-- semantics for signs, leading zeros, exponents, hex/binary/octal, suffixes,
-- whitespace, embedded NULs and malformed input.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local fmt = string.format
local function slow(s)
  -- The leading sign disables the unsigned TONUM fast paths and routes
  -- through the general scanner, providing an independent exact reference.
  return tonumber("+" .. s)
end

-- Known small 10..19-digit values and deterministic generated integers.
local ints = {
  "1000000000", "2147483647", "2147483648", "4294967295", "4294967296",
  "9999999999", "10000000000", "123456789012", "999999999999999",
  "1234567890123456", "9007199254740992", "9007199254740993",
  "12345678901234567", "123456789012345678", "1234567890123456789",
  "5555555555555555555", "9223372036854775807", "9223372036854775808",
  "9999999999999999999", "18446744073709551615",
}
for i = 1, #ints do
  local s = ints[i]
  h.eq(tonumber(s), slow(s), "10..19-digit integer " .. s)
end
h.eq(tonumber("9007199254740992"), 2^53, "2^53 exact integer")
h.eq(tonumber("9007199254740993"), 2^53, "2^53+1 rounds to even")
h.eq(tonumber("9223372036854775807"), 2^63, "INT64_MAX rounds to 2^63")
h.eq(tonumber("9223372036854775808"), 2^63, "2^63 exact integer")
h.eq(tonumber("1000000000000000000"), 1e18, "10^18 exact integer")

local seed = 424242
local function rnd(n)
  seed = (seed * 1103515245 + 12345) % 2147483648
  return seed % n
end
for len = 10, 19 do
  for k = 1, 8 do
    local t = { string.char(49 + rnd(9)) }
    for i = 2, len do t[i] = string.char(48 + rnd(10)) end
    local s = table.concat(t)
    h.eq(tonumber(s), slow(s), "generated integer len " .. len .. " #" .. k)
  end
end

-- Longer plain decimals: literals in this file are lexed through the general
-- scanner (the lexer's TONUM|LL|IMAG options do not match the TONUM-only fast
-- path), so they are independent exact expected values.
local decimals = {
  {"1234567890.12345678", 1234567890.12345678},
  {"1234567890123456.7", 1234567890123456.7},
  {"12345678901234567.89", 12345678901234567.89},
  {"123456789012345678.9", 123456789012345678.9},
  {"9999999999999999.9", 9999999999999999.9},
  {"99999999999999999.99", 99999999999999999.99},
  {"999999999999999999.9", 999999999999999999.9},
  {"1234567890123456789.0", 1234567890123456789.0},
  {"562949953421312.0625", 562949953421312.0625},
  {"1125899906842624.125", 1125899906842624.125},
  {"2251799813685248.25", 2251799813685248.25},
  {"4503599627370496.5", 4503599627370496.5},
  {"4503599627370497.5", 4503599627370497.5},
}
for i = 1, #decimals do
  local s, want = decimals[i][1], decimals[i][2]
  h.eq(tonumber(s), want, "long decimal exact " .. s)
end
-- Midpoint ties at large integer exponents must round to even too.
h.eq(tonumber("4611686018427388416"), 2^62, "2^62 midpoint rounds to even")
h.eq(tonumber("9223372036854776832"), 2^63, "2^63 midpoint rounds to even")
for i = 1, #decimals do
  local s = decimals[i][1]
  h.eq(tonumber(s), slow(s), "long decimal matches general scanner " .. s)
end
for len = 17, 19 do
  for k = 1, 8 do
    local t = { string.char(49 + rnd(9)) }
    for i = 2, len do t[i] = string.char(48 + rnd(10)) end
    local s = table.concat(t)
    local pos = 1 + rnd(len - 1)
    s = s:sub(1, pos) .. "." .. s:sub(pos + 1)
    h.eq(tonumber(s), slow(s), "generated decimal digits " .. len .. " #" .. k)
  end
end

-- Non-plain forms and malformed input still use the general scanner and keep
-- their exact values or errors.
local fallback = {
  {"-1234567890123456789", -1234567890123456789},
  {"+1234567890123456789", 1234567890123456789},
  {" 1234567890123456789 ", 1234567890123456789},
  {"\t123456789012345678.9\n", 123456789012345678.9},
  {"01234567890123456789", 1234567890123456789},
  {"0001234567890123456", 1234567890123456},
  {"1234567890123456789e0", 1234567890123456789},
  {"12345678901234567.89e-1", 1234567890123456.789},
  {"12345678901234567.89E1", 123456789012345678.9},
  {"0x1234567890abcdef", 0x1234567890abcdef},
  {"0xB123456789012345", 0xB123456789012345},
  {"0b1010101010101010101010101010101010101010", 0b1010101010101010101010101010101010101010},
  {"0123456701234567012345", 0123456701234567012345},
  {"12345678901234567890", 12345678901234567890},
  {"1234567890.", 1234567890},
  {".1234567890", 0.123456789},
}
for i = 1, #fallback do
  local s, want = fallback[i][1], fallback[i][2]
  h.eq(tonumber(s), want, "fallback value " .. fmt("%q", s))
end
local rejected = {
  "", ".", "1234567890..1",
  "1234567890.1.2", "1234567890x", "1234567890123456789a",
  "12345678901234567.89x", "12345678901234567.89e",
  "1234567890123456789u", "1234567890123456789LL",
  "1234567890123456789\0", "12345678901234567890\0",
  "12345678901234567890123456789012345678901234567890x",
  "12345678901234567.89.0",
}
for i = 1, #rejected do
  local s = rejected[i]
  h.eq(tonumber(s), nil, "reject " .. fmt("%q", s))
end

-- Non-TONUM callers: lexer literals and the FFI C parser keep identical format
-- and error semantics for 10..19-digit integers.
local lex = {
  "1234567890", "2147483647", "2147483648", "4294967295", "4294967296",
  "123456789012", "1234567890123456789", "9223372036854775807",
  "9223372036854775808", "9999999999999999999",
}
for i = 1, #lex do
  local s = lex[i]
  local fn = assert(loadstring("return " .. s))
  h.eq(fn(), slow(s), "lexer literal " .. s)
end
h.eq(assert(loadstring("return 12345678901234567.89"))(),
     tonumber("12345678901234567.89"), "lexer long decimal literal")
h.eq(assert(loadstring("return 562949953421312.0625"))(),
     tonumber("562949953421312.0625"), "lexer long tie decimal literal")

local ffi = require("ffi")
local function cdef_ok(src)
  return (pcall(ffi.cdef, src))
end
h.ok(cdef_ok("enum { LJS_CHUNK_I32 = 1234567890 };"), "cparse int32 10-digit")
h.eq(tostring(ffi.C.LJS_CHUNK_I32), "1234567890", "cparse int32 value")
h.ok(cdef_ok("enum { LJS_CHUNK_U32 = 4294967295 };"), "cparse uint32 max")
h.eq(tostring(ffi.C.LJS_CHUNK_U32), "4294967295", "cparse uint32 value")
h.ok(not cdef_ok("enum { LJS_CHUNK_BAD0 = 4294967296 };"), "cparse uint32 overflow")
h.ok(not cdef_ok("enum { LJS_CHUNK_BAD1 = 9999999999 };"), "cparse 10-digit overflow")
h.ok(not cdef_ok("enum { LJS_CHUNK_BAD2 = 1234567890123456789 };"), "cparse 19-digit overflow")

-- Hot TONUM loop through IR_STRTO plus interpreter/JIT parity.
local samples = {
  "1234567890", "4294967296", "1234567890123456789",
  "9876543210987654321", "12345678901234567.89",
  "562949953421312.0625", "999999999999999999.9",
}
local slow_vals = {}
for i = 1, #samples do slow_vals[i] = slow(samples[i]) end
local function fast_sum(n)
  local acc = 0
  for r = 1, n do
    for i = 1, #samples do acc = acc + tonumber(samples[i]) end
  end
  return acc
end
local function slow_sum(n)
  local acc = 0
  for r = 1, n do
    for i = 1, #samples do acc = acc + slow_vals[i] end
  end
  return acc
end
h.eq(fast_sum(40), slow_sum(40), "hot chunked parse checksum")
h.jit_consistent(fast_sum, "hot chunked tonumber loop", 40)

h.done()
