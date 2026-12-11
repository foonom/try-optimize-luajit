-- String pattern-matching workloads shared by bench/pattern.lua and
-- test/regression/tests/test_pattern.lua.
--
-- The string library's pattern matcher is C code, so these workloads measure
-- the C-call/trace boundary rather than a compiled Lua loop: the surrounding
-- loop is traced while each match call runs the matcher. They complement
-- bench/lib/string.lua, which only covers plain-find, concat and format.
--
-- Every function returns a byte count that the regression test can compute
-- independently, so a pattern rewrite that silently changes the matches fails
-- instead of just timing differently.

local M = {}

-- Rewrites every "x<digits>" token of a comma-joined line through
-- "x(%d+)" -> "<%1>". A token "x<i>" is 1 + #i bytes and becomes "<i>", i.e.
-- 2 + #i bytes, so one round adds #src + n, where #src counts the n - 1
-- separators. n = 0 yields an empty source and returns 0.
function M.gsub_rounds(rounds, n)
  local sum = 0
  for _ = 1, rounds do
    local t = {}
    for i = 1, n do t[i] = "x" .. i end
    local src = table.concat(t, ",")
    local out = src:gsub("x(%d+)", "<%1>")
    sum = sum + #out
  end
  return sum
end

-- Scans a repeating "name=number" line with gmatch and sums the byte lengths
-- of the captures. One block contributes #alpha + #1 + #beta + #22 +
-- #gamma + #333 = 5 + 1 + 4 + 2 + 5 + 3 = 20 bytes, so the result is
-- 20 * blocks * rounds regardless of the trailing separator.
function M.gmatch_rounds(rounds, blocks)
  local line = string.rep("alpha=1,beta=22,gamma=333,", blocks)
  local sum = 0
  for _ = 1, rounds do
    for name, number in line:gmatch("(%a+)=(%d+)") do
      sum = sum + #name + #number
    end
  end
  return sum
end

-- Matches a freshly built "k<i>=<i * 7>" record with anchored captures and
-- sums the capture lengths. Each round adds 1 + #i for the key and #(i * 7)
-- for the value, i.e. 1 + #i + #(7i).
function M.match_rounds(rounds, n)
  local sum = 0
  for _ = 1, rounds do
    for i = 1, n do
      local key, value = ("k" .. i .. "=" .. i * 7):match("^(k%d+)=(%d+)$")
      sum = sum + #key + #value
    end
  end
  return sum
end

return M
