-- Regression: medium-length key interning (src/lj_str.c).
--
-- Every key longer than 8 bytes now hashes through hash_sparse_body(), the
-- sparse ARX body inlined into hash_sparse() (and from there into
-- lj_str_new()/lj_str_resize()/lj_str_rehash_chain()); the separate 9..12 byte
-- and >32 byte out-of-line call paths are gone. The hash values must stay the
-- ones upstream's sparse hash produced: lj_str_resize() reinserts every
-- interned string by hash, so a mismatch would strand entries or split equal
-- strings into two GCstr objects.
--
-- The load-time compare covers every length up to 32 bytes without a memcmp()
-- call: two 64-bit loads for 8..16 bytes, a third for 17..24 and a fourth for
-- 25..32. The test builds every length around the 8/9, 12/13, 16/17, 24/25
-- and 32/33 boundaries from a caller buffer that is not a GC string, mutates
-- every byte position, interns formatted-number keys (the common 13..18 byte
-- temporary), churns enough medium keys to grow and sweep the intern table, and
-- compares JIT with interpreter results.

local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local ffi = require("ffi")
local char, byte, sub, concat, format =
  string.char, string.byte, string.sub, table.concat, string.format

-- Deterministic payload with every byte value and embedded NULs.
local function make(len, seed)
  local t = {}
  for i = 1, len do
    t[i] = char((i * 151 + seed * 37) % 256)
  end
  return concat(t)
end

-- Build the same bytes through a caller buffer that is not an interned string,
-- so lj_str_new() hashes and copies non-GC memory (where an out-of-bounds or
-- trailing-byte-insensitive hash/compare would show up).
local buf = ffi.new("char[80]")
local function from_cdata(len, seed)
  for i = 0, len - 1 do
    buf[i] = (i + 1) * 151 + seed * 37
  end
  return ffi.string(buf, len)
end

local function check_bytes(s, len, seed, what)
  h.eq(#s, len, what .. ": length")
  for i = 1, len do
    if byte(s, i) ~= (i * 151 + seed * 37) % 256 then
      h.ok(false, what .. ": byte " .. i .. " of " .. len)
      return
    end
  end
  h.eq(sub(s, 1, len), s, what .. ": full slice")
  h.eq(sub(s, len + 1), "", what .. ": zero tail")
end

-- 1. Every length 0..40 crosses the short/ARX hash boundary (8/9), the 16 and
-- 32 byte compare boundaries and the memcmp tail (33+). cdata and Lua
-- construction must intern to one object, and repeated construction must not
-- accumulate duplicates.
local model = {}
for len = 0, 40 do
  model[len] = make(len, len + 5)
  local sd = from_cdata(len, len + 5)
  check_bytes(sd, len, len + 5, "cdata len " .. len)
  h.eq(sd, model[len], "cdata vs Lua equality at len " .. len)
  if len > 0 then
    h.ok(rawequal(sd, model[len]), "cdata vs Lua identity at len " .. len)
  end
  h.ok(rawequal(make(len, len + 5), model[len]),
       "fresh Lua identity at len " .. len)
  local t = {}
  for _ = 1, 16 do
    local copy = make(len, len + 5)
    t[copy] = (t[copy] or 0) + 1
  end
  h.eq(t[model[len]], 16, "repeated intern hits one key at len " .. len)
end

-- 2. Flip every byte position around the 8/9, 12/13, 16/17, 24/25 and
-- 32/33 path boundaries.
-- A hash that ignored a byte, or a compare that skipped the overlap, would
-- make a mutated key compare equal to the original.
local lengths = { 8, 9, 12, 13, 15, 16, 17, 20, 24, 25, 31, 32, 33, 40 }
local keys = {}
for _, len in ipairs(lengths) do
  local s = model[len]
  keys[s] = len
  for pos = 1, len do
    local other = sub(s, 1, pos - 1) ..
                  char(byte(s, pos) ~ 0x5a) .. sub(s, pos + 1)
    h.ok(other ~= s, ("byte flip %d/%d is distinct"):format(pos, len))
    h.ok(not rawequal(other, s),
         ("byte flip %d/%d is a distinct object"):format(pos, len))
    keys[other] = -pos
    h.eq(keys[s], len, ("original key survives %d/%d"):format(pos, len))
    h.eq(keys[other], -pos, ("flipped key is distinct %d/%d"):format(pos, len))
    keys[other] = nil
  end
end
collectgarbage("collect")
for _, len in ipairs(lengths) do
  h.eq(keys[make(len, len + 5)], len, "model key survives collect at " .. len)
  h.ok(rawequal(from_cdata(len, len + 5), model[len]),
       "cdata identity after collect at " .. len)
end

-- 3. Formatted-number keys are the common medium temporary; the exact hash
-- values only have to be stable, not any particular bucket, but equal output
-- from separate formatting calls must intern to one object.
for _, len in ipairs({ 13, 14, 15, 16, 17, 18, 24, 32 }) do
  local fmt = "%0" .. len .. "d"
  local k = format(fmt, 4096 + len)
  h.eq(#k, len, "formatted key length " .. len)
  h.ok(rawequal(format(fmt, 4096 + len), k),
       "formatted key interns at len " .. len)
  h.ok(rawequal(sub(("0"):rep(len) .. k, len + 1), k),
       "formatted key matches cdata-style copy at len " .. len)
end

-- 4. Churn tens of thousands of unique 9..40 byte keys, growing the intern
-- table by several doublings, then drop them and collect (sweeping and maybe
-- shrinking the table) before a second batch. lj_str_resize() reinserts keys
-- from their stored hash; the retained model strings must still be found as
-- the same object after every resize and sweep.
local function churn(base, n)
  local t = {}
  for i = 1, n do
    local len = 9 + (i % 32)           -- 9..40 bytes: inlined ARX hash
    local k = format("%0" .. len .. "d", base + i)
    h.eq(#k, len, "churn key length")
    t[k] = i
  end
  return t
end

local live = churn(100000, 30000)
for i = 1, 64 do
  local len = 9 + (i % 32)
  local k = format("%0" .. len .. "d", 100000 + i)
  h.eq(live[k], i, "churn key survives intern-table growth")
  h.eq(keys[k], nil, "churn key is separate from the model set")
end
for _, len in ipairs(lengths) do
  h.ok(rawequal(make(len, len + 5), model[len]),
       "identity after intern-table growth at " .. len)
  h.eq(keys[model[len]], len, "key value after intern-table growth at " .. len)
end
live = nil
churn(200000, 30000)
for _, len in ipairs(lengths) do
  h.ok(rawequal(from_cdata(len, len + 5), model[len]),
       "identity after sweep at " .. len)
  h.eq(keys[model[len]], len, "key value after sweep at " .. len)
end
collectgarbage("collect")
for _, len in ipairs(lengths) do
  h.ok(rawequal(make(len, len + 5), model[len]),
       "identity after second sweep at " .. len)
end

-- 5. Repeatedly interning equal 9..40 byte content must not allocate a new
-- GC object. With GC stopped, a hash or 64-bit compare that returns false for
-- equal strings would grow the heap by a string object per call. Interns are
-- produced as a partial slice of a longer string, which allocates a fresh
-- candidate buffer every call and then has to hit the intern table; JIT is off
-- so the loop cannot hoist the slice.
local function intern_alloc(len, n)
  local was_on = jit.status()
  jit.off()
  collectgarbage("stop")
  collectgarbage()
  local base = ("abcdefghij"):rep(4)          -- 40 bytes
  local s = base:sub(1, len)
  local before = collectgarbage("count")
  for _ = 1, n do
    s = base:sub(1, len)
  end
  local after = collectgarbage("count")
  collectgarbage("restart")
  if was_on then jit.on() end
  h.ok(after - before < 32,
    ("interning %d-byte equal strings allocates nothing (%d -> %d KB)")
      :format(len, before, after))
  return #s
end
for _, len in ipairs({ 9, 12, 13, 16, 18, 24, 32, 33, 40 }) do
  h.eq(intern_alloc(len, 20000), len, "interned length " .. len)
end

-- 6. The same medium-key interning under the JIT must produce the interpreter
-- result, and must not fold a cdata-built key into a non-interned string.
local last_t
local function hash_work(n)
  local t = {}
  local acc = 0
  for i = 1, n do
    local len = 8 + (i % 33)            -- 8..40: both hash paths
    local k = from_cdata(len, len + 5)
    t[k] = (t[k] or 0) + 1
    acc = acc + #k
  end
  for k, v in pairs(t) do
    acc = acc + #k * v
  end
  last_t = t
  return acc
end
h.jit_consistent(hash_work, "medium-key interning", 2000)
for _, len in ipairs(lengths) do
  h.ok(rawequal(from_cdata(len, len + 5), model[len]),
       "identity after JIT workload at " .. len)
  h.ok(last_t[model[len]] and last_t[model[len]] > 0,
       "JIT table kept the interned key at " .. len)
end

-- 7. A formatted-number prefix that ends exactly at the 32-byte hash boundary
-- and one byte over it: both must intern like a literal.
local base32 = ("0123456789abcdef"):rep(2)          -- 32 bytes
local base33 = base32 .. "!"
h.ok(rawequal(base32:sub(1), base32), "32-byte literal identity")
h.ok(rawequal(("0123456789abcdef"):rep(2), base32), "32-byte concat identity")
h.ok(rawequal(("0123456789abcdef"):rep(2) .. "!", base33),
     "33-byte concat identity")
h.eq(#base32, 32, "32-byte length")
h.eq(#base33, 33, "33-byte length")

h.done()
