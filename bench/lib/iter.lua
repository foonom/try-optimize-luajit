-- Table-iteration workloads shared by bench/iter.lua and
-- test/regression/tests/test_iter.lua.
--
-- Keeping the benchmark's exact loops here means the regression test exercises
-- the same code that bench/iter.lua times (the sieve/quicksort/binary-search,
-- numeric, table, string, coroutine, ffi, pattern and oop pattern from Phase
-- 2/3/6). The three drivers walk the same table shape three ways:
--
--   * pairs_sum  uses `for _, v in pairs(t)`. LuaJIT compiles that loop to the
--                specialized ITERN bytecode and records it with rec_itern, so
--                the trace loops over the table nodes directly instead of
--                calling `next` once per entry,
--   * ipairs_sum uses `for _, v in ipairs(t)`, the generic ITERC/ITERL loop
--                whose iterator is the `ipairs_aux` fast function
--                (recff_ipairs_aux); it stops at the first nil,
--   * next_sum   calls `next(t, k)` explicitly, i.e. the `next` fast function
--                (recff_next) once per entry, and keeps the loop in Lua.
--
-- M.build(n, with_hash) makes the table deterministic: t[i] = i for the array
-- part and, when asked, t["k"..i] = i for a string-keyed hash part. Every
-- driver therefore sums known values, so the expected result is a closed form
-- (see the callers) rather than a recorded magic number, and the checks do not
-- depend on the unspecified iteration order.

local M = {}

function M.build(n, with_hash)
  local t = {}
  for i = 1, n do t[i] = i end
  if with_hash then
    for i = 1, n do t["k" .. i] = i end
  end
  return t
end

function M.pairs_sum(t, rounds)
  local s = 0
  for _ = 1, rounds do
    for _, v in pairs(t) do s = s + v end
  end
  return s
end

function M.ipairs_sum(t, rounds)
  local s = 0
  for _ = 1, rounds do
    for _, v in ipairs(t) do s = s + v end
  end
  return s
end

function M.next_sum(t, rounds)
  local s = 0
  for _ = 1, rounds do
    local k, v = next(t)
    while k ~= nil do
      s = s + v
      k, v = next(t, k)
    end
  end
  return s
end

return M
