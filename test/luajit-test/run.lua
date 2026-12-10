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
local driver = here .. "/test.lua"
local known = assert(loadfile(here .. "/known_failures.lua"))()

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

local function parse(out)
  local passed, failed = out:match("(%d+) passed, (%d+) failed")
  if not passed then
    passed = out:match("(%d+) passed")
    failed = passed and 0 or nil
  end
  local failures, order = {}, {}
  for line in out:gmatch("[^\r\n]+") do
    local key = line:match("^%[%d+/%d+%] (.*)$")
    -- The summary lines are assembled with io.write and may be glued to the
    -- last progress line, so trim anything that is not part of the key.
    if key and not failures[key] then
      failures[key] = true
      order[#order + 1] = key
    end
  end
  return tonumber(passed), tonumber(failed), failures, order
end

local out = run()
local passed, failed, failures, order = parse(out)

local function fail(message)
  io.stderr:write("luajit-test: ", message, "\n")
  io.stderr:write("--- corpus output ---\n", out)
  os.exit(1)
end

if not passed then
  fail("corpus driver did not report a result (crash or timeout?)")
end

local total = passed + failed
if total ~= EXPECTED_TESTS then
  fail(("expected %d tests, corpus reported %d; update run.lua and VENDORED.md")
    :format(EXPECTED_TESTS, total))
end

local unexpected = {}
for _, key in ipairs(order) do
  if not known[key] then
    unexpected[#unexpected + 1] = key
  end
end

local stale = {}
for key in pairs(known) do
  if not failures[key] then
    stale[#stale + 1] = key
  end
end

if #unexpected > 0 then
  fail(("%d unexpected failure(s): %s"):format(#unexpected,
    table.concat(unexpected, "; ")))
end
if #stale > 0 then
  fail(("allowlist is stale, these now pass: %s"):format(
    table.concat(stale, "; ")))
end

io.write(("luajit-test: %d/%d passed, %d known failure(s)\n")
  :format(passed, total, failed))
