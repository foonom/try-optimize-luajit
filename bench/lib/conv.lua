-- Conversion fast-function workloads shared by bench/conv.lua and
-- test/regression/tests/test_conv.lua.
--
-- Every family so far either does arithmetic, walks tables, or calls a library
-- function that the recorder lowers to a *fixed* fast function. The two
-- number/string conversions every program ends up in (logging, serialization,
-- config parsing) are separate recorder paths in src/lj_ffrecord.c:
--
--   * tostring(number) -> IR_TOSTR, i.e. lj_strfmt's number formatting runs
--     inside the trace and allocates a string (recff_tostring),
--   * tonumber(string) -> IR_STRTO, i.e. a runtime string scan back to a
--     number (recff_tonumber; the recorded string only fixes the parse, the
--     conversion itself is in the trace).
--
-- Both drivers are one flat loop (n * rounds iterations), the same shape the
-- numeric/math/strfast families use, so each records a single root loop trace
-- with no nested-loop side traces. Results are exact integers well below 2^53.

local M = {}

-- 1. number -> string: accumulate the decimal length of every integer in
-- 1 .. n * rounds. The regression test models the same sum by counting digits
-- with integer division, i.e. without calling tostring, so a workload change
-- (dropping the conversion, converting something else) changes the result.
function M.tostring_sum(rounds, n)
  local s = 0
  for i = 1, n * rounds do
    s = s + #tostring(i)
  end
  return s
end

-- 2. string -> number: format i, append a zero and parse the result back, so
-- the value really travels through a string. One step adds 10 * i, i.e.
-- 10 * n(n + 1)/2 per round. The appended zero matters: a round trip without
-- it would sum to sum(i) and the checksum could not tell a parser that was
-- replaced by the original number (the dispatch assertion in the regression
-- test covers that case instead).
function M.tonumber_sum(rounds, n)
  local s = 0
  for i = 1, n * rounds do
    s = s + tonumber(tostring(i) .. "0")
  end
  return s
end

return M
