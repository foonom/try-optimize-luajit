-- Regression: lj_buf_puttab() has a direct dense-array fast path that walks
-- arrayslot() entries and only calls lj_tab_getint() for hash/boundary indices,
-- while keeping the buffer write pointer local and growing in chunks. It must
-- produce byte-identical strings for dense/int/double/string tables, keep the
-- exact element index on a bad type or hole, and handle sparse hash tables,
-- negative/zero ranges and buffer resizes. The full benchmark checksums for
-- table/concat_* stay pinned by test_bench_suite.lua.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")
local tnew = require("table.new")

-- Plain Lua reference join, independent of table.concat/lj_buf_puttab.
local function ref_concat(t, sep, i, e)
  sep = sep or ""
  i = i or 1
  e = e or #t
  local s = ""
  for k = i, e do
    if k > i then s = s .. sep end
    s = s .. tostring(t[k])
  end
  return s
end

-- Dense integer/string/double/mixed arrays and separators.
h.eq(table.concat({1, 2, 3}), "123", "default nil separator")
h.eq(table.concat({1, 2, 3, 4, 5}, ","), "1,2,3,4,5", "dense ints")
h.eq(table.concat({1, 2, 3, 4, 5}, ""), "12345", "dense ints empty separator")
h.eq(table.concat({"a", "bb", "", "dddd"}, "::"), "a::bb::::dddd",
  "dense strings with empty element")
h.eq(table.concat({1, "x", 2.5, -3, "", 0.125, 1.0}, "|"),
  "1|x|2.5|-3||0.125|1", "dense mixed types")
h.eq(table.concat({1.5, 2.0, 0.125, 1 / 3, 1e100, -1e-100}, ","),
  "1.5,2,0.125,0.33333333333333,1e+100,-1e-100",
  "dense doubles incl. G14 generic path")
h.eq(table.concat({10, 20, 30, 40, 50}, ",", 2, 4), "20,30,40",
  "explicit start/end inside array part")
h.eq(table.concat({10, 20, 30}, ",", 3, 2), "", "empty window")
h.eq(table.concat({10, 20, 30}, ",", 2, 2), "20", "single element window")
h.eq(table.concat({1, 2, 3, 4}, 0), "1020304", "numeric separator")

-- Negative and zero based ranges stored in the hash part.
h.eq(table.concat({[-2] = "m2", [-1] = "m1", [0] = "z", [1] = "a"}, "+", -2, 1),
  "m2+m1+z+a", "negative start and zero key")
local zero = {}
for i = 0, 50 do zero[i] = i % 7 end
local wantzero = {}
for i = 0, 50 do wantzero[#wantzero + 1] = tostring(i % 7) end
h.eq(table.concat(zero, ":", 0, 50), ref_concat(wantzero, ":"),
  "zero-based dense range")

-- Dense table with hash-only entries inserted after pre-sizing small array.
local cross = tnew(4, 32)
local crosswant = {}
for i = 1, 12 do
  cross[i] = "v" .. i
  crosswant[i] = "v" .. i
end
h.eq(table.concat(cross, "|", 1, 12), ref_concat(crosswant, "|"),
  "array part followed by hash part")
h.eq(table.concat(cross, ",", 4, 9),
  "v4,v5,v6,v7,v8,v9", "window crossing array/hash boundary")

-- Fully hash-part table (pre-sized with zero array slots).
local sparse = tnew(0, 32)
local sparsewant = {}
for i = 1, 20 do
  sparse[i] = string.char(64 + i % 26) .. i
  sparsewant[i] = sparse[i]
end
h.eq(table.concat(sparse, ";"), ref_concat(sparsewant, ";"),
  "dense keys stored in hash part")

-- Holes and bad types must fail at the exact offending index, both in the
-- array part and in the hash part.
local function err_index(fn)
  local ok, err = pcall(fn)
  h.ok(not ok, "concat raises on bad element")
  return tostring(err):match("at index (%-?%d+)")
end
h.eq(err_index(function() return table.concat({1, 2, nil, 4}, ",") end), "3",
  "hole in array reports its index")
h.eq(err_index(function() return table.concat({1, true, 3}, ",") end), "2",
  "bad type in array reports its index")
local sparsehole = tnew(0, 32)
sparsehole[1] = "a"
sparsehole[2] = "b"
sparsehole[4] = "d"
h.eq(err_index(function() return table.concat(sparsehole, ",", 1, 4) end), "3",
  "hole in hash part reports its index")
local crosshole = tnew(4, 32)
for i = 1, 8 do crosshole[i] = i end
crosshole[6] = nil
h.eq(err_index(function() return table.concat(crosshole, ",") end), "6",
  "hole after array boundary reports its index")

-- Buffer growth: long strings, long separators and mixed numeric output must
-- match a plain concatenation reference while crossing several SBuf resizes.
local big, bigwant = {}, {}
for i = 1, 400 do
  local v = string.rep(string.char(65 + i % 26), (i % 17) + 1)
  big[i] = v
  bigwant[i] = v
end
h.eq(table.concat(big, string.rep("xyz", 30)),
  ref_concat(bigwant, string.rep("xyz", 30)),
  "long strings and long separator during buffer growth")
local mixed, mixedwant = {}, {}
for i = 1, 600 do
  local v
  if i % 3 == 0 then
    v = (i % 2 == 0) and (i + 0.125) or (i / 3)
  elseif i % 3 == 1 then v = i
  else v = "s" .. i end
  mixed[i] = v
  mixedwant[i] = tostring(v)
end
h.eq(table.concat(mixed, "|"), ref_concat(mixedwant, "|"),
  "mixed numeric/string buffer growth")
local generic, genericwant = {}, {}
for i = 1, 240 do
  local v = ({1 / 3, 1e100, -1e-100, -0.0, math.huge, -math.huge})[i % 6 + 1]
  generic[i] = (i % 2 == 0) and v or ("g" .. i)
  genericwant[i] = tostring(generic[i])
end
h.eq(table.concat(generic, ":"), ref_concat(genericwant, ":"),
  "generic G14 number path during buffer growth")
h.eq(table.concat({"a", "b", "c"}, string.rep("x", 1000)),
  "a" .. string.rep("x", 1000) .. "b" .. string.rep("x", 1000) .. "c",
  "long separator forces a buffer grow")
-- Repeated calls of increasing size exercise a retained tmpbuf with resets.
for _, n in ipairs({1, 7, 64, 513, 600}) do
  h.eq(table.concat(mixed, ",", 1, n), ref_concat(mixedwant, ",", 1, n),
    "retained buffer reset at n=" .. n)
end
-- Error after buffer growth still reports the original index.
local late = {}
for i = 1, 300 do late[i] = string.rep("x", 10) end
late[301] = false
h.eq(err_index(function() return table.concat(late, ",") end), "301",
  "bad element after buffer growth reports its index")

-- JIT-compiled table.concat loop must match the interpreter and the closed-form
-- byte length. Only strings and ints are used so the expected length is simple.
local function digits(v)
  local d = 1
  while v >= 10 do v = v / 10; d = d + 1 end
  return d
end
local jittab = {}
for i = 1, 200 do
  jittab[i] = (i % 3 == 0) and ("s" .. i) or i
end
local per = 199  -- separators
for i = 1, 200 do
  per = per + digits(i) + ((i % 3 == 0) and 1 or 0)
end
local function cat_loop(rounds, t)
  local n = 0
  for _ = 1, rounds do n = n + #table.concat(t, ",") end
  return n
end
local got = h.jit_consistent(cat_loop, "dense concat loop", 60, jittab)
h.eq(got, 60 * per, "JIT dense concat loop byte length")
local function sparse_loop(rounds, t)
  local n = 0
  for _ = 1, rounds do n = n + #table.concat(t, "::", 1, 20) end
  return n
end
local spwant = 0
for i = 1, 20 do spwant = spwant + #sparsewant[i] end
spwant = 60 * (spwant + 19 * 2)
h.eq(h.jit_consistent(sparse_loop, "sparse concat loop", 60, sparse),
  spwant, "JIT sparse concat loop byte length")

h.done()
