-- Regression: table insertion reuses the main hash node found by the setter
-- probe instead of hashing the key a second time. Colliding keys, dead-slot
-- reuse, overwrites and rehash fallback must keep Brent rechain semantics for
-- strings, numbers, integers and generic keys, and the JIT must match the
-- interpreter.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")
local ffi = require("ffi")
local bit = require("bit")
local tnew = require("table.new")

-- Reproduce hashnum() for integer keys inserted through lj_tab_setinth(), whose
-- TValue stores the key as the IEEE-754 double k.n = (lua_Number)key. All
-- arithmetic wraps modulo 2^32, matching uint32_t in hashrot().
ffi.cdef[[
typedef union { double d; uint32_t u[2]; } test_dblbits;
]]
local bits = ffi.new("test_dblbits")
local function dbl_lo_hi(d)
  bits.d = d
  if bits.u[0] ~= 0 then
    return bits.u[0], bits.u[1]
  end
  return bits.u[1], bits.u[0]
end
local function hashnum_int(k, hmask)
  local lo, hi = dbl_lo_hi(k)
  hi = bit.lshift(hi, 1)
  lo = bit.bxor(lo, hi)
  hi = bit.rol(hi, 14)
  lo = bit.tobit(lo - hi)
  hi = bit.rol(hi, 5)
  hi = bit.bxor(hi, lo)
  hi = bit.tobit(hi - bit.rol(lo, 13))
  return bit.band(hi, hmask)
end

-- 24 integer keys colliding in bucket 0 of a 16-slot hash part. The first 16
-- fill free slots by Brent rechain; the rest exhaust the free list and force
-- rehashtab(), after which all values must still be reachable.
local colliders = {}
for k = 1, 200000 do
  if hashnum_int(k, 15) == 0 then
    colliders[#colliders + 1] = k
    if #colliders == 24 then break end
  end
end
h.eq(#colliders, 24, "found 24 colliding integer keys")

do
  local t = tnew(0, 16)
  for i = 1, #colliders do
    t[colliders[i]] = i * 7
  end
  local ok, missing = true, 0
  for i = 1, #colliders do
    if t[colliders[i]] ~= i * 7 then missing = missing + 1 end
  end
  h.eq(missing, 0, "all colliding keys survive rehash")
  local n = 0
  for _ in pairs(t) do n = n + 1 end
  h.eq(n, #colliders, "colliding table has one entry per key")

  -- Overwrite existing colliding keys (existing-key path) and clear every
  -- other one so later insertions reuse non-main nodes in the rehashed table.
  for i = 1, #colliders do
    t[colliders[i]] = i * 11
    if i % 2 == 0 then t[colliders[i]] = nil end
  end
  local bad = 0
  for i = 1, #colliders do
    local want
    if i % 2 ~= 0 then want = i * 11 end
    if t[colliders[i]] ~= want then bad = bad + 1 end
  end
  h.eq(bad, 0, "overwrite and dead-slot reuse preserve colliding values")
  for i = 2, #colliders, 2 do
    t[colliders[i]] = i * 13
  end
  for i = 1, #colliders do
    local want = (i % 2 == 0) and (i * 13) or (i * 11)
    if t[colliders[i]] ~= want then bad = bad + 1 end
  end
  h.eq(bad, 0, "reinserted colliding keys keep their values")
end

-- Mixed hash keys exercise lj_tab_setstr(), lj_tab_setinth() and the generic
-- lj_tab_set() path, including table/function/boolean keys. Insertions,
-- overwrites, deletes and reinsertions span several hash-part growths.
local function mixed_keys(rounds, n)
  local sum, count = 0, 0
  local f1 = function() return 1 end
  local keyobjs = {}
  for i = 1, n do keyobjs[i] = {} end
  local t = {}
  for r = 1, rounds do
    for i = 1, n do
      local si = "mk_" .. r .. "_" .. i
      t[si] = i * 3 + r
      t[1000000 + i] = i * 5 + r
      t[-i] = i * 7 + r
      t[1.5 * i + 0.25] = i * 11 + r
      t[keyobjs[i]] = i * 13 + r
    end
    t[true] = 17 + r
    t[false] = 19 + r
    t[f1] = 23 + r
    for i = 1, n, 2 do
      t["mk_" .. r .. "_" .. i] = nil
      t[1000000 + i] = nil
    end
    for i = 1, n do
      local si = "mk_" .. r .. "_" .. i
      sum = sum + (t[si] or 0) + (t[1000000 + i] or 0)
      sum = sum + t[-i] + t[1.5 * i + 0.25] + t[keyobjs[i]]
    end
    for i = 1, n, 2 do
      t["mk_" .. r .. "_" .. i] = i * 17 + r
      t[1000000 + i] = i * 19 + r
    end
    for k, v in pairs(t) do
      count = count + 1
      if type(k) == "string" then sum = sum + #k end
    end
  end
  return sum * 100000 + count
end

local mixed = mixed_keys(1, 300)
h.ok(mixed > 0, "mixed key insertion produced values")
h.eq(h.jit_consistent(mixed_keys, "mixed table keys", 2, 120),
     mixed_keys(2, 120), "mixed keys JIT/interpreter parity")

-- Deleting and reinserting across a fresh mixed table checks that reinsertion
-- after a nil gap lands in the right chain rather than reusing a stale node.
do
  local t = {}
  local keys = {}
  for i = 1, 500 do
    local k = "gap:" .. i
    keys[i] = k
    t[k] = i
  end
  for i = 1, 500, 3 do t[keys[i]] = nil end
  local c = 0
  for _ in pairs(t) do c = c + 1 end
  h.eq(c, 500 - 167, "table count after deleting every third string key")
  for i = 1, 500, 3 do t[keys[i]] = i * 1000 end
  local bad = 0
  for i = 1, 500 do
    local want = (i % 3 == 1) and i * 1000 or i
    if t[keys[i]] ~= want then bad = bad + 1 end
  end
  h.eq(bad, 0, "reinserted string keys after gaps keep values")
end

h.done()
