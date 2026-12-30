-- Regression: the short-key string hash (src/lj_str.c, hash_short() reached
-- through hash_sparse()/lj_str_new()).
--
-- Keys of 1..8 bytes use a length-specialized hash that reads the whole key
-- with overlapping 16/32-bit loads instead of the sparse ARX path; longer keys
-- go through the out-of-line sparse hash. The fast path is now inlined into
-- lj_str_new(), so every intern of a short temporary enters it directly.
--
-- A hash is not allowed to change interning identity or contents: equal byte
-- sequences must still be the same GCstr, different ones must stay distinct,
-- and the intern table must keep returning the original object after it grows
-- or shrinks (lj_str_resize() reinserts strings by hash). The test builds all
-- lengths around the 1..8 boundary from a non-string ffi buffer, mutates every
-- byte position of a key, and churns enough short keys to force the intern
-- table through several resizes and a full sweep, re-checking identity and
-- payloads each time.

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
-- so lj_str_new() hashes and copies non-GC memory.
local buf = ffi.new("char[64]")
local function from_cdata(len, seed)
  for i = 0, len - 1 do
    buf[i] = (i + 1) * 151 + seed * 37
  end
  return ffi.string(buf, len)
end

local function check(s, len, seed, what)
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

-- 1. Every length 0..24 crosses the short-key boundary (1..3, 4..8) and the
-- sparse path above it. The cdata construction and the Lua construction must
-- intern to one object and hash to the same chain.
local model = {}
for len = 0, 24 do
  model[len] = make(len, len + 5)
  local sd = from_cdata(len, len + 5)
  check(sd, len, len + 5, "cdata len " .. len)
  h.eq(sd, model[len], "cdata vs Lua equality at len " .. len)
  if len > 0 then
    h.ok(rawequal(sd, model[len]), "cdata vs Lua identity at len " .. len)
  end
  h.ok(rawequal(make(len, len + 5), model[len]),
       "fresh Lua identity at len " .. len)
end

-- 2. Flip every byte position. Lengths 1..8 use the short hash, 9..16 the
-- sparse hash; a hash that ignored a byte would still be correct (the full
-- compare decides), so this pins that the compare and the length filter stay
-- exact after the fast/slow split.
local keys = {}
for len = 1, 16 do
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

-- Table-key identity and contents through a collection and a string sweep.
collectgarbage("collect")
for len = 1, 16 do
  h.eq(keys[make(len, len + 5)], len, "key lookup after collect at " .. len)
  h.ok(rawequal(from_cdata(len, len + 5), model[len]),
       "cdata identity after collect at " .. len)
end

-- 3. Churn tens of thousands of unique 4..8 byte keys (base62 encoded), which
-- grows the intern table by several doublings. Then drop them, collect (the
-- sweep clears dead intern-table entries and may shrink it) and churn a second
-- batch. The retained model strings must still be found as the same object.
local alphabet = "0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ"
local function enc(i, len)
  local t = {}
  for j = 1, len do
    local d = i % 62
    t[j] = sub(alphabet, d + 1, d + 1)
    i = math.floor(i / 62)
  end
  return concat(t)
end

local function churn(base, n)
  local t = {}
  for i = 1, n do
    local len = 4 + (i % 5)       -- 4..8 bytes: short hash
    local k = enc(base + i, len)
    h.eq(#k, len, "churn key length")
    t[k] = i
  end
  return t
end

local live = churn(100000, 30000)
for i = 1, 64 do
  local len = 4 + (i % 5)
  local k = enc(100000 + i, len)
  h.eq(live[k], i, "churn key survives intern-table growth")
  h.eq(keys[k], nil, "churn key is separate from the model set")
end
for len = 1, 16 do
  h.ok(rawequal(make(len, len + 5), model[len]),
       "identity after intern-table growth at " .. len)
  h.eq(keys[model[len]], len, "key value after intern-table growth at " .. len)
end
live = nil
churn(200000, 30000)
for len = 1, 16 do
  h.ok(rawequal(from_cdata(len, len + 5), model[len]),
       "identity after sweep at " .. len)
  h.eq(keys[model[len]], len, "key value after sweep at " .. len)
end
collectgarbage("collect")
for len = 1, 16 do
  h.ok(rawequal(make(len, len + 5), model[len]),
       "identity after second sweep at " .. len)
end

-- 4. The same work under the JIT must not change the outcome, and the
-- compiler must not fold a key into a non-interned string.
local last_t
local function hash_work(n)
  local t = {}
  local acc = 0
  for i = 1, n do
    local len = 1 + (i % 8)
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
h.jit_consistent(hash_work, "short-key interning", 400)
for len = 1, 8 do
  h.ok(rawequal(from_cdata(len, len + 5), model[len]),
       "identity after JIT workload at " .. len)
  h.ok(last_t[model[len]] and last_t[model[len]] > 0,
       "JIT table kept the interned key at " .. len)
end

-- 5. Strings produced by the formatting/concat paths must intern against the
-- same short-key hash as plain literals.
h.ok(rawequal(tostring(12345), "12345"), "tostring interns like a literal")
h.ok(rawequal(format("%d", 987), "987"), "format interns like a literal")
h.ok(rawequal(concat({"1", "2", "3"}), "123"), "concat interns like a literal")
h.ok(rawequal(("ab"):rep(3), "ababab"), "rep interns like a literal")

h.done()
