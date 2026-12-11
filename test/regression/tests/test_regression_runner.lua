-- Regression: the regression runner itself (test/regression/run.lua).
--
-- ./check.sh relies on run.lua to discover and execute every regression test.
-- The suite had no test for the runner, so a discovery or status-handling
-- regression could silently shrink the suite (for example, executing no files
-- while still printing a summary) or turn a failing test into a green run.
--
-- Fixtures are written to a temporary directory and the real runner is invoked
-- with `--dir`, so this tests the same code path `./check.sh` uses:
--
--   * every `test_*.lua` file in a directory is run, in sorted order, in a
--     child process of the same interpreter (checked through `arg[-1]`),
--   * `--list` prints exactly those files and runs nothing, in either argument
--     order,
--   * a failing test is reported and makes the run exit non-zero while the
--     remaining tests still run, so one failure cannot hide the rest,
--   * a non-`test_*.lua` helper is neither listed nor executed,
--   * an empty or missing directory fails loudly instead of exiting 0,
--   * `--dir` paths with spaces are quoted correctly,
--   * an unknown option and a missing `--dir` value fail with a usage message.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local root = dir .. "/../../.."
local runner = root .. "/test/regression/run.lua"
local exe = (arg and arg[-1]) or (root .. "/src/luajit")

local function sh_quote(s)
  return "'" .. s:gsub("'", "'\\''") .. "'"
end

-- Runs run.lua with `args` under the same interpreter as this test and returns
-- the exit status plus combined stdout/stderr.
local function run(args)
  local outfile = os.tmpname()
  local cmd = { sh_quote(exe), sh_quote(runner) }
  for _, a in ipairs(args) do cmd[#cmd + 1] = sh_quote(a) end
  cmd[#cmd + 1] = "> " .. sh_quote(outfile) .. " 2>&1"
  local status = os.execute(table.concat(cmd, " "))
  local f = assert(io.open(outfile, "r"), "cannot read runner output")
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

local base = os.tmpname()
os.remove(base)
assert(os.execute("mkdir -p " .. sh_quote(base)) == 0, "cannot create temp dir")

local function fixture(name)
  local path = base .. "/" .. name
  assert(os.execute("mkdir -p " .. sh_quote(path .. "/tests")) == 0,
    "cannot create fixture " .. path)
  return path
end

local function count(text, needle)
  local n = 0
  local i = 1
  while true do
    local a, b = text:find(needle, i, true)
    if not a then return n end
    n = n + 1
    i = b + 1
  end
end

-- Two passing tests: sorted execution order, one child process per file, and
-- the child is started with the same interpreter the runner itself used.
local pass = fixture("pass")
write_file(pass .. "/tests/test_a.lua", [[
print("fixture-a")
print("exe=" .. tostring(arg and arg[-1]))
]])
write_file(pass .. "/tests/test_b.lua", [[
print("fixture-b")
]])

local status, out = run({ "--dir", pass .. "/tests" })
h.eq(status, 0, "all-passing directory exits 0")
h.ok(out:find("==> running " .. pass .. "/tests/test_a.lua", 1, true) ~= nil,
  "runner announces each test file")
h.ok(out:find("regression: ok - 2 files", 1, true) ~= nil,
  "runner reports the number of files that passed")
h.ok(out:find("fixture-a", 1, true) ~= nil and out:find("fixture-b", 1, true) ~= nil,
  "both tests actually ran")
h.ok(out:find("fixture-a", 1, true) < out:find("fixture-b", 1, true),
  "tests run in sorted file order")
h.ok(out:find("exe=" .. exe, 1, true) ~= nil,
  "each test runs under the runner's interpreter (arg[-1])")

-- --list must be the single source of truth for which files run, and must not
-- execute anything. Argument order must not matter.
local list_status, list_out = run({ "--list", "--dir", pass .. "/tests" })
h.eq(list_status, 0, "--list exits 0")
h.eq(list_out,
  pass .. "/tests/test_a.lua\n" .. pass .. "/tests/test_b.lua\n",
  "--list prints exactly the runnable files, one per line")
h.eq(count(list_out, "==> running"), 0, "--list does not execute tests")

local list_status2, list_out2 = run({ "--dir", pass .. "/tests", "--list" })
h.eq(list_status2, 0, "--list works after --dir")
h.eq(list_out2, list_out, "--list output is independent of argument order")

-- A failure must be reported, make the run fail, and not stop later files.
local failing = fixture("failing")
write_file(failing .. "/tests/test_1_fail.lua", [[
io.stderr:write("fixture-fail\n")
os.exit(1)
]])
write_file(failing .. "/tests/test_2_after.lua", [[
print("fixture-after-ran")
]])

local fail_status, fail_out = run({ "--dir", failing .. "/tests" })
h.ok(fail_status ~= 0, "a failing test makes the runner exit non-zero")
h.ok(fail_out:find("regression: FAIL " .. failing .. "/tests/test_1_fail.lua", 1, true)
  ~= nil, "the failing file is named")
h.ok(fail_out:find("regression: 1 of 2 files failed", 1, true) ~= nil,
  "the failure summary counts only the failing file")
h.ok(fail_out:find("fixture-after-ran", 1, true) ~= nil,
  "later tests still run after a failure")
h.ok(fail_out:find("fixture-fail", 1, true) ~= nil,
  "the failing test's own output is not swallowed")

-- Only test_*.lua is a test. The documented discovery pattern must be enforced,
-- or a helper module in tests/ would be executed as a test.
local pattern = fixture("pattern")
write_file(pattern .. "/tests/test_real.lua", [[
print("fixture-real")
]])
write_file(pattern .. "/tests/helper.lua", [[
print("fixture-helper-ran")
]])

local pat_status, pat_out = run({ "--dir", pattern .. "/tests" })
h.eq(pat_status, 0, "a directory with one test_*.lua exits 0")
h.ok(pat_out:find("regression: ok - 1 files", 1, true) ~= nil,
  "only test_*.lua files are counted")
h.ok(pat_out:find("fixture-real", 1, true) ~= nil, "the test file ran")
h.ok(pat_out:find("fixture-helper-ran", 1, true) == nil,
  "a non-test .lua helper is not executed")

local plist_status, plist_out = run({ "--list", "--dir", pattern .. "/tests" })
h.eq(plist_status, 0, "--list on the pattern fixture exits 0")
h.eq(plist_out, pattern .. "/tests/test_real.lua\n",
  "--list only lists test_*.lua files")

-- An empty or missing directory is a hard error: a green run that executed
-- zero tests would silently disable the whole regression suite.
local empty = fixture("empty")
local empty_status, empty_out = run({ "--dir", empty .. "/tests" })
h.ok(empty_status ~= 0, "an empty test directory exits non-zero")
h.ok(empty_out:find("regression: no test files found in " .. empty .. "/tests", 1, true)
  ~= nil, "the empty directory is named")

local empty_list_status = run({ "--list", "--dir", empty .. "/tests" })
h.ok(empty_list_status ~= 0, "--list on an empty directory exits non-zero")

local missing_status, missing_out = run({ "--dir", base .. "/does_not_exist" })
h.ok(missing_status ~= 0, "a missing test directory exits non-zero")
h.ok(missing_out:find("regression: no test files found in " .. base .. "/does_not_exist",
  1, true) ~= nil, "the missing directory is named")

-- Paths with spaces must survive the ls/os.execute quoting.
local spaced = base .. "/with space"
assert(os.execute("mkdir -p " .. sh_quote(spaced .. "/tests")) == 0,
  "cannot create spaced fixture")
write_file(spaced .. "/tests/test_space.lua", [[
print("fixture-space")
]])
local space_status, space_out = run({ "--dir", spaced .. "/tests" })
h.eq(space_status, 0, "a directory path with a space works")
h.ok(space_out:find("fixture-space", 1, true) ~= nil,
  "the test in the spaced directory ran")

-- Bad invocations must fail with usage text instead of silently running the
-- default suite or a half-specified directory.
local bogus_status, bogus_out = run({ "--bogus" })
h.ok(bogus_status ~= 0, "an unknown option exits non-zero")
h.ok(bogus_out:find("regression: unknown option: --bogus", 1, true) ~= nil,
  "the unknown option is named")
h.ok(bogus_out:find("usage:", 1, true) ~= nil, "usage text is printed")

local nodir_status, nodir_out = run({ "--dir" })
h.ok(nodir_status ~= 0, "a --dir without a value exits non-zero")
h.ok(nodir_out:find("regression: --dir needs a directory", 1, true) ~= nil,
  "--dir without a value is explained")

-- The real suite is discoverable through the same entry point, including this
-- file, and every listed path is readable.
local real_status, real_out = run({ "--list" })
h.eq(real_status, 0, "the real regression suite lists cleanly")
h.ok(real_out:find("test_regression_runner.lua", 1, true) ~= nil,
  "the runner's own test is discoverable")
h.ok(real_out:find("test_bench_suite.lua", 1, true) ~= nil,
  "the benchmark health gate is discoverable")
h.eq(count(real_out, "==> running"), 0, "listing the real suite runs nothing")
local listed, readable, non_test = 0, true, 0
for line in real_out:gmatch("[^\n]+") do
  listed = listed + 1
  local f = io.open(line, "r")
  if f then f:close() else readable = false end
  if not line:match("/test_[%w_]+%.lua$") then non_test = non_test + 1 end
end
h.ok(listed >= 14, "the real suite lists every test file")
h.eq(readable, true, "every listed file exists")
h.eq(non_test, 0, "every listed file matches test_*.lua")

os.execute("rm -rf " .. sh_quote(base))
h.done()
