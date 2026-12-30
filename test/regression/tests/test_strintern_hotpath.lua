-- Regression: specialized intern hit/miss paths in src/lj_str.c / lj_str.h /
-- lj_obj.h. Short (1..8), medium (9..32) and long (>32) keys share the
-- direct-mapped hit cache but have separate validation/lookup helpers, a
-- per-chain secondary-hash marker, packed GCstr header writes and a compact
-- per-class short-string pool. These paths must preserve interning identity,
-- payload comparisons (including embedded NULs and same-signature keys),
-- secondary-hash chain handling through grow/shrink, GC sweep/resurrection of
-- cached strings, pattern-cache clearing when pooled blocks are reused, and
-- JIT/interpreter parity.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local ffi = require("ffi")
local char, byte, rep, concat = string.char, string.byte, string.rep, table.concat

local buf = ffi.new("char[256]")

local function fill(len, seed)
  for i = 0, len - 1 do
    buf[i] = (i * 97 + seed * 53 + 11) % 256
  end
end

local function wantbyte(pos, seed)  -- pos is 1-based
  return ((pos - 1) * 97 + seed * 53 + 11) % 256
end

local function fresh(len, seed)
  fill(len, seed)
  return ffi.string(buf, len)
end

local function checkbytes(s, len, seed, what)
  h.eq(#s, len, what .. ": length")
  local ok = true
  for i = 1, len do
    if byte(s, i) ~= wantbyte(i, seed) then
      h.ok(false, ("%s: byte %d of %d"):format(what, i, len))
      ok = false
      break
    end
  end
  if ok then h.ok(true, what .. ": payload") end
end

-- 1. Every helper boundary: short hash 1..8, medium compare 9..32 and long
-- compare >32. Each repeat must return the same interned object.
local lens = {1, 2, 3, 4, 5, 7, 8, 9, 12, 16, 17, 24, 25, 31, 32, 33, 40,
              64, 100}
local held = {}
for n, len in ipairs(lens) do
  local seed = 20 + n * 7
  local s = fresh(len, seed)
  checkbytes(s, len, seed, "boundary create len " .. len)
  held[n] = s
  for r = 1, 3 do
    local again = fresh(len, seed)
    checkbytes(again, len, seed, ("boundary repeat %d len %d"):format(r, len))
    h.ok(rawequal(again, s), ("boundary identity %d len %d"):format(r, len))
  end
end

-- Embedded NULs are significant for all three helpers and the hit cache.
for _, len in ipairs({4, 8, 9, 17, 32, 33, 64}) do
  fill(len, 130 + len)
  buf[0] = 0
  buf[len - 1] = 0
  local a = ffi.string(buf, len)
  local b = ffi.string(buf, len)
  h.ok(rawequal(a, b), "NUL identity len " .. len)
  h.ok(rawequal(ffi.string(buf, len), a), "NUL cache identity len " .. len)
  buf[0] = 1
  local other = ffi.string(buf, len)
  h.ok(not rawequal(a, other), "NUL payload distinct len " .. len)
end

-- 2. Cache-signature collisions: same length, prefix and suffix, different
-- middle bytes. They share one cache slot but must validate the full payload.
local function midkey(len, seed)
  local t = {}
  for i = 1, len do t[i] = char((i < 5 or i > len - 4) and 200 + i % 20
                                 or (seed * 41 + i * 29) % 251) end
  return concat(t)
end
local ma, mb = midkey(24, 1), midkey(24, 2)
h.ok(ma ~= mb, "signature keys distinct")
for i = 1, 80 do
  local seed = (i % 2 == 0) and 1 or 2
  local s = midkey(24, seed)
  h.ok(rawequal(s, seed == 1 and ma or mb),
       "signature collision identity " .. i)
  h.eq(#s, 24, "signature collision length " .. i)
end

-- 3. Activate secondary hashing with the deterministic sparse-hash collider
-- family, then exercise ordinary short/medium/long keys on primary chains
-- while the colliding chain is marked secondary.
local function collider(L)
  return rep("\0", L - 4) ..
         char(L & 255, (L >> 8) & 255, (L >> 16) & 255, (L >> 24) & 255)
end
local coll = {}
for i = 0, 39 do
  local L = 20 + i
  local s = collider(L)
  coll[L] = s
  for r = 1, 2 do
    h.ok(rawequal(collider(L), s), ("collider identity len %d r %d"):format(L, r))
  end
end
for n, len in ipairs(lens) do
  local seed = 20 + n * 7
  local s = held[n]
  for r = 1, 4 do
    local again = fresh(len, seed)
    h.ok(rawequal(again, s), ("secondary-active identity len %d r %d"):format(len, r))
    checkbytes(again, len, seed, ("secondary-active payload len %d r %d"):format(len, r))
  end
end
for i = 0, 39 do
  local L = 20 + i
  local copy = collider(L)
  h.ok(rawequal(copy, coll[L]), "collider after ordinary keys len " .. L)
  h.eq(#copy, L, "collider length after ordinary keys len " .. L)
end

-- Grow and shrink the intern table around both ordinary cached keys and the
-- secondary chain; all retained objects must keep identity and bytes.
local grown = {}
for i = 1, 2400 do
  local k = "hp:" .. i .. ":" .. rep("z", i % 23)
  grown[k] = i
end
h.eq(grown["hp:777:" .. rep("z", 777 % 23)], 777, "grown table lookup")
for n, len in ipairs(lens) do
  local seed = 20 + n * 7
  h.ok(rawequal(fresh(len, seed), held[n]),
       "held identity after grow len " .. len)
  checkbytes(held[n], len, seed, "held payload after grow len " .. len)
end
for i = 0, 39 do
  local L = 20 + i
  h.ok(rawequal(collider(L), coll[L]), "collider identity after grow len " .. L)
end
grown = nil
for _ = 1, 3 do collectgarbage("collect") end
for n, len in ipairs(lens) do
  h.ok(rawequal(fresh(len, 20 + n * 7), held[n]),
       "held identity after shrink len " .. len)
end
for i = 0, 39 do
  local L = 20 + i
  h.ok(rawequal(collider(L), coll[L]), "collider identity after shrink len " .. L)
end

-- 4. Sweep/recycle behavior: cached dead strings are invalidated by recycling;
-- freshly interned equal bytes must not alias a pooled block, and pattern
-- result bits cached in hashalg must be cleared for the reused block.
local function recycle_round(len, seed, what)
  do
    local old = fresh(len, seed)
    h.ok(rawequal(fresh(len, seed), old), what .. ": pre-cache identity")
  end
  for _ = 1, 3 do collectgarbage("collect") end
  local again = fresh(len, seed)
  checkbytes(again, len, seed, what .. ": re-intern old bytes")
  local moved = fresh(len, seed + 1)
  checkbytes(moved, len, seed + 1, what .. ": new bytes")
  h.ok(not rawequal(again, moved), what .. ": distinct objects")
  h.ok(rawequal(fresh(len, seed), again), what .. ": old identity")
  h.ok(rawequal(fresh(len, seed + 1), moved), what .. ": new identity")
end
for _, len in ipairs({1, 4, 8, 9, 16, 17, 24, 32, 33, 64, 100}) do
  for r = 1, 2 do
    local seed = 180 + len * 3 + r * 13
    while wantbyte(1, seed) < 128 do seed = seed + 1 end
    recycle_round(len, seed, ("recycle len %d r %d"):format(len, r))
  end
end

-- Pattern-cache bits live in the same header byte as the arena/cached flags.
-- Sweeping and reusing a block must recompute them for the new payload.
for _, len in ipairs({8, 17, 24, 32, 40}) do
  for cycle = 1, 6 do
    local p = rep("%", len)
    local zero = string.find(p, "%d", 1)
    h.eq(zero, nil, ("pattern old string len %d cycle %d"):format(len, cycle))
    p = nil
    for _ = 1, 2 do collectgarbage("collect") end
    local t = {}
    for k = 1, 40 do t[k] = char(65 + k % 26) end
    local s = concat(t):sub(1, len)
    local first = string.find(s, "A", 1, true)
    local pat = string.find(s, "%d")
    h.eq(pat, nil, ("recycled plain string has no digits len %d cycle %d"):format(len, cycle))
    h.eq(string.find(s, "A", 1, true), first,
         ("recycled plain string fixed find len %d cycle %d"):format(len, cycle))
  end
end

-- Incremental steps across the string-sweep phase while re-interning keys that
-- were previously cached as dead strings.
local live = {}
for i = 1, 600 do
  local k = "live:" .. i .. ":" .. rep("q", i % 17)
  live[k] = i
  if i % 7 == 0 then collectgarbage("step", 1) end
end
for round = 1, 25 do
  do
    local old = fresh(9 + (round % 20), 200 + round)
    h.ok(rawequal(fresh(9 + (round % 20), 200 + round), old),
         "step pre-cache " .. round)
  end
  for _ = 1, 3 do collectgarbage("step", 1) end
  local again = fresh(9 + (round % 20), 200 + round)
  checkbytes(again, 9 + (round % 20), 200 + round, "step re-intern " .. round)
end
local bad = 0
for i = 1, 600 do
  local k = "live:" .. i .. ":" .. rep("q", i % 17)
  if live[k] ~= i then bad = bad + 1 end
end
h.eq(bad, 0, "live keys survive incremental string steps")

-- 5. JIT and interpreter agree while all three intern helpers and secondary
-- hashing are exercised.
local function work(n)
  local t, acc = {}, 0
  for i = 1, n do
    local len = 1 + (i % 40)
    fill(len, i % 251)
    local s = ffi.string(buf, len)
    local s2 = ffi.string(buf, len)
    t[s] = (t[s] or 0) + 1
    acc = acc + #s + (rawequal(s, s2) and 1 or 0)
  end
  for k, v in pairs(t) do acc = acc + #k * v end
  return acc
end
h.jit_consistent(work, "intern hot paths under JIT", 500)

h.done()
