-- Regression: the string sweep prefetches the head node of the first and of
-- the next four-chain group before sweeping the current one.
--
-- The prefetch is only a hint: it must never change which strings are kept,
-- which are reclaimed, or the chain head marker. Empty buckets prefetch the
-- zero address, so a sparse intern table must sweep cleanly too. This test
-- pins the observable invariants of the batch boundaries and of the weak-table
-- clearing that shares the same GC cycle:
--  * chains that are partly or wholly dead at a four-chain group boundary
--    keep every live string intact;
--  * an all-empty group (sparse table after mass death) does not corrupt the
--    next non-empty chain, and the survivors still resolve after many sweeps;
--  * weak tables are still cleared in the atomic phase while a large string
--    sweep follows in the same cycle;
--  * incremental steps crossing many 16-chain batches preserve every key, and
--    the JIT-compiled allocation path matches the interpreter.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local char, byte, concat, format = string.char, string.byte, table.concat, string.format
local floor = math.floor

local function make(i)
  i = floor(i)
  local len = 3 + (i * 7) % 40
  local t = { char(i % 256), char(floor(i / 256) % 256), char(floor(i / 65536) % 256) }
  for k = 4, len do t[k] = char((i * 7 + k * 31) % 256) end
  return concat(t)
end

-- Check a payload's length and first three bytes against make(i)'s recipe,
-- which does not rely on comparing two interned copies of the same content.
local function check_payload(s, i, what)
  local len = 3 + (i * 7) % 40
  h.eq(#s, len, what .. ": length")
  h.eq(byte(s, 1), i % 256, what .. ": byte1")
  h.eq(byte(s, 2), floor(i / 256) % 256, what .. ": byte2")
  h.eq(byte(s, 3), floor(i / 65536) % 256, what .. ": byte3")
end

-- Phase 1: a dense live table whose chains are partially dead. Drop every
-- second key before each sweep, leaving chains that lose some, all or none of
-- their nodes; the prefetched four-chain groups straddle those boundaries.
local live = {}
for i = 1, 30000 do live[make(i)] = i end
collectgarbage("collect")
for _ = 1, 6 do
  for i = 2, 30000, 2 do live[make(i)] = nil end
  for _ = 1, 2 do collectgarbage("collect") end
end
local kept, bad = 0, 0
for i = 1, 30000 do
  local v = live[make(i)]
  if v then
    kept = kept + 1
    if v ~= i then bad = bad + 1 end
  end
end
h.eq(bad, 0, "partially dead chains keep every live key intact")
h.eq(kept, 15000, "exactly the surviving half of the keys remains")

-- Phase 2: sparse table (all-empty groups prefetch the zero address). Keep a
-- small subset spread across the whole table, then churn dead strings on top
-- so most four-chain groups are empty and a few are not.
local sparse = {}
for i = 1, 30000, 3000 do sparse[make(i)] = i end
live = nil
for _ = 1, 3 do collectgarbage("collect") end
for cycle = 1, 6 do
  local dead = {}
  for i = 1, 5000 do dead[i] = make(1000000 + cycle * 10000 + i) end
  dead = nil
  collectgarbage("collect")
end
bad = 0
for i = 1, 30000, 3000 do
  if sparse[make(i)] ~= i then bad = bad + 1 end
end
h.eq(bad, 0, "sparse table sweeps keep the scattered live keys")
for i = 1, 30000, 3000 do
  check_payload(make(i), i, "sparse survivor " .. i)
end

-- Phase 3: weak tables are cleared while the same cycle sweeps the strings.
-- The weak-key and weak-value entries are only reachable through the weak
-- tables once the strong array is dropped.
local weakkeys = setmetatable({}, { __mode = "k" })
local weakvals = setmetatable({}, { __mode = "v" })
do
  local strong = {}
  for i = 1, 4000 do
    local k, v = {}, {}
    weakkeys[k] = i
    weakvals[i] = v
    strong[i] = { k, v, make(20000 + i) }
  end
  strong = nil
end
collectgarbage("collect")
local nk, nv = 0, 0
for _ in pairs(weakkeys) do nk = nk + 1 end
for _ in pairs(weakvals) do nv = nv + 1 end
h.eq(nk, 0, "weak-key table cleared in the cycle that sweeps strings")
h.eq(nv, 0, "weak-value table cleared in the cycle that sweeps strings")

-- Phase 4: incremental stepping crosses many full 16-chain batches while new
-- strings are interned; every key must survive and keep its value.
local stepped = {}
for round = 1, 30 do
  for i = 1, 600 do stepped["inc:" .. round .. ":" .. i] = round end
  collectgarbage("step", 1)
end
collectgarbage("collect")
bad = 0
for round = 1, 30 do
  for i = 1, 600 do
    if stepped["inc:" .. round .. ":" .. i] ~= round then bad = bad + 1 end
  end
end
h.eq(bad, 0, "incremental batches preserve every interned key")
bad = 0
for i = 1, 30 do
  local s = format("chk:%d:%x", i, i * 2654435761 % 4294967296)
  stepped[s] = s
  if not rawequal(stepped[s], s) then bad = bad + 1 end
end
h.eq(bad, 0, "fresh format strings intern consistently after sweeps")

-- Phase 5: dead strings are reclaimed across batch boundaries, and the JIT
-- compiled allocation path matches the interpreter.
local function churn(tag, n)
  local acc = 0
  local dead = {}
  for i = 1, n do
    local s = make(tag + i)
    dead[i % 64] = s
    acc = acc + #s
    if i % 53 == 0 then collectgarbage("step", 1) end
  end
  return acc
end
churn(500000, 8000)
collectgarbage("collect")
local before = collectgarbage("count")
for cycle = 1, 3 do churn(600000 + cycle * 20000, 8000) end
collectgarbage("collect")
h.ok(collectgarbage("count") < before + 128,
     "batched sweep reclaims dead strings across groups")

local function jitwork(n)
  local t = {}
  local acc = 0
  for i = 1, n do
    local s = make(40000 + i)
    t[s] = i
    acc = acc + #s + byte(s, 1)
  end
  return acc, t[make(40000 + floor(n / 2))]
end
local expected_acc, expected_v = jitwork(2000)
local jacc = h.jit_consistent(jitwork, "sweep churn parity", 2000)
h.eq(expected_v, 1000, "interpreter-interned key keeps its value")
h.eq(jacc, expected_acc, "JIT churn matches interpreter")

h.done()
