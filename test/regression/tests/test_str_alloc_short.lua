-- Regression: lean short-string allocation and preloaded intern words in
-- src/lj_str.c. lj_str_new()/lj_str_new_tiny() pass the prefix/tail words they
-- already loaded to lj_str_new_miss8()/lj_str_new_miss32(), the common short
-- allocator takes pooled blocks with combined header/sid and hash/len stores
-- and copies up to 32 bytes with overlapping limbs, while long or refill
-- cases go through lj_str_alloc_slow(). The packed stores must still write
-- exact length/hash/header fields, clear cached pattern bits and preserve the
-- arena flag, and every short copy path must preserve all payload bytes.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local ffi = require("ffi")
local byte, char, sub, rep = string.byte, string.char, string.sub, string.rep

local buf = ffi.new("char[256]")

local function fill(len, seed)
  for i = 0, len - 1 do
    buf[i] = (i * 149 + seed * 61 + 7) % 256
  end
end

local function wantbyte(pos, seed)
  return ((pos - 1) * 149 + seed * 61 + 7) % 256
end

local function fresh(len, seed)
  fill(len, seed)
  return ffi.string(buf, len)
end

local function checkbytes(s, len, seed, what)
  h.eq(#s, len, what .. ": length")
  local ok = true
  for i = 1, len do
    if byte(s, i) ~= wantbyte(i, seed) then
      h.ok(false, ("%s: byte %d of %d"):format(what, i, len))
      ok = false
      break
    end
  end
  if ok then h.ok(true, what .. ": payload") end
end

-- 1. All short/medium/long boundaries. Fresh FFI strings always enter
-- lj_str_new() and miss the direct-mapped cache with changing payloads, so
-- the preloaded lo/hi words are exercised by the hit compare and both miss
-- helpers, including the short-copy limbs (8/16/32 byte overlaps).
local lens = {0, 1, 2, 3, 4, 7, 8, 9, 15, 16, 17, 24, 31, 32, 33, 40, 64}
local held = {}
for n, len in ipairs(lens) do
  local seed = 30 + n * 9
  local s = fresh(len, seed)
  checkbytes(s, len, seed, "len " .. len)
  held[n] = s
  h.ok(rawequal(fresh(len, seed), s), "identity len " .. len)
end

-- 1b. A one-byte edit at the start, middle or end must stay a distinct
-- interned string and table key, while the original re-interns by value.
for n, len in ipairs(lens) do
  if len > 0 then
    for _, pos in ipairs({1, math.floor((len + 1) / 2), len}) do
      local seed = 30 + n * 9
      fill(len, seed)
      buf[pos - 1] = (buf[pos - 1] + 1) % 256
      local other = ffi.string(buf, len)
      local s = held[n]
      h.ok(not rawequal(other, s), ("distinct variant len %d pos %d"):format(len, pos))
      h.eq(#other, len, ("variant length len %d pos %d"):format(len, pos))
      for i = 1, len do
        local want = wantbyte(i, seed)
        if i == pos then want = (want + 1) % 256 end
        if byte(other, i) ~= want then
          h.ok(false, ("variant byte len %d pos %d i %d"):format(len, pos, i))
          break
        end
      end
      local t = {[s] = "base", [other] = pos}
      h.eq(t[s], "base", ("base key len %d pos %d"):format(len, pos))
      h.eq(t[fresh(len, seed)], "base", ("base relookup len %d pos %d"):format(len, pos))
    end
  end
end

-- 2. Embedded NULs stay significant for the preloaded words and short copies.
for _, len in ipairs({1, 2, 3, 4, 8, 9, 16, 17, 31, 32, 33, 40}) do
  fill(len, 180 + len)
  buf[0] = 0
  buf[len - 1] = 0
  if len > 4 then buf[math.floor((len + 1) / 2) - 1] = 0 end
  local a = ffi.string(buf, len)
  local b = ffi.string(buf, len)
  h.ok(rawequal(a, b), "NUL identity len " .. len)
  h.eq(#a, len, "NUL length len " .. len)
  h.eq(byte(a, 1), 0, "NUL first byte len " .. len)
  h.eq(byte(a, len), 0, "NUL last byte len " .. len)
  buf[0] = 1
  local other = ffi.string(buf, len)
  h.ok(not rawequal(a, other), "NUL prefix differs len " .. len)
end

-- 3. Pooled reuse across GC, arena churn and sid reseeds. Many allocations
-- exceed the per-class chunks and STRID_RESEED_INTERVAL so blocks come from
-- arena chunks, reseed sid and recycle through the pool with packed headers.
do
  local live = {}
  for i = 1, 1200 do
    local len = (i % 32) + 1
    live[i] = fresh(len, i)
    if i % 211 == 0 then collectgarbage("step") end
  end
  for i = 1, 1200 do
    checkbytes(live[i], (i % 32) + 1, i, "churn live " .. i)
  end
  live = nil
  for _ = 1, 3 do collectgarbage("collect") end
end

-- 4. Cached pattern/class bits must not survive pooled block reuse, and the
-- copied payload of a recycled block must be exact for every short length.
for round = 1, 3 do
  local pats = {}
  for i = 1, 400 do
    local len = (i % 32) + 1
    local p = rep("a", len)
    if p:find("%a") ~= 1 or p:find("^[a-z]+$") ~= 1 then
      h.ok(false, "self-check pattern len " .. len)
    end
    pats[i] = p
  end
  pats = nil
  collectgarbage("collect")
  for i = 1, 400 do
    local len = (i % 32) + 1
    local s = rep("1", len)
    h.eq(string.find(s, "%a"), nil, ("reused block text len %d r %d"):format(len, round))
    h.eq(string.find(s, "%d+"), 1, ("reused block digits len %d r %d"):format(len, round))
    local bytes = fresh(len, 900 + i)
    checkbytes(bytes, len, 900 + i, ("reused payload len %d r %d"):format(len, round))
  end
  collectgarbage("collect")
end

-- 5. Shared prefix/suffix keys of different lengths and middle bytes around
-- the short/medium hash split must stay separate table keys.
do
  local t = {}
  local keys = {}
  for len = 4, 32 do
    local s = rep("P", 4) .. char(len) .. rep("S", math.max(0, len - 5))
    if #s > len then s = sub(s, 1, len) end
    keys[len] = s
    t[s] = len
  end
  for len = 4, 32 do
    local k = rep("P", 4) .. char(len) .. rep("S", math.max(0, len - 5))
    if #k > len then k = sub(k, 1, len) end
    h.eq(t[k], len, "shared prefix key len " .. len)
  end
  keys = nil
  collectgarbage("collect")
end

h.done()
