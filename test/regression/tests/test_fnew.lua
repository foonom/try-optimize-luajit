-- Regression: BC_FNEW and BC_UCLO must be recordable in hot loops when the
-- closure has no upvalues (src/lj_record.c, IRCALL_lj_func_newL_jit).
--
-- Before this change every closure creation inside a traced function aborted
-- with "NYI: bytecode FNEW" (and a returning function with any child function
-- also hit the trailing "UCLO 0,0"), which blacklisted the whole prototype and
-- left realistic callback loops interpreted. The recorder now materializes an
-- upvalue-free closure with a CALL to lj_func_newL_jit and treats UCLO as a
-- no-op only when no open upvalue reaches the level and no child prototype
-- can capture a local at/above it. Closures that capture a local still take
-- the NYI fallback, so their behaviour must be unchanged.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

-- Closed form for a per-iteration upvalue-free callback:
-- sum(i*2+1, i=1..n) = n*n + 2*n.
local n = 20000
local function direct(n)
  local s = 0
  for i = 1, n do
    local f = function(x) return x * 2 + 1 end
    s = s + f(i)
  end
  return s
end
h.eq(direct(10), 120, "per-iteration closure result")
h.eq(direct(n), n * n + 2 * n, "per-iteration closure closed form")
h.jit_consistent(direct, "per-iteration closure", n)
h.assert_traced(function() direct(2000) end, "per-iteration closure")

-- A helper that creates and returns the closure also has a child function, so
-- its return is preceded by "UCLO 0,0". Recording it must be a no-op.
local function make()
  return function(x) return x * 2 + 1 end
end
local function via_helper(n)
  local s = 0
  for i = 1, n do
    local f = make()
    s = s + f(i)
  end
  return s
end
h.eq(via_helper(n), n * n + 2 * n, "helper closure closed form")
h.jit_consistent(via_helper, "closure returned by helper", n)
h.assert_traced(function() via_helper(2000) end, "closure returned by helper")

-- The created closure must inherit the currently executing function's
-- environment, exactly like lj_func_newL_gc does, not the global one.
local env = { MARK = 42 }
local marker
marker = function() return function() return MARK end end
local saved_env = getfenv(marker)
setfenv(marker, env)
local function loop_env(n)
  local s = 0
  for i = 1, n do
    local f = marker()
    s = s + f()
  end
  return s
end
h.eq(loop_env(1000), 42000, "closure inherits the parent environment")
h.jit_consistent(loop_env, "closure environment", 5000)
setfenv(marker, saved_env)

-- Two independently created closures are distinct objects even though they
-- share one prototype; the comparison is inside the hot loop.
local function identity(n)
  local neq = 0
  for i = 1, n do
    local a = function() return 1 end
    local b = function() return 1 end
    if a ~= b then neq = neq + 1 end
  end
  return neq
end
h.eq(identity(1000), 1000, "fresh closures are distinct")
h.jit_consistent(identity, "closure identity", 5000)

-- Escaping closures are stored into a table inside the loop (write barrier)
-- and stay valid across a collection.
local function escape(n)
  local t = {}
  for i = 1, n do
    t[i] = function() return 7 end
  end
  collectgarbage("collect")
  local s = 0
  for i = 1, n do s = s + t[i]() end
  return s, #t, (t[1] ~= t[n]) and 1 or 0
end
h.eq(select(1, escape(100)), 700, "escaped closure results")
h.jit_consistent(escape, "escaped closures", 5000)

-- A closure that captures a local keeps the pre-existing NYI fallback; its
-- result must still be right whether or not the enclosing code is traced.
local function upvalue(n)
  local s = 0
  for i = 1, n do
    local f = function() return i end
    s = s + f()
  end
  return s
end
h.eq(upvalue(10), 55, "upvalue closure result")
h.jit_consistent(upvalue, "closure with upvalue", n)

-- An early return in a loop is compiled as UCLO 0 before RET. This function
-- has an upvalue-free child prototype, so closing is a no-op in every
-- invocation; its return side trace must record instead of reporting
-- "NYI: bytecode UCLO".
local function uclo_return(n, makechild, early)
  local dummy
  if makechild then dummy = function() return 1 end end
  local s = 0
  for i = 1, n do
    s = s + i
    if early and i == 2000 then return s, dummy end
  end
  return s, dummy
end
h.eq(uclo_return(3000, false, true), 2001000, "UCLO early return")
h.eq(uclo_return(3000, false, false), 4501500, "UCLO normal return")
h.jit_consistent(uclo_return, "UCLO early return", 3000, false, true)
h.assert_traced(function() uclo_return(3000, false, true) end,
  "UCLO return path with upvalue-free child")

-- A loop trace is shared between invocations, so a UCLO inside it cannot be
-- treated as a no-op merely because the recording invocation has no open
-- upvalue. If a child prototype can capture a local at/above the UCLO level,
-- another invocation may have created an open upvalue before entering the
-- same trace; the recorder must keep the conservative NYI fallback there.
local captured
local function capture_before_loop(cap, ret)
  local x = 12345
  if cap then
    local g = function() return x end
    captured = g
  end
  local s = 0
  for i = 1, 2000 do
    if ret and i == 1500 then return i end
    s = s + i
  end
  return s
end
local bad_ret, bad_uv = 0, 0
for _ = 1, 100 do
  if capture_before_loop(false, true) ~= 1500 then bad_ret = bad_ret + 1 end
end
for _ = 1, 20 do
  if capture_before_loop(true, true) ~= 1500 then bad_ret = bad_ret + 1 end
  collectgarbage("collect")
  if captured() ~= 12345 then bad_uv = bad_uv + 1 end
end
h.eq(bad_ret, 0, "UCLO return path keeps result with pre-loop upvalue")
h.eq(bad_uv, 0, "UCLO return path closes pre-loop upvalue")
