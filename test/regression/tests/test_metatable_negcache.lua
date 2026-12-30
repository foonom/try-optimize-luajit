-- Regression: a traced getmetatable()/setmetatable() on a metatable without
-- __metatable negative-caches that absence in a spare GCtab.nomm bit
-- (NOMM_METATABLE) and guards the trace with a tab.nomm load instead of a
-- repeated "__metatable" hash lookup. Every store path that can introduce the
-- key must clear nomm before the trace observes it: interpreter VM stores, the
-- recorder's FSTORE invalidation (including constant __metatable stores),
-- C/rawset setters, table.clear/serializer dictionary prep and metatable
-- replacement. This test checks those invalidation paths semantically against
-- an already-compiled reader/writer/setmetatable trace and pins the emitted
-- tab.nomm guard/store IR.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")
local jutil = require("jit.util")
local tnew = require("table.new")
local tclear = require("table.clear")
local jit_on = jit.status()

local function get_meta(obj, n)
  local m
  for _ = 1, n do m = getmetatable(obj) end
  return m
end

local function set_meta(obj, mt, n)
  local r
  for _ = 1, n do r = setmetatable(obj, mt) end
  return r
end

local function write_literal(t, v, n)
  for _ = 1, n do t.__metatable = v end
end

local function compile_get(obj)
  jit.flush()
  local m = get_meta(obj, 1000)
  if jit_on then
    h.ok(h.trace_count() > 0, "getmetatable loop compiled a trace")
  end
  return m
end

-- 1. Plain interpreter bytecode store clears the negative cache.
do
  local mt = { tag = 1 }
  local obj = setmetatable({}, mt)
  h.ok(compile_get(obj) == mt, "plain store: negative-cached reader returns mt")
  mt.__metatable = "plain-lock"
  h.eq(get_meta(obj, 1), "plain-lock",
       "plain assignment invalidates the compiled negative cache")
  h.ok(not pcall(setmetatable, obj, {}),
       "plain assignment makes compiled setmetatable refuse")
end

-- 2. C/rawset setter path clears nomm (lj_tab_set/Lua table setter).
do
  local mt = { tag = 2 }
  local obj = setmetatable({}, mt)
  h.ok(compile_get(obj) == mt, "rawset: negative-cached reader returns mt")
  rawset(mt, "__metatable", "raw-lock")
  h.eq(get_meta(obj, 1), "raw-lock",
       "rawset invalidates the compiled negative cache")
  h.ok(not pcall(setmetatable, obj, {}),
       "rawset makes compiled setmetatable refuse")
end

-- 3. A traced store to the constant key must emit tab.nomm invalidation, and
-- the same compiled writer must clear a different but same-layout metatable
-- that has the nil-valued key while a reader is hot on it.
do
  local function make_mt(v)
    return { tag = 3, __metatable = v }
  end
  local warm = make_mt("warm")
  local mt = make_mt("temp")
  mt.__metatable = nil  -- key stays in the slot with a nil value
  local obj = setmetatable({}, mt)
  jit.flush()
  for _ = 1, 20 do write_literal(warm, "warm", 100) end
  if jit_on then
    h.ok(h.trace_count() > 0, "literal writer loop compiled")
  end
  h.ok(get_meta(obj, 1000) == mt,
       "traced writer: negative-cached reader returns mt")
  write_literal(mt, "traced-lock", 100)
  h.eq(rawget(mt, "__metatable"), "traced-lock",
       "literal writer stored the lock value")
  h.eq(get_meta(obj, 1), "traced-lock",
       "compiled constant store clears the negative-cache guard")
  h.ok(not pcall(setmetatable, obj, {}),
       "compiled constant store makes setmetatable refuse")
end

-- 4. Variable string key store also clears the negative cache (VM and
-- recorder paths for dynamic string keys).
do
  local mt = { tag = 4 }
  local obj = setmetatable({}, mt)
  h.ok(compile_get(obj) == mt, "variable key: negative-cached reader returns mt")
  local key = "__metatable"
  mt[key] = "variable-lock"
  h.eq(get_meta(obj, 1), "variable-lock",
       "variable string key invalidates the compiled negative cache")
  h.ok(not pcall(setmetatable, obj, {}),
       "variable key makes compiled setmetatable refuse")
end

-- 5. The compiled setmetatable() trace itself carries the negative-cache
-- guard and must exit when the target's metatable gains __metatable.
do
  local mt = { tag = 5 }
  local newmt = { tag = 55 }
  local obj = setmetatable({}, mt)
  jit.flush()
  for _ = 1, 20 do set_meta(obj, mt, 100) end
  if jit_on then
    h.ok(h.trace_count() > 0, "setmetatable loop compiled a trace")
  end
  mt.__metatable = "set-lock"
  local ok = pcall(set_meta, obj, newmt, 1)
  h.ok(not ok,
       "compiled setmetatable refuses after the metatable gains __metatable")
  h.ok(debug.getmetatable(obj) == mt,
       "refused compiled setmetatable leaves the metatable unchanged")
  mt.__metatable = nil
  h.ok(set_meta(obj, newmt, 1) == obj,
       "removing __metatable lets compiled setmetatable run again")
  h.ok(debug.getmetatable(obj) == newmt,
       "setmetatable attached the replacement after removal")
end

-- 6. Shared metatables see the invalidation, nil-valued __metatable behaves
-- as absent, and table.clear/removal followed by re-adding stays coherent.
do
  local mt = { tag = 6 }
  local o1 = setmetatable({}, mt)
  local o2 = setmetatable({}, mt)
  jit.flush()
  h.ok(get_meta(o1, 1000) == mt, "shared mt: nil-valued key reads as absent")
  h.ok(get_meta(o2, 100) == mt, "shared mt: second object sees the same absence")
  mt.__metatable = "shared-lock"
  h.eq(get_meta(o1, 1), "shared-lock", "shared mt update reaches object 1")
  h.eq(get_meta(o2, 1), "shared-lock", "shared mt update reaches object 2")
  tclear(mt)
  h.ok(get_meta(o1, 1) == mt, "table.clear removes __metatable and returns mt")
  h.ok(get_meta(o2, 1) == mt, "table.clear is visible to the second object")
  mt.__metatable = "shared-lock-2"
  h.eq(get_meta(o1, 2), "shared-lock-2",
       "re-adding __metatable after table.clear is observed")
  mt.__metatable = nil
  h.ok(get_meta(o1, 2) == mt,
       "assigning nil removes the protection for compiled readers")
end

-- 7. The guard checks the runtime metatable loaded through the object, not
-- just the metatable observed when the trace was recorded.
do
  local mt1 = { tag = 7 }
  local obj = setmetatable({}, mt1)
  h.ok(compile_get(obj) == mt1, "metatable switch: initial reader returns mt1")
  local mt2 = { tag = 77, __metatable = "lock2" }
  setmetatable(obj, mt2)
  h.eq(get_meta(obj, 1), "lock2",
       "compiled reader observes a replacement metatable with __metatable")
  local mt3 = tnew(0, 0)
  local obj2 = setmetatable({}, mt3)
  h.ok(get_meta(obj2, 1) == mt3,
       "compiled negative cache returns the replacement unlocked metatable")
end

-- 8. The serializer string dictionary prep inserts keys through direct
-- lj_tab_newkey() calls and must clear nomm itself.
do
  local buffer = require("string.buffer")
  local dict = { "__metatable" }
  local obj = setmetatable({}, dict)
  h.ok(compile_get(obj) == dict, "buffer dict: initial reader returns dictionary")
  local b = buffer.new({ dict = dict })
  h.ok(type(b) ~= "nil", "buffer.new with dict returned a buffer")
  h.eq(rawget(dict, "__metatable"), 0,
       "serializer dict prep inserted __metatable = 0")
  h.eq(get_meta(obj, 1), 0,
       "compiled reader observes C-inserted __metatable in dictionary")
  h.ok(not pcall(setmetatable, obj, {}),
       "C-inserted __metatable makes setmetatable refuse")
end

-- 9. Pin the generated IR. Without the spare nomm bit the reader would hash
-- "__metatable" and the writer would not emit a nomm invalidation FSTORE.
local function load_vmdef()
  local exe = arg and arg[-1]
  local bindir = exe and exe:match("^(.*)[/\\]")
  local paths = { dir .. "/../../../src/jit/vmdef.lua" }
  if bindir then table.insert(paths, 1, bindir .. "/jit/vmdef.lua") end
  for _, path in ipairs(paths) do
    local chunk = loadfile(path)
    if chunk then
      local ok2, vmdef = pcall(chunk)
      if ok2 and type(vmdef) == "table" and vmdef.irnames then
        return vmdef
      end
    end
  end
  return require("jit.vmdef")
end

local vmdef = load_vmdef()
local irnames = vmdef.irnames
local nomm_field
for i = 0, 40 do
  if vmdef.irfield[i] == "tab.nomm" then nomm_field = i end
end
h.ok(nomm_field ~= nil, "generated IR field table names tab.nomm")

local function op_name(ot)
  local o = ot >> 8
  return irnames:sub(6 * o + 1, 6 * o + 6)
end

local function count_nomm_ops(run)
  jit.flush()
  run()
  local nload, nstore = 0, 0
  for tr = 1, 64 do
    local info = jutil.traceinfo(tr)
    if not info then break end
    local fref_field = {}
    for ins = 1, info.nins do
      local _, ot, op1, op2 = jutil.traceir(tr, ins)
      local name = op_name(ot)
      if name:match("^FREF") then
        fref_field[ins] = op2
      elseif name:match("^FLOAD") and op2 == nomm_field then
        nload = nload + 1
      elseif name:match("^FSTORE") then
        if fref_field[op1] == nomm_field then nstore = nstore + 1 end
      end
    end
  end
  return nload, nstore
end

if jit_on then
  local mt9 = { tag = 9 }
  local obj9 = setmetatable({}, mt9)
  local nload = count_nomm_ops(function()
    for _ = 1, 20 do get_meta(obj9, 200) end
  end)
  h.ok(nload > 0, "compiled getmetatable trace guards tab.nomm")

  local warm9 = { tag = 9, __metatable = "warm" }
  local _, nstore = count_nomm_ops(function()
    for _ = 1, 20 do write_literal(warm9, "warm", 100) end
  end)
  h.ok(nstore > 0, "compiled constant __metatable store invalidates tab.nomm")

  -- 10. Template duplication preserves negative-cache absence when the
  -- template has no __metatable key, so a newly constructed metatable does
  -- not force the hot reader onto a side trace.
  local function read_new(rounds)
    local mt = { tag = 10 }
    local obj = setmetatable({}, mt)
    return get_meta(obj, rounds)
  end
  jit.flush()
  local m10a = read_new(1000)
  local n10a = h.trace_count()
  local m10b = read_new(1000)
  local n10b = h.trace_count()
  h.ok(m10a and m10a.tag == 10 and m10b and m10b.tag == 10,
       "new table-literal metatables remain readable")
  h.ok(n10a > 0, "table-literal reader compiled a trace")
  h.eq(n10b, n10a,
       "table-literal metatable copy keeps the negative-cache guard on-trace")
end

h.done()
