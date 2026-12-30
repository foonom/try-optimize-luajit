-- Regression: direct dense-integer array growth in lj_tab_setinth(),
-- lj_tab_set() and lj_tab_newkey(). Sequential integer appends on an
-- array-only table must match the bestasize() shape/sizing (same #t and
-- iteration count), while sparse, hash-bearing, colocated, cleared and
-- negative/fractional-key tables keep their fallback behavior.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")
local tnew = require("table.new")
local tclear = require("table.clear")

local function count_pairs(t)
  local n = 0
  for _ in pairs(t) do n = n + 1 end
  return n
end

-- Dense 1-based appends across the 2^k+1 growth boundaries.
do
  local bad, total = 0, 0
  for _, n in ipairs{0,1,2,3,4,5,6,7,8,9,10,15,16,17,31,32,33,63,64,65,
                     100,127,128,129,255,256,257,1000} do
    local t = {}
    for i = 1, n do t[i] = i * 3 end
    if #t ~= n then bad = bad + 1 end
    if count_pairs(t) ~= n then bad = bad + 1 end
    if n > 0 then
      if t[1] ~= 3 or t[n] ~= n * 3 then bad = bad + 1 end
    end
    t[n + 1] = -n
    if #t ~= n + 1 or t[n + 1] ~= -n then bad = bad + 1 end
    if count_pairs(t) ~= n + 1 then bad = bad + 1 end
    total = total + n + 1
  end
  h.eq(bad, 0, "dense 1-based growth keeps values, length and entry count")
  h.eq(total, 2671, "dense 1-based total entry count")
end

-- Dense 0-based appends (index 0 is an array slot, length still borders at n-1).
do
  local t = {}
  for i = 0, 199 do t[i] = i + 1 end
  h.eq(t[0], 1, "zero-based dense append keeps t[0]")
  h.eq(t[199], 200, "zero-based dense append keeps t[199]")
  h.eq(#t, 199, "zero-based dense append length")
  h.eq(count_pairs(t), 200, "zero-based dense append entry count")
end

-- Pre-sized tables (colocated and regular arrays) and literal templates.
do
  local t = tnew(8, 0)
  for i = 1, 8 do t[i] = i end
  t[9] = 9
  t[10] = 10
  for i = 11, 40 do t[i] = i end
  h.eq(#t, 40, "pre-sized colocated table grows densely")
  h.eq(t[40], 40, "pre-sized table keeps appended value")

  local u = tnew(100, 0)
  for i = 1, 100 do u[i] = i end
  u[101] = 101
  h.eq(#u, 101, "pre-sized regular table grows densely")

  local lit = {10, 20, 30}
  for i = 4, 80 do lit[i] = i end
  h.eq(#lit, 80, "literal colocated array grows densely")
  h.eq(lit[1] + lit[3] + lit[80], 10 + 30 + 80,
       "literal array values survive separation")
end

-- Sparse and holey fallbacks must not force array growth.
do
  local s = {}
  s[3] = 30
  h.eq(s[3], 30, "sparse first key value")
  h.eq(#s, 0, "sparse first key stays out of array border")
  h.eq(count_pairs(s), 1, "sparse first key entry count")
  s[4] = 40
  h.eq(s[3] + s[4], 70, "sparse keys keep values")

  local hole = {}
  for i = 1, 8 do hole[i] = i end
  hole[3] = nil
  hole[5] = nil
  hole[9] = 9
  h.eq(hole[9], 9, "holey append keeps new value")
  h.eq(hole[1] + hole[2] + hole[4] + hole[8], 15, "holey values intact")
  h.eq(hole[3] == nil and hole[5] == nil, true, "holes remain nil")
  h.eq(count_pairs(hole), 7, "holey table entry count")
end

-- Hash-bearing tables use the existing hash fallback.
do
  local t = {a = 1}
  for i = 1, 60 do t[i] = i end
  h.eq(#t, 60, "array append with existing string key length")
  h.eq(t.a, 1, "existing string key preserved")
  h.eq(t[60], 60, "array append with existing string key value")
  h.eq(count_pairs(t), 61, "mixed table entry count")
end

-- Clear/delete and refill; negative and fractional keys.
do
  local t = {}
  for i = 1, 100 do t[i] = i end
  for i = 1, 100 do t[i] = nil end
  for i = 1, 50 do t[i] = i * 2 end
  h.eq(#t, 50, "refill after deletion length")
  h.eq(t[50], 100, "refill after deletion value")

  local u = {}
  for i = 1, 20 do u[i] = i end
  tclear(u)
  for i = 1, 30 do u[i] = i end
  h.eq(#u, 30, "refill after table.clear length")

  local v = {}
  for i = 1, 10 do v[i] = i end
  v[-1] = "neg"
  v[1.5] = "frac"
  h.eq(v[-1], "neg", "negative integer key")
  h.eq(v[1.5], "frac", "fractional key")
  h.eq(v[10], 10, "dense values survive hash keys")
end

-- JIT and interpreter parity for dense fills and appends.
local function fill_read(n, extra)
  local t = {}
  local s = 0
  for i = 1, n do t[i] = i + extra end
  for i = 1, n do s = s + t[i] end
  t[n + 1] = extra
  return s + t[n + 1] + #t
end
h.jit_consistent(fill_read, "dense growth", 1000, 7)
h.jit_consistent(fill_read, "dense growth small", 17, 3)
h.eq(fill_read(1000, 7), 1000 * 1001 / 2 + 1000 * 7 + 7 + 1001,
     "dense growth closed form")

h.done()
