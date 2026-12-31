-- Regression: the lj_serialize numeric-array fast paths (both module-level
-- encode/decode and buffer method encode/decode, including small colocated
-- decode allocation) must match the generic serializer for offset-0/offset-1
-- arrays, holes, mixed/non-number fallbacks, nested tables, NaN canonicalization
-- and malformed/truncated input, in the interpreter and under the JIT.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local buffer = require("string.buffer")

local function seq(n, f)
  local t = {}
  for i = 1, n do t[i] = f(i) end
  return t
end

local function check_values(label, got, want)
  local ok = type(got) == "table"
  if ok then
    for k, v in pairs(want) do
      if got[k] ~= v then ok = false; break end
    end
    if ok then
      for k in pairs(got) do
        if want[k] == nil then ok = false; break end
      end
    end
  end
  h.ok(ok, label)
  return got
end

-- Numeric-only arrays across the colocated-table boundary (15 elements have
-- narray=16 internally, 16+ fall back to the generic decoder) and beyond the
-- one-byte U124 count boundary.
for n = 1, 17 do
  local src = seq(n, function(i) return i * 1.25 end)
  local enc = buffer.encode(src)
  h.eq(type(enc), "string", "module numeric array " .. n .. ": encode type")
  h.eq(#enc, 2 + 9 * n, "module numeric array " .. n .. ": encoded length")
  check_values("module numeric array " .. n .. ": round trip",
    buffer.decode(enc), src)
end
for _, n in ipairs({ 32, 223, 224, 300 }) do
  local src = seq(n, function(i) return i * 0.5 - 7 end)
  check_values("module large numeric array " .. n .. ": round trip",
    buffer.decode(buffer.encode(src)), src)
end

local packed = buffer.encode({ 1, 2, 3 })
h.eq(#packed, 29, "three-element array keeps its 29-byte encoding")
h.eq(packed:byte(1), 0x0c, "three-element array uses the offset-1 tag")
h.eq(packed:byte(2), 4, "three-element array keeps its one-byte count")
h.eq(packed:byte(3), 0x07, "first array element is a number record")

-- Offset-0 arrays (key 0 present) use the SER_TAG_TAB+2 header instead.
local z = { [0] = 10, 11, 12, 13 }
local ez = buffer.encode(z)
h.eq(ez:byte(1), 0x0a, "key-0 array uses the no-offset table tag")
h.eq(ez:byte(2), 4, "key-0 array count includes slot zero")
check_values("key-0 numeric array round trip",
  buffer.decode(ez), { [0] = 10, 11, 12, 13 })
local only0 = buffer.decode(buffer.encode({ [0] = 5 }))
check_values("slot-zero-only table round trip", only0, { [0] = 5 })

-- Mixed arrays exercise the partial fill / rollback and generic fallbacks.
local mixed = { 1, "x", 3, false, { 4, 5 }, 6 }
local dm = buffer.decode(buffer.encode(mixed))
h.eq(dm[1], 1, "mixed array first value")
h.eq(dm[2], "x", "mixed array string value")
h.eq(dm[3], 3, "mixed array third value")
h.eq(dm[4], false, "mixed array boolean value")
h.eq(type(dm[5]), "table", "mixed array nested table survives")
h.eq(dm[5][1], 4, "mixed array nested table first element")
h.eq(dm[5][2], 5, "mixed array nested table second element")
h.eq(dm[6], 6, "mixed array last value")

check_values("string-first array fallback",
  buffer.decode(buffer.encode({ "a", 2, 3 })), { "a", 2, 3 })
check_values("string-last array fallback",
  buffer.decode(buffer.encode({ 1, 2, "x" })), { 1, 2, "x" })
check_values("false-middle array fallback",
  buffer.decode(buffer.encode({ 1, false, 3 })), { 1, false, 3 })
local empty = buffer.decode(buffer.encode({}))
h.ok(type(empty) == "table" and next(empty) == nil,
  "empty table still falls back and decodes empty")

local hole = { 1, 2, 3, 4 }
hole[2] = nil
check_values("array hole round trip",
  buffer.decode(buffer.encode(hole)), { 1, nil, 3, 4 })
check_values("literal-hole array round trip",
  buffer.decode(buffer.encode({ 1, nil, 3 })), { 1, nil, 3 })

-- Nested array tables: the outer fast path must leave and restore depth while
-- the generic decoder handles each nested table.
local chain, cur = {}, nil
cur = chain
for i = 1, 20 do
  cur[1] = i
  local nxt = {}
  cur[2] = nxt
  cur = nxt
end
cur[1] = 99
local dchain = buffer.decode(buffer.encode(chain))
local ok_chain, node = true, dchain
for i = 1, 20 do
  if type(node) ~= "table" or node[1] ~= i then ok_chain = false; break end
  node = node[2]
end
h.ok(ok_chain and type(node) == "table" and node[1] == 99,
  "20-level nested numeric array tables round trip")

-- Method-level encode/decode: same fast paths, with buffer reset/reuse.
local mb = buffer.new(256)
mb:encode({ 1, 2, 3 })
mb:encode({ 1, "x", 3 })
mb:encode({ [0] = 7, 8, 9 })
local mh = { 1, 2, 3 }
mh[2] = nil
mb:encode(mh)
mb:encode({ 1, { 2, 3 }, 4 })
h.ok(#mb > 0, "method buffer holds all encoded records")
check_values("method numeric array decode", mb:decode(), { 1, 2, 3 })
check_values("method mixed array decode", mb:decode(), { 1, "x", 3 })
check_values("method key-0 array decode", mb:decode(), { [0] = 7, 8, 9 })
check_values("method hole array decode", mb:decode(), { 1, nil, 3 })
local mn = mb:decode()
h.eq(mn[1], 1, "method nested array outer first")
h.eq(mn[2][1], 2, "method nested array inner first")
h.eq(mn[2][2], 3, "method nested array inner second")
h.eq(mn[3], 4, "method nested array outer last")
h.eq(#mb, 0, "method buffer drained after decoding")

-- Method encode writes exactly the same bytes as module encode, including
-- after a mixed-array rollback and when the initial buffer is empty/too small.
local fmt = buffer.new(64)
fmt:encode({ 1, 2, 3 })
h.eq(fmt:tostring(), buffer.encode({ 1, 2, 3 }),
  "method numeric encoding matches module encoding")
fmt:reset()
fmt:encode({ 1, "x", 3 })
h.eq(fmt:tostring(), buffer.encode({ 1, "x", 3 }),
  "method mixed encoding matches module encoding")

for _, cap in ipairs({ 0, 1 }) do
  local small = buffer.new(cap)
  small:encode({ 1, 2, 3 })
  h.eq(small:tostring(), buffer.encode({ 1, 2, 3 }),
    "small buffer " .. cap .. " numeric encoding matches module")
  check_values("small buffer " .. cap .. " numeric decode",
    small:decode(), { 1, 2, 3 })
end
local bigbuf = buffer.new(0)
local bigsrc = seq(300, function(i) return i + 0.25 end)
bigbuf:encode(bigsrc)
check_values("large numeric array method round trip",
  bigbuf:decode(), bigsrc)

-- Metatable dictionary guard: a table with a dictionary metatable must not
-- take the numeric-only fast path that would drop the metatable.
local mt = { tag = "mt" }
local opts = { metatable = { mt } }
local ob = buffer.new(256, opts)
ob:encode(setmetatable({ 1, 2, 3 }, mt))
local od = ob:decode()
h.eq(od[1], 1, "dict-metatable numeric table first")
h.eq(od[3], 3, "dict-metatable numeric table last")
h.ok(getmetatable(od) == mt, "dict-metatable numeric table keeps metatable")
ob:reset()
ob:encode({ 1, setmetatable({ 4, 5 }, mt), 3 })
local on = ob:decode()
h.eq(on[1], 1, "nested dict-metatable outer first")
h.eq(on[2][2], 5, "nested dict-metatable inner value")
h.ok(getmetatable(on[2]) == mt, "nested dict-metatable table keeps metatable")
ob:reset()
ob:encode(setmetatable({ 1, 2, 3 }, mt))
h.eq(ob:tostring():byte(1), 0x0e,
  "numeric array with dict_mt emits the metatable dictionary tag")
local plain = buffer.new(64)
plain:encode(setmetatable({ 1, 2, 3 }, mt))
h.eq(plain:tostring(), buffer.encode(setmetatable({ 1, 2, 3 }, mt)),
  "without dict_mt a metatable is ignored on both paths")
ob:reset()
ob:encode({ 1, 2, 3 })
h.eq(ob:tostring(), buffer.encode({ 1, 2, 3 }),
  "numeric array with dict_mt but no metatable still encodes")

-- Crafted decoder inputs exercise the fast loop's partial fallback directly.
local function num_payload(x)
  local e = buffer.encode(x)
  return e:sub(2)
end
check_values("crafted offset-0 numeric array",
  buffer.decode(string.char(0x0a, 1, 0x07) .. num_payload(1)),
  { [0] = 1 })
check_values("crafted offset-1 numeric array",
  buffer.decode(string.char(0x0c, 2, 0x07) .. num_payload(1)),
  { [1] = 1 })
check_values("crafted numeric-then-nil fallback",
  buffer.decode(string.char(0x0a, 3, 0x07) .. num_payload(1) ..
    string.char(0x00, 0x07) .. num_payload(3)),
  { [0] = 1, [2] = 3 })
check_values("crafted numeric-then-string fallback",
  buffer.decode(string.char(0x0a, 2, 0x07) .. num_payload(1) ..
    string.char(0x22) .. "hi"),
  { [0] = 1, [1] = "hi" })

-- A non-canonical NaN payload is canonicalized by the fast numeric copy loop
-- and re-encodes to the canonical NaN byte sequence, as on the generic path.
local noncanon = string.char(0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff)
local nandec = buffer.decode(string.char(0x0c, 2, 0x07) .. noncanon)
h.eq(type(nandec[1]), "number", "non-canonical NaN decodes as a number")
h.ok(nandec[1] ~= nandec[1], "non-canonical NaN decodes to NaN")
local canon_nan = string.char(0x0c, 0x02, 0x07,
  0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xf8, 0xff)
h.eq(buffer.encode(nandec), canon_nan, "NaN payload is canonicalized")

-- Truncated and malformed inputs must still raise, from both entry points.
h.ok(not pcall(buffer.decode, packed:sub(1, #packed - 1)),
  "truncated numeric array encoding raises")
h.ok(not pcall(buffer.decode, string.char(0x0a)),
  "missing array count raises")
h.ok(not pcall(buffer.decode, string.char(0x0a, 2, 0x07) .. num_payload(1)),
  "missing array element raises")
h.ok(not pcall(buffer.decode, string.char(0x0a, 2, 0x07, 0, 0, 0, 0)),
  "short number payload raises")
h.ok(not pcall(buffer.decode, packed .. "x"),
  "trailing byte after numeric array raises")
local eb = buffer.new(64)
eb:put(packed:sub(1, #packed - 1))
h.ok(not pcall(function() return eb:decode() end),
  "method decode of truncated numeric array raises")

-- Depth accounting in the top-level fast path: 100 nested array tables decode,
-- 101 exceed LJ_SERIALIZE_DEPTH.
local deep100 = string.rep(string.char(0x0a, 1), 100) .. string.char(0x00)
local okdeep, ddeep = pcall(buffer.decode, deep100)
h.ok(okdeep, "100 nested array tables decode within depth limit")
if okdeep then
  local depth, p = 0, ddeep
  while type(p) == "table" do
    depth = depth + 1
    p = p[0]
  end
  h.eq(depth, 100, "100 nested array table chain has expected depth")
  h.eq(p, nil, "deepest nested array table terminates in nil")
end
local deep101 = string.rep(string.char(0x0a, 1), 101) .. string.char(0x00)
h.ok(not pcall(buffer.decode, deep101),
  "101 nested array tables exceed depth limit")

-- JIT/interpreter parity for both the module and method serializer loops.
local function module_loop(rounds)
  local s = 0
  for i = 1, rounds do
    local v = (i % 3 == 0) and { i, "x", i + 2 } or { i, i + 1, i + 2 }
    local enc = buffer.encode(v)
    local out = buffer.decode(enc)
    s = s + #enc + out[1] + out[3]
    if type(out[2]) == "string" then
      s = s + #out[2]
    else
      s = s + out[2]
    end
  end
  return s
end
local function method_loop(rounds)
  local buf = buffer.new(128)
  local s = 0
  for i = 1, rounds do
    buf:reset()
    buf:encode({ i, i + 1, i + 2 })
    local out = buf:decode()
    s = s + out[1] + out[3]
    buf:encode({ i, "y", i + 2 })
    local o2 = buf:decode()
    s = s + #o2[2] + o2[1] + o2[3]
  end
  return s
end
h.jit_consistent(module_loop, "module serializer JIT parity", 200)
h.jit_consistent(method_loop, "method serializer JIT parity", 200)
h.assert_traced(function() return module_loop(4) end,
  "module serializer loop compiles")
h.assert_traced(function() return method_loop(4) end,
  "method serializer loop compiles")

h.done()
