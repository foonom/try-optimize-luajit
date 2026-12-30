-- Regression: fast Lua-comparator table.sort helper (src/lib_table.c).
-- Covers the insertion-sort leaf cutoff boundaries, partition shapes with
-- ascending/descending/string comparators, raw table access, error paths,
-- GC stress and JIT/interpreter parity.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local function ascending(a, b) return a < b end
local function descending(a, b) return a > b end

local function build(shape, n, salt)
  local t = {}
  local x = 12345 + (salt or 0)
  for i = 1, n do
    if shape == "random" then
      x = (x * 1103515245 + 12345) % 2147483648
      t[i] = x
    elseif shape == "sorted" then
      t[i] = i
    elseif shape == "reverse" then
      t[i] = n - i + 1
    elseif shape == "duplicates" then
      t[i] = i % 5
    end
  end
  return t
end

local function same_array(a, b)
  if #a ~= #b then return false end
  for i = 1, #a do
    if a[i] ~= b[i] then return false end
  end
  return true
end

-- Exercise every insertion-sort cutoff boundary (cutoff is u - l < 8, so
-- sizes 8 and 9 sit on either side) and several larger partitions.
local sizes = { 0, 1, 2, 3, 4, 7, 8, 9, 15, 16, 17, 18, 31, 32, 64, 257 }
local shapes = { "random", "sorted", "reverse", "duplicates" }
local bad = 0
for _, shape in ipairs(shapes) do
  for _, n in ipairs(sizes) do
    local t = build(shape, n, n + #shape)
    local ref = build(shape, n, n + #shape)
    table.sort(ref)
    table.sort(t, ascending)
    if not same_array(t, ref) then bad = bad + 1 end
    local d = build(shape, n, n + #shape)
    table.sort(d, descending)
    local rev = {}
    for i = 1, n do rev[i] = ref[n - i + 1] end
    if not same_array(d, rev) then bad = bad + 1 end
  end
end
h.eq(bad, 0, "Lua-comparator sort matches default sort across cutoff sizes/shapes")

-- String values and non-boolean truthy comparator results.
do
  local words = { "pear", "apple", "zebra", "mango", "banana", "fig", "date" }
  local rev = {}
  for i = #words, 1, -1 do rev[#rev + 1] = words[i] end
  table.sort(words, function(a, b) return a < b and "yes" or nil end)
  h.eq(table.concat(words, ","), "apple,banana,date,fig,mango,pear,zebra",
    "Lua-comparator sort orders strings using truthy results")
  table.sort(rev, function(a, b) return a > b end)
  h.eq(table.concat(rev, ","), "zebra,pear,mango,fig,date,banana,apple",
    "descending string comparator orders values")
end

-- Raw accesses must bypass __index/__newindex, and extra hash keys survive.
do
  local hits = 0
  local mt = {
    __index = function() hits = hits + 1; error("index metamethod used") end,
    __newindex = function() hits = hits + 1; error("newindex metamethod used") end,
  }
  local t = setmetatable({}, mt)
  local vals = { 9, 2, 7, 1, 5, 3, 8, 4, 6, 0 }
  for i = 1, #vals do rawset(t, i, vals[i]) end
  rawset(t, "note", "keep")
  table.sort(t, ascending)
  local sorted = true
  for i = 2, #vals do
    if rawget(t, i - 1) > rawget(t, i) then sorted = false end
  end
  h.ok(sorted and hits == 0, "sort uses raw accesses and leaves __index untouched")
  h.eq(rawget(t, "note"), "keep", "non-array key is preserved by Lua sort")
end

-- Invalid order function is still detected on the partition path.
do
  local t = {}
  for i = 1, 20 do t[i] = i end
  local ok, err = pcall(table.sort, t, function() return true end)
  h.eq(ok, false, "invalid order function raises on Lua sort path")
  h.eq(err, "invalid order function for sorting",
    "invalid order function keeps canonical error message")
end

-- Comparator errors propagate from both insertion leaves (n = 6) and
-- partitions (n = 40).
do
  for _, n in ipairs({ 6, 40 }) do
    local t = build("random", n, n)
    local ok, err = pcall(table.sort, t, function()
      error("sort callback boom " .. n)
    end)
    h.eq(ok, false, "comparator error propagates at n=" .. n)
    h.ok(tostring(err):find("sort callback boom", 1, true) ~= nil,
      "comparator error message preserved at n=" .. n)
  end
end

-- Comparator allocations and GC steps must not lose sorted elements in
-- either the insertion-sort leaf path or the partition path.
do
  local bad_gc = 0
  for _, n in ipairs({ 7, 48 }) do
    local t = {}
    for i = 1, n do t[i] = { v = (i * 7919) % 1013 } end
    table.sort(t, function(a, b)
      local s = tostring(a.v) .. ":" .. tostring(b.v)
      if #s == 4 then collectgarbage("step", 0) end
      return a.v < b.v
    end)
    for i = 2, n do
      if t[i - 1].v > t[i].v then bad_gc = bad_gc + 1 end
    end
    for i = 1, n do
      if type(t[i]) ~= "table" or t[i].v == nil then bad_gc = bad_gc + 1 end
    end
  end
  h.eq(bad_gc, 0, "GC allocations inside comparator preserve sorted elements")
end

-- JIT-compiled and interpreted comparator sorts agree, and the fast path
-- actually traces.
local function jit_work(seed)
  local t = build("random", 300, seed)
  table.sort(t, ascending)
  local sum = 0
  for i = 1, 300 do sum = sum + i * t[i] end
  return sum
end
local expected = jit_work(11)
h.eq(h.jit_consistent(jit_work, "Lua-comparator table.sort", 11), expected,
  "Lua-comparator table.sort: JIT result matches interpreter")
h.assert_traced(function()
  local t = build("random", 96, 3)
  table.sort(t, ascending)
  return t[1]
end, "Lua-comparator table.sort")

h.done()
