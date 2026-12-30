-- Regression: contiguous short-string arena (src/lj_str.c string pool).
--
-- Fresh short strings are carved sequentially from a per-size-class bump
-- chunk, while swept blocks still come back through the free lists. The risky
-- part is ownership: an arena block cannot be handed to the general allocator
-- individually, so the block must remember that it belongs to a chunk even
-- after it is recycled for a different string of the same length. A lost bit
-- would free a block that is still part of a live chunk (a double free or a
-- dangling string), and a false bit would leak a malloc'd block.
--
-- This test drives both paths from Lua: bursts of unique short strings force
-- chunk carving, full collections sweep them back onto the free lists, the
-- same length classes are rebuilt from recycled blocks, and intern-table
-- resizes/rehashes run while arena strings are live. Everything is checked
-- through observable string behavior (contents, identity, table keys,
-- library-built results, JIT parity) so the same script also passes on
-- pristine upstream.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local byte, sub, rep = string.byte, string.sub, string.rep
local concat, format = table.concat, string.format

-- Deterministic payload with embedded NULs and all byte values, built from a
-- table so it enters lj_str_new() through the concatenation buffer.
local function make(len, seed)
  local t = {}
  for i = 1, len do
    t[i] = string.char((i * 37 + seed * 11) % 256)
  end
  return concat(t)
end

local function check(s, len, seed, what)
  h.eq(#s, len, what .. ": length")
  for i = 1, len do
    if byte(s, i) ~= (i * 37 + seed * 11) % 256 then
      h.ok(false, what .. ": byte " .. i)
      return
    end
  end
  h.eq(sub(s, 1, len), s, what .. ": sub")
  h.eq(sub(s, len + 1), "", what .. ": empty tail")
end

-- 1. Carve several class chunks, keep every string live so the chunks cannot
-- be recycled, then verify all payloads and identities. Lengths 1..120 cover
-- many lj_str_size() classes; 500 and 2000 are still pooled, 4096 is not.
local lens = {}
for len = 0, 120 do lens[#lens + 1] = len end
for _, len in ipairs({255, 256, 500, 1000, 2000, 4096}) do
  lens[#lens + 1] = len
end
local live = {}
for round = 1, 3 do
  for i, len in ipairs(lens) do
    live[i] = make(len, round * 17 + i)
  end
  for i, len in ipairs(lens) do
    check(live[i], len, round * 17 + i, ("live %d/%d"):format(round, len))
    h.ok(rawequal(live[i], make(len, round * 17 + i)),
         ("interned identity %d/%d"):format(round, len))
  end
  collectgarbage("collect")   -- live strings survive; dead temporaries sweep
end

-- 2. Drop a large multi-class burst, force the sweep so the blocks land on
-- their free lists, then rebuild the exact same bytes. This is the recycled
-- path: if an arena block lost its ownership bit, the sweep would free it
-- into the general allocator and the rebuild would return garbage or crash.
local burst = {}
for i = 1, 6000 do
  local len = (i * 13) % 120 + 1
  burst[i] = make(len, 9000 + i)
end
for i = 1, 6000 do
  local len = (i * 13) % 120 + 1
  check(burst[i], len, 9000 + i, ("burst %d"):format(i))
end
burst = nil
collectgarbage("collect")
for i = 1, 6000 do
  local len = (i * 13) % 120 + 1
  local s = make(len, 9000 + i)
  check(s, len, 9000 + i, ("rebuilt %d"):format(i))
end
collectgarbage("collect")

-- 3. Strings as table keys across recycling and an intern-table resize. The
-- arena strings are live while thousands of new keys grow and rehash the
-- table, which exercises the hash-algorithm bit that shares a byte with the
-- ownership bit.
local t = {}
for i = 1, 40000 do
  t["key" .. i] = i
end
for i = 1, 40000, 997 do
  h.eq(t["key" .. i], i, "table key lookup " .. i)
end
collectgarbage("collect")
for i = 1, 40000, 997 do
  h.eq(t["key" .. i], i, "table key lookup after sweep " .. i)
end

-- Reserved words are interned through the same path (the lexer stores a
-- lookup code in the adjacent byte); a shifted header would corrupt them.
h.ok(loadstring("return type(nil)") ~= nil,
     "reserved words still parse after arena recycling")
local f = loadstring("local function for_end() return 42 end return for_end()")
h.eq(f(), 42, "reserved-word identifiers still lex after arena recycling")

-- 4. Library results built through the same interning path stay exact.
local fmt_sum, concat_sum = 0, 0
for i = 1, 3000 do
  fmt_sum = fmt_sum + #format("%d:%s", i, "x" .. (i % 10))
  concat_sum = concat_sum + #("item" .. i .. "=" .. i * 7)
  if i % 500 == 0 then collectgarbage("collect") end
end
local fmt_want, concat_want = 0, 0
for i = 1, 3000 do
  fmt_want = fmt_want + #format("%d", i) + 1 + 2
  concat_want = concat_want + 4 + #tostring(i) + 1 + #tostring(i * 7)
end
h.eq(fmt_sum, fmt_want, "string.format lengths across arena recycling")
h.eq(concat_sum, concat_want, "concatenation lengths across arena recycling")
h.eq(#rep(make(9, 5), 3), 27, "string.rep of an arena-built source")

-- 5. The retention budget still covers chunk memory: churn must not grow the
-- reported in-use memory from cycle to cycle.
local function churn(n)
  local acc = 0
  for i = 1, n do
    local s = "k" .. i % 80 .. "\0" .. i % 11
    acc = acc + #s
  end
  collectgarbage("collect")
  return acc
end
churn(8000)
local base_mem = collectgarbage("count")
local grew = 0
for round = 1, 6 do
  churn(30000)
  local after = collectgarbage("count")
  if after > base_mem + 32 then grew = grew + 1 end
  base_mem = after
end
h.eq(grew, 0, "arena-backed string churn does not grow in-use memory")

-- 6. JIT and interpreter must agree: the recorder interns the concatenated
-- payload through the same pool.
local function checksum(rounds)
  local acc = 0
  for r = 1, rounds do
    for len = 2, 24 do
      local s = rep("z", len - 1) .. r % 10
      acc = acc + #s + byte(s, 1) + byte(s, len)
    end
  end
  return acc
end
local model = 0
for r = 1, 3 do
  for len = 2, 24 do
    model = model + len + 122 + 48 + r % 10
  end
end
h.eq(checksum(3), model, "arena churn checksum model")
h.jit_consistent(checksum, "arena string churn", 200)

h.done()
