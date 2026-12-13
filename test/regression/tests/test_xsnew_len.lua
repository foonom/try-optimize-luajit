-- Regression: length of a string built from an external pointer (IR_XSNEW).
--
-- lj_opt_fold.c folds `FLOAD str.len` of an IR_XSNEW to the requested length,
-- which lj_str_new() always stores. The XSNEW producers are ffi.string() and
-- buffer:get()/tostring(), so the fold covers the FFI C-buffer -> Lua-string
-- path and the buffer read path. The length then feeds the string index
-- guards directly, removing the load and the length-derived CONV/guards.
--
-- Two safety rules are pinned here:
--   * an in-range constant length cannot raise, so when nothing else observes
--     the string DCE may drop the (dead) allocation;
--   * a runtime length may be out of range, and lj_str_new() raises "string
--     length overflow" for it, so the XSNEW must stay alive on that path.
-- A wrong fold would return the requested length without raising, or lose the
-- content/index checks, so the tests below compare against byte models and
-- exercise an overflow from an already-compiled trace.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local ok, ffi = pcall(require, "ffi")
h.ok(ok, "ffi library is available")
if not ok then h.done() return end

-- Deterministic, non-zero bytes so a truncated or shifted window changes both
-- the content and the first/last bytes.
local N = 64
local buf = ffi.new("char[?]", N)
for i = 0, N - 1 do buf[i] = 65 + (i * 7) % 26 end

-- Independent model: build the window one byte at a time from the cdata.
local function window(off, len)
  local t = {}
  for i = 0, len - 1 do t[i + 1] = string.char(buf[off + i]) end
  return table.concat(t)
end

-- Full small grid across the short/long interning boundary (12 bytes), the
-- 16/32-byte overlapping compare thresholds and the char[?] end.
local bad = 0
for off = 0, 16 do
  for len = 0, 20 do
    local s = ffi.string(buf + off, len)
    if s ~= window(off, len) then bad = bad + 1 end
    if #s ~= len then bad = bad + 1 end
    if s:byte(1) ~= buf[off] and len > 0 then bad = bad + 1 end
    if s:byte(-1) ~= buf[off + len - 1] and len > 0 then bad = bad + 1 end
  end
end
h.eq(bad, 0, "ffi.string content, length and edge bytes match the byte model")
h.eq(#ffi.string(buf, 0), 0, "a zero length is the empty string")
h.eq(ffi.string(buf, 0), "", "a zero length has no bytes")

-- The no-length form calls strlen and must keep the runtime length (the fold
-- only applies to the int-typed explicit length; this pins that it does not
-- turn strlen into a constant). Vary the NUL position around the buffer.
local zbuf = ffi.new("char[?]", 32)
for i = 0, 31 do zbuf[i] = 97 + i % 26 end

local function strlen_len_sum(rounds)
  local s = 0
  for i = 1, rounds do
    local k = i % 20
    zbuf[k] = 0
    s = s + #ffi.string(zbuf)
    zbuf[k] = 97 + k % 26
  end
  return s
end

local function strlen_model(rounds)
  local s = 0
  for i = 1, rounds do s = s + i % 20 end
  return s
end

h.eq(strlen_len_sum(1), 1, "strlen stops at the NUL placed at offset i%20")
h.eq(strlen_len_sum(3), 6, "strlen lengths follow the NUL position")
h.eq(h.jit_consistent(strlen_len_sum, "strlen_len_sum", 400), strlen_model(400),
  "ffi.string(ptr): JIT result matches the interpreter")

-- Length-only loops: the string itself is dead, so the length fold decides
-- everything the loop observes.
local function str_len_sum(rounds)  -- runtime length (keeps the allocation)
  local s = 0
  for i = 1, rounds do
    s = s + #ffi.string(buf + (i % 16), i % 9 + 1)
  end
  return s
end

local function str_const_len_sum(rounds)  -- constant length (allocation dead)
  local s = 0
  for i = 1, rounds do
    s = s + #ffi.string(buf + (i % 16), 16)
  end
  return s
end

local function str_len_model(rounds)
  local s = 0
  for i = 1, rounds do s = s + i % 9 + 1 end
  return s
end

h.eq(str_len_sum(1), 2, "runtime length is i%9+1")
h.eq(str_const_len_sum(1), 16, "constant length 16")
h.eq(h.jit_consistent(str_len_sum, "str_len_sum", 3000), str_len_model(3000),
  "runtime-length loop: JIT result matches the interpreter")
h.eq(h.jit_consistent(str_const_len_sum, "str_const_len_sum", 3000), 16 * 3000,
  "constant-length loop: JIT result matches the interpreter")

-- The string is observed, so the allocation must stay and the bytes must not
-- be lost when only the length is folded away.
local function str_content_sum(rounds)
  local s = 0
  for i = 1, rounds do
    local t = ffi.string(buf + (i % 16), 12)
    s = s + #t + t:byte(1) + t:byte(-1)
  end
  return s
end

local function content_model(rounds)
  local s = 0
  for i = 1, rounds do
    local off = i % 16
    s = s + 12 + buf[off] + buf[off + 11]
  end
  return s
end

h.eq(str_content_sum(17), content_model(17), "content and length of a live string")
h.eq(h.jit_consistent(str_content_sum, "str_content_sum", 2000),
  content_model(2000), "content-observed loop: JIT result matches the interpreter")

-- buffer:get() builds an XSNEW whose length is MIN(remaining, requested).
-- Draining a fresh buffer must clamp the last chunk, and an empty read is ""
-- (never nil), so a fold that ignored the requested size would over-read.
local buffer = require("string.buffer")
local fill = string.rep("abcdefgh", 16)  -- 128 bytes

local function drain(n)
  local b = buffer.new(#fill)
  b:put(fill)
  return b:get(n)
end

h.eq(drain(4), "abcd", "buffer:get(4) returns the first four bytes")
h.eq(drain(10), fill:sub(1, 10), "buffer:get(10) returns a prefix")
h.eq(drain(#fill + 10), fill, "buffer:get() clamps to the remaining bytes")
h.eq(drain(0), "", "a zero-size buffer:get() is empty")
h.eq(#drain(0), 0, "a zero-size buffer:get() has length 0")
h.eq(#drain(3), 3, "the chunk length is the requested size")

local function buf_get_sum(rounds)
  local b = buffer.new(#fill)
  local s = 0
  for _ = 1, rounds do
    b:put(fill)
    while true do
      local c = b:get(7)
      local n = #c
      if n == 0 then break end
      s = s + n
    end
  end
  return s
end

h.eq(buf_get_sum(1), #fill, "draining 7-byte chunks covers the whole payload")
h.eq(h.jit_consistent(buf_get_sum, "buf_get_sum", 20), 20 * #fill,
  "buffer drain loop: JIT result matches the interpreter")

-- Out-of-range length: lj_str_new() raises "string length overflow". Warm the
-- loop with a small length, then pass an oversized one. Folding the length
-- without keeping the XSNEW would silently return the length instead.
local function arg_len(m, rounds)
  local s = 0
  for i = 1, rounds do s = s + #ffi.string(buf, m) end
  return s
end

h.eq(arg_len(4, 2000), 4 * 2000, "runtime-length warm-up")
local raised = not pcall(arg_len, 0x7fffffff, 10)
h.ok(raised, "an out-of-range length still raises from a compiled trace")
raised = not pcall(arg_len, 0x7fffff00, 10)  -- exactly LJ_MAX_STR
h.ok(raised, "a length at the string limit still raises from a compiled trace")

-- Pin the IR effect (this needs the generated opcode/field tables, which are
-- not on the default package.path, so load them from the binary or the tree).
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

local vmdef = load_vmdef()
local irnames = vmdef.irnames
local str_len_field
for i = 0, 40 do
  if vmdef.irfield[i] == "str.len" then str_len_field = i end
end
h.ok(str_len_field ~= nil, "the generated IR field table names str.len")

local function op_name(ot)
  local o = ot >> 8
  return irnames:sub(6 * o + 1, 6 * o + 6)
end

-- Counts XSNEW and `FLOAD str.len` over the traces created by one function.
local function trace_ir_counts(fn, ...)
  local ju = require("jit.util")
  jit.flush()
  for _ = 1, 100 do fn(...) end
  local nxsnew, nlen = 0, 0
  for tr = 1, 64 do
    local info = ju.traceinfo(tr)
    if not info then break end
    for ins = 1, info.nins do
      local _, ot, _, op2 = ju.traceir(tr, ins)
      local name = op_name(ot)
      if name:match("^XSNEW") then nxsnew = nxsnew + 1 end
      if name:match("^FLOAD") and op2 == str_len_field then nlen = nlen + 1 end
    end
  end
  return nxsnew, nlen
end

local nx, nl = trace_ir_counts(str_len_sum, 3000)
h.eq(nl, 0, "runtime ffi.string length: no str.len load in the trace")
h.ok(nx > 0, "runtime ffi.string length: the XSNEW stays alive")

nx, nl = trace_ir_counts(str_const_len_sum, 3000)
h.eq(nl, 0, "constant ffi.string length: no str.len load in the trace")
h.eq(nx, 0, "constant ffi.string length: the dead allocation is elided")

nx, nl = trace_ir_counts(buf_get_sum, 20)
h.eq(nl, 0, "buffer:get() length: no str.len load in the trace")

h.done()
