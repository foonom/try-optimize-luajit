-- Regression: the decimal digit writers use a 100-entry two-digit pairing
-- table (src/lj_strfmt.c: lj_strfmt_wint, src/lj_strfmt_num.c:
-- lj_strfmt_wuint9). Both used to extract one digit per constant-multiply
-- step; they now emit two digits per table lookup, and lj_strfmt_wint splits
-- the value at 1e4 so the digit groups do not form one division chain.
--
-- The models are built from integer arithmetic only (repeated div/mod for the
-- int32_t writer, and exact finite decimal expansions of q + m/2^k for the
-- 9-digit fixed-fraction writer), so they are independent of the code under
-- test. The percentage paths are reached through their real entry points:
-- tostring(), number concatenation, table.concat(), string.format("%s"/"%d")
-- and string.buffer's put/putf.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")
local bit = require("bit")
local buffer = require("string.buffer")

-- Reference int32_t spelling: repeated divide by ten, digits pushed in
-- reverse. Every intermediate is an exact double (|v| <= 2^31).
local function ref(v)
  if v == 0 then return "0" end
  local neg = v < 0
  local u = neg and -v or v
  local digits = {}
  while u > 0 do
    local q = math.floor(u / 10)
    digits[#digits + 1] = string.char(48 + (u - q * 10))
    u = q
  end
  local out = {}
  for i = #digits, 1, -1 do out[#out + 1] = digits[i] end
  return (neg and "-" or "") .. table.concat(out)
end

-- Cross-check the model itself on a few pinned values.
h.eq(ref(0), "0", "ref(0)")
h.eq(ref(1), "1", "ref(1)")
h.eq(ref(-1), "-1", "ref(-1)")
h.eq(ref(99), "99", "ref(99)")
h.eq(ref(-1000), "-1000", "ref(-1000)")
h.eq(ref(2147483647), "2147483647", "ref(int32 max)")
h.eq(ref(-2147483648), "-2147483648", "ref(int32 min)")

-- Corpus: every digit-count boundary, the whole small range on both sides of
-- zero, and deterministic pseudo-random int32 values (xorshift, so no table
-- or math.random state is involved).
local vals = {
  0, 1, -1, 9, 10, -10, 11, 99, 100, -100, 101, 999, 1000, -1000, 1001,
  9999, 10000, -10000, 10001, 99999, 100000, -100000, 100001,
  999999, 1000000, -1000000, 1000001, 9999999, 10000000, 10000001,
  99999999, 100000000, -100000000, 100000001, 999999999, 1000000000,
  -1000000000, 1000000001, 2147483647, -2147483647, -2147483648,
  1073741824, -1073741824, 2000000000, -2000000000,
}
for i = -10000, 10000 do vals[#vals + 1] = i end
for p = 1, 9 do
  local t = 10 ^ p
  vals[#vals + 1] = t - 1
  vals[#vals + 1] = t
  vals[#vals + 1] = t + 1
  vals[#vals + 1] = -t
  vals[#vals + 1] = -(t + 1)
end
local seed = 2463534242
for _ = 1, 30000 do
  seed = bit.bxor(seed, bit.lshift(seed, 13))
  seed = bit.bxor(seed, bit.rshift(seed, 17))
  seed = bit.bxor(seed, bit.lshift(seed, 5))
  vals[#vals + 1] = seed
end

do
  local bad, bufbad = 0, 0
  local buf = buffer.new(32)
  for i = 1, #vals do
    local v = vals[i]
    local want = ref(v)
    if tostring(v) ~= want then bad = bad + 1 end
    if string.format("%s", v) ~= want then bad = bad + 1 end
    if string.format("%d", v) ~= want then bad = bad + 1 end
    if "x" .. v ~= "x" .. want then bad = bad + 1 end
    if table.concat({ v }) ~= want then bad = bad + 1 end
    if table.concat({ v, v }, ",") ~= want .. "," .. want then
      bad = bad + 1
    end
    if #tostring(v) ~= #want then bad = bad + 1 end
    buf:reset()
    buf:put(v)
    if buf:tostring() ~= want then bufbad = bufbad + 1 end
  end
  h.eq(bad, 0, "int32 spellings match the div/mod model")
  h.eq(bufbad, 0, "buffer:put(int32) matches the div/mod model")
end

-- The nine-digit fixed-fraction writer (lj_strfmt_wuint9) is reached by the
-- generic %.Nf pipeline. q + m/2^k with m < 2^k has an exact finite decimal
-- expansion: m/2^k == (m * 5^k) / 10^k, so the first k fraction digits are
-- m*5^k zero-padded to k digits, and the rest are zeroes until the requested
-- precision is filled. No rounding is involved for k <= precision.
local function pow5(k)
  local p = 1
  for _ = 1, k do p = p * 5 end
  return p
end

local function check_prec(prec)
  local bad, negbad = 0, 0
  local ident = "%." .. prec .. "f"
  for k = 1, prec do
    local p = pow5(k)
    for m = 0, (1 << k) - 1 do
      for _, q in ipairs({ 0, 1, 17, 12345 }) do
        local v = q + m / (1 << k)
        local num = m * p
        local frac = tostring(num)
        frac = string.rep("0", k - #frac) .. frac ..
               string.rep("0", prec - k)
        local want = string.format("%d", q) .. "." .. frac
        if string.format(ident, v) ~= want then bad = bad + 1 end
        if m > 0 and string.format(ident, -v) ~= "-" .. want then
          negbad = negbad + 1
        end
      end
    end
  end
  h.eq(bad, 0, ("%%.%df matches the exact binary-fraction model"):format(prec))
  h.eq(negbad, 0, ("-%%.%df matches the exact model"):format(prec))
end

check_prec(3)
check_prec(6)
check_prec(9)

-- The same writer backs %.1f on half-integers, which is what
-- buffer:putf("%d,%s,%.1f;") converts in the buffer/putf benchmark.
do
  local bad = 0
  local buf = buffer.new(64)
  for j = 0, 400 do
    local v = j / 2
    local want = string.format("%d", math.floor(j / 2)) ..
                 (j % 2 == 0 and ".0" or ".5")
    if string.format("%.1f", v) ~= want then bad = bad + 1 end
    buf:reset()
    buf:putf("%.1f", v)
    if buf:tostring() ~= want then bad = bad + 1 end
  end
  h.eq(bad, 0, "%.1f half-integers match the integer model")
end

-- -0.0 keeps its sign in the generic float path (it must not be routed
-- through the integer writer, which would print "0").
do
  local z = 0.0
  local nz = -z
  h.eq(tostring(nz), "-0", "tostring(-0.0) keeps the negative sign")
  h.eq(string.format("%.1f", nz), "-0.0", "%.1f(-0.0) keeps the sign")
  h.eq(string.format("%.9f", nz), "-0.000000000", "%.9f(-0.0) keeps the sign")
end

-- JIT/interpreter parity for the exact same conversions. The values are
-- x/512 (512 == 2^9), so their 9-digit fixed-fraction spelling is exact and
-- the integer-arithmetic model below applies without any rounding.
local digest_vals = {}
for i = -250, 250, 7 do digest_vals[#digest_vals + 1] = i end
local function digest(t)
  local out = {}
  for i = 1, #t do
    out[i] = tostring(t[i]) .. ":" .. string.format("%.9f", t[i] / 512)
  end
  return table.concat(out, ",")
end
do
  local out = {}
  for i = 1, #digest_vals do
    local x = digest_vals[i]
    local neg = x < 0
    local u = neg and -x or x
    local num = tostring(u * pow5(9))
    num = string.rep("0", 9 - #num) .. num
    out[i] = ref(x) .. ":" .. (neg and "-" or "") .. "0." .. num
  end
  h.eq(digest(digest_vals), table.concat(out, ","),
    "tostring/%.9f digest matches the exact x/512 model")
end
h.jit_consistent(digest, "digest", digest_vals)
h.assert_traced(function() return digest(digest_vals) end, "digest")

h.done()
