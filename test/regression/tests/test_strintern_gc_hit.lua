-- Regression: intern hit-path GC rescue. Strings returned from the direct
-- mapped hit cache or a primary chain can be white-dead while the incremental
-- GC is sweeping strings; re-interning equal bytes must resurrect the object
-- instead of handing back one that the sweep is about to recycle. The check
-- must cover short (1..8), medium (9..32) and long (>32) hit paths while
-- incremental GC steps run between interning calls.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local ffi = require("ffi")
local byte = string.byte

local buf = ffi.new("char[128]")

local function fill(len, seed)
  for i = 0, len - 1 do
    buf[i] = (i * 37 + seed * 91 + 7) % 256
  end
end

local function fresh(len, seed)
  fill(len, seed)
  return ffi.string(buf, len)
end

local function verify(s, len, seed, what)
  h.eq(#s, len, what .. ": length")
  local ok = true
  for i = 1, len do
    if byte(s, i) ~= ((i - 1) * 37 + seed * 91 + 7) % 256 then
      ok = false
      break
    end
  end
  h.ok(ok, what .. ": payload")
end

-- 1. Interleave incremental GC steps with re-interning keys that were first
-- cached as temporarily unreferenced strings. The retained result of every
-- re-intern must keep its bytes across a later full collection.
local lens = {1, 3, 4, 8, 9, 17, 24, 32, 33, 64}
local retained = {}
for idx, len in ipairs(lens) do
  local seed = 10 + idx * 17
  local weak = setmetatable({}, { __mode = "v" })
  local function churn(n)
    local t = {}
    for i = 1, n do
      t[i] = "garbage:" .. i .. ":" .. fresh(len, (seed + i) % 251)
    end
    return t ~= nil
  end
  for round = 1, 60 do
    do
      local old = fresh(len, seed)
      weak[round] = old
      -- Warm the hit cache for this key, then release the strong reference.
      h.ok(rawequal(fresh(len, seed), old), ("warm identity len %d r %d"):format(len, round))
    end
    if round % 3 == 0 then churn(40) end
    collectgarbage("step", 1)
    -- Re-intern the same bytes without holding the previously returned object.
    local again = fresh(len, seed)
    verify(again, len, seed, ("resurrect len %d r %d"):format(len, round))
    retained[idx] = again
  end
  collectgarbage("collect")
  local final = fresh(len, seed)
  verify(final, len, seed, ("final len %d"):format(len))
  h.ok(rawequal(final, retained[idx]), ("final identity len %d"):format(len))
end

-- 2. Keep a hot string.char hit-cache loop running while the GC takes many
-- small incremental steps. Every created key must keep its bytes and compare
-- equal to a fresh string with the same key.
local keys = {}
for i = 0, 5 do
  keys[i] = string.char(65 + i, 97 + 7 * i, 48 + i, 10)
end
for i = 1, 40 do
  local garbage = {}
  for j = 1, 120 do garbage[j] = fresh(1 + (j + i) % 40, i + j) end
  collectgarbage("step", 1)
  for k = 0, 5 do
    local s = string.char(65 + k, 97 + 7 * k, 48 + k, 10)
    h.ok(rawequal(s, keys[k]), ("char key identity %d.%d"):format(i, k))
    h.eq(#s, 4, ("char key length %d.%d"):format(i, k))
    h.eq(byte(s, 4), 10, ("char key tail %d.%d"):format(i, k))
  end
end
collectgarbage("collect")
for k = 0, 5 do
  local s = string.char(65 + k, 97 + 7 * k, 48 + k, 10)
  h.ok(rawequal(s, keys[k]), ("char key final identity %d"):format(k))
end

h.done()
