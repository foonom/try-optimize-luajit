-- Regression: stock string.buffer finalizer fast path (src/lj_gc.c).
-- A buffer userdata whose resolved __gc is the built-in
-- buffer_method___gc skips the generic pcall/hook finalizer path.  These
-- checks pin the surrounding semantics:
--  * stock buffers are still finalized and released across GC cycles in
--    normal, COW and borrowed storage states;
--  * the stock finalizer reached through a different metatable still works;
--  * overridden __gc metamethods keep the generic path (arguments, contents,
--    error reporting through errfin and once-only finalization);
--  * hooks force the generic path without breaking finalization;
--  * regular userdata and ffi cdata finalizers are unaffected;
--  * JIT and interpreter produce the same churn result.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")
local buffer = require("string.buffer")
local ffi = require("ffi")

local stock_mt = debug.getmetatable(buffer.new(0))
local stock_gc = stock_mt.__gc
h.eq(type(stock_gc), "function", "stock buffer metatable exposes __gc")

local function gc_full()
  for _ = 1, 3 do collectgarbage("collect") end
end

-- 1. Stock buffers in plain, COW (set string) and borrowed (set cdata) states
-- are finalized and collected without disturbing each other.
local weak = setmetatable({}, { __mode = "v" })
local cdata_source = ffi.new("uint8_t[8]")
for i = 1, 160 do
  local b = buffer.new(32)
  b:put("stock-" .. i)
  if i % 3 == 0 then
    b:set("cow-string-" .. i)
  elseif i % 3 == 1 then
    cdata_source[0] = i % 251
    b:set(cdata_source, 4)
  end
  weak[i] = b
end
gc_full()
local left = 0
for _ in pairs(weak) do left = left + 1 end
h.eq(left, 0, "stock buffers in all storage states are collected after GC")

-- 2. A different metatable whose __gc is the stock function still frees the
-- buffer storage and is only finalized once.
local weak2 = setmetatable({}, { __mode = "v" })
for i = 1, 80 do
  local b = buffer.new(16)
  b:put("inherited-" .. i)
  if i % 2 == 0 then b:set("inherited-cow-" .. i) end
  debug.setmetatable(b, { __gc = stock_gc })
  weak2[i] = b
end
gc_full()
local left2 = 0
for _ in pairs(weak2) do left2 = left2 + 1 end
h.eq(left2, 0, "stock finalizer through custom metatable releases buffers")

-- 3. Overridden __gc metamethods keep the generic finalizer path: the
-- callback receives the buffer with its contents readable, counts once, and
-- errors are delivered through errfin instead of being swallowed.
local custom_finalized = 0
local custom_bytes = 0
local errfin_count = 0
local function on_errfin() errfin_count = errfin_count + 1 end
jit.attach(on_errfin, "errfin")
local custom_mt = {
  __gc = function(u)
    custom_finalized = custom_finalized + 1
    custom_bytes = custom_bytes + #tostring(u)
  end,
  __index = stock_mt,
  __len = stock_mt.__len,
  __tostring = stock_mt.__tostring,
}
for i = 1, 40 do
  local b = buffer.new(16)
  b:put("custom-" .. i)
  debug.setmetatable(b, custom_mt)
end
gc_full()
h.eq(custom_finalized, 40, "custom buffer __gc runs once per object")
local expect_bytes = 0
for i = 1, 40 do expect_bytes = expect_bytes + #("custom-" .. i) end
h.eq(custom_bytes, expect_bytes, "custom finalizer sees intact buffer contents")

local err_objects = 0
local errmt = {
  __gc = function(u)
    err_objects = err_objects + 1
    error("expected custom buffer finalizer error")
  end,
}
for i = 1, 5 do
  local b = buffer.new(8)
  b:put(i)
  debug.setmetatable(b, errmt)
end
gc_full()
h.eq(err_objects, 5, "erroring custom buffer finalizers run all objects")
h.eq(errfin_count, 5, "erroring custom buffer finalizers report via errfin")
jit.attach(on_errfin)

-- 4. Active hooks route stock buffers through the generic path, and custom
-- finalizers still run under a hook.
local hook_mt = {
  __gc = function() custom_finalized = custom_finalized + 1 end,
}
local hook_calls = 0
debug.sethook(function() hook_calls = hook_calls + 1 end, "", 10)
for i = 1, 30 do
  local b = buffer.new(16)
  b:put("hooked-" .. i)
  if i % 2 == 0 then debug.setmetatable(b, hook_mt) end
end
gc_full()
debug.sethook()
h.eq(custom_finalized, 55, "hooked custom buffer finalizer runs")
h.ok(hook_calls > 0, "count hook fired during hooked finalization")

-- 5. Regular userdata and cdata finalizers keep using the generic path.
local ud_fin = 0
local cd_fin = 0
for i = 1, 12 do
  local u = newproxy(true)
  getmetatable(u).__gc = function() ud_fin = ud_fin + 1 end
  local cd = ffi.gc(ffi.new("int[1]"), function() cd_fin = cd_fin + 1 end)
  if i == 1 then cd[0] = 7 end
end
gc_full()
h.eq(ud_fin, 12, "regular userdata finalizers unaffected")
h.eq(cd_fin, 12, "ffi cdata finalizers unaffected")

-- 6. JIT/interpreter parity for a buffer creation/finalization churn loop.
local function buffer_churn(n)
  local acc = 0
  local keep = {}
  for i = 1, n do
    local b = buffer.new(32)
    b:put(i)
    b:put(":")
    b:put(i * 3)
    acc = acc + #b + string.byte(tostring(b), 1)
    if i % 17 == 0 then keep[i] = b end
  end
  collectgarbage("collect")
  for _, b in pairs(keep) do acc = acc + #b end
  return acc
end
local want = buffer_churn(400)
h.eq(want, buffer_churn(400), "buffer churn is deterministic")
h.eq(h.jit_consistent(buffer_churn, "buffer finalizer churn", 400), want,
  "buffer churn: JIT result matches interpreter")

h.done()
