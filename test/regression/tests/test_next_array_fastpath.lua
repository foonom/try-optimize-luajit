-- Regression: the JIT records explicit next(t, k) array-part advances inline
-- instead of calling lj_tab_keyindex/lj_tab_next_tv when k is an integral
-- array index and the following array slot is non-nil. The guards must exit
-- to the interpreter for holes, type changes, resizes, hash entries, negative
-- or non-integral keys and invalid keys. Check both the fast path and all
-- fallbacks against the interpreter.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local function array_walk(t, rounds)
  local n, s = 0, 0
  for _ = 1, rounds do
    local k, v = next(t)
    while k ~= nil do
      n = n + 1
      if type(v) == "number" then
        s = s + v
      elseif type(v) == "string" then
        s = s + #v
      elseif v == true then
        s = s + 1
      end
      k, v = next(t, k)
    end
  end
  return n * 1000000 + s
end

local function interpreter_call(fn, ...)
  local was_on = jit.status()
  jit.off()
  jit.flush()
  local r = fn(...)
  jit.on()
  jit.flush()
  if not was_on then jit.off() end
  return r
end

-- Basic contiguous and mixed-type traversals through the array fast path.
local plain = {}
for i = 1, 64 do plain[i] = i end
h.eq(array_walk(plain, 1), 64002080, "contiguous array walk returns every entry")
h.eq(h.jit_consistent(array_walk, "array next fast path", plain, 3),
  192006240, "JIT array next matches interpreter")

local typed = { 10, "abcd", false, true, 25, "xy", nil, 7 }
h.eq(array_walk(typed, 2), 14000098, "mixed array values and hole")
h.eq(h.jit_consistent(array_walk, "mixed typed array next", typed, 2),
  14000098, "JIT mixed-type array next matches interpreter")

local hash_tail = { 1, 2, 3, a = 4, b = 5 }
h.eq(h.jit_consistent(array_walk, "array to hash next", hash_tail, 2),
  10000030, "JIT array-to-hash transition matches interpreter")

local zero = { [0] = 9, [1] = 1, [2] = 2 }
h.eq(h.jit_consistent(array_walk, "zero key next", zero, 2),
  6000024, "key zero and array start match interpreter")

local single = { 42 }
h.eq(h.jit_consistent(array_walk, "single element next", single, 3),
  3000126, "single-element array next matches interpreter")

-- Mutation after the fast-path trace is already compiled must take the guard
-- exits (or updated loads) and still produce the exact interpreter result.
local function check_mutation(label, build, mutate)
  local t, twin = build(), build()
  jit.flush()
  for _ = 1, 80 do array_walk(t, 2) end
  h.ok(h.trace_count() > 0, label .. ": trace compiled before mutation")
  mutate(t)
  mutate(twin)
  local got = array_walk(t, 2)
  local ref = interpreter_call(array_walk, twin, 2)
  h.eq(got, ref, label .. ": JIT result matches interpreter after mutation")
end

local function numeric16()
  local t = {}
  for i = 1, 16 do t[i] = i end
  return t
end

check_mutation("delete next array slot", numeric16,
  function(t) t[3] = nil end)
check_mutation("replace array value", numeric16,
  function(t) t[5] = 500 end)
check_mutation("change value type", numeric16,
  function(t) t[3] = "abcdef" end)
check_mutation("change false to true", function()
  local t = numeric16()
  t[5] = false
  return t
end, function(t) t[5] = true end)
check_mutation("change string to number", function()
  local t = numeric16()
  t[5] = "abc"
  return t
end, function(t) t[5] = 42 end)
check_mutation("fill nil hole", function()
  local t = numeric16()
  t[3] = nil
  return t
end, function(t) t[3] = 300 end)
check_mutation("append and grow array", numeric16, function(t)
  t[17] = 1700
  t[1000] = 1000000
end)
check_mutation("clear array slots", numeric16, function(t)
  for i = 1, 16 do t[i] = nil end
end)
check_mutation("add hash entry after array", numeric16,
  function(t) t.extra = 77 end)

-- Numeric keys at and around the array boundary, plus invalid and hash keys.
local function walk_from(t, k)
  local n = 0
  while k ~= nil do
    local nk = next(t, k)
    if nk == nil then break end
    n = n + 1
    k = nk
  end
  return n
end

local function probe_key(t, k)
  local ok, a, b = pcall(walk_from, t, k)
  return tostring(ok) .. ":" .. tostring(a) .. ":" .. tostring(b)
end

local edge = { 1, 2, 3, 4, 5, 6, 7, 8, [2.5] = 25, a = "x" }
local edge_keys = { -1, 0, -0.0, 1, 2, 2.5, 5, 8, 9, 1.5, 0 / 0, "a", "missing" }
local expected = {}
local was_on = jit.status()
jit.off()
jit.flush()
for i = 1, #edge_keys do expected[i] = probe_key(edge, edge_keys[i]) end
jit.on()
jit.flush()
for _ = 1, 100 do walk_from(edge, 1) end
h.ok(h.trace_count() > 0, "edge-key warm loop created a trace")
for i = 1, #edge_keys do
  h.eq(probe_key(edge, edge_keys[i]), expected[i],
    "next(t,k) edge key " .. tostring(edge_keys[i]) .. " matches interpreter")
end
if not was_on then jit.off() end

-- Pin that the hot array trace really uses the inline ALOAD path; without it
-- the puts above would still pass through the C traversal helper.
if jit.arch == "x64" then
  local function load_vmdef()
    local exe = arg and arg[-1]
    local bindir = exe and exe:match("^(.*)[/\\]")
    local paths = { dir .. "/../../../src/jit/vmdef.lua" }
    if bindir then table.insert(paths, 1, bindir .. "/jit/vmdef.lua") end
    for _, path in ipairs(paths) do
      local chunk = loadfile(path)
      if chunk then
        local ok2, vmdef = pcall(chunk)
        if ok2 and type(vmdef) == "table" and vmdef.irnames then return vmdef end
      end
    end
    return require("jit.vmdef")
  end
  local ju = require("jit.util")
  local irnames = load_vmdef().irnames
  local pin = {}
  for i = 1, 64 do pin[i] = i end
  jit.flush()
  for _ = 1, 80 do array_walk(pin, 2) end
  local naload = 0
  for tr = 1, 64 do
    local info = ju.traceinfo(tr)
    if not info then break end
    for ins = 1, info.nins do
      local _, ot = ju.traceir(tr, ins)
      if irnames:sub(6 * (ot >> 8) + 1, 6 * (ot >> 8) + 6) == "ALOAD " then
        naload = naload + 1
      end
    end
  end
  h.ok(naload > 0, "array next trace contains inline IR_ALOAD")
end

h.done()
