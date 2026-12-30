-- Regression: GC table traversal fast path and pipelined object/string sweep.
--
-- The collector now walks strong (__mode-less) tables through a dedicated
-- branch that hoists the weak-key/weak-value tests out of the array and hash
-- loops, marks tables/strings inline in gc_mark_fast(), and loads the next
-- object's nextgc link before processing the current object in gc_sweep()
-- and gc_sweepstr().  These checks pin the observable behavior around those
-- C-side loops:
--  * array and hash slots of strong tables, including holes, mixed keys and
--    cyclic references, stay reachable across full and incremental cycles;
--  * weak-key/weak-value/weak-key-value semantics are unchanged, including
--    strings (never weak) and numeric entries;
--  * userdata/FFI finalizers, closures with shared upvalues and suspended
--    coroutines (open upvalue lists) survive or get finalized correctly;
--  * dead and live objects mixed at the head of the GC list are swept
--    without corrupting anchors, and repeated churn does not leak memory;
--  * a churn function returns identical results in the interpreter and JIT.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local tostring, pairs = tostring, pairs

-- Phase 1: strong tables with dense/holey arrays, hash parts and cycles.
local N = 256
local roots = {}
for i = 1, N do
  local t = {}
  for a = 1, 48 do
    if a % 9 ~= 0 then
      t[a] = {i, a, tostring(a)}
    end
  end
  for k = 1, 24 do
    t["k" .. k] = {i, k}
  end
  t.ref = {t}
  roots[i] = t
end

local function verify(roots, from, to, step)
  local bad = 0
  for i = from, to, step or 1 do
    local t = roots[i]
    if not t then
      bad = bad + 1
    else
      for a = 1, 48 do
        if a % 9 == 0 then
          if t[a] ~= nil then bad = bad + 1 end
        else
          local v = t[a]
          if not v or v[1] ~= i or v[2] ~= a or v[3] ~= tostring(a) then
            bad = bad + 1
          end
        end
      end
      for k = 1, 24 do
        local v = t["k" .. k]
        if not v or v[1] ~= i or v[2] ~= k then bad = bad + 1 end
      end
      if not t.ref or t.ref[1] ~= t then bad = bad + 1 end
    end
  end
  return bad
end
h.eq(verify(roots, 1, N), 0, "strong table contents before GC")

local function make_garbage(tag, n)
  local tmp = {}
  for i = 1, n do
    tmp[i] = {i, "g" .. tag .. ":" .. i, function() return i end}
  end
  return #tmp
end

for round = 1, 4 do
  h.eq(make_garbage(round, 1500), 1500, "garbage allocation count")
  if round % 2 == 0 then
    collectgarbage("collect")
  else
    collectgarbage("step", 1)
    collectgarbage("collect")
  end
  h.eq(verify(roots, 1, N), 0,
       "strong table contents survive GC round " .. round)
end

-- Drop half the roots: the remaining half must stay intact while the dropped
-- tables become garbage at the head of the object list.
for i = 1, N, 2 do roots[i] = nil end
make_garbage("drop", 2000)
collectgarbage("collect")
collectgarbage("step", 1)
collectgarbage("collect")
h.eq(verify(roots, 2, N, 2), 0, "surviving strong tables after dropping half")
for i = 1, N, 2 do
  if roots[i] ~= nil then
    h.eq(roots[i], nil, "dropped root slot " .. i)
  end
end

-- Phase 2: weak tables keep their weak-key/value clearing rules and still
-- mark strong entries/strings.
local weakv = setmetatable({}, {__mode = "v"})
local keepv = {}
local deadv = {}
local deadf = function() return 1 end
weakv[1] = deadv
weakv[2] = keepv
weakv[3] = "weak-value-string"
weakv[4] = 42
weakv[5] = deadf
weakv[6] = "another-string"
deadv = nil
deadf = nil
collectgarbage("collect")
h.eq(weakv[1], nil, "weak-value table drops dead table value")
h.eq(weakv[2], keepv, "weak-value table keeps referenced value")
h.eq(weakv[3], "weak-value-string", "weak-value table keeps string value")
h.eq(weakv[4], 42, "weak-value table keeps number value")
h.eq(weakv[5], nil, "weak-value table drops dead function value")
h.eq(weakv[6], "another-string", "weak-value table keeps second string")

local weakk = setmetatable({}, {__mode = "k"})
local k1, k2 = {}, {}
weakk[k1] = "v1"
weakk[k2] = "v2"
weakk["strkey"] = "sv"
weakk[7] = "num"
k2 = nil
collectgarbage("collect")
h.eq(weakk[k1], "v1", "weak-key table keeps live table key")
h.eq(weakk["strkey"], "sv", "weak-key table keeps string key")
h.eq(weakk[7], "num", "weak-key table keeps number key")
local nk = 0
for _ in pairs(weakk) do nk = nk + 1 end
h.eq(nk, 3, "weak-key table removed dead table key")

local weakkv = setmetatable({}, {__mode = "kv"})
local kk = {}
weakkv[kk] = {"dead"}
weakkv[11] = 11
weakkv["sk"] = "sv"
kk = nil
collectgarbage("collect")
h.eq(weakkv[11], 11, "weak-key-value table keeps numeric pair")
h.eq(weakkv["sk"], "sv", "weak-key-value table keeps string pair")
local nkv = 0
for _ in pairs(weakkv) do nkv = nkv + 1 end
h.eq(nkv, 2, "weak-key-value table cleared both-weak table pair")

-- Phase 3: finalizers, closures with shared upvalues and open upvalues.
local finalized = 0
local live_u = {}
for i = 1, 20 do
  local u = newproxy(true)
  getmetatable(u).__gc = function() finalized = finalized + 1 end
  if i % 2 == 0 then live_u[#live_u + 1] = u end
end
collectgarbage("collect")
collectgarbage("collect")
h.eq(finalized, 10, "dead userdata finalizers run, live ones do not")
live_u = nil
collectgarbage("collect")
collectgarbage("collect")
h.eq(finalized, 20, "all userdata finalizers run after dropping live set")

local okffi, ffi = pcall(require, "ffi")
if okffi then
  local ffin = 0
  do
    local cd = ffi.gc(ffi.new("int[1]"), function() ffin = ffin + 1 end)
    h.ok(cd ~= nil, "ffi.gc creates a finalizable cdata")
  end
  collectgarbage("collect")
  collectgarbage("collect")
  h.eq(ffin, 1, "FFI finalizer runs through the finalizer table")
end

local function make_counter(start)
  local v = start
  return function() v = v + 1; return v end,
         function() return v end
end
local inc, peek = make_counter(10)
h.eq(peek(), 10, "shared upvalue initial value")
for _ = 1, 3 do
  make_garbage("uv", 300)
  collectgarbage("collect")
end
h.eq(inc(), 11, "closure mutates shared upvalue after GC")
h.eq(peek(), 11, "second closure sees mutation after GC")

local callbacks = {}
for i = 1, 64 do
  local base = i * 3
  callbacks[i] = function() return base end
end
make_garbage("cb", 1000)
collectgarbage("collect")
local cb_bad = 0
for i = 1, 64 do
  if callbacks[i]() ~= i * 3 then cb_bad = cb_bad + 1 end
end
h.eq(cb_bad, 0, "loop-created closures keep their captured upvalues")

local co = coroutine.create(function()
  local x = 41
  local function get() return x end
  coroutine.yield(get)
  x = x + 1
  return get
end)
local recovered, get1 = coroutine.resume(co)
h.ok(recovered and type(get1) == "function", "coroutine yields closure")
collectgarbage("collect")
h.eq(get1(), 41, "suspended coroutine open upvalue survives GC")
local resumed, get2 = coroutine.resume(co)
h.ok(resumed and type(get2) == "function", "coroutine resumes after GC")
collectgarbage("collect")
h.eq(get2(), 42, "suspended coroutine mutation visible after GC")

-- Dropping suspended coroutines exercises the thread open-upvalue sweep.
for i = 1, 40 do
  local deadco = coroutine.create(function()
    local captured = {i}
    coroutine.yield(function() return captured[1] end)
  end)
  coroutine.resume(deadco)
  deadco = nil
  if i % 8 == 0 then collectgarbage("step", 1) end
end
collectgarbage("collect")
collectgarbage("collect")

-- Phase 4: mixed live/dead object sweep and bounded memory under churn.
local function churn_cycle(tag)
  local live = {}
  local weak = setmetatable({}, {__mode = "v"})
  local acc = 0
  for i = 1, 1500 do
    local t = {i, i + 1, "c" .. tag .. ":" .. i, k = {i}}
    live[i % 400] = t
    weak[i] = t
    if i % 257 == 0 then collectgarbage("step", 1) end
    acc = acc + t[1] + t[2] + #t[3]
  end
  collectgarbage("collect")
  if not rawequal(weak[1201], live[1]) then acc = acc + 1 end
  if weak[1500] ~= nil then acc = acc + 1 end
  return acc
end
local warm = churn_cycle(0)
h.eq(churn_cycle(0), warm, "mixed churn checksum is deterministic")
collectgarbage("collect")
local base_mem = collectgarbage("count")
local bad_cycle = 0
for cycle = 1, 6 do
  local acc = churn_cycle(cycle)
  if acc <= 0 then bad_cycle = bad_cycle + 1 end
end
collectgarbage("collect")
local end_mem = collectgarbage("count")
h.eq(bad_cycle, 0, "mixed churn cycles produce valid checksums")
h.ok(end_mem < base_mem + 512, "mixed GC churn stays memory-bounded")

-- Phase 5: interpreter/JIT parity for the table-traversal + incremental GC path.
local function gc_mix(n)
  local s = 0
  local tab = {}
  for i = 1, n do
    local t = {i, i + 1, "k" .. (i % 13), k = "v" .. i}
    tab[i % 64] = t
    s = s + t[1] + #t[3]
    if i % 97 == 0 then collectgarbage("step", 1) end
  end
  collectgarbage("collect")
  for i = 1, 64 do
    local t = tab[i]
    if t then s = s + t[1] + #t.k end
  end
  return s
end
local mix = h.jit_consistent(gc_mix, "gc_mix", 500)
h.eq(mix, gc_mix(500), "gc_mix is deterministic")
h.ok(mix > 0, "gc_mix produced its checksum")

h.done()
