-- Runs the vendored LuaJIT-test-cleanup corpus (see VENDORED.md) and turns it
-- into a build gate for ./check.sh.
--
-- The corpus driver (`test.lua`) supports running a numeric subset
-- (`luajit test.lua 363 365 366`), but numbers are positional and therefore
-- fragile. This wrapper instead runs the whole corpus once with `--quiet`,
-- which only prints failures, and compares the failing test names against the
-- explicit allowlist in `known_failures.lua`:
--
--   * a failure that is not in the allowlist fails the gate (new regression);
--   * an allowlisted test that no longer fails also fails the gate, so the
--     allowlist cannot silently rot;
--   * a change in the total number of tests fails the gate, so a corpus
--     update is always noticed.
--
-- The output parsing and the verdict live in `gate.lua` (pure functions) so
-- test/regression/tests/test_luajit_test_gate.lua can exercise every outcome
-- against fixtures through `--dir`/`--expect`; this script only owns IO.
--
-- Nothing here depends on the current working directory; only the interpreter
-- path (`arg[-1]`) and this script's own location are used.

local EXPECTED_TESTS = 508

local own = arg and arg[0]
if not own then
  io.stderr:write("run.lua: must be run as a script\n")
  os.exit(1)
end
local here = own:match("^(.*)[/\\]") or "."
local interpreter = (arg and arg[-1]) or "luajit"

local USAGE = [=[
usage: luajit test/luajit-test/run.lua [--dir DIR] [--expect N]

  --dir DIR    run the corpus in DIR instead of this script's directory
              (used by test_luajit_test_gate.lua to run fixtures)
  --expect N   require N tests in total instead of the vendored 508
]=]

local function usage_error(msg)
  io.stderr:write(("luajit-test: %s\n%s\n"):format(msg, USAGE))
  os.exit(1)
end

local corpus = here
local expected = EXPECTED_TESTS
local i = 1
while i <= #arg do
  local a = arg[i]
  if a == "--dir" then
    local value = arg[i + 1]
    if not value or value == "" then usage_error("--dir needs a directory") end
    corpus = value
    i = i + 2
  elseif a == "--expect" then
    local value = tonumber(arg[i + 1])
    if not value or value < 0 then
      usage_error("--expect needs a test count")
    end
    expected = value
    i = i + 2
  else
    usage_error(("unknown option: %s"):format(tostring(a)))
  end
end

local function load_corpus_file(path)
  local chunk, err = loadfile(path)
  if not chunk then
    io.stderr:write("luajit-test: ", err, "\n")
    os.exit(1)
  end
  return chunk
end

local gate = load_corpus_file(here .. "/gate.lua")()
local driver = corpus .. "/test.lua"
-- Fail before running anything when the corpus (or its allowlist) is missing.
load_corpus_file(driver)
local known = load_corpus_file(corpus .. "/known_failures.lua")()

local function shell_quote(s)
  return "'" .. s:gsub("'", "'\\''") .. "'"
end

local function run()
  local cmd = shell_quote(interpreter) .. " " .. shell_quote(driver)
    .. " --quiet 2>&1"
  local p = assert(io.popen(cmd, "r"))
  local out = p:read("*a")
  p:close()
  return out
end

local out = run()
local passed, failed, failures, order = gate.parse(out)
local errors = gate.check(expected, passed, failed, failures, order, known)

if #errors > 0 then
  for _, message in ipairs(errors) do
    io.stderr:write("luajit-test: ", message, "\n")
  end
  io.stderr:write("--- corpus output ---\n", out)
  os.exit(1)
end

io.write(("luajit-test: %d/%d passed, %d known failure(s)\n")
  :format(passed, passed + failed, failed))
