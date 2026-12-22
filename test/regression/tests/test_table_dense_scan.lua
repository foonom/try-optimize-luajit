-- Regression: dense-growth density scan and wide nil fill in
-- tab_setint_grow(). Mixed TValue lanes (booleans and a denormal double whose
-- low 32 bits are all ones), holes near the growth threshold, colocated
-- separation copies and refills must keep exact contents and entry counts.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")
local tnew = require("table.new")
local tclear = require("table.clear")

local function count_pairs(t)
  local n = 0
  for _ in pairs(t) do n = n + 1 end
  return n
end

-- A non-nil double with low 32 bits 0xffffffff: the lane test must not treat
-- it as a nil TValue (which needs all 64 bits set).
local lane_double = 2.1219957904712e-314
local tag = {name = "tag"}

-- Dense growth with mixed primitive/GC values across SSE chunk boundaries.
do
  local vals = {false, true, lane_double, tag, "str", 0, -1.5}
  local t = {}
  local bad = 0
  for i = 1, 130 do
    local v = vals[(i - 1) % #vals + 1]
    t[i] = v
    if t[i] ~= v then bad = bad + 1 end
  end
  h.eq(bad, 0, "mixed dense append keeps every value")
  h.eq(#t, 130, "mixed dense append length")
  h.eq(count_pairs(t), 130, "mixed dense append pair count")
  h.eq(t[1], false, "false value preserved")
  h.eq(t[2], true, "true value preserved")
  h.eq(t[3], lane_double, "denormal lane double preserved")
  h.eq(t[4], tag, "table reference preserved")
  h.eq(t[130], vals[(129 % #vals) + 1], "last mixed value preserved")
end

-- Holey and pre-sized tables around the density threshold.
do
  local function fill_holes(asize, live)
    local t = tnew(asize, 0)
    for i = 1, asize do t[i] = i end
    for i = 1, asize do
      if i > live then t[i] = nil end
    end
    return t
  end
  -- asize 32 has need 16: exactly 16 live entries accepts the fast path.
  local exact = fill_holes(32, 16)
  exact[33] = false
  h.eq(exact[1], 1, "threshold exact first value")
  h.eq(exact[16], 16, "threshold exact last live value")
  h.eq(exact[17], nil, "threshold exact hole remains nil")
  h.eq(exact[33], false, "threshold exact appended false")
  h.eq(count_pairs(exact), 17, "threshold exact pair count")

  -- 15 live entries fail the density test and use the rehash fallback.
  local below = fill_holes(32, 15)
  below[33] = true
  h.eq(below[15], 15, "below threshold last live value")
  h.eq(below[16], nil, "below threshold hole remains nil")
  h.eq(below[33], true, "below threshold appended true")
  h.eq(count_pairs(below), 16, "below threshold pair count")

  -- Holes inside an SSE chunk plus boolean lanes.
  local holes = {}
  for i = 1, 24 do
    if i % 2 == 0 then holes[i] = false else holes[i] = true end
  end
  for i = 1, 24, 3 do holes[i] = nil end
  holes[25] = lane_double
  local live = 0
  for i = 1, 25 do if holes[i] ~= nil then live = live + 1 end end
  h.eq(count_pairs(holes), live, "boolean/hole mix pair count")
  h.eq(holes[24], false, "boolean/hole mix keeps false")
  h.eq(holes[25], lane_double, "boolean/hole mix appended double")
  h.eq(holes[1], nil, "boolean/hole mix hole stays nil")
end

-- Colocated array separation copies mixed values, then fills the new tail nil.
do
  local lit = {false, true, lane_double, tag, "s"}
  for i = 6, 15 do lit[i] = i * 2 end
  lit[20] = nil  -- create a hole past the colocated tail
  for i = 16, 19 do lit[i] = i end
  h.eq(lit[1], false, "colocated copy preserves false")
  h.eq(lit[2], true, "colocated copy preserves true")
  h.eq(lit[3], lane_double, "colocated copy preserves lane double")
  h.eq(lit[4], tag, "colocated copy preserves table reference")
  h.eq(lit[5], "s", "colocated copy preserves string")
  h.eq(lit[19], 19, "colocated copy preserves last appended value")
  h.eq(lit[20] == nil, true, "new tail remains nil")
  h.eq(count_pairs(lit), 19, "colocated copy pair count")

  local pre = tnew(8, 0)
  for i = 1, 8 do
    if i % 2 == 1 then pre[i] = false else pre[i] = true end
  end
  pre[9] = lane_double
  pre[10] = "tail"
  h.eq(pre[1], false, "pre-sized separation first value")
  h.eq(pre[8], true, "pre-sized separation last old value")
  h.eq(pre[9], lane_double, "pre-sized separation appended double")
  h.eq(pre[10], "tail", "pre-sized separation appended string")
  h.eq(count_pairs(pre), 10, "pre-sized separation pair count")
end

-- Clear/refill and JIT/interpreter parity on the wide-fill growth path.
do
  local u = {}
  for i = 1, 80 do u[i] = (i % 2 == 0) and lane_double or i end
  tclear(u)
  for i = 1, 70 do u[i] = (i % 3 == 0) and true or false end
  u[71] = lane_double
  local live = 0
  for i = 1, 71 do if u[i] ~= nil then live = live + 1 end end
  h.eq(live, 71, "refill leaves no non-nil gaps")
  h.eq(u[3], true, "refill keeps true")
  h.eq(u[71], lane_double, "refill appended value")

  local function dense_mixed(n)
    local t = {}
    local c = 0
    for i = 1, n do
      local v
      if i % 4 == 0 then v = false
      elseif i % 4 == 1 then v = lane_double
      else v = i end
      t[i] = v
      c = c + (t[i] ~= nil and 1 or 0)
    end
    t[n + 1] = true
    return c + (t[n + 1] and 1 or 0), #t, t[n], t[1]
  end
  h.jit_consistent(dense_mixed, "dense mixed scan", 150)
  local c, len, last, first = dense_mixed(150)
  h.eq(c, 151, "dense mixed count closed form")
  h.eq(len, 151, "dense mixed length closed form")
  h.eq(last, 150, "dense mixed last value closed form")
  h.eq(first, lane_double, "dense mixed first value closed form")
end

h.done()
