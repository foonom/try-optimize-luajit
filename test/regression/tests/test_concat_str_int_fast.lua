-- Regression: a two-operand concatenation of a short constant string with an
-- integer (directly or via tostring()) lowers to one direct intern helper
-- call, instead of a temporary buffer put/bufstr chain. Exercise both operand
-- orders, negative/extreme integers, JIT/interpreter parity, the long-string
-- fallback, double operands, dynamic strings and __concat metamethods.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local function prefix(n)
  local out = {}
  for i = 1, n do out[i] = "k" .. i end
  return table.concat(out, ",")
end

local function suffix(n)
  local out = {}
  for i = 1, n do out[i] = i .. "!" end
  return table.concat(out, ",")
end

local function tostr_prefix(n)
  local out = {}
  for i = 1, n do out[i] = "v" .. tostring(i - 10) end
  return table.concat(out, ",")
end

local function tostr_suffix(n)
  local out = {}
  for i = 1, n do out[i] = tostring(i - 10) .. "e" end
  return table.concat(out, ",")
end

local r1 = h.jit_consistent(prefix, "string + int concat", 60)
local r2 = h.jit_consistent(suffix, "int + string concat", 60)
local r3 = h.jit_consistent(tostr_prefix, "string + tostring(int)", 60)
local r4 = h.jit_consistent(tostr_suffix, "tostring(int) + string", 60)
h.ok(r1:find("k60", 1, true) and r1:sub(1, 4) == "k1,k",
  "prefix concat values")
h.ok(r2:sub(1, 4) == "1!,2" and r2:find("60!", 1, true),
  "suffix concat values")
h.ok(r3:find("v-9", 1, true) and r3:find("v50", 1, true),
  "tostring prefix values")
h.ok(r4:find("-9e", 1, true) and r4:find("50e", 1, true),
  "tostring suffix values")

-- Extreme and boundary integers must format without buffer overrun.
local minint = -2147483647 - 1
h.eq("x" .. minint, "x-2147483648", "min int prefix")
h.eq(minint .. "x", "-2147483648x", "min int suffix")
h.eq("x" .. 2147483647, "x2147483647", "max int prefix")
h.eq(tostring(-2147483647 - 1) .. "!", "-2147483648!",
  "min int tostring suffix")
h.eq("zero" .. 0, "zero0", "zero prefix")

-- Strings longer than the inline copy window must keep the generic buffer
-- path and still be exact in both directions.
local long = string.rep("abcdefgh", 9) .. "Z"  -- 73 bytes
h.eq(string.format("%s", long .. 12345), long .. "12345", "long prefix")
h.eq(12345 .. long, "12345" .. long, "long suffix")
h.eq("long:" .. tostring(987), "long:987", "long short tostring")

-- Non-integer numbers and interchangeable dynamic strings keep generic concat.
h.eq("n" .. 1.5, "n1.5", "double prefix stays numeric")
h.eq(1.5 .. "n", "1.5n", "double suffix stays numeric")
h.eq("n" .. tostring(1.5), "n1.5", "tostring double stays numeric")
local dyn_a, dyn_b = "left", "right"
h.eq(dyn_a .. 7, "left7", "dynamic string prefix")
h.eq(7 .. dyn_b, "7right", "dynamic string suffix")

-- The helper result must be interned like any other concatenated string.
h.ok(rawequal("intern" .. 4242, ("intern" .. 42) .. "42"),
  "concat result is interned")

-- Metamethod dispatch on a non string/number operand must be unaffected.
local mt = {__concat = function(a, b)
  return (type(a) == "table" and "T" or tostring(a)) .. "|" ..
         (type(b) == "table" and "T" or tostring(b))
end}
local obj = setmetatable({}, mt)
h.eq(obj .. 9, "T|9", "table lhs __concat")
h.eq(9 .. obj, "9|T", "table rhs __concat")
h.eq(obj .. "s", "T|s", "table + string __concat")

h.assert_traced(function() return prefix(60) end, "string + int concat")
h.assert_traced(function() return suffix(60) end, "int + string concat")

h.done()
