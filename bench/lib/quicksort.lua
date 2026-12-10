-- Quicksort used by bench/algorithms.lua and guarded by
-- test/regression/tests/test_quicksort.lua.
--
-- The partition is deliberately ONE flat loop. The previous Hoare partition
-- nested two scan loops inside the partition loop, which made the LuaJIT
-- recorder abort with "inner loop in root trace" / "leaving loop in root
-- trace" (see the Phase 2 audit in BENCH_LOG.md). A single loop records as a
-- root trace with side exits at the data-dependent branches instead.
--
-- The three-way split also moves values equal to the pivot out of the
-- recursive calls, so all-equal and duplicate-heavy inputs finish in one
-- linear partition pass rather than degenerating to quadratic time.

local function quicksort(t, lo, hi)
  if lo >= hi then return end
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
  quicksort(t, lo, lt - 1)
  quicksort(t, gt + 1, hi)
end

return quicksort
