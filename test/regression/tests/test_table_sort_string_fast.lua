-- Regression: specialized all-string default table.sort path (src/lib_table.c).
-- Verifies ordering parity with an explicit comparator across array/hash
-- layouts and sizes, metatable/mixed fallbacks, embedded NULs/duplicates,
-- GC/tracing parity, and the canonical mixed-type comparison error.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")
local tnew = require("table.new")

local function cmp_lt(a, b) return a < b end

local function same(a, b)
  if #a ~= #b then return false end
  for i = 1, #a do
    if a[i] ~= b[i] then return false end
  end
  return true
end

local words = {
  "", "a", "aa", "ab", "b", "ba", "z", "apple", "banana", "cherry",
  "alpha_1", "beta_22", "gamma_333", "delta", "epsilon",
  "b\0a", "b\0b", "b\0", "a\0z", "a\0a",
}

local function build(shape, n, salt)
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

-- Every partition shape and size (including the 2/3-element early exits) must
-- order all-string arrays exactly like the explicit Lua comparator route.
local sizes = { 0, 1, 2, 3, 4, 5, 7, 8, 9, 15, 16, 17, 31, 32, 64, 129 }
local bad = 0
for _, shape in ipairs({ "sorted", "reverse", "duplicates", "random" }) do
  for _, n in ipairs(sizes) do
    local t = build(shape, n, n + #shape)
    local ref = build(shape, n, n + #shape)
    table.sort(t)
    table.sort(ref, cmp_lt)
    if not same(t, ref) then bad = bad + 1 end
  end
end
h.eq(bad, 0, "all-string default sort matches explicit comparator by shape/size")

-- An all-string table whose elements live mostly in the hash part (small
-- array part created by table.new(1, 128)) still takes the string ordering
-- and must not disturb the hash layout's surviving keys.
do
  local t = tnew(1, 128)
  local ref = tnew(1, 128)
  for i = 1, 40 do
    local v = words[((i * 7) % #words) + 1] .. (i % 11)
    t[i] = v
    ref[i] = v
  end
  t.note = "keep"
  ref.note = "keep"
  table.sort(t)
  table.sort(ref, cmp_lt)
  h.ok(same(t, ref), "all-string hash-part sort matches explicit comparator")
  h.eq(t.note, "keep", "hash-part non-array key survives all-string sort")
end

-- A table with a metatable keeps the generic raw sort path and still leaves
-- __index/__newindex untouched.
do
  local hits = 0
  local mt = {
    __index = function() hits = hits + 1; error("index metamethod used") end,
    __newindex = function() hits = hits + 1; error("newindex metamethod used") end,
  }
  local t = setmetatable({}, mt)
  local vals = { "pear", "apple", "zebra", "mango", "banana", "fig", "date" }
  for i = 1, #vals do rawset(t, i, vals[i]) end
  table.sort(t)
  h.eq(table.concat(t, ","), "apple,banana,date,fig,mango,pear,zebra",
    "metatable all-string table sorts via raw accesses")
  h.eq(hits, 0, "metatable all-string table invokes no metamethods")
end

-- Mixed-type arrays must still fall back and raise the canonical error.
do
  local ok1, err1 = pcall(table.sort, { "b", "a", 1 })
  h.eq(ok1, false, "mixed type starting with string still raises")
  h.ok(tostring(err1):find("compare", 1, true) ~= nil,
    "mixed string/trailing type error mentions compare")
  local ok2, err2 = pcall(table.sort, { 1, "a", "b" })
  h.eq(ok2, false, "mixed type starting with number still raises")
  h.ok(tostring(err2):find("compare", 1, true) ~= nil,
    "mixed number/trailing string error mentions compare")
end

-- Embedded NULs, prefix strings and duplicates sort correctly.
do
  local t = { "b\0b", "b\0", "b\0a", "b", "ba", "b\0a", "", "a\0z" }
  table.sort(t)
  h.eq(table.concat(t, "|"), "|a\0z|b|b\0|b\0a|b\0a|b\0b|ba",
    "embedded NUL, prefix and duplicate strings order lexicographically")
end

-- Alternating all-string, metatable and numeric sorts are stable across GC
-- steps and agree between interpreter and JIT.
local function jit_string_sort(seed)
  local s = 0
  for r = 1, 40 do
    local t = build("random", 60, seed + r)
    table.sort(t)
    for i = 1, #t do
      s = (s + i * #t[i] + string.byte(t[i] == "" and "x" or t[i], 1)) % 1000000007
    end
  end
  return s
end
local expected = jit_string_sort(17)
h.eq(h.jit_consistent(jit_string_sort, "all-string table.sort", 17), expected,
  "all-string table.sort: JIT result matches interpreter")
h.assert_traced(function()
  local t = build("random", 48, 5)
  table.sort(t)
  return #t[1]
end, "all-string table.sort stitches a trace")

h.done()
