-- Helpers shared by test/regression/tests/*.lua.
--
-- Reuses the TAP-style assertion helper from test/unit and adds helpers that
-- are specific to regression testing: comparing results produced by the
-- interpreter with results produced by JIT-compiled code, and counting live
-- traces.
--
-- Usage from a test file:
--   local h = dofile((arg[0]:match("^(.*)[/\\]") or ".") .. "/../lib/harness.lua")

local src = debug.getinfo(1, "S").source:match("^@(.*)$") or "harness.lua"
local here = src:match("^(.*)[/\\]") or "."

local M = dofile(here .. "/../../unit/lib/tap.lua")

local function pack(...)
  return { n = select("#", ...), ... }
end

local function numbers_equal(a, b)
  if a == b then return true end
  -- NaN must compare equal to NaN for result-parity purposes.
  return a ~= a and b ~= b
end

local function results_equal(a, b, seen)
  if numbers_equal(a, b) then return true end
  if type(a) ~= "table" or type(b) ~= "table" then return false end
  seen = seen or {}
  if seen[a] and seen[a][b] then return true end
  seen[a] = seen[a] or {}
  seen[a][b] = true
  if a.n ~= b.n then return false end
  for i = 1, a.n or 0 do
    if not results_equal(a[i], b[i], seen) then return false end
  end
  for k, v in pairs(a) do
    if type(k) ~= "number" or k < 1 or k > (a.n or 0) then
      if not results_equal(v, b[k], seen) then return false end
    end
  end
  for k in pairs(b) do
    if type(k) ~= "number" or k < 1 or k > (b.n or 0) then
      if a[k] == nil then return false end
    end
  end
  return true
end

-- Exposed so the comparison itself can be regression-tested. NaNs compare
-- equal (a wobbly NaN payload is still the same result for parity purposes),
-- tables compare structurally with cycle protection, and packed results are
-- compared by their `n` field as well as by key.
M.results_equal = results_equal

-- Runs fn(...) in the interpreter and in the JIT, then asserts both paths
-- return the same values. Returns the JIT-compiled results (first value).
function M.jit_consistent(fn, label, ...)
  local args = pack(...)
  local function call()
    return pack(fn(unpack(args, 1, args.n)))
  end

  -- Remember the caller's global JIT state: a test may call this helper while
  -- JIT is turned off, and must not be left with it silently turned on.
  local jit_was_on = jit.status()

  jit.flush()
  jit.off()
  local expected = call()
  jit.on()
  jit.flush()

  local got
  for _ = 1, 30 do
    got = call()
  end
  jit.flush()
  if not jit_was_on then jit.off() end

  M.ok(results_equal(expected, got),
    (label or "function") .. ": JIT result matches interpreter")
  return got[1]
end

-- Number of traces currently live, capped at 'limit'.
function M.trace_count(limit)
  local ju = require("jit.util")
  local n = 0
  for i = 1, limit or 64 do
    if not ju.traceinfo(i) then break end
    n = n + 1
  end
  return n
end

-- Asserts that fn(...) triggered at least one compiled trace. The function is
-- called until a trace appears, so this stays robust on slow/odd builds.
function M.assert_traced(fn, label)
  jit.flush()
  M.trace_count() -- discard stale state
  for _ = 1, 200 do
    fn()
    if M.trace_count() > 0 then
      M.ok(true, (label or "function") .. ": created a trace")
      return
    end
  end
  M.ok(false, (label or "function") .. ": created a trace")
end

return M
