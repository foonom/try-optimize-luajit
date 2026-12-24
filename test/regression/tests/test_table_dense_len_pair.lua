-- Regression: paired dense-append growth, 8-wide density scans and refreshed
-- length hints. Covers the 8-TValue density threshold chunks across the
-- 2^k+1 array growth boundaries, mixed TValue lanes that must still count as
-- non-nil, exact/below-threshold growth decisions, and length hint updates
-- after hinted appends plus border revalidation around holes.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")
local tnew = require("table.new")
local tclear = require("table.clear")

local function count_pairs(t)
  local n = 0
  for _ in pairs(t) do n = n + 1 end
  return n
end

local function is_border(t, b)
  if b < 0 or b ~= math.floor(b) then return false end
  if b > 0 and t[b] == nil then return false end
  return t[b + 1] == nil
end

-- Non-nil double whose low 32 bits are all ones: the lane comparison must
-- not classify it as the all-ones nil TValue.
local lane_double = 2.1219957904712e-314
local tag = {name = "tag"}

local function mixed_value(i)
  local m = i % 8
  if m == 0 then return false
  elseif m == 1 then return lane_double
  elseif m == 2 then return tag
  elseif m == 3 then return "v" .. (i % 5)
  elseif m == 4 then return -1
  elseif m == 5 then return 0.5 * i
  elseif m == 6 then return true
  else return i
  end
end

-- Exact capacity thresholds that use the 8-wide dense scan: table.new(a, 0)
-- creates asize = a + 1, so appending key a + 1 triggers the density check
-- with need = a / 2 for a = 16, 32, 64, 128, 256.
for _, a in ipairs{16, 32, 64, 128, 256} do
  local need = a / 2

  local exact = tnew(a, 0)
  for i = 1, need do exact[i] = mixed_value(i) end
  exact[a + 1] = mixed_value(a + 1)
  h.eq(count_pairs(exact), need + 1, "exact threshold pair count " .. a)
  h.eq(exact[need], mixed_value(need), "exact threshold kept tail " .. a)
  h.eq(exact[a + 1], mixed_value(a + 1),
       "exact threshold kept append " .. a)
  for i = 1, need do
    h.eq(exact[i], mixed_value(i), "exact threshold kept value " .. a .. ":" .. i)
  end
  h.ok(is_border(exact, #exact), "exact threshold border " .. a)

  local below = tnew(a, 0)
  for i = 1, need - 1 do below[i] = mixed_value(i) end
  below[a + 1] = mixed_value(a + 1)
  h.eq(count_pairs(below), need, "below threshold pair count " .. a)
  h.eq(below[need], nil, "below threshold leaves hole " .. a)
  h.eq(below[a + 1], mixed_value(a + 1),
       "below threshold kept append " .. a)
  for i = 1, need - 1 do
    h.eq(below[i], mixed_value(i), "below threshold kept value " .. a .. ":" .. i)
  end
  h.ok(is_border(below, #below), "below threshold border " .. a)
end

-- Dense growth through all 8-wide chunk sizes with chunks that take both the
-- zero-mask fast count and the lane-table count (mixed values include -1 and
-- lane_double, whose 32-bit lanes can be all ones without being nil).
for _, n in ipairs{8,9,16,17,31,32,33,63,64,65,100,127,128,129,200,256,257,300} do
  local t = {}
  for i = 1, n do t[i] = mixed_value(i) end
  h.eq(#t, n, "mixed dense length " .. n)
  h.eq(count_pairs(t), n, "mixed dense pair count " .. n)
  h.eq(t[1], mixed_value(1), "mixed dense first " .. n)
  h.eq(t[n], mixed_value(n), "mixed dense last " .. n)
end

-- Clear and refill after growth boundaries still keeps mixed lanes intact.
do
  local t = {}
  for i = 1, 140 do t[i] = mixed_value(i) end
  tclear(t)
  for i = 1, 130 do t[i] = mixed_value(i + 3) end
  t[131] = lane_double
  h.eq(count_pairs(t), 131, "refill mixed pair count")
  h.eq(t[1], mixed_value(4), "refill mixed first")
  h.eq(t[130], mixed_value(133), "refill mixed last")
  h.eq(t[131], lane_double, "refill mixed appended lane double")
end

-- Hinted appends refresh the cached border; unhinted #t follows the border
-- forward/backward and after the last element is removed.
local function len_cycle(n)
  local t = {}
  for i = 1, n do t[#t + 1] = i end
  local a = #t
  t[n + 1] = n + 1
  local b = #t
  t[n + 1] = nil
  local c = #t
  t[n] = nil
  local d = #t
  t[n] = n
  local e = #t
  return a, b, c, d, e
end

local function len_cycle_str(n)
  return table.concat({len_cycle(n)}, ",")
end

for _, n in ipairs{1, 7, 8, 17, 32, 33, 64, 65, 129, 257, 300} do
  local want = table.concat({n, n + 1, n, n - 1, n}, ",")
  h.jit_consistent(len_cycle_str, "len hint cycle " .. n, n)
  h.eq(len_cycle_str(n), want, "len hint cycle exact " .. n)
end

-- The cached hint's successor is still validated when the hint slot itself
-- and its predecessor are nil; a real border at hint+1 must be used.
do
  local v = {}
  for i = 1, 10 do v[i] = i end
  h.eq(#v, 10, "hint setup length")
  v[11] = 11       -- lenhint still 10; border is now 11
  v[10] = nil
  v[9] = nil       -- hint 10 is nil, 9 is nil, 11/12 are non-nil/nil
  h.eq(#v, 11, "hint successor border")
  h.eq(#v, 11, "hint successor border stable")
  v[12] = 12
  h.eq(#v, 12, "hint successor forward")
  v[12] = nil
  h.eq(#v, 11, "hint successor backward")
end

-- Pre-sized colocated arrays and hash-bearing tables keep their fallback
-- layouts while length lookups stay valid borders.
do
  local lit = {10, 20, 30}
  for i = 4, 90 do lit[i] = i end
  h.eq(#lit, 90, "literal growth length")
  h.eq(lit[1] + lit[3] + lit[90], 10 + 30 + 90, "literal growth values")

  local mixed = {x = 1}
  for i = 1, 80 do mixed[i] = i end
  h.eq(#mixed, 80, "hash mixed growth length")
  mixed[80] = nil
  h.eq(#mixed, 79, "hash mixed shrink length")
  mixed[2] = nil
  h.ok(is_border(mixed, #mixed), "hash mixed hole border")
  local mh = mixed.x
  h.eq(mh, 1, "hash mixed string key kept")
end

h.done()
