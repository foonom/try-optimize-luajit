-- Regression: the external-corpus gate (test/luajit-test/run.lua).
--
-- ./check.sh gates the whole build on `test/luajit-test/run.lua`, which runs
-- the vendored 508-test LuaJIT-test corpus and compares the failing test names
-- against `known_failures.lua`. That comparison had no coverage at all: a bug
-- in the output parsing could make the wrapper report success while tests
-- fail, or make the allowlist permanently stale-fail, and `./check.sh` would
-- either miss a real regression or block every change.
--
-- The parsing and the verdict are pure functions in `gate.lua`, tested here
-- directly. The real wrapper is then driven with `--dir`/`--expect` against
-- fixture corpora, so the exit status and messages that gate the build are
-- exercised end to end:
--
--   * a healthy fixture passes and prints "<passed>/<total> passed, <known>
--     known failure(s)",
--   * a failure listed in the allowlist passes the gate,
--   * a failure outside the allowlist fails, names the test, and echoes the
--     corpus output,
--   * an allowlisted test that now passes fails (stale allowlist),
--   * a changed test count fails,
--   * a driver that prints no result (crash) fails,
--   * bad arguments and a missing corpus fail with a diagnostic instead of
--     running the wrong thing,
--   * the corpus driver is started with the wrapper's own interpreter.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local root = dir .. "/../../.."
local wrapper = root .. "/test/luajit-test/run.lua"
local gate = assert(loadfile(root .. "/test/luajit-test/gate.lua"))()
local exe = (arg and arg[-1]) or (root .. "/src/luajit")

local function sh_quote(s)
  return "'" .. s:gsub("'", "'\\''") .. "'"
end

local function run(args)
  local outfile = os.tmpname()
  local cmd = { sh_quote(exe), sh_quote(wrapper) }
  for _, a in ipairs(args) do cmd[#cmd + 1] = sh_quote(a) end
  cmd[#cmd + 1] = "> " .. sh_quote(outfile) .. " 2>&1"
  local status = os.execute(table.concat(cmd, " "))
  local f = assert(io.open(outfile, "r"), "cannot read wrapper output")
  local out = f:read("*a")
  f:close()
  os.remove(outfile)
  return status, out
end

local function write_file(path, text)
  local f = assert(io.open(path, "w"), "cannot write " .. path)
  f:write(text)
  f:close()
end

local function contains(text, needle)
  return text:find(needle, 1, true) ~= nil
end

-- The parser must still see a result in the real driver's full output, where
-- failing tests are followed by tracebacks and the summary may be glued to a
-- progress line. Under `--quiet` the driver only prints `[n/m]` progress lines
-- for failures, in the format "<file> --- <test name>".
local CRASHING = "boom\nstack traceback:\n"
local THREE = table.concat({
  "[2/3] lib/x.lua --- old behaviour",
  "lib/x.lua:12: assertion failed!",
  "stack traceback:",
  "\t[C]: in function 'assert'",
  "\ttest.lua:378: in function 'execute_plan'",
  "2 passed, 1 failed",
}, "\n") .. "\n"

local passed, failed, failures, order = gate.parse(THREE)
h.eq(passed, 2, "parse reads the passed count")
h.eq(failed, 1, "parse reads the failed count")
h.eq(#order, 1, "parse collects only progress-tagged lines as failures")
h.eq(order[1], "lib/x.lua --- old behaviour", "parse keeps the driver's key format")
h.ok(failures["lib/x.lua --- old behaviour"] == true, "parse returns a failure set")

local p2, f2 = gate.parse("3 passed\n")
h.eq(p2, 3, "parse accepts a summary without failed count")
h.eq(f2, 0, "absent failed count means zero failures")
p2, f2 = gate.parse("[1/1] x.lua --- y\n0 passed, 1 failed\n")
h.eq(p2, 0, "zero passed is a result, not a crash")
h.eq(f2, 1, "parse handles zero passed with failures")

local nil_passed, nil_failed, empty = gate.parse(CRASHING)
h.ok(nil_passed == nil, "parse reports no result for a crashing driver")
h.ok(nil_failed == nil and next(empty) == nil, "a crash yields no failures")

-- Duplicate progress lines (the driver can print a test twice on retry) must
-- not double-count.
local _, _, dup_set, dup_order = gate.parse(
  "[1/2] a.lua --- t\n[1/2] a.lua --- t\n1 passed, 1 failed\n")
h.eq(#dup_order, 1, "duplicate failure lines are deduplicated")
h.ok(dup_set["a.lua --- t"] == true, "deduplicated key is retained")

-- The verdict: empty list means healthy. Every failure mode must be reported
-- with a message the build log can act on.
local function check(text, known, expected)
  local p, f, set, ord = gate.parse(text)
  return gate.check(expected or 3, p, f, set, ord, known or {})
end

h.eq(#check("3 passed, 0 failed\n"), 0, "a healthy corpus has no errors")
h.eq(#check("2 passed, 1 failed\n[2/3] lib/x.lua --- old\n",
  { ["lib/x.lua --- old"] = "documented" }), 0,
  "allowlisted failures are accepted")

local errs = check("2 passed, 1 failed\n[2/3] lib/x.lua --- old\n")
h.eq(#errs, 1, "an unexpected failure is one error")
h.ok(contains(errs[1], "1 unexpected failure(s): lib/x.lua --- old"),
  "unexpected failure names the test")

errs = check("3 passed, 0 failed\n", { ["lib/x.lua --- old"] = "documented" })
h.eq(#errs, 1, "a stale allowlist is one error")
h.ok(contains(errs[1], "allowlist is stale, these now pass: lib/x.lua --- old"),
  "stale allowlist names the test that now passes")

-- Multiple stale keys must render deterministically (pairs() order is not).
errs = check("3 passed, 0 failed\n", {
  ["b.lua --- two"] = "r",
  ["a.lua --- one"] = "r",
})
h.ok(contains(errs[1], "a.lua --- one; b.lua --- two"),
  "stale allowlist keys are sorted")

errs = check("2 passed, 0 failed\n", nil, 4)
h.eq(#errs, 1, "a changed test count is one error")
h.ok(contains(errs[1],
  "expected 4 tests, corpus reported 2; update run.lua and VENDORED.md"),
  "test-count error explains the fix")

-- A count change and an unexpected failure are independent problems and must
-- both be reported, count first.
errs = check("1 passed, 1 failed\n[1/2] lib/x.lua --- old\n", nil, 3)
h.eq(#errs, 2, "count and allowlist errors are both reported")
h.ok(contains(errs[1], "expected 3 tests, corpus reported 2"),
  "count error comes first")
h.ok(contains(errs[2], "unexpected failure"), "allowlist error follows")

errs = check(CRASHING)
h.eq(#errs, 1, "a crash is a single error")
h.ok(contains(errs[1], "did not report a result"), "crash error explains the cause")

-- Several unexpected failures keep their first-seen order in one message.
errs = check("1 passed, 2 failed\n[2/3] b.lua --- t2\n[3/3] a.lua --- t1\n")
h.ok(contains(errs[1], "2 unexpected failure(s): b.lua --- t2; a.lua --- t1"),
  "unexpected failures keep corpus order")

-- Fixtures: the real wrapper must apply that verdict, with the documented exit
-- status and output. The fixture driver replays a canned output file.
local base = os.tmpname()
os.remove(base)
assert(os.execute("mkdir -p " .. sh_quote(base)) == 0, "cannot create temp dir")

local function fixture(name, output, known)
  local path = base .. "/" .. name
  assert(os.execute("mkdir -p " .. sh_quote(path)) == 0,
    "cannot create fixture " .. path)
  write_file(path .. "/output.txt", output)
  write_file(path .. "/test.lua", [[
local here = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local f = assert(io.open(here .. "/output.txt", "r"))
io.write(f:read("*a"))
f:close()
]])
  write_file(path .. "/known_failures.lua", known or "return {}\n")
  return path
end

-- One passing test: exit 0 and the historical summary line.
local pass = fixture("pass", "1 passed, 0 failed\n")
local status, out = run({ "--dir", pass, "--expect", "1" })
h.eq(status, 0, "healthy fixture exits 0")
h.eq(out, "luajit-test: 1/1 passed, 0 known failure(s)\n",
  "healthy fixture prints the summary line")

-- The wrapper must start the corpus driver with its own interpreter.
local probe = base .. "/probe"
assert(os.execute("mkdir -p " .. sh_quote(probe)) == 0, "cannot create fixture")
write_file(probe .. "/test.lua", [[
if jit then
  io.write("[1/1] probe --- luajit\n1 passed, 0 failed\n")
else
  io.write("0 passed\n")
end
]])
write_file(probe .. "/known_failures.lua",
  'return { ["probe --- luajit"] = "fixture" }\n')
status, out = run({ "--dir", probe, "--expect", "1" })
h.eq(status, 0, "corpus driver runs under the wrapper's interpreter (arg[-1])")

-- A known failure is part of the baseline: exit 0, counted separately.
local known = fixture("known",
  "1 passed, 1 failed\n[2/2] lib/x.lua --- old\n",
  'return { ["lib/x.lua --- old"] = "documented" }\n')
status, out = run({ "--dir", known, "--expect", "2" })
h.eq(status, 0, "allowlisted failure exits 0")
h.eq(out, "luajit-test: 1/2 passed, 1 known failure(s)\n",
  "allowlisted failure is counted as known")

-- Anything else is a build failure, and the message must name the test.
local unexpected = fixture("unexpected",
  "1 passed, 1 failed\n[2/2] lib/x.lua --- new bug\n")
status, out = run({ "--dir", unexpected, "--expect", "2" })
h.ok(status ~= 0, "unexpected failure exits non-zero")
h.ok(contains(out, "luajit-test: 1 unexpected failure(s): lib/x.lua --- new bug"),
  "unexpected failure is named")
h.ok(contains(out, "--- corpus output ---"), "corpus output is echoed")
h.ok(contains(out, "lib/x.lua --- new bug"), "the echoed output includes the driver's text")

-- An allowlisted test that passes again is a stale allowlist: the gate must
-- fail so the list gets updated instead of silently allowlisting nothing.
local stale = fixture("stale", "2 passed, 0 failed\n",
  'return { ["lib/x.lua --- old"] = "documented" }\n')
status, out = run({ "--dir", stale, "--expect", "2" })
h.ok(status ~= 0, "stale allowlist exits non-zero")
h.ok(contains(out, "allowlist is stale, these now pass: lib/x.lua --- old"),
  "stale allowlist is named")

-- A corpus update that changes the number of tests must not silently pass.
local count = fixture("count", "2 passed, 0 failed\n")
status, out = run({ "--dir", count, "--expect", "3" })
h.ok(status ~= 0, "changed test count exits non-zero")
h.ok(contains(out, "expected 3 tests, corpus reported 2"),
  "changed test count is reported")

-- A driver crash (or a broken interpreter) must fail even though it prints
-- nothing that looks like a failure.
local crash = fixture("crash", "boom\n")
status, out = run({ "--dir", crash, "--expect", "1" })
h.ok(status ~= 0, "driver crash exits non-zero")
h.ok(contains(out, "corpus driver did not report a result"),
  "driver crash is reported")

-- Argument and path errors must not run a corpus silently.
status, out = run({ "--bogus" })
h.ok(status ~= 0, "unknown option exits non-zero")
h.ok(contains(out, "unknown option: --bogus") and contains(out, "usage:"),
  "unknown option prints usage")

status, out = run({ "--dir" })
h.ok(status ~= 0, "missing --dir value exits non-zero")
h.ok(contains(out, "--dir needs a directory"), "missing --dir value is named")

status, out = run({ "--expect" })
h.ok(status ~= 0, "missing --expect value exits non-zero")
h.ok(contains(out, "--expect needs a test count"), "missing --expect value is named")

status, out = run({ "--dir", base .. "/missing", "--expect", "1" })
h.ok(status ~= 0, "missing corpus directory exits non-zero")
h.ok(contains(out, "missing/test.lua"), "missing corpus driver is named")

os.execute("rm -rf " .. sh_quote(base))
h.done()
