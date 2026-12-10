-- Closure workloads shared by bench/closure.lua and
-- test/regression/tests/test_closure.lua.
--
-- Keeping the benchmark's exact loops here means the regression test exercises
-- the same code that bench/closure.lua times (the pattern used by every other
-- bench/lib module). The two drivers reach VM paths no other family covers:
--
--   * upvalue_sum calls a Lua closure that reads and writes an upvalue
--     (`n = n + 1`, emitted as UGET/USETV) once per iteration. The iterator
--     family only walks tables and the call family only enters and leaves
--     functions, so the closure body -- which the JIT inlines into the loop
--     trace as a FUNCF section -- was never timed. The loop is flat
--     (n * rounds iterations) so it records one root loop trace plus one side
--     trace; the nested variant recorded three side traces for the same loop,
--     which only pads the trace count the health gate budgets.
--   * iterator_sum runs a generic `for ... in f, s, var` loop whose iterator
--     is an ordinary Lua function (step_iter), not the `pairs`/`ipairs`/`next`
--     fast paths. That records as ITERC/ITERL around a FUNCC call to the
--     iterator, so the per-yield function call is traced. step_iter yields
--     every second element, which makes the workload's result differ from any
--     full walk (a rewrite to ipairs would change the checksum).
--
-- M.make_counter is a table field on purpose: the regression test replaces it
-- to prove upvalue_sum really goes through the closure instead of computing a
-- formula. Likewise M.step_iter can be swapped for a full-range iterator.

local M = {}

-- A closure that shares one upvalue between all calls. About one process in
-- ten records its `return` as a root trace before the loop trace inlines it,
-- so the health gate budgets for one extra trace instead of pinning a total.
function M.make_counter()
  local n = 0
  return function()
    n = n + 1
    return n
  end
end

-- Final counter value after n * rounds increments = rounds * n.
function M.upvalue_sum(n, rounds)
  local bump = M.make_counter()
  local s = 0
  for _ = 1, n * rounds do s = bump() end
  return s
end

-- Lua iterator: yields t[2], t[4], ... (every second element).
function M.step_iter(t, i)
  i = i + 2
  local v = t[i]
  if v ~= nil then return i, v end
end

-- For t[i] = i, the visited values are 2, 4, ..., 2m with m = n // 2, so the
-- result is rounds * m * (m + 1).
function M.iterator_sum(t, rounds)
  local s = 0
  for _ = 1, rounds do
    for _, v in M.step_iter, t, 0 do s = s + v end
  end
  return s
end

-- Deterministic array part t[i] = i for the iterator workload.
function M.range(n)
  local t = {}
  for i = 1, n do t[i] = i end
  return t
end

return M
