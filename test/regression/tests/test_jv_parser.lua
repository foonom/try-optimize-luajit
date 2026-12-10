-- Regression: bench/lib/jv.lua is the single parser for `luajit -jv` output.
--
-- bench/run_bench.sh (which writes the diagnostics tables in BENCH_LOG.md) and
-- test_bench_suite.lua (which fails the suite on any abort) count the same
-- events. They used to carry separate copies of the patterns, so a change in
-- src/jit/v.lua's output format could empty one side while the other still
-- reported events -- a silent, vacuous health gate. This test pins:
--
--   * the exact line shapes src/jit/v.lua emits (root/side loop traces,
--     recorded side traces, fallback traces, `[TRACE --- ... -- reason]` and
--     legacy `[ABORT ...]` aborts), including padded trace numbers,
--   * that root loop traces are distinguished from side loop traces and from
--     root side traces that link to another trace, which is what pins the
--     quicksort single-loop shape, and that root tail-recursion traces
--     (BC_CALLT) are a third kind counted separately, which is what pins the
--     tail-call benchmark,
--   * that abort reasons are extracted after the last ` -- ` and aggregated
--     worst-first,
--   * that an event-shaped line with an unknown format raises instead of
--     being skipped (diagnostics-format drift guard), while ordinary program
--     output that merely mentions "trace" is ignored,
--   * that the script mode used by bench/run_bench.sh reports exactly what
--     the library reports, both on synthetic input and on a real `-jv` run,
--     and fails loudly on an unreadable file or on format drift.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local root = dir .. "/../../.."
local exe = (arg and arg[-1]) or (root .. "/src/luajit")
local jv = dofile(root .. "/bench/lib/jv.lua")
local parser = root .. "/bench/lib/jv.lua"

local function sh_quote(s)
  return "'" .. s:gsub("'", "'\\''") .. "'"
end

local function write_file(path, text)
  local f = assert(io.open(path, "w"), "cannot write " .. path)
  f:write(text)
  f:close()
end

-- Line shapes copied from src/jit/v.lua (fmtfunc/dump_trace), with the same
-- right-aligned 3-column trace numbers.
local SAMPLE = table.concat({
  "[TRACE   1 sieve.lua:16 loop]",
  "[TRACE   2 (1/0) sieve.lua:16 loop]",
  "[TRACE   3 (1/2) sieve.lua:16 -> 1]",
  "[TRACE  12 algorithms.lua:16 loop]",
  "[TRACE   4 quicksort.lua:31 -> 20]",
  "[TRACE   5 call.lua:70 tail-recursion]",
  "[TRACE   6 (5/6) call.lua:71 -> 5]",
  "[TRACE   7 foo.lua:13 -- fallback to interpreter]",
  "[TRACE --- quicksort.lua:31 -- leaving loop in root trace at quicksort.lua:50]",
  "[TRACE --- (2/1) binary.lua:9 -- NYI: bytecode 42 at binary.lua:11]",
  "[ABORT legacy abort line]",
  "BENCH\tsieve/primes\t12.300\t216816",
  "ordinary output that mentions a trace",
  "[wx] unrelated bracket output",
}, "\n") .. "\n"

local parsed = jv.parse(SAMPLE)
h.eq(parsed.traces, 8, "counts recorded traces, including fallback traces")
h.eq(#parsed.aborts, 3, "counts aborted trace recordings")
h.eq(#parsed.reasons, 3, "aggregates one reason entry per distinct abort")

h.eq(parsed.reasons[1].count, 1, "reason counts start at one")
local reasons = {}
for _, entry in ipairs(parsed.reasons) do
  reasons[#reasons + 1] = entry.reason
end
table.sort(reasons)
h.eq(table.concat(reasons, "|"),
  "ABORT legacy abort line|NYI: bytecode 42 at binary.lua:11|" ..
  "leaving loop in root trace at quicksort.lua:50",
  "abort reasons drop the location prefix")

-- Root loop traces: no side-trace parent, no link suffix.
h.eq(jv.loop_roots(SAMPLE), 2, "counts the two root loop traces")
h.eq(jv.loop_roots(SAMPLE, "sieve.lua:"), 1,
  "side loop traces are not counted as roots")
h.eq(jv.loop_roots(SAMPLE, "quicksort.lua:"), 0,
  "aborted quicksort lines and root side traces are not loop roots")
h.eq(jv.loop_roots(SAMPLE, "algorithms.lua:"), 1,
  "finds the root loop trace by plain-text needle")

-- Tail-recursion root traces are a separate kind: BC_CALLT produces
-- "[TRACE 5 call.lua:70 tail-recursion]", which is a root trace but not a loop.
h.eq(jv.is_root("[TRACE   5 call.lua:70 tail-recursion]"), true,
  "a tail-recursion trace is a root trace")
h.eq(jv.is_root_loop("[TRACE   5 call.lua:70 tail-recursion]"), false,
  "a tail-recursion trace is not a root loop trace")
h.eq(jv.is_root_tail("[TRACE   5 call.lua:70 tail-recursion]"), true,
  "classifies a tail-recursion root trace")
h.eq(jv.is_root_tail("[TRACE   2 (1/0) sieve.lua:16 loop]"), false,
  "side loop traces are not tail-recursion roots")
h.eq(jv.is_root_tail("[TRACE   4 quicksort.lua:31 -> 20]"), false,
  "linked side traces are not tail-recursion roots")
h.eq(jv.is_root_tail("[TRACE --- call.lua:70 -- NYI: return to lower frame]"),
  false, "aborted recordings are not tail-recursion roots")
h.eq(jv.tail_roots(SAMPLE), 1, "counts the one root tail-recursion trace")
h.eq(jv.tail_roots(SAMPLE, "call.lua:"), 1,
  "finds the tail-recursion trace by plain-text needle")
h.eq(jv.tail_roots(SAMPLE, "sieve.lua:"), 0,
  "other files have no tail-recursion roots")

-- Drift guard: an unrecognized event-shaped line must raise, not vanish.
local drift = {
  { "[TRACE ??? foo.lua:1 loop]", "renamed trace number field" },
  { "[trace 1 foo.lua:1 loop]", "lowercased trace tag" },
}
for _, case in ipairs(drift) do
  local ok, err = pcall(jv.parse, case[1])
  h.ok(not ok, "format drift raises: " .. case[2])
  h.ok(not ok and tostring(err):find("unrecognized JIT diagnostic line", 1, true)
    ~= nil, "format drift is explained: " .. case[2])
end

-- Extra aborts of one reason sort before rarer ones, and ties are stable.
local ordered = jv.parse(table.concat({
  "[TRACE --- a.lua:1 -- inner loop in root trace at a.lua:2]",
  "[TRACE --- a.lua:1 -- leaving loop in root trace at a.lua:3]",
  "[TRACE --- a.lua:1 -- inner loop in root trace at a.lua:2]",
}, "\n"))
h.eq(#ordered.reasons, 2, "two distinct abort reasons aggregated")
h.eq(ordered.reasons[1].count, 2, "the most frequent reason comes first")
h.eq(ordered.reasons[1].reason, "inner loop in root trace at a.lua:2",
  "the most frequent reason is the repeated one")
h.eq(ordered.reasons[2].count, 1, "the rarer reason comes second")

-- Script mode (used by bench/run_bench.sh) must agree with the library.
local function run(args)
  local outfile = os.tmpname()
  local cmd = table.concat(args, " ") .. " > " .. sh_quote(outfile) .. " 2>&1"
  local status = os.execute(cmd)
  local f = assert(io.open(outfile, "r"), "cannot read command output")
  local out = f:read("*a")
  f:close()
  os.remove(outfile)
  return status, out
end

-- Reads "key<TAB>value..." rows emitted by the parser's script mode.
local function rows(out)
  local result = {}
  for line in out:gmatch("[^\n]+") do
    local key, value = line:match("^(%S+)\t(.-)$")
    if key then
      result[key] = result[key] or {}
      result[key][#result[key] + 1] = value
    end
  end
  return result
end

local sample_file = os.tmpname()
write_file(sample_file, SAMPLE)
local status, out = run({ sh_quote(exe), sh_quote(parser), sh_quote(sample_file) })
os.remove(sample_file)
h.eq(status, 0, "script mode exits 0 on recognized diagnostics")
local summary = rows(out)
h.eq(summary.traces and summary.traces[1], "8", "script mode reports the trace count")
h.eq(summary.aborts and summary.aborts[1], "3", "script mode reports the abort count")
h.eq(summary.reason and #summary.reason, 3,
  "script mode reports every aggregated abort reason")

-- End-to-end: the same real -jv output parsed by the library and by the
-- script must match, so the shell harness and the health gate cannot drift.
local workload = os.tmpname()
write_file(workload, table.concat({
  "local function work(n)",
  "  local s = 0",
  "  for i = 1, n do s = s + i end",
  "  return s",
  "end",
  "local t = 0",
  "for _ = 1, 50 do t = t + work(1000) end",
  "print(t)",
}, "\n") .. "\n")
local jv_err = os.tmpname()
local real_status, real_out = run({
  "LUA_PATH=" .. sh_quote(root .. "/src/?.lua;;"),
  sh_quote(exe), "-jv", sh_quote(workload),
})
h.eq(real_status, 0, "real -jv workload exits 0")
write_file(jv_err, real_out)
local real = jv.parse(real_out)
h.ok(real.traces >= 1, "real -jv output contains at least one trace")
local real_status2, real_summary_out = run({ sh_quote(exe), sh_quote(parser), sh_quote(jv_err) })
h.eq(real_status2, 0, "script mode parses real -jv output")
local real_summary = rows(real_summary_out)
h.eq(real_summary.traces and real_summary.traces[1], tostring(real.traces),
  "script mode agrees with the library on a real run")
h.eq(real_summary.aborts and real_summary.aborts[1], tostring(#real.aborts),
  "script mode agrees on the real abort count")
os.remove(jv_err)
os.remove(workload)

-- Failure modes: the shell harness relies on a non-zero exit for both.
local missing_status, missing_out =
  run({ sh_quote(exe), sh_quote(parser), sh_quote(root .. "/bench/no_such_jv.log") })
h.ok(missing_status ~= 0, "script mode exits non-zero on an unreadable file")
h.ok(missing_out:find("cannot read diagnostics file", 1, true) ~= nil,
  "unreadable file is explained")

local drift_file = os.tmpname()
write_file(drift_file, "[TRACE ??? foo.lua:1 loop]\n")
local drift_status, drift_out = run({ sh_quote(exe), sh_quote(parser), sh_quote(drift_file) })
os.remove(drift_file)
h.ok(drift_status ~= 0, "script mode exits non-zero on format drift")
h.ok(drift_out:find("unrecognized JIT diagnostic line", 1, true) ~= nil,
  "format drift is reported to the harness")

h.done()
