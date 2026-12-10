-- Regression: the top-level entry point (./check.sh) itself.
--
-- Every other gate in this suite tests a piece of the harness, but `check.sh`
-- is what actually decides whether the build is green: it builds, runs the
-- unit suite through a bash glob, then the regression runner, then the external
-- corpus. Nothing tested *it*, so a dropped `set -e`, a stage that silently
-- stops running, a reordering that hides a failure, or a lost `shopt -s
-- nullglob` (an empty `test/unit/` would then hand the literal glob to the
-- interpreter and fail) could all change the verdict while every file here
-- still passed.
--
-- The real script is copied into fixture trees in a temporary directory and run
-- there (bash + the real interpreter behind a logging shim), so this exercises
-- the actual file, not a paraphrase of it:
--
--   * an uninitialized tree (no Makefile, or a Makefile without src/) skips
--     the build check, exits 0 and invokes nothing,
--   * a healthy tree runs make, the sanity assertion, every test/unit/*.lua,
--     the regression runner and the corpus, in that order, and ends with
--     `check.sh: OK`,
--   * an empty test/unit/ is skipped cleanly instead of failing on a literal
--     glob,
--   * a failing stage makes the script exit non-zero, suppresses
--     `check.sh: OK`, and stops the later stages (fail fast).
local script = (arg and arg[0]) or "test/regression/tests/test_check_script.lua"
local dir = script:match("^(.*)[/\\]") or "."
local h = dofile(dir .. "/../lib/harness.lua")

local root = dir .. "/../../.."
local exe = (arg and arg[-1]) or (root .. "/src/luajit")

local function sh_quote(s)
  return "'" .. s:gsub("'", "'\\''") .. "'"
end

local function write_file(path, text)
  local f = assert(io.open(path, "w"), "cannot write " .. path)
  f:write(text)
  f:close()
end

local function read_file(path)
  local f = io.open(path, "r")
  if not f then return nil end
  local text = f:read("*a")
  f:close()
  return text
end

-- The fixture scripts run from a temporary directory, so the interpreter (and
-- check.sh) must be reached by absolute path: `arg[-1]` is typically the
-- relative `./src/luajit` used by the real check.sh.
local cwd
do
  local pipe = assert(io.popen("pwd"), "cannot determine working directory")
  cwd = pipe:read("*l")
  pipe:close()
end

local function absolute(path)
  if path:sub(1, 1) == "/" then return path end
  return cwd .. "/" .. (path:gsub("^%./", ""))
end

local real_exe = absolute(exe)
local CHECK = assert(read_file(root .. "/check.sh"), "cannot read check.sh")

local base = os.tmpname()
os.remove(base)
assert(os.execute("mkdir -p " .. sh_quote(base)) == 0, "cannot create temp dir")

-- A fixture tree: check.sh plus a `src/luajit` shim that records the first
-- argument of every invocation and then execs the real interpreter.
local function fixture(name)
  local path = base .. "/" .. name
  local dirs = { "", "/src", "/test/unit", "/test/regression", "/test/luajit-test" }
  for _, sub in ipairs(dirs) do
    assert(os.execute("mkdir -p " .. sh_quote(path .. sub)) == 0,
      "cannot create fixture " .. path .. sub)
  end
  write_file(path .. "/check.sh", CHECK)
  write_file(path .. "/src/luajit",
    "#!/bin/sh\n" ..
    "printf '%s\\n' \"$1\" >> " .. sh_quote(path .. "/calls.log") .. "\n" ..
    "exec " .. sh_quote(real_exe) .. " \"$@\"\n")
  assert(os.execute("chmod +x " .. sh_quote(path .. "/src/luajit")) == 0,
    "cannot make the shim executable")
  return path
end

-- The pieces of a tree that check.sh should run. `sanity/` and `build/` files
-- are overwritten per scenario.
local function standard(path)
  write_file(path .. "/Makefile", "all:\n\t@echo make-ran\n")
  write_file(path .. "/test/unit/test_a.lua", "print('unit-a')\n")
  write_file(path .. "/test/unit/test_b.lua", "print('unit-b')\n")
  write_file(path .. "/test/regression/run.lua", "print('regression-stub')\n")
  write_file(path .. "/test/luajit-test/run.lua", "print('corpus-stub')\n")
  return path
end

local runs = 0

-- Runs the copied check.sh with PWD set to the fixture and returns its exit
-- status, combined stdout/stderr, and the interpreter-call log (nil when the
-- shim was never invoked).
local function run_check(path)
  runs = runs + 1
  local outfile = base .. "/out-" .. runs .. ".txt"
  local status = os.execute("cd " .. sh_quote(path) .. " && bash ./check.sh > " ..
    sh_quote(outfile) .. " 2>&1")
  local out = read_file(outfile) or ""
  os.remove(outfile)
  return status, out, read_file(path .. "/calls.log")
end

-- The behaviour of every scenario below depends on the script failing fast.
-- Pin the shebang and the strict-mode line so a weaker script cannot pass.
h.ok(CHECK:match("^#!/usr/bin/env bash\n") ~= nil, "check.sh uses a bash shebang")
h.ok(CHECK:find("set -euo pipefail", 1, true) ~= nil,
  "check.sh fails fast (set -euo pipefail)")

-- Half-initialized trees: nothing to build, nothing to run, still a green exit.
-- A tree with no Makefile is skipped before the build step.
local blank = fixture("no-makefile")
local blank_status, blank_out, blank_log = run_check(blank)
h.eq(blank_status, 0, "an uninitialized tree exits 0")
h.ok(blank_out:find("LuaJIT source not initialized yet; skipping build check.",
  1, true) ~= nil, "an uninitialized tree is reported as skipped")
h.eq(blank_out:find("check.sh: OK", 1, true), nil,
  "an uninitialized tree does not claim a successful build")
h.eq(blank_log, nil, "an uninitialized tree invokes no interpreter")

-- A Makefile without `src/` is the other half-initialized state.
local half = fixture("no-src")
write_file(half .. "/Makefile", "all:\n\t@echo make-ran\n")
assert(os.execute("rm -rf " .. sh_quote(half .. "/src")) == 0, "cannot remove src")
local half_status, half_out, half_log = run_check(half)
h.eq(half_status, 0, "a tree without src/ exits 0")
h.ok(half_out:find("skipping build check", 1, true) ~= nil,
  "a tree without src/ is skipped")
h.eq(half_log, nil, "a tree without src/ invokes no interpreter")

-- Healthy tree: the full stage order, the exact interpreter invocations, and
-- the trailing success marker.
local good = standard(fixture("healthy"))
local good_status, good_out, good_log = run_check(good)
h.eq(good_status, 0, "a healthy tree exits 0")
h.ok(good_out:find("check.sh: OK%s*$") ~= nil, "check.sh: OK is the last line")
h.ok(good_out:find("make-ran", 1, true) ~= nil, "the build step runs")
h.ok(good_out:find("make-ran", 1, true) < good_out:find("==> running test/unit/", 1, true),
  "the build runs before the unit suite")
h.ok(good_out:find("==> running test/unit/test_a.lua", 1, true) ~= nil and
  good_out:find("==> running test/unit/test_b.lua", 1, true) ~= nil,
  "every test/unit/*.lua file is announced")
h.ok(good_out:find("unit-a", 1, true) ~= nil and good_out:find("unit-b", 1, true) ~= nil,
  "every test/unit/*.lua file actually ran")
h.ok(good_out:find("regression-stub", 1, true) ~= nil, "the regression runner runs")
h.ok(good_out:find("==> running test/luajit-test/run.lua", 1, true) ~= nil,
  "the external corpus stage is announced")
h.ok(good_out:find("regression-stub", 1, true) <
  good_out:find("==> running test/luajit-test/run.lua", 1, true),
  "the regression suite runs before the corpus")
h.ok(good_out:find("corpus-stub", 1, true) ~= nil, "the external corpus runs")

-- The exact call sequence: sanity assertion, the unit files in glob order, the
-- regression runner, then the corpus. A stage dropped or reordered fails here.
local calls = {}
for line in (good_log or ""):gmatch("[^\n]+") do calls[#calls + 1] = line end
h.eq(#calls, 5, "a healthy tree makes exactly five interpreter calls")
h.eq(calls[1], "-e", "the sanity assertion is the first call")
h.eq(calls[4], "test/regression/run.lua", "the regression runner is called fourth")
h.eq(calls[5], "test/luajit-test/run.lua", "the corpus is called last")
local unit_calls = { calls[2] or "", calls[3] or "" }
table.sort(unit_calls)
h.eq(table.concat(unit_calls, " "), "test/unit/test_a.lua test/unit/test_b.lua",
  "both unit files are passed to the interpreter")

-- Empty test/unit/: `shopt -s nullglob` must skip the stage instead of passing
-- the literal glob to the interpreter (which would abort the green build).
local empty = standard(fixture("empty-unit"))
assert(os.execute("rm -f " .. sh_quote(empty .. "/test/unit") .. "/*.lua") == 0,
  "cannot empty the unit directory")
local empty_status, empty_out, empty_log = run_check(empty)
h.eq(empty_status, 0, "an empty unit suite still exits 0")
h.eq(empty_out:find("==> running test/unit/", 1, true), nil,
  "an empty unit suite announces no file")
h.ok(empty_out:find("regression-stub", 1, true) ~= nil,
  "an empty unit suite still runs the regression suite")
h.eq(empty_log, "-e\ntest/regression/run.lua\ntest/luajit-test/run.lua\n",
  "an empty unit suite makes no unit call")

-- A failing build must stop everything: no interpreter call, no success line.
local build_fail = standard(fixture("build-fail"))
write_file(build_fail .. "/Makefile", "all:\n\t@echo make-failed\n\t@exit 1\n")
local bf_status, bf_out, bf_log = run_check(build_fail)
h.ok(bf_status ~= 0, "a failing build exits non-zero")
h.ok(bf_out:find("make-failed", 1, true) ~= nil, "the build failure is visible")
h.eq(bf_out:find("check.sh: OK", 1, true), nil, "a failing build prints no success line")
h.eq(bf_log, nil, "a failing build invokes no interpreter")

-- A failing unit file must stop before the regression suite.
local unit_fail = fixture("unit-fail")
write_file(unit_fail .. "/Makefile", "all:\n\t@echo make-ran\n")
write_file(unit_fail .. "/test/unit/test_bad.lua", "os.exit(1)\n")
write_file(unit_fail .. "/test/regression/run.lua", "print('regression-stub')\n")
write_file(unit_fail .. "/test/luajit-test/run.lua", "print('corpus-stub')\n")
local uf_status, uf_out, uf_log = run_check(unit_fail)
h.ok(uf_status ~= 0, "a failing unit test exits non-zero")
h.eq(uf_out:find("check.sh: OK", 1, true), nil, "a failing unit test prints no success line")
h.eq(uf_out:find("regression-stub", 1, true), nil,
  "a failing unit test stops the regression suite")
h.eq(uf_log, "-e\ntest/unit/test_bad.lua\n",
  "a failing unit test invokes only the sanity check and that file")

-- A failing regression run must stop before the corpus.
local reg_fail = standard(fixture("regression-fail"))
write_file(reg_fail .. "/test/regression/run.lua", "io.stderr:write('regression-failed\\n')\nos.exit(1)\n")
local rf_status, rf_out, rf_log = run_check(reg_fail)
h.ok(rf_status ~= 0, "a failing regression suite exits non-zero")
h.eq(rf_out:find("check.sh: OK", 1, true), nil,
  "a failing regression suite prints no success line")
h.ok(rf_out:find("regression-failed", 1, true) ~= nil,
  "the regression failure is visible")
h.eq(rf_out:find("corpus-stub", 1, true), nil,
  "a failing regression suite stops the external corpus")
h.ok((rf_log or ""):find("test/luajit-test/run.lua", 1, true) == nil,
  "a failing regression suite makes no corpus call")

-- A failing corpus is the last stage: it still fails the whole run.
local corpus_fail = standard(fixture("corpus-fail"))
write_file(corpus_fail .. "/test/luajit-test/run.lua",
  "io.stderr:write('corpus-failed\\n')\nos.exit(1)\n")
local cf_status, cf_out, cf_log = run_check(corpus_fail)
h.ok(cf_status ~= 0, "a failing corpus exits non-zero")
h.eq(cf_out:find("check.sh: OK", 1, true), nil, "a failing corpus prints no success line")
h.ok(cf_out:find("corpus-failed", 1, true) ~= nil, "the corpus failure is visible")
local cf_calls = {}
for line in (cf_log or ""):gmatch("[^\n]+") do cf_calls[#cf_calls + 1] = line end
h.eq(cf_calls[#cf_calls], "test/luajit-test/run.lua",
  "the corpus is the last stage that runs")

-- The real tree, unchanged: the script must still be driven by the three
-- suites plus the build (the fixture copy is byte-identical, asserted by
-- construction above; this pins the real file's content).
h.eq(read_file(root .. "/check.sh"), CHECK, "the real check.sh is the file under test")

os.execute("rm -rf " .. sh_quote(base))
h.done()
