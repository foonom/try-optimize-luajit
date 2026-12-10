-- Regression: the call-boundary workloads used by bench/call.lua must keep
-- their results against closed forms, must really cross the function boundary
-- they claim to measure (vararg forwarding with select, a protected call, a
-- tail call), and must produce identical results when JIT compiled and when
-- interpreted.
--
-- The loops live in bench/lib/call.lua so this test exercises the benchmark's
-- exact code. Small sizes are used here; the benchmark checksums themselves are
-- pinned by test/bench_suite.lua.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")
local call = dofile(dir .. "/../../../bench/lib/call.lua")

-- Edges: no rounds does no work.
h.eq(call.vararg_sum(0, 10), 0, "vararg_sum with no rounds is 0")
h.eq(call.pcall_sum(0, 10), 0, "pcall_sum with no rounds is 0")
h.eq(call.tail_sum(0, 10), 0, "tail_sum with no rounds is 0")
h.eq(call.vararg_sum(3, 0), 0, "vararg_sum with no iterations is 0")
h.eq(call.pcall_sum(3, 0), 0, "pcall_sum with no iterations is 0")
h.eq(call.tail_sum(3, 0), 0, "tail_sum with no iterations is 0")

-- Closed forms from plain numeric loops:
--   vararg_sum = rounds * 3 * n * (n + 5) / 2
--                (select(1..3) plus the forwarded argument count select('#'))
--   pcall_sum  = rounds * n * (n + 1)          (each 2i)
--   tail_sum   = rounds * n * (n + 1) / 2      (each i)
local vararg_bad, pcall_bad, tail_bad = 0, 0, 0
for rounds = 0, 5 do
  for n = 0, 40 do
    if call.vararg_sum(rounds, n) ~= rounds * 3 * n * (n + 5) / 2 then
      vararg_bad = vararg_bad + 1
    end
    if call.pcall_sum(rounds, n) ~= rounds * n * (n + 1) then
      pcall_bad = pcall_bad + 1
    end
    if call.tail_sum(rounds, n) ~= rounds * n * (n + 1) / 2 then
      tail_bad = tail_bad + 1
    end
  end
end
h.eq(vararg_bad, 0, "vararg_sum matches rounds * 3 * n * (n + 5) / 2 on a 0..5 x 0..40 grid")
h.eq(pcall_bad, 0, "pcall_sum matches rounds * n * (n + 1) on a 0..5 x 0..40 grid")
h.eq(tail_bad, 0, "tail_sum matches rounds * n * (n + 1) / 2 on a 0..5 x 0..40 grid")

-- Vararg semantics: vararg_sum must forward its three arguments into a vararg
-- function that also reads select('#', ...). Swapping the helper proves both:
-- a helper that only counts its varargs changes the result to rounds * n * 3
-- (the work then comes from the count and not from the values), and a helper
-- that ignores its arguments proves the call is really made per iteration.
local pick = call.pick
h.eq(call.vararg_sum(2, 5), 150, "vararg_sum of 2 x 5 is 150")
call.pick = function(...) return select("#", ...) end
h.eq(call.vararg_sum(2, 5), 30,
  "vararg_sum forwards exactly three arguments (count 3 per iteration)")
call.pick = function(...) return 1000 end
h.eq(call.vararg_sum(2, 5), 10000, "vararg_sum adds the helper's result")
call.pick = function(a, b, c) return 1000 end
h.eq(call.vararg_sum(2, 5), 10000,
  "vararg_sum tolerates a fixed-arity helper (it is the caller that forwards)")
call.pick = pick
h.eq(call.vararg_sum(2, 5), 150, "restoring the helper restores vararg_sum")

-- pcall semantics: the workload must go through pcall. Swapping M.double for a
-- raising function would propagate out of pcall_sum if the call were direct;
-- with pcall every protected call fails and contributes nothing.
local double = call.double
h.eq(call.pcall_sum(2, 10), 220, "pcall_sum of 2 x 10 is 220")
call.double = function() error("boom") end
local ok, value = pcall(call.pcall_sum, 2, 10)
h.eq(ok, true, "a raising callee does not escape pcall_sum")
h.eq(value, 0, "failed protected calls contribute nothing")
call.double = function() return 7 end
h.eq(call.pcall_sum(2, 10), 140, "pcall_sum uses the callee's return value")
call.double = double
h.eq(call.pcall_sum(2, 10), 220, "restoring the callee restores pcall_sum")

-- Tail-call semantics: step() recurses once per element, so a non-tail call
-- would need 200k stack frames. Returning the closed form at that depth proves
-- the recursion is compiled as a tail call (and that the sum is right).
h.eq(call.tail_sum(1, 200000), 200000 * 200001 / 2,
  "tail_sum recurses 200k levels without growing the stack")

-- JIT/interpreter parity at sizes large enough to be fully traced.
h.eq(h.jit_consistent(call.vararg_sum, "vararg_sum", 5, 3000),
  5 * 3 * 3000 * 3005 / 2, "vararg_sum 5 x 3000: JIT result matches the interpreter")
h.eq(h.jit_consistent(call.pcall_sum, "pcall_sum", 5, 3000),
  5 * 3000 * 3001, "pcall_sum 5 x 3000: JIT result matches the interpreter")
h.eq(h.jit_consistent(call.tail_sum, "tail_sum", 5, 3000),
  5 * 3000 * 3001 / 2, "tail_sum 5 x 3000: JIT result matches the interpreter")

-- All three drivers must actually be compiled; otherwise the parity checks
-- above only exercised the interpreter.
h.assert_traced(function() return call.vararg_sum(2, 2000) end, "vararg_sum")
h.assert_traced(function() return call.pcall_sum(2, 2000) end, "pcall_sum")
h.assert_traced(function() return call.tail_sum(2, 2000) end, "tail_sum")

h.done()
