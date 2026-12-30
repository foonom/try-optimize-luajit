-- Regression: lean GC mark/sweep paths (local gray-list head, pointer-loop
-- strong-table traversal and early hot prefetch in object/string sweep).
--
-- The collector now keeps the gray-list head in a local GCRef during the
-- strong-table traversal (flushing/reloading it around slow object marks),
-- marks strong hash values before keys, walks array/hash slots with pointer
-- increments, and prefetches the next object/string node immediately after
-- loading its link (before thread/weak checks and mark stores).  These checks
-- pin the observable behavior around those C-side paths:
--  * tables containing slow-marked objects (closures, userdata, suspended
--    threads) mixed with nested tables/strings survive incremental and full
--    cycles, including cycles and table-key entries;
--  * weak-key/value/key-value clearing and string non-weakness are unchanged;
--  * live suspended coroutines keep their open upvalues, and sweeping dead
--    thread open-upvalue lists does not disturb later closures;
--  * live and dead objects interleaved in the GC lists sweep cleanly across
--    incremental batches without leaking memory;
--  * a churn function returns identical results in interpreter and JIT.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local tostring, rawequal = tostring, rawequal

local function collect_all()
  collectgarbage("collect")
end

-- Build a deep/wide graph whose strong-table slots exercise slow GC types:
-- closures capturing upvalues, userdata, coroutines and strings, plus table
-- keys whose values reference them back.  A local gray-list implementation
-- must flush around every slow mark and keep all slots alive.
local roots = {}
local keyed = {}
local co_roots = {}
for i = 1, 120 do
  local base = i * 7
  local function get() return base end
  local ud = newproxy(true)
  local co = coroutine.create(function()
    local captured = {i, "co:" .. i}
    local function peek() return captured[1], captured[2] end
    coroutine.yield(peek)
    return captured[1]
  end)
  local ok, peek = coroutine.resume(co)
  h.ok(ok and type(peek) == "function", "coroutine yields open-upvalue closure " .. i)
  local t = {i, "s" .. i, get, ud, co, peek}
  local k = {id = i}
  t[k] = {i, get, "v" .. i}
  t.ref = {t, k}
  keyed[#keyed + 1] = {k, t}
  roots[i] = t
  if i % 4 == 0 then co_roots[#co_roots + 1] = {co, peek} end
end

local function verify_graph(step)
  local bad = 0
  for i = 1, 120, step or 1 do
    local t = roots[i]
    if not t then
      bad = bad + 1
    else
      if t[1] ~= i or t[2] ~= "s" .. i then bad = bad + 1 end
      if t[3]() ~= i * 7 then bad = bad + 1 end
      if type(t[4]) ~= "userdata" or type(t[5]) ~= "thread" then bad = bad + 1 end
      if type(t[6]) ~= "function" then bad = bad + 1 end
      local k = t.ref[2]
      if k.id ~= i then bad = bad + 1 end
      local kv = t[k]
      if not kv or kv[1] ~= i or kv[2]() ~= i * 7 or kv[3] ~= "v" .. i then
        bad = bad + 1
      end
      if t.ref[1] ~= t then bad = bad + 1 end
    end
  end
  for ci, e in ipairs(co_roots) do
    local i = ci * 4
    local a, b = e[2]()
    if a ~= i or b ~= "co:" .. i then bad = bad + 1 end
  end
  return bad
end
h.eq(verify_graph(), 0, "mixed strong-table graph intact before GC")

local function make_churn(tag, n)
  local acc = 0
  local dead = {}
  for i = 1, n do
    local f = function() return i + tag end
    local t = {i, "churn:" .. tag .. ":" .. i, f, newproxy(true)}
    dead[i % 128] = t
    acc = acc + t[1] + #t[2] + t[3]()
  end
  return acc
end

for round = 1, 3 do
  local expect = make_churn(round, 500)
  collect_all()
  h.eq(verify_graph(), 0, "mixed graph survives full GC round " .. round)
  h.ok(expect > 0, "churn round " .. round .. " produced a checksum")
  if round % 2 == 1 then
    for _ = 1, 8 do collectgarbage("step", 1) end
    h.eq(verify_graph(), 0, "mixed graph survives incremental round " .. round)
  end
end

-- Resuming the suspended coroutines after GC must expose the same upvalue
-- and allow mutation of it.
for ci, e in ipairs(co_roots) do
  local i = ci * 4
  local ok, v = coroutine.resume(e[1])
  h.ok(ok, "suspended coroutine resumes after GC " .. i)
  h.eq(v, i, "coroutine open upvalue preserved " .. i)
end
h.eq(verify_graph(), 0, "graph intact after resuming coroutines")

-- Phase 2: weak tables keep their clearing rules while strong tables holding
-- the same GC types keep them alive.  Strings stay non-weak in weak tables.
local weakv = setmetatable({}, {__mode = "v"})
local weakk = setmetatable({}, {__mode = "k"})
local weakkv = setmetatable({}, {__mode = "kv"})
local live_val = {kept = 1}
local live_key = {}
local live_both = {}
local live_both_val = {2}
local live_kv_str = {3}
local live_kv_num = {4}
local live_ud = newproxy(true)
local live_co = coroutine.create(function() local z = 9; coroutine.yield(function() return z end) end)
local okco, live_get = coroutine.resume(live_co)
h.ok(okco and live_get() == 9, "weak-table live coroutine ready")
do
  local dead_val = {dead = 1}
  local dead_key = {}
  local dead_both = {}
  local dead_ud = newproxy(true)
  local dead_f = function() return 0 end
  weakv[1] = dead_val
  weakv[2] = live_val
  weakv[3] = "weak-v-string"
  weakv[4] = live_ud
  weakv[5] = dead_ud
  weakv[6] = live_co
  weakv[7] = live_get
  weakv[8] = dead_f
  weakk[dead_key] = 10
  weakk[live_key] = 11
  weakk["weak-k-string"] = 12
  weakk[13] = 14
  weakkv[dead_both] = {1}
  weakkv[live_both] = live_both_val
  weakkv["weak-kv-string"] = live_kv_str
  weakkv[15] = live_kv_num
end
collect_all()
h.eq(weakv[1], nil, "weak-value drops dead table")
h.eq(weakv[2], live_val, "weak-value keeps live table")
h.eq(weakv[3], "weak-v-string", "weak-value keeps string")
h.eq(weakv[4], live_ud, "weak-value keeps live userdata")
h.eq(weakv[5], nil, "weak-value drops dead userdata")
h.eq(weakv[6], live_co, "weak-value keeps live thread")
h.eq(weakv[7], live_get, "weak-value keeps live closure")
h.eq(weakv[8], nil, "weak-value drops dead closure")
h.eq(weakk[live_key], 11, "weak-key keeps live table key")
h.eq(weakk["weak-k-string"], 12, "weak-key keeps string key")
h.eq(weakk[13], 14, "weak-key keeps numeric key")
local nk = 0
for _ in pairs(weakk) do nk = nk + 1 end
h.eq(nk, 3, "weak-key table cleared dead table key")
h.eq(weakkv[live_both][1], 2, "weak-kv keeps live key/value")
h.eq(weakkv["weak-kv-string"][1], 3, "weak-kv keeps string key")
h.eq(weakkv[15][1], 4, "weak-kv keeps numeric pair")
local nkv = 0
for _ in pairs(weakkv) do nkv = nkv + 1 end
h.eq(nkv, 3, "weak-kv table cleared dead key pair")

-- Phase 3: many dead suspended threads with open upvalues, plus live threads
-- whose upvalues remain mutable across incremental sweeps.
local live_threads = {}
for i = 1, 24 do
  local co = coroutine.create(function()
    local captured = {i}
    local function read() return captured[1] end
    local function bump() captured[1] = captured[1] + 10; return captured[1] end
    coroutine.yield(read, bump)
    return captured[1]
  end)
  local ok, read, bump = coroutine.resume(co)
  h.ok(ok and type(read) == "function", "live thread setup " .. i)
  live_threads[i] = {co, read, bump, i}
end
collect_all()
for i = 1, 24 do
  local e = live_threads[i]
  h.eq(e[2](), i, "live thread upvalue read " .. i)
  h.eq(e[3](), i + 10, "live thread upvalue mutation " .. i)
  h.eq(e[2](), i + 10, "live thread upvalue updated " .. i)
end
-- Dead threads: capture a table/closure, yield, then drop the coroutine.
for i = 1, 120 do
  local co = coroutine.create(function()
    local captured = {"dead" .. i, {i}}
    local function hold() return captured end
    coroutine.yield(hold)
    return captured[1]
  end)
  coroutine.resume(co)
  co = nil
  if i % 17 == 0 then collectgarbage("step", 1) end
end
collect_all()
-- Fresh closures with open upvalues still work after sweeping dead threads.
local fresh = {}
for i = 1, 80 do
  local v = i * 3
  fresh[i] = function() v = v + 1; return v end
end
collect_all()
for i = 1, 80 do
  h.eq(fresh[i](), i * 3 + 1, "fresh closure upvalue after thread sweep " .. i)
end
for i = 1, 24 do
  local e = live_threads[i]
  h.eq(e[2](), i + 10, "live thread still valid after dead-thread sweep " .. i)
end

-- Phase 4: live and dead strings/tables/closures interleaved in GC lists,
-- swept incrementally across many batches without corrupting anchors or
-- leaking memory.  Every live string must keep intern identity.
local live = {}
local live_keys = {}
for i = 1, 6000 do
  local s = "livekey:" .. i
  live_keys[i] = s
  live[s] = {i, "livedata:" .. i, function() return i end}
end
collect_all()
local function churn_batch(tag)
  local acc = 0
  local dead = {}
  for i = 1, 8000 do
    if i % 3 == 0 then
      local t = {i, "mix:" .. tag .. ":" .. i}
      dead[i % 256] = t
      acc = acc + t[1]
    elseif i % 3 == 1 then
      local s = "tmpstr:" .. tag .. ":" .. i
      dead[i % 256] = s
      acc = acc + #s
    else
      local f = function() return i + tag end
      dead[i % 256] = f
      acc = acc + f()
    end
    if i % 1999 == 0 then collectgarbage("step", 1) end
  end
  collectgarbage("step", 1)
  return acc
end
for round = 1, 4 do
  local acc = churn_batch(round)
  h.ok(acc > 0, "mixed batch " .. round .. " checksum")
end
for _ = 1, 16 do collectgarbage("step", 1) end
collect_all()
local bad = 0
for i = 1, 6000 do
  local s = "livekey:" .. i
  if not rawequal(s, live_keys[i]) then bad = bad + 1 end
  local e = live[s]
  if not e or e[1] ~= i or e[2] ~= "livedata:" .. i or e[3]() ~= i then
    bad = bad + 1
  end
end
h.eq(bad, 0, "interleaved live entries/strings survive incremental sweeps")

collect_all()
local mem_base = collectgarbage("count")
for round = 5, 8 do churn_batch(round) end
collect_all()
local mem_end = collectgarbage("count")
h.ok(mem_end < mem_base + 768, "mixed GC churn stays memory-bounded")

-- Phase 5: interpreter/JIT parity for table traversal plus incremental GC.
local function gc_mix(n)
  local sum = 0
  local keep = {}
  local weak = setmetatable({}, {__mode = "v"})
  for i = 1, n do
    local t = {i, i + 1, "m" .. (i % 29), k = {i, "j" .. i}}
    local f = function() return t[1] + #t[3] end
    t.f = f
    keep[i % 97] = t
    weak[i] = t
    sum = sum + f()
    if i % 113 == 0 then collectgarbage("step", 1) end
  end
  collect_all()
  for i = 1, 97 do
    local t = keep[i]
    if t then sum = sum + t.f() + t.k[1] end
  end
  return sum
end
local mix = h.jit_consistent(gc_mix, "gc_mix", 700)
h.eq(mix, gc_mix(700), "gc_mix checksum is deterministic")
h.ok(mix > 0, "gc_mix produced a checksum")

h.done()
