-- Regression: table.concat() numeric fast path for integral and eighth-fraction
-- doubles. The direct writer must match tostring()/STRFMT_G14 exactly,
-- including negative zero, signs, trailing-zero stripping, non-eighth values
-- and non-finite/out-of-range fallbacks.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local concat = table.concat

local function join(t, sep)
  return concat(t, sep == nil and "" or sep)
end

h.eq(join({1.0, 2.0, -3.0, 0.0}, ","), "1,2,-3,0", "integral doubles")
h.eq(join({1.5, 2.5, -1.5, 0.5}, " "), "1.5 2.5 -1.5 0.5",
  "half-integers")
h.eq(join({0.125, 0.25, 0.375, 0.625, 0.75, 0.875}, "|"),
  "0.125|0.25|0.375|0.625|0.75|0.875", "eighth fractions")
h.eq(join({-0.125, -0.25, -0.375, -0.625}, ";"),
  "-0.125;-0.25;-0.375;-0.625", "negative eighth fractions")
h.eq(join({1.125, 1234567.875, 268435455.875}, ","),
  "1.125,1234567.875,268435455.875", "large eighth fractions")
h.eq(join({-0.0, 0.0}, ","), "-0,0", "negative zero")
h.eq(join({1/0, -1/0, 0/0}, ","), "inf,-inf,nan", "non-finite fallback")
h.eq(join({1e20, -1e20, 2^40 + 0.5}, ","), "1e+20,-1e+20,1099511627776.5",
  "out-of-range fallback")
h.eq(join({0.1, 0.3, 1.0/3.0, -2.675}, ":"), "0.1:0.3:0.33333333333333:-2.675",
  "generic precision fallback")
h.eq(join({-2147483648.0, 2147483647.0, 268435455.875, -268435456.125}, ","),
  "-2147483648,2147483647,268435455.875,-268435456.125",
  "int32 and eighth boundaries")
h.eq(join({42.0, 0.5}, ""), "420.5", "empty separator")
h.eq(join({42.0, 0.5}, "ab"), "42ab0.5", "multi-byte separator")
local longsep = string.rep("xyz", 1000)
h.eq(join({1.25, 0.1, -0.0, 1e20}, longsep),
  "1.25" .. longsep .. "0.1" .. longsep .. "-0" .. longsep .. "1e+20",
  "generic fallback with long separator")

local fractions = {0.0, 0.125, -0.125, 0.5, -0.5, 0.25, -0.0, 1.5, 1e20, 0/0}
local function roundtrip(n)
  local t, acc = {}, 0
  for k = 1, 8 do t[k] = k * 0.125 end
  for i = 1, n do
    t[i % 8 + 1] = (i % 16) * 0.125 - 0.5 + (i % 5) * 2.0
    local s = concat(t, i % 2 == 0 and "," or ":")
    for j = 1, #s do acc = (acc * 131 + s:byte(j)) % 1000000007 end
    acc = (acc * 131 + #s) % 1000000007
  end
  return acc
end
h.jit_consistent(roundtrip, "JIT/interpreter table.concat number hash", 1200)

local function probe_last()
  local t = {}
  for i = 1, #fractions do t[i] = fractions[i] end
  return join(t, "|")
end
h.jit_consistent(probe_last, "JIT/interpreter fallback parity")
h.done()
