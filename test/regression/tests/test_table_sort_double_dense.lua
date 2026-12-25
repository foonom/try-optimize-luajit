-- Regression: dense all-double default table.sort() fast path.
-- Covers SORT_DBLNUM dispatch, direct .n partition/insertion-sort leaves across
-- the small-range cutoff, NaN fallback to the mixed-number path, signed-zero
-- and extreme-double ordering, retained hash keys, hash-part fallback and
-- JIT/interpreter parity.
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

local function build(shape, n, salt)
  local t, x = {}, 2463534242 + salt * 7919
  for i = 1, n do
    if shape == "sorted" then
      t[i] = i * 0.125 - 7.25
    elseif shape == "reverse" then
      t[i] = (n - i + 1) * 0.125 - 7.25
    elseif shape == "duplicates" then
      t[i] = (i % 5) * 0.25 - 0.5
    else
      x = (x * 1103515245 + 12345) % 2147483648
      t[i] = (x % 100003) * 0.125 - 5000.5
    end
  end
  return t
end

-- All-double dense arrays: sorted/reverse/duplicates/random shapes across
-- sizes around the 64-element insertion-sort cutoff must agree with an
-- explicit comparator and the metatable-forced generic path.
local sizes = {
  0, 1, 2, 3, 4, 5, 7, 8, 15, 16, 31, 32, 47, 63, 64, 65, 66, 80, 127, 128,
  129, 257,
}
local bad = 0
for _, shape in ipairs({ "sorted", "reverse", "duplicates", "random" }) do
  for _, n in ipairs(sizes) do
    local t = build(shape, n, n + #shape)
    local ref = build(shape, n, n + #shape)
    local gen = build(shape, n, n + #shape)
    setmetatable(gen, {})
    table.sort(t)
    table.sort(ref, cmp_lt)
    table.sort(gen)
    if not same(t, ref) or not same(t, gen) then bad = bad + 1 end
    for i = 2, n do
      if t[i] < t[i-1] then bad = bad + 1 end
    end
  end
end
h.eq(bad, 0, "dense all-double sort matches explicit and generic paths")

-- Every boundary size around the cutoff, with unique values, stays ordered.
local badb = 0
for n = 48, 96 do
  local t = build("random", n, 900 + n)
  table.sort(t)
  for i = 2, n do
    if t[i] < t[i-1] then badb = badb + 1 end
  end
end
h.eq(badb, 0, "dense all-double cutoff boundary stays ordered")

-- Extreme doubles, infinities, subnormals and signed zeros use the same
-- numeric ordering as `<` without corrupting tags or values.
do
  local t = {
    1/0, -1/0, 0.0, -0.0, 2^-1074, -2^-1074,
    1.7976931348623157e308, -1.7976931348623157e308,
    3.141592653589793, -2.718281828459045, 0.0, 0.5, -0.5,
  }
  local ref = {}
  for i = 1, #t do ref[i] = t[i] end
  table.sort(t)
  table.sort(ref, cmp_lt)
  h.ok(same(t, ref), "dense all-double extremes match explicit comparator")
  h.eq(t[1], -1/0, "negative infinity first")
  h.eq(t[#t], 1/0, "positive infinity last")
  h.eq(t[2], -1.7976931348623157e308, "min finite double second")
  h.ok(t[#t - 1] == 1.7976931348623157e308, "max finite double before inf")
end

-- A NaN anywhere must keep the mixed-number path so status and layout still
-- match the metatable-forced generic path.
do
  local badn = 0
  local shapes = {
    { 1.25, 0/0, 2.5, -1.25 },
    { 0/0, 5.5, 1.25, -3.5, 2.5 },
    { 8.25, 7.5, 6.25, 5.5, 4.25, 0/0 },
    { -0.5, 2.25, 0/0, 0.0, -0.0, 3.75 },
  }
  for _, src in ipairs(shapes) do
    local a = {}
    local b = {}
    for i = 1, #src do a[i], b[i] = src[i], src[i] end
    setmetatable(b, {})
    local ok1 = pcall(table.sort, a)
    local ok2 = pcall(table.sort, b)
    if ok1 ~= ok2 or not same(a, b) then badn = badn + 1 end
  end
  h.eq(badn, 0, "all-double NaN arrays match generic status and layout")
end

-- Dense all-double sort must leave unrelated hash keys and out-of-range keys.
do
  local t = tnew(600, 16)
  local ref = tnew(600, 16)
  for i = 1, 450 do
    local v = ((i * 7919) % 1009) * 0.125 - 500.5
    t[i], ref[i] = v, v
  end
  t.note, ref.note = "keep", "keep"
  t[1000], ref[1000] = "extra", "extra"
  table.sort(t)
  table.sort(ref, cmp_lt)
  h.ok(same(t, ref), "dense all-double sort matches explicit comparator")
  h.eq(t.note, "keep", "dense all-double sort keeps string key")
  h.eq(t[1000], "extra", "dense all-double sort keeps out-of-range key")
end

-- Hash-part numeric arrays keep the previous fallback path.
do
  local t = tnew(1, 128)
  local ref = tnew(1, 128)
  for i = 1, 40 do
    local v = ((i * 7919) % 1009) * 0.25 - 125.5
    t[i], ref[i] = v, v
  end
  table.sort(t)
  table.sort(ref, cmp_lt)
  h.ok(same(t, ref), "hash-part all-double sort matches explicit comparator")
end

-- A metatable keeps raw accesses without invoking metamethods.
do
  local hits = 0
  local mt = {
    __index = function() hits = hits + 1; error("index metamethod used") end,
    __newindex = function() hits = hits + 1; error("newindex metamethod used") end,
  }
  local t = setmetatable({}, mt)
  local vals = { 9.5, 1.25, 7.5, -2.25, 4.75, 0.5, 3.125 }
  for i = 1, #vals do rawset(t, i, vals[i]) end
  table.sort(t)
  h.eq(table.concat(t, ","), "-2.25,0.5,1.25,3.125,4.75,7.5,9.5",
    "metatable all-double table sorts via raw accesses")
  h.eq(hits, 0, "metatable all-double table invokes no metamethods")
end

-- JIT and interpreter agree, and table.sort still stitches into the caller.
local function jit_double_sort(seed)
  local s = 0
  for r = 1, 30 do
    local t = build("random", 80, seed + r)
    table.sort(t)
    for i = 1, #t do
      s = (s + i * 3 + math.floor(t[i] * 8)) % 1000000007
    end
  end
  return s
end
local expected = jit_double_sort(37)
h.eq(h.jit_consistent(jit_double_sort, "dense all-double table.sort", 37),
  expected, "dense all-double table.sort: JIT result matches interpreter")
h.assert_traced(function()
  local t = build("random", 64, 5)
  table.sort(t)
  return t[1]
end, "dense all-double table.sort stitches a trace")

h.done()
