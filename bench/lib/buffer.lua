-- String-buffer workloads shared by bench/buffer.lua and
-- test/regression/tests/test_buffer.lua.
--
-- `require("string.buffer")` is LuaJIT 2.1's serialization buffer: a userdata
-- whose hot methods are recorded by the "String buffer methods" section of
-- src/lj_ffrecord.c. Until this family the benchmark suite never touched it,
-- so none of those recorder paths were timed. The three loops below exercise
-- three distinct ones:
--
--   put_sum   recff_buffer_method_put (IR_TOSTR + IR_BUFPUT per argument) and
--             recff_buffer_method___len (the `#buf` read lowers to
--             FLOAD sbuf.r / FLOAD sbuf.w / SUB, not to a call)
--   get_sum   recff_buffer_method_get (IR_MIN over the remaining length,
--             IR_XSNEW for the chunk string and the FSTORE that advances
--             sbuf.r) plus a constant-string put that records as a side trace
--   putf_sum  recff_buffer_method_putf -> recff_format with the sbufx flag,
--             i.e. the buffer's own format path (IR_BUFPUT of the literal
--             pieces plus a CALLL lj_strfmt_putfnum for the number) rather
--             than string.format's allocating IR_BUFSTR path
--   skip_sum  recff_buffer_method_skip (IR_MIN over the unread length, the
--             pointer ADD that advances sbuf.r and the pointer store)
--   set_sum   recff_buffer_method_set's string branch (CALLL lj_bufx_set) and
--             recff_buffer_method___tostring (IR_XSNEW of the whole buffer)
--   reserve_sum  recff_buffer_method_reserve (CALLL lj_bufx_more plus the
--             uint8_t * write pointer) and recff_buffer_method_commit
--             (IR_ULE against the remaining capacity plus the sbuf.w store),
--             with the reserved bytes written through the raw pointer
--
-- Every loop returns a value the regression test can model with plain integer
-- arithmetic (no buffer and no string-library calls), so the models do not
-- just re-run the workload.
--
-- The buffer object is created inside each driver, so one call is one
-- independent run; bench/lib/bench.lua calls the driver twice (warm-up plus
-- timed) and both calls must produce the same checksum.

local buffer = require("string.buffer")

local M = {}

-- 500 copies of the 8-byte cycle "abcdefgh": 4000 bytes, and 4000 is a
-- multiple of the 4-byte chunk the get driver reads, so every chunk is full
-- and the first byte of successive chunks alternates between "a" and "e".
local fill = string.rep("abcdefgh", 500)
M.fill = fill
M.fill_len = #fill

-- Appends the decimal text of 1..n to a reset buffer and sums the running
-- length after every append. Per round the running length after step i is the
-- digit count of 1..i, so the total is rounds * sum(prefix(i)).
function M.put_sum(rounds, n)
  local buf = buffer.new(256)
  local s = 0
  for _ = 1, rounds do
    buf:reset()
    for i = 1, n do
      buf:put(i)
      s = s + #buf
    end
  end
  return s
end

-- Fills the buffer with the fixed 4000-byte payload, then drains it four bytes
-- at a time, summing the chunk length and its first byte. The `#c == 0` stop
-- condition is what the interpreter and the trace agree on: get(n) of an empty
-- buffer returns "" (never nil), so a rewrite that ignored the requested size
-- would return the whole payload once instead of 1000 chunks.
function M.get_sum(rounds)
  local buf = buffer.new(4096)
  local s = 0
  for _ = 1, rounds do
    buf:put(fill)
    while true do
      local c = buf:get(4)
      if #c == 0 then break end
      s = s + #c + string.byte(c, 1)
    end
  end
  return s
end

-- Formats one "%d,%s,%.1f;" record per step into the buffer and sums the
-- running length. The `%s` argument is a constant string, so it records as an
-- IR_BUFPUT of a literal; the `%.1f` argument is a live number, so it records
-- as a lj_strfmt_putfnum call. The record length is
--   digits(i) + digits(floor(i / 2)) + 6     (";" plus "," and "x" plus ",")
-- and the running length after step i is the sum of the record lengths so far.
function M.putf_sum(rounds, n)
  local buf = buffer.new(256)
  local s = 0
  for _ = 1, rounds do
    buf:reset()
    for i = 1, n do
      buf:putf("%d,%s,%.1f;", i, "x", i * 0.5)
      s = s + #buf
    end
  end
  return s
end

-- Eight words with distinct lengths and first bytes, rotated by the set
-- driver so the argument is neither constant nor loop-invariant.
local words = { "alpha", "bravo", "charlie", "delta",
                "echo", "foxtrot", "golf", "hotel" }
M.words = words

-- Refills the 4000-byte payload and then consumes one byte at a time, summing
-- the unread length after every skip. Per round the unread length after step i
-- is 4000 - i, so one round adds n*4000 - n*(n+1)/2; `n` must stay at or below
-- the payload length so the buffer is never skipped past its end (a skip past
-- the end resets the buffer instead of leaving a readable length).
function M.skip_sum(rounds, n)
  local buf = buffer.new(#fill)
  local s = 0
  for _ = 1, rounds do
    buf:reset()
    buf:put(fill)
    for _ = 1, n do
      buf:skip(1)
      s = s + #buf
    end
  end
  return s
end

-- Replaces the buffer contents with a rotating word and reads it back with the
-- buffer's own tostring fast function (not string.find/format), summing the
-- length and the first byte. One step therefore adds #w + byte(w, 1), which is
-- determined entirely by the word table above.
function M.set_sum(rounds, n)
  local buf = buffer.new(64)
  local s = 0
  for _ = 1, rounds do
    for i = 1, n do
      local w = words[(i - 1) % 8 + 1]
      buf:set(w)
      local t = buf:tostring()
      s = s + #t + string.byte(t, 1)
    end
  end
  return s
end

-- Reserves four bytes per step, writes them through the returned uint8_t *
-- pointer and commits them, summing the committed length. Per round the length
-- after step i is 4*i, so one round adds 2*n*(n+1). The written bytes are only
-- inspected by the regression test; the checksum pins the reserve/commit pair,
-- whose capacity check would otherwise be invisible.
function M.reserve_sum(rounds, n)
  local buf = buffer.new(64)
  local s = 0
  for _ = 1, rounds do
    buf:reset()
    for i = 1, n do
      local p = buf:reserve(4)
      p[0] = 65 + i % 26
      p[1] = 97 + i % 26
      p[2] = 48 + i % 10
      p[3] = 10
      buf:commit(4)
      s = s + #buf
    end
  end
  return s
end

return M
