-- Regression suite runner, invoked by ./check.sh.
--
-- Discovers test/regression/tests/test_*.lua, runs every file in its own
-- interpreter process (so a crash or a global-state leak cannot affect the
-- rest of the suite), and exits non-zero if any file fails.
--
-- Usage: ./src/luajit test/regression/run.lua [--list]

local script = (arg and arg[0]) or "test/regression/run.lua"
local dir = script:match("^(.*)[/\\]") or "."
local testdir = dir .. "/tests"
-- arg[-1] is the interpreter that started this script (e.g. ./src/luajit).
local exe = (arg and arg[-1]) or "luajit"

local function quote(s)
  return "'" .. s:gsub("'", "'\\''") .. "'"
end

local function list_tests()
  local files = {}
  local pipe = io.popen("ls " .. quote(testdir) .. "/*.lua 2>/dev/null")
  if pipe then
    for path in pipe:lines() do
      files[#files + 1] = path
    end
    pipe:close()
  end
  return files
end

local files = list_tests()
if #files == 0 then
  io.stderr:write(("regression: no test files found in %s\n"):format(testdir))
  os.exit(1)
end

if arg[1] == "--list" then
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
