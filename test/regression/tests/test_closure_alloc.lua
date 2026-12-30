-- Regression: lean Lua-closure allocation in lj_func_newL_gc()/func_newL()
-- must preserve upvalue-free, single-local, single-inherited, multi-upvalue
-- and empty-upvalue closure semantics, upvalue sharing, GC traversal after
-- root linking, and interpreter/JIT parity.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

-- Upvalue-free closure: takes the nuv == 0 allocation path.
local function make_free()
  return function(x) return x * 3 + 1 end
end

local function alloc_free(n)
  local s = 0
  for i = 1, n do
    local f = make_free()
    s = s + f(i)
  end
  return s
end

local function expected_free(n)
  local s = 0
  for i = 1, n do s = s + i * 3 + 1 end
  return s
end

h.ok(make_free() ~= make_free(), "each upvalue-free creation is a fresh closure")
h.eq(make_free()(7), 22, "upvalue-free closure returns the right value")
h.eq(alloc_free(200), expected_free(200), "upvalue-free allocation loop sum")
h.jit_consistent(alloc_free, "upvalue-free allocation", 200)

-- Single inherited upvalue: the inner closure inherits the parent's upvalue
-- object, so mutations are visible through sibling closures.
local function make_inherit(a)
  local function mid()
    local function read() return a end
    local function bump(d) a = a + d; return a end
    local function leaf(x) return a + x end
    return read, bump, leaf
  end
  return mid
end

-- Single local upvalue: closures created in the same frame share one open
-- upvalue, which is closed when the creator returns.
local function make_local(v)
  local z = v
  local function read() return z end
  local function bump(d) z = z + d; return z end
  return read, bump
end

-- Mixed inherited and local upvalues (nuv > 1 loop path). `base` is inherited
-- and shared by every mid() call; `localv` is local to each mid() call.
local function make_multi(a, b)
  local base = a
  local function mid(c)
    local localv = c * 2
    local function step(d)
      base = base + b
      localv = localv + d
      return base + localv
    end
    local function peek() return base + localv end
    return step, peek
  end
  return mid
end

do
  local mid = make_inherit(10)
  local read, bump, leaf = mid()
  h.eq(read(), 10, "inherited upvalue initial read")
  h.eq(leaf(5), 15, "inherited upvalue read in second closure")
  h.eq(bump(7), 17, "inherited upvalue mutation")
  h.eq(read(), 17, "sibling inherited closure sees mutation")
  h.eq(leaf(3), 20, "second inherited closure sees mutation")
  h.jit_consistent(function(n)
    local m = make_inherit(n)
    local r, b = m()
    local before = r()
    local after = b(4)
    return before, after, r()
  end, "inherited upvalue", 13)
end

do
  local read, bump = make_local(20)
  h.eq(read(), 20, "local upvalue initial read")
  h.eq(bump(5), 25, "local upvalue mutation")
  h.eq(read(), 25, "sibling local closure sees mutation")
  h.jit_consistent(function(n)
    local r, b = make_local(n)
    local before = r()
    local after = b(6)
    return before, after, r()
  end, "local upvalue", 21)
end

do
  local mid = make_multi(10, 2)
  local step1, peek1 = mid(3)   -- localv = 6
  local step2, peek2 = mid(5)   -- localv = 10
  h.eq(peek1(), 16, "multi closure initial value 1")
  h.eq(peek2(), 20, "multi closure initial value 2")
  h.eq(step1(1), 19, "multi closure steps inherited+local upvalues")
  h.eq(peek2(), 22, "second multi closure sees shared inherited upvalue only")
  h.eq(step2(4), 28, "second multi closure steps its own local upvalue")
  h.eq(peek1(), 21, "first multi closure keeps its own local upvalue")
  h.jit_consistent(function(n)
    local m = make_multi(100, 3)
    local s1, p1 = m(2)
    local s2, p2 = m(4)
    local a, b = p1(), p2()
    local c = s1(1)
    local d = p2()
    local e = s2(2)
    return n, a, b, c, d, e, p1(), p2()
  end, "multi-upvalue closure", 9)
end

-- GC/root-link/white-mark parity: create closures under incremental GC steps,
-- retain a batch across a full collection, and ensure all still compute.
do
  local function gc_churn(n)
    local bad = 0
    local kept = {}
    for i = 1, n do
      local f = make_free()
      if f(i) ~= i * 3 + 1 then bad = bad + 1 end
      local lr, lb = make_local(i)
      if lr() ~= i or lb(2) ~= i + 2 or lr() ~= i + 2 then bad = bad + 1 end
      local mid = make_inherit(i)
      local ir, ib, il = mid()
      if ir() ~= i or il(1) ~= i + 1 then bad = bad + 1 end
      if ib(3) ~= i + 3 or ir() ~= i + 3 then bad = bad + 1 end
      if i % 7 == 0 then kept[#kept + 1] = f end
      if i % 19 == 0 then collectgarbage("step", 1) end
    end
    collectgarbage("collect")
    for i = 1, #kept do
      local want = (i * 7) * 3 + 1
      if kept[i](i * 7) ~= want then bad = bad + 1 end
    end
    return bad
  end
  h.eq(gc_churn(120), 0, "closure allocation stays valid across GC steps")
  h.eq(gc_churn(120), 0, "repeat GC churn stays deterministic")
end

-- Loaded closures with empty upvalues use func_newL() through
-- lj_func_newL_empty(); setting the loaded upvalue must still work.
do
  local function make_counted(fallback)
    local x = fallback
    return function(y) x = x + y; return x end
  end
  local f = make_counted(5)
  h.eq(f(3), 8, "original upvalue closure works")
  local loaded = loadstring(string.dump(f))
  h.eq(type(loaded), "function", "dumped function reloads")
  debug.setupvalue(loaded, 1, 100)
  h.eq(loaded(7), 107, "reloaded closure uses its empty upvalue")
  h.eq(loaded(1), 108, "reloaded closure mutates its upvalue")
end

h.done()
