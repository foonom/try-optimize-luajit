-- Regression: lj_str_new() splits its cold hash/intern miss into a noinline
-- helper while the direct-mapped hit cache is served by a small leaf. The
-- out-of-line path must still preserve the hash, chain-hit caching, rehash
-- and allocation behavior, and the leaf must validate full payloads for both
-- the short compare and the longer inline 8-byte compare.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local ffi = require("ffi")
local byte, char, sub = string.byte, string.char, string.sub
local buf = ffi.new("char[512]")

local function fill(len, seed)
  for i = 0, len - 1 do
    buf[i] = (i * 113 + seed * 41 + 17) % 256
  end
end

local function fresh(len, seed)
  fill(len, seed)
  return ffi.string(buf, len)
end

local function checkbytes(s, len, seed, what)
  h.eq(#s, len, what .. ": length")
  for i = 1, len do
    if byte(s, i) ~= (((i - 1) * 113 + seed * 41 + 17) % 256) then
      h.ok(false, ("%s: byte %d"):format(what, i))
      return
    end
  end
end

-- 1. Longer strings (>32 bytes) exercise the inline 8-byte compare loop in
-- the leaf and in the noinline miss helper. Each fresh construction of equal
-- bytes must produce the same interned object; every single-byte variant must
-- stay a different string and table key.
local lens = {33, 34, 40, 41, 48, 63, 64, 100, 200}
local held = {}
for n, len in ipairs(lens) do
  local seed = 3 + n * 5
  local s = fresh(len, seed)
  checkbytes(s, len, seed, "create len " .. len)
  held[n] = s
  -- First repeat is a chain hit on the miss path, then cache hits in the leaf.
  for rep = 1, 6 do
    local copy = fresh(len, seed)
    checkbytes(copy, len, seed, ("repeat %d len %d"):format(rep, len))
    h.ok(rawequal(copy, s), ("repeat %d len %d identity"):format(rep, len))
  end
end

for _, len in ipairs(lens) do
  local seed = 91 + len
  local base = fresh(len, seed)
  local t = {[base] = "base"}
  for pos = 1, len do
    local b = byte(base, pos)
    local other = sub(base, 1, pos - 1) .. char(b ~ 1) .. sub(base, pos + 1)
    h.ok(other ~= base, ("one-byte variant %d/%d distinct"):format(pos, len))
    t[other] = pos
    h.eq(t[base], "base", ("base key survives variant %d/%d"):format(pos, len))
    h.eq(fresh(len, seed), base,
         ("base re-interns after variant %d/%d"):format(pos, len))
    t[other] = nil
  end
end

-- 2. Embedded NULs in long payloads are compared by length, not terminated by
-- the first NUL, across the 8-byte loop and the overlapping tail load.
for _, pos0 in ipairs({0, 7, 8, 15, 16, 31, 32, 39}) do
  fill(40, 100 + pos0)
  buf[pos0] = 0
  local sa = ffi.string(buf, 40)
  h.eq(#sa, 40, "NUL long string length at " .. pos0)
  h.eq(byte(sa, pos0 + 1), 0, "NUL survives interning at " .. pos0)
  local copy = ffi.string(buf, 40)
  h.ok(rawequal(sa, copy), "NUL long string repeated at " .. pos0)
  h.ok(rawequal(sa, ffi.string(buf, 40)), "NUL cache hit at " .. pos0)
  buf[pos0] = 1
  local different = ffi.string(buf, 40)
  h.ok(sa ~= different, "NUL vs nonzero distinct at " .. pos0)
  h.eq(byte(different, pos0 + 1), 1, "nonzero variant payload at " .. pos0)
  h.ok(rawequal(sa, ffi.string(buf, 40)) == false,
       "NUL string stays distinct at " .. pos0)
end

-- 3. Evict the 4096-slot hit cache, then re-intern a held long string so the
-- miss helper's chain-hit branch stores it back into the leaf's cache slot.
local evict = {}
for i = 1, 4200 do
  evict["evict:" .. i .. ":" .. string.rep("z", i % 37)] = i
end
for n, len in ipairs(lens) do
  local seed = 3 + n * 5
  local s = fresh(len, seed)
  checkbytes(s, len, seed, "post-evict len " .. len)
  h.ok(rawequal(s, held[n]), "post-evict identity len " .. len)
  h.ok(rawequal(fresh(len, seed), held[n]), "post-evict cache hit len " .. len)
end
evict = nil
collectgarbage("collect")
collectgarbage("collect")

-- 4. Sweep and recycle cached long blocks, then re-intern their old bytes and
-- allocate a same-class string with different bytes. The returned string must
-- still have its own payload and identity.
for n, len in ipairs({33, 40, 64, 100}) do
  local seed = 200 + n
  do
    local old = fresh(len, seed)
    h.ok(rawequal(old, fresh(len, seed)), "recycle pre-cache len " .. len)
  end
  for _ = 1, 3 do collectgarbage("collect") end
  local again = fresh(len, seed)
  checkbytes(again, len, seed, "re-intern after sweep len " .. len)
  local moved = fresh(len, seed + 1)
  checkbytes(moved, len, seed + 1, "new payload after sweep len " .. len)
  h.ok(again ~= moved, "old/new payloads stay distinct len " .. len)
  h.ok(rawequal(fresh(len, seed), again), "old re-intern identity len " .. len)
  h.ok(rawequal(fresh(len, seed + 1), moved), "new re-intern identity len " .. len)
end

-- 5. JIT and interpreter must agree on long-string interning in table keys.
local function work(n)
  local t, acc = {}, 0
  for i = 1, n do
    local len = 33 + (i % 19)
    local s = fresh(len, i % 200)
    local s2 = fresh(len, i % 200)
    t[s] = (t[s] or 0) + 1
    acc = acc + #s + (rawequal(s, s2) and 1 or 0)
  end
  for k, v in pairs(t) do acc = acc + #k * v end
  return acc
end
h.jit_consistent(work, "split intern work", 900)

h.done()
