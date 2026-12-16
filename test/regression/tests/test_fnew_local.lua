-- Regression: BC_FNEW closures capturing locals of the running frame, plus
-- BC_UCLO closing those open upvalues with the current recorded values.
--
-- The FNEW runtime helper links PROTO_UV_LOCAL captures to the trace frame's
-- stack slots via func_finduv() (sharing open upvalues per slot), and UCLO
-- syncs modified SSA slots to the Lua stack before calling lj_func_closeuv().
-- Escaping loop closures must therefore see per-iteration values, sibling
-- closures must share mutation, and early returns must close the right slots.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

-- Per-iteration local captures escape in a table and survive GC.
local function loop_capture(n)
  local acc = 0
  local keep = {}
  for i = 1, n do
    local x = i * 2
    local f = function(d)
      if d then x = x + d end
      return x
    end
    acc = acc + f(1)       -- x becomes 2*i + 1
    keep[i] = f
  end
  local a = keep[1](3)     -- first closure has its own closed upvalue
  local b = keep[n](0)     -- last closure did not alias the first
  collectgarbage("collect")
  local c = keep[1]()
  local d = keep[n](-1)
  return acc, a, b, c, d, #keep
end

local acc, a, b, c, d, len = loop_capture(3000)
h.eq(acc, 3000 * 3000 + 2 * 3000, "per-iteration captured local accumulator")
h.eq(a, 6, "escaped first loop closure mutates its own upvalue")
h.eq(b, 6001, "escaped last loop closure sees its iteration value")
h.eq(c, 6, "escaped closure survives GC with updated value")
h.eq(d, 6000, "last closure mutation after GC")
h.eq(len, 3000, "all loop closures escaped")
h.jit_consistent(loop_capture, "local-capture loop closures", 3000)

-- Two closures created in the same iteration share one upvalue.
local function sibling_capture(n)
  local sum = 0
  local last_a, last_b
  for i = 1, n do
    local x = i
    local a = function(d)
      if d then x = x + d end
      return x
    end
    local b = function() return x end
    sum = sum + a(1) + b()
    last_a, last_b = a, b
  end
  return sum, last_a(5), last_b(), last_a(0), last_b()
end

local s, p, q, r, t = sibling_capture(3000)
h.eq(s, 3000 * 3000 + 3 * 3000, "sibling closures share captured local")
h.eq(p, 3006, "sibling writer mutates shared upvalue")
h.eq(q, 3006, "sibling reader sees writer mutation")
h.eq(r, 3006, "zero-delta writer keeps shared value")
h.eq(t, 3006, "sibling reader after GC-visible escape")
h.jit_consistent(sibling_capture, "sibling local captures", 3000)

-- Early return executes UCLO at the return level; the captured local must be
-- synced before closing, including a pre-loop upvalue and the loop-body one.
local escaped
local function early_capture(n, early)
  local pre = 12345
  local keep = function() return pre end
  local sum = 0
  for i = 1, n do
    local x = i * 5
    local f = function(d)
      if d then x = x + d end
      return x
    end
    escaped = f
    sum = sum + f(1)
    if early and i == 1000 then
      return sum, i, keep
    end
  end
  return sum, 0, keep
end

local function early_case(early)
  local s, idx, keep = early_capture(1500, early)
  local f = escaped
  collectgarbage("collect")
  local closed = f(3)
  local prefix = keep()
  return s, idx, prefix, closed, f(0)
end

local s1, i1, k1, f1, f2 = early_case(true)
h.eq(i1, 1000, "early return index")
h.eq(s1, 5 * (1000 * 1001 / 2) + 1000, "early return accumulator")
h.eq(k1, 12345, "pre-loop upvalue survives return UCLO")
h.eq(f1, 5004, "return UCLO synced current loop local before closing")
h.eq(f2, 5004, "closed loop upvalue stays stable")
h.jit_consistent(early_case, "early return with captured locals", true)

local s2, i2, k2, f3, f4 = early_case(false)
h.eq(i2, 0, "normal return index")
h.eq(k2, 12345, "pre-loop upvalue survives normal return UCLO")
h.eq(f3, 7504, "normal return closes the last iteration upvalue")
h.eq(f4, 7504, "normal return closed value stable")
h.jit_consistent(early_case, "normal return with captured locals", false)

-- A C callback observing and mutating captured locals must see the values
-- even when the closure was created inside the traced frame.
local function c_callback(n)
  local count = 0
  local last = 0
  local out = string.gsub(string.rep("a", n), "a", function()
    count = count + 1
    last = count
    return "b"
  end)
  return #out, count, last
end
local olen, oc, ol = c_callback(100)
h.eq(olen, 100, "C callback result length")
h.eq(oc, 100, "C callback call count")
h.eq(ol, 100, "C callback mutation visible after call")
h.jit_consistent(c_callback, "C callback with local captures", 100)

-- The hot loop must record a trace with local captures and no FNEW/UCLO abort.
local jit = require("jit")
local aborts, starts, stops = 0, 0, 0
local function on_trace(what)
  if what == "abort" then
    aborts = aborts + 1
  elseif what == "start" then
    starts = starts + 1
  elseif what == "stop" then
    stops = stops + 1
  end
end
local function probe(n)
  local sum = 0
  for i = 1, n do
    local x = i
    local f = function(d)
      if d then x = x + d end
      return x
    end
    sum = sum + f()
  end
  return sum
end

jit.flush()
jit.attach(on_trace, "trace")
local p1 = probe(3000)
jit.attach(on_trace)
h.eq(p1, 3000 * 3001 / 2, "probe loop sum")
h.eq(aborts, 0, "local-capture FNEW/UCLO loop records without aborts")
h.ok(starts >= 1, "local-capture loop records a trace")
h.ok(stops >= 1, "local-capture loop trace compiles")
