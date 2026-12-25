-- Regression: combined string-sweep and allocator-merge stress.
--
-- gc_sweepstr() no longer keeps the chain head in an address-taken stack
-- GCRef; it patches the chain head directly when leading nodes die while
-- preserving the hashalg low bit.  free_forward_large() now detects
-- same-treebin merges against the old node index instead of recomputing the
-- tree index for every merge.  This test stresses both changes together:
-- interned strings churn through full and incremental sweeps with live/dead
-- chain heads and secondary-hash colliders, and large string chunks are
-- freed in groups that make forward merges cross treebin boundaries, hit
-- duplicate-key lists and reallocate over the merged ranges.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local char, rep, concat, byte = string.char, string.rep, table.concat, string.byte
local floor = math.floor

local function make(i)
  local len = 3 + (i * 11) % 45
  local t = {
    char(i & 255), char((i >> 8) & 255), char((i >> 16) & 255)
  }
  for k = 4, len do t[k] = char((i * 17 + k * 29) & 255) end
  return concat(t)
end

local function collider(L)
  return rep("\0", L - 4) ..
         char(L & 255, (L >> 8) & 255, (L >> 16) & 255, (L >> 24) & 255)
end

-- A. Wide live intern table, then dead-head and mixed-chain sweeps.
local N = 9000
local live = {}
for i = 1, N do live[make(i)] = i end
for _ = 1, 3 do collectgarbage("collect") end
local bad, ident = 0, 0
for i = 1, N do
  local s = make(i)
  if live[s] ~= i then bad = bad + 1 end
  if i % 37 == 0 then
    local fresh = make(i)
    if not rawequal(fresh, s) or fresh ~= s then ident = ident + 1 end
  end
end
h.eq(bad, 0, "live interned keys survive repeated sweeps")
h.eq(ident, 0, "live interned keys keep identity and contents")

-- Colliding strings retained/dropped across full sweeps exercise dead heads
-- and the chain-head hashalg low bit.
local orig, livec = {}, {}
for i = 0, 63 do
  local L = 16 + i
  local s = collider(L)
  orig[L] = s
  livec[s] = i + 1
end
h.eq(livec[collider(16)], 1, "collider head present before sweep")
for i = 0, 63, 2 do
  livec[orig[16 + i]] = nil
  orig[16 + i] = nil
end
for _ = 1, 6 do collectgarbage("collect") end
bad = 0
for i = 1, 63, 2 do
  local L = 16 + i
  local fresh = collider(L)
  if not rawequal(fresh, orig[L]) or livec[fresh] ~= i + 1 then
    bad = bad + 1
  end
end
h.eq(bad, 0, "odd colliders survive dead-head chains")
for i = 0, 63, 2 do
  local L = 16 + i
  local fresh = collider(L)
  if #fresh ~= L or livec[fresh] ~= nil then
    h.ok(false, "dropped collider re-interns cleanly at length " .. L)
  end
end
h.ok(true, "dropped colliders re-intern cleanly")

-- B. Incremental string sweeps interleaved with interning while dead strings
-- occupy the table.  The resumed sweep must preserve all live chain links.
local progress = {}
for chunk = 1, 10 do
  local dead = {}
  for i = 1, 2500 do dead[i] = make(chunk * 100000 + i) end
  dead = nil
  for _ = 1, 2 do collectgarbage("step", 1) end
  for i = 1, 80 do progress[chunk * 1000 + i] = i end
end
bad = 0
for chunk = 1, 10 do
  for i = 1, 80 do
    if progress[chunk * 1000 + i] ~= i then bad = bad + 1 end
  end
end
h.eq(bad, 0, "incremental interning keys survive sweep batches")
bad = 0
for i = 1, N do
  if live[make(i)] ~= i then bad = bad + 1 end
end
h.eq(bad, 0, "live keys intact after incremental dead-string churn")

local function churn_dead(tag)
  local dead = {}
  for i = 1, 14000 do dead[i] = make(tag + i) end
  dead = nil
  for _ = 1, 3 do collectgarbage("collect") end
end
churn_dead(700000)
local warm = collectgarbage("count")
churn_dead(800000)
churn_dead(880000)
h.ok(collectgarbage("count") < warm + 64,
     "swept dead strings and recycled blocks stay bounded")

-- C. Allocator large forward-merge stress across treebin boundaries.
local NCH = 256
local function p_len(i, c) return 48 + ((i * 5 + c * 3) % 24) * 8 end
local function q_len(i, c) return 264 + ((i * 37 + c * 53) % 240) * 7 end
local function g_len(i, c) return 40 + ((i * 13 + c) % 8) * 8 end
local function pat(i, m) return 65 + ((i * m) % 26) end

local function check_bytes(s, ch, n, tag)
  if type(s) ~= "string" or #s ~= n or byte(s, 1) ~= ch or
     byte(s, (n + 1) >> 1) ~= ch or byte(s, n) ~= ch or
     s ~= rep(char(ch), n) then
    return false
  end
  return true
end

for cycle = 1, 4 do
  local p, q, g = {}, {}, {}
  for i = 1, NCH do p[i], q[i], g[i] = false, false, false end
  for i = 1, NCH do
    local sl, ql, gl = p_len(i, cycle), q_len(i, cycle), g_len(i, cycle)
    p[i] = rep(char(pat(i, 3)), sl)
    q[i] = rep(char(pat(i, 7)), ql)
    g[i] = rep(char(pat(i, 11)), gl)
  end
  local bads = 0
  for i = 1, NCH do
    if not check_bytes(p[i], pat(i, 3), p_len(i, cycle), "p") or
       not check_bytes(q[i], pat(i, 7), q_len(i, cycle), "q") or
       not check_bytes(g[i], pat(i, 11), g_len(i, cycle), "g") then
      bads = bads + 1
    end
  end
  h.eq(bads, 0, "alloc cycle " .. cycle .. ": initial chunks intact")

  -- Free all large middle chunks first so they populate large treebins
  -- (including duplicate sizes and interior nodes).
  for i = 1, NCH do q[i] = nil end
  collectgarbage("collect")
  bads = 0
  for i = 1, NCH do
    if not check_bytes(p[i], pat(i, 3), p_len(i, cycle), "p") or
       not check_bytes(g[i], pat(i, 11), g_len(i, cycle), "g") then
      bads = bads + 1
    end
  end
  h.eq(bads, 0, "alloc cycle " .. cycle .. ": guards survive large frees")

  -- Free the small prefix chunks so each merges forward into the adjacent
  -- large tree node, hitting same-bin in-place replacement, leaf detach/
  -- reinsert across treebin boundaries, and non-leaf tree updates.
  for i = 1, NCH do p[i] = nil end
  collectgarbage("collect")
  bads = 0
  for i = 1, NCH do
    if not check_bytes(g[i], pat(i, 11), g_len(i, cycle), "g") then
      bads = bads + 1
    end
  end
  h.eq(bads, 0, "alloc cycle " .. cycle .. ": guards survive merges")

  -- Reallocate across the merged size ranges (including boundary sizes).
  local r = {}
  for i = 1, NCH do r[i] = false end
  local function r_len(i, c) return 280 + ((i * 23 + c * 71) % 300) * 9 end
  for i = 1, NCH do
    r[i] = rep(char(pat(i, 17)), r_len(i, cycle))
  end
  bads = 0
  for i = 1, NCH do
    if not check_bytes(r[i], pat(i, 17), r_len(i, cycle), "r") or
       not check_bytes(g[i], pat(i, 11), g_len(i, cycle), "g") then
      bads = bads + 1
    end
  end
  h.eq(bads, 0, "alloc cycle " .. cycle .. ": reallocation intact")
  r = nil
  g = nil
  collectgarbage("collect")
end

-- D. Duplicate-size large chunks force duplicate-list tree nodes; freeing
-- the small prefixes then merges forward from every duplicate-list member.
for round = 1, 2 do
  local p, q, g = {}, {}, {}
  for i = 1, 180 do p[i], q[i], g[i] = false, false, false end
  for i = 1, 180 do
    local sl = 32 + (i % 9) * 8
    local ql = 512 + ((i % 17) * 32) + round * 16
    local gl = 48 + (i % 5) * 8
    p[i] = rep(char(65 + (i % 20)), sl)
    q[i] = rep(char(66 + (i % 19)), ql)
    g[i] = rep(char(67 + (i % 18)), gl)
  end
  for i = 1, 180 do q[i] = nil end
  collectgarbage("collect")
  for i = 1, 180 do p[i] = nil end
  collectgarbage("collect")
  local bads = 0
  for i = 1, 180 do
    if not check_bytes(g[i], 67 + (i % 18), 48 + (i % 5) * 8, "g") then
      bads = bads + 1
    end
  end
  h.eq(bads, 0, "duplicate-tree merge round " .. round .. ": guards intact")
  g = nil
  collectgarbage("collect")
end
h.ok(collectgarbage("count") < 16384,
     "combined sweep and merge churn stays memory-bounded")

-- E. Interpreter/JIT parity and determinism for mixed table+string churn with
-- incremental GC steps.
local function mixed(n)
  local acc = 0
  for round = 1, 8 do
    local keep = {}
    for i = 1, n do
      local s = make(round * 100000 + i)
      local t = {i, i * 2, s, {i + 1, i + 2}}
      keep[i] = t
      acc = acc + #s + t[1] + t[4][2]
      if i % 50 == 0 then collectgarbage("step", 1) end
    end
    for i = 1, n, 3 do keep[i] = nil end
    collectgarbage("step", 1)
    for i = 1, n do
      local t = keep[i]
      if t then acc = acc + t[1] + #t[3] end
    end
  end
  return acc
end
h.jit_consistent(mixed, "mixed table/string churn across incremental sweeps", 120)
h.eq(mixed(140), mixed(140), "mixed churn is deterministic")

h.done()
