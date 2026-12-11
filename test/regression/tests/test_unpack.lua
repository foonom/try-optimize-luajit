-- Regression: the unpack() workloads used by bench/unpack.lua must keep their
-- results against closed forms, must really call `unpack` through the recorder
-- fast function (default `#t` bounds and an explicit constant window), and must
-- produce identical results when JIT compiled and when interpreted.
--
-- The loops live in bench/lib/unpack.lua so this test exercises the benchmark's
-- exact code. Small sizes are used here; the benchmark checksums themselves are
-- pinned by test/bench_suite.lua.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")
local lib = dofile(dir .. "/../../../bench/lib/unpack.lua")

-- The default build exposes unpack as a global fast function. Without it the
-- recorder path this family covers does not exist.
h.eq(type(unpack), "function", "unpack is a global function")

-- Edges: no rounds does no work, and no iterations does no work.
h.eq(lib.spread(0, 10), 0, "spread with no rounds is 0")
h.eq(lib.window(0, 10), 0, "window with no rounds is 0")
h.eq(lib.spread(3, 0), 0, "spread with no iterations is 0")
h.eq(lib.window(3, 0), 0, "window with no iterations is 0")

-- Pinned small values.
h.eq(lib.spread(2, 5), 120, "spread of 2 x 5 is 120")
h.eq(lib.spread(1, 1), 10, "spread of 1 x 1 adds 1 + 2 + 3 + 4")
h.eq(lib.window(2, 5), 1330, "window of 2 x 5 is 1330")
h.eq(lib.window(1, 1), 131, "window of 1 x 1 adds 60 + 70 + 1")

-- Closed forms from plain numeric loops:
--   spread = rounds * n * (n + 19) / 2   (each i + 2 + 3 + 4)
--   window = rounds * n * (n + 261) / 2  (each 60 + 70 + i)
local spread_bad, window_bad = 0, 0
for rounds = 0, 5 do
  for n = 0, 40 do
    if lib.spread(rounds, n) ~= rounds * n * (n + 19) / 2 then
      spread_bad = spread_bad + 1
    end
    if lib.window(rounds, n) ~= rounds * n * (n + 261) / 2 then
      window_bad = window_bad + 1
    end
  end
end
h.eq(spread_bad, 0, "spread matches rounds * n * (n + 19) / 2 on a 0..5 x 0..40 grid")
h.eq(window_bad, 0, "window matches rounds * n * (n + 261) / 2 on a 0..5 x 0..40 grid")

-- unpack semantics the workloads depend on: a multi-result count, inclusive
-- bounds, default bounds and an empty window. These pin the contract the
-- recorder's recff_unpack lowering has to reproduce.
local probe = {10, 20, 30, 40, 50, 60, 70, 80}
local a, b, c = unpack(probe, 6, 8)
h.eq(a, 60, "unpack(t, 6, 8) first result is t[6]")
h.eq(b, 70, "unpack(t, 6, 8) second result is t[7]")
h.eq(c, 80, "unpack(t, 6, 8) third result is t[8]")
h.eq(select("#", unpack(probe, 6, 8)), 3, "unpack(t, 6, 8) returns three values")
h.eq(select("#", unpack(probe, 6, 5)), 0, "an inverted window returns no values")
h.eq(select("#", unpack(probe)), 8, "unpack(t) returns #t values")
h.eq(select("#", unpack({1, 2, 3, 4})), 4, "unpack(t) of a four-element array returns four values")

-- Spread semantics: the workload must spread four results into the four-argument
-- helper. Swapping the helper proves the shape rather than the arithmetic.
local add4 = lib.add4
h.eq(lib.spread(2, 5), 120, "spread of 2 x 5 is 120")
lib.add4 = function(...) return select("#", ...) end
h.eq(lib.spread(2, 5), 40, "spread passes exactly four results into the call")
lib.add4 = function(x) return x end
h.eq(lib.spread(2, 5), 30, "spread passes t[1] = i as the first result")
lib.add4 = function(...) return 1000 end
h.eq(lib.spread(2, 5), 10000, "spread adds the helper's return value")
lib.add4 = add4
h.eq(lib.spread(2, 5), 120, "restoring the helper restores spread")

-- Call proof: both drivers must go through the global `unpack` once per
-- iteration. A wrapper around the real function keeps the result and counts
-- the calls, so a rewrite that indexes the table directly is caught even
-- though its checksum would be identical.
local real_unpack = unpack
local calls = 0
_G.unpack = function(...)
  calls = calls + 1
  return real_unpack(...)
end
h.eq(lib.spread(1, 7), 91, "spread with a counting unpack keeps its result")
h.eq(calls, 7, "spread calls unpack once per iteration")
calls = 0
h.eq(lib.window(1, 7), 938, "window with a counting unpack keeps its result")
h.eq(calls, 7, "window calls unpack once per iteration")
_G.unpack = real_unpack
h.eq(lib.spread(2, 5), 120, "restoring unpack restores spread")

-- JIT/interpreter parity at sizes large enough to be fully traced.
h.eq(h.jit_consistent(lib.spread, "spread", 5, 2000),
  5 * 2000 * 2019 / 2, "spread 5 x 2000: JIT result matches the interpreter")
h.eq(h.jit_consistent(lib.window, "window", 5, 2000),
  5 * 2000 * 2261 / 2, "window 5 x 2000: JIT result matches the interpreter")

-- Both drivers must actually be compiled; otherwise the parity checks above
-- only exercised the interpreter.
h.assert_traced(function() return lib.spread(2, 2000) end, "spread")
h.assert_traced(function() return lib.window(2, 2000) end, "window")

h.done()
