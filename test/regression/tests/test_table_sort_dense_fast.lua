-- Regression: dense-array direct-slot paths for default table.sort().
-- sort_classify() marks arrays whose 1..n slots all live in the array part;
-- the all-string/all-number dense instantiations must preserve ordering,
-- write barriers, GC rooting, hash/mixed fallbacks and JIT parity.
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

local words = {
  "", "a", "aa", "ab", "b", "ba", "z", "apple", "banana", "cherry",
  "alpha_1", "beta_22", "gamma_333", "delta", "epsilon",
  "b\0a", "b\0b", "b\0", "a\0z", "a\0a",
}

local function make_num(shape, n, salt, float)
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

local function make_str(shape, n, salt)
  local t = {}
  local x = 2463534242 + salt * 7919
  for i = 1, n do
    if shape == "sorted" then
      t[i] = words[((i - 1) % #words) + 1]
    elseif shape == "reverse" then
      t[i] = words[#words - ((i - 1) % #words)]
    elseif shape == "duplicates" then
      t[i] = words[((i % 3) * 2) + 1]
    else
      x = (x * 1103515245 + 12345) % 2147483648
      t[i] = words[(x % #words) + 1] .. (x % 29)
    end
  end
  return t
end

-- Dense arrays spanning the small partition shapes and growing table sizes.
local sizes = { 0, 1, 2, 3, 4, 5, 7, 8, 9, 15, 16, 17, 31, 32, 64, 129, 513 }
local bad = 0
for _, shape in ipairs({ "sorted", "reverse", "duplicates", "random" }) do
  for _, n in ipairs(sizes) do
    for _, float in ipairs({ false, true }) do
      local t = make_num(shape, n, n + #shape + (float and 100 or 0), float)
      local ref = make_num(shape, n, n + #shape + (float and 100 or 0), float)
      table.sort(t)
      table.sort(ref, cmp_lt)
      if not same(t, ref) then bad = bad + 1 end
    end
    local t = make_str(shape, n, n + #shape)
    local ref = make_str(shape, n, n + #shape)
    table.sort(t)
    table.sort(ref, cmp_lt)
    if not same(t, ref) then bad = bad + 1 end
  end
end
h.eq(bad, 0, "dense all-number/all-string sorts match explicit comparator")

-- Dense path must leave unrelated hash keys alone while sorting the array.
do
  local t = tnew(600, 16)
  local ref = tnew(600, 16)
  for i = 1, 450 do
    local v = ((i * 7919) % 1009) - 500
    t[i] = v
    ref[i] = v
  end
  t.note, ref.note = "keep", "keep"
  t[1000], ref[1000] = "extra", "extra"
  table.sort(t)
  table.sort(ref, cmp_lt)
  h.ok(same(t, ref), "dense numeric sort matches explicit comparator with extras")
  h.eq(t.note, "keep", "dense numeric sort keeps string key")
  h.eq(t[1000], "extra", "dense numeric sort keeps out-of-range numeric key")
end

-- Hash-part-only string array (tiny array part) must still fall back safely.
do
  local t = tnew(1, 128)
  local ref = tnew(1, 128)
  for i = 1, 40 do
    local v = words[((i * 7) % #words) + 1] .. (i % 11)
    t[i] = v
    ref[i] = v
  end
  table.sort(t)
  table.sort(ref, cmp_lt)
  h.ok(same(t, ref), "hash-part string sort matches explicit comparator")
end

-- Dense sorting across incremental GC steps and black/white table states.
do
  local t = make_str("random", 300, 17)
  local ref = {}
  for i = 1, #t do ref[i] = t[i] end
  table.sort(ref, cmp_lt)
  collectgarbage("collect")
  for r = 1, 80 do
    -- Churn strings and step the GC so barriers see white values.
    local churn = {}
    for i = 1, 40 do churn[i] = words[((i * 13 + r) % #words) + 1] .. r end
    table.sort(t)
    collectgarbage("step", 0)
    if r % 20 == 0 then
      if not same(t, ref) or #churn ~= 40 then bad = bad + 1 end
    end
  end
  collectgarbage("collect")
  h.ok(same(t, ref), "dense string sort preserves all strings across GC steps")
  local t2 = make_num("random", 300, 23, false)
  local ref2 = make_num("random", 300, 23, false)
  collectgarbage("collect")
  for r = 1, 80 do
    table.sort(t2)
    collectgarbage("step", 0)
  end
  collectgarbage("collect")
  table.sort(ref2, cmp_lt)
  h.ok(same(t2, ref2), "dense numeric sort stays ordered across GC steps")
end

-- Mixed dense arrays still fall back to the generic comparator error path.
do
  local ok1, err1 = pcall(table.sort, { 2, 1, "x" })
  local ok2, err2 = pcall(table.sort, { "b", "a", 1 })
  h.eq(ok1, false, "dense mixed numeric/string raises")
  h.eq(ok2, false, "dense mixed string/numeric raises")
  h.ok(tostring(err1):find("compare", 1, true) ~= nil,
    "mixed numeric/string error mentions compare")
  h.ok(tostring(err2):find("compare", 1, true) ~= nil,
    "mixed string/numeric error mentions compare")
end

-- JIT and interpreter agree on dense numeric and string sorts.
local function jit_dense_case(seed)
  local s = 0
  for r = 1, 30 do
    local tn = make_num("random", 96, seed + r, (r % 2) == 0)
    local ts = make_str("random", 96, seed + r)
    table.sort(tn)
    table.sort(ts)
    for i = 1, #tn do
      s = (s + i * 3 + math.floor(tn[i] * 8)) % 1000000007
    end
    for i = 1, #ts do
      s = (s + i + #ts[i] + string.byte(ts[i] == "" and "x" or ts[i], 1)) %
        1000000007
    end
  end
  return s
end
local expected = jit_dense_case(19)
h.eq(h.jit_consistent(jit_dense_case, "dense table.sort", 19), expected,
  "dense table.sort: JIT result matches interpreter")
h.assert_traced(function()
  local t = make_num("random", 64, 5, false)
  table.sort(t)
  return t[1]
end, "dense table.sort stitches a trace")

h.done()
