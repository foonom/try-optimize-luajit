-- Regression: top-level numeric-array encode/decode fast paths in
-- src/lj_serialize.c must preserve the exact internal wire format and all
-- serializer fallbacks.
--
-- The fast path only handles a leading array-only table (no hash part, no
-- metatable dictionary hit). These checks cover:
--  * exact header/tag/count lengths across the one-, two- and five-byte
--    U124 array-count boundaries, plus an array with slot 0 present;
--  * double payload fidelity (fractions, infinities, signed zero, NaN);
--  * mixed array entries, trailing nils, nested tables and hash tables that
--    fall back out of or inside the fast array path;
--  * metatable dictionary encode/decode round trips and the condition that
--    disables the fast path when a dictionary metatable is present;
--  * truncation/trailing-byte/header errors and buffer growth on method-level
--    encode/decode;
--  * JIT/interpreter parity for module-level and method-level codec loops.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")
local buffer = require("string.buffer")

-- A normal 1-based numeric array of n entries has array slot 0 nil, so the
-- serializer records a TAG_TAB+4 (12) header whose count is max index + 1
-- (n+1) and writes n number records of one tag byte plus 8 double bytes.
local function expected_array_len(n)
  local count = n + 1
  local count_bytes = count < 0xe0 and 1 or (count < 0x1fe0 and 2 or 5)
  return 1 + count_bytes + n * 9
end

local packed1 = buffer.encode({1})
h.eq(#packed1, expected_array_len(1), "one-element array has the expected length")
h.eq(string.byte(packed1, 1), 12, "one-element array uses the array-only TAG_TAB+4")
h.eq(string.byte(packed1, 2), 2, "the count includes the nil slot 0")
local dec1 = buffer.decode(packed1)
h.eq(dec1[1], 1, "one-element array decodes its value")
h.eq(dec1[0], nil, "one-element array leaves slot 0 nil")

-- U124 count boundaries: 223 values -> count 224 (one byte), 224 -> count
-- 225 (two bytes), 8159 -> count 8160 (five bytes).  Also check larger counts
-- inside each representation.
for _, n in ipairs({2, 3, 31, 32, 222, 223, 224, 225, 8158, 8159, 8160}) do
  local a = {}
  for i = 1, n do a[i] = i + 0.5 end
  local s = buffer.encode(a)
  h.eq(#s, expected_array_len(n), "array length at n=" .. n)
  h.eq(string.byte(s, 1), 12, "array tag at n=" .. n)
  local r = buffer.decode(s)
  local mid = math.floor((n + 1) / 2)
  h.eq(#r, n, "decoded length at n=" .. n)
  h.eq(r[1], 1.5, "decoded first value at n=" .. n)
  h.eq(r[n], n + 0.5, "decoded last value at n=" .. n)
  h.eq(r[mid], mid + 0.5, "decoded middle value at n=" .. n)
end

-- Array slot 0 present: the serializer uses TAG_TAB+2 (10) and starts its
-- payload at slot 0, so all slots 0..3 are encoded.
local zero_based = {[0] = -4.5, 1.25, 2.5, 3.75}
local zs = buffer.encode(zero_based)
h.eq(#zs, 1 + 1 + 4 * 9, "slot-0 array length covers all four slots")
h.eq(string.byte(zs, 1), 10, "slot-0 array uses the offset-0 TAG_TAB+2")
local zr = buffer.decode(zs)
h.eq(zr[0], -4.5, "slot 0 round trips")
h.eq(zr[1], 1.25, "slot 1 round trips")
h.eq(zr[2], 2.5, "slot 2 round trips")
h.eq(zr[3], 3.75, "slot 3 round trips")

-- Double payload fidelity through the fast array writer/reader.
local doubles = {0 / 0, math.huge, -math.huge, -0.0, 1 / 3, 1e100, -1e-100,
                 2 ^ 53}
local ds = buffer.encode(doubles)
h.eq(#ds, expected_array_len(#doubles), "special doubles keep the 9-byte each length")
local dr = buffer.decode(ds)
h.ok(dr[1] ~= dr[1], "NaN round trips as NaN")
h.eq(dr[2], math.huge, "positive infinity round trips")
h.eq(dr[3], -math.huge, "negative infinity round trips")
h.eq(1 / dr[4], -math.huge, "negative zero keeps its sign")
h.eq(dr[5], 1 / 3, "one third keeps exact double bits")
h.eq(dr[6], 1e100, "large double round trips")
h.eq(dr[7], -1e-100, "small negative double round trips")
h.eq(dr[8], 2 ^ 53, "2^53 round trips")

-- Non-number entries inside the array use the generic per-entry path, while
-- the top-level header/array fast path still applies.
local mixed = {"a", 7, false, {2, 3}, "b"}
local ms = buffer.encode(mixed)
local mr = buffer.decode(ms)
h.eq(mr[1], "a", "mixed array string entry")
h.eq(mr[2], 7, "mixed array number entry")
h.eq(mr[3], false, "mixed array boolean entry")
h.eq(mr[4][1], 2, "mixed array nested table first entry")
h.eq(mr[4][2], 3, "mixed array nested table second entry")
h.eq(mr[5], "b", "mixed array trailing string entry")

-- Trailing nil does not enter the count/payload.
local trailing = {11, 12, 13, nil}
local ts = buffer.encode(trailing)
h.eq(#ts, expected_array_len(3), "trailing nil is not serialized")
local tr = buffer.decode(ts)
h.eq(tr[1], 11, "trailing-nil first value")
h.eq(tr[3], 13, "trailing-nil last value")
h.eq(tr[4], nil, "trailing-nil slot stays nil")

-- Hash entries force the generic table path; empty tables also take it.
local hashed = {1, 2, 3, tag = "x"}
local hr = buffer.decode(buffer.encode(hashed))
h.eq(hr[1], 1, "hash table array entry 1")
h.eq(hr[3], 3, "hash table array entry 3")
h.eq(hr.tag, "x", "hash table string key survives")
local only_hash = {answer = 42}
local oh = buffer.decode(buffer.encode(only_hash))
h.eq(oh.answer, 42, "hash-only table round trips")
local empty_enc = buffer.encode({})
h.eq(#empty_enc, 1, "empty table still uses the one-byte empty-table tag")
h.eq(string.byte(empty_enc, 1), 8, "empty table tag is TAG_TAB")
h.eq(next(buffer.decode(empty_enc)), nil, "empty table decodes empty")

-- Metatable dictionaries: with a dict_mt option and a table metatable the
-- table must leave the fast path and emit the dictionary metatable record.
local mt = {mark = "mt"}
local mtbuf = buffer.new({metatable = {mt}})
mtbuf:encode(setmetatable({4, 5, 6}, mt))
h.eq(#tostring(mtbuf), 29 + 2, "metatable dictionary record adds its two bytes")
local mtv = mtbuf:decode()
h.eq(getmetatable(mtv), mt, "metatable dictionary restores the metatable")
h.eq(mtv[1], 4, "metatable table first array entry")
h.eq(mtv[3], 6, "metatable table last array entry")

-- A table without a metatable still uses the array-only fast path even when
-- the buffer has a metatable dictionary; a metatable without a dictionary is
-- dropped by the generic path too, so the fast path must match its length.
local mtonly = buffer.new({metatable = {mt}})
mtonly:encode({4, 5, 6})
h.eq(#tostring(mtonly), 29, "no table metatable ignores an available dictionary")
local with_mt = setmetatable({1, 2, 3}, mt)
h.eq(#buffer.encode(with_mt), 29, "module encode ignores a plain metatable")
h.eq(getmetatable(buffer.decode(buffer.encode(with_mt))), nil,
  "module decode restores no metatable without a dictionary")

-- String dictionary still works around the array fast path.
local strbuf = buffer.new({dict = {"a", "b"}})
strbuf:encode({1, 2, x = "a", y = "b"})
local strv = strbuf:decode()
h.eq(strv[1], 1, "string-dict table array entry")
h.eq(strv.x, "a", "string-dict first key")
h.eq(strv.y, "b", "string-dict second key")

-- Method-level encode/decode with a tiny initial buffer grows correctly and
-- consumes back-to-back array records in order.
local grown = buffer.new(1)
local big = {}
for i = 1, 200 do big[i] = i / 4 end
grown:encode(big)
local next_rec = buffer.encode({1001, 1002})
grown:put(next_rec)
local g1 = grown:decode()
h.eq(#g1, 200, "grown buffer decodes the full array")
h.eq(g1[1], 0.25, "grown buffer first entry")
h.eq(g1[200], 50, "grown buffer last entry")
local g2 = grown:decode()
h.eq(g2[1], 1001, "second method record first entry")
h.eq(g2[2], 1002, "second method record last entry")
h.eq(#grown, 0, "both method records drain the buffer")

-- Truncation at every prefix must raise from the module decoder, as must
-- trailing bytes and a truncated array header.
local packed3 = buffer.encode({11, 12, 13})
local bad_prefix = 0
for cut = 0, #packed3 - 1 do
  if pcall(function() return buffer.decode(packed3:sub(1, cut)) end) then
    bad_prefix = bad_prefix + 1
  end
end
h.eq(bad_prefix, 0, "every truncated array prefix raises")
h.ok(not pcall(function() return buffer.decode(packed3 .. "x") end),
  "trailing byte after an array record raises")
h.ok(not pcall(function() return buffer.decode(string.char(12)) end),
  "array tag without a count raises")
h.ok(not pcall(function() return buffer.decode(string.char(12, 2)) end),
  "array count without payload raises")
h.ok(not pcall(function() return buffer.decode(string.char(12, 2, 7, 1)) end),
  "short numeric payload inside an array raises")

-- JIT/interpreter parity for method-level and module-level codec loops.
local function method_loop(rounds)
  local b = buffer.new(128)
  local acc = 0
  for i = 1, rounds do
    b:reset()
    b:encode({i + 0.5, i * 2, -i, i / 4})
    local t = b:decode()
    acc = acc + t[1] + t[2] + t[3] + t[4]
  end
  return acc
end
local rounds = 200
-- Per step: (i+0.5) + 2i - i + i/4 = 2.25*i + 0.5.
local want_method = 2.25 * rounds * (rounds + 1) / 2 + 0.5 * rounds
h.eq(h.jit_consistent(method_loop, "method array codec loop", rounds),
  want_method, "method array codec loop matches its model")

local function module_loop(rounds)
  local acc = 0
  for i = 1, rounds do
    local t = buffer.decode(buffer.encode({i * 1.5, i * 2.5, i * 3.5}))
    acc = acc + t[1] + t[2] + t[3]
  end
  return acc
end
-- Per step: 1.5i + 2.5i + 3.5i = 7.5i.
local want_module = 7.5 * rounds * (rounds + 1) / 2
h.eq(h.jit_consistent(module_loop, "module array codec loop", rounds),
  want_module, "module array codec loop matches its model")

h.assert_traced(function() return method_loop(20) end,
  "method array codec loop")
h.assert_traced(function() return module_loop(20) end,
  "module array codec loop")

h.done()
