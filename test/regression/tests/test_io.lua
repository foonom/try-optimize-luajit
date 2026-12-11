-- Regression: the I/O library workloads used by bench/io.lua must keep their
-- results against independent models, must keep calling the file handle's
-- write/flush methods (the recorder's fputc/fwrite/fflush lowerings), and must
-- produce identical results when JIT compiled and when interpreted.
--
-- The loops live in bench/lib/io.lua so this test exercises the benchmark's
-- exact code. Small sizes are used here; the benchmark checksums themselves are
-- pinned by test/regression/tests/test_bench_suite.lua.
--
-- src/lj_ffrecord.c records both calls: `fp:write(...)` becomes one fputc for a
-- constant one-byte string and one fwrite otherwise, each with a result guard,
-- and `fp:flush()` becomes one fflush plus an == 0 guard. The model below never
-- calls any I/O function, so a workload that stopped writing (or that dropped
-- one of the two write branches) cannot hide behind its own model. The dispatch
-- assertions at the end observe the exact write arguments and call counts,
-- which the byte-count checksum alone cannot distinguish.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")
local io_lib = dofile(dir .. "/../../../bench/lib/io.lua")

-- Models, built from the documented workload descriptions in bench/lib/io.lua
-- with plain arithmetic only:
--
--   * write: every step performs a one-byte write and an eight-byte write and
--     adds their sizes, so one step adds 9 and the total is 9 * rounds * n.
--   * flush: every step flushes once and adds 1, so the total is rounds * n.
local function write_model(rounds, n)
  return 9 * rounds * n
end

local function flush_model(rounds, n)
  return rounds * n
end

-- Pinned small values, including the zero-round and zero-element edges.
h.eq(io_lib.write_sum(0, 10), 0, "write with no rounds is 0")
h.eq(io_lib.write_sum(10, 0), 0, "write with no elements is 0")
h.eq(io_lib.write_sum(1, 1), 9, "one step writes one byte plus eight bytes")
h.eq(io_lib.write_sum(1, 5), 45, "five steps write 5 * 9 bytes")
h.eq(io_lib.write_sum(2, 3), 54, "two rounds of three steps write 54 bytes")

h.eq(io_lib.flush_sum(0, 10), 0, "flush with no rounds is 0")
h.eq(io_lib.flush_sum(10, 0), 0, "flush with no elements is 0")
h.eq(io_lib.flush_sum(1, 1), 1, "one step flushes once")
h.eq(io_lib.flush_sum(1, 10), 10, "ten steps flush ten times")
h.eq(io_lib.flush_sum(3, 2), 6, "three rounds of two steps flush six times")

-- Cross-check whole grids against the models rather than another copy of the
-- workload loop.
local write_bad, flush_bad = 0, 0
for rounds = 0, 3 do
  for n = 0, 40 do
    if io_lib.write_sum(rounds, n) ~= write_model(rounds, n) then
      write_bad = write_bad + 1
    end
    if io_lib.flush_sum(rounds, n) ~= flush_model(rounds, n) then
      flush_bad = flush_bad + 1
    end
  end
end
h.eq(write_bad, 0, "write matches its model on a 0..3 x 0..40 grid")
h.eq(flush_bad, 0, "flush matches its model on a 0..3 x 0..40 grid")

-- The handle contract the workloads rely on: open_sink returns a real open file
-- handle, and the write/flush return values the loops test are the library's
-- success results. A tmpfile lets us read the bytes back instead of writing to
-- the /dev/null sink.
local sink = io_lib.open_sink()
h.eq(type(sink), "userdata", "open_sink returns a userdata file handle")
h.eq(io.type(sink), "file", "open_sink returns an open file handle")
sink:close()
h.eq(io.type(sink), "closed file", "the sink handle closes normally")

local f = assert(io.tmpfile())
h.eq(f:write("x", "abc"), true, "file:write returns true on success")
h.eq(f:flush(), true, "file:flush returns true on success")
f:seek("set")
h.eq(f:read("*a"), "xabc", "two writes append exactly the given bytes")
f:close()

-- JIT/interpreter parity at sizes large enough to be fully traced.
h.eq(h.jit_consistent(io_lib.write_sum, "write_sum", 4, 1000),
  write_model(4, 1000), "write_sum 4 x 1000: JIT result matches the interpreter")
h.eq(h.jit_consistent(io_lib.flush_sum, "flush_sum", 4, 1000),
  flush_model(4, 1000), "flush_sum 4 x 1000: JIT result matches the interpreter")

-- Both loops must actually be compiled; otherwise the parity checks above only
-- exercised the interpreter.
h.assert_traced(function() return io_lib.write_sum(4, 1000) end, "write_sum")
h.assert_traced(function() return io_lib.flush_sum(4, 1000) end, "flush_sum")

-- Dispatch assertions: the checksums only count bytes and flushes, so a rewrite
-- that dropped the calls and added the same constants would still match. A
-- counting handle observes the exact call count, the one-byte/eight-byte write
-- alternation, and that the loop really goes through the handle's methods.
local real_sink = io_lib.open_sink()
local real_open_sink = io_lib.open_sink
local writes, flushes = {}, 0
local proxy = {
  write = function(_, ...)
    writes[#writes + 1] = select(1, ...)
    return real_sink:write(...)
  end,
  flush = function()
    flushes = flushes + 1
    return real_sink:flush()
  end,
}
io_lib.reset_sink()
io_lib.open_sink = function() return proxy end

local okw, wv = pcall(function() return io_lib.write_sum(1, 4) end)
h.ok(okw, "write_sum still runs with a counting sink")
h.eq(wv, 36, "write_sum of four steps counts 36 bytes with a counting sink")
h.eq(#writes, 8, "write_sum calls write twice per step")
h.eq(writes[1], "x", "the first write is the one-byte argument")
h.eq(writes[2], "abcdefgh", "the second write is the eight-byte argument")
h.eq(writes[7], "x", "the one-byte/eight-byte alternation continues")
h.eq(writes[8], "abcdefgh", "the last write is the eight-byte argument")

local okf, fv = pcall(function() return io_lib.flush_sum(1, 4) end)
h.ok(okf, "flush_sum still runs with a counting sink")
h.eq(fv, 4, "flush_sum of four steps counts four flushes with a counting sink")
h.eq(flushes, 4, "flush_sum calls flush once per step")

io_lib.open_sink = real_open_sink
io_lib.reset_sink()
real_sink:close()

-- The real sink is back in place and the workloads are unchanged.
h.eq(io_lib.write_sum(1, 2), 18, "write is unchanged after the counting sink is removed")
h.eq(io_lib.flush_sum(1, 2), 2, "flush is unchanged after the counting sink is removed")

h.done()
