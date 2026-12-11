-- I/O library fast-function workloads shared by bench/io.lua and
-- test/regression/tests/test_io.lua.
--
-- src/lj_ffrecord.c records two I/O library fast functions in its "I/O library
-- fast functions" section, and no other benchmark family ever called an I/O
-- function inside a traced loop:
--
--   * recff_io_write lowers `fp:write(...)` (and `io.write(...)`) to one
--     `fputc` call when the argument is a constant one-byte string (the
--     `IR_STRREF` + `IR_XLOAD` result is passed straight to `fputc`) and to
--     one `fwrite` call otherwise, plus a result guard (`fputc != -1` /
--     `fwrite == len`) when the caller uses the result. The interpreter has
--     already converted the arguments, so the recorder only emits the C calls.
--   * recff_io_flush lowers `fp:flush()` (and `io.flush()`) to one `fflush`
--     call plus an `== 0` result guard and returns `true`.
--
-- Both entry points first load the FILE* from the I/O userdata (`IR_FLOAD
-- udata.file`) behind a udata type guard and a non-NULL pointer guard. Any I/O
-- error aborts recording: the recorder deliberately does not encode the
-- failure case (see the comment above recff_io_fp).
--
-- The sink is /dev/null: the workload measures the recorder's call lowering,
-- not the file system, and every write succeeds deterministically. A tmpfile
-- fallback keeps the workload runnable where /dev/null does not exist. The
-- handle is opened once per process and shared by both drivers, exactly like a
-- log file would be in real code.
--
-- The loops are flat (rounds loop outside, hot loop inside). Each driver
-- observes the result of every call, so the recorder's result guards are part
-- of the traces instead of being optimized away.

local M = {}

-- Open the output handle. Exposed so the regression test can install a
-- counting proxy (and so the benchmark's exact handle open is testable); the
-- benchmark calls it once per invocation.
function M.open_sink()
  local fp = io.open("/dev/null", "wb")
  if not fp then fp = assert(io.tmpfile()) end
  return fp
end

-- One handle per process, opened lazily on the first workload call (the
-- benchmark harness invokes each workload twice: once as a warm-up and once
-- timed, so both calls share the handle).
local sink

local function sink_file()
  if not sink then sink = M.open_sink() end
  return sink
end

-- Drop the cached handle so the next call opens a fresh one. The regression
-- test uses this to install its counting proxy after the real sink has already
-- been created.
function M.reset_sink()
  sink = nil
end

-- Each inner step does one one-byte write (the recorder's fputc branch) and one
-- eight-byte write (the fwrite branch), and uses both results. The library
-- returns `true` on success, so a step adds 1 + 8 = 9 and the total is
-- `9 * rounds * n`.
function M.write_sum(rounds, n)
  local fp = sink_file()
  local acc = 0
  for _ = 1, rounds do
    for _ = 1, n do
      if fp:write("x") then acc = acc + 1 end
      if fp:write("abcdefgh") then acc = acc + 8 end
    end
  end
  return acc
end

-- Each inner step flushes the handle and uses the result, so one step adds 1
-- and the total is `rounds * n`.
function M.flush_sum(rounds, n)
  local fp = sink_file()
  local acc = 0
  for _ = 1, rounds do
    for _ = 1, n do
      if fp:flush() then acc = acc + 1 end
    end
  end
  return acc
end

return M
