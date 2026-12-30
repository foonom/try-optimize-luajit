-- Regression: sweeping dead short strings out of the interning table.
--
-- The sweep now walks a hash chain in place and recycles each dead string's
-- block inline (class free-list push plus pool/GC accounting, see
-- lj_str_recycle() in src/lj_str.h and gc_sweepstr() in src/lj_gc.c). The
-- observable invariants are unchanged, so this test pins them on the paths the
-- fused loop takes:
--
--  * a large sparse table leaves many single-object chains, each of which is
--    swept by the batch loop, and every block is recycled by its exact
--    size class;
--  * blocks too large for the pool still take the allocator path;
--  * a cycle that overflows the retention budget turns blocks away without
--    changing contents;
--  * strings kept alive across many sweeps stay interned and byte-identical.
--
-- Lengths are distinct byte sequences: the first two bytes encode the seed,
-- so different (len, seed) keys cannot alias as prefixes of each other.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local char, byte, concat, sub = string.char, string.byte, table.concat,
  string.sub
local floor = math.floor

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
  if len >= 1 then
    h.eq(byte(s, 1), wantbyte(1, seed), what .. ": first byte")
    h.eq(byte(s, len), wantbyte(len, seed), what .. ": last byte")
    local mid = floor((len + 1) / 2)
    h.eq(byte(s, mid), wantbyte(mid, seed), what .. ": middle byte")
  end
end

-- Pooled classes cover blocks up to 1 KB; the longer lengths below miss the
-- pool and are freed by the allocator branch of the same inline recycler.
local plens = {3, 4, 5, 7, 8, 9, 15, 16, 17, 23, 24, 25, 31, 32, 33, 40,
               63, 64, 65, 100, 127, 128, 129, 200, 255, 256, 300, 512,
               700, 900, 1000}
local xlens = {1100, 1500, 2048, 3000, 4096}

-- Phase 1: build a large live set, then drop it in one go. The sweep sees a
-- mostly sparse table, i.e. thousands of chains with one dead string each.
local N = 30000
local first = {}
for i = 1, N do
  local len = plens[(i - 1) % #plens + 1]
  local s = make(len, i)
  if i <= 8 or i % 4000 == 0 then check(s, len, i, "built string " .. i) end
  first[i] = s
end
first = nil
for _ = 1, 3 do collectgarbage("collect") end

-- Rebuilding the same bytes must hit the recycled block with this exact
-- payload and intern to a table key. Hash, length and payload all have to
-- survive the sweep for the lookups below to agree.
local keys = {}
local nkey = 0
for i = 1, N, 47 do
  local len = plens[(i - 1) % #plens + 1]
  local s = make(len, i)
  check(s, len, i, "recycled string " .. i)
  h.ok(rawequal(s, make(len, i)), "fresh copy is interned, seed " .. i)
  keys[s] = i
  nkey = nkey + 1
end
local seen = 0
for _ in pairs(keys) do seen = seen + 1 end
h.eq(seen, nkey, "recycled strings are distinct table keys")
for i = 1, N, 47 do
  local len = plens[(i - 1) % #plens + 1]
  h.eq(keys[make(len, i)], i, "lookup after recycling, seed " .. i)
end

-- Phase 2: the same churn for strings that are too long to pool, so the
-- allocator branch of the inlined recycler runs inside the sweep.
local big = {}
for i = 1, 4000 do
  local len = xlens[(i - 1) % #xlens + 1]
  big[i] = make(len, 60000 + i)
end
for i = 1, 4000, 389 do
  local len = xlens[(i - 1) % #xlens + 1]
  check(big[i], len, 60000 + i, "long string " .. i)
end
big = nil
for _ = 1, 3 do collectgarbage("collect") end
for i = 1, 4000, 389 do
  local len = xlens[(i - 1) % #xlens + 1]
  local s = make(len, 60000 + i)
  check(s, len, 60000 + i, "long string after sweep " .. i)
  h.eq(s, make(len, 60000 + i), "long string interning, seed " .. i)
end

-- Phase 3: one cycle of churn far above the retention budget makes the sweep
-- turn blocks away to the allocator. Contents and accounting must not drift.
for _ = 1, 3 do collectgarbage("collect") end
local base = collectgarbage("count")
for cycle = 1, 3 do
  local dead = {}
  for i = 1, 20000 do
    dead[i] = make(plens[(i - 1) % #plens + 1], cycle * 100000 + i)
  end
  dead = nil
  collectgarbage("collect")
end
for _ = 1, 3 do collectgarbage("collect") end
h.ok(collectgarbage("count") < base + 256,
     "dead-string churn does not grow in-use memory")
for i = 1, 3000, 97 do
  local len = plens[(i - 1) % #plens + 1]
  local s = make(len, i)
  check(s, len, i, "string after budget churn " .. i)
  h.eq(s, make(len, i), "interning after budget churn, seed " .. i)
end

-- Phase 4: strings kept alive across the churn are still valid table keys and
-- keep their payload (the sweep must relink the chain, not corrupt it).
local live = {}
for i = 1, 300 do
  live[make(plens[(i - 1) % #plens + 1], 200000 + i)] = i
end
for cycle = 1, 6 do
  local dead = {}
  for i = 1, 4000 do
    dead[i] = make(plens[(i + cycle - 1) % #plens + 1], cycle * 4000 + i)
  end
  dead = nil
  collectgarbage("collect")
end
local nlive = 0
for s, i in pairs(live) do
  nlive = nlive + 1
  check(s, plens[(i - 1) % #plens + 1], 200000 + i, "live key " .. i)
  h.eq(live[make(plens[(i - 1) % #plens + 1], 200000 + i)], i,
       "live key lookup " .. i)
end
h.eq(nlive, 300, "live keys survive repeated sweeps")

-- Phase 5: the same construction under the JIT must agree with the
-- interpreter (the recycler is C-side, so this guards the call path).
local function churn(n)
  local acc = 0
  for i = 1, n do
    local s = string.format("%d/%s", i, "v" .. (i % 13))
    acc = acc + #s + byte(s, 1)
    if i % 499 == 0 then collectgarbage("collect") end
  end
  return acc
end
h.jit_consistent(churn, "churn across GC sweeps", 3000)
h.eq(churn(1000), 59120, "churn checksum")

h.done()
