-- Call-boundary workloads shared by bench/call.lua and
-- test/regression/tests/test_call.lua.
--
-- Keeping the benchmark's exact loops here means the regression test exercises
-- the same code that bench/call.lua times (the pattern used by every other
-- family since Phase 2). The three drivers enter and leave Lua functions in
-- three different ways, i.e. through three different recorder paths:
--
--   * vararg_sum  calls a vararg helper. The callee header is BC_FUNCV, its
--                 `...` is read with BC_VARG, and `select` is the
--                 `recff_select` fast function in both modes ('#' and a
--                 constant index). The helper is small enough to be inlined
--                 into the caller's trace.
--   * pcall_sum   wraps a call in `pcall`, i.e. the `recff_pcall` fast
--                 function. This is the compiled (non-error) path: the
--                 protected call, the callee body and the return value all
--                 stay inside the trace, so no stack unwind happens.
--   * tail_sum    walks a list with a tail-recursive helper. `return f(x)` is
--                 BC_CALLT, which LuaJIT records as a special
--                 "tail-recursion" root trace instead of a loop.
--
-- Each function returns a closed form of its work (see the callers), so the
-- checks do not depend on recorded magic numbers.
--
-- The *error* path of pcall and closure creation inside a loop are not
-- covered because the recorder rejects them: an unwind out of a protected call
-- aborts with "NYI: return to lower frame" and `FNEW` aborts with "NYI:
-- bytecode FNEW" (see "call-boundary benchmark family" in BENCH_LOG.md).
-- Both are documented rejections, not workloads that could be kept
-- abort-free; a benchmark of either would be interpreted and would trip the
-- health gate.

local M = {}

-- Vararg helper: forwards three numbers and its own argument count. It has no
-- inner loop, so nothing but the caller's loop can become a root trace. It is
-- exported so the regression test can swap it for a function that returns the
-- forwarded argument count: that proves the workload really makes a vararg
-- call with the three values instead of computing the result itself.
local function pick(...)
  local n = select("#", ...)
  return select(1, ...) + select(2, ...) + select(3, ...) + n
end
M.pick = pick

-- Each iteration adds i + (i + 1) + (i + 2) + 3 = 3i + 6, so the total is
-- rounds * (3 * n(n + 1) / 2 + 6n) = rounds * 3 * n * (n + 5) / 2.
-- The helper is read once per call, so the hot loop has no extra table lookup.
function M.vararg_sum(rounds, n)
  local p = M.pick
  local s = 0
  for _ = 1, rounds do
    for i = 1, n do s = s + p(i, i + 1, i + 2) end
  end
  return s
end

-- Callee for the protected call. It is read once per call (outside the timed
-- loops) so the benchmark never pays for a table lookup in its hot loop, but
-- the regression test can still swap `M.double` for a raising function to
-- prove the workload really goes through `pcall`: a plain call would raise.
-- The default callee never raises, because the raising path is untraceable
-- (see the header comment).
local function double(x) return x * 2 end
M.double = double

-- Each iteration adds 2i, so the total is rounds * n(n + 1).
function M.pcall_sum(rounds, n)
  local f = M.double
  local s = 0
  for _ = 1, rounds do
    for i = 1, n do
      local ok, v = pcall(f, i)
      if ok then s = s + v end
    end
  end
  return s
end

-- Tail-recursive sum of 1..n: every step is a BC_CALLT, so the recursion is
-- compiled as a tail-recursion trace rather than growing the stack.
local function step(i, n, acc)
  if i > n then return acc end
  return step(i + 1, n, acc + i)
end

-- Each round adds 1 + ... + n, so the total is rounds * n(n + 1) / 2.
function M.tail_sum(rounds, n)
  local s = 0
  for _ = 1, rounds do s = s + step(1, n, 0) end
  return s
end

return M
