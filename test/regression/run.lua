-- Regression suite runner, invoked by ./check.sh.
--
-- Discovers test/regression/tests/test_*.lua, runs every file in its own
-- interpreter process (so a crash or a global-state leak cannot affect the
-- rest of the suite), and exits non-zero if any file fails.
--
-- Usage: ./src/luajit test/regression/run.lua [--dir DIR] [--list]
--
--   --dir DIR   run the tests in DIR instead of <this script's dir>/tests
--               (used by test_regression_runner.lua to test this runner)
--   --list      print the test files that would run, one per line, and exit

local script = (arg and arg[0]) or "test/regression/run.lua"
local dir = script:match("^(.*)[/\\]") or "."
local testdir = dir .. "/tests"
-- arg[-1] is the interpreter that started this script (e.g. ./src/luajit).
local exe = (arg and arg[-1]) or "luajit"

local USAGE = [=[
usage: luajit test/regression/run.lua [--dir DIR] [--list]
]=]

local function usage_error(msg)
  io.stderr:write(("regression: %s\n%s\n"):format(msg, USAGE))
  os.exit(1)
end

local function quote(s)
  return "'" .. s:gsub("'", "'\\''") .. "'"
end

-- Only test_*.lua files are tests: a helper module dropped next to them must
-- not be executed as one.
local function list_tests(path)
  local files = {}
  local pipe = io.popen("ls " .. quote(path) .. "/test_*.lua 2>/dev/null")
  if pipe then
    for path in pipe:lines() do
      files[#files + 1] = path
    end
    pipe:close()
  end
  return files
end

local want_list = false
local i = 1
while i <= #arg do
  local a = arg[i]
  if a == "--list" then
    want_list = true
    i = i + 1
  elseif a == "--dir" then
    local value = arg[i + 1]
    if not value or value == "" then usage_error("--dir needs a directory") end
    testdir = value
    i = i + 2
  else
    usage_error(("unknown option: %s"):format(tostring(a)))
  end
end

local files = list_tests(testdir)
if #files == 0 then
  io.stderr:write(("regression: no test files found in %s\n"):format(testdir))
  os.exit(1)
end

if want_list then
  for _, path in ipairs(files) do
    print(path)
  end
  os.exit(0)
end

local failed = 0
for _, path in ipairs(files) do
  print("==> running " .. path)
  io.stdout:flush()
  local status = os.execute(quote(exe) .. " " .. quote(path))
  if status ~= 0 then
    failed = failed + 1
    io.stderr:write(("regression: FAIL %s (status %s)\n"):format(path, tostring(status)))
  end
end

if failed ~= 0 then
  io.stderr:write(("regression: %d of %d files failed\n"):format(failed, #files))
  os.exit(1)
end

print(("regression: ok - %d files"):format(#files))
