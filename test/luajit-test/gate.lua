-- Pure logic behind test/luajit-test/run.lua.
--
-- The corpus driver's output parsing and the known-failure verdict are kept
-- here, separate from the driver, so the gate's own behaviour can be tested
-- without spawning the 508-test corpus. run.lua owns all IO: it captures the
-- corpus output, calls M.parse and M.check, and exits non-zero on any error
-- message.
--
-- Used by test/regression/tests/test_luajit_test_gate.lua.

local M = {}

-- Parses the output of `luajit test/luajit-test/test.lua --quiet`, which only
-- prints failing tests plus a summary:
--
--   [366/508] lib/contents.lua --- pre-5.2 table
--   ...traceback...
--   505 passed, 3 failed
--
-- Returns passed, failed (numbers; passed is nil when the driver never
-- reported a result), a set of failing test keys, and those keys in first-seen
-- order. The key format ("<file> --- <test name>") is what the driver prints.
function M.parse(out)
  local passed, failed = out:match("(%d+) passed, (%d+) failed")
  if not passed then
    passed = out:match("(%d+) passed")
    failed = passed and 0 or nil
  end

  local failures, order = {}, {}
  for line in out:gmatch("[^\r\n]+") do
    local key = line:match("^%[%d+/%d+%] (.*)$")
    -- The summary is assembled with io.write and may be glued to the last
    -- progress line; such a glued key never matches a known failure, so the
    -- verdict below still reports it instead of silently accepting it.
    if key and not failures[key] then
      failures[key] = true
      order[#order + 1] = key
    end
  end
  return tonumber(passed), tonumber(failed), failures, order
end

-- Decides whether the corpus result is healthy. Returns a list of human
-- readable errors; an empty list means the gate passes. `known` maps a test
-- key to a reason string (see known_failures.lua).
function M.check(expected, passed, failed, failures, order, known)
  local errors = {}
  if not passed then
    errors[#errors + 1] = "corpus driver did not report a result (crash or timeout?)"
    return errors
  end

  local total = passed + failed
  if total ~= expected then
    errors[#errors + 1] = ("expected %d tests, corpus reported %d; update run.lua and VENDORED.md")
      :format(expected, total)
  end

  local unexpected = {}
  for _, key in ipairs(order) do
    if not known[key] then
      unexpected[#unexpected + 1] = key
    end
  end
  if #unexpected > 0 then
    errors[#errors + 1] = ("%d unexpected failure(s): %s"):format(#unexpected,
      table.concat(unexpected, "; "))
  end

  local stale = {}
  for key in pairs(known) do
    if not failures[key] then
      stale[#stale + 1] = key
    end
  end
  if #stale > 0 then
    -- pairs() order is not stable across processes; sort so the message (and
    -- the fixture tests that pin it) is deterministic.
    table.sort(stale)
    errors[#errors + 1] = ("allowlist is stale, these now pass: %s"):format(
      table.concat(stale, "; "))
  end

  return errors
end

return M
