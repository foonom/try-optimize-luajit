-- Coroutine workloads shared by bench/coroutine.lua and
-- test/regression/tests/test_coroutine.lua.
--
-- Keeping the benchmark's exact loops here means the regression test exercises
-- the same code that bench/coroutine.lua times (the sieve/quicksort/binary-search,
-- numeric, table and string pattern from Phase 2/3). Both functions resume a
-- coroutine that yields 1..n and sum the yielded values, so the result is the
-- closed form n(n + 1) / 2 regardless of the resume/wrap mechanism. The
-- difference between the two is only the driver: explicit resume + status
-- polling vs. coroutine.wrap, which is what makes them separate benchmarks.

local M = {}

-- Resumes a fresh coroutine `n` times through coroutine.resume, polling
-- coroutine.status after each yield and stopping at the dead state. Sums every
-- yielded value, i.e. 1 + ... + n.
function M.resume_sum(n)
  local co = coroutine.create(function()
    for i = 1, n do coroutine.yield(i) end
  end)
  local s = 0
  while true do
    local ok, v = coroutine.resume(co)
    assert(ok, v)
    if coroutine.status(co) == "dead" then break end
    s = s + v
  end
  return s
end

-- Same summation through coroutine.wrap, with a fixed-trip-count driver loop.
-- The generator yields exactly n values, so this also sums 1 + ... + n.
function M.wrap_sum(n)
  local gen = coroutine.wrap(function()
    for i = 1, n do coroutine.yield(i) end
  end)
  local s = 0
  for _ = 1, n do s = s + gen() end
  return s
end

return M
