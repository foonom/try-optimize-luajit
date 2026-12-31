-- Regression: guarded inline string.buffer:reserve() fast path.
--
-- recff_buffer_method_reserve() checks the remaining capacity (e - w) with an
-- unsigned guard and returns the current write pointer plus that capacity,
-- instead of calling lj_bufx_more() on every traced reserve:
--   * on a hit the buffer is untouched and the returned capacity is exact;
--   * on a miss (grow or compaction needed) the trace exits to the
--     interpreter, which runs lj_buf_more() and resumes the trace;
--   * invalid sizes still raise through the argument range guard;
--   * BUFHDR WRITE stays live so the buffer's owning L pointer/flag byte is
--     refreshed like the interpreter's buffer_tobufw().
--
-- These assertions pin exact left-capacity values, growth/compaction data
-- preservation, COW and empty-buffer reserve(0), error behavior after a trace
-- is hot, JIT/interpreter parity, and the IR contract that the hot reserve
-- loop has no lj_bufx_more call but does have the unsigned capacity guard and
-- BUFHDR WRITE.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")
local buffer = require("string.buffer")

-- Fixed-capacity loop: buffer.new(4096) allocates exactly 4096 bytes, and
-- 200 four-byte commits use only 800, so every reserve takes the guarded fast
-- path. Before commit i (1-based) the write pointer has advanced 4*(i-1)
-- bytes, so reserve(4) returns left = 4096 - 4*(i-1). After each commit the
-- buffer length is 4*i.
local function reserve_fixed(n)
  local buf = buffer.new(4096)
  local sumleft = 0
  for i = 1, n do
    local p, left = buf:reserve(4)
    p[0] = 65 + i % 26
    p[1] = 97 + i % 26
    p[2] = 48 + i % 10
    p[3] = 10
    buf:commit(4)
    sumleft = sumleft + left
  end
  return sumleft, #buf
end

local function fixed_model(n)
  local per = 0
  for i = 1, n do
    per = per + (4096 - 4 * (i - 1))
  end
  return per
end

h.eq(reserve_fixed(0), 0, "reserve_fixed with no steps sums 0")
h.eq(reserve_fixed(1), 4096, "the first reserve reports the full 4096 bytes")
h.eq(reserve_fixed(2), 4096 + 4092, "commit(4) lowers the next reserve capacity by 4")
local fixed_sum, fixed_len = reserve_fixed(200)
h.eq(fixed_sum, fixed_model(200), "fixed-capacity reserve capacities match the model")
h.eq(fixed_len, 800, "fixed-capacity commits produce 800 bytes")
h.eq(h.jit_consistent(reserve_fixed, "reserve_fixed(200)", 200),
  fixed_model(200), "reserve_fixed JIT result matches interpreter and model")

-- Growth loop: buffer.new(8) allocates the 32-byte minimum, so 200 four-byte
-- commits cross the guarded capacity check several times and force
-- buf_grow(). The buffer content is checked against an independently built
-- string, and the accumulated capacity sum is compared with the interpreter
-- (which runs the real lj_buf_more() growth path).
local function reserve_grow(n)
  local buf = buffer.new(8)
  local acc, minleft = 0, 1 << 30
  local expect = {}
  for i = 1, n do
    local p, left = buf:reserve(4)
    local a = (i * 7) % 256
    p[0] = a
    p[1] = (a + 1) % 256
    p[2] = (a + 2) % 256
    p[3] = (a + 3) % 256
    buf:commit(4)
    acc = acc + left + p[0] + p[1] + p[2] + p[3]
    if left < minleft then minleft = left end
    expect[#expect + 1] = string.char(a, (a + 1) % 256, (a + 2) % 256, (a + 3) % 256)
  end
  local content = buf:tostring()
  local expected = table.concat(expect)
  if content ~= expected then acc = -1 end
  return acc, #content, minleft
end

local grow_acc, grow_len, grow_min = reserve_grow(200)
h.eq(grow_len, 800, "growth loop commits 800 bytes")
h.ok(grow_min >= 4, "every reserve returns at least the requested capacity")
h.eq(h.jit_consistent(reserve_grow, "reserve_grow(200)", 200),
  grow_acc, "reserve_grow JIT result matches interpreter")
h.ok(grow_acc > 0, "reserve_grow preserved every byte across growth")

-- Compaction: after skip(108) the 128-byte filled buffer has only 20 unread
-- bytes and 128 bytes left, but 108 bytes of slack in front. reserve(136)
-- fails the capacity guard, so the interpreter compacts in place (no grow):
-- the 20 unread bytes move to the front and e - w becomes 256 - 20 = 236.
local C, F, K, NEED = 256, 128, 108, 136
local fill = string.rep("Q", F)
local tail = fill:sub(K + 1)
h.eq(#tail, 20, "the compacted prefix leaves 20 unread bytes")

local cb = buffer.new(C)
h.eq(select(2, cb:reserve(0)), C, "buffer.new(256) reserves 256 bytes")
cb:put(fill)
cb:skip(K)
h.eq(#cb, 20, "skip leaves 20 unread bytes")
local cp, cleft = cb:reserve(NEED)
h.eq(cleft, C - 20, "reserve compacts in place and reports e - w = 236")
local expect_parts = { tail }
local written = {}
for i = 0, NEED - 1 do
  cp[i] = (i + 3) % 256
  written[#written + 1] = string.char((i + 3) % 256)
end
expect_parts[#expect_parts + 1] = table.concat(written)
cb:commit(NEED)
h.eq(#cb, 20 + NEED, "commit after compaction appends to the unread prefix")
h.eq(cb:tostring(), table.concat(expect_parts),
  "compaction preserves unread bytes and appends the new bytes")

-- The same compaction cycle inside a trace: each round's reserve(136) misses
-- the capacity guard and exits to the interpreter to compact.
local function compact_cycle(rounds)
  local b = buffer.new(C)
  local acc = 0
  for _ = 1, rounds do
    b:reset()
    b:put(fill)
    b:skip(K)
    local p, left = b:reserve(NEED)
    p[0] = 1
    p[NEED - 1] = 2
    b:commit(NEED)
    local s = b:tostring()
    acc = acc + left + p[0] + p[NEED - 1] + #s + string.byte(s, 1) + string.byte(s, #s)
  end
  return acc
end

h.eq(compact_cycle(10), 10 * (236 + 1 + 2 + 156 + 81 + 2),
  "compact_cycle pinned value")
h.eq(h.jit_consistent(compact_cycle, "compact_cycle(10)", 10),
  10 * (236 + 1 + 2 + 156 + 81 + 2),
  "compact_cycle JIT result matches interpreter and model")

-- Empty buffer reserve(0)/reserve(4), and COW reserve after set().
local empty = buffer.new()
local ep, el = empty:reserve(0)
h.eq(type(ep), "cdata", "reserve(0) on an empty buffer returns a pointer cdata")
h.eq(el, 0, "reserve(0) on an empty buffer reports zero capacity")
local ep4, el4 = empty:reserve(4)
h.ok(ep4 ~= nil and el4 >= 4, "reserve(4) grows the empty buffer")
ep4[0], ep4[1], ep4[2], ep4[3] = 65, 66, 67, 68
empty:commit(4)
h.eq(empty:tostring(), "ABCD", "bytes written after growing an empty buffer commit")

local cow_text = "abcdef"
local cow = buffer.new()
cow:set(cow_text)
local cp2, cl2 = cow:reserve(2)
h.ok(cp2 ~= nil and cl2 >= 2, "reserve on a COW buffer returns writable space")
cp2[0], cp2[1] = string.byte("X"), string.byte("Y")
cow:commit(2)
h.eq(cow:tostring(), "abcdefXY", "reserve/commit appends to a COW buffer")
h.eq(cow_text, "abcdef", "the COW source string is not mutated")
h.eq(#cow, 8, "the COW buffer has the combined length")

-- Warm the reserve record path and check that out-of-range sizes still take
-- the guard exit and raise in the interpreter, leaving the buffer intact.
local function reserve_ret(buf, n)
  local p, left = buf:reserve(n)
  return left
end
local function warm_reserve(buf, n, rounds)
  local acc = 0
  for _ = 1, rounds do acc = acc + reserve_ret(buf, n) end
  return acc
end

jit.flush()
local eb = buffer.new(1024)
h.eq(warm_reserve(eb, 4, 200), 200 * 1024,
  "traced reserve loop reports the full capacity on every hit")
h.ok(h.trace_count() > 0, "warm_reserve created a trace")
h.eq(select(2, eb:reserve(0)), 1024, "the buffer still has 1024 bytes of space")
local ok_neg = pcall(warm_reserve, eb, -1, 5)
h.ok(not ok_neg, "negative reserve size raises from a hot trace")
local ok_big = pcall(warm_reserve, eb, 2147483647, 5)
h.ok(not ok_big, "out-of-range reserve size raises from a hot trace")
h.eq(#eb, 0, "failed reserve calls leave the buffer untouched")
h.eq(select(2, eb:reserve(0)), 1024, "the buffer capacity is unchanged after failed reserves")

-- IR contract: a hot fixed-capacity reserve loop emits the unsigned capacity
-- guard and BUFHDR WRITE, and no call to lj_bufx_more.
local function load_vmdef()
  local exe = arg and arg[-1]
  local bindir = exe and exe:match("^(.*)[/\\]")
  local paths = { dir .. "/../../../src/jit/vmdef.lua" }
  if bindir then table.insert(paths, 1, bindir .. "/jit/vmdef.lua") end
  for _, path in ipairs(paths) do
    local chunk = loadfile(path)
    if chunk then
      local ok, vmdef = pcall(chunk)
      if ok and type(vmdef) == "table" and vmdef.irnames then
        return vmdef
      end
    end
  end
  return require("jit.vmdef")
end

h.assert_traced(function() return reserve_fixed(50) end, "reserve_fixed")
local ju = require("jit.util")
local vmdef = load_vmdef()
local counts, calls = {}, {}
local tr = 0
while tr < 64 do
  tr = tr + 1
  local info = ju.traceinfo(tr)
  if not info then break end
  for ins = 1, info.nins do
    local _, ot, _, op2 = ju.traceir(tr, ins)
    local op = ot >> 8
    local name = vmdef.irnames:sub(6 * op + 1, 6 * op + 6)
    counts[name] = (counts[name] or 0) + 1
    if name == "CALLS " or name == "CALLL " or name == "CALLA " or name == "CALLN " then
      local cname = vmdef.ircall[op2] or ("#" .. tostring(op2))
      calls[cname] = (calls[cname] or 0) + 1
    end
  end
end
h.eq(calls["lj_bufx_more"] or 0, 0,
  "the traced reserve loop has no lj_bufx_more call")
h.ok((counts["UGE   "] or 0) > 0,
  "the traced reserve loop has the unsigned capacity guard")
h.ok((counts["BUFHDR"] or 0) > 0,
  "the traced reserve loop keeps BUFHDR WRITE for the L pointer refresh")

h.done()
