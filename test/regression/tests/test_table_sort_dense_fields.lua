-- Regression: dense int/string direct-field default table.sort() paths.
-- The all-int dense path swaps only the int field of validated LJ_TISNUM
-- slots; the all-string dense path swaps direct array slots with a cached
-- GCstr pivot and barriers; the mixed-number dense path handles int/double
-- without scratch copies. Exercise each kind, fallbacks and GC barriers.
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

local function build_int(shape, n, salt)
  local t, x = {}, 1234567 + salt * 104729
  for i = 1, n do
    if shape == "sorted" then
      t[i] = i - 100
    elseif shape == "reverse" then
      t[i] = 100 - i
    elseif shape == "duplicates" then
      t[i] = (i % 5) - 2
    elseif shape == "raw" then
      t[i] = (i * 37 + salt * 11) % 211
    else
      x = (x * 1103515245 + 12345) % 2147483648
      t[i] = x % 2147483647 - 1073741823
    end
  end
  return t
end

local function build_mixed(shape, n, salt)
  local t, x = {}, 2463534242 + salt * 7919
  for i = 1, n do
    if shape == "sorted" then
      t[i] = (i - 1) * 0.5 - 3.25
    elseif shape == "reverse" then
      t[i] = (n - i) * 0.5 - 3.25
    elseif shape == "duplicates" then
      t[i] = (i % 4) * 0.25 + (i % 3 == 0 and 1 or 0)
    else
      x = (x * 1103515245 + 12345) % 2147483648
      t[i] = (i % 2 == 0) and (x % 65536 - 32768) or
        ((x % 100003) * 0.125 - 5000.5)
    end
  end
  return t
end

local words = {
  "", "a", "b", "key1", "key2", "key10", "key11", "alpha", "omega",
  "long_prefix_shared_0001", "long_prefix_shared_0002", "b\0a", "b\0b",
}
local function build_str(shape, n, salt)
  local t, x = {}, 11223344 + salt * 65537
  for i = 1, n do
    if shape == "sorted" then
      t[i] = words[((i - 1) % #words) + 1]
    elseif shape == "reverse" then
      t[i] = words[#words - ((i - 1) % #words)]
    elseif shape == "duplicates" then
      t[i] = words[(i % 3) * 2 + 1]
    else
      x = (x * 1103515245 + 12345) % 2147483648
      t[i] = words[(x % #words) + 1] .. (x % 19)
    end
  end
  return t
end

-- All-int dense arrays: shapes, sizes and int32 boundaries match both the
-- explicit comparator and the generic metatable-forced path.
local sizes = { 0, 1, 2, 3, 4, 5, 8, 9, 15, 16, 17, 31, 64, 129, 257 }
local bad = 0
for _, shape in ipairs({ "sorted", "reverse", "duplicates", "raw", "random" }) do
  for _, n in ipairs(sizes) do
    local t = build_int(shape, n, n + #shape)
    local ref = build_int(shape, n, n + #shape)
    local gen = build_int(shape, n, n + #shape)
    setmetatable(gen, {})
    table.sort(t)
    table.sort(ref, cmp_lt)
    table.sort(gen)
    if not same(t, ref) or not same(t, gen) then bad = bad + 1 end
  end
end
h.eq(bad, 0, "dense all-int sort matches explicit and generic paths")

do
  local edge = {
    2147483647, -2147483648, 0, 1, -1, 1073741824, -1073741824,
    2147483647, -2147483648, 17, -17,
  }
  local ref = {}
  for i = 1, #edge do ref[i] = edge[i] end
  table.sort(edge)
  table.sort(ref, cmp_lt)
  h.ok(same(edge, ref), "dense all-int sort orders int32 boundary values")
  h.eq(edge[1], -2147483648, "dense all-int min boundary first")
  h.eq(edge[#edge], 2147483647, "dense all-int max boundary last")
end

-- Mixed int/double direct-slot path must match explicit and generic sorts.
local badm = 0
for _, shape in ipairs({ "sorted", "reverse", "duplicates", "random" }) do
  for _, n in ipairs({ 0, 1, 2, 3, 5, 9, 17, 65, 257 }) do
    local t = build_mixed(shape, n, n + #shape)
    local ref = build_mixed(shape, n, n + #shape)
    local gen = build_mixed(shape, n, n + #shape)
    setmetatable(gen, {})
    table.sort(t)
    table.sort(ref, cmp_lt)
    table.sort(gen)
    if not same(t, ref) or not same(t, gen) then badm = badm + 1 end
  end
end
h.eq(badm, 0, "dense mixed-number sort matches explicit and generic paths")

do
  local t = { 5, 2.5, -3, 2.5, 0.0, -0.0, 7, 1e300, -1e-300, 2147483647 }
  local gen = { 5, 2.5, -3, 2.5, 0.0, -0.0, 7, 1e300, -1e-300, 2147483647 }
  setmetatable(gen, {})
  table.sort(t)
  table.sort(gen)
  h.ok(same(t, gen), "mixed int/double including signed zero matches generic")
  h.ok(t[1] == -3 and t[2] == -1e-300 and t[#t] == 1e300,
    "mixed extremes ordered correctly")
end

-- Dense all-string direct-slot path with shared prefixes, duplicates, empty
-- and embedded-NUL strings across partition shapes.
local bads = 0
for _, shape in ipairs({ "sorted", "reverse", "duplicates", "random" }) do
  for _, n in ipairs({ 0, 1, 2, 3, 5, 9, 17, 65, 257 }) do
    local t = build_str(shape, n, n + #shape)
    local ref = build_str(shape, n, n + #shape)
    local gen = build_str(shape, n, n + #shape)
    setmetatable(gen, {})
    table.sort(t)
    table.sort(ref, cmp_lt)
    table.sort(gen)
    if not same(t, ref) or not same(t, gen) then bads = bads + 1 end
  end
end
h.eq(bads, 0, "dense all-string sort matches explicit and generic paths")

-- Dense int/string arrays keep unrelated hash keys and out-of-range slots.
do
  local t = tnew(600, 16)
  local ref = tnew(600, 16)
  for i = 1, 450 do
    local v = ((i * 7919) % 1009) - 500
    t[i], ref[i] = v, v
  end
  t.note, ref.note = "keep", "keep"
  t[1000], ref[1000] = "extra", "extra"
  table.sort(t)
  table.sort(ref, cmp_lt)
  h.ok(same(t, ref), "dense all-int sort matches explicit comparator with extras")
  h.eq(t.note, "keep", "dense all-int sort keeps string key")
  h.eq(t[1000], "extra", "dense all-int sort keeps out-of-range key")

  local s = tnew(600, 16)
  local sref = tnew(600, 16)
  for i = 1, 450 do
    local v = words[((i * 11) % #words) + 1] .. (i % 23)
    s[i], sref[i] = v, v
  end
  s.note, sref.note = "keep", "keep"
  table.sort(s)
  table.sort(sref, cmp_lt)
  h.ok(same(s, sref), "dense all-string sort matches explicit comparator with extras")
  h.eq(s.note, "keep", "dense all-string sort keeps string key")
end

-- Hash-part all-int/string arrays must fall back safely (dense bit cleared).
do
  local t = tnew(1, 128)
  local ref = tnew(1, 128)
  local s = tnew(1, 128)
  local sref = tnew(1, 128)
  for i = 1, 40 do
    t[i] = ((i * 7919) % 1009) - 500
    ref[i] = t[i]
    s[i] = words[(i * 7) % #words + 1] .. (i % 11)
    sref[i] = s[i]
  end
  table.sort(t)
  table.sort(ref, cmp_lt)
  table.sort(s)
  table.sort(sref, cmp_lt)
  h.ok(same(t, ref), "hash-part all-int sort matches explicit comparator")
  h.ok(same(s, sref), "hash-part all-string sort matches explicit comparator")
end

-- Direct swaps must preserve GC barriers while collecting dense strings.
do
  local t = build_str("random", 220, 31)
  local ref = {}
  for i = 1, #t do ref[i] = t[i] end
  table.sort(ref, cmp_lt)
  collectgarbage("collect")
  for r = 1, 60 do
    local churn = {}
    for i = 1, 24 do
      churn[i] = words[((i * 13 + r) % #words) + 1] .. r .. "_" .. i
    end
    table.sort(t)
    collectgarbage("step", 0)
    if r % 20 == 0 and (#churn ~= 24 or not same(t, ref)) then bads = bads + 1 end
  end
  collectgarbage("collect")
  h.eq(bads, 0, "dense string sort preserves values across GC barriers")
end

-- Mixed dense arrays still raise the canonical compare error.
do
  local ok1, err1 = pcall(table.sort, { 2, 1, "x" })
  local ok2, err2 = pcall(table.sort, { "b", "a", 1 })
  h.eq(ok1, false, "dense mixed numeric/string still raises")
  h.eq(ok2, false, "dense mixed string/numeric still raises")
  h.ok(tostring(err1):find("compare", 1, true) ~= nil,
    "dense mixed first error mentions compare")
  h.ok(tostring(err2):find("compare", 1, true) ~= nil,
    "dense mixed second error mentions compare")
end

-- JIT and interpreter agree on the dense int, mixed and string paths.
local function jit_dense_fields(seed)
  local s = 0
  for r = 1, 24 do
    local ti = build_int("random", 80, seed + r)
    local tm = build_mixed("random", 80, seed + r)
    local ts = build_str("random", 80, seed + r)
    table.sort(ti)
    table.sort(tm)
    table.sort(ts)
    s = (s + ti[1] + ti[80] * 3) % 1000000007
    s = (s + math.floor(tm[1] * 8) + math.floor(tm[80] * 8)) % 1000000007
    for i = 1, #ts do
      s = (s + #ts[i] + string.byte(ts[i] == "" and "x" or ts[i], 1)) % 1000000007
    end
  end
  return s
end
local expected = jit_dense_fields(37)
h.eq(h.jit_consistent(jit_dense_fields, "dense sort fields", 37), expected,
  "dense sort fields: JIT result matches interpreter")
h.assert_traced(function()
  local t = build_int("random", 64, 9)
  table.sort(t)
  return t[1]
end, "dense int table.sort stitches a trace")

h.done()
