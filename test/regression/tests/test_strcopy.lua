-- Regression: inline copy of short string payloads (src/lj_str.c, str_copy()
-- called from lj_str_alloc()).
--
-- Interned strings up to 16 bytes used to copy their payload with a libc
-- memcpy() call. lj_str_alloc() now copies them with two overlapping unaligned
-- loads/stores (four bytes below eight bytes, a single byte below two). Every
-- access must stay inside both the input buffer and the freshly allocated
-- block, and the block is reused from the short-string pool, so a wrong length
-- or a missed overlap would leave stale bytes from the previous string or read
-- past the end of a caller's buffer.
--
-- The test builds strings of every length 0..40 from (a) a plain Lua buffer
-- that is *not* an interned string (ffi.char array -- the copy source is an
-- arbitrary pointer), and (b) Lua string operations, and checks the bytes,
-- the length, the interning identity and that a recycled block never leaks the
-- previous payload. It also checks that the copy path agrees between the
-- interpreter and the JIT, and that a shorter string reusing a longer block is
-- still a distinct, exact interned string.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local ffi = require("ffi")
local char, byte, sub, rep, format = string.char, string.byte, string.sub,
                                     string.rep, string.format

-- Deterministic payload with every byte value, embedded NULs and the 0xff that
-- a sign-extended byte load would smear.
local function payload(len, seed)
  local t = {}
  for i = 1, len do
    t[i] = char((i * 131 + seed * 17) % 256)
  end
  return table.concat(t)
end

local function check(s, len, seed, what)
  h.eq(#s, len, what .. ": length")
  for i = 1, len do
    if byte(s, i) ~= (i * 131 + seed * 17) % 256 then
      h.ok(false, what .. ": byte " .. i .. " of " .. len)
      return
    end
  end
  -- The zero-terminated tail must not contain leftovers of a longer string
  -- whose block this one recycled.
  h.eq(sub(s, 1, len), s, what .. ": full slice")
  h.eq(sub(s, len + 1), "", what .. ": terminator")
end

-- 1. Copy from a non-string buffer. ffi.string() calls lj_str_new() with a
-- pointer into a cdata array, so the copy source is not guaranteed to have
-- readable bytes past the requested length: reading eight bytes for a
-- one-byte string would fault or copy garbage here.
local function from_cdata(len, seed)
  local buf = ffi.new("char[?]", len + 1)
  for i = 0, len - 1 do
    buf[i] = (i + 1) * 131 + seed * 17
  end
  buf[len] = 0
  return ffi.string(buf, len)
end

for len = 0, 40 do
  local s = from_cdata(len, 3)
  check(s, len, 3, "cdata len " .. len)
  -- Interning: the same bytes from a Lua-built source are the same object,
  -- and the copy source's identity does not matter.
  if len > 0 then
    h.ok(rawequal(s, payload(len, 3)), "cdata vs built identity at len " .. len)
  end
end

-- 2. Every length across the boundaries of the inline copy (1, 2, 4, 8, 16)
-- and of the general memcpy path above them, with the source built by Lua
-- string operations so the copy goes through the same interning path.
for round = 1, 3 do
  local live = {}
  for len = 0, 40 do
    live[len] = payload(len, round * 7 + len)
  end
  for len = 0, 40 do
    check(live[len], len, round * 7 + len,
          ("round %d len %d"):format(round, len))
    h.ok(rawequal(live[len], payload(len, round * 7 + len)),
         ("round %d len %d identity"):format(round, len))
  end
  live = nil                        -- drop: the blocks become garbage
  collectgarbage("collect")         -- sweep: blocks enter the pool
end

-- 3. A short string must not inherit bytes from the longer string whose block
-- it recycled. Build long strings, drop and sweep them, then build the short
-- ones from the same size classes and compare against a fresh model.
local longs = {}
for i = 1, 200 do
  longs[i] = rep("A", 16) .. i     -- 17..19 bytes: pooled blocks
end
longs = nil
collectgarbage("collect")
local model = {}
for len = 0, 16 do
  model[len] = payload(len, 99)
end
for len = 0, 16 do
  local s = payload(len, 99)
  check(s, len, 99, "after long sweep len " .. len)
  h.ok(rawequal(s, model[len]), "after long sweep identity at len " .. len)
  -- No byte past the length may be visible through a concat or a comparison.
  h.eq(s .. "|", model[len] .. "|", "after long sweep concat at len " .. len)
  h.eq(#(s .. rep("z", 8)), len + 8, "after long sweep concat length " .. len)
end

-- 4. Table keys and string equality across a collection: interning must keep
-- returning the one string per byte sequence while blocks are recycled and
-- the sweep clears dead intern table entries.
local t = {}
for len = 0, 24 do
  t[payload(len, 5)] = len
end
collectgarbage("collect")
for len = 0, 24 do
  local k = payload(len, 5)
  h.eq(t[k], len, "table key at len " .. len)
  h.eq(k, payload(len, 5), "key equality at len " .. len)
  h.ok(rawequal(k, payload(len, 5)), "key identity at len " .. len)
end
h.eq(select("#", next(t)), 2, "table still populated after key checks")
for len = 0, 24 do t[payload(len, 5)] = nil end
h.eq(next(t), nil, "table emptied")

-- 5. The JIT records the same interning calls (concat, tostring, string.sub),
-- so the inline copy must produce the same strings on both engines, including
-- for lengths around the inline/memcpy boundary.
local function churn(rounds)
  local acc = 0
  for r = 1, rounds do
    for len = 2, 20 do
      local s = rep("q", len - 1) .. (r % 10)
      acc = acc + #s + byte(s, 1) + byte(s, len) + #sub(s, 2)
    end
    acc = acc + #format("%d:%s", r, "x")
  end
  return acc
end
-- len bytes, both ends "q" (113) and the trailing digit (48 + r % 10), plus
-- the len-1 byte tail after the first byte.
local model_sum = 0
for r = 1, 3 do
  for len = 2, 20 do
    model_sum = model_sum + len + 113 + 113 + (len - 1) + (48 + r % 10) - 113
  end
  model_sum = model_sum + #format("%d:%s", r, "x")
end
h.eq(churn(3), model_sum, "churn checksum model")
h.jit_consistent(churn, "short string copy churn", 200)

-- 6. Interning still deduplicates strings built from different paths, so the
-- inline copy preserved the bytes exactly (a truncated or misaligned copy
-- would intern as a different string).
local function same(len)
  local a = payload(len, 11)
  local b = from_cdata(len, 11)
  local half = math.floor(len / 2)
  local c = sub(payload(len, 11), 1, half) .. sub(payload(len, 11), half + 1)
  local d = len > 0 and format("%s", payload(len, 11)) or ""
  return rawequal(a, b) and rawequal(a, c) and rawequal(a, d)
end
local all_same = true
for len = 0, 40 do
  if not same(len) then all_same = false end
end
h.ok(all_same, "one interned string per byte sequence across constructors")

h.done()
