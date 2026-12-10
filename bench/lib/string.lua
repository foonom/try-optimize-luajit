-- String workloads shared by bench/string.lua and
-- test/regression/tests/test_string.lua.
--
-- Keeping the benchmark's exact loops here means the regression test exercises
-- the same code that bench/string.lua times (the sieve/quicksort/binary-search
-- and numeric/table pattern from Phase 2/3). Each function returns the summed
-- byte length of the strings it builds or scans, which the test can check
-- against an independent length calculation.
--
-- The haystack is a plain local upvalue, exactly as it was in bench/string.lua
-- before the split. It is exposed as M.haystack only so the regression test can
-- pin its contents; the loops never look it up through the module table.

local M = {}

-- 1000 blocks of "abc123xyz,"; "123xyz" occurs exactly once per block, so a
-- full scan finds 1000 matches of 6 bytes each.
local haystack = string.rep("abc123xyz,", 1000)
M.haystack = haystack

-- Builds a fresh comma-joined list of "item" .. i per round and sums the
-- result's length. For n >= 1 the length is
--   4n + (decimal digits of i, i = 1..n) + (n - 1) separators.
function M.concat_rounds(rounds, n)
  local s = 0
  for _ = 1, rounds do
    local t = {}
    for i = 1, n do t[i] = "item" .. i end
    s = s + #table.concat(t, ",")
  end
  return s
end

-- Scans the whole haystack for "123xyz" per round, advancing past each match.
-- Each round adds 1000 * 6 bytes, so the total is rounds * 6000.
function M.find_rounds(rounds)
  local c = 0
  for _ = 1, rounds do
    local pos = 1
    while true do
      local s, e = string.find(haystack, "123xyz", pos, true)
      if not s then break end
      c = c + (e - s + 1)
      pos = e + 1
    end
  end
  return c
end

-- Formats one "i:item:i*0.5" record per iteration. With %.2f the float part is
-- always floor(i/2) followed by ".00" or ".50", i.e. 3 + the digits of
-- floor(i/2) bytes, so each record is #i + 6 + #floor(i/2) + 3 bytes long.
function M.format_rounds(n)
  local s = 0
  for i = 1, n do
    s = s + #string.format("%d:%s:%.2f", i, "item", i * 0.5)
  end
  return s
end

return M
