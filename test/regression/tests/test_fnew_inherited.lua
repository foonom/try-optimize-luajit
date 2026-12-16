-- Regression: BC_FNEW with inherited upvalues must record when all captured
-- upvalues come from the enclosing closure. The child must share the parent's
-- GCupval objects, so open/closed state, identity and mutations stay visible
-- across loop-created closures, sibling closures and a full GC cycle.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local function build(n)
  local state = 0
  local function make()
    local t = {}
    for i = 1, n do
      t[i] = function(delta)
        if delta then state = state + delta end
        return state
      end
    end
    return t
  end
  return make(), function(delta)
    state = state + delta
    return state
  end
end

local function inherited_results(n)
  local t, mutate = build(n)
  collectgarbage("collect")
  local a = t[1]()          -- initial closed value
  local b = t[n](5)         -- child writes the shared inherited upvalue
  local c = mutate(2)       -- parent-side closure sees the child write
  local d = t[1]()          -- earlier loop closure sees the same value
  local e = mutate(3)       -- parent-side write
  local f = t[n]()          -- loop closure sees it again
  local distinct = (t[1] ~= t[n]) and 1 or 0
  t = nil
  collectgarbage("collect")
  local g = mutate(1)       -- surviving parent closure still owns the upvalue
  return a, b, c, d, e, f, distinct, g
end

local a, b, c, d, e, f, distinct, g = inherited_results(3000)
h.eq(a, 0, "inherited upvalue initial value")
h.eq(b, 5, "child closure mutates inherited upvalue")
h.eq(c, 7, "parent closure sees child mutation")
h.eq(d, 7, "earlier loop closure shares inherited upvalue")
h.eq(e, 10, "parent closure mutates inherited upvalue")
h.eq(f, 10, "later loop closure sees parent mutation")
h.eq(distinct, 1, "loop-created closures are distinct functions")
h.eq(g, 11, "shared upvalue survives collection")
h.jit_consistent(inherited_results, "inherited upvalue FNEW", 3000)
h.assert_traced(function() inherited_results(3000) end,
  "inherited upvalue FNEW")

-- The loop must record without the old NYI: bytecode FNEW aborts (and thus
-- without blacklisting the closure prototype).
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
local function abort_probe(n)
  local base = 17
  local function work(m)
    local s = 0
    for i = 1, m do
      local f = function(x) return x + base end
      s = s + f(i)
    end
    return s
  end
  return work(n)
end
jit.flush()
jit.attach(on_trace, "trace")
local probe_result = abort_probe(3000)
jit.attach(on_trace)
h.eq(probe_result, 3000 * 3001 / 2 + 17 * 3000, "inherited FNEW loop result")
h.eq(aborts, 0, "inherited FNEW loop records without aborts")
h.eq(starts, 1, "inherited FNEW loop records one trace")
h.eq(stops, 1, "inherited FNEW loop trace compiles")

-- Multiple inherited upvalues must keep their slot mapping and sharing.
local function multi(n)
  local first, second = 10, 100
  local function maker()
    local t = {}
    for i = 1, n do
      t[i] = function(da, db)
        local old = second
        if da then first = first + da end
        if db then second = second + db end
        return first, old
      end
    end
    return t
  end
  local t = maker()
  local x1, x2 = t[1](1, 2)
  local y1, y2 = t[n](3, 0)
  return x1, x2, y1, y2, (t[1] ~= t[n]) and 1 or 0
end

local x1, x2, y1, y2, md = multi(3000)
h.eq(x1, 11, "first inherited upvalue updated")
h.eq(x2, 100, "second inherited upvalue initial snapshot")
h.eq(y1, 14, "multiple inherited upvalues accumulate")
h.eq(y2, 102, "second inherited upvalue mutated by earlier closure")
h.eq(md, 1, "multi-upvalue closures are distinct")
h.jit_consistent(multi, "multiple inherited upvalues", 3000)
