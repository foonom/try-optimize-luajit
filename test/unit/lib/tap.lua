-- Minimal assertion helper shared by test/unit/*.lua.
-- Tests call h.done() at the end; any failed assertion raises an error,
-- so the process exits non-zero and ./check.sh fails.

local M = { count = 0, failed = 0 }

local function fmt(v)
  if type(v) == "string" then return string.format("%q", v) end
  return tostring(v)
end

function M.ok(cond, msg)
  M.count = M.count + 1
  if not cond then
    M.failed = M.failed + 1
    error(string.format("not ok %d - %s", M.count, msg or "assertion failed"), 2)
  end
end

function M.eq(got, want, msg)
  M.count = M.count + 1
  if got ~= want then
    M.failed = M.failed + 1
    error(string.format("not ok %d - %s: expected %s, got %s",
      M.count, msg or "eq", fmt(want), fmt(got)), 2)
  end
end

function M.raises(fn, msg)
  M.count = M.count + 1
  local ok = pcall(fn)
  if ok then
    M.failed = M.failed + 1
    error(string.format("not ok %d - %s: expected an error",
      M.count, msg or "raises"), 2)
  end
end

function M.done()
  if M.failed ~= 0 then
    error(string.format("%d of %d assertions failed", M.failed, M.count), 2)
  end
  print(string.format("ok - %d assertions", M.count))
end

return M
