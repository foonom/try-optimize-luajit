-- Regression: direct-mapped intern hit cache in src/lj_str.c / lj_str.h /
-- lj_obj.h. A cached GCstr pointer indexed by a cheap content signature
-- returns the interned object before hashing or walking the intern table, so
-- it must preserve interning identity and payloads for short and long
-- strings, survive signature collisions, table resizes and rehashes, and be
-- invalidated when a swept string block is recycled.
--
-- The reuse test is the important one: a dead cached block goes back on the
-- string pool free list. If the cache still pointed at it, re-interning its
-- old bytes would hand out that pooled block, and allocating another string
-- of the same size class would immediately overwrite the returned value.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local ffi = require("ffi")
local char, byte, sub, concat, format =
  string.char, string.byte, string.sub, table.concat, string.format

local buf = ffi.new("char[512]")

local function fill(len, seed)
  for i = 0, len - 1 do
    buf[i] = (i * 151 + seed * 37) % 256
  end
end

local function wantbyte(pos, seed)  -- pos is 1-based
  return ((pos - 1) * 151 + seed * 37) % 256
end

local function fresh(len, seed)
  fill(len, seed)
  return ffi.string(buf, len)
end

local function check(s, len, seed, what)
  h.eq(#s, len, what .. ": length")
  for i = 1, len do
    if byte(s, i) ~= wantbyte(i, seed) then
      h.ok(false, ("%s: byte %d of %d"):format(what, i, len))
      return
    end
  end
  h.eq(sub(s, 1, len), s, what .. ": own slice")
  h.eq(sub(s, len + 1), "", what .. ": empty tail")
end

-- 1. Lengths across the short-hash (1..8), inline-compare (<=32) and memcmp
-- (>32) paths. Each fresh construction must intern to the same object, both
-- on the creation path and on the repeated chain-hit/cache-hit paths, and
-- every byte must match the generator.
local lens = {0, 1, 2, 3, 4, 7, 8, 9, 12, 16, 17, 24, 25, 31, 32, 33, 48,
              63, 64, 100, 255, 300}
local held, held_seed = {}, {}
for n, len in ipairs(lens) do
  local seed = n * 7
  local s = fresh(len, seed)
  check(s, len, seed, "initial len " .. len)
  held[n], held_seed[n] = s, seed
  for rep = 1, 8 do
    local copy = fresh(len, seed)
    check(copy, len, seed, ("repeat %d len %d"):format(rep, len))
    h.ok(rawequal(copy, s),
         ("repeat %d len %d keeps one interned object"):format(rep, len))
  end
end

-- Equal contents from different producers (Lua literals, concatenation,
-- string.rep and format) still intern to one object.
h.ok(rawequal("hello", ("hel" .. "lo")), "concat interns a literal")
h.ok(rawequal("hello", sub("say hello!", 5, 9)), "sub interns a literal")
h.ok(rawequal("ababab", ("ab"):rep(3)), "rep interns a literal")
h.ok(rawequal("12345", tostring(12345)), "tostring interns a literal")
h.ok(rawequal("12345", format("%d", 12345)), "format interns a literal")
-- Embedded NULs are payload, not terminators, on both the short and long
-- compare paths.
for _, len in ipairs({1, 4, 8, 17, 33}) do
  local a = fresh(len, 200 + len)
  local b = fresh(len, 200 + len)
  h.ok(rawequal(a, b), "embedded-NUL string interned at len " .. len)
  h.eq(a, b, "embedded-NUL string equal at len " .. len)
  local other = fresh(len, 201 + len)
  h.ok(a ~= other, "different payload stays distinct at len " .. len)
end

-- 2. More distinct keys than cache slots, with deliberate index collisions and
-- evictions. Keys encode a serial number in their first two bytes so every
-- generated payload is unique; each is interned three times (create, populate
-- cache, then hit or evict) and must always come back as the same object with
-- exactly its own bytes.
local NK = 3000
local keys, klen = {}, {}
for i = 1, NK do
  local len = 2 + (i % 16)  -- 2..17 bytes
  buf[0] = i % 256
  buf[1] = math.floor(i / 256) % 256
  for j = 2, len - 1 do
    buf[j] = (j * 89 + i * 17) % 256
  end
  keys[i] = ffi.string(buf, len)
  klen[i] = len
end
local function check_key(i, what)
  local len = klen[i]
  buf[0] = i % 256
  buf[1] = math.floor(i / 256) % 256
  for j = 2, len - 1 do
    buf[j] = (j * 89 + i * 17) % 256
  end
  local k = ffi.string(buf, len)
  h.ok(rawequal(k, keys[i]), what .. ": identity for key " .. i)
  h.eq(byte(k, 1), i % 256, what .. ": low byte for key " .. i)
  h.eq(byte(k, 2), math.floor(i / 256) % 256,
       what .. ": high byte for key " .. i)
  for j = 2, len - 1 do
    if byte(k, j + 1) ~= (j * 89 + i * 17) % 256 then
      h.ok(false, what .. ": payload byte for key " .. i)
      break
    end
  end
end
for rep = 1, 3 do
  for i = 1, NK do check_key(i, "collision pass " .. rep) end
end
-- Table-key lookup through the same cached objects.
local keymap = {}
for i = 1, NK do keymap[keys[i]] = i end
for i = 1, NK, 7 do
  check_key(i, "table lookup")
  h.eq(keymap[keys[i]], i, "table value for key " .. i)
end

-- 3. Force GC sweeps and string-block recycling. Populate the cache with a
-- batch of dead strings (second interning call makes a chain hit), collect
-- them so the sweep recycles their blocks, then re-intern their old bytes and
-- allocate same-class strings with different bytes. A returned stale pooled
-- block would be overwritten by the following allocation and fail the check.
local function reuse_round(len, seed)
  do
    local old = fresh(len, seed)
    h.ok(rawequal(fresh(len, seed), old),
         ("reuse pre-cache len %d"):format(len))
  end
  for _ = 1, 3 do collectgarbage("collect") end

  local again = fresh(len, seed)
  check(again, len, seed, ("re-intern old bytes len %d"):format(len))
  local moved = fresh(len, seed + 1)
  check(moved, len, seed + 1, ("new bytes len %d"):format(len))
  check(again, len, seed, ("old value survives reuse len %d"):format(len))
  h.ok(not rawequal(again, moved),
       ("different payload after recycle len %d"):format(len))
  h.ok(rawequal(fresh(len, seed), again),
       ("old key stays interned len %d"):format(len))
  h.ok(rawequal(fresh(len, seed + 1), moved),
       ("new key stays interned len %d"):format(len))
end
for _, len in ipairs({1, 2, 3, 4, 8, 9, 16, 17, 32, 33, 64, 100, 255}) do
  for r = 1, 3 do
    -- Keep the first byte high so a one-byte payload cannot coincide with a
    -- literal kept alive by this test source itself.
    local seed = 170 + len * 3 + r * 11
    while wantbyte(1, seed) < 128 do seed = seed + 1 end
    reuse_round(len, seed)
  end
end
-- Sweeping and recycling must not disturb cached live strings either.
for _ = 1, 2 do collectgarbage("collect") end
for n, len in ipairs(lens) do
  check(held[n], len, held_seed[n], "live after sweep len " .. len)
  h.ok(rawequal(fresh(len, held_seed[n]), held[n]),
       "live identity after sweep len " .. len)
end

-- 4. Churn enough unique keys to grow (and later shrink) the intern table,
-- exercising lj_str_resize() and the security rehash path that clears the
-- cache. Retained keys must keep identity, bytes and table values.
local churn = {}
for i = 1, 20000 do
  local key = "churn:" .. i .. ":" .. string.rep("x", i % 13)
  churn[key] = i
end
local churn_n = 0
for _ in pairs(churn) do churn_n = churn_n + 1 end
h.eq(churn_n, 20000, "churn table size")
for n, len in ipairs(lens) do
  check(held[n], len, held_seed[n], "held after table growth len " .. len)
  h.ok(rawequal(fresh(len, held_seed[n]), held[n]),
       "held identity after table growth len " .. len)
end
for i = 1, 20000, 97 do
  local key = "churn:" .. i .. ":" .. string.rep("x", i % 13)
  h.eq(churn[key], i, "retained churn key " .. i)
end
churn = nil
for _ = 1, 4 do collectgarbage("collect") end
for n, len in ipairs(lens) do
  h.ok(rawequal(fresh(len, held_seed[n]), held[n]),
       "held identity after table shrink len " .. len)
end
-- Small live set after the churn, with repeated cache hits.
for i = 1, 300 do
  local len = 2 + i % 12
  local s = fresh(len, i % 256)
  local s2 = fresh(len, i % 256)
  h.ok(rawequal(s, s2), "post-churn intern identity " .. i)
  h.eq(#s, len, "post-churn intern length " .. i)
end

-- 5. Same work under the JIT and interpreter must agree.
local function work(n)
  local t, acc = {}, 0
  for i = 1, n do
    local len = 2 + (i % 15)
    buf[0] = i % 256
    buf[1] = math.floor(i / 256) % 256
    for j = 2, len - 1 do buf[j] = (j * 31 + i * 7) % 256 end
    local k = ffi.string(buf, len)
    local k2 = ffi.string(buf, len)
    t[k] = (t[k] or 0) + 1
    acc = acc + #k + (rawequal(k, k2) and 1 or 0)
  end
  for k, v in pairs(t) do acc = acc + #k * v end
  return acc
end
h.jit_consistent(work, "intern cache work", 600)

h.done()
