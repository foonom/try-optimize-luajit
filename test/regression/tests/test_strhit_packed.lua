-- Regression: the direct-mapped intern hit cache packs the GCstr pointer in
-- the high 48 bits of StrHitSlot and a 16-bit length/signature tag in the low
-- bits. Short keys encode their exact length in the upper tag bits (so the
-- tag stays nonzero even when the ten signature bits are zero); long keys map
-- a zero ten-bit signature fragment to tag 1. Both a zero-fragment long key
-- and a fragment-1 long key therefore share the same nonzero tag, and two
-- strings can even share the same slot and tag while differing in the middle
-- bytes that the content signature ignores. Verify the tag/layout preserves
-- interning identity, payload comparison, table keys, GC recycling and the
-- short/long length boundary.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local ffi = require("ffi")
local bit = require("bit")
local band = bit.band

local buf = ffi.new("char[96]")
local u32buf = ffi.new("uint32_t[1]")
local K = 2654435761

local function mul32(a, b)
  return tonumber(ffi.cast("uint32_t",
    ffi.new("uint64_t", a) * ffi.new("uint64_t", b)))
end

-- Multiplicative inverse of the odd golden-ratio constant modulo 2^32.
local function inv32(a)
  local x = ffi.new("uint64_t", 1)
  local aa = ffi.new("uint64_t", a)
  for _ = 1, 5 do
    x = x * (ffi.new("uint64_t", 2) - aa * x)
  end
  return tonumber(ffi.cast("uint32_t", x))
end
local inv = inv32(K)
h.eq(mul32(K, inv), 1, "modular inverse of intern hash multiplier")

-- Internal content signature and hash for a key of length >= 4.
local function calc_h(s)
  local len = #s
  ffi.copy(u32buf, s, 4)
  local lo = u32buf[0]
  ffi.copy(u32buf, s:sub(len - 3), 4)
  local hi = u32buf[0]
  local sig = bit.bxor(len, lo, bit.rol(hi, 13))
  local hh = mul32(ffi.cast("uint32_t", sig), K)
  return sig, hh
end

-- Construct a len >= 9 key whose first word makes the content signature
-- equal to `sig`, whose last word is zero, and whose middle bytes carry
-- `marker` (which the signature does not read for len > 8).
local function make_sig_key(len, sig, marker)
  assert(len >= 9)
  for i = 0, len - 1 do buf[i] = 0 end
  u32buf[0] = ffi.cast("uint32_t", band(bit.bxor(sig, len), 0xffffffff))
  ffi.copy(buf, u32buf, 4)
  for i = 4, len - 5 do
    buf[i] = (i * 17 + marker * 29) % 256
  end
  return ffi.string(buf, len)
end

local function check_payload(s, len, marker, what)
  h.eq(#s, len, what .. ": length")
  local nik = 0
  for i = 4, len - 5 do
    if s:byte(i + 1) ~= (i * 17 + marker * 29) % 256 then
      nik = nik + 1
    end
  end
  h.eq(nik, 0, what .. ": middle bytes")
  h.eq(s:sub(-4), "\0\0\0\0", what .. ": zero tail word")
end

-- 1. Long keys (> 32): h0 has low ten bits 0 (mapped to tag 1) and h1 has low
-- ten bits 1 (tag 1), with the same top 13 bits, so both the slot index and the
-- packed tag collide. The full length+payload compare must keep them distinct.
do
  local top = 0x1234
  local h0 = top * 524288            -- top 13 bits = top, low 10 bits = 0
  local h1 = h0 + 1                  -- top 13 bits = top, low 10 bits = 1
  local sig0 = mul32(h0, inv)
  local sig1 = mul32(h1, inv)
  local a = make_sig_key(40, sig0, 11)
  local b = make_sig_key(40, sig1, 12)
  local got0 = select(2, calc_h(a))
  local got1 = select(2, calc_h(b))
  h.eq(sig0, mul32(h0, inv), "constructed long signature 0")
  h.eq(sig1, mul32(h1, inv), "constructed long signature 1")
  h.eq(got0, h0, "constructed long hash 0")
  h.eq(got1, h1, "constructed long hash 1")
  h.eq(top, math.floor(got0 / 524288), "same slot index")
  h.eq(top, math.floor(got1 / 524288), "same slot index 1")
  h.eq(band(got0, 0x3ff), 0, "zero tag fragment")
  h.eq(band(got1, 0x3ff), 1, "one tag fragment")

  h.ok(a ~= b, "colliding long keys distinct")
  h.ok(rawequal(a, make_sig_key(40, sig0, 11)),
       "long key 0 intern identity")
  h.ok(rawequal(b, make_sig_key(40, sig1, 12)),
       "long key 1 intern identity")
  for i = 1, 300 do
    local even = (i % 2 == 0)
    local want = even and a or b
    local marker = even and 11 or 12
    local what = even and "even long collision" or "odd long collision"
    -- Rebuild the same fresh key from bytes so every iteration re-interns.
    local copy = even and make_sig_key(40, sig0, 11)
                     or make_sig_key(40, sig1, 12)
    h.ok(rawequal(copy, want), what .. " identity " .. i)
    if i % 50 == 0 then
      check_payload(copy, 40, marker, what)
      check_payload(want, 40, marker, what)
    end
  end
  local map = {[make_sig_key(40, sig0, 11)] = 101,
               [make_sig_key(40, sig1, 12)] = 202}
  h.eq(map[make_sig_key(40, sig0, 11)], 101, "long collision key 0 lookup")
  h.eq(map[make_sig_key(40, sig1, 12)], 202, "long collision key 1 lookup")
  -- Overwrite the shared slot with key 1, drop key 0 and recycle it; key 1
  -- must stay cached and valid (invalidation compares the packed pointer).
  map = nil
  a = nil
  for _ = 1, 3 do collectgarbage("collect") end
  local keep = make_sig_key(40, sig1, 12)
  h.ok(rawequal(keep, b), "long key 1 survives key 0 recycle")
  check_payload(keep, 40, 12, "long key 1 after recycle")
  local trash = {}
  for i = 1, 120 do trash[i] = make_sig_key(40, sig1, 12):sub(1, 40) .. i end
  h.ok(rawequal(make_sig_key(40, sig1, 12), b),
       "long key 1 identity after churn")
  check_payload(b, 40, 12, "long key 1 after churn")
  h.ok(trash[1] ~= trash[2], "churn allocations stay distinct")
end

-- 2. Short keys (9..32): with a zero signature fragment the packed tag is
-- exactly length << 10. Two keys with the same length and signature share
-- both slot and tag (and differ only in unhashed middle bytes).
for _, len in ipairs({9, 10, 12, 16, 17, 24, 31, 32}) do
  local top = (len == 32) and 0x1fff or (len * 97) % 8192
  local hh = top * 524288
  local sig = mul32(hh, inv)
  local k1 = make_sig_key(len, sig, 21)
  local k2 = make_sig_key(len, sig, 22)
  local _, got = calc_h(k1)
  h.eq(got, hh, "short zero-fragment hash len " .. len)
  h.eq(band(got, 0x3ff), 0, "short zero fragment len " .. len)
  h.eq(bit.band(len * 1024, 0xffff), len * 1024,
       "short tag length field len " .. len)
  h.ok(k1 ~= k2, "short tag collision distinct len " .. len)
  h.ok(rawequal(k1, make_sig_key(len, sig, 21)),
       "short key 1 identity len " .. len)
  h.ok(rawequal(k2, make_sig_key(len, sig, 22)),
       "short key 2 identity len " .. len)
  for i = 1, 80 do
    local one = (i % 2 == 0)
    local copy = one and make_sig_key(len, sig, 21)
                      or make_sig_key(len, sig, 22)
    local want = one and k1 or k2
    h.ok(rawequal(copy, want),
         ("short collision identity len %d rep %d"):format(len, i))
  end
  check_payload(k1, len, 21, "short key 1 len " .. len)
  check_payload(k2, len, 22, "short key 2 len " .. len)
end

-- 3. Every short key length 1..32 keeps a nonzero encoded-length tag, exact
-- payloads, and stable identities across repeated cache hits and GC sweeps.
local short_keys, short_markers = {}, {}
for len = 1, 32 do
  for i = 0, len - 1 do
    buf[i] = (len * 31 + i * 73 + 129) % 256
  end
  buf[0] = 160 + len
  local s = ffi.string(buf, len)
  short_keys[len] = s
  short_markers[len] = s:byte(1)
  for rep = 1, 6 do
    local copy
    for i = 0, len - 1 do
      buf[i] = (len * 31 + i * 73 + 129) % 256
    end
    buf[0] = 160 + len
    copy = ffi.string(buf, len)
    h.ok(rawequal(copy, s), ("short length %d rep %d identity"):format(len, rep))
    h.eq(#copy, len, ("short length %d rep %d size"):format(len, rep))
  end
end
for _ = 1, 2 do collectgarbage("collect") end
for len = 1, 32 do
  local s = short_keys[len]
  h.eq(#s, len, "held short length " .. len)
  h.eq(s:byte(1), short_markers[len], "held short first byte " .. len)
  for i = 0, len - 1 do
    local want = (len * 31 + i * 73 + 129) % 256
    if i == 0 then want = 160 + len end
    if s:byte(i + 1) ~= want then
      h.ok(false, ("held short byte %d len %d"):format(i + 1, len))
      break
    end
  end
end

-- 4. Length 32 uses the short tag; length 33 uses the long tag handling.
do
  local s32 = string.rep("\255", 32)
  local s33 = string.rep("\255", 33)
  local s32b = string.rep("\255", 32):sub(1)
  local s33b = string.rep("\255", 33):sub(1)
  h.ok(rawequal(s32, s32b), "len 32 identity")
  h.ok(rawequal(s33, s33b), "len 33 identity")
  h.ok(s32 ~= s33, "len 32 and 33 distinct")
  for _ = 1, 50 do
    h.ok(rawequal(string.rep("\255", 32), s32), "len 32 repeated hit")
    h.ok(rawequal(string.rep("\255", 33), s33), "len 33 repeated hit")
  end
  h.eq(#s32, 32, "len 32 size")
  h.eq(#s33, 33, "len 33 size")
end

-- 5. JIT and interpreter must produce the same identity/payload checksum.
local function work(n)
  local t, acc = {}, 0
  for i = 1, n do
    local len = 8 + (i % 24)
    for j = 0, len - 1 do buf[j] = (j * 7 + i * 13 + 5) % 256 end
    local k = ffi.string(buf, len)
    local k2 = ffi.string(buf, len)
    t[k] = (t[k] or 0) + 1
    acc = acc + #k + (rawequal(k, k2) and 1 or 0)
  end
  for k, v in pairs(t) do
    acc = acc + #k * v
  end
  return acc
end
h.jit_consistent(work, "packed intern hit cache under JIT", 300)

h.done()
