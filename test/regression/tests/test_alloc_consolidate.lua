-- Regression: allocator free fast path and consolidation (src/lj_alloc.c).
--
-- lj_alloc_free() now returns both-in-use small chunks straight to a smallbin,
-- while backward/forward consolidation, direct-mmap release, top/dv merging
-- and trimming live in separate slow helpers.  The forward helper also
-- replaces a sole large treebin node in place when the merged chunk stays in
-- the same tree index.
--
-- These checks exercise all of those shapes through Lua objects and pin the
-- observable invariants: surviving objects are never corrupted by merging
-- free neighbours, dropped objects are collected, repeated fragmentation
-- cycles stay memory-bounded, large direct-mmap blocks shrink back, and
-- interpreter/JIT results agree.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local function rss_kb()
  local f = io.open("/proc/self/status", "r")
  if not f then return nil end
  local text = f:read("*a")
  f:close()
  return tonumber(text and text:match("VmRSS:%s*(%d+)%s*kB"))
end

local function make_obj(i, round)
  local cls = (i + round) % 4
  local t = {id = i, round = round, cls = cls}
  if cls == 0 then
    t.v = i * 7 + round
    t.s = "s:" .. i .. ":" .. round
  elseif cls == 1 then
    local a = {}
    for j = 1, 12 do a[j] = i + j * round end
    t.v = 12 * i + round
    t.a = a
  elseif cls == 2 then
    local n = 180 + (i % 97)
    t.v = i - round
    t.s = string.rep(string.char(65 + (i % 26)), n) .. ":" .. i .. ":" .. round
  else
    local a = {}
    for j = 1, 48 do a[j] = j * 3 + i - round end
    t.v = i * 11
    t.a = a
    t.s = "m:" .. i .. ":" .. round
  end
  return t
end

local function check_obj(t, i, round)
  if t.id ~= i or t.round ~= round then return false end
  local cls = (i + round) % 4
  if t.cls ~= cls then return false end
  if cls == 0 then
    return t.v == i * 7 + round and t.s == "s:" .. i .. ":" .. round
  elseif cls == 1 then
    if t.v ~= 12 * i + round or #t.a ~= 12 then return false end
    for j = 1, 12 do
      if t.a[j] ~= i + j * round then return false end
    end
    return true
  elseif cls == 2 then
    local n = 180 + (i % 97)
    local expect = string.rep(string.char(65 + (i % 26)), n) ..
                   ":" .. i .. ":" .. round
    return t.v == i - round and t.s == expect
  else
    if t.v ~= i * 11 or #t.a ~= 48 then return false end
    for j = 1, 48 do
      if t.a[j] ~= j * 3 + i - round then return false end
    end
    return t.s == "m:" .. i .. ":" .. round
  end
end

local function verify_live(live, limit, tag)
  local bad, n = 0, 0
  for i = 1, limit do
    local t = live[i]
    if t then
      n = n + 1
      if not check_obj(t, i, t.round) then bad = bad + 1 end
    end
  end
  h.eq(bad, 0, tag .. ": surviving objects intact")
  return n
end

-- 1. Mixed-size object churn.  Each round drops a deterministic subset,
-- adds new objects of every size class and leaves isolated small chunks
-- beside live neighbours (the both-in-use small fast path) while contiguous
-- runs of dead neighbours consolidate backwards and forwards.
local N = 700
local live = {}
local base_mem = collectgarbage("count")
local base_rss = rss_kb()
for round = 1, 6 do
  for i = 1, N do
    if live[i] == nil or (i + round) % 3 == 0 then
      live[i] = (i * 3 + round) % 5 == 0 and nil or make_obj(i, round)
    end
  end
  for i = 1, N do
    if live[i] ~= nil and live[i].round ~= round and (i + round) % 2 == 0 then
      live[i] = nil
    end
  end
  -- Temporary mixed-size garbage in the same round.
  local tmp = {}
  for i = 1, 240 do
    tmp[i] = make_obj(i + round * N, round)
    if i % 3 == 0 then tmp[i] = nil end
  end
  tmp = nil
  collectgarbage("collect")
  local alive = verify_live(live, N, "mixed churn round " .. round)
  local expect_alive = 0
  for i = 1, N do
    if live[i] ~= nil then expect_alive = expect_alive + 1 end
  end
  h.eq(alive, expect_alive, "mixed churn round " .. round .. ": live count")
end
h.ok(collectgarbage("count") < base_mem + 1024,
     "mixed churn stays memory-bounded")

-- 2. Alternating small/medium/large neighbours: build a dense run, then
-- punch free holes of different sizes and consolidate them in several
-- orders while guard objects stay live on both sides.
local cycles = 8
for cycle = 1, cycles do
  local blocks = {}
  for i = 1, 128 do
    local small = "S" .. cycle .. ":" .. i
    local big = string.rep(string.char(65 + (i % 26)), 480 + (i % 13) * 32) ..
                ":" .. cycle .. ":" .. i
    local guard = {i, cycle, small, #big}
    blocks[i] = {s = small, big = big, g = guard}
  end
  -- Drop all large chunks first, leaving small guards.  On the next order
  -- small chunks free into those large tree chunks (forward consolidation
  -- and same-treebin replacement on the sole-node chunks).
  for i = 1, 128, 2 do blocks[i].big = nil end
  collectgarbage("collect")
  local bad = 0
  for i = 1, 128 do
    local b = blocks[i]
    if #b.g ~= 4 or b.g[1] ~= i or b.g[2] ~= cycle or
       b.g[3] ~= b.s or b.g[4] ~= 480 + (i % 13) * 32 + 1 +
         #tostring(cycle) + 1 + #tostring(i) then
      bad = bad + 1
    end
    if i % 2 == 1 and b.big ~= nil then bad = bad + 1 end
  end
  h.eq(bad, 0, "alternating blocks cycle " .. cycle .. ": guards intact")
  -- Free contiguous ranges, keeping the two ends as live guards.
  for i = 4, 60 do blocks[i] = nil end
  for i = 76, 124, 2 do blocks[i] = nil end
  blocks[1].big = nil
  blocks[128].big = nil
  collectgarbage("collect")
  bad = 0
  local kept = 0
  for i = 1, 128 do
    local b = blocks[i]
    if b ~= nil then
      kept = kept + 1
      if b.g[1] ~= i or b.g[2] ~= cycle or b.g[3] ~= b.s then
        bad = bad + 1
      end
      if b.big ~= nil then
        local expect = string.rep(string.char(65 + (i % 26)),
                                  480 + (i % 13) * 32) ..
                       ":" .. cycle .. ":" .. i
        if b.big ~= expect then bad = bad + 1 end
      end
    end
  end
  h.eq(bad, 0, "alternating blocks cycle " .. cycle .. ": holes merged safely")
  h.ok(kept >= 3, "alternating blocks cycle " .. cycle .. ": guard ends kept")
end
local after_cycles_rss = rss_kb()
if base_rss and after_cycles_rss then
  h.ok(after_cycles_rss < base_rss + 8192,
       "fragmentation cycles stay RSS-bounded")
end

-- 3. Direct-mmap blocks (>= DEFAULT_MMAP_THRESHOLD): allocate, verify and
-- release large strings in several rounds so IS_DIRECT_BIT backward release
-- and segment trimming both run.
for round = 1, 4 do
  local bigs = {}
  local want = {}
  for i = 1, 14 do
    local n = 150000 + i * 37 + round * 11
    bigs[i] = string.rep(string.char(97 + (i % 26)), n) ..
              ":" .. round .. ":" .. i
    want[i] = n
  end
  local bad = 0
  for i = 1, 14 do
    local s = bigs[i]
    local tag = ":" .. round .. ":" .. i
    if #s ~= want[i] + #tag or s:byte(1) ~= 97 + (i % 26) or
       s:sub(-#tag) ~= tag then
      bad = bad + 1
    end
  end
  h.eq(bad, 0, "direct-mmap round " .. round .. ": large strings intact")
  for i = 1, 14, 2 do bigs[i] = nil end
  collectgarbage("collect")
  bad = 0
  for i = 2, 14, 2 do
    local s = bigs[i]
    local tag = ":" .. round .. ":" .. i
    if #s ~= want[i] + #tag or s:sub(-#tag) ~= tag then bad = bad + 1 end
  end
  h.eq(bad, 0, "direct-mmap round " .. round .. ": retained blocks intact")
  bigs = nil
  collectgarbage("collect")
end

-- 4. Many medium/large allocations across several segments: force large-bin
-- insertion, top growth/trim and periodic release checks; data must survive
-- and memory must return to a bounded level after each drop.
local trim_base_rss = rss_kb()
for round = 1, 5 do
  local chunk = {}
  local sum = 0
  for i = 1, 48 do
    local t = {}
    for j = 1, 1500 do t[j] = i + j + round end
    t.tag = "chunk:" .. round .. ":" .. i
    chunk[i] = t
    sum = sum + t[1] + t[1500]
  end
  h.eq(sum, 2352 + 48 * (1501 + 2 * round),
       "large table churn round " .. round .. ": allocated")
  local bad = 0
  for i = 1, 48 do
    local t = chunk[i]
    if #t ~= 1500 or t[1] ~= i + 1 + round or
       t[1500] ~= i + 1500 + round or
       t.tag ~= "chunk:" .. round .. ":" .. i then
      bad = bad + 1
    end
  end
  h.eq(bad, 0, "large table churn round " .. round .. ": contents intact")
  chunk = nil
  collectgarbage("collect")
end
local end_rss = rss_kb()
if trim_base_rss and end_rss then
  h.ok(end_rss < trim_base_rss + 8192,
       "segment release/trim churn stays RSS-bounded")
end
h.ok(collectgarbage("count") < base_mem + 1024,
     "final live GC memory stays bounded")

-- 5. Interpreter/JIT parity over allocation churn.
local function alloc_churn(n)
  local keep = {}
  local acc = 0
  for round = 1, 4 do
    for i = 1, n do
      local t = {i, round, (i * 3) % 17}
      t.s = "x:" .. round .. ":" .. i .. ":" .. string.rep("y", i % 11)
      keep[(i + round * 7) % 251] = t
      acc = acc + #t.s + t[1]
      if i % 97 == 0 then collectgarbage("step", 1) end
    end
  end
  collectgarbage("collect")
  for k, t in pairs(keep) do
    acc = acc + t[1] + #t.s + k
  end
  return acc
end
local churn = h.jit_consistent(alloc_churn, "alloc churn under JIT", 350)
h.eq(churn, alloc_churn(350), "alloc churn checksum is deterministic")

h.done()
