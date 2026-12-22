-- Regression: small table allocation/teardown and template duplication cover
-- colocated arrays, inline hash nodes, external growth, nil value markers,
-- metamethod-named keys and metatable teardown.
--
-- src/lj_tab.c encodes both a colocated array (up to 16 slots) and an inline
-- hash part (2/4/8 nodes) in GCtab.colo. The free path and resize path must
-- still release exactly the right allocations, and lj_tab_dup() must preserve
-- copy semantics for template hash nodes (including the nil value marker and
-- t->nomm reset for keys named like metamethods).
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")
local tnew = require("table.new")
local tclear = require("table.clear")

-- Canonical digest of a small table: array part 1..n plus sorted string keys.
local function digest(t)
  local parts = { "#" .. tostring(#t) }
  for i = 1, #t do parts[#parts + 1] = tostring(t[i]) end
  local keys = {}
  for k, v in pairs(t) do
    if not (type(k) == "number" and k >= 1 and k <= #t) then
      keys[#keys + 1] = { k = tostring(k), v = tostring(v) }
    end
  end
  table.sort(keys, function(a, b) return a.k < b.k end)
  for i = 1, #keys do
    parts[#parts + 1] = keys[i].k .. "=" .. keys[i].v
  end
  return table.concat(parts, ",")
end

-- 1. Small constructors of all array/hash shapes, including inline/external
-- hash boundaries (8 -> >8 nodes) and array part growth (<=16 -> >16).
local shapes = {}
for a = 0, 20 do
  for _, hh in ipairs({ 0, 1, 2, 3, 4, 7, 8, 9, 16 }) do
    local t = tnew(a, hh)
    for i = 1, a do t[i] = i * 3 + 1 end
    for i = 1, hh do t["k" .. i] = i * 5 + 2 end
    -- Grow both parts to force inline hash/array separation and hash resize.
    for i = 1, 12 do t["g" .. i] = i * 7 end
    t[40 + a] = a * 11
    local sum = 0
    for i = 1, a do sum = sum + t[i] end
    for i = 1, hh do sum = sum + t["k" .. i] end
    for i = 1, 12 do sum = sum + t["g" .. i] end
    sum = sum + t[40 + a]
    local want = 0
    for i = 1, a do want = want + i * 3 + 1 end
    for i = 1, hh do want = want + i * 5 + 2 end
    for i = 1, 12 do want = want + i * 7 end
    want = want + a * 11
    h.eq(sum, want, "shape a=" .. a .. " h=" .. hh .. " preserves values")
    tclear(t)
    h.eq(next(t), nil, "shape a=" .. a .. " h=" .. hh .. " clears")
    for i = 1, 12 do t[i] = i end
    t.a = a
    h.eq(#t, 12, "shape a=" .. a .. " h=" .. hh .. " reuses cleared table")
    h.eq(t.a, a, "shape a=" .. a .. " h=" .. hh .. " reuses hash slot")
  end
end
collectgarbage("collect")

-- 2. Table literals with an inline array and inline hash template. The two
-- nil-valued string keys are stored as table value markers in the template;
-- TDUP must turn them back into real nils. The metamethod-named keys exercise
-- the t->nomm reset in lj_tab_dup().
local function copy_literals(n)
  local out = {}
  for i = 1, n do
    local t = {
      1, 2, 3, 4,
      a = 11, b = 22, c = 33, d = 44,
      nil1 = nil, nil2 = nil,
      __index = 42, __add = 7,
    }
    t.step = i
    out[i] = t
  end
  return out
end

local function digest_literals(ts)
  local out = {}
  for i = 1, #ts do
    local t = ts[i]
    out[i] = digest(t) ..
      ",raw=" .. tostring(rawget(t, "nil1")) .. "/" ..
      tostring(rawget(t, "nil2")) .. ",add=" .. tostring(rawget(t, "__add"))
  end
  return table.concat(out, ";")
end

local copyt = copy_literals(64)
local want_parts = {}
for i = 1, 64 do
  want_parts[i] = "#4,1,2,3,4,__add=7,__index=42,a=11,b=22,c=33,d=44,step=" ..
    i .. ",raw=nil/nil,add=7"
end
h.eq(digest_literals(copyt), table.concat(want_parts, ";"),
  "literal template copy restores nil markers and preserves keys/values")

-- The copied literal with __index = 42 must really expose that metamethod:
-- if t->nomm were left as all-absent, indexing would silently return nil
-- instead of raising the invalid-__index error.
local mt = copyt[1]
local probe = setmetatable({}, mt)
h.eq(rawget(mt, "__index"), 42, "copied literal keeps __index key")
h.eq(rawget(mt, "__add"), 7, "copied literal keeps __add key")
local ok, err = pcall(function() return probe.missing end)
h.ok(not ok, "copied literal's __index metamethod is visible (errors on 42)")
if not ok then
  h.ok(tostring(err):find("index", 1, true) ~= nil,
       "invalid __index reports an index/metamethod error")
end

h.eq(digest_literals(h.jit_consistent(copy_literals, "copy_literals", 200)),
  digest_literals(copy_literals(200)),
  "JIT literal template copies match the interpreter")

-- Confirm the hot literal loop was recorded as TDUP, not TNEW+stores.
local function ir_op_names()
  local exe = arg and arg[-1]
  local bindir = exe and exe:match("^(.*)[/\\]")
  local paths = { dir .. "/../../../src/jit/vmdef.lua" }
  if bindir then table.insert(paths, 1, bindir .. "/jit/vmdef.lua") end
  for _, path in ipairs(paths) do
    local chunk = loadfile(path)
    if chunk then
      local ok2, vmdef = pcall(chunk)
      if ok2 and type(vmdef) == "table" and vmdef.irnames then
        return vmdef.irnames
      end
    end
  end
  return require("jit.vmdef").irnames
end
local function trace_has_op(prefix)
  local ju = require("jit.util")
  local names = ir_op_names()
  for tr = 1, 10000 do
    local info = ju.traceinfo(tr)
    if not info then break end
    for ins = 1, info.nins do
      local _, ot = ju.traceir(tr, ins)
      local name = names:sub(6 * (ot >> 8) + 1, 6 * (ot >> 8) + 6)
      if name:match("^" .. prefix) then return true end
    end
  end
  return false
end
jit.flush()
for _ = 1, 100 do copy_literals(32) end
h.ok(trace_has_op("TDUP"), "hot literal loop records IR_TDUP")

-- 3. Lifecycle churn in both interpreter and JIT: allocate/drop inline and
-- external array/hash tables, metatables included, and collect cycles.
local function churn(n)
  local acc = 0
  for i = 1, n do
    local t = tnew(i % 17, i % 9)
    for j = 1, (i % 17) do t[j] = i + j end
    for j = 1, (i % 9) do t["k" .. j] = i * j end
    t["g" .. i] = i
    local mt = { __index = { marker = i }, __add = i }
    setmetatable(t, mt)
    acc = acc + #t + (t[1] or 0) + (t["k1"] or 0) + (t["g" .. i] or 0)
    t = nil
    mt = nil
  end
  return acc
end
local function churn_model(n)
  local acc = 0
  for i = 1, n do
    acc = acc + (i % 17) + (i % 17 >= 1 and (i + 1) or 0) +
      (i % 9 >= 1 and i or 0) + i
  end
  return acc
end
h.eq(churn(500), churn_model(500), "lifecycle churn matches its model")
h.eq(h.jit_consistent(churn, "churn", 500), churn_model(500),
  "JIT lifecycle churn matches the interpreter")

-- Weak tracking: dropped tables with metatables/cycles must be collectable
-- (no dangling inline/external parts or leaked metatable references).
local weak = setmetatable({}, { __mode = "v" })
for i = 1, 300 do
  local t = copy_literals(1)[1]
  weak[i] = t
  setmetatable(t, { __index = { marker = i } })
end
for _ = 1, 3 do collectgarbage("collect") end
local live = 0
for _ in pairs(weak) do live = live + 1 end
h.eq(live, 0, "metatable-bearing tables are collected")

-- 4. Array/hash growth and clear on a table shared across GC cycles.
local shared = tnew(4, 1)
for round = 1, 50 do
  shared[round * 13] = round
  shared["key" .. round] = round * 2
  if round % 7 == 0 then
    for j = 1, 4 do h.eq(shared["key" .. (round - j + 1)], (round - j + 1) * 2,
                          "mixed growth key survives") end
    collectgarbage("collect")
  end
end
for round = 1, 50 do
  h.eq(shared[round * 13], round, "mixed growth array value survives")
  h.eq(shared["key" .. round], round * 2, "mixed growth hash value survives")
end

-- 5. Repeated allocation/teardown of inline and external parts must not leak
-- table blocks or separated array/hash parts.
collectgarbage("collect")
local mem_before = collectgarbage("count")
for round = 1, 20 do
  local keep = {}
  for i = 1, 200 do
    local t = tnew(i % 17, i % 9)
    for j = 1, (i % 17) do t[j] = i + j end
    for j = 1, (i % 9) do t["m" .. j] = i * j end
    t[50] = i
    t["grown" .. i] = i
    setmetatable(t, { __index = { marker = i } })
    keep[i] = t
  end
  keep = nil
  collectgarbage("collect")
end
collectgarbage("collect")
local mem_after = collectgarbage("count")
h.ok(mem_after < mem_before + 64,
     "repeated table teardown keeps GC memory bounded")

h.done()
