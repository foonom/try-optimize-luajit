-- Regression: lj_strscan_scan() has a one-pass fast path for short unsigned
-- digits.digits decimals in TONUM mode. The fast path must produce the same
-- correctly rounded double as the general scanner (including mantissas up to
-- 2^53), while signs, leading zeros, exponents, suffixes, malformed inputs and
-- every non-TONUM caller keep their exact fallback semantics.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local function negzero(v)
  return v == 0 and 1 / v < 0
end

-- Literal expected values are lexed through the non-TONUM path, so they are an
-- independent reference for the TONUM fast path.
local exact = {
  {"1.5", 1.5}, {"3.14", 3.14}, {"123.45", 123.45},
  {"0.5", 0.5}, {"0.125", 0.125}, {"2.718281828", 2.718281828},
  {"123456.789", 123456.789}, {"123456789.123456", 123456789.123456},
  {"12345678901234.5", 12345678901234.5},
  {"123456789012345.6", 123456789012345.6},
  {"900719925474099.1", 900719925474099.1},
  {"900719925474099.2", 900719925474099.2},
  {"900719925474099.3", 900719925474099.3},
  {"999999999999999.9", 999999999999999.9},
  {"1.0", 1.0}, {"9.99999999999999", 9.99999999999999},
  {"1.00000000000001", 1.00000000000001},
}
for i = 1, #exact do
  local s, want = exact[i][1], exact[i][2]
  h.eq(tonumber(s), want, "exact parse " .. s)
end

-- Leading zeros, signs, exponents and suffix/malformed forms still fall back
-- and preserve their values or errors.
local fallback = {
  {"0.5", 0.5}, {"00.125", 0.125}, {"01.5", 1.5}, {"-1.5", -1.5},
  {"+1.5", 1.5}, {" 1.5 ", 1.5}, {"1.5e2", 150}, {"1.5E-2", 0.015},
  {".5", 0.5}, {"1.", 1}, {"123", 123}, {"1234567890123456789", 1234567890123456789},
}
for i = 1, #fallback do
  local s, want = fallback[i][1], fallback[i][2]
  h.eq(tonumber(s), want, "fallback parse " .. string.format("%q", s))
end
local rejected = {
  "", ".", "1..2", "1.2.3", "1.5x", "1.5u", "1.5\0",
  "12a.5", "1.5e", "--1.5", "1.5.0",
}
for i = 1, #rejected do
  local s = rejected[i]
  h.eq(tonumber(s), nil, "reject " .. string.format("%q", s))
end
h.ok(negzero(tonumber("-0.0")), "signed zero stays negative")

-- Generated short decimals: compare against a digit model computed by hand.
local p10 = {[0] = 1}
for i = 1, 15 do p10[i] = p10[i - 1] * 10 end
local checked = 0
for int_digits = 1, 9 do
  local int_part = 123456789 % p10[int_digits]
  if int_part < p10[int_digits - 1] then int_part = int_part + p10[int_digits - 1] end
  for frac_digits = 1, 15 - int_digits do
    local frac_part = (int_part * 37 + 11) % p10[frac_digits]
    local frac_text = string.format("%0" .. frac_digits .. "d", frac_part)
    local s = int_part .. "." .. frac_text
    local want = (int_part * p10[frac_digits] + frac_part) / p10[frac_digits]
    h.eq(tonumber(s), want, "model parse " .. s)
    checked = checked + 1
  end
end
h.eq(checked, 90, "generated decimal model coverage")

-- Non-TONUM callers still parse fractional literals/coercions identically.
h.eq((loadstring("return 1.5")()), 1.5, "lexer fractional literal")
h.eq((loadstring("return 123456.789")()), 123456.789, "lexer longer literal")
h.eq("1.5" + 0, 1.5, "string arithmetic coercion")
h.eq("12.25" * 2, 24.5, "string multiplication coercion")

-- Hot loop reaches the TONUM fast path through IR_STRTO and the C fallback.
local function parse_sum(n)
  local acc = 0
  for i = 1, n do
    local ip = (i % 900) + 1
    local fp = (i * 17) % 1000
    acc = acc + tonumber(ip .. "." .. string.format("%03d", fp))
  end
  return acc
end
local want = 0
for i = 1, 400 do
  want = want + ((i % 900) + 1) + ((i * 17) % 1000) / 1000
end
h.eq(parse_sum(400), want, "hot fractional parse checksum")
h.jit_consistent(parse_sum, "hot fractional tonumber loop", 400)

h.done()
