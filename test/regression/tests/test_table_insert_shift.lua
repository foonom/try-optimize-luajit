-- Regression: table.insert(t, pos, v) shifts a dense array tail in bulk when
-- the destination range fits the array part. The bulk path must preserve the
-- order of all elements (including holes), leave t[0] and hash-part keys
-- alone, keep the GC barrier on the inserted value, and leave fallback cases
-- (no spare array slot, zero/negative/out-of-range positions, hash tables)
-- with their exact existing behavior.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")
local tnew = require("table.new")

local function snapshot(t, lo, hi)
  local out = {}
  for i = lo, hi do out[#out + 1] = tostring(t[i]) end
  return table.concat(out, ",")
end

-- Model the insertion with plain descending assignments on a Lua table whose
-- array part is private to this test (never table.insert itself).
local function shift_model(t, hi, pos, val)
  for i = hi + 1, pos + 1, -1 do t[i] = t[i - 1] end
  t[pos] = val
end

-- Dense array with spare capacity: every position from the front through the
-- tail takes the bulk shift path.
do
  local t, m = {}, {}
  for i = 1, 40 do t[i] = i * 10; m[i] = i * 10 end
  local positions = {1, 40, 2, 39, 21, 22, 5, 36, 1, 1, 41}
  local bad = 0
  for step = 1, #positions do
    local pos = positions[step]
    local length = 40 + step - 1
    local val = "v" .. step
    table.insert(t, pos, val)
    shift_model(m, length, pos, val)
    if snapshot(t, 1, length + 1) ~= snapshot(m, 1, length + 1) then
      bad = bad + 1
    end
    if #t ~= length + 1 then bad = bad + 1 end
  end
  h.eq(bad, 0, "dense interior inserts match the descending-shift model")

  local ok = true
  for i = 1, #t do
    if t[i] ~= m[i] then ok = false end
  end
  h.eq(ok, true, "all dense elements survive after repeated interior inserts")
  h.eq(t[1], "v10", "front-most inserted value stays first")
  h.eq(t[2], "v9", "previous head insert shifts by one")
  h.eq(t[41], "v11", "later middle insert lands at its position")
end

-- Pre-sized array with guaranteed spare capacity, many single-step shifts.
do
  local t = tnew(128, 0)
  local m = {}
  for i = 1, 32 do t[i] = i; m[i] = i end
  table.insert(t, 1, "head")
  shift_model(m, 32, 1, "head")
  table.insert(t, 33, "mid")
  shift_model(m, 33, 33, "mid")
  table.insert(t, 2, "second")
  shift_model(m, 34, 2, "second")
  local ok = #t == 35 and t[1] == "head" and t[2] == "second" and
             t[3] == 1 and t[34] == "mid" and t[35] == 32
  for i = 1, 35 do
    if t[i] ~= m[i] then ok = false end
  end
  h.eq(ok, true, "pre-sized dense table shifts at head, middle and tail")
end

-- Table without spare array capacity takes the existing per-element fallback
-- (and may resize) but must produce identical contents.
do
  local t = {}
  for i = 1, 32 do t[i] = i end
  table.insert(t, 1, 0)
  local ok = #t == 33 and t[1] == 0 and t[2] == 1 and t[33] == 32
  table.insert(t, 17, "x")
  ok = ok and #t == 34 and t[17] == "x" and t[18] == 16 and t[34] == 32
  for i = 1, 34 do
    local want = i
    if i == 1 then want = 0 elseif i == 17 then want = "x"
    elseif i >= 2 and i <= 16 then want = i - 1
    elseif i > 17 then want = i - 2 end
    if t[i] ~= want then ok = false end
  end
  h.eq(ok, true, "full array insert falls back and preserves values")
end

-- Holes inside the reported border are shifted just like non-nil values.
do
  local t = {1, 2, nil, 4, nil, 6}
  local b = #t
  local before = {}
  for i = 1, b do before[i] = t[i] end
  table.insert(t, 2, "ins")
  h.ok(b >= 3, "holey table reports a border past the first hole")
  h.eq(t[1], 1, "holey shift keeps element before position")
  h.eq(t[2], "ins", "holey shift writes inserted value")
  local ok = true
  for i = 2, b do
    if t[i + 1] ~= before[i] then ok = false end
  end
  h.eq(ok, true, "holey shift moves every element and hole right by one")
  h.eq(t[3], 2, "holey shift moves non-nil element at position")
  h.eq(t[4], nil, "holey shift preserves the hole in the array tail")
end

-- Hash-part keys (string, out-of-range integer, negative) and array slot 0
-- are untouched by the bulk array shift.
do
  local t = {10, 20, 30}
  t[0] = "zero"
  t.x = "hash"
  t[100] = "hundred"
  t[-4] = "neg"
  table.insert(t, 2, "mid")
  local ok = t[0] == "zero" and t.x == "hash" and t[100] == "hundred" and
             t[-4] == "neg" and t[1] == 10 and t[2] == "mid" and
             t[3] == 20 and t[4] == 30 and #t == 4
  h.eq(ok, true, "hash keys and t[0] survive a dense interior insert")
  table.insert(t, 1, "first")
  ok = t[0] == "zero" and t.x == "hash" and t[100] == "hundred" and
       t[-4] == "neg" and t[1] == "first" and t[2] == 10 and
       t[3] == "mid" and t[4] == 20 and t[5] == 30
  h.eq(ok, true, "repeated insert preserves hash keys and t[0]")
end

-- Out-of-range and non-positive positions must keep the pre-existing
-- fallback behavior instead of taking the bulk shift.
do
  local a = {10, 20, 30}
  table.insert(a, 0, "zero")
  h.eq(snapshot(a, 0, 4), "zero,nil,10,20,30", "position 0 fallback")
  local b = {10, 20, 30}
  table.insert(b, 5, "far")
  h.eq(snapshot(b, 1, 5), "10,20,30,nil,far", "position len+2 fallback")
  local c = {10, 20, 30}
  table.insert(c, -1, "neg")
  h.eq(c[-1], "neg", "negative position stores hash key")
  h.eq(snapshot(c, 0, 4), "nil,nil,10,20,30", "negative position fallback")
end

-- The inserted value must stay reachable across incremental GC steps (the
-- bulk move must not skip the write barrier on the new slot).
do
  local keep = {}
  local bad = 0
  for r = 1, 40 do
    local t = {}
    for i = 1, 80 do t[i] = "item" .. i end
    t.tag = "tag" .. r
    keep[r] = t
    collectgarbage("step", 1)
    local val = {r}
    table.insert(t, 3 + (r % 60), val)
    collectgarbage("step", 1)
    if t[3 + (r % 60)] ~= val then bad = bad + 1 end
  end
  collectgarbage("collect")
  for r = 1, 40 do
    local t = keep[r]
    if t.tag ~= "tag" .. r or t[1] ~= "item1" or t[81] ~= "item80" then
      bad = bad + 1
    end
  end
  h.eq(bad, 0, "inserted values and table contents survive GC steps")
end

-- Interpreted and JIT-compiled interior insertion loops agree.
local function interior_mix(rounds)
  local t = {}
  for i = 1, 60 do t[i] = i end
  local s = 0
  for r = 1, rounds do
    for i = 1, 12 do
      local pos = ((r * 13 + i * 7) % (#t)) + 1
      table.insert(t, pos, i + r)
    end
    t[(r * 5) % #t + 1] = nil
    for i = 1, #t do s = s + (t[i] or 0) end
  end
  return #t * 1000 + s
end
local got = h.jit_consistent(interior_mix, "interior mix", 80)
h.ok(got > 0, "interior mix returns a deterministic result")

-- The workload must keep going through table.insert, not an inlined store.
local real_insert = table.insert
local inserts = 0
table.insert = function(t, ...)
  inserts = inserts + 1
  return real_insert(t, ...)
end
h.eq(interior_mix(2), interior_mix(2),
  "interior mix result is unchanged with a wrapped table.insert")
h.eq(inserts, 48, "interior mix calls table.insert once per insertion")
table.insert = real_insert

h.done()
