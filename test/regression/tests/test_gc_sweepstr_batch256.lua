-- Regression: GCSweepstring walks 256-chain batches across the intern table.
--
-- GCSWEEPSTRMAX is 256 slots, so a dense intern table (> 256 buckets) is swept
-- in several consecutive incremental batches and the batch boundary must not
-- drop live strings, lose chain links or skip dead strings. The low-bit
-- secondary-hash marker on a chain head must also survive when the head itself
-- is dead, and incremental steps must work while new strings are interned.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local char, rep, concat, byte = string.char, string.rep, table.concat, string.byte
local floor = math.floor

local function make(i)
  local len = 3 + (i * 13) % 29
  local t = { char(i % 256), char(floor(i / 256) % 256),
              char(floor(i / 65536) % 256) }
  for k = 4, len do t[k] = char((i * 29 + k * 17) % 256) end
  return concat(t)
end

local function collider(L)
  return rep("\0", L - 4) ..
         char(L & 255, (L >> 8) & 255, (L >> 16) & 255, (L >> 24) & 255)
end

-- A. Dense live table spanning far more than 256 buckets (100% load factor).
local N = 12000
local live = {}
for i = 1, N do live[make(i)] = i end
for _ = 1, 3 do collectgarbage("collect") end

local bad, ident = 0, 0
for i = 1, N do
  local s = make(i)
  if live[s] ~= i then bad = bad + 1 end
  if i % 41 == 0 then
    local fresh = make(i)
    if not rawequal(fresh, s) then ident = ident + 1 end
  end
end
h.eq(bad, 0, "every live key survives full 256-chain sweeps")
h.eq(ident, 0, "live interned strings keep identity after sweep")
h.eq(live[make(N)], N, "last live key value")

-- B. Churn many dead strings while stepping the collector one step at a time.
-- The string phase advances under the caller, so dead and live nodes are
-- revisited across repeated 256-slot batches.
local progress = {}
for chunk = 1, 8 do
  local dead = {}
  for i = 1, 4000 do dead[i] = make(chunk * 100000 + i) end
  dead = nil
  for _ = 1, 3 do collectgarbage("step", 1) end
  -- Intern fresh live keys between sweep steps, forcing table growth/relinks.
  for i = 1, 120 do progress[chunk .. ":" .. i] = i end
end
for chunk = 1, 8 do
  for i = 1, 120 do
    if progress[chunk .. ":" .. i] ~= i then
      h.ok(false, "incremental key lost at chunk " .. chunk .. ":" .. i)
    end
  end
end
h.ok(true, "incremental keys survive stepped 256-chain batches")
bad = 0
for i = 1, N do
  if live[make(i)] ~= i then bad = bad + 1 end
end
h.eq(bad, 0, "live keys intact after interleaved dead-string batches")

-- C. Dead strings are actually reclaimed: warm up resize/table size, then
-- repeat equal-size churn and check in-use memory stays bounded.
local function churn(tag)
  local dead = {}
  for i = 1, 20000 do dead[i] = make(tag + i) end
  dead = nil
  for _ = 1, 4 do collectgarbage("collect") end
end
churn(800000)
local before = collectgarbage("count")
churn(900000)
churn(980000)
h.ok(collectgarbage("count") < before + 64,
     "256-chain sweep reclaims dead strings")

-- D. Secondary-hash collisions with dead chain heads: the sweep preserves the
-- chain head low-bit marker while unlinking dead nodes. Odd colliders stay
-- interned; dropped even colliders are collected and re-intern as new keys.
local orig = {}
local livec = {}
for i = 0, 39 do
  local L = 20 + i
  local s = collider(L)
  orig[L] = s
  livec[s] = i + 1
end
h.eq(livec[collider(20)], 1, "collider head present before sweep")
for i = 0, 39, 2 do
  livec[orig[20 + i]] = nil
  orig[20 + i] = nil
end
for _ = 1, 18 do collectgarbage("collect") end
for i = 1, 39, 2 do
  local L = 20 + i
  local fresh = collider(L)
  h.ok(rawequal(fresh, orig[L]), "retained collider identity after dead-head sweep " .. L)
  h.eq(livec[fresh], i + 1, "retained collider value after dead-head sweep " .. L)
end
for i = 0, 39, 2 do
  local L = 20 + i
  local fresh = collider(L)
  h.eq(#fresh, L, "dropped collider re-interns with correct length " .. L)
  h.eq(livec[fresh], nil, "dropped collider stays absent from table " .. L)
end

-- E. JIT/interpreter parity for interning across incremental sweep steps.
local function churn_jit(n)
  local acc = 0
  local t = {}
  for i = 1, n do
    local s = make(i)
    t[s] = i % 89
    acc = acc + #s + byte(s, 1)
    if i % 113 == 0 then collectgarbage("step", 1) end
  end
  for k, v in pairs(t) do
    acc = acc + v + #k + byte(k, 1)
  end
  return acc
end
h.jit_consistent(churn_jit, "interning across 256-chain sweep batches", 3000)
h.eq(churn_jit(3000), churn_jit(3000), "sweep batch churn is deterministic")

h.done()
