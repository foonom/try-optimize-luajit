-- Quicksort used by bench/algorithms.lua and guarded by
-- test/regression/tests/test_quicksort.lua.
--
-- The partition is deliberately ONE flat loop. The previous Hoare partition
-- nested two scan loops inside the partition loop, which made the LuaJIT
-- recorder abort with "inner loop in root trace" / "leaving loop in root
-- trace" (see the Phase 2 audit in BENCH_LOG.md). A single loop records as a
-- root trace with side exits at the data-dependent branches instead.
--
-- The recursion is replaced by an explicit range stack (see the "quicksort
-- recursion side-trace volume" evaluation in BENCH_LOG.md): recursive calls
-- get traced at many different points, which produced ~3x more traces, and
-- tracing back into a recursive call re-introduced "inner loop in root trace"
-- aborts. A single non-recursive function keeps the partition loop as the only
-- loop, records deterministically, and cannot overflow the C stack.
--
-- The three-way split also moves values equal to the pivot out of the
-- recursive calls, so all-equal and duplicate-heavy inputs finish in one
-- linear partition pass rather than degenerating to quadratic time.

local function quicksort(t, lo, hi)
  local stack = {lo, hi}
  local top = 2
  while top > 0 do
    hi = stack[top]
    lo = stack[top - 1]
    top = top - 2
    if lo < hi then
      local pivot = t[(lo + hi) >> 1]
      local lt, i, gt = lo, lo, hi
      while i <= gt do
        local v = t[i]
        if v < pivot then
          t[lt], t[i] = v, t[lt]
          lt = lt + 1
          i = i + 1
        elseif v > pivot then
          t[i], t[gt] = t[gt], v
          gt = gt - 1
        else
          i = i + 1
        end
      end
      -- Push both pending ranges. Empty ranges are harmless: they are popped
      -- and skipped by the `lo < hi` guard. On balanced splits the stack holds
      -- O(log n) ranges; the median pivot makes sorted/reverse input balanced.
      stack[top + 1] = lo
      stack[top + 2] = lt - 1
      stack[top + 3] = gt + 1
      stack[top + 4] = hi
      top = top + 4
    end
  end
end

return quicksort
