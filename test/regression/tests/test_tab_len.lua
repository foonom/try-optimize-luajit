-- Regression: table length borders with the cached `lenhint` fast path.
--
-- lj_tab_len() remembers the border it last returned and revalidates it (plus
-- its immediate neighbours) before falling back to a full binary search over
-- the array part. That makes repeated length queries on a shrinking/growing
-- sequence O(1), which is what table.remove/table.insert loops hit. The cache
-- is advisory only: it may be stale after any store, so every hit must still
-- be a real border and sequences must report their exact length. These checks
-- pin both properties for the interpreter and for compiled traces.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

-- A border b satisfies (b == 0 or t[b] ~= nil) and t[b + 1] == nil.
local function is_border(t, b)
  if b < 0 or b ~= math.floor(b) then return false end
  if b > 0 and t[b] == nil then return false end
  return t[b + 1] == nil
end

local function check_border(t, label)
  local b = #t
  h.ok(is_border(t, b), label .. ": #t = " .. tostring(b) .. " is a border")
  return b
end

-- Dense sequences must report their exact length, not just any border.
local function build(n)
  local t = {}
  for i = 1, n do t[i] = i end
  return t
end

h.eq(#build(0), 0, "empty table length")
h.eq(#build(1), 1, "single element length")
h.eq(#build(7), 7, "small dense length")
h.eq(#build(1000), 1000, "binary-search dense length")
h.eq(#build(5000), 5000, "large dense length past rehashes")

-- Growing with table.insert: every query must see the sequence length.
local t = {}
for i = 1, 3000 do
  table.insert(t, i)
  h.eq(#t, i, "insert growth length at " .. i)
end

-- Shrinking by popping t[#t]: the idiom the cache accelerates.
while #t > 0 do
  local n = #t
  t[n] = nil
  h.eq(#t, n - 1, "pop length at " .. n)
end
h.eq(#t, 0, "popped table length")

-- Draining with table.remove must match exactly, including the value order.
t = build(2000)
for i = 2000, 1, -1 do
  h.eq(#t, i, "remove length at " .. i)
  h.eq(table.remove(t), i, "remove value at " .. i)
end
h.eq(#t, 0, "drained table length")

-- Repeated queries on an unchanged dense table are stable.
t = build(333)
for _ = 1, 50 do h.eq(#t, 333, "stable length") end

-- Holes: any border is legal, but a returned border must be real and must
-- not depend on the number of calls.
local holey = {1, 2, nil, 4, nil, 6, 7}
local b1 = check_border(holey, "holey")
for _ = 1, 50 do h.eq(#holey, b1, "holey length stays stable") end
-- Storing at the reported border+1 must extend the reported length by one.
local hb = #holey
holey[hb + 1] = "x"
h.eq(#holey, hb + 1, "extend at border")
holey[hb + 1] = nil
h.eq(#holey, hb, "shrink at border")

-- Large arrays with holes: build a dense sequence, punch holes, then verify
-- the reported border is real and stable.
local big = build(4000)
for i = 1000, 3900, 7 do big[i] = nil end
local bb = check_border(big, "big holey")
for _ = 1, 20 do h.eq(#big, bb, "big holey length stays stable") end
-- Mutating a holey array may move the border, but the result must stay a
-- real border and must be stable until the next store.
big[bb + 1] = 1
local bb2 = check_border(big, "big holey extend")
for _ = 1, 20 do h.eq(#big, bb2, "big holey extend stays stable") end
big[bb + 1] = nil
local bb3 = check_border(big, "big holey shrink")
for _ = 1, 20 do h.eq(#big, bb3, "big holey shrink stays stable") end

-- Hash-only and mixed array/hash tables.
h.eq(#{a = 1, b = 2}, 0, "hash-only table length")
local mixed = {1, 2, 3, x = 10}
h.eq(#mixed, 3, "mixed table length")
mixed[2] = nil
check_border(mixed, "mixed with hole")
-- The hash part must not be counted after the array part ends.
local arrhash = {a = 1}
for i = 1, 40 do arrhash[i] = i end
h.eq(#arrhash, 40, "array plus hash length")
arrhash[40] = nil
h.eq(#arrhash, 39, "array plus hash shrink")
arrhash[1] = nil
check_border(arrhash, "array plus hash hole")

-- table.clear() resets the length, and refilling reuses the same array part.
local reused = build(256)
h.eq(#reused, 256, "length before clear")
require("table.clear")(reused)
h.eq(#reused, 0, "length after clear")
for i = 1, 100 do reused[i] = i end
h.eq(#reused, 100, "length after refill")

-- Interleaved tables of different sizes: a hint from one table must never
-- leak into another one (including after collection frees and reuses memory).
for round = 1, 30 do
  local ts = {}
  for k = 1, 20 do ts[k] = build(k * 37) end
  for k = 20, 1, -1 do h.eq(#ts[k], k * 37, "interleaved length") end
  for k = 1, 20 do ts[k][k * 37] = nil end
  for k = 1, 20 do h.eq(#ts[k], k * 37 - 1, "interleaved shrink") end
  collectgarbage("collect")
end

-- String, float and non-sequential array keys.
local strs = {}
for i = 1, 500 do strs[i] = "v" .. i end
h.eq(#strs, 500, "string array length")
local floats = {}
for i = 1, 500 do floats[i] = i + 0.5 end
h.eq(#floats, 500, "float array length")

-- The same workload must produce identical lengths when compiled and when
-- interpreted; a wrong border would show up as a differing result list.
local function len_cycle(n)
  local acc = {}
  local t = {}
  for i = 1, n do t[i] = i end
  acc[#acc + 1] = #t
  for i = n, 1, -1 do
    t[i] = nil
    acc[#acc + 1] = #t
  end
  for i = 1, n, 3 do
    t[i] = i
    acc[#acc + 1] = #t
  end
  return table.concat(acc, ",")
end
h.jit_consistent(len_cycle, "len_cycle", 600)

-- The exact benchmark pattern: append with table.insert, drain with
-- table.remove, and verify the reversed sequence.
local function insert_remove_sum(n)
  local s, t = 0, {}
  for i = 1, n do table.insert(t, i) end
  for i = 1, n do s = s + table.remove(t) * i end
  return s
end
h.eq(insert_remove_sum(20), 1540, "insert/remove weighted sum")
h.jit_consistent(insert_remove_sum, "insert_remove_sum", 50)

h.done()
