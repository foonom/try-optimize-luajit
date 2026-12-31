-- Regression: the string.buffer workloads used by bench/buffer.lua must keep
-- their results against independent models, must keep calling the buffer
-- methods they are named after, and must produce identical results when JIT
-- compiled and when interpreted.
--
-- The loops live in bench/lib/buffer.lua so this test exercises the benchmark's
-- exact code. Small sizes are used here; the benchmark checksums themselves are
-- pinned by test/regression/tests/test_bench_suite.lua.
--
-- src/lj_ffrecord.c records all nine paths ("String buffer methods" and the
-- module-level serialization functions): put as IR_TOSTR + IR_BUFPUT per
-- argument, the `#buf` read as the __len fast function (FLOAD sbuf.r / FLOAD
-- sbuf.w + SUB), get as IR_MIN over the unread length + IR_XSNEW for the chunk
-- plus the store that advances sbuf.r, putf through recff_format's sbufx
-- branch, skip as IR_MIN + a pointer ADD + the sbuf.r store, set as CALLL
-- lj_bufx_set, __tostring as IR_XSNEW of the whole readable region,
-- reserve/commit as a guarded inline capacity check on e - w plus the
-- uint8_t * write pointer (exiting to the interpreter for grow/compaction),
-- buffer.encode/buffer.decode as the module serializer
-- (CALLL lj_serialize_put / lj_serialize_get), buf:encode/buf:decode as the
-- method serializer (the same calls with an sbuf), and ref/putcdata as the raw
-- pointer accessors (FLOAD sbuf.r/sbuf.w plus CALLL lj_buf_putmem). The models
-- below are plain integer arithmetic over the documented record lengths, so a
-- workload that stopped calling the buffer (or that silently changed a format
-- string) cannot hide behind its own model.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")
local buflib = dofile(dir .. "/../../../bench/lib/buffer.lua")
local buffer = require("string.buffer")
local ffi = require("ffi")

-- Decimal digit count of a non-negative integer, built with division only (no
-- tostring, no string.format): pull digits off the top.
local function digits(x)
  local d = 1
  while x >= 10 do
    d = d + 1
    x = math.floor(x / 10)
  end
  return d
end

-- put_sum appends the decimal text of 1..n and adds the running length after
-- every append, i.e. per round sum(prefix(i)) with
-- prefix(i) = digits(1) + ... + digits(i).
local function put_model(rounds, n)
  local total, prefix = 0, 0
  for i = 1, n do
    prefix = prefix + digits(i)
    total = total + prefix
  end
  return rounds * total
end

-- putf_sum appends one "%d,%s,%.1f;" record per step and adds the running
-- length. The literals "," "x" "," ";" plus the two conversions contribute
-- digits(i) + digits(floor(i / 2)) + 6 bytes: %.1f of i * 0.5 is always
-- "<floor(i/2)>.<0 or 5>", so its length is digits(floor(i/2)) + 2.
local function putf_model(rounds, n)
  local total, prefix = 0, 0
  for i = 1, n do
    prefix = prefix + digits(i) + digits(math.floor(i / 2)) + 6
    total = total + prefix
  end
  return rounds * total
end

-- get_sum drains the 4000-byte payload in 4-byte chunks and adds the chunk
-- length plus the chunk's first byte. "abcdefgh" repeats every 8 bytes, so
-- successive 4-byte chunks start on "a" (97) and "e" (101) alternately: 500
-- chunks of 4 + 97 and 500 of 4 + 101 add up to 103000 per round.
local GET_PER_ROUND = 500 * (4 + 97) + 500 * (4 + 101)

local function get_model(rounds)
  return rounds * GET_PER_ROUND
end

-- skip_sum consumes one byte per step from the payload and adds the unread
-- length, i.e. per round sum_{i=1..n} (payload - i). The model uses the exposed
-- payload length, not a hard-coded 4000, so a changed payload fails here.
local function skip_model(rounds, n)
  local per = 0
  for i = 1, n do
    per = per + buflib.fill_len - i
  end
  return rounds * per
end

-- set_sum replaces the buffer with a rotating word and adds the word's length
-- and first byte. The model reads the exposed word table with # and
-- string.byte only; it never calls set or tostring.
local function set_model(rounds, n)
  local per = 0
  for i = 1, n do
    local w = buflib.words[(i - 1) % 8 + 1]
    per = per + #w + string.byte(w, 1)
  end
  return rounds * per
end

-- reserve_sum commits four bytes per step and adds the committed length, so
-- one round adds 4 + 8 + ... + 4n = 2*n*(n+1).
local function reserve_model(rounds, n)
  local per = 0
  for i = 1, n do
    per = per + 4 * i
  end
  return rounds * per
end

-- codec_sum encodes {i, i+1, i+2} and adds the serialized length plus two
-- decoded fields. The internal format (src/lj_serialize.c) writes a table
-- header of one tag byte and one array-count byte, then three number records
-- of one tag byte and an 8-byte double, so the record is ENCODED_LEN bytes and
-- one step adds ENCODED_LEN + i + 3*(i+2).
local ENCODED_LEN = 1 + 1 + 3 * (1 + 8)

local function codec_model(rounds, n)
  local per = 0
  for i = 1, n do
    per = per + ENCODED_LEN + i + 3 * (i + 2)
  end
  return rounds * per
end

-- encbuf_sum decodes in place, so the serialized length is not part of the
-- checksum: one step adds i + 3*(i+2).
local function encbuf_model(rounds, n)
  local per = 0
  for i = 1, n do
    per = per + i + 3 * (i + 2)
  end
  return rounds * per
end

-- ref_sum reads back the whole payload: one copy of the source cycle plus n
-- more, so one round adds (n + 1) * (1 + ... + buflib.ref_byte).
local function ref_model(rounds, n)
  local b = buflib.ref_byte
  return rounds * (n + 1) * (b * (b + 1) / 2)
end

-- Pinned small values, including the zero-round and zero-element edges.
h.eq(buflib.put_sum(0, 100), 0, "put with no rounds is 0")
h.eq(buflib.put_sum(10, 0), 0, "put with no elements is 0")
h.eq(buflib.put_sum(1, 1), 1, "the one-digit number 1 is one byte")
h.eq(buflib.put_sum(1, 2), 3, "the running lengths 1 and 2 add up to 3")
h.eq(buflib.put_sum(1, 9), 45, "nine single-digit steps add 1+...+9")
h.eq(buflib.put_sum(1, 10), 56, "the tenth step costs two digits, so 45+11")
h.eq(buflib.put_sum(1, 12), 84, "three two-digit steps add 13+15 after 56")
h.eq(buflib.put_sum(3, 4), 30, "three cycles over four steps scale the total")

h.eq(buflib.get_sum(0), 0, "get with no rounds is 0")
h.eq(buflib.get_sum(1), 103000, "one 4000-byte drain in four-byte chunks")
h.eq(buflib.get_sum(2), 206000, "two rounds double the drain total")
h.eq(GET_PER_ROUND, 1000 * 4 + 500 * 97 + 500 * 101,
  "the get model is 1000 chunk lengths plus the alternating first bytes")

h.eq(buflib.putf_sum(0, 100), 0, "putf with no rounds is 0")
h.eq(buflib.putf_sum(10, 0), 0, "putf with no elements is 0")
h.eq(buflib.putf_sum(1, 1), 8, "1,x,0.5; is eight bytes")
h.eq(buflib.putf_sum(1, 2), 24, "two eight-byte records add 8+16")
h.eq(buflib.putf_sum(1, 9), 360, "nine eight-byte records add 8*(1+...+9)")
h.eq(buflib.putf_sum(1, 10), 441, "the tenth nine-byte record makes 360+81")
h.eq(buflib.putf_sum(1, 12), 630, "two more nine-byte records add 90+99 after 441")
h.eq(buflib.putf_sum(2, 5), 240, "two cycles over five records scale the total")

h.eq(buflib.skip_sum(0, 10), 0, "skip with no rounds is 0")
h.eq(buflib.skip_sum(5, 0), 0, "skip with no steps is 0")
h.eq(buflib.skip_sum(1, 1), 3999, "one skip leaves 3999 of the 4000 bytes")
h.eq(buflib.skip_sum(1, 2), 7997, "a second skip adds the next unread length")
h.eq(buflib.skip_sum(1, 4), 15990, "four skips add 3999+3998+3997+3996")
h.eq(buflib.skip_sum(2, 3), 23988, "two cycles over three skips scale the total")

h.eq(buflib.set_sum(0, 10), 0, "set with no rounds is 0")
h.eq(buflib.set_sum(5, 0), 0, "set with no steps is 0")
h.eq(buflib.set_sum(1, 1), 102, "alpha contributes its length 5 and 'a' (97)")
h.eq(buflib.set_sum(1, 2), 205, "bravo contributes 5 and 'b' (98) after alpha")
h.eq(buflib.set_sum(1, 8), 846, "a full eight-word cycle adds 42 lengths and bytes 97..104")
h.eq(buflib.set_sum(1, 9), 948, "the cycle repeats, so the ninth step adds alpha again")
h.eq(buflib.set_sum(2, 3), 622, "two cycles over three words scale the total")

h.eq(buflib.reserve_sum(0, 10), 0, "reserve with no rounds is 0")
h.eq(buflib.reserve_sum(5, 0), 0, "reserve with no steps is 0")
h.eq(buflib.reserve_sum(1, 1), 4, "one committed step is four bytes")
h.eq(buflib.reserve_sum(1, 2), 12, "two steps add 4+8")
h.eq(buflib.reserve_sum(1, 5), 60, "five steps add 4+8+12+16+20")
h.eq(buflib.reserve_sum(2, 5), 120, "two cycles over five steps scale the total")

h.eq(buflib.codec_sum(0, 10), 0, "codec with no rounds is 0")
h.eq(buflib.codec_sum(5, 0), 0, "codec with no elements is 0")
h.eq(buflib.codec_sum(1, 1), 39, "one record is 29 bytes plus 1 + 3*3")
h.eq(buflib.codec_sum(1, 2), 82, "the second record adds 43")
h.eq(buflib.codec_sum(1, 3), 129, "the third record adds 47")
h.eq(buflib.codec_sum(2, 3), 258, "two cycles over three records scale the total")

h.eq(buflib.encbuf_sum(0, 10), 0, "encbuf with no rounds is 0")
h.eq(buflib.encbuf_sum(5, 0), 0, "encbuf with no elements is 0")
h.eq(buflib.encbuf_sum(1, 1), 10, "one decoded record adds 1 + 3*3")
h.eq(buflib.encbuf_sum(1, 2), 24, "the second decoded record adds 14")
h.eq(buflib.encbuf_sum(1, 3), 42, "the third decoded record adds 18")
h.eq(buflib.encbuf_sum(2, 3), 84, "two cycles over three decoded records scale the total")

h.eq(buflib.ref_sum(0, 10), 0, "ref with no rounds is 0")
h.eq(buflib.ref_sum(1, 0), 528, "the set-only payload sums one 1..32 cycle")
h.eq(buflib.ref_sum(1, 1), 1056, "one append doubles the payload sum")
h.eq(buflib.ref_sum(1, 2), 1584, "two appends triple the payload sum")
h.eq(buflib.ref_sum(2, 1), 2112, "two rounds double the payload sum")

-- Cross-check whole grids against the models rather than another copy of the
-- workload loops.
local put_bad, putf_bad, get_bad = 0, 0, 0
local skip_bad, set_bad, reserve_bad = 0, 0, 0
local codec_bad, encbuf_bad, ref_bad = 0, 0, 0
for rounds = 0, 3 do
  for n = 0, 40 do
    if buflib.put_sum(rounds, n) ~= put_model(rounds, n) then
      put_bad = put_bad + 1
    end
    if buflib.putf_sum(rounds, n) ~= putf_model(rounds, n) then
      putf_bad = putf_bad + 1
    end
    if buflib.skip_sum(rounds, n) ~= skip_model(rounds, n) then
      skip_bad = skip_bad + 1
    end
    if buflib.set_sum(rounds, n) ~= set_model(rounds, n) then
      set_bad = set_bad + 1
    end
    if buflib.reserve_sum(rounds, n) ~= reserve_model(rounds, n) then
      reserve_bad = reserve_bad + 1
    end
    if buflib.codec_sum(rounds, n) ~= codec_model(rounds, n) then
      codec_bad = codec_bad + 1
    end
    if buflib.encbuf_sum(rounds, n) ~= encbuf_model(rounds, n) then
      encbuf_bad = encbuf_bad + 1
    end
    if buflib.ref_sum(rounds, n) ~= ref_model(rounds, n) then
      ref_bad = ref_bad + 1
    end
  end
  if buflib.get_sum(rounds) ~= get_model(rounds) then
    get_bad = get_bad + 1
  end
end
h.eq(put_bad, 0, "put matches its model on a 0..3 x 0..40 grid")
h.eq(putf_bad, 0, "putf matches its model on a 0..3 x 0..40 grid")
h.eq(skip_bad, 0, "skip matches its model on a 0..3 x 0..40 grid")
h.eq(set_bad, 0, "set matches its model on a 0..3 x 0..40 grid")
h.eq(reserve_bad, 0, "reserve matches its model on a 0..3 x 0..40 grid")
h.eq(codec_bad, 0, "codec matches its model on a 0..3 x 0..40 grid")
h.eq(encbuf_bad, 0, "encbuf matches its model on a 0..3 x 0..40 grid")
h.eq(ref_bad, 0, "ref matches its model on a 0..3 x 0..40 grid")
h.eq(get_bad, 0, "get matches its model on a 0..3 round grid")

-- The payload the get driver drains: 4000 bytes, and the first byte of
-- successive 4-byte chunks really alternates (the model depends on it).
h.eq(#buflib.fill, 4000, "the get payload is 4000 bytes")
h.eq(buflib.fill_len, 4000, "the exposed payload length agrees")
h.eq(string.byte(buflib.fill, 1), 97, "the payload starts with 'a'")
h.eq(string.byte(buflib.fill, 5), 101, "the second 4-byte chunk starts with 'e'")
h.eq(buflib.fill:sub(1, 8), "abcdefgh", "the payload starts with the 8-byte cycle")
h.eq(buflib.fill:sub(-8), "abcdefgh", "the payload ends with the same cycle")

-- The buffer semantics the three drivers depend on. A rewrite that skipped a
-- method would keep some of these values but not all: reset must clear both
-- pointers, put must append (not overwrite), and get must advance the read
-- pointer by exactly the requested amount.
local buf = buffer.new(64)
h.eq(#buf, 0, "a fresh buffer is empty")
h.eq(tostring(buf), "", "tostring of a fresh buffer is the empty string")
buf:put("abc")
h.eq(#buf, 3, "put appends to the readable length")
h.eq(tostring(buf), "abc", "put stores the argument text")
buf:put(1, ":", 2.5)
h.eq(#buf, 8, "put accepts several arguments, ints and floats")
h.eq(tostring(buf), "abc1:2.5", "the appended arguments are written in order")
buf:reset()
h.eq(#buf, 0, "reset truncates the readable length")
h.eq(tostring(buf), "", "reset leaves no stale bytes behind")
buf:put(7)
h.eq(tostring(buf), "7", "the buffer is reusable after reset")

local g = buffer.new(128)
g:put(buflib.fill)
h.eq(#g, 4000, "the filled buffer reports the payload length")
h.eq(g:get(4), "abcd", "get(n) returns the next n unread bytes")
h.eq(g:get(4), "efgh", "get advances the read pointer")
h.eq(#g, 3992, "the unread length shrinks by the chunk size")
h.eq(g:get(0), "", "get(0) returns the empty string")
h.eq(#g, 3992, "get(0) does not advance the read pointer")
h.eq(#g:get(nil), 3992, "get(nil) returns the whole remainder")
h.eq(g:get(4), "", "get on an empty buffer returns the empty string, not nil")
h.eq(#g, 0, "a fully drained buffer is empty")

local s = buffer.new(8)
s:put("ab")
h.eq(s:get(4), "ab", "get(n) is clamped to the remaining bytes")
h.eq(s:get(1), "", "a second get finds nothing left")

local f = buffer.new(64)
f:putf("%d,%s,%.1f;", 5, "x", 2.5)
h.eq(tostring(f), "5,x,2.5;", "putf formats into the buffer")
h.eq(#f, 8, "putf reports the formatted length")
f:reset()
f:putf("%s", "y")
h.eq(tostring(f), "y", "putf works after reset")

-- skip, set and reserve/commit semantics. These are what the three new
-- drivers rely on; a recorder that lowered skip to nothing or commit to an
-- unconditional length add would keep the checksums only by accident.
local k = buffer.new(16)
k:put("abcdef")
h.eq(k:skip(0), k, "skip returns the buffer for chaining")
h.eq(#k, 6, "skip(0) leaves the readable length alone")
k:skip(2)
h.eq(#k, 4, "skip(n) consumes n bytes from the readable region")
h.eq(k:tostring(), "cdef", "skip leaves the unconsumed bytes readable")
k:put("XY")
h.eq(k:tostring(), "cdefXY", "put appends after a partially consumed buffer")
k:skip(100)
h.eq(#k, 0, "skip past the end empties the buffer")
h.eq(k:tostring(), "", "skip past the end leaves nothing readable")
k:put("z")
h.eq(k:tostring(), "z", "the buffer is reusable after skipping past the end")

local r = buffer.new(8)
r:put("xyz")
h.eq(r:set("hi"), r, "set returns the buffer for chaining")
h.eq(#r, 2, "set replaces the readable length")
h.eq(r:tostring(), "hi", "set replaces the contents")
r:set("longer")
h.eq(#r, 6, "set can grow the readable region")
h.eq(r:tostring(), "longer", "set replaces the contents with the longer word")
r:set("abc")
r:put("d")
h.eq(r:tostring(), "abcd", "put after set copies the shared string before appending")
r:set("")
h.eq(#r, 0, "set('') empties the buffer")
r:put("q")
h.eq(r:tostring(), tostring(r), "the tostring method and __tostring agree")
h.eq(tostring(r), "q", "the buffer is reusable after set('')")

local q = buffer.new(8)
local p, left = q:reserve(4)
h.ok(p ~= nil, "reserve returns a write pointer")
h.ok(left >= 4, "reserve reports at least the requested capacity")
p[0], p[1], p[2], p[3] = 65, 66, 67, 68
q:commit(4)
h.eq(#q, 4, "commit advances the write pointer by the requested length")
h.eq(q:tostring(), "ABCD", "the bytes written through the pointer are committed")
q:commit(0)
h.eq(#q, 4, "commit(0) is a no-op")
h.ok(not pcall(function() q:commit(1e9) end),
  "commit beyond the reserved capacity raises")
q:reset()
h.eq(#q, 0, "reset empties a buffer filled through reserve/commit")
local p0, l0 = q:reserve(0)
h.ok(p0 ~= nil and l0 >= 0, "reserve(0) returns a pointer and a capacity")

-- Serialization semantics the codec and encbuf drivers rely on. The exact
-- record lengths pin the internal format (src/lj_serialize.c): one tag byte
-- per nil/boolean, one tag byte plus an 8-byte little-endian double per number
-- (this build has no dual-number mode), one tag byte plus the bytes per short
-- string, and a table header of a tag byte and a one-byte array count. A
-- serializer that fell back to a formatted representation would keep the
-- decoded values but change these lengths.
h.eq(#buffer.encode(nil), 1, "nil serializes to one tag byte")
h.eq(#buffer.encode(true), 1, "true serializes to one tag byte")
h.eq(#buffer.encode(false), 1, "false serializes to one tag byte")
h.eq(#buffer.encode(42), 9, "an integer serializes to a tag byte plus a double")
h.eq(#buffer.encode(1.5), 9, "a float serializes to the same nine bytes")
h.eq(#buffer.encode("hi"), 3, "a two-byte string serializes to a tag byte plus its bytes")
local packed = buffer.encode({1, 2, 3})
h.eq(#packed, 29, "a three-element array serializes to 29 bytes")
h.eq(type(packed), "string", "the module-level encode returns a string")
h.eq(table.concat(buffer.decode(packed), ","), "1,2,3",
  "the module-level decode restores the array")

local evidence = {nil, false, true, 42, 1.5, "hi", {7, {8}}}
for _, value in ipairs(evidence) do
  local round = buffer.decode(buffer.encode(value))
  if type(value) == "table" then
    h.eq(round[1], 7, "a nested table keeps its first element")
    h.eq(round[2][1], 8, "a nested table keeps its inner element")
  else
    h.eq(round, value, "a " .. type(value) .. " value survives a round trip")
  end
end
h.eq(buffer.decode(buffer.encode(nil)), nil, "nil survives a round trip")

-- A method-level encode appends a record and returns the buffer for chaining;
-- a method-level decode consumes one record and advances the read pointer.
local mb = buffer.new(128)
h.eq(mb:encode(1), mb, "buf:encode returns the buffer for chaining")
mb:encode("two"):encode({3, 4})
h.eq(#mb, #buffer.encode(1) + #buffer.encode("two") + #buffer.encode({3, 4}),
  "three appended records add up to their lengths")
h.eq(mb:decode(), 1, "buf:decode returns the first appended record")
h.eq(mb:decode(), "two", "buf:decode returns records in append order")
local third = mb:decode()
h.eq(third[1], 3, "buf:decode returns the nested table's first element")
h.eq(third[2], 4, "buf:decode returns the nested table's second element")
h.eq(#mb, 0, "decoding every record drains the buffer")
h.ok(not pcall(function() mb:decode() end),
  "decoding an exhausted buffer raises instead of returning nil")

local bad = buffer.new(64)
bad:put("x")
h.ok(not pcall(function() return bad:decode() end),
  "decoding a non-serialized byte raises")
local cut = packed:sub(1, #packed - 2)
h.ok(not pcall(function() return buffer.decode(cut) end),
  "decoding a truncated record raises")

-- ref/putcdata/set semantics. ref returns the internal pointer and the
-- readable length; putcdata copies the source bytes, while set's cdata branch
-- borrows them, so a later source write is visible through the borrowed
-- region but not through the copied one.
local copy = buffer.new(16)
local source = ffi.new("uint8_t[?]", 4)
for i = 0, 3 do source[i] = i + 1 end
copy:putcdata(source, 4)
source[0] = 99
local cp, clen = copy:ref()
h.eq(clen, 4, "ref reports the four copied bytes")
h.ok(clen == #copy, "the ref length equals the readable length")
h.eq(cp[0], 1, "putcdata copied the source byte before the source changed")
h.eq(cp[3], 4, "putcdata copied every source byte")

local borrow = buffer.new(16)
borrow:set(source, 4)
h.eq(#borrow, 4, "set with cdata replaces the readable length")
source[1] = 77
local bp, blen = borrow:ref()
h.eq(blen, 4, "ref reports the borrowed length")
h.eq(bp[1], 77, "set's cdata branch borrows the source, so a later write is visible")
borrow:putcdata(source, 2)
h.eq(#borrow, 6, "putcdata appends to a buffer that borrowed its contents")

local empty = buffer.new(8)
local ep, elen = empty:ref()
h.eq(elen, 0, "ref of a fresh buffer reports no readable bytes")
h.ok(ep ~= nil, "ref of a fresh buffer still returns a pointer")


-- JIT/interpreter parity at sizes large enough to be fully traced.
h.eq(h.jit_consistent(buflib.put_sum, "put_sum", 3, 300),
  put_model(3, 300), "put_sum 3 x 300: JIT result matches the interpreter")
h.eq(h.jit_consistent(buflib.get_sum, "get_sum", 20),
  get_model(20), "get_sum 20: JIT result matches the interpreter")
h.eq(h.jit_consistent(buflib.putf_sum, "putf_sum", 3, 200),
  putf_model(3, 200), "putf_sum 3 x 200: JIT result matches the interpreter")
h.eq(h.jit_consistent(buflib.skip_sum, "skip_sum", 3, 300),
  skip_model(3, 300), "skip_sum 3 x 300: JIT result matches the interpreter")
h.eq(h.jit_consistent(buflib.set_sum, "set_sum", 3, 200),
  set_model(3, 200), "set_sum 3 x 200: JIT result matches the interpreter")
h.eq(h.jit_consistent(buflib.reserve_sum, "reserve_sum", 3, 200),
  reserve_model(3, 200), "reserve_sum 3 x 200: JIT result matches the interpreter")
h.eq(h.jit_consistent(buflib.codec_sum, "codec_sum", 3, 200),
  codec_model(3, 200), "codec_sum 3 x 200: JIT result matches the interpreter")
h.eq(h.jit_consistent(buflib.encbuf_sum, "encbuf_sum", 3, 200),
  encbuf_model(3, 200), "encbuf_sum 3 x 200: JIT result matches the interpreter")
h.eq(h.jit_consistent(buflib.ref_sum, "ref_sum", 3, 200),
  ref_model(3, 200), "ref_sum 3 x 200: JIT result matches the interpreter")

-- All nine loops must actually be compiled; otherwise the parity checks
-- above only exercised the interpreter.
h.assert_traced(function() return buflib.put_sum(3, 300) end, "put_sum")
h.assert_traced(function() return buflib.get_sum(50) end, "get_sum")
h.assert_traced(function() return buflib.putf_sum(3, 200) end, "putf_sum")
h.assert_traced(function() return buflib.skip_sum(3, 300) end, "skip_sum")
h.assert_traced(function() return buflib.set_sum(3, 200) end, "set_sum")
h.assert_traced(function() return buflib.reserve_sum(3, 200) end, "reserve_sum")
h.assert_traced(function() return buflib.codec_sum(3, 200) end, "codec_sum")
h.assert_traced(function() return buflib.encbuf_sum(3, 200) end, "encbuf_sum")
h.assert_traced(function() return buflib.ref_sum(3, 200) end, "ref_sum")

-- Dispatch assertions: the values alone cannot prove the buffer methods are
-- still called (a digit-count loop reproduces put_sum exactly, and a literal
-- length reproduces get_sum). The buffer metatable is protected by
-- __metatable, so reach the real table with debug.getmetatable, wrap the
-- methods, and check the call counts. A method that stopped being called
-- shows up as a zero count; one that stopped writing shows up in the value.
local probe = buffer.new(8)
local mt = debug.getmetatable(probe)
h.ok(mt ~= nil and type(mt) == "table", "a buffer has an inspectable metatable")
h.ok(mt.__index == mt, "the buffer method table is its own __index")

local real_put, real_get = mt.put, mt.get
local real_putf, real_reset, real_len = mt.putf, mt.reset, mt.__len
local real_skip, real_set, real_tostring = mt.skip, mt.set, mt.tostring
local real_reserve, real_commit = mt.reserve, mt.commit
local real_encode, real_decode = mt.encode, mt.decode
local real_ref, real_putcdata = mt.ref, mt.putcdata
local real_mod_encode, real_mod_decode = buffer.encode, buffer.decode
local put_calls, get_calls, putf_calls = 0, 0, 0
local reset_calls, len_calls = 0, 0
local skip_calls, set_calls, tostring_calls = 0, 0, 0
local reserve_calls, commit_calls = 0, 0
local encode_calls, decode_calls = 0, 0
local ref_calls, putcdata_calls = 0, 0
local mod_encode_calls, mod_decode_calls = 0, 0
mt.put = function(self, ...) put_calls = put_calls + 1; return real_put(self, ...) end
mt.get = function(self, ...) get_calls = get_calls + 1; return real_get(self, ...) end
mt.putf = function(self, ...) putf_calls = putf_calls + 1; return real_putf(self, ...) end
mt.reset = function(self) reset_calls = reset_calls + 1; return real_reset(self) end
mt.__len = function(self) len_calls = len_calls + 1; return real_len(self) end
mt.skip = function(self, n) skip_calls = skip_calls + 1; return real_skip(self, n) end
mt.set = function(self, ...) set_calls = set_calls + 1; return real_set(self, ...) end
mt.tostring = function(self) tostring_calls = tostring_calls + 1; return real_tostring(self) end
mt.reserve = function(self, n) reserve_calls = reserve_calls + 1; return real_reserve(self, n) end
mt.commit = function(self, n) commit_calls = commit_calls + 1; return real_commit(self, n) end
mt.encode = function(self, v) encode_calls = encode_calls + 1; return real_encode(self, v) end
mt.decode = function(self) decode_calls = decode_calls + 1; return real_decode(self) end
mt.ref = function(self) ref_calls = ref_calls + 1; return real_ref(self) end
mt.putcdata = function(self, ...) putcdata_calls = putcdata_calls + 1; return real_putcdata(self, ...) end
buffer.encode = function(v) mod_encode_calls = mod_encode_calls + 1; return real_mod_encode(v) end
buffer.decode = function(s) mod_decode_calls = mod_decode_calls + 1; return real_mod_decode(s) end

local ok1, v1 = pcall(function() return buflib.put_sum(2, 5) end)
h.ok(ok1, "put_sum still runs with wrapped buffer methods")
h.eq(v1, put_model(2, 5), "put_sum 2 x 5 with wrapped methods keeps its value")
h.eq(put_calls, 10, "put_sum calls put once per loop step")
h.eq(reset_calls, 2, "put_sum resets the buffer once per round")
h.eq(len_calls, 10, "put_sum reads #buf once per loop step")

put_calls, get_calls, len_calls = 0, 0, 0
local ok2, v2 = pcall(function() return buflib.get_sum(1) end)
h.ok(ok2, "get_sum still runs with wrapped buffer methods")
h.eq(v2, get_model(1), "get_sum 1 with wrapped methods keeps its value")
h.eq(put_calls, 1, "get_sum fills the buffer once per round")
h.eq(get_calls, 1001, "get_sum drains 1000 chunks plus the empty read that stops the loop")
h.eq(len_calls, 0, "get chunks are plain strings, so #c never reaches the buffer __len")

putf_calls, reset_calls = 0, 0
local ok3, v3 = pcall(function() return buflib.putf_sum(2, 5) end)
h.ok(ok3, "putf_sum still runs with wrapped buffer methods")
h.eq(v3, putf_model(2, 5), "putf_sum 2 x 5 with wrapped methods keeps its value")
h.eq(putf_calls, 10, "putf_sum calls putf once per loop step")
h.eq(reset_calls, 2, "putf_sum resets the buffer once per round")

put_calls, reset_calls, len_calls, skip_calls = 0, 0, 0, 0
local ok4, v4 = pcall(function() return buflib.skip_sum(2, 5) end)
h.ok(ok4, "skip_sum still runs with wrapped buffer methods")
h.eq(v4, skip_model(2, 5), "skip_sum 2 x 5 with wrapped methods keeps its value")
h.eq(put_calls, 2, "skip_sum refills the payload once per round")
h.eq(reset_calls, 2, "skip_sum resets the buffer once per round")
h.eq(skip_calls, 10, "skip_sum calls skip once per loop step")
h.eq(len_calls, 10, "skip_sum reads #buf once per loop step")

set_calls, tostring_calls = 0, 0
local ok5, v5 = pcall(function() return buflib.set_sum(2, 5) end)
h.ok(ok5, "set_sum still runs with wrapped buffer methods")
h.eq(v5, set_model(2, 5), "set_sum 2 x 5 with wrapped methods keeps its value")
h.eq(set_calls, 10, "set_sum calls set once per loop step")
h.eq(tostring_calls, 10, "set_sum calls the buffer tostring once per loop step")

reserve_calls, commit_calls, reset_calls, len_calls = 0, 0, 0, 0
local ok6, v6 = pcall(function() return buflib.reserve_sum(2, 5) end)
h.ok(ok6, "reserve_sum still runs with wrapped buffer methods")
h.eq(v6, reserve_model(2, 5), "reserve_sum 2 x 5 with wrapped methods keeps its value")
h.eq(reserve_calls, 10, "reserve_sum calls reserve once per loop step")
h.eq(commit_calls, 10, "reserve_sum calls commit once per loop step")
h.eq(reset_calls, 2, "reserve_sum resets the buffer once per round")
h.eq(len_calls, 10, "reserve_sum reads #buf once per loop step")

mod_encode_calls, mod_decode_calls = 0, 0
local ok7, v7 = pcall(function() return buflib.codec_sum(2, 5) end)
h.ok(ok7, "codec_sum still runs with wrapped module functions")
h.eq(v7, codec_model(2, 5), "codec_sum 2 x 5 with wrapped functions keeps its value")
h.eq(mod_encode_calls, 10, "codec_sum calls buffer.encode once per loop step")
h.eq(mod_decode_calls, 10, "codec_sum calls buffer.decode once per loop step")

encode_calls, decode_calls, reset_calls = 0, 0, 0
local ok8, v8 = pcall(function() return buflib.encbuf_sum(2, 5) end)
h.ok(ok8, "encbuf_sum still runs with wrapped buffer methods")
h.eq(v8, encbuf_model(2, 5), "encbuf_sum 2 x 5 with wrapped methods keeps its value")
h.eq(encode_calls, 10, "encbuf_sum calls buf:encode once per loop step")
h.eq(decode_calls, 10, "encbuf_sum calls buf:decode once per loop step")
h.eq(reset_calls, 2, "encbuf_sum resets the buffer once per round")

set_calls, putcdata_calls, ref_calls, reset_calls = 0, 0, 0, 0
local ok9, v9 = pcall(function() return buflib.ref_sum(2, 5) end)
h.ok(ok9, "ref_sum still runs with wrapped buffer methods")
h.eq(v9, ref_model(2, 5), "ref_sum 2 x 5 with wrapped methods keeps its value")
h.eq(set_calls, 2, "ref_sum fills the buffer with set once per round")
h.eq(putcdata_calls, 10, "ref_sum appends through putcdata once per loop step")
h.eq(ref_calls, 2, "ref_sum reads the payload through ref once per round")
h.eq(reset_calls, 2, "ref_sum resets the buffer once per round")

mt.put, mt.get = real_put, real_get
mt.putf, mt.reset, mt.__len = real_putf, real_reset, real_len
mt.skip, mt.set, mt.tostring = real_skip, real_set, real_tostring
mt.reserve, mt.commit = real_reserve, real_commit
mt.encode, mt.decode = real_encode, real_decode
mt.ref, mt.putcdata = real_ref, real_putcdata
buffer.encode, buffer.decode = real_mod_encode, real_mod_decode

-- The originals are back in place.
h.eq(buflib.put_sum(1, 5), put_model(1, 5), "put is unchanged after the wrappers are removed")
h.eq(buflib.get_sum(1), get_model(1), "get is unchanged after the wrappers are removed")
h.eq(buflib.putf_sum(1, 5), putf_model(1, 5), "putf is unchanged after the wrappers are removed")
h.eq(buflib.skip_sum(1, 5), skip_model(1, 5), "skip is unchanged after the wrappers are removed")
h.eq(buflib.set_sum(1, 5), set_model(1, 5), "set is unchanged after the wrappers are removed")
h.eq(buflib.reserve_sum(1, 5), reserve_model(1, 5), "reserve is unchanged after the wrappers are removed")
h.eq(buflib.codec_sum(1, 5), codec_model(1, 5), "codec is unchanged after the wrappers are removed")
h.eq(buflib.encbuf_sum(1, 5), encbuf_model(1, 5), "encbuf is unchanged after the wrappers are removed")
h.eq(buflib.ref_sum(1, 5), ref_model(1, 5), "ref is unchanged after the wrappers are removed")

h.done()
