-- Quicksort used by bench/algorithms.lua and guarded by
-- test/regression/tests/test_quicksort.lua.
--
-- The whole sort is ONE loop, partition step and range bookkeeping included.
-- An earlier version wrapped a partition loop in a short stack-drain loop; the
-- two loops are a tracing hazard: whichever loop reaches its hot count first
-- becomes the root trace, and when the recorder then reaches the other loop it
-- aborts with "inner loop in root trace" (~8% of fresh processes). Earlier
-- merged variants were rejected because they cost 3.4-66% runtime, but those
-- put the drain in a separate flag test. Here the finish test is the natural
-- end of the partition step: `i > gt` means this partition is done, so the
-- same branch pushes the two pending children and pops the next range. The
-- hot path stays a three-way partition with `pivot`/`lt`/`i`/`gt` in locals,
-- measures the same as the two-loop version, and records deterministically as
-- one root loop trace with side exits.
--
-- The three-way split moves values equal to the pivot out of the remaining
-- ranges, so all-equal and duplicate-heavy inputs finish in one linear pass.
-- Pending ranges live in an explicit stack (no recursion, no C-stack limit)
-- and only non-empty children are pushed, so a balanced split stores O(log n)
-- ranges and a maximally unbalanced one stores O(1).

local function quicksort(t, lo, hi)
  if lo >= hi then return end
  local stack = {}
  local top = 0
  local pivot = t[(lo + hi) >> 1]
  local lt, i, gt = lo, lo, hi
  while true do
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
    if i > gt then
      -- Partition done. Push the non-empty left/right ranges, then pop the
      -- next pending range and set up its partition in the same iteration.
      if lt - 1 > lo then
        stack[top + 1] = lo
        stack[top + 2] = lt - 1
        top = top + 2
      end
      if gt + 1 < hi then
        stack[top + 1] = gt + 1
        stack[top + 2] = hi
        top = top + 2
      end
      if top == 0 then break end
      hi = stack[top]
      lo = stack[top - 1]
      top = top - 2
      pivot = t[(lo + hi) >> 1]
      lt, i, gt = lo, lo, hi
    end
  end
end

return quicksort
