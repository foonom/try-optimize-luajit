-- Regression: the split intern miss paths in src/lj_str.c.
-- lj_str_new() handles keys <= 32 bytes through lj_str_new_miss() and longer
-- keys through lj_str_new_long()/lj_str_new_miss_long(). When g->str.second is
-- active both cold helpers delegate to lj_str_new_miss_second(), which must
-- search primary chains, dense-hashed chains and the page-boundary cache slot
-- without changing hashes, sid assignment, dead-string rescue or GC recycling.
--
-- Keys are built through a non-string ffi buffer so every lookup starts at
-- lj_str_new() rather than a pre-interned Lua literal. The test crosses the
-- 8-byte short-hash boundary, the 32/33-byte short/long split and embedded
-- NUL payloads, then forces secondary hashing with the deterministic collider
-- family before repeating the work and recycling cached blocks.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local ffi = require("ffi")
local char, byte, sub, rep, concat =
  string.char, string.byte, string.sub, string.rep, table.concat

local buf = ffi.new("char[512]")

local function fill(len, seed)
  for i = 0, len - 1 do
    buf[i] = (i * 131 + seed * 47) % 256
  end
end

local function wantbyte(pos, seed)  -- pos is 1-based
  return ((pos - 1) * 131 + seed * 47) % 256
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
  h.ok(true, what .. ": payload")
end

local function repeat_intern(len, seed, what)
  local first = fresh(len, seed)
  check(first, len, seed, what .. " create")
  -- First repeat misses the hit cache and finds the chain entry; the following
  -- repeats exercise the direct-mapped cache slot populated by that miss path.
  for r = 1, 4 do
    local again = fresh(len, seed)
    check(again, len, seed, ("%s repeat %d"):format(what, r))
    h.ok(rawequal(again, first), ("%s repeat %d identity"):format(what, r))
  end
  return first
end

-- 1. Every byte position around the short-hash (1..8), short/long split
-- (<= 32 vs > 32) and long compare boundaries must keep full payload identity.
local boundary_lens = {0, 1, 2, 3, 4, 7, 8, 9, 15, 16, 17, 23, 24, 25,
                       31, 32, 33, 34, 40, 63, 64, 100, 255}
local boundary = {}
for n, len in ipairs(boundary_lens) do
  local seed = 13 + n * 3
  local s = repeat_intern(len, seed, "boundary len " .. len)
  boundary[n] = s
  if len > 0 then
    for _, pos in ipairs({1, math.floor((len + 1) / 2), len}) do
      fill(len, seed)
      buf[pos - 1] = (buf[pos - 1] + 1) % 256
      local other = ffi.string(buf, len)
      h.ok(other ~= s, ("variant len %d pos %d differs"):format(len, pos))
      h.ok(not rawequal(other, s),
           ("variant len %d pos %d is a distinct object"):format(len, pos))
      local t = {[s] = "base", [other] = pos}
      h.eq(t[s], "base", ("base key survives len %d pos %d"):format(len, pos))
      h.eq(t[other], pos, ("variant key survives len %d pos %d"):format(len, pos))
      h.eq(t[fresh(len, seed)], "base",
           ("fresh variant lookup len %d pos %d"):format(len, pos))
    end
  end
end

-- Embedded NULs stay significant on both miss helpers.
for _, len in ipairs({4, 8, 17, 32, 33, 40, 64}) do
  fill(len, 190 + len)
  buf[0] = 0
  buf[len - 1] = 0
  local a = ffi.string(buf, len)
  local b = ffi.string(buf, len)
  h.ok(rawequal(a, b), "NUL string identity len " .. len)
  buf[0] = 1
  local other = ffi.string(buf, len)
  h.ok(not rawequal(a, other), "NUL payload differs len " .. len)
  fill(len, 190 + len)
  buf[0] = 0
  buf[len - 1] = 0
  h.ok(rawequal(ffi.string(buf, len), a), "NUL string re-interns len " .. len)
end

-- 2. Switch the string table to secondary hashing with the sparse-hash
-- collider recipe (lengths 20..59 exceed LJ_STR_MAXCOLL=32).
local function collider(L)
  return rep("\0", L - 4) ..
         char(L & 255, (L >> 8) & 255, (L >> 16) & 255, (L >> 24) & 255)
end

local live, orig = {}, {}
for i = 0, 39 do
  local L = 20 + i
  local s = collider(L)
  orig[L] = s
  live[s] = i + 1
end
for i = 0, 39 do
  local L = 20 + i
  local copy = collider(L)
  h.ok(rawequal(copy, orig[L]), "collider identity " .. L)
  h.eq(live[copy], i + 1, "collider value " .. L)
end

-- 3. With secondary hashing active, ordinary short and long keys traverse
-- lj_str_new_miss_second() on cache misses (hashalg = 0) and must populate
-- the hit cache exactly like the primary-only helpers.
local secondary_short, secondary_long = {}, {}
for _, len in ipairs({1, 3, 4, 8, 9, 16, 17, 24, 25, 31, 32}) do
  secondary_short[len] = repeat_intern(len, 70 + len, "secondary short len " .. len)
end
for _, len in ipairs({33, 34, 40, 48, 64, 100, 200}) do
  secondary_long[len] = repeat_intern(len, 170 + len, "secondary long len " .. len)
end

-- A new key in the dense-hashed collision chain uses hashalg = 1 and must not
-- set STR_CACHED or overwrite its cache slot, while equal copies still find
-- the original object through the secondary chain.
local extra = collider(120)
h.ok(not rawequal(extra, orig[20]), "post-rehash collider distinct")
live[extra] = 41
for r = 1, 4 do
  local copy = collider(120)
  h.ok(rawequal(copy, extra), "post-rehash collider identity " .. r)
  h.eq(live[copy], 41, "post-rehash collider value " .. r)
end
local varied = rep("\1", 116) ..
               char(120, 0, 0, 0)
h.ok(not rawequal(varied, extra), "dense-chain variant is distinct")
h.eq(#varied, 120, "dense-chain variant length")
live[varied] = 42
h.eq(live[collider(120)], 41, "dense-chain original survives variant")
h.eq(live[varied], 42, "dense-chain variant resolves separately")

-- 4. Grow the intern table while secondary hashing is active, which clears
-- the hit cache and moves both primary and dense-hashed chains. Retained keys
-- from all preceding sections must still resolve to their original objects.
local grown = {}
for i = 1, 1600 do
  local k = "sec:" .. i .. ":" .. rep("g", i % 29)
  grown[k] = i
end
h.eq(grown["sec:777:" .. rep("g", 777 % 29)], 777, "grown key lookup")
for n, len in ipairs(boundary_lens) do
  check(boundary[n], len, 13 + n * 3, "boundary after growth len " .. len)
  h.ok(rawequal(fresh(len, 13 + n * 3), boundary[n]),
       "boundary identity after growth len " .. len)
end
for len, s in pairs(secondary_short) do
  h.ok(rawequal(fresh(len, 70 + len), s),
       "secondary short identity after growth len " .. len)
end
for len, s in pairs(secondary_long) do
  h.ok(rawequal(fresh(len, 170 + len), s),
       "secondary long identity after growth len " .. len)
end
for i = 0, 39 do
  local L = 20 + i
  h.ok(rawequal(collider(L), orig[L]), "collider identity after growth " .. L)
  h.eq(live[orig[L]], i + 1, "collider value after growth " .. L)
end

-- 5. Recycle swept blocks whose cache slots were populated through the
-- secondary helper. Re-interning the old bytes must not return a pooled block
-- overwritten by a following same-class allocation.
for _, len in ipairs({12, 33, 40, 80, 160}) do
  local seed = 41 + len
  do
    local old = fresh(len, seed)
    h.ok(rawequal(fresh(len, seed), old),
         ("secondary recycle pre-cache len %d"):format(len))
  end
  for _ = 1, 3 do collectgarbage("collect") end
  local again = fresh(len, seed)
  check(again, len, seed, ("secondary re-intern after sweep len %d"):format(len))
  local moved = fresh(len, seed + 1)
  check(moved, len, seed + 1,
        ("secondary new payload after sweep len %d"):format(len))
  h.ok(not rawequal(again, moved),
       ("secondary old/new payloads distinct len %d"):format(len))
  h.ok(rawequal(fresh(len, seed), again),
       ("secondary old identity len %d"):format(len))
  h.ok(rawequal(fresh(len, seed + 1), moved),
       ("secondary new identity len %d"):format(len))
end

-- 6. JIT and interpreter agree while both miss helpers are in use.
local function work(n)
  local t, acc = {}, 0
  for i = 1, n do
    local s1 = "s" .. i .. ":" .. rep("x", i % 25)
    local s2 = "l" .. i .. ":" .. rep("y", 24 + i % 25)
    t[s1] = (t[s1] or 0) + 1
    t[s2] = (t[s2] or 0) + 2
    acc = acc + #s1 + #s2
    if rawequal(s1, "s" .. i .. ":" .. rep("x", i % 25)) then acc = acc + 1 end
    if rawequal(s2, "l" .. i .. ":" .. rep("y", 24 + i % 25)) then acc = acc + 1 end
  end
  for k, v in pairs(t) do acc = acc + #k * v end
  return acc
end
h.jit_consistent(work, "split intern work under secondary hash", 120)
for len, s in pairs(secondary_short) do
  h.ok(rawequal(fresh(len, 70 + len), s),
       "secondary short identity after JIT len " .. len)
end
for len, s in pairs(secondary_long) do
  h.ok(rawequal(fresh(len, 170 + len), s),
       "secondary long identity after JIT len " .. len)
end

h.done()
