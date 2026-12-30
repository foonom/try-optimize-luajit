-- Regression: coroutine resume/wrap/yield continuation paths must preserve
-- multi-result copies, nil fills, argument moves, stack growth, dead/error
-- handling and wrap error propagation in both the interpreter and JIT.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local function multi_wrap(n)
  local gen = coroutine.wrap(function()
    for i = 1, n do
      coroutine.yield(i, i * 2, i * 3)
    end
  end)
  local s1, s2, s3 = 0, 0, 0
  for _ = 1, n do
    local a, b, c, d = gen()
    assert(d == nil)
    s1 = s1 + a
    s2 = s2 + b
    s3 = s3 + c
  end
  return s1, s2, s3
end

local function multi_resume(n)
  local co = coroutine.create(function()
    for i = 1, n do coroutine.yield(i, -i) end
    return n, n * 10
  end)
  local sum = 0
  for _ = 1, n do
    local ok, a, b, c = coroutine.resume(co)
    assert(ok and c == nil)
    sum = sum + a + b
  end
  local ok, a, b, c = coroutine.resume(co)
  assert(ok and c == nil)
  return sum + a + b
end

local function arg_and_single_result()
  local gen = coroutine.wrap(function(a, b, c, d, e)
    local r = coroutine.yield(a + b + c + d + e)
    return a * b + e + r
  end)
  local s = gen(1, 2, 3, 4, 5)
  return s + gen(10, 20, 30, 40, 50)
end

-- Multi-result returns and extra nil-filled slots.
h.eq(select("#", multi_wrap(10)), 3, "multi_wrap returns three values")
for _, n in ipairs({ 0, 1, 10, 100 }) do
  local a, b, c = multi_wrap(n)
  local t = n * (n + 1) / 2
  h.eq(a, t, "multi_wrap first result n=" .. n)
  h.eq(b, 2 * t, "multi_wrap second result n=" .. n)
  h.eq(c, 3 * t, "multi_wrap third result n=" .. n)
end
h.eq(multi_resume(0), 0, "multi_resume zero yields")
h.eq(multi_resume(10), 110, "multi_resume includes final return values")
h.eq(arg_and_single_result(), 32, "wrap args and single-result path")

-- Stack moves for many arguments and yielded results.
local function many_values()
  local gen = coroutine.wrap(function(a1, a2, a3, a4, a5, a6, a7, a8)
    local r1, r2, r3, r4, r5, r6, r7, r8 = coroutine.yield(
      a1, a2, a3, a4, a5, a6, a7, a8)
    return r1 + r2 + r3 + r4 + r5 + r6 + r7 + r8, "tail"
  end)
  local v1, v2, v3, v4, v5, v6, v7, v8 = gen(1, 2, 3, 4, 5, 6, 7, 8)
  local ok = v1 == 1 and v2 == 2 and v3 == 3 and v4 == 4 and
    v5 == 5 and v6 == 6 and v7 == 7 and v8 == 8
  local sum, tail = gen(10, 20, 30, 40, 50, 60, 70, 80)
  return ok and sum == 360 and tail == "tail"
end
h.ok(many_values(), "many coroutine args/results and nil fill survive moves")

-- Error/dead status handling and wrap error propagation.
local dead = coroutine.create(function() end)
h.eq(coroutine.status(dead), "suspended", "new coroutine is suspended")
h.eq(coroutine.resume(dead), true, "finishing coroutine returns true")
h.eq(coroutine.status(dead), "dead", "finished coroutine is dead")
local ok, msg = coroutine.resume(dead)
h.eq(ok, false, "resuming a dead coroutine fails")
h.ok(tostring(msg):match("dead coroutine") ~= nil, "dead resume error message")

local errco = coroutine.create(function() error("resume-boom", 0) end)
local err, errmsg = coroutine.resume(errco)
h.eq(err, false, "coroutine error returns false from resume")
h.eq(errmsg, "resume-boom", "coroutine error message is preserved")

local wrapped = coroutine.wrap(function() error("wrap-boom", 0) end)
local wok, werr = pcall(wrapped)
h.eq(wok, false, "wrap propagates generator error")
h.eq(werr, "wrap-boom", "wrap error message is preserved")
local wok2, werr2 = pcall(wrapped)
h.eq(wok2, false, "wrap stays failed after error")
h.ok(tostring(werr2):match("dead coroutine") ~= nil,
  "wrap error after death mentions dead coroutine")

-- JIT/interpreter parity plus traced paths for multi-result continuations.
h.eq(h.jit_consistent(multi_wrap, "multi_wrap", 2000), 2001000,
  "multi_wrap JIT parity")
h.eq(h.jit_consistent(multi_resume, "multi_resume", 2000), 22000,
  "multi_resume JIT parity")
h.eq(h.jit_consistent(arg_and_single_result, "arg_and_single_result"),
  32, "single-result wrap JIT parity")
h.assert_traced(function() return multi_wrap(2000) end, "multi_wrap")
h.assert_traced(function() return multi_resume(2000) end, "multi_resume")

h.done()
