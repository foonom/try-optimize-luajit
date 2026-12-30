-- Regression: the intern hit cache is indexed by a cheap content signature,
-- not by the seeded chain hash. For keys over 8 bytes the signature reads only
-- the first/last four bytes and the length, so two different strings can
-- select the same Direct-mapped slot. The slot must still validate length and
-- full payload, keep both interned identities distinct, and invalidate only
-- the matching pointer when a swept block is recycled even if another string
-- with the same signature overwrote its slot.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local ffi = require("ffi")

local buf = ffi.new("char[64]")
local function byte_at(i, seed)
  if i < 4 then
    return 201 + i
  elseif i >= 20 then
    return 211 + (i - 20)
  else
    return (seed * 37 + i * 53) % 251 + 1
  end
end

local function make(seed)
  for i = 0, 23 do buf[i] = byte_at(i, seed) end
  return ffi.string(buf, 24)
end

local function checkbytes(s, seed, what)
  h.eq(#s, 24, what .. ": length")
  local ok = true
  for i = 1, 24 do
    if s:byte(i) ~= byte_at(i - 1, seed) then
      h.ok(false, ("%s: byte %d"):format(what, i))
      ok = false
      break
    end
  end
  if ok then h.ok(true, what .. ": bytes") end
end

-- A and B share length, first four bytes and last four bytes, so they have
-- the same content signature and cache index, but different middle bytes.
local a, b = make(1), make(2)
h.ok(a ~= b, "same-signature strings are distinct")
checkbytes(a, 1, "A initial")
checkbytes(b, 2, "B initial")

-- First repeat is a chain hit that caches the string, second is a cache hit.
h.ok(rawequal(a, make(1)), "A chain-hit identity")
h.ok(rawequal(a, make(1)), "A cache-hit identity")
h.ok(rawequal(b, make(2)), "B chain-hit identity")
h.ok(rawequal(b, make(2)), "B cache-hit identity after A")
h.ok(a ~= b, "same-signature objects stay distinct after caching")

-- Alternating lookups share one slot and must never alias or corrupt bytes.
for i = 1, 400 do
  local seed = (i % 2 == 0) and 1 or 2
  local s = make(seed)
  h.ok(rawequal(s, seed == 1 and a or b),
       ("alternating collision identity %d"):format(i))
  if i % 40 == 0 then checkbytes(s, seed, "alternating collision") end
end

-- Both keys must coexist in a table even though they share a cache slot.
local map = {[a] = 11, [b] = 22}
h.eq(map[make(1)], 11, "A table key lookup")
h.eq(map[make(2)], 22, "B table key lookup")
h.eq(map[a], 11, "A direct lookup")
h.eq(map[b], 22, "B direct lookup")

-- Overwrite a cached slot with B, then let A die and sweep. A's recycle must
-- not clear B's slot; same-class allocations must not hand out a stale A.
do
  local olda = make(10)
  h.ok(rawequal(olda, make(10)), "oldA cached")
  local oldb = make(11)
  h.ok(rawequal(oldb, make(11)), "oldB cached in same slot")
  h.ok(olda ~= oldb, "oldA and oldB distinct")
  olda = nil
  collectgarbage("collect")
  collectgarbage("collect")
  collectgarbage("collect")
  local keep = make(11)
  h.ok(rawequal(keep, oldb), "overwritten slot survives oldA sweep")
  checkbytes(keep, 11, "surviving oldB")
  -- Churn same-class strings to force reuse of the pooled oldA block.
  local trash = {}
  for i = 1, 200 do trash[i] = make(100 + i) end
  h.ok(rawequal(make(11), oldb), "oldB identity after same-class churn")
  checkbytes(oldb, 11, "oldB bytes after same-class churn")
  h.ok(trash[1] ~= trash[2], "churn strings stay distinct")
  -- Re-interning oldA's bytes must not return the recycled block or oldB.
  local newa = make(10)
  h.ok(newa ~= oldb, "newA != oldB")
  h.ok(rawequal(make(10), newa), "newA re-intern identity")
  checkbytes(newa, 10, "newA after churn")
end

-- A cached slot whose owner dies without being overwritten is cleared by the
-- sweep; re-interning the bytes after GC and then allocating a colliding
-- string must keep both payloads intact.
do
  local dead = make(20)
  h.ok(rawequal(dead, make(20)), "dead string cached")
  dead = nil
  collectgarbage("collect")
  collectgarbage("collect")
  local again = make(20)
  checkbytes(again, 20, "re-interned after cache recycle")
  local coll = make(21)
  checkbytes(coll, 21, "colliding allocation after recycle")
  h.ok(again ~= coll, "recycled and colliding stay distinct")
  local trashed = {}
  for i = 1, 120 do trashed[i] = make(200 + i) end
  checkbytes(again, 20, "re-interned survives colliding allocations")
  checkbytes(coll, 21, "colliding string survives allocations")
  h.ok(rawequal(make(20), again), "re-interned identity survives")
  h.ok(rawequal(make(21), coll), "colliding identity survives")
end

-- Grow and shrink the intern table around live colliding cache entries.
local churn = {}
for i = 1, 6000 do
  churn["sigchurn:" .. i .. ":" .. string.rep("y", i % 19)] = i
end
local n = 0
for _ in pairs(churn) do n = n + 1 end
h.eq(n, 6000, "churn table size")
for i = 1, 60 do
  local s = make((i % 2 == 0) and 1 or 2)
  if i % 2 == 0 then
    h.ok(rawequal(s, a), "collision A after table growth")
  else
    h.ok(rawequal(s, b), "collision B after table growth")
  end
end
checkbytes(a, 1, "A after growth")
checkbytes(b, 2, "B after growth")
churn = nil
for _ = 1, 3 do collectgarbage("collect") end
h.ok(rawequal(make(1), a), "A identity after shrink")
h.ok(rawequal(make(2), b), "B identity after shrink")
checkbytes(a, 1, "A after shrink")
checkbytes(b, 2, "B after shrink")

-- Same work under JIT and interpreter must agree.
local ba, bb = ffi.new("char[24]"), ffi.new("char[24]")
for i = 0, 23 do
  ba[i] = byte_at(i, 1)
  bb[i] = byte_at(i, 2)
end
local function work(count)
  local t, acc = {}, 0
  for i = 1, count do
    local src = (i % 2 == 0) and ba or bb
    local k = ffi.string(src, 24)
    local k2 = ffi.string(src, 24)
    t[k] = (t[k] or 0) + 1
    acc = acc + #k + (rawequal(k, k2) and 1 or 0)
  end
  for k, v in pairs(t) do
    acc = acc + #k * v + ((rawequal(k, a) and 1) or (rawequal(k, b) and 2) or 0) * v
  end
  return acc
end
h.jit_consistent(work, "signature collision under JIT", 500)

h.done()
