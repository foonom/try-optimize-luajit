-- Regression: GCSweepstring batches four intern-table chains at a time.
--
-- The string sweep now walks up to GCSWEEPSTRMAX (256) chains per step. The
-- main loop loads four chain heads together and sweeps the non-empty ones from
-- those registers, then a tail loop handles the last one to three slots of the
-- table. The head value and the other-white mask are passed to gc_sweepstr(),
-- which still preserves bit 0 of the chain head (the secondary-hash marker).
--
-- The observable invariants pinned here:
--  * every live interned string survives many sweeps, stays byte-identical and
--    keeps its identity (so a chain is never skipped or truncated at a batch
--    boundary);
--  * interning a fresh copy of a live string returns the same object, i.e. the
--    swept chain is still linked and searchable;
--  * strings interned while incremental steps walk the string phase are not
--    lost or corrupted;
--  * dead strings are still collected, so in-use memory does not grow.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local char, byte, concat = string.char, string.byte, table.concat
local floor = math.floor

local function make(i)
  -- Distinct payloads with a length that varies over many short-string
  -- classes, so the sweep visits a wide, densely occupied intern table. The
  -- first three bytes encode i, so every key is unique.
  local len = 3 + (i * 7) % 40
  local t = {}
  t[1] = char(i % 256)
  t[2] = char(floor(i / 256) % 256)
  t[3] = char(floor(i / 65536) % 256)
  for k = 4, len do t[k] = char((i * 7 + k * 31) % 256) end
  return concat(t)
end

local function check(s, i, what)
  local want = make(i)
  h.eq(#s, #want, what .. ": length")
  h.eq(byte(s, 1), byte(want, 1), what .. ": first byte")
  h.eq(byte(s, #s), byte(want, #want), what .. ": last byte")
  h.eq(s, want, what .. ": contents")
end

-- Phase 1: a wide live set, kept across many full sweeps. The sweep walks the
-- whole intern table several times; every key must resolve to the same object.
local N = 20000
local live = {}
for i = 1, N do live[make(i)] = i end
for _ = 1, 6 do collectgarbage("collect") end
local seen, bad, badident = 0, 0, 0
for i = 1, N do
  local s = make(i)
  local v = live[s]
  if v == i then seen = seen + 1 elseif v ~= nil then bad = bad + 1 end
  if i % 997 == 0 and not rawequal(s, make(i)) then badident = badident + 1 end
end
h.eq(seen, N, "all live keys survive repeated sweeps")
h.eq(bad, 0, "no live key changes value")
h.eq(badident, 0, "sampled live keys stay interned")
for i = 1, N, 997 do check(make(i), i, "live payload " .. i) end

-- Phase 2: churn dead strings across the batch boundaries. A fresh string on
-- an existing chain exercises relinking; the recycled block must not disturb
-- the live keys.
for cycle = 1, 8 do
  local dead = {}
  for i = 1, 3000 do dead[i] = make(cycle * 100000 + i) end
  dead = nil
  collectgarbage("collect")
end
bad = 0
for i = 1, N do
  if live[make(i)] ~= i then bad = bad + 1 end
end
h.eq(bad, 0, "live keys intact after dead-string churn")

-- Phase 3: incremental stepping. Resume the string phase repeatedly while new
-- strings are interned, so the resume index crosses many 16-chain batches.
local stepped = {}
for round = 1, 40 do
  for i = 1, 250 do stepped["step" .. round .. ":" .. i] = i end
  collectgarbage("step", 1)
end
bad = 0
for round = 1, 40 do
  for i = 1, 250 do
    if stepped["step" .. round .. ":" .. i] ~= i then bad = bad + 1 end
  end
end
h.eq(bad, 0, "incremental keys survive batched sweeps")
bad = 0
for i = 1, N do
  if live[make(i)] ~= i then bad = bad + 1 end
end
h.eq(bad, 0, "live keys intact after incremental steps")

-- Phase 4: dead strings are still reclaimed, i.e. the batched sweep frees the
-- non-empty chains it visits instead of only making them white. The first
-- churn may grow/re-size the intern table; after that, equal-size churn cycles
-- must not keep growing in-use memory.
local function churn_dead(tag)
  local dead = {}
  for i = 1, 20000 do dead[i] = make(tag + i) end
  dead = nil
  for _ = 1, 3 do collectgarbage("collect") end
end
churn_dead(900000)
local base = collectgarbage("count")
churn_dead(950000)
churn_dead(990000)
h.ok(collectgarbage("count") < base + 64,
     "batched sweep reclaims dead strings")

-- Phase 5: JIT/interpreter parity for a workload that allocates strings and
-- steps the collector (the sweep itself is C-side, this guards the call path).
local function churn(n)
  local acc = 0
  local t = {}
  for i = 1, n do
    local s = make(i)
    t[s] = i % 97
    acc = acc + #s + byte(s, 1)
    if i % 97 == 0 then collectgarbage("step", 1) end
  end
  local nk = 0
  for k, v in pairs(t) do
    nk = nk + 1
    acc = acc + v + #k
  end
  return acc + nk
end
h.jit_consistent(churn, "interning across incremental sweeps", 4000)
h.eq(churn(4000), churn(4000), "churn is deterministic")

h.done()
