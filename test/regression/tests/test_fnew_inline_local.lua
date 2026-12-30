-- Regression: accesses to local upvalues of a closure freshly created by a
-- recorded FNEW resolve directly to the parent frame's SSA slot.
--
-- This both preserves mutation/sharing semantics (including when the closure
-- escapes to a table and is closed by UCLO) and lets an inlined non-escaping
-- closure drop its allocation entirely, so its loop trace must not contain a
-- CALLA to lj_func_newL_jit.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local function inline_capture(n)
  local s = 0
  for i = 1, n do
    local x = i
    local f = function(d)
      if d then x = x + d end
      return x
    end
    s = s + f(1) + f(2)
  end
  return s
end
-- sum((i+1)+(i+3), i=1..n) = n^2 + 5n
h.eq(inline_capture(10), 150, "inlined local-capture closed form")
h.eq(inline_capture(2000), 2000 * 2000 + 5 * 2000,
     "inlined local-capture loop result")
h.jit_consistent(inline_capture, "inlined local-capture closure", 2000)
h.assert_traced(function() inline_capture(2000) end,
  "inlined local-capture closure")

-- A closure that escapes every iteration must stay distinct and still observe
-- the inline mutation performed on its captured local before UCLO closes it.
local function mixed_capture(n)
  local keep = {}
  local acc = 0
  for i = 1, n do
    local x = i
    local f = function(d)
      if d then x = x + d end
      return x
    end
    keep[(i % 8) + 1] = f
    acc = acc + f(1)
  end
  local last = keep[(n % 8) + 1]
  return acc, last(0), last(10)
end
local acc, closed, later = mixed_capture(3000)
h.eq(acc, 3000 * 3001 / 2 + 3000, "mixed escaping/inlined loop sum")
h.eq(closed, 3001, "escaped closure closed with inline mutation")
h.eq(later, 3011, "escaped closure keeps its own closed upvalue")
h.jit_consistent(mixed_capture, "mixed escaping/inlined capture", 3000)

-- After UCLO closes a captured local, the closure must no longer be resolved
-- to the parent stack slot: later locals may reuse that slot. The closed
-- upvalue must keep its own value, independent of the reused slot.
local function post_uclo_trap(n)
  local s = 0
  for i = 1, n do
    local f
    do
      local x = i
      f = function(d)
        if d then x = x + d end
        return x
      end
    end
    local y = 1000 * i
    local v = f(5)
    if y ~= 1000 * i then return -1 end
    s = s + v * 1000000 + y
  end
  return s
end
local function post_uclo_expected(n)
  local tri = n * (n + 1) / 2
  return (tri + 5 * n) * 1000000 + 1000 * tri
end
h.eq(post_uclo_trap(10), post_uclo_expected(10), "post-UCLO closed upvalue")
h.eq(post_uclo_trap(3000), post_uclo_expected(3000),
     "post-UCLO closed upvalue loop result")
h.jit_consistent(post_uclo_trap, "post-UCLO closed upvalue", 3000)
h.assert_traced(function() post_uclo_trap(3000) end,
  "post-UCLO closed upvalue loop")

-- A closure returned from an inlined helper is also closed before the call;
-- calling it after the helper returns must not alias the caller's reused slot.
local function make_closure(v)
  local x = v
  return function(d)
    if d then x = x + d end
    return x
  end
end
local function post_return_trap(n)
  local s = 0
  for i = 1, n do
    local f = make_closure(i)
    local y = 777 * i
    s = s + f(5) * 1000000 + y
  end
  return s
end
local function post_return_expected(n)
  local tri = n * (n + 1) / 2
  return (tri + 5 * n) * 1000000 + 777 * tri
end
h.eq(post_return_trap(10), post_return_expected(10),
     "closure returned by helper")
h.eq(post_return_trap(3000), post_return_expected(3000),
     "closure returned by helper loop result")
h.jit_consistent(post_return_trap, "closure returned by helper", 3000)

local function load_vmdef()
  local exe = arg and arg[-1]
  local bindir = exe and exe:match("^(.*)[/\\]")
  local paths = { dir .. "/../../../src/jit/vmdef.lua" }
  if bindir then table.insert(paths, 1, bindir .. "/jit/vmdef.lua") end
  for _, path in ipairs(paths) do
    local chunk = loadfile(path)
    if chunk then
      local ok, vmdef = pcall(chunk)
      if ok and type(vmdef) == "table" and vmdef.irnames then
	return vmdef
      end
    end
  end
  return require("jit.vmdef")
end

local function trace_has_fnew_call()
  local ju = require("jit.util")
  local vmdef = load_vmdef()
  local irnames, ircall = vmdef.irnames, vmdef.ircall
  local fnew_call
  for i = 0, #ircall do
    if ircall[i] == "lj_func_newL_jit" then fnew_call = i break end
  end
  if not fnew_call then return true end  -- cannot inspect: be conservative
  for tr = 1, 64 do
    local info = ju.traceinfo(tr)
    if not info then break end
    for ins = 1, info.nins do
      local _, ot, _, op2 = ju.traceir(tr, ins)
      local name = irnames:sub(6 * (ot >> 8) + 1, 6 * (ot >> 8) + 6)
      if name == "CALLA " and op2 == fnew_call then
	return true
      end
    end
  end
  return false
end

require("jit").flush()
local function compact(n)
  local s = 0
  for i = 1, n do
    local x = i
    local f = function(d)
      if d then x = x + d end
      return x
    end
    s = s + f(1)
  end
  return s
end
for _ = 1, 20 do compact(2000) end
h.ok(h.trace_count() > 0, "compact closure loop recorded a trace")
h.ok(not trace_has_fnew_call(),
  "non-escaping inlined closure trace drops lj_func_newL_jit call")
