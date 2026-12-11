-- Regression: JIT-compiled results must be identical to interpreter results.
-- Any optimizer or trace-recorder change that alters semantics for these
-- integer, float, bit, string and table workloads must fail this test.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local function sum_ints(n)
  local s = 0
  for i = 1, n do
    s = s + i * 3 - (i % 7)
  end
  return s
end

local function sum_floats(n)
  local s = 0.5
  for i = 1, n do
    s = s + i * 0.25
  end
  return s
end

local function bit_mix(n)
  local x = 0
  for i = 1, n do
    x = bit.bxor(x, bit.lshift(i, 3))
    x = bit.band(x, 0x7fffffff)
    x = bit.bor(x, bit.rshift(i, 1))
    x = bit.arshift(x, 2)
  end
  return x
end

local function str_build(n)
  local t = {}
  for i = 1, n do
    t[i] = tostring(i % 10)
  end
  return table.concat(t)
end

local function table_ops(n)
  local t = {}
  for i = 1, n do
    t[i] = i * 2
  end
  local s = 0
  for i = 1, n do
    s = s + t[i]
  end
  for i = n, 1, -3 do
    t[i] = nil
  end
  local left = 0
  for _ in pairs(t) do
    left = left + 1
  end
  return s, left, #t
end

local function loop_edges()
  local hits = 0
  for _ = 1, 0 do hits = hits + 1 end        -- empty ascending loop
  for _ = 1, 3, -1 do hits = hits + 1 end    -- empty descending loop
  for i = 1.5, 3 do hits = hits + i end      -- float loop bounds
  return hits
end

h.jit_consistent(sum_ints, "integer loop", 1000)
h.jit_consistent(sum_floats, "float loop", 250)
h.jit_consistent(bit_mix, "bit operations", 300)
h.jit_consistent(str_build, "string building", 500)
h.jit_consistent(table_ops, "table operations", 400)
h.jit_consistent(loop_edges, "loop edge cases")

-- The integer loop above is hot enough to be traced; make sure the regression
-- suite really exercises compiled code rather than only the interpreter.
h.assert_traced(function() return sum_ints(1000) end, "sum_ints")

h.done()
