-- Regression: recorded BC_UCLO emits frame-slot USTOREs before the
-- side-effecting lj_func_closeuv() call. DSE must not eliminate an earlier
-- USTORE across that call when a later scope reuses the same stack slot.
--
-- Two sibling `do` blocks that both create local-capturing closures execute
-- UCLO on the same frame slot each iteration. If the second scope's sync store
-- deletes the first before closeuv runs, the escaped closure keeps a stale
-- stack value. These cases pin exact closed values, JIT/interpreter parity,
-- repeated determinism, and a clean trace without aborts.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

-- Two sibling scopes: the first escapes a closure, the second captures another
-- local in a slot reused by the register allocator. Both execute UCLO with an
-- USTORE to the same frame-slot address, separated only by closeuv().
local function two_scopes(n)
  local t = {}
  local s = 0
  for i = 1, n do
    do
      local x = i
      t[i] = function() return x end
    end
    do
      local y = i * 1000
      local g = function() return y end
      s = s + g()
    end
  end
  local r = 0
  for i = 1, n do r = r + t[i]() end
  return r, s
end

-- Same slot-reuse hazard with mutation inside each scope: both closures are
-- closed with their current SSA values and later called after the loop.
local function scopes_mutate(n)
  local t = {}
  local acc = 0
  for i = 1, n do
    do
      local x = i
      local f = function(d)
        if d then x = x + d end
        return x
      end
      t[i] = f
      acc = acc + f(1)
    end
    do
      local y = i * 10
      local g = function(d)
        if d then y = y + d end
        return y
      end
      acc = acc + g(2)
    end
  end
  local r = 0
  for i = 1, n do r = r + t[i](3) end
  return acc, r
end

-- A closure stored in an outer local and another stored directly in a table
-- exercise both closure-use patterns while the first local slot is reused.
local function nested_scopes(n)
  local keep_a, keep_b = {}, {}
  local sum = 0
  for i = 1, n do
    local a
    do
      local x = i
      a = function(d)
        if d then x = x + d end
        return x
      end
      keep_a[i] = a
    end
    do
      local y = i * 7 + 1
      local b = function(d)
        if d then y = y + d end
        return y
      end
      keep_b[i] = b
    end
    sum = sum + a(1) + keep_b[i](0)
  end
  local ra, rb = 0, 0
  for i = 1, n do
    ra = ra + keep_a[i](0)
    rb = rb + keep_b[i](0)
  end
  return sum, ra, rb
end

local n = 200
local tri = n * (n + 1) / 2

local r, s = two_scopes(n)
h.eq(r, tri, "two-scope first closure values")
h.eq(s, tri * 1000, "two-scope second closure values")
h.jit_consistent(two_scopes, "two-scope UCLO DSE", n)

local acc, closed = scopes_mutate(n)
h.eq(acc, 11 * tri + 3 * n, "two-scope mutation accumulator")
h.eq(closed, tri + 4 * n, "two-scope mutation closed result")
h.jit_consistent(scopes_mutate, "two-scope mutated UCLO DSE", n)

local sum, ra, rb = nested_scopes(n)
h.eq(sum, 8 * tri + 2 * n, "nested scopes accumulator")
h.eq(ra, tri + n, "nested scopes first closure values")
h.eq(rb, 7 * tri + n, "nested scopes second closure values")
h.jit_consistent(nested_scopes, "nested-scope UCLO DSE", n)

-- Repeated post-JIT calls must stay deterministic and exact.
for _ = 1, 30 do
  local rr, ss = two_scopes(n)
  h.eq(rr, tri, "repeated two-scope first value")
  h.eq(ss, tri * 1000, "repeated two-scope second value")
end

-- The hot loop must compile without aborting its trace recording.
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
  local t = {}
  local s = 0
  for i = 1, n do
    do
      local x = i
      t[i] = function() return x end
    end
    do
      local y = i * 3
      local g = function() return y end
      s = s + g()
    end
  end
  local r = 0
  for i = 1, n do r = r + t[i]() end
  return r, s
end
if jit.status() then
  jit.flush()
  jit.attach(on_trace, "trace")
  local pr, ps = probe(2000)
  jit.attach(on_trace)
  h.eq(pr, 2000 * 2001 / 2, "probe first closure values")
  h.eq(ps, 3 * 2000 * 2001 / 2, "probe second closure values")
  h.eq(aborts, 0, "UCLO DSE probe records without aborts")
  h.ok(starts >= 1, "UCLO DSE probe records a trace")
  h.ok(stops >= 1, "UCLO DSE probe compiles a trace")
else
  local pr, ps = probe(200)
  h.eq(pr, 200 * 201 / 2, "probe first closure values")
  h.eq(ps, 3 * 200 * 201 / 2, "probe second closure values")
end

h.done()
