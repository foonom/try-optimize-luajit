-- Regression: the coroutine workloads used by bench/coroutine.lua must keep
-- their results against the closed form and must produce identical results
-- when JIT compiled and when interpreted.
--
-- The loops live in bench/lib/coroutine.lua so this test exercises the
-- benchmark's exact code. Small sizes are used here; the benchmark checksums
-- themselves are pinned by test/bench_suite.lua.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")
local co = dofile(dir .. "/../../../bench/lib/coroutine.lua")

-- Both drivers resume a coroutine that yields 1..n exactly once, so the sum is
-- the closed form 1 + ... + n. Computed independently of the loops.
local function sum_1_to_n(n)
  return n * (n + 1) / 2
end

-- Pinned small values. n = 0 exercises the "first resume reports dead" path in
-- resume_sum (the generator yields nothing) and the zero-trip driver loop in
-- wrap_sum.
h.eq(co.resume_sum(0), 0, "resume_sum of an empty generator is 0")
h.eq(co.resume_sum(1), 1, "resume_sum of one yield is 1")
h.eq(co.resume_sum(10), 55, "resume_sum of ten yields is 55")
h.eq(co.resume_sum(100), 5050, "resume_sum of 100 yields is 5050")
h.eq(co.wrap_sum(0), 0, "wrap_sum of an empty generator is 0")
h.eq(co.wrap_sum(1), 1, "wrap_sum of one yield is 1")
h.eq(co.wrap_sum(10), 55, "wrap_sum of ten yields is 55")
h.eq(co.wrap_sum(100), 5050, "wrap_sum of 100 yields is 5050")

-- Cross-check every small size against the closed form instead of another
-- copy of the same loops. A wrong yield count shows up immediately because
-- both drivers also have a fixed driver loop / status check.
local resume_mismatches, wrap_mismatches = 0, 0
for n = 0, 200 do
  if co.resume_sum(n) ~= sum_1_to_n(n) then
    resume_mismatches = resume_mismatches + 1
  end
  if co.wrap_sum(n) ~= sum_1_to_n(n) then
    wrap_mismatches = wrap_mismatches + 1
  end
end
h.eq(resume_mismatches, 0,
  "resume_sum matches n(n + 1) / 2 for every n = 0..200")
h.eq(wrap_mismatches, 0,
  "wrap_sum matches n(n + 1) / 2 for every n = 0..200")

-- JIT/interpreter parity at sizes large enough to be fully traced. The
-- expected values come from the closed form above.
h.eq(h.jit_consistent(co.resume_sum, "resume_sum", 5000), 12502500,
  "resume_sum of 5000 yields: JIT result matches the interpreter")
h.eq(h.jit_consistent(co.wrap_sum, "wrap_sum", 10000), 50005000,
  "wrap_sum of 10000 yields: JIT result matches the interpreter")

-- Both drivers must actually be compiled; otherwise the parity checks above
-- only exercised the interpreter. The resume/yield pairs are stitched, so a
-- trace appears after a couple of iterations.
h.assert_traced(function() return co.resume_sum(2000) end, "resume_sum")
h.assert_traced(function() return co.wrap_sum(2000) end, "wrap_sum")

h.done()
