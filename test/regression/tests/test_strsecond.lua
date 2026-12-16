-- Regression: primary-only intern lookups and the secondary-hash marker
-- (src/lj_str.c, lj_str_new / lj_str_rehash_chain / lj_str_resize).
--
-- lj_str_new() now only tests the low-bit marker of a chain head when
-- g->str.second is set, and walks a primary-only loop otherwise. A table that
-- has switched to secondary hashing must still resolve every string through
-- its dense hash, reject more than LJ_STR_MAXCOLL collisions with a rehash,
-- preserve the marker across resizes and revert cleanly to primary hashing
-- when a resize recomputes newsecond as zero.
--
-- A deterministic collision family is easy to build for the sparse ARX hash:
-- for a key of length L >= 20 with the first, quarter, half and tail u32
-- fields all equal to chosen constants (zero except the tail, which is L),
-- the seed-dependent term len ^ seed ^ tail cancels to seed and every length
-- hashes to the same value. More than 32 such keys force lj_str_rehash_chain()
-- on the next miss, selecting secondary hashing.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local char, rep, concat = string.char, string.rep, table.concat

local function collider(L)
  return rep("\0", L - 4) ..
         char(L & 255, (L >> 8) & 255, (L >> 16) & 255, (L >> 24) & 255)
end

local function count(t)
  local n = 0
  for _ in pairs(t) do n = n + 1 end
  return n
end

-- 1. Primary-only table: equal keys keep identity and unequal keys stay
-- distinct before any secondary chain exists.
local primary = {}
for i = 1, 200 do
  local s = "primary:" .. i .. ":" .. rep("p", i % 17)
  primary[s] = i
  h.ok(rawequal("primary:" .. i .. ":" .. rep("p", i % 17), s),
       "primary identity " .. i)
end
h.eq(count(primary), 200, "primary table keys")
for i = 1, 200 do
  h.eq(primary["primary:" .. i .. ":" .. rep("p", i % 17)], i,
       "primary lookup " .. i)
end
primary = nil

-- 2. Build 40 colliding keys of distinct lengths 20..59 (> MAXCOLL=32).
-- Inserting past the limit rehashes the chain and sets g->str.second. Every
-- key must keep its identity and value through the rehash, and re-interning
-- an equal copy must return the same object.
local orig, live = {}, {}
for i = 0, 39 do
  local L = 20 + i
  local s = collider(L)
  h.eq(#s, L, "collider length " .. L)
  orig[L] = s
  live[s] = i + 1
end
h.eq(count(live), 40, "all distinct collider keys are interned")
for i = 0, 39 do
  local L = 20 + i
  local fresh = collider(L)
  h.ok(rawequal(fresh, orig[L]), "collider identity after rehash " .. L)
  h.eq(live[fresh], i + 1, "collider table value after rehash " .. L)
  h.eq(#fresh, L, "collider content length after rehash " .. L)
end
-- A new colliding key inserted after the rehash goes through the secondary
-- path (the original primary bucket carries the low-bit marker) and must be
-- distinct from the existing family.
local extra = collider(120)
h.ok(not rawequal(extra, orig[20]), "new collider is distinct")
live[extra] = 41
h.eq(live[collider(120)], 41, "post-rehash collider lookup")
h.eq(live[collider(20)], 1, "existing collider survives new insertion")

-- 3. Grow the intern table while secondary hashing is active. The colliding
-- family still exceeds MAXCOLL in primary buckets, so the resize must keep
-- newsecond set and every string must still resolve.
local grown = {}
for i = 1, 3000 do
  local k = "grown:" .. i .. ":" .. rep("g", i % 19)
  grown[k] = i
end
h.eq(count(grown), 3000, "grown keys distinct")
for i = 1, 3000, 37 do
  h.eq(grown["grown:" .. i .. ":" .. rep("g", i % 19)], i,
       "grown key after secondary resize " .. i)
end
for i = 0, 39 do
  local L = 20 + i
  local fresh = collider(L)
  h.ok(rawequal(fresh, orig[L]), "collider identity after grow " .. L)
  h.eq(live[fresh], i + 1, "collider value after grow " .. L)
end

-- 4. Shrink the table with only 20 colliding keys live: the primary chain
-- count is now <= MAXCOLL, so resize recomputes newsecond=0 and converts the
-- remaining dense-hashed family members back to the primary hash.
for i = 0, 39, 2 do
  live[orig[20 + i]] = nil
  orig[20 + i] = nil
end
grown = nil
for _ = 1, 16 do collectgarbage("collect") end
local kept = 0
for i = 1, 39, 2 do
  local L = 20 + i
  local fresh = collider(L)
  h.ok(rawequal(fresh, orig[L]), "reverted collider identity " .. L)
  h.eq(live[fresh], i + 1, "reverted collider value " .. L)
  kept = kept + 1
end
h.eq(kept, 20, "exactly the odd-index colliders remain")
h.eq(live[collider(20)], nil, "dropped collider stays absent")
h.eq(live[collider(21)], 2, "retained collider stays present")

-- 5. From the primary-only state, add a second 40-key colliding batch
-- (lengths 80..119, same zero-field recipe). Crossing MAXCOLL again must
-- rehash the chain and switch back to secondary hashing without disturbing
-- the keys that survived the shrink.
local second, orig2 = {}, {}
for i = 0, 39 do
  local L = 80 + i
  local s = collider(L)
  orig2[L] = s
  second[s] = L
end
h.eq(count(second), 40, "second collider batch distinct")
for i = 0, 39 do
  local L = 80 + i
  local fresh = collider(L)
  h.ok(rawequal(fresh, orig2[L]), "second batch identity " .. L)
  h.eq(second[fresh], L, "second batch value " .. L)
end
for i = 1, 39, 2 do
  local L = 20 + i
  h.ok(rawequal(collider(L), orig[L]), "first family survives second rehash " .. L)
  h.eq(live[collider(L)], i + 1, "first family value after second rehash " .. L)
end

-- 6. JIT/interpreter parity while interning the collision recipe.
local function build(tag)
  local acc = 0
  for i = 0, 19 do
    local L = 20 + i + tag
    local s = collider(L)
    acc = acc + #s + s:byte(1) + s:byte(#s)
  end
  return acc
end
h.jit_consistent(build, "collider interning under JIT", 0)

h.done()
