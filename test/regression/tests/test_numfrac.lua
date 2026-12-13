-- Regression: number to string conversion (src/lj_strfmt_num.c,
-- lj_strfmt_wfnum) renders multiples of 1/8 in the default tostring() format
-- with a dedicated fast path. Scaling by 8 is exact, so `n * 8` round-trips
-- through int32_t exactly when n == k/8; those values then print the plain
-- integer digits plus at most three fractional digits (k/8 == k*125/1000),
-- with the trailing zeroes stripped like %g does.
--
-- The fast path must be byte-identical to the generic digit-generation
-- pipeline for every entry point that uses this format: tostring()
-- (lj_strfmt_num via IR_TOSTR), number concatenation (lj_meta_cat),
-- string.format("%.14g") and "%s" (lj_strfmt_obj) and table.concat() of a
-- numeric array (lj_buf_puttab).
--
-- The model is built from integer arithmetic only, so it is independent of
-- the code under test: split k into k/8 and k%8, and look up the three
-- fractional digits of (k%8)*125 with the trailing zeroes stripped.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local function negzero()
  local z = 0.0
  return -z
end

-- Exact "%g with 14 significant digits" spelling of k/8 for the fast-path
-- range, from integer arithmetic alone.
local frac_digits = { "", "125", "25", "375", "5", "625", "75", "875" }
local function model(k)
  local neg = k < 0
  local u = neg and -k or k
  local s = tostring(math.floor(u / 8))
  local f = frac_digits[u % 8 + 1]
  if f ~= "" then s = s .. "." .. f end
  return neg and "-" .. s or s
end

-- All eight residues, both signs, around zero and across the whole fast-path
-- range (|k| < 2^31, i.e. |n| < 2^28).
local ks = {}
for r = 0, 7 do
  ks[#ks + 1] = r
  ks[#ks + 1] = -r
  ks[#ks + 1] = 1 + r
  ks[#ks + 1] = 9 + r
  ks[#ks + 1] = 1000 + r
  ks[#ks + 1] = 20000 + r
  ks[#ks + 1] = 2147483639 + r      -- Last k below 2^31.
  ks[#ks + 1] = 2147483639 - r
  ks[#ks + 1] = -2147483648 + r     -- First k at/above the signed limit.
  ks[#ks + 1] = -2147483648 - r
end
ks[#ks + 1] = 2147483647           -- k/8 == 268435455.875, largest value.
ks[#ks + 1] = -2147483647
ks[#ks + 1] = 1
ks[#ks + 1] = -1
ks[#ks + 1] = 3
ks[#ks + 1] = -3

local bad = 0
for i = 1, #ks do
  local k = ks[i]
  local v, want = k / 8, model(k)
  if tostring(v) ~= want then bad = bad + 1 end
  if string.format("%.14g", v) ~= want then bad = bad + 1 end
  if string.format("%s", v) ~= want then bad = bad + 1 end
  if "x" .. v ~= "x" .. want then bad = bad + 1 end
end
h.eq(bad, 0, "multiples of 1/8 match the integer-arithmetic model")

-- Everything just outside the fast path, plus values that must keep the
-- generic pipeline: not a multiple of 1/8, integral, non-finite, -0.0, or
-- outside int32_t after scaling by 8.
local cases = {
  {268435456, "268435456"},           -- Integral: the int fast path.
  {268435456.5, "268435456.5"},       -- n*8 overflows int32_t.
  {-268435456.5, "-268435456.5"},
  {268435455.875, "268435455.875"},   -- Largest fast-path value.
  {-268435455.875, "-268435455.875"},
  {2147483647.5, "2147483647.5"},
  {0.5, "0.5"}, {-0.5, "-0.5"}, {1.5, "1.5"}, {-1.5, "-1.5"},
  {0.125, "0.125"}, {-0.125, "-0.125"}, {0.375, "0.375"}, {2.625, "2.625"},
  {0.1, "0.1"}, {1/3, "0.33333333333333"}, {-1/3, "-0.33333333333333"},
  {12345.6789, "12345.6789"}, {3.14159265358979, "3.1415926535898"},
  {1e13, "10000000000000"}, {1e14, "1e+14"}, {2^53, "9.007199254741e+15"},
  {1e-5, "1e-05"}, {1e-300, "1e-300"}, {1e300, "1e+300"},
  {0.9999999999999999, "1"},
  {1/0, "inf"}, {-1/0, "-inf"}, {0/0, "nan"},
  {negzero(), "-0"},
}
for i = 1, #cases do
  local v, want = cases[i][1], cases[i][2]
  h.eq(tostring(v), want, "tostring case " .. i)
  h.eq(string.format("%.14g", v), want, "%.14g case " .. i)
  h.eq(string.format("%s", v), want, "%s case " .. i)
  h.eq("x" .. v, "x" .. want, "concat case " .. i)
end

-- table.concat of a numeric array (lj_buf_puttab) uses the same format.
local arr, joined = {}, {}
for i = 1, #ks do
  arr[i] = ks[i] / 8
  joined[i] = model(ks[i])
end
h.eq(table.concat(arr, ","), table.concat(joined, ","), "table.concat array")
h.eq(table.concat(arr, "/", 5, 40), table.concat(joined, "/", 5, 40),
     "table.concat window")

-- A dense sweep over consecutive k, so every residue and the carry into the
-- integer digits at a digit boundary is covered.
local mismatches = 0
for k = -4000, 4000 do
  local v = k / 8
  if tostring(v) ~= model(k) then mismatches = mismatches + 1 end
end
h.eq(mismatches, 0, "dense sweep -4000..4000 matches the model")

-- A hot loop, so the JIT-compiled IR_TOSTR (tostring) and BUFPUT (number
-- concatenation) paths run over these values too.
local function lensum(rounds)
  local acc = 0
  for _ = 1, rounds do
    for i = 1, #ks do
      acc = acc + #tostring(ks[i] / 8) + #("n" .. ks[i] / 8)
    end
  end
  return acc
end
local want = 0
for _ = 1, 40 do
  for i = 1, #ks do
    want = want + #model(ks[i]) * 2 + 1
  end
end
h.eq(lensum(40), want, "hot tostring/concat length checksum")
h.jit_consistent(lensum, "hot tostring/concat length loop", 40)

h.done()
