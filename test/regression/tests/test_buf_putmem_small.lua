-- Regression: small copies in lj_buf_putmem().
--
-- lj_buf_putmem() now copies lengths up to 32 bytes with overlapping inline
-- loads/stores instead of calling memcpy, while longer copies and buffer
-- growth take the out-of-line slow path. Both buffer:putcdata() and
-- buffer:put(other_buffer) reach this helper, from the interpreter and from
-- traced code.
--
-- These assertions pin exact bytes across every small-copy width boundary,
-- unaligned source offsets, growth/COW transitions and JIT/interpreter parity.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")
local buffer = require("string.buffer")
local ffi = require("ffi")

local function payload(len, seed)
  local t = {}
  for i = 1, len do
    t[i] = string.char((i * 37 + seed * 53 + 11) % 256)
  end
  return table.concat(t)
end

-- 1. Direct putcdata across the 1/2/4/8/16/32-byte boundaries and the
-- long-copy path, including a source pointer offset by one byte.
do
  local raw = ffi.new("uint8_t[?]", 160)
  local src = ffi.cast("uint8_t *", raw)
  local b = buffer.new(8)
  for len = 0, 72 do
    local want = payload(len, len + 1)
    for i = 1, len do src[i - 1] = want:byte(i) end
    b:reset()
    b:putcdata(src, len)
    h.eq(b:tostring(), want, "putcdata len " .. len)
  end
  for len = 0, 40 do
    local want = payload(len, 97)
    for i = 1, len do raw[i] = want:byte(i) end
    b:reset()
    b:putcdata(src + 1, len)
    h.eq(b:tostring(), want, "unaligned putcdata len " .. len)
  end
end

-- 2. Constant-size hot loop, fixed capacity and growth.
local src = ffi.new("uint8_t[?]", 64)
for i = 0, 63 do src[i] = (i * 7 + 3) % 256 end
local want32 = {}
for i = 1, 32 do want32[i] = string.char(src[i - 1]) end
want32 = table.concat(want32)

local function put32_fixed(n)
  local b = buffer.new(4096)
  for _ = 1, n do b:putcdata(src, 32) end
  return b:tostring()
end
h.eq(put32_fixed(20), string.rep(want32, 20), "fixed putcdata(32) content")
h.eq(h.jit_consistent(put32_fixed, "put32_fixed(80)", 80),
  string.rep(want32, 80), "fixed putcdata(32) matches under JIT")

local function put32_grow(n)
  local b = buffer.new(8)
  for _ = 1, n do b:putcdata(src, 32) end
  return b:tostring()
end
h.eq(put32_grow(100), string.rep(want32, 100),
  "growing putcdata(32) preserves every byte")
h.eq(h.jit_consistent(put32_grow, "put32_grow(200)", 200),
  string.rep(want32, 200), "growing putcdata(32) matches under JIT")

-- 3. Other constant widths and dynamic lengths under the JIT.
for _, len in ipairs({ 0, 1, 2, 3, 4, 7, 8, 9, 15, 16, 17, 31, 32, 33, 64 }) do
  local function loop(n)
    local b = buffer.new(16)
    for _ = 1, n do b:putcdata(src, len) end
    return b:tostring()
  end
  local t = {}
  for i = 0, len - 1 do t[#t + 1] = string.char(src[i]) end
  local block = table.concat(t)
  h.eq(loop(5), string.rep(block, 5), "loop putcdata len " .. len)
  h.eq(h.jit_consistent(loop, "loop putcdata len " .. len, 80),
    string.rep(block, 80), "loop putcdata len " .. len .. " matches under JIT")
end

local function put_dynamic(n)
  local b = buffer.new(32)
  local acc = 0
  for i = 1, n do
    local len = i % 33
    b:reset()
    b:putcdata(src, len)
    acc = acc + #b + (len > 0 and string.byte(b:tostring(), len) or 0)
  end
  return acc
end
local function dynamic_model(n)
  local acc = 0
  for i = 1, n do
    local len = i % 33
    acc = acc + len + (len > 0 and src[len - 1] or 0)
  end
  return acc
end
h.eq(put_dynamic(200), dynamic_model(200), "dynamic putcdata matches model")
h.eq(h.jit_consistent(put_dynamic, "put_dynamic(200)", 200),
  dynamic_model(200), "dynamic putcdata matches under JIT")

-- 4. COW transition inside a hot loop: the first put must not mutate the
-- borrowed source cdata and later writes append normally.
local cow_src = ffi.new("uint8_t[?]", 32)
for i = 0, 31 do cow_src[i] = 65 + i % 26 end
local function put_cow(n)
  local b = buffer.new()
  b:set(cow_src, 32)
  for _ = 1, n do b:putcdata(src, 32) end
  return b:tostring()
end
local cow_prefix = {}
for i = 0, 31 do cow_prefix[i + 1] = string.char(cow_src[i]) end
cow_prefix = table.concat(cow_prefix)
h.eq(put_cow(10), cow_prefix .. string.rep(want32, 10),
  "putcdata appends to a COW buffer")
h.eq(h.jit_consistent(put_cow, "put_cow(80)", 80),
  cow_prefix .. string.rep(want32, 80), "COW putcdata matches under JIT")

-- 5. buffer:put(other_buffer) reaches lj_buf_putmem() through the interpreter
-- and the traced BUFPUT path; check small widths, long copies and growth.
do
  local dst = buffer.new(8)
  for len = 0, 72 do
    local s = payload(len, len + 200)
    local sb = buffer.new():put(s)
    dst:reset()
    dst:put(sb)
    h.eq(dst:tostring(), s, "buffer put buffer len " .. len)
  end
  local function bufcopy(n, len)
    local s = payload(len, 31)
    local sb = buffer.new():put(s)
    local d = buffer.new(8)
    for _ = 1, n do d:put(sb) end
    return d:tostring()
  end
  h.eq(bufcopy(3, 32), string.rep(payload(32, 31), 3),
    "buffer copy len 32 content")
  h.eq(h.jit_consistent(bufcopy, "bufcopy(80, 32)", 80, 32),
    string.rep(payload(32, 31), 80), "buffer copy len 32 matches under JIT")
end

h.done()
