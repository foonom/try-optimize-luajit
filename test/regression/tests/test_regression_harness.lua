-- Regression: the shared regression-test harness (test/regression/lib/harness.lua).
--
-- Every JIT/interpreter parity assertion in test/regression/ is produced by
-- `h.jit_consistent`, and every "this workload really compiled" assertion by
-- `h.assert_traced`. Nothing tested the helper itself, so a comparison bug
-- (never reporting a difference, treating two distinct tables as equal, or
-- silently running both sides in the interpreter) would make the whole suite
-- vacuous while every test still passed. This gate pins:
--
--   * `results_equal` directly: equal/different scalars, NaN parity, nested
--     tables, holes, extra keys, packed-result arity and cyclic tables,
--   * `jit_consistent`: it runs fn once interpreted and 30 times under the JIT,
--     asserts through the shared TAP helper with the documented message,
--     returns the first compiled result, and restores the caller's global JIT
--     state instead of always leaving the JIT on,
--   * `trace_count`: zero right after a flush, respects its limit, and sees a
--     compiled trace,
--   * `assert_traced`: passes for a hot function and fails (without raising)
--     when no trace can be recorded, with the documented message.
--
-- Helpers are loaded with a fresh `dofile` per case, which also gives each one
-- an independent assertion counter.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local harness_path = dir .. "/../lib/harness.lua"
local function fresh()
  return dofile(harness_path)
end

-- Capture assertions instead of raising, so the failure branches can be
-- exercised. The captured table records (condition, message) in order.
local function recorder()
  local log = {}
  local helper = fresh()
  helper.ok = function(cond, msg)
    log[#log + 1] = { cond = cond, msg = msg }
  end
  return helper, log
end

-- ---------------------------------------------------------------------------
-- results_equal is the single definition of "same result" used by parity.
-- ---------------------------------------------------------------------------
local x = fresh()
h.ok(type(x.results_equal) == "function", "results_equal is exported")
h.ok(type(x.done) == "function", "harness reuses the shared TAP helper")

local eq = x.results_equal
h.ok(eq(1, 1), "equal numbers are equal")
h.ok(eq("a", "a"), "equal strings are equal")
h.ok(eq(nil, nil), "two nil results are equal")
h.ok(eq(true, true), "equal booleans are equal")
h.ok(not eq(1, 2), "different numbers differ")
h.ok(not eq(1, "1"), "a number and a string differ")
h.ok(not eq(true, 1), "a boolean and a number differ")
h.ok(not eq(nil, false), "nil and false differ")
h.ok(eq(0 / 0, 0 / 0), "NaN results compare equal")
h.ok(not eq(0 / 0, 1), "NaN and a number differ")

h.ok(eq({ 1, 2, 3 }, { 1, 2, 3 }), "equal array tables are equal")
h.ok(not eq({ 1, 2, 3 }, { 1, 2, 4 }), "a changed element differs")
h.ok(not eq({ 1, 2 }, { 1, 2, 3 }), "an extra element differs")
h.ok(not eq({ 1, 2, 3 }, { 1, 2 }), "a missing element differs")
h.ok(eq({ a = 1, b = 2 }, { b = 2, a = 1 }), "hash fields are order-insensitive")
h.ok(not eq({ a = 1 }, { a = 1, b = 2 }), "an extra hash field differs")
h.ok(not eq({ a = 1 }, { b = 1 }), "renamed hash fields differ")
h.ok(eq({ [1] = "x", [3] = "z" }, { [1] = "x", [3] = "z" }), "identical holes are equal")
h.ok(not eq({ [1] = "x", [3] = "z" }, { [1] = "x", [3] = "y" }), "a value past a hole differs")
h.ok(eq({ 1, { 2, { 3 } } }, { 1, { 2, { 3 } } }), "nested tables are compared structurally")
h.ok(not eq({ 1, { 2, { 3 } } }, { 1, { 2, { 4 } } }), "a nested difference is found")

-- Packed multiple results carry their arity in `n`.
h.ok(eq({ n = 2, 1, 2 }, { n = 2, 1, 2 }), "equally packed results are equal")
h.ok(not eq({ n = 2, 1, 2 }, { n = 3, 1, 2 }), "different result arity differs")
h.ok(not eq({ n = 2, 1, 2 }, { n = 2, 1 }), "fewer values behind a packed count differ")

-- Cyclic tables must terminate and still compare their shared shape.
local c1 = {}
c1.self = c1
local c2 = {}
c2.self = c2
h.ok(eq(c1, c2), "matching cycles compare equal")
local c3 = {}
local c4 = { self = {} }
h.ok(not eq(c3, c4), "a cycle against a non-cycle differs")

-- ---------------------------------------------------------------------------
-- jit_consistent drives the interpreter/JIT comparison and reports through
-- the shared helper.
-- ---------------------------------------------------------------------------
local y, logged = recorder()
local calls = 0
local function sum(n)
  calls = calls + 1
  local s = 0
  for i = 1, n do s = s + i end
  return s, "trailing value"
end

local got = y.jit_consistent(sum, "harness sum", 10)
h.eq(got, 55, "jit_consistent returns the first result")
h.eq(calls, 31, "jit_consistent runs once interpreted and 30 times compiled")
h.eq(#logged, 1, "jit_consistent makes exactly one assertion")
h.ok(logged[1].cond == true, "a matching function passes the parity assertion")
h.eq(logged[1].msg, "harness sum: JIT result matches interpreter",
  "parity assertion message names the label")

-- Both sides really execute: an interpreter-only function (compilation
-- disabled) still runs, and jit_consistent restores that state afterwards.
jit.off()
h.eq(select(1, jit.status()), false, "JIT can be disabled for the next case")
y.jit_consistent(function() return 7 end, "under jit.off")
h.eq(select(1, jit.status()), false, "jit_consistent restores a disabled JIT")
jit.on()
h.eq(select(1, jit.status()), true, "JIT is re-enabled after the case")
y.jit_consistent(function() return 8 end, "under jit.on")
h.eq(select(1, jit.status()), true, "jit_consistent leaves an enabled JIT enabled")

-- jit_consistent asserts through the shared TAP helper, not a private counter.
local c = fresh()
h.eq(c.count, 0, "fresh harness starts at zero assertions")
c.jit_consistent(function(n) return n * 2 end, "counted", 21)
h.eq(c.count, 1, "jit_consistent increments the shared assertion count")

-- ---------------------------------------------------------------------------
-- trace_count and assert_traced are what make "compiled, not interpreted"
-- assertions real.
-- ---------------------------------------------------------------------------
local w = fresh()
local function hot(n)
  local s = 0
  for i = 1, n do s = s + i end
  return s
end

jit.flush()
h.eq(w.trace_count(), 0, "trace_count is zero after jit.flush()")
h.eq(w.trace_count(0), 0, "trace_count honors a zero limit")
for _ = 1, 200 do hot(100) end
local live = w.trace_count(16)
h.ok(live > 0, "trace_count sees a compiled trace")
h.ok(w.trace_count(1) <= 1, "trace_count respects an explicit limit")
h.ok(w.trace_count(2) <= 2, "trace_count respects a larger limit")
jit.flush()
h.eq(w.trace_count(), 0, "trace_count returns to zero after another flush")

local a, traced = recorder()
a.assert_traced(function() return hot(200) end, "hot loop")
h.eq(#traced, 1, "assert_traced records one outcome for a tracing function")
h.ok(traced[1].cond == true, "assert_traced passes when a trace is created")
h.eq(traced[1].msg, "hot loop: created a trace", "assert_traced message names the label")

-- With the JIT globally off nothing can trace, so the helper must record a
-- failed assertion (rather than raising or hanging).
local b, untraced = recorder()
jit.off()
b.assert_traced(function() return 1 end, "never compiled")
jit.on()
h.eq(#untraced, 1, "assert_traced records one outcome when nothing traces")
h.ok(untraced[1].cond == false, "assert_traced fails when no trace is created")
h.eq(untraced[1].msg, "never compiled: created a trace",
  "failed trace assertion names the label")

local d = fresh()
d.assert_traced(function() return hot(200) end, "counted trace")
h.eq(d.count, 1, "assert_traced increments the shared assertion count")

h.done()
