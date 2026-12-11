-- Metamethod / object-dispatch workloads shared by bench/oop.lua and
-- test/regression/tests/test_oop.lua.
--
-- The rest of the suite only exercises plain table and library access, so the
-- VM's metamethod paths were never timed or trace-checked. These workloads
-- enter the two an ordinary program hits: `__index` (a method lookup through a
-- class table, and a multi-level prototype chain) and `__add` (arithmetic on a
-- metatable-bearing value, which has no primitive fast path). Traced code
-- guards each of them with a metatable/field check, so they are compiled
-- dispatch, not an interpreter fallback.
--
-- Every function returns an exact integer well below 2^53 for the benchmark
-- and test sizes, and the regression test recomputes it independently, so a
-- dispatch change cannot silently produce a different result.

local M = {}

-- 1. Method dispatch: the "advance" lookup misses the object and goes through
-- `__index` to the class table; the call is a plain Lua call whose body writes
-- a field.
local Counter = {}
Counter.__index = Counter

function Counter.new(step)
  return setmetatable({value = 0, step = step}, Counter)
end

function Counter:advance()
  self.value = self.value + self.step
  return self.value
end

-- advance() returns step, 2 * step, ..., n * step, so one round adds
-- step * n * (n + 1) / 2 and the total is rounds * step * n * (n + 1) / 2.
function M.method_rounds(rounds, n)
  local sum = 0
  for _ = 1, rounds do
    local c = Counter.new(3)
    for _ = 1, n do
      sum = sum + c:advance()
    end
  end
  return sum
end

-- 2. Prototype chain: `leaf` has no `unit` or `extra` field, so each lookup
-- walks one or two `__index` hops. The chain never changes, so the trace
-- guards it once. The value read is unit (7) + extra (1) + own (2) = 10.
local chain_base = {unit = 7}
local chain_mid = setmetatable({extra = 1}, {__index = chain_base})
local chain_leaf = setmetatable({own = 2}, {__index = chain_mid})

function M.chain_rounds(rounds, n)
  local sum = 0
  for _ = 1, rounds do
    for _ = 1, n do
      sum = sum + chain_leaf.unit + chain_leaf.extra + chain_leaf.own
    end
  end
  return sum
end

-- 3. Arithmetic metamethod: `acc + one` has no primitive fast path, so the VM
-- dispatches to `__add`, which allocates a fresh vector. Each round adds n
-- ones to a zero vector, so one round contributes n and the total is
-- rounds * n.
local Vec = {}
Vec.__index = Vec

function Vec.new(x)
  return setmetatable({x = x}, Vec)
end

Vec.__add = function(a, b)
  return setmetatable({x = a.x + b.x}, Vec)
end

function M.arith_rounds(rounds, n)
  local one = Vec.new(1)
  local sum = 0
  for _ = 1, rounds do
    local acc = Vec.new(0)
    for _ = 1, n do
      acc = acc + one
    end
    sum = sum + acc.x
  end
  return sum
end

-- The class and prototype tables are exposed so the regression test can pin
-- that the workloads really dispatch through them. Without these, a workload
-- could be "optimized" into a plain field read or an inlined method body and
-- still return the right number, silently dropping the metamethod coverage
-- these benchmarks exist for.
M.Counter = Counter
M.Vec = Vec
M.chain_base = chain_base
M.chain_mid = chain_mid
M.chain_leaf = chain_leaf

return M
