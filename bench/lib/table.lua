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

-- Grows an array with the simple-push fast function (table.insert(t, v), which
-- the recorder lowers to an IR_ALEN guard plus an index store) and then drains
-- it from the end with table.remove(t), which is a Lua-level library function
-- and is traced into the caller. Each round removes n, n-1, ..., 1, so the
-- position-weighted total is rounds * sum(i * (n + 1 - i)) = rounds *
-- n(n + 1)(n + 2)/6. The weight makes the checksum depend on the drain order:
-- removing from the front instead would give sum(i * i) = n(n + 1)(2n + 1)/6.
function M.insert_remove(rounds, n)
  local s = 0
  for _ = 1, rounds do
    local t = {}
    for i = 1, n do table.insert(t, i) end
    for i = 1, n do s = s + table.remove(t) * i end
  end
  return s
end

return M
