-- Regression: the string.buffer workloads used by bench/buffer.lua must keep
-- their results against independent models, must keep calling the buffer
-- methods they are named after, and must produce identical results when JIT
-- compiled and when interpreted.
--
-- The loops live in bench/lib/buffer.lua so this test exercises the benchmark's
-- exact code. Small sizes are used here; the benchmark checksums themselves are
-- pinned by test/regression/tests/test_bench_suite.lua.
--
-- src/lj_ffrecord.c records all three paths ("String buffer methods"): put as
-- IR_TOSTR + IR_BUFPUT per argument, the `#buf` read as the __len fast function
-- (FLOAD sbuf.r / FLOAD sbuf.w + SUB), get as IR_MIN over the unread length +
-- IR_XSNEW for the chunk plus the store that advances sbuf.r, and putf through
-- recff_format's sbufx branch. The models below are plain integer arithmetic
-- over the documented record lengths, so a workload that stopped calling the
-- buffer (or that silently changed a format string) cannot hide behind its own
-- model.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")
local buflib = dofile(dir .. "/../../../bench/lib/buffer.lua")
local buffer = require("string.buffer")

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

-- Cross-check whole grids against the models rather than another copy of the
-- workload loops.
local put_bad, putf_bad, get_bad = 0, 0, 0
for rounds = 0, 3 do
  for n = 0, 40 do
    if buflib.put_sum(rounds, n) ~= put_model(rounds, n) then
      put_bad = put_bad + 1
    end
    if buflib.putf_sum(rounds, n) ~= putf_model(rounds, n) then
      putf_bad = putf_bad + 1
    end
  end
  if buflib.get_sum(rounds) ~= get_model(rounds) then
    get_bad = get_bad + 1
  end
end
h.eq(put_bad, 0, "put matches its model on a 0..3 x 0..40 grid")
h.eq(putf_bad, 0, "putf matches its model on a 0..3 x 0..40 grid")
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

-- JIT/interpreter parity at sizes large enough to be fully traced.
h.eq(h.jit_consistent(buflib.put_sum, "put_sum", 3, 300),
  put_model(3, 300), "put_sum 3 x 300: JIT result matches the interpreter")
h.eq(h.jit_consistent(buflib.get_sum, "get_sum", 20),
  get_model(20), "get_sum 20: JIT result matches the interpreter")
h.eq(h.jit_consistent(buflib.putf_sum, "putf_sum", 3, 200),
  putf_model(3, 200), "putf_sum 3 x 200: JIT result matches the interpreter")

-- All three loops must actually be compiled; otherwise the parity checks above
-- only exercised the interpreter.
h.assert_traced(function() return buflib.put_sum(3, 300) end, "put_sum")
h.assert_traced(function() return buflib.get_sum(50) end, "get_sum")
h.assert_traced(function() return buflib.putf_sum(3, 200) end, "putf_sum")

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
local put_calls, get_calls, putf_calls = 0, 0, 0
local reset_calls, len_calls = 0, 0
mt.put = function(self, ...) put_calls = put_calls + 1; return real_put(self, ...) end
mt.get = function(self, ...) get_calls = get_calls + 1; return real_get(self, ...) end
mt.putf = function(self, ...) putf_calls = putf_calls + 1; return real_putf(self, ...) end
mt.reset = function(self) reset_calls = reset_calls + 1; return real_reset(self) end
mt.__len = function(self) len_calls = len_calls + 1; return real_len(self) end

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

mt.put, mt.get = real_put, real_get
mt.putf, mt.reset, mt.__len = real_putf, real_reset, real_len

-- The originals are back in place.
h.eq(buflib.put_sum(1, 5), put_model(1, 5), "put is unchanged after the wrappers are removed")
h.eq(buflib.get_sum(1), get_model(1), "get is unchanged after the wrappers are removed")
h.eq(buflib.putf_sum(1, 5), putf_model(1, 5), "putf is unchanged after the wrappers are removed")

h.done()
