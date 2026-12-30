-- Regression: string-key insertion uses the outlined empty-main-slot path in
-- lj_tab_setstr()/lj_tab_newkey_node() and falls back to the cold helper for
-- occupied main slots, Brent collision moves, free-list exhaustion and
-- rehashtab(). Exercise deterministic colliding string buckets, dead-key
-- reuse, GC steps and JIT/interpreter parity.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")
local ffi = require("ffi")
local bit = require("bit")
local tnew = require("table.new")

-- String keys hash by their sequential StrID (GCstr.sid). The GCstr header
-- ends with { sid, hash, len } so sid is always 12 bytes before strdata().
local function str_bucket(s, mask)
  local data = ffi.cast("const uint8_t *", s)
  local sid = ffi.cast("const uint32_t *", data - 12)[0]
  return bit.band(sid, mask)
end

-- Collect enough live string keys in buckets 0 and 15 of a 16-slot hash part
-- (table.new(0, 16) gives hmask 15), independent of StrID reseeding.
local buckets = {}
for b = 0, 15 do buckets[b] = {} end
do
  local i = 0
  while #buckets[0] < 24 or #buckets[15] < 8 do
    i = i + 1
    local k = "strkey_" .. i .. "_" .. (i * 37 % 1009)
    local b = str_bucket(k, 15)
    buckets[b][#buckets[b] + 1] = k
  end
end
h.ok(#buckets[0] >= 24 and #buckets[15] >= 8,
  "collected deterministic colliding string buckets")

-- Empty table grows from hmask == 0 through lj_tab_newkey_node()'s cold path.
do
  local t = {}
  local keys = { "alpha", "beta", "gamma", "delta", "epsilon", "zeta" }
  for i = 1, #keys do t[keys[i]] = i * 3 end
  local bad = 0
  for i = 1, #keys do
    if t[keys[i]] ~= i * 3 then bad = bad + 1 end
  end
  h.eq(bad, 0, "string keys survive insertion into an empty table")
  h.eq(t["missing"], nil, "missing string key reads nil")
end

-- Deterministic collision chain in bucket 0 of a pre-sized 16-slot hash part:
-- the later bucket-15 insertion finds node 15 occupied by a bucket-0 key and
-- must move that colliding node to a free slot before inserting the new key.
do
  local t = tnew(0, 16)
  local k0 = buckets[0]
  local k15 = buckets[15]
  t[k0[1]] = 101
  t[k0[2]] = 102
  t[k0[3]] = 103
  t[k15[1]] = 1501
  t[k15[2]] = 1502
  local bad = 0
  if t[k0[1]] ~= 101 then bad = bad + 1 end
  if t[k0[2]] ~= 102 then bad = bad + 1 end
  if t[k0[3]] ~= 103 then bad = bad + 1 end
  if t[k15[1]] ~= 1501 then bad = bad + 1 end
  if t[k15[2]] ~= 1502 then bad = bad + 1 end
  h.eq(bad, 0, "Brent colliding-node move preserves all string values")
  local n = 0
  for _ in pairs(t) do n = n + 1 end
  h.eq(n, 5, "colliding table has one entry per string key")

  -- Overwrite existing keys, delete every other one, then reinsert through
  -- both the fast empty-main-slot path and the colliding chain path.
  t[k0[1]] = 201
  t[k0[2]] = 202
  t[k0[3]] = 203
  t[k15[1]] = 2501
  t[k15[2]] = 2502
  for i = 1, 3, 2 do t[k0[i]] = nil end
  for i = 1, 2, 2 do t[k15[i]] = nil end
  local bad2 = 0
  for i = 1, 3 do
    local want = (i % 2 == 0) and (200 + i) or nil
    if t[k0[i]] ~= want then bad2 = bad2 + 1 end
  end
  for i = 1, 2 do
    local want = (i % 2 == 0) and (2500 + i) or nil
    if t[k15[i]] ~= want then bad2 = bad2 + 1 end
  end
  h.eq(bad2, 0, "string overwrite and deletion keep chain values correct")
  t[k0[1]] = 301
  t[k0[3]] = 303
  t[k15[1]] = 3501
  local bad3 = 0
  if t[k0[1]] ~= 301 or t[k0[2]] ~= 202 or t[k0[3]] ~= 303 then
    bad3 = bad3 + 1
  end
  if t[k15[1]] ~= 3501 or t[k15[2]] ~= 2502 then
    bad3 = bad3 + 1
  end
  h.eq(bad3, 0, "reinserted string keys after gaps keep their values")
  local n2 = 0
  for _ in pairs(t) do n2 = n2 + 1 end
  h.eq(n2, 5, "delete/reinsert keeps exactly five live string keys")
end

-- 24 keys in one bucket exhaust the 16-slot free list and force rehashtab();
-- every key must remain reachable after the resize retry.
do
  local t = tnew(0, 16)
  local k0 = buckets[0]
  for i = 1, #k0 do t[k0[i]] = i * 7 end
  local bad = 0
  for i = 1, #k0 do
    if t[k0[i]] ~= i * 7 then bad = bad + 1 end
  end
  h.eq(bad, 0, "all colliding string keys survive rehashtab")
  local n = 0
  for _ in pairs(t) do n = n + 1 end
  h.eq(n, #k0, "rehashed string table has one entry per key")

  -- Dead key slots remain until resize; inserting fresh strings that hash to
  -- the same slots must overwrite/rechain cleanly.
  local fresh = {}
  for i = 1, #k0 do
    fresh[i] = k0[i] .. ":fresh"
    t[fresh[i]] = i * 11
  end
  for i = 1, #k0 do
    if t[k0[i]] ~= i * 7 then bad = bad + 1 end
    if t[fresh[i]] ~= i * 11 then bad = bad + 1 end
  end
  h.eq(bad, 0, "fresh string keys coexist with colliding originals")
end

-- GC steps during string-key insertion keep table keys and values alive, and
-- long string keys hash through the same setstr path.
do
  local t = {}
  local long = {}
  for i = 1, 120 do
    local k = "long_string_key_prefix_" .. i .. "_" ..
      string.rep("x", 24 + (i % 13))
    long[i] = k
    t[k] = { i = i, tag = k }
    if i % 17 == 0 then collectgarbage("step", 0) end
  end
  collectgarbage("collect")
  local bad = 0
  for i = 1, 120 do
    local v = t[long[i]]
    if type(v) ~= "table" or v.i ~= i or v.tag ~= long[i] then
      bad = bad + 1
    end
  end
  h.eq(bad, 0, "long string keys and table values survive GC steps")
end

-- JIT/interpreter parity over pre-interned colliding keys plus churn.
local function string_churn(rounds)
  local k0, k15 = buckets[0], buckets[15]
  local sum = 0
  for r = 1, rounds do
    local t = {}
    for i = 1, 24 do t[k0[i]] = i * 3 + r end
    for i = 1, 8 do t[k15[i]] = i * 5 + r end
    for i = 1, 24, 2 do t[k0[i]] = nil end
    for i = 1, 8, 2 do t[k15[i]] = nil end
    for i = 1, 24 do sum = sum + (t[k0[i]] or 0) end
    for i = 1, 8 do sum = sum + (t[k15[i]] or 0) end
    for i = 1, 24, 2 do t[k0[i]] = i * 7 + r end
    for i = 2, 24, 2 do sum = sum + t[k0[i]] end
  end
  return sum
end
local expected = string_churn(1)
h.ok(expected > 0, "string-key churn produced values")
h.eq(h.jit_consistent(string_churn, "string-key insert churn", 12),
     string_churn(12), "string-key insertion JIT/interpreter parity")

h.done()
