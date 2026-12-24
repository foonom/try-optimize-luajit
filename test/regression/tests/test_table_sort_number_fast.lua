-- Regression: specialized all-number default table.sort path (src/lib_table.c).
-- The numeric comparator must match the generic default path and an explicit
-- `<` comparator across int/float mixes, shapes, sizes, hash-part layouts,
-- metatables and mixed-type errors, with identical JIT/interpreter results.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")
local tnew = require("table.new")

local function cmp_lt(a, b) return a < b end

local function same(a, b)
  if #a ~= #b then return false end
  for i = 1, #a do
    local x, y = a[i], b[i]
    if x ~= y and not (x ~= x and y ~= y) then return false end
  end
  return true
end

local function build(shape, n, salt, float)
  local t = {}
  local x = 2463534242 + salt * 7919
  for i = 1, n do
    if shape == "sorted" then
      t[i] = float and (i * 0.5 - 7.25) or i
    elseif shape == "reverse" then
      t[i] = float and ((n - i + 1) * 0.5 - 7.25) or (n - i + 1)
    elseif shape == "duplicates" then
      t[i] = float and ((i % 3) * 0.25) or (i % 3)
    else
      x = (x * 1103515245 + 12345) % 2147483648
      if float then
        t[i] = (x % 100003) * 0.125 - 5000.5
      else
        t[i] = x % 65536 - 32768
      end
    end
  end
  return t
end

-- All-number arrays must order exactly like an explicit comparator and the
-- generic path (forced by an empty metatable) for every shape and size.
local sizes = { 0, 1, 2, 3, 4, 5, 7, 8, 9, 15, 16, 17, 31, 32, 64, 129 }
local bad = 0
for _, float in ipairs({ false, true }) do
  for _, shape in ipairs({ "sorted", "reverse", "duplicates", "random" }) do
    for _, n in ipairs(sizes) do
      local t = build(shape, n, n + #shape + (float and 100 or 0), float)
      local ref = build(shape, n, n + #shape + (float and 100 or 0), float)
      local gen = build(shape, n, n + #shape + (float and 100 or 0), float)
      setmetatable(gen, {})
      table.sort(t)
      table.sort(ref, cmp_lt)
      table.sort(gen)
      if not same(t, ref) or not same(t, gen) then bad = bad + 1 end
    end
  end
end
h.eq(bad, 0, "all-number default sort matches explicit and generic paths")

-- Mixed int/float values, int32 boundaries, negative zero and NaN parity.
do
  local t = { 3, 1.5, 2, -4, 9, 0.25, 7, 1.5, -0.0 }
  table.sort(t)
  h.eq(table.concat(t, ","), "-4,-0,0.25,1.5,1.5,2,3,7,9",
    "default sort orders mixed int/float values")
  local edge = { 2147483647, -2147483648, 0, 1, -1, 1073741824.5 }
  local gen = { 2147483647, -2147483648, 0, 1, -1, 1073741824.5 }
  setmetatable(gen, {})
  table.sort(edge)
  table.sort(gen)
  h.ok(same(edge, gen), "int32 boundary values match the generic path")
  local nan1 = { 1, 0/0, 2, -1 }
  local nan2 = { 1, 0/0, 2, -1 }
  setmetatable(nan2, {})
  local ok1 = pcall(table.sort, nan1)
  local ok2 = pcall(table.sort, nan2)
  h.eq(ok1, ok2, "NaN sort status matches the generic path")
  h.ok(same(nan1, nan2), "NaN sort layout matches the generic path")
end

-- All-number table whose elements live in the hash part keeps extra keys.
do
  local t = tnew(1, 128)
  local ref = tnew(1, 128)
  for i = 1, 40 do
    local v = ((i * 7919) % 1009) - 500
    t[i] = v
    ref[i] = v
  end
  t.note = "keep"
  ref.note = "keep"
  table.sort(t)
  table.sort(ref, cmp_lt)
  h.ok(same(t, ref), "hash-part all-number sort matches explicit comparator")
  h.eq(t.note, "keep", "hash-part non-array key survives all-number sort")
end

-- A metatable keeps the generic raw path without invoking metamethods.
do
  local hits = 0
  local mt = {
    __index = function() hits = hits + 1; error("index metamethod used") end,
    __newindex = function() hits = hits + 1; error("newindex metamethod used") end,
  }
  local t = setmetatable({}, mt)
  local vals = { 9, 1.5, 7, -2, 4, 0.5, 3 }
  for i = 1, #vals do rawset(t, i, vals[i]) end
  table.sort(t)
  h.eq(table.concat(t, ","), "-2,0.5,1.5,3,4,7,9",
    "metatable all-number table sorts via raw accesses")
  h.eq(hits, 0, "metatable all-number table invokes no metamethods")
end

-- Mixed-type arrays still fall back and raise the canonical error.
do
  local ok1, err1 = pcall(table.sort, { 2, 1, "x" })
  h.eq(ok1, false, "mixed numeric/string array still raises")
  h.ok(tostring(err1):find("compare", 1, true) ~= nil,
    "mixed numeric/string error mentions compare")
  local ok2, err2 = pcall(table.sort, { "b", "a", 1.5 })
  h.eq(ok2, false, "mixed string/numeric array still raises")
  h.ok(tostring(err2):find("compare", 1, true) ~= nil,
    "mixed string/numeric error mentions compare")
end

-- Alternating numeric, metatable and string sorts agree between JIT and
-- interpreter and still stitch a trace.
local function jit_number_sort(seed)
  local s = 0
  for r = 1, 40 do
    local t = build("random", 80, seed + r, (r % 2) == 0)
    table.sort(t)
    for i = 1, #t do
      local v = t[i]
      s = (s + i * 3 + math.floor(v * 8)) % 1000000007
    end
  end
  return s
end
local expected = jit_number_sort(23)
h.eq(h.jit_consistent(jit_number_sort, "all-number table.sort", 23), expected,
  "all-number table.sort: JIT result matches interpreter")
h.assert_traced(function()
  local t = build("random", 64, 5, false)
  table.sort(t)
  return t[1]
end, "all-number table.sort stitches a trace")

h.done()
