-- Regression: bench/lib/bench.lua is the shared driver behind every one of
-- the 18 benchmarks and therefore behind every number in BENCH_LOG.md, yet
-- nothing tested it. A broken warm-up/timed call ordering, a checksum that is
-- no longer compared (or compared with `==` on formatted strings instead of
-- on values), a wrong unit, or a changed output line would quietly corrupt or
-- invalidate the whole benchmark report -- every `bench/run_bench.sh` run
-- parses `BENCH<TAB>name<TAB>milliseconds<TAB>checksum` out of it.
--
-- This test pins:
--   * exactly one tab-separated BENCH line per run, millisecond units with
--     three decimals, and the checksum field formatting for integers,
--     fractional numbers, strings and the 2^53 integer boundary,
--   * the call sequence: one warm-up call, then one timed call, and the
--     printed checksum comes from the timed call,
--   * strict value comparison: a checksum of the wrong type is a mismatch,
--   * both failure messages (warm-up and timed), that they name the benchmark
--     and format both values, and that a failed run prints no report line,
--   * that BENCH_DISCOVER=1 is the only value that disables the checks (the
--     flag is read once at load time), and that it still reports a line,
--   * that the reported time really covers the timed call in milliseconds.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local root = dir .. "/../../.."
local driver = root .. "/bench/lib/bench.lua"

-- BENCH_DISCOVER is read when the module loads, so replay the environment
-- lookup during the load and restore the real os.getenv immediately after.
local function load_driver(discover)
  local real_getenv = os.getenv
  if discover ~= nil then
    os.getenv = function(name)
      if name == "BENCH_DISCOVER" then return discover end
      return real_getenv(name)
    end
  end
  local ok, mod = pcall(dofile, driver)
  os.getenv = real_getenv
  assert(ok, "cannot load bench/lib/bench.lua: " .. tostring(mod))
  return mod
end

-- Swallow the driver's report lines so this test's own TAP output stays clean,
-- and hand them back for inspection.
local function capture(fn)
  local lines = {}
  local real_print = print
  print = function(...)
    lines[#lines + 1] = table.concat({ ... }, "\t")
  end
  local ok, err = pcall(fn)
  print = real_print
  return ok, err, lines
end

local b = load_driver()

-- One successful run must produce exactly one report line in the documented
-- format. Count tabs explicitly: run_bench.sh splits on them, so a fifth field
-- or a missing one silently changes a benchmark's name or checksum.
local calls = 0
local ok, err, lines = capture(function()
  b.run("demo/workload", 42, function()
    calls = calls + 1
    return 42
  end)
end)
h.ok(ok, "a matching checksum runs without error")
h.eq(err, nil, "a successful run returns no error")
h.eq(#lines, 1, "a successful run prints exactly one report line")
h.eq(select(2, lines[1]:gsub("\t", "")), 3,
  "the report line has exactly four tab-separated fields")

local tag, name, ms, checksum = lines[1]:match("^([^\t]+)\t([^\t]+)\t([^\t]+)\t(.+)$")
h.eq(tag, "BENCH", "the report line starts with the BENCH tag")
h.eq(name, "demo/workload", "the benchmark name is reported verbatim")
h.eq(checksum, "42", "an integer checksum is reported without decimals")
h.ok(ms:match("^%d+%.%d%d%d$") ~= nil,
  "milliseconds are reported with exactly three decimals")
h.ok(tonumber(ms) ~= nil and tonumber(ms) >= 0,
  "the millisecond field parses as a non-negative number")
h.eq(calls, 2, "the workload runs once for warm-up and once timed")

-- Checksum formatting: the report, not the workload, decides how a checksum
-- is rendered, and BENCH_LOG.md rows depend on it staying stable.
local function reported(expected, value)
  local _, _, out = capture(function()
    b.run("fmt", expected, function() return value end)
  end)
  return out[1] and out[1]:match("\t([^\t]+)$")
end
h.eq(reported(216816, 216816), "216816", "integers keep all digits")
h.eq(reported(-7, -7), "-7", "negative integers keep their sign")
h.eq(reported(1.5, 1.5), "1.5", "fractional checksums are not rounded")
h.eq(reported("abc", "abc"), "abc", "string checksums are reported raw")
h.eq(reported(2^53 - 1, 2^53 - 1), "9007199254740991",
  "the largest exactly representable integer keeps all digits")
h.eq(reported(2^53, 2^53), "9.007199254741e+15",
  "integers at 2^53 fall back to the number-to-string form")

-- Checksums are compared as values, not as their formatted text: the report
-- above renders both "42" and 42 as "42", so a string/number mismatch must
-- still fail. Otherwise every wrong-typed checksum would silently pass.
-- The error carries level 2, so it is attributed to the benchmark's own call
-- site rather than to bench/lib/bench.lua.
local function error_matches(err, text)
  return type(err) == "string" and
    err:match("^test/regression/tests/test_bench_driver%.lua:%d+: " ..
      text:gsub("[%p]", "%%%0") .. "$") ~= nil
end
ok, err, lines = capture(function()
  b.run("typed", 42, function() return "42" end)
end)
h.eq(ok, false, "a string checksum does not match the number 42")
h.ok(error_matches(err, "typed: warm-up checksum mismatch: expected 42, got 42"),
  "the mismatch is reported by value, names the benchmark and blames the caller")
h.eq(#lines, 0, "a failed run prints no report line")

-- Warm-up failure: the timed call must not run, so a benchmark that fails its
-- self-check never contributes a timing to the median.
calls = 0
ok, err, lines = capture(function()
  b.run("bad/warmup", 1, function()
    calls = calls + 1
    return 2
  end)
end)
h.eq(ok, false, "a warm-up checksum mismatch raises")
h.ok(error_matches(err, "bad/warmup: warm-up checksum mismatch: expected 1, got 2"),
  "the warm-up mismatch message pins the expected and actual checksums")
h.eq(calls, 1, "the timed call is skipped after a warm-up mismatch")
h.eq(#lines, 0, "a warm-up mismatch prints no report line")

-- Timed failure: a workload whose result changes between the warm-up and the
-- timed call (e.g. a data race or state leak) must fail the run.
calls = 0
ok, err, lines = capture(function()
  b.run("bad/timed", 5, function()
    calls = calls + 1
    return calls == 1 and 5 or 6
  end)
end)
h.eq(ok, false, "a timed checksum mismatch raises")
h.eq(type(err) == "string" and
  err:match(": bad/timed: checksum mismatch: expected 5, got 6$") ~= nil, true,
  "the timed mismatch message omits the warm-up wording")
h.eq(calls, 2, "the mismatch is detected after exactly one timed call")
h.eq(#lines, 0, "a timed mismatch prints no report line")

-- The reported checksum is the timed call's result, not the warm-up's. Only
-- reachable in discover mode, where the checks are off.
local discovered = load_driver("1")
calls = 0
ok, err, lines = capture(function()
  discovered.run("moving", 1, function()
    calls = calls + 1
    return calls
  end)
end)
h.ok(ok, "discover mode tolerates a changing checksum")
h.eq(calls, 2, "discover mode still runs the warm-up and the timed call")
h.eq(#lines, 1, "discover mode still prints the report line")
h.eq(lines[1]:match("\t([^\t]+)$"), "2",
  "the reported checksum is the timed call's result")

-- Discover mode disables both checks; it is what lets an intentionally
-- changed workload be enumerated before its new checksum is pinned.
ok, err, lines = capture(function()
  discovered.run("discover/warmup", 999, function() return 1 end)
end)
h.ok(ok, "discover mode skips the warm-up checksum check")
h.eq(lines[1] and lines[1]:match("\t([^\t]+)$"), "1",
  "discover mode reports the actual checksum")

-- Only the exact value "1" enables discover mode: the flag is compared with
-- == "1", so "0", "true" and an unset variable all keep the checks on.
local off = load_driver("0")
ok, err = pcall(function() off.run("strict", 1, function() return 2 end) end)
h.eq(ok, false, "BENCH_DISCOVER=0 keeps checksum checks enabled")
local truthy = load_driver("true")
ok, err = pcall(function() truthy.run("strict", 1, function() return 2 end) end)
h.eq(ok, false, "BENCH_DISCOVER=true does not enable discover mode")
local unset = load_driver(nil)
ok, err = pcall(function() unset.run("strict", 1, function() return 2 end) end)
h.eq(ok, false, "an unset BENCH_DISCOVER keeps checksum checks enabled")

-- The reported number is a millisecond duration of the timed call: a workload
-- that burns at least 15 ms of CPU must report at least 10 ms, and an
-- instant workload must report less than that. os.clock measures CPU time, so
-- the busy loop is guaranteed to spin for its whole budget.
local function busy(ms)
  local budget = ms / 1000
  local start = os.clock()
  local x = 0
  while os.clock() - start < budget do x = x + 1 end
  return 42
end
local _, _, slow = capture(function()
  b.run("timing/slow", 42, function() return busy(25) end)
end)
h.ok(slow[1] and (slow[1]:match("\t(%d+%.%d%d%d)\t") + 0) >= 10,
  "the reported time covers the timed call in milliseconds")
local _, _, fast = capture(function() b.run("timing/fast", 42, function() return 42 end) end)
h.ok((fast[1]:match("\t(%d+%.%d%d%d)\t") + 0) < 10,
  "a trivial workload reports a sub-10ms time")

h.done()
