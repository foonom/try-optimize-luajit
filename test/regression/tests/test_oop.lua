-- Regression: the metamethod workloads used by bench/oop.lua must keep their
-- results against independent models, must really dispatch through their
-- metatables, and must produce identical results when JIT compiled and when
-- interpreted.
--
-- The loops live in bench/lib/oop.lua so this test exercises the benchmark's
-- exact code. Small sizes are used here; the benchmark checksums themselves
-- are pinned by test/bench_suite.lua.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")
local oop = dofile(dir .. "/../../../bench/lib/oop.lua")

-- Independent models, written as plain loops with no metatables: they describe
-- what a hand-written program does, so the workloads are checked against
-- ordinary arithmetic instead of another copy of the same dispatch code.
local function method_model(rounds, n)
  local total = 0
  for _ = 1, rounds do
    local value = 0
    for _ = 1, n do
      value = value + 3 -- Counter.new(3) and advance() adds one step
      total = total + value -- ... and returns the running value
    end
  end
  return total
end

local function chain_model(rounds, n)
  local total = 0
  for _ = 1, rounds do
    for _ = 1, n do
      total = total + 7 + 1 + 2 -- unit + extra + own
    end
  end
  return total
end

local function arith_model(rounds, n)
  local total = 0
  for _ = 1, rounds do
    local x = 0
    for _ = 1, n do x = x + 1 end
    total = total + x
  end
  return total
end

-- Pinned small values, including the zero-round and empty-range edges.
h.eq(oop.method_rounds(0, 5), 0, "method_rounds with no rounds is 0")
h.eq(oop.method_rounds(1, 0), 0, "method_rounds with no iterations is 0")
h.eq(oop.method_rounds(1, 1), 3, "method_rounds of one call returns one step")
h.eq(oop.method_rounds(1, 3), 18, "method_rounds of three calls is 3 + 6 + 9")
h.eq(oop.method_rounds(2, 3), 36, "method_rounds of two rounds restarts at zero")

h.eq(oop.chain_rounds(0, 5), 0, "chain_rounds with no rounds is 0")
h.eq(oop.chain_rounds(1, 0), 0, "chain_rounds with no iterations is 0")
h.eq(oop.chain_rounds(1, 1), 10, "chain_rounds reads unit + extra + own")
h.eq(oop.chain_rounds(1, 4), 40, "chain_rounds of four iterations is 40")
h.eq(oop.chain_rounds(2, 4), 80, "chain_rounds of two rounds is 80")

h.eq(oop.arith_rounds(0, 5), 0, "arith_rounds with no rounds is 0")
h.eq(oop.arith_rounds(1, 0), 0, "arith_rounds with no additions is 0")
h.eq(oop.arith_rounds(1, 1), 1, "arith_rounds of one addition is 1")
h.eq(oop.arith_rounds(1, 10), 10, "arith_rounds of ten additions is 10")
h.eq(oop.arith_rounds(3, 7), 21, "arith_rounds of three rounds is 21")

-- Cross-check whole grids against the plain models.
for _, casep in ipairs({
  { "method_rounds", oop.method_rounds, method_model },
  { "chain_rounds", oop.chain_rounds, chain_model },
  { "arith_rounds", oop.arith_rounds, arith_model },
}) do
  local name, fn, model = casep[1], casep[2], casep[3]
  local bad = 0
  for rounds = 0, 5 do
    for n = 0, 100 do
      if fn(rounds, n) ~= model(rounds, n) then bad = bad + 1 end
    end
  end
  h.eq(bad, 0, name .. " matches its plain-loop model on a 0..5 x 0..100 grid")
end

-- The workloads must dispatch through their metatables, not through copied or
-- inlined values. Pin the shapes, then prove it dynamically: a change to the
-- exposed class/prototype tables has to change the workload's result.
h.ok(rawget(oop.Counter.new(1), "advance") == nil,
  "objects do not carry their own advance field")
h.eq(getmetatable(oop.Counter.new(1)), oop.Counter,
  "method objects use the exported class table as metatable")
h.eq(oop.Counter.__index, oop.Counter, "the class table is its own __index")

local saved_advance = oop.Counter.advance
oop.Counter.advance = function(self, ...) return 1000 end
h.eq(oop.method_rounds(1, 3), 3000,
  "method_rounds calls the method through the class table")
oop.Counter.advance = saved_advance
h.eq(oop.method_rounds(1, 3), 18, "method_rounds restores the original method")

h.ok(rawget(oop.chain_leaf, "unit") == nil and rawget(oop.chain_leaf, "extra") == nil,
  "the leaf has neither inherited field")
h.eq(getmetatable(oop.chain_leaf).__index, oop.chain_mid,
  "the leaf prototype links to the middle table")
h.eq(getmetatable(oop.chain_mid).__index, oop.chain_base,
  "the middle prototype links to the base table")

local saved_extra = oop.chain_mid.extra
oop.chain_mid.extra = 99
h.eq(oop.chain_rounds(1, 3), 3 * (7 + 99 + 2),
  "chain_rounds resolves extra through the middle table")
oop.chain_mid.extra = saved_extra
h.eq(oop.chain_rounds(1, 3), 30, "chain_rounds restores the original field")

h.ok(rawget(oop.Vec.new(1), "__add") == nil, "vectors do not carry __add")
h.ok(type(oop.Vec.__add) == "function", "the vector class defines __add")

local saved_add = oop.Vec.__add
oop.Vec.__add = function(a, b) return oop.Vec.new(a.x + b.x + 1000) end
h.eq(oop.arith_rounds(1, 2), 2 * 1001,
  "arith_rounds adds through the __add metamethod")
oop.Vec.__add = saved_add
h.eq(oop.arith_rounds(1, 2), 2, "arith_rounds restores the original __add")

-- JIT/interpreter parity at sizes large enough to be fully traced.
h.eq(h.jit_consistent(oop.method_rounds, "method_rounds", 3, 200),
  method_model(3, 200), "method_rounds 3 x 200: JIT result matches the interpreter")
h.eq(h.jit_consistent(oop.chain_rounds, "chain_rounds", 3, 200),
  chain_model(3, 200), "chain_rounds 3 x 200: JIT result matches the interpreter")
h.eq(h.jit_consistent(oop.arith_rounds, "arith_rounds", 3, 200),
  arith_model(3, 200), "arith_rounds 3 x 200: JIT result matches the interpreter")

-- All three loops must actually be compiled; otherwise the parity checks above
-- only exercised the interpreter.
h.assert_traced(function() return oop.method_rounds(10, 200) end, "method_rounds")
h.assert_traced(function() return oop.chain_rounds(10, 200) end, "chain_rounds")
h.assert_traced(function() return oop.arith_rounds(10, 200) end, "arith_rounds")

h.done()
