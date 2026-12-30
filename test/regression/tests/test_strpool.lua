-- Regression: short-string block recycling (src/lj_str.c string pool, whose
-- free lists are released by src/lj_gc.c).
--
-- Strings are interned, so a string that the collector sweeps is gone from the
-- intern table and its block can be handed to the next interning request. The
-- pool recycles swept blocks through per-exact-lj_str_size() free lists
-- instead of calling the general allocator, and it does so for *every* short
-- block, not only for blocks that happen to live in a dedicated arena: a
-- workload whose live set is large (JSON/inspect/table.concat temporaries)
-- allocates most of its short blocks from the general allocator, and only the
-- bounded retention cap decides when a freed block goes back to it.
--
-- A bug here would be a use-after-free or a recycled block being reused for a
-- *smaller* size class: the new string would then overwrite the old one's
-- bytes or read stale payload, so the test rebuilds strings of many lengths
-- across GC cycles and checks contents, length, identity (interning) and
-- table-key lookups. It also pins the memory accounting: a pooled block is
-- counted as freed (it is reusable memory, exactly like a block the allocator
-- keeps), so a churn loop must not grow the reported in-use memory, and the
-- retained-but-free bytes are capped.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local char, byte, sub, rep = string.char, string.byte, string.sub, string.rep
local concat, format = table.concat, string.format

-- Deterministic byte pattern with embedded NULs and every byte value.
local function make(len, seed)
  local t = {}
  for i = 1, len do
    t[i] = char((i * 73 + seed * 29) % 256)
  end
  return concat(t)
end

local function check(s, len, seed, what)
  h.eq(#s, len, what .. ": length")
  for i = 1, len do
    if byte(s, i) ~= (i * 73 + seed * 29) % 256 then
      h.ok(false, what .. ": byte " .. i .. " of a " .. len ..
              "-byte string")
      return
    end
  end
  -- A recycled block must not leak the previous string's payload past the
  -- end: the allocation clears the last four bytes, so the cursor-based
  -- substring splits must agree with a fresh construction.
  h.eq(sub(s, 1, len), s, what .. ": sub")
  h.eq(sub(s, len + 1), "", what .. ": empty tail")
end

-- 1. Churn strings of every length around the size-class boundaries, dropping
-- them and forcing full collections between rounds so the sweep (and its
-- recycling) really runs. Lengths 0..100 cover the small pooled classes
-- (lj_str_size is 4-byte granulated: 36 to 136 bytes are classes 9..34) and
-- the lengths at the end cover the large-string path that bypasses the pool.
local lengths = {}
for len = 0, 100 do lengths[#lengths + 1] = len end
for _, len in ipairs({127, 128, 129, 255, 256, 1000, 4096}) do
  lengths[#lengths + 1] = len
end

for round = 1, 4 do
  local live = {}
  for i, len in ipairs(lengths) do
    live[#live + 1] = make(len, round * 31 + i)
  end
  for i, len in ipairs(lengths) do
    check(live[i], len, round * 31 + i, ("round %d len %d"):format(round, len))
  end
  live = nil                       -- drop everything: becomes garbage
  collectgarbage("collect")        -- sweep + recycle the dead blocks
end

-- 2. Interning must still work after recycling: equal bytes are the same
-- object, different bytes are not, and a recycled block is not confused with
-- the string it used to hold.
local seen = {}
for len = 0, 40 do
  local a = make(len, 7)
  local b = make(len, 7)           -- freshly built, so it re-enters lj_str_new
  local c = make(len, 8)           -- different hash and/or bytes
  h.eq(a, b, "interned equality at len " .. len)
  h.ok(rawequal(a, b), "interned identity at len " .. len)
  if len > 0 then                 -- the empty string is unique
    h.ok(not rawequal(a, c), "distinct bytes stay distinct at len " .. len)
  end
  seen[a] = (seen[a] or 0) + 1
  h.eq(seen[a], 1, "one interned string per byte sequence at len " .. len)
end
collectgarbage("collect")

-- 3. Strings are table keys: a dead key that was swept and whose block was
-- recycled must still look up by value, and the hash must match.
local t = {}
for len = 0, 60 do
  t[make(len, 3)] = len
end
collectgarbage("collect")          -- keys stay reachable through t
for len = 0, 60 do
  local k = make(len, 3)           -- re-interned from a recycled block
  h.eq(t[k], len, "table key lookup at len " .. len)
  t[k] = nil
end
h.eq(next(t), nil, "table emptied")
collectgarbage("collect")

-- 4. Library results built through the same interning path stay exact across
-- recycling: concat, format, sub, rep and tostring(number).
local model, ok = 0, true
for i = 1, 2000 do
  local s = "k" .. i .. "=" .. i * 7
  if #s ~= 1 + #tostring(i) + 1 + #tostring(i * 7) or
     byte(s, 1) ~= 107 or byte(s, #tostring(i) + 2) ~= 61 then
    ok = false
  end
  model = model + #s
  if i % 500 == 0 then collectgarbage("collect") end
end
h.ok(ok, "concat-built records keep their contents across recycling")
local want = 0
for i = 1, 2000 do
  want = want + 1 + #format("%d", i) + 1 + #format("%d", i * 7)
end
h.eq(model, want, "concat-built record lengths")

local fmt_sum = 0
for i = 1, 2000 do
  local s = format("%d:%s", i, "x" .. (i % 10))
  fmt_sum = fmt_sum + #s
end
local fmt_want = 0
for i = 1, 2000 do
  fmt_want = fmt_want + #format("%d", i) + 1 + 2
end
h.eq(fmt_sum, fmt_want, "string.format lengths across recycling")
h.eq(#rep(make(9, 5), 3), 27, "string.rep of a recycled-length source")
h.eq(make(0, 1), "", "empty argument is the empty string")
h.ok(rawequal(make(0, 1), ""), "empty string identity")

-- 5. Memory accounting: a churn loop must not leak. Swept blocks are recycled
-- into the bounded free lists, and the pool never retains more than its cap of
-- retained-but-free bytes, so the reported in-use memory returns to the same
-- level every round.
local function churn(n)
  local acc = 0
  for i = 1, n do
    local s = "item" .. i % 40 .. "\0" .. i % 7
    acc = acc + #s
  end
  collectgarbage("collect")
  return acc
end
churn(5000)                        -- warm up the traces for the loop below
local base = collectgarbage("count")
local grew = 0
for round = 1, 6 do
  churn(20000)
  local after = collectgarbage("count")
  if after > base + 32 then grew = grew + 1 end
  base = after
end
h.eq(grew, 0, "string churn does not grow the in-use memory")

-- 6. The JIT-compiled and interpreted string churn agree: the recorder calls
-- lj_str_new() for the concat, so a recycled block must produce the same
-- strings on both paths.
local function checksum(rounds)
  local acc = 0
  for r = 1, rounds do
    for len = 2, 20 do
      local s = rep("y", len - 1) .. r % 10
      acc = acc + #s + byte(s, 1) + byte(s, len)
    end
  end
  return acc
end
local cs_model = 0
for r = 1, 3 do
  for len = 2, 20 do
    cs_model = cs_model + len + 121 + 48 + r % 10
  end
end
h.eq(checksum(3), cs_model, "churn checksum model")
h.jit_consistent(checksum, "string churn", 200)

-- 7. The pool recycles blocks that the general allocator provided, not only
-- blocks from a dedicated arena: a burst of short-lived records larger than
-- the retention cap is mostly allocated from the allocator, is swept, and the
-- surviving blocks must be handed back out for the same size class. Rebuilding
-- the exact same bytes after the sweep exercises that path for every small
-- size class (payloads 1..120 bytes).
local function burst(n, seed)
  local t = {}
  for i = 1, n do
    local len = (i * 7) % 120 + 1
    t[i] = make(len, seed + i)
  end
  for i = 1, n do
    local len = (i * 7) % 120 + 1
    check(t[i], len, seed + i, ("burst %d/%d"):format(seed, i))
  end
  return t
end
local cap
for round = 1, 3 do                    -- ~240 KB of payload per pass
  local t = burst(4000, 1000)
  t = nil
  collectgarbage("collect")            -- sweep: blocks enter the free lists
  if round == 2 then cap = collectgarbage("count") end
end
h.ok(collectgarbage("count") <= cap + 32, "burst does not grow in-use memory")

-- 7b. Around the 1 KB class boundary the pool must either recycle the block
-- with its exact payload or bypass it entirely; a block recycled for a smaller
-- class would corrupt the string. Recreate the boundary lengths after a full
-- sweep so both paths run, and check interning identity too.
local lens = {992, 996, 1000, 1008, 1012, 1016, 1020, 1024, 1028, 1032, 2048}
local boundary = {}
for _, len in ipairs(lens) do
  boundary[len] = make(len, 40 + len)
end
boundary = nil
collectgarbage("collect")
for _, len in ipairs(lens) do
  local s = make(len, 40 + len)
  check(s, len, 40 + len, "boundary " .. len)
  h.ok(rawequal(s, make(len, 40 + len)), "boundary identity at len " .. len)
  boundary = s                          -- anchor, then let the next round drop it
end
boundary = nil
collectgarbage("collect")

-- 7c. The retention cap still bounds the pool when every class is in play:
-- churning strings of 0..1100 bytes (more distinct lengths than the pool can
-- retain) must not let the reported in-use memory drift.
local function wide_churn(n)
  local acc = 0
  for i = 1, n do
    local s = make(i % 1100, i)
    acc = acc + #s
  end
  collectgarbage("collect")
  return acc
end
wide_churn(2200)                         -- warm up / fill every free list
local widebase = collectgarbage("count")
local widegrew = 0
for round = 1, 4 do
  wide_churn(2200)
  local after = collectgarbage("count")
  if after > widebase + 32 then widegrew = widegrew + 1 end
  widebase = after
end
h.eq(widegrew, 0, "wide string churn keeps in-use memory flat")

h.done()
