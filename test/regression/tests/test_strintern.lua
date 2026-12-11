-- Regression: short-string interning (src/lj_str.c, lj_str_new) must identify
-- equal byte sequences and keep different byte sequences apart for every
-- length around the 12-byte inline-compare / memcmp split.
--
-- lj_str_new compares a candidate against an interned string of the same
-- hash and length. Short strings (<= 12 bytes) now use overlapping 16/32-bit
-- loads instead of a memcmp() call; the compare must never read outside the
-- candidate and must return exactly the memcmp() verdict, including for
-- embedded NUL bytes and differences in the middle or at the very end.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local char = string.char

-- Build a string of `len` bytes deterministically, including NULs.
local function make(len, seed)
  local t = {}
  for i = 1, len do
    t[i] = char((i * 73 + (seed or 0) * 29) % 256)
  end
  return table.concat(t)
end

local function nkeys(t)
  local n = 0
  for _ in pairs(t) do n = n + 1 end
  return n
end

-- Every length from 0 through 40 crosses the fast/medium path boundaries:
-- < 4 bytes (byte/16-bit), 4..8 and 9..12 (two/three 32-bit loads) and > 12
-- (memcmp). Each string is built freshly each time, so the intern table is
-- always entered through lj_str_new with a non-interned input buffer.
for len = 0, 40 do
  local s = make(len, 1)
  h.eq(#s, len, "constructed length " .. len)
  local bytes_ok = true
  for pos = 1, len do
    if s:byte(pos) ~= (pos * 73 + 29) % 256 then bytes_ok = false end
  end
  h.ok(bytes_ok, "constructed byte sequence " .. len)

  -- Equal content built through a different buffer must intern to the same
  -- object: a value lookup hits, and repeated interning must not accumulate
  -- duplicates. A compare that wrongly returns false on equal short strings
  -- produces distinct GCstr objects, which the count below (and the memory
  -- check further down) makes visible.
  local t = {}
  for _ = 1, 64 do
    local copy = make(len, 1)
    t[copy] = (t[copy] or 0) + 1
  end
  h.eq(t[s], 64, "equal content interns to one key at length " .. len)
  h.eq(nkeys(t), 1, "table has one key at length " .. len)

  -- Differing in any single byte must stay a distinct string and a distinct
  -- table key, whatever the first/last byte (the 32-bit loads overlap).
  for pos = 1, len do
    local b = s:byte(pos)
    local other = s:sub(1, pos - 1) .. char(b ~ 1) .. s:sub(pos + 1)
    h.ok(other ~= s, "one-byte difference at " .. pos .. " of " .. len)
    t[other] = "other"
    h.eq(t[s], 64, "original key survives neighbour at " .. pos .. "/" .. len)
    h.eq(t[other], "other", "neighbour is a distinct key at " .. pos .. "/" .. len)
    t[other] = nil
  end
end

-- Embedded NULs: the compare works on the explicit length, so NUL bytes are
-- part of the value and a suffix difference must not disappear.
h.ok("\0\0\0\0" ~= "\0\0\0\1", "trailing NUL byte is significant")
h.ok("a\0bc" ~= "a\0bd", "difference after an embedded NUL is significant")
h.ok("ab\0" ~= "ab\0\0", "embedded NUL plus extra byte is distinct")
h.eq(#"ab\0\0", 4, "NUL bytes count towards the length")
h.eq(string.byte("ab\0\0", 4), 0, "trailing NUL survives interning")

-- Repeatedly interning the same short content must not allocate a new GC
-- object per call. With GC stopped, a compare that returns false for equal
-- strings would grow the heap by ~20 bytes per call. JIT is off so the loop
-- cannot hoist the loop-invariant string.rep() call.
local function intern_alloc(len, n)
  local was_on = jit.status()
  jit.off()
  collectgarbage("stop")
  collectgarbage()
  local s = ("a"):rep(len)
  local before = collectgarbage("count")
  for _ = 1, n do local x = ("a"):rep(len); s = x end
  local after = collectgarbage("count")
  collectgarbage("restart")
  if was_on then jit.on() end
  h.ok(after - before < 32, ("interning %d-byte equal strings allocates nothing (%d -> %d KB)")
    :format(len, before, after))
  return #s
end
for _, len in ipairs({1, 2, 3, 4, 8, 9, 12, 13}) do
  h.eq(intern_alloc(len, 20000), len, "interned length " .. len)
end

-- The same interning work inside a hot loop: JIT-compiled and interpreted
-- results must agree (the recorder calls lj_str_new for the concat).
local function checksum(rounds)
  local acc = 0
  for r = 1, rounds do
    for len = 2, 12 do
      local s = string.rep("x", len) .. r % 10
      acc = acc + #s + s:byte(1) + s:byte(len + 1)
    end
  end
  return acc
end
local model = 0
for r = 1, 3 do
  for len = 2, 12 do
    model = model + (len + 1) + 120 + 48 + r % 10
  end
end
h.eq(checksum(3), model, "interning loop checksum")
h.jit_consistent(checksum, "interning loop", 300)

h.done()
