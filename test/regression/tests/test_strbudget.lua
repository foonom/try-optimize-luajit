-- Regression: string churn beyond the default block-pool budget and across
-- interning-table resizes (src/lj_str.c pool, src/lj_obj.h state, src/lj_gc.c
-- shrink decision).
--
-- The block pool now starts with a modest retention budget and doubles it on
-- demand when a sweep keeps overflowing it, so a workload that builds far
-- more short strings per GC cycle than the initial budget can hold must still
-- get every recycled block back with exactly the requested payload. A block
-- that is reused for a different length would otherwise expose stale bytes,
-- so this test rebuilds thousands of strings of many lengths after forcing
-- each round's dead strings through the sweep, and compares a sample against
-- the generator formula as well as checking interning identity and table
-- keys.
--
-- The interning table shrink is also gated on the cycle's peak occupancy: a
-- table that was filled by short-lived churn must not be halved and regrown
-- every cycle. That is a policy change, not an observable API, so the test
-- pins its two correct states instead: strings stay interned and findable
-- while the table grows and shrinks, and once a large live set is dropped the
-- table still converges back to a small accounted size (it is not pinned).
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local byte, sub, char, concat = string.byte, string.sub, string.char,
  table.concat
local floor = math.floor

-- Deterministic byte pattern with embedded NULs and every byte value. The
-- first two bytes encode the seed, so distinct (len, seed) pairs used as keys
-- are distinct byte sequences even when a shorter string is a prefix of a
-- longer one.
local function make(len, seed)
  local t = {}
  if len >= 1 then t[1] = char(seed % 256) end
  if len >= 2 then t[2] = char(floor(seed / 256) % 256) end
  for i = 3, len do
    t[i] = char((i * 67 + seed * 41) % 256)
  end
  return concat(t)
end

local function wantbyte(pos, seed)
  if pos == 1 then return seed % 256 end
  if pos == 2 then return floor(seed / 256) % 256 end
  return (pos * 67 + seed * 41) % 256
end

local function check(s, len, seed, what)
  h.eq(#s, len, what .. ": length")
  if len > 0 then
    h.eq(byte(s, 1), wantbyte(1, seed), what .. ": first byte")
    h.eq(byte(s, len), wantbyte(len, seed), what .. ": last byte")
    local mid = floor((len + 1) / 2)
    h.eq(byte(s, mid), wantbyte(mid, seed), what .. ": middle byte")
  end
  h.eq(sub(s, 1, len), s, what .. ": own substring")
  h.eq(sub(s, len + 1), "", what .. ": empty tail")
end

-- Lengths cover the small pooled classes, the 1 KB class boundary and a
-- string that is too large for the pool (it must still be freed correctly).
local lens = {}
for len = 0, 40 do lens[#lens + 1] = len end
for _, len in ipairs({64, 80, 127, 128, 200, 255, 256, 400, 511, 512, 700,
                      900, 1000, 2000}) do
  lens[#lens + 1] = len
end

-- Each cycle builds well over a megabyte of short strings at the average
-- length, so its sweep overflows the initial 256 KB budget. Ten consecutive
-- overflowing sweeps are enough to cross the growth gate and exercise the
-- larger budget for the last cycles.
local NSTR = 6000
local CYCLES = 10
local klen, kseed, kval = {}, {}, {}
local nkey = 0

local base = collectgarbage("count")
for cycle = 1, CYCLES do
  local live = {}
  for i = 1, NSTR do
    local len = lens[(i - 1) % #lens + 1]
    local seed = cycle * 131 + i
    local s = make(len, seed)
    check(s, len, seed,
          ("cycle %d string %d (len %d)"):format(cycle, i, len))
    live[i] = s
    -- Seeds are far below 2^16, so the encoded seed makes every len >= 2
    -- key a distinct byte sequence.
    if i % 211 == 0 and len >= 2 then
      nkey = nkey + 1
      klen[nkey], kseed[nkey], kval[nkey] = len, seed, cycle * 100000 + i
      h.eq(s, make(len, seed), "equal bytes intern at cycle " .. cycle)
    end
  end

  -- A fresh construction of the same bytes must be the same object, which
  -- also proves the recycled block holds the requested payload.
  for i = 1, NSTR, 173 do
    local len = lens[(i - 1) % #lens + 1]
    local seed = cycle * 131 + i
    h.ok(rawequal(make(len, seed), live[i]),
         ("fresh copy is interned at cycle %d string %d"):format(cycle, i))
  end

  live = nil
  collectgarbage("collect")  -- sweep this cycle's dead strings into the pool
end

-- Now that the churn has stopped, a few quiet cycles let the table shrink
-- again. The retained key metadata and the still-live key strings account for
-- a few tens of KB; a pool that failed to count recycled blocks as freed
-- would add whole cycles' worth of dead strings here.
for _ = 1, 4 do collectgarbage("collect") end
h.ok(collectgarbage("count") < base + 256,
     "churn above the pool budget does not grow in-use memory")

-- Every string that was retained as a table key must still be found by a
-- fresh equal construction after the resizes, i.e. the churn left the
-- intern table consistent.
local keys = {}
for k = 1, nkey do
  keys[make(klen[k], kseed[k])] = kval[k]
end
local nkeys = 0
for _ in pairs(keys) do
  nkeys = nkeys + 1
end
h.eq(nkeys, nkey, "retained key table has one entry per key")
for k = 1, nkey do
  h.eq(keys[make(klen[k], kseed[k])], kval[k],
       "key lookup after pool growth and table shrink")
end

-- A large one-shot live set must not pin the intern table: after it is
-- dropped the accounted memory has to come back down (six cycles cover the
-- one-cycle peak delay and the halving steps).
local function build_unique(n)
  local t = {}
  for i = 1, n do
    t[i] = "unique:" .. i .. ":" .. string.rep("z", i % 17)
  end
  return t
end
local before = collectgarbage("count")
local big = build_unique(150000)
h.ok(collectgarbage("count") > before + 2000, "large live set grows the table")
big = nil
for _ = 1, 6 do collectgarbage("collect") end
h.ok(collectgarbage("count") < before + 512,
     "dropped live set lets the string table shrink again")

-- Interning still works after all of the above.
local a, b = make(17, 4242), make(17, 4242)
h.ok(rawequal(a, b), "equal bytes are one interned string")
h.ok(not rawequal(a, make(17, 4243)), "different bytes stay distinct")

h.done()
