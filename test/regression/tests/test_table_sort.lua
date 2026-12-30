-- Regression: the internalized table.sort must preserve default `<`,
-- metamethod/__lt, explicit Lua comparator, GC rooting and error semantics.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local function is_sorted(t, lt)
  for i = 2, #t do
    if lt(t[i], t[i-1]) then return false, i end
  end
  return true
end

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

-- Default numeric comparator over all partition shapes.
for _, shape in ipairs({ "random", "sorted", "reverse", "duplicates" }) do
  local t = build(shape, 257, #shape)
  table.sort(t)
  h.ok((is_sorted(t, function(a, b) return a < b end)),
    "default sort orders " .. shape .. " input")
end

-- Mixed integer/float numbers, two-element and three-element edge cases.
do
  local t = { 3, 1.5, 2, -4, 9, 0.25, 7 }
  table.sort(t)
  h.eq(table.concat(t, ","), "-4,0.25,1.5,2,3,7,9",
    "default sort orders mixed int/float values")
  local two = { 2, 1 }
  table.sort(two)
  h.eq(two[1] * 10 + two[2], 12, "default sort swaps a two-element pair")
  local three = { 3, 1, 2 }
  table.sort(three)
  h.eq(table.concat(three, ","), "1,2,3",
    "default sort orders a three-element array")
end

-- String ordering and an explicit Lua comparator.
do
  local s = { "pear", "apple", "zebra", "mango", "banana" }
  table.sort(s)
  h.eq(table.concat(s, ","), "apple,banana,mango,pear,zebra",
    "default sort compares strings")
  table.sort(s, function(a, b) return a > b end)
  h.eq(table.concat(s, ","), "zebra,pear,mango,banana,apple",
    "explicit comparator reverses the order")
end

-- Comparator result uses Lua truthiness (any non-nil/non-false is true).
do
  local t = { 4, 1, 3, 2 }
  table.sort(t, function(a, b) return a < b and "yes" or nil end)
  h.eq(table.concat(t, ","), "1,2,3,4",
    "explicit comparator accepts truthy non-booleans")
end

-- Sparse extra hash keys must be left alone.
do
  local t = { 5, 2, 4, 1, 3 }
  t.note = "keep"
  table.sort(t)
  h.eq(table.concat(t, ","), "1,2,3,4,5", "array part is sorted")
  h.eq(t.note, "keep", "non-array key is preserved")
end

-- Default comparator uses __lt and roots elements across allocating/GC calls.
do
  local n = 400
  local mt = {
    __lt = function(a, b)
      local s = tostring(a.v) .. ":" .. tostring(b.v)
      if #s == 4 then collectgarbage("step", 0) end
      return a.v < b.v
    end
  }
  local t = {}
  for i = 1, n do
    t[i] = setmetatable({ v = (i * 7919) % 1009 }, mt)
  end
  table.sort(t)
  local ok = true
  for i = 2, n do
    if t[i-1].v > t[i].v then ok = false end
  end
  h.ok(ok, "__lt comparator result is sorted across GC steps")
end

-- Explicit comparator can allocate and run GC; scratch roots must survive.
do
  local n = 400
  local t = {}
  for i = 1, n do t[i] = { v = (i * 104729) % 1013 } end
  table.sort(t, function(a, b)
    local s = tostring(a.v) .. ":" .. tostring(b.v)
    if #s == 4 then collectgarbage("step", 0) end
    return a.v < b.v
  end)
  local ok = true
  for i = 2, n do
    if t[i-1].v > t[i].v then ok = false end
  end
  h.ok(ok, "explicit comparator result is sorted across GC steps")
end

-- Comparison errors propagate unchanged.
do
  local ok, err = pcall(table.sort, { 1, "x", 2 })
  h.eq(ok, false, "mixed types raise an error")
  h.ok(tostring(err):find("compare", 1, true) ~= nil,
    "mixed-type error mentions comparison")
  local ok2, err2 = pcall(table.sort, { 3, 1, 2 }, function()
    error("sort callback boom")
  end)
  h.eq(ok2, false, "comparator error propagates")
  h.ok(tostring(err2):find("sort callback boom", 1, true) ~= nil,
    "comparator error message is preserved")
end

-- Invalid order function is still detected in the partition loop.
do
  local t = {}
  for i = 1, 20 do t[i] = i end
  local ok, err = pcall(table.sort, t, function() return true end)
  h.eq(ok, false, "invalid order function raises")
  h.eq(err, "invalid order function for sorting",
    "invalid order function error message is preserved")
end

-- JIT-compiled and interpreted comparator sorts agree.
local function jit_case(seed)
  local t = build("random", 120, seed)
  table.sort(t, function(a, b) return a < b end)
  local sum = 0
  for i = 1, #t do sum = sum + i * t[i] end
  return sum
end
h.jit_consistent(jit_case, "table.sort comparator", 7)

h.done()
