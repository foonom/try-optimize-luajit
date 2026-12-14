-- Regression: number to string conversion (src/lj_strfmt_num.c, lj_strfmt_wfnum)
-- now renders integral doubles in the default tostring() format through a
-- dedicated lj_strfmt_wint() fast path instead of the generic digit-generation
-- pipeline. It must produce exactly the same bytes as before for every entry
-- point that uses this format: tostring() (lj_strfmt_num via IR_TOSTR),
-- number concatenation (lj_meta_cat), string.format("%s") (lj_strfmt_obj),
-- string.format("%.14g") and table.concat() of a numeric array
-- (lj_buf_puttab).
--
-- Every literal below was recorded from the generic path before the fast path
-- existed. The boundaries matter most: 0 and -0.0, +/-1, INT32_MIN/MAX, the
-- first values above 2^31 (which must keep the exponent or long-digit form),
-- fractional values (the round-trip test must not truncate them), NaN and
-- +/-inf.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local function negzero()
  local z = 0.0
  return -z
end

local cases = {
  {0, "0"}, {1, "1"}, {-1, "-1"}, {42, "42"}, {-42, "-42"},
  {999, "999"}, {1000, "1000"}, {12345, "12345"}, {-12345, "-12345"},
  {100000, "100000"}, {1000000000, "1000000000"},
  {2147483647, "2147483647"}, {-2147483648, "-2147483648"},
  {2147483648, "2147483648"}, {-2147483649, "-2147483649"},
  {4294967296, "4294967296"},
  {1e13, "10000000000000"}, {1e14, "1e+14"}, {1e15, "1e+15"},
  {2^53, "9.007199254741e+15"}, {-2^53, "-9.007199254741e+15"},
  {0.5, "0.5"}, {-0.5, "-0.5"}, {1.5, "1.5"}, {2.5, "2.5"},
  {0.1, "0.1"}, {1/3, "0.33333333333333"}, {-1/3, "-0.33333333333333"},
  {3.14159265358979, "3.1415926535898"}, {1e-5, "1e-05"},
  {1e-300, "1e-300"}, {1e300, "1e+300"}, {12345.6789, "12345.6789"},
  {2147483647.5, "2147483647.5"}, {-2147483648.5, "-2147483648.5"},
  {0.9999999999999999, "1"},
  {1/0, "inf"}, {-1/0, "-inf"}, {0/0, "nan"},
  {negzero(), "-0"},
}

-- tostring() itself plus the two string.format conversions that share the
-- "%g with 14 significant digits" encoding of the tostring format.
for i = 1, #cases do
  local v, want = cases[i][1], cases[i][2]
  h.eq(tostring(v), want, "tostring case " .. i)
  h.eq(string.format("%.14g", v), want, "%.14g case " .. i)
  h.eq(string.format("%s", v), want, "%s case " .. i)
end

-- Number concatenation goes through lj_meta_cat, which formats the number
-- straight into the string buffer.
for i = 1, #cases do
  local v, want = cases[i][1], cases[i][2]
  h.eq("x" .. v .. "y", "x" .. want .. "y", "concat case " .. i)
end

-- lj_buf_puttab formats the elements of a numeric array.
local arr, joined = {}, {}
for i = 1, #cases do
  arr[i] = cases[i][1]
  joined[i] = cases[i][2]
end
h.eq(table.concat(arr, ","), table.concat(joined, ","), "table.concat of numbers")
h.eq(table.concat(arr, "/", 3, 20), table.concat(joined, "/", 3, 20),
     "table.concat of a numeric window")

-- The int32 fast path must agree with the integer conversion for the range
-- around zero and for a deterministic spread over the whole int32 range.
local bad = 0
for i = -2000, 2000 do
  if tostring(i) ~= string.format("%d", i) then bad = bad + 1 end
end
h.eq(bad, 0, "int32 sweep -2000..2000 matches %d")

-- A spread of int32 values, compared by content: the checksum folds in the
-- length and the first/last byte of every rendered number.
local function spread(kind, n)
  local acc = 0
  for i = 1, n do
    local v = (i * 2654435761) % 4294967296 - 2147483648
    local s = kind(v)
    acc = acc + #s * 1000003 + s:byte(1) * 7 + s:byte(-1)
  end
  return acc
end
local function as_tostring(v) return tostring(v) end
local function as_format(v) return string.format("%d", v) end
h.eq(spread(as_tostring, 5000), spread(as_format, 5000),
     "spread int32 values match %d")
h.jit_consistent(spread, "spread int32 tostring loop", as_tostring, 5000)

-- Length accounting in a hot loop, so the JIT-compiled IR_TOSTR (tostring) and
-- BUFPUT (number concatenation) paths run over every case.
local function lensum(rounds)
  local acc = 0
  for _ = 1, rounds do
    for i = 1, #cases do
      acc = acc + #tostring(cases[i][1]) + #("n" .. cases[i][1])
    end
  end
  return acc
end
local model = 0
for _ = 1, 40 do
  for i = 1, #cases do
    model = model + #cases[i][2] + #("n" .. cases[i][2])
  end
end
h.eq(lensum(40), model, "hot tostring/concat length checksum")
h.jit_consistent(lensum, "hot tostring/concat length loop", 40)

h.done()
