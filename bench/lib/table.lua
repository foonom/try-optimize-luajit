-- Table workloads shared by bench/table.lua and
-- test/regression/tests/test_table.lua.
--
-- Keeping the benchmark's exact loops here means the regression test exercises
-- the same code that bench/table.lua times (the sieve/quicksort/binary-search
-- and numeric pattern from Phase 2/3). Each function returns the sum of its
-- store/load or allocation work, which has a closed form the test can check
-- independently.

local M = {}

-- Fills and reads back a dense array `n` times per round. The total is
-- rounds * (1 + ... + n) = rounds * n(n + 1) / 2.
function M.array_sum(rounds, n)
  local t, s = {}, 0
  for _ = 1, rounds do
    for i = 1, n do t[i] = i end
    for i = 1, n do s = s + t[i] end
  end
  return s
end

-- Same shape as array_sum, but with string keys so every store/load hashes.
-- The summed values are the same, so the closed form is identical.
function M.hash_sum(rounds, n)
  local t, s = {}, 0
  for _ = 1, rounds do
    for i = 1, n do t["k" .. i] = i end
    for i = 1, n do s = s + t["k" .. i] end
  end
  return s
end

-- Allocates a fresh two-field record per iteration. Each iteration adds
-- i + (i + 1) = 2i + 1, so the total is rounds * n(n + 2).
function M.alloc_sum(rounds, n)
  local s = 0
  for _ = 1, rounds do
    for i = 1, n do
      local p = {x = i, y = i + 1}
      s = s + p.x + p.y
    end
  end
  return s
end

return M
