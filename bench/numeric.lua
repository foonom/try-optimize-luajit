-- Numeric loop microbenchmarks: integer arithmetic, floating point and bit ops.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local b = dofile(dir .. "/lib/bench.lua")
local bit = require("bit")

local function int_sum(n)
  local s = 0
  for i = 1, n do s = s + i * 2 end
  return s
end

local function float_mix(n)
  local x, s = 0.5, 0
  for i = 1, n do
    x = x + 1.25
    s = s + x * 0.5
  end
  return math.floor(s)
end

local function bit_mix(n)
  local x = 0x12345678
  for i = 1, n do
    x = bit.bxor(bit.rol(x, 5), i)
    x = bit.band(x, 0x7fffffff)
  end
  return x
end

b.run("numeric/int_sum", 400000020000000, function() return int_sum(20000000) end)
b.run("numeric/float_mix", 125000011250000, function() return float_mix(20000000) end)
b.run("numeric/bit_mix", 377065184, function() return bit_mix(25000000) end)
