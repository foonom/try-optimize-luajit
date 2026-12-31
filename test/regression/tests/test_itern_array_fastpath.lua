-- Regression: the JIT records ITERN array-part steps inline instead of
-- calling lj_vm_next() for every contiguous array entry. The inline path must
-- exit to the interpreter/helper for holes, the array/hash boundary, type
-- changes, key zero, resizes and mutations after the trace is compiled.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local function pairs_walk(t, rounds)
  local n, s = 0, 0
  for _ = 1, rounds do
    for k, v in pairs(t) do
      n = n + 1
      if type(k) == "number" then
        s = s + k
      elseif type(k) == "string" then
        s = s + #k
      end
      if type(v) == "number" then
        s = s + v
      elseif type(v) == "string" then
        s = s + #v
      elseif v == true then
        s = s + 1
      end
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

local function numeric16()
  local t = {}
  for i = 1, 16 do t[i] = i end
  return t
end

-- Plain contiguous arrays, mixed types/holes, hash transitions and key zero.
local plain = numeric16()
h.eq(pairs_walk(plain, 1), 16000272, "pairs walk visits contiguous array")
h.eq(h.jit_consistent(pairs_walk, "itern array fast path", plain, 4),
  64001088, "JIT ITERN array walk matches interpreter")

local typed = { 10, "abcd", false, true, 25, "xy", nil, 7 }
h.eq(h.jit_consistent(pairs_walk, "itern mixed typed array", typed, 2),
  14000156, "JIT ITERN mixed-type array matches interpreter")

local hash_tail = { 1, 2, 3, a = 4, b = "abcd", c = true }
h.eq(h.jit_consistent(pairs_walk, "itern array to hash", hash_tail, 2),
  12000048, "JIT ITERN array-to-hash traversal matches interpreter")

local zero = { [0] = 9, [1] = 1, [2] = 2 }
h.eq(h.jit_consistent(pairs_walk, "itern key zero", zero, 2),
  6000030, "JIT ITERN key-zero array matches interpreter")

local single = { 42 }
h.eq(h.jit_consistent(pairs_walk, "itern single element", single, 3),
  3000129, "JIT ITERN single-element array matches interpreter")

local hash_only = { a = 3, b = "xy" }
h.eq(h.jit_consistent(pairs_walk, "itern hash only", hash_only, 2),
  4000014, "JIT ITERN hash-only table matches interpreter")

-- Mutation after the inline array trace is compiled must take guard exits or
-- reload state and still match the interpreter.
local function check_mutation(label, build, mutate)
  local t, twin = build(), build()
  jit.flush()
  for _ = 1, 80 do pairs_walk(t, 2) end
  h.ok(h.trace_count() > 0, label .. ": trace compiled before mutation")
  mutate(t)
  mutate(twin)
  local got = pairs_walk(t, 2)
  local ref = interpreter_call(pairs_walk, twin, 2)
  h.eq(got, ref, label .. ": JIT result matches interpreter after mutation")
end

check_mutation("delete array slot", numeric16,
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
check_mutation("add key zero", function()
  local t = numeric16()
  t[1] = nil
  return t
end, function(t) t[0] = 99 end)
check_mutation("add hash entry", numeric16,
  function(t) t.extra = 77 end)
check_mutation("delete whole array leaving hash", numeric16, function(t)
  for i = 1, 16 do t[i] = nil end
  t.a = 5
  t.b = 6
end)

-- Pin that the hot ITERN trace really contains an inline IR_ALOAD instead of
-- only loading through lj_vm_next().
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
  local pin = numeric16()
  jit.flush()
  for _ = 1, 80 do pairs_walk(pin, 2) end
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
  h.ok(naload > 0, "ITERN array trace contains inline IR_ALOAD")
end

h.done()
