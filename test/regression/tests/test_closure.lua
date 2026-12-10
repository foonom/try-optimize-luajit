-- Regression: the closure workloads used by bench/closure.lua must keep their
-- results against closed forms built from plain arithmetic, must really go
-- through a Lua closure (upvalue counter) and a Lua-function generic-for
-- iterator rather than a rewritten numeric walk, and must produce identical
-- results when JIT compiled and when interpreted.
--
-- The loops live in bench/lib/closure.lua so this test exercises the
-- benchmark's exact code. Small sizes are used here; the benchmark checksums
-- themselves are pinned by test/bench_suite.lua.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")
local closure = dofile(dir .. "/../../../bench/lib/closure.lua")

-- M.range is the fixture every model below assumes: a contiguous array part
-- t[i] = i.
local t = closure.range(5)
h.eq(t[1], 1, "range fills the start with the index")
h.eq(t[5], 5, "range fills the end with the index")
h.eq(#t, 5, "range leaves a contiguous array part")
h.eq(#closure.range(0), 0, "range(0) is an empty table")

-- Edges: no iterations, and no elements to visit.
h.eq(closure.upvalue_sum(0, 5), 0, "upvalue_sum with n = 0 is 0")
h.eq(closure.upvalue_sum(10, 0), 0, "upvalue_sum with no rounds is 0")
h.eq(closure.iterator_sum({}, 5), 0, "iterator_sum of an empty table is 0")
h.eq(closure.iterator_sum(t, 0), 0, "iterator_sum with no rounds is 0")

-- Closed forms:
--   upvalue  = rounds * n            (the counter runs 1..n each round)
--   iterator = rounds * m * (m + 1)  (it visits 2, 4, ..., 2m; m = n // 2)
local upvalue_bad, iterator_bad = 0, 0
for rounds = 0, 5 do
  for n = 0, 40 do
    local tbl = closure.range(n)
    local m = math.floor(n / 2)
    if closure.upvalue_sum(n, rounds) ~= rounds * n then
      upvalue_bad = upvalue_bad + 1
    end
    if closure.iterator_sum(tbl, rounds) ~= rounds * m * (m + 1) then
      iterator_bad = iterator_bad + 1
    end
  end
end
h.eq(upvalue_bad, 0, "upvalue_sum matches rounds * n on a 0..5 x 0..40 grid")
h.eq(iterator_bad, 0,
  "iterator_sum matches rounds * m * (m + 1) on a 0..5 x 0..40 grid")

-- The iterator protocol itself: step_iter yields only the even indices.
local seq = closure.range(6)
local idxs = {}
local i, v = closure.step_iter(seq, 0)
while i do
  idxs[#idxs + 1] = i
  i, v = closure.step_iter(seq, i)
end
h.eq(#idxs, 3, "step_iter visits half of a 1..6 array")
h.eq(table.concat(idxs, ","), "2,4,6", "step_iter visits every second index")
h.eq(closure.step_iter(seq, 6), nil, "step_iter stops past the last element")

-- Semantics a rewritten numeric walk would miss:
--   * a hole at an odd index is stepped over (ipairs would stop),
--   * hash keys are ignored,
--   * mutating an even element changes the result, an odd one does not.
local holed = { [1] = 1, [2] = 2, [4] = 4 }
h.eq(closure.iterator_sum(holed, 1), 6, "iterator_sum steps over a hole")
local hashed = closure.range(4)
hashed["k2"] = 1000
h.eq(closure.iterator_sum(hashed, 1), 6, "iterator_sum ignores string keys")
local mutable = closure.range(6)
h.eq(closure.iterator_sum(mutable, 1), 12, "iterator_sum of the 1..6 fixture is 12")
mutable[4] = 1004
h.eq(closure.iterator_sum(mutable, 1), 1012, "iterator_sum sees an even-element write")
mutable[3] = 1003
h.eq(closure.iterator_sum(mutable, 1), 1012, "iterator_sum ignores an odd-element write")

-- The upvalue must be shared by every call to the same counter closure, and
-- must be fresh for each upvalue_sum call (a global would accumulate).
h.eq(closure.upvalue_sum(3, 2), 6, "upvalue_sum of 2 x 3 is 6")
h.eq(closure.upvalue_sum(3, 2), 6, "a second call starts from a fresh counter")

-- Dispatch: these fail if the workloads are "optimized" into plain local
-- arithmetic (upvalue) or an ipairs walk (iterator).
local real_counter = closure.make_counter
closure.make_counter = function()
  local n = 1000
  return function()
    n = n + 1
    return n
  end
end
h.eq(closure.upvalue_sum(3, 2), 1006,
  "upvalue_sum really calls M.make_counter (the counter ends at 1006)")
closure.make_counter = real_counter
h.eq(closure.upvalue_sum(3, 2), 6, "restoring the counter restores upvalue_sum")

local real_iter = closure.step_iter
closure.step_iter = function(tbl, idx)
  idx = idx + 1
  local val = tbl[idx]
  if val ~= nil then return idx, val end
end
h.eq(closure.iterator_sum(closure.range(3), 2), 12,
  "iterator_sum really uses M.step_iter (a full walk gives 12)")
closure.step_iter = real_iter
h.eq(closure.iterator_sum(closure.range(3), 2), 4, "restoring the iterator restores iterator_sum")

-- JIT/interpreter parity at sizes large enough to be fully traced.
local big = closure.range(100000)
h.eq(h.jit_consistent(closure.upvalue_sum, "upvalue_sum", 200000, 5),
  200000 * 5, "upvalue_sum 5 x 200000: JIT result matches the interpreter")
h.eq(h.jit_consistent(closure.iterator_sum, "iterator_sum", big, 5),
  5 * 50000 * 50001,
  "iterator_sum 5 x 100000: JIT result matches the interpreter")

-- Both loops must actually be compiled; otherwise the parity checks above
-- only exercised the interpreter.
h.assert_traced(function() return closure.upvalue_sum(200, 5) end, "upvalue_sum")
h.assert_traced(function() return closure.iterator_sum(big, 2) end, "iterator_sum")

h.done()
