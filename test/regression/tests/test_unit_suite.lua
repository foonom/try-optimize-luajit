-- Regression: the unit-test suite (test/unit/) itself.
--
-- ./check.sh runs every test/unit/*.lua through a plain bash glob, but nothing
-- checked the suite's shape. A deleted test file, a test file that stops
-- asserting (or forgets `h.done()` and therefore prints no summary), or a
-- silently broken assertion helper would all leave `check.sh` green while
-- coverage disappeared. This gate pins:
--
--   * the unit-file inventory, so adding or removing a file is deliberate,
--   * each file's exact `ok - N assertions` summary and exit status, run with
--     the same interpreter as this test (`arg[-1]`),
--   * the total assertion count, so deleting assertions from a file fails,
--   * the shared TAP helper's contract (counting, failure messages, `done()`),
--   * that check.sh still invokes the unit suite and the regression runner.
local script = (arg and arg[0]) or "test/regression/tests/test_unit_suite.lua"
local dir = script:match("^(.*)[/\\]") or "."
local h = dofile(dir .. "/../lib/harness.lua")

local root = dir .. "/../../.."
local unitdir = root .. "/test/unit"
local exe = (arg and arg[-1]) or (root .. "/src/luajit")

-- Per-file assertion counts. The real suite prints these in its final
-- `ok - N assertions` line; pinning them means an assertion cannot quietly
-- disappear from a test file.
local EXPECTED = {
  ["test_bit.lua"] = 13,
  ["test_core.lua"] = 46,
  ["test_ffi.lua"] = 14,
  ["test_jit.lua"] = 28,
}
local EXPECTED_TOTAL = 101

local function sh_quote(s)
  return "'" .. s:gsub("'", "'\\''") .. "'"
end

-- Runs a unit test file under this test's interpreter and returns its exit
-- status plus combined stdout/stderr.
local function run_file(path)
  local outfile = os.tmpname()
  local cmd = sh_quote(exe) .. " " .. sh_quote(path) ..
    " > " .. sh_quote(outfile) .. " 2>&1"
  local status = os.execute(cmd)
  local f = assert(io.open(outfile, "r"), "cannot read output of " .. path)
  local out = f:read("*a")
  f:close()
  os.remove(outfile)
  return status, out
end

local function list_files(path)
  local files = {}
  local pipe = io.popen("ls " .. sh_quote(path) .. "/*.lua 2>/dev/null")
  if pipe then
    for entry in pipe:lines() do
      files[#files + 1] = entry:match("([^/\\]+)$") or entry
    end
    pipe:close()
  end
  table.sort(files)
  return files
end

-- Inventory: exactly the four known unit files.
local files = list_files(unitdir)
h.eq(#files, 4, "unit suite has exactly four files")
for name in pairs(EXPECTED) do
  local found = false
  for _, f in ipairs(files) do
    if f == name then found = true end
  end
  h.ok(found, "unit file present: " .. name)
end
h.eq(table.concat(files, ","), "test_bit.lua,test_core.lua,test_ffi.lua,test_jit.lua",
  "unit file inventory")

-- Every file runs clean and reports its pinned assertion count.
local total = 0
for _, name in ipairs(files) do
  local status, out = run_file(unitdir .. "/" .. name)
  h.eq(status, 0, name .. ": exits 0")
  local n = tonumber(out:match("^ok %- (%d+) assertions%s*$"))
  h.eq(n, EXPECTED[name], name .. ": assertion count")
  h.ok(not out:find("not ok ", 1, true), name .. ": no failed assertion")
  h.ok(not out:find("stack traceback", 1, true), name .. ": no traceback")
  total = total + (n or 0)
end
h.eq(total, EXPECTED_TOTAL, "unit suite total assertion count")

-- The helper behind those counts. Each dofile is a fresh module table.
local function fresh_helper()
  return dofile(unitdir .. "/lib/tap.lua")
end

local t = fresh_helper()
h.eq(t.count, 0, "helper starts with zero assertions")
h.eq(t.failed, 0, "helper starts with zero failures")

t.ok(true, "ok true")
h.eq(t.count, 1, "ok counts a passing assertion")
t.eq(1, 1, "eq equal")
h.eq(t.count, 2, "eq counts a passing assertion")
t.raises(function() error("boom") end, "raises")
h.eq(t.count, 3, "raises counts a passing assertion")
h.eq(t.failed, 0, "helper records no failure for passes")

-- A comparison failure raises (so the process exits non-zero) and is counted.
local ok, err = pcall(function() t.eq(1, 2, "mismatch") end)
h.ok(not ok, "eq failure raises")
h.eq(t.failed, 1, "eq failure is counted")
h.ok(tostring(err):find("not ok 4", 1, true) ~= nil,
  "eq failure names the assertion number")
h.ok(tostring(err):find("expected 2, got 1", 1, true) ~= nil,
  "eq failure names expected and got")

-- done() must fail the file when a failure was recorded.
local ok2, err2 = pcall(function() t.done() end)
h.ok(not ok2, "done raises after a failure")
h.ok(tostring(err2):find("1 of 4 assertions failed", 1, true) ~= nil,
  "done reports the failure tally")

-- raises() must fail when the function does not raise.
local t2 = fresh_helper()
local ok3, err3 = pcall(function() t2.raises(function() end, "no error") end)
h.ok(not ok3, "raises fails when nothing is raised")
h.eq(t2.failed, 1, "missing error is counted")
h.ok(tostring(err3):find("not ok 1", 1, true) ~= nil,
  "raises failure names the assertion number")

-- A clean helper prints exactly the summary check.sh relies on.
local t3 = fresh_helper()
t3.ok(true)
t3.eq("a", "a")
local captured = {}
local real_print = print
print = function(line) captured[#captured + 1] = line end
t3.done()
print = real_print
h.eq(captured[1], "ok - 2 assertions", "done prints the summary line")
h.eq(#captured, 1, "done prints exactly one line")

-- check.sh must keep driving both suites.
local cf = assert(io.open(root .. "/check.sh", "r"), "cannot read check.sh")
local sh = cf:read("*a")
cf:close()
h.ok(sh:find("for f in test/unit/*.lua", 1, true) ~= nil,
  "check.sh loops over test/unit/*.lua")
h.ok(sh:find('./src/luajit "$f"', 1, true) ~= nil,
  "check.sh runs each unit file")
h.ok(sh:find("test/regression/run.lua", 1, true) ~= nil,
  "check.sh runs the regression suite")
h.ok(sh:find("test/luajit-test/run.lua", 1, true) ~= nil,
  "check.sh runs the external corpus")

h.done()
