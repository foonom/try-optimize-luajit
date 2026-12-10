-- Regression: the benchmark suite itself must stay runnable and trace-clean.
--
-- Every bench/*.lua is executed once under `luajit -jv` in a child process and
-- the captured diagnostics are checked:
--
--   * the process exits 0, i.e. every benchmark's own checksum assertion
--     passed (bench/lib/bench.lua raises on a mismatch),
--   * exactly the expected benchmarks are reported, each with its pinned
--     checksum, so changing a workload size or removing a benchmark has to be
--     a deliberate edit,
--   * at least one trace was recorded. The `-jv` diagnostics live in src/jit;
--     when that is not on package.path luajit exits 1 with "unknown luaJIT
--     command or jit.* modules not installed". The exit-status check catches
--     that, and this assertion is defense in depth for a run that loads but
--     records nothing (which would make the abort checks below vacuous),
--   * aborted trace recordings stay inside the documented budget. Aborts are
--     not deterministic: once a root trace starts at one loop of a function
--     that contains two loops, the second loop "aborts" the recording, and
--     which loop reaches its hot count first depends on trace/GC timing. See
--     "benchmark-suite health gate" in BENCH_LOG.md. The allowlist below is
--     the single family this build still produces (the two loops of the
--     explicit-stack quicksort) at a measured ~8% of runs; any other reason
--     (e.g. a new abort in the sieve, or the binary search's removed
--     tail-recursive driver family) fails the test,
--   * the trace count stays under a generous ceiling, so a return of the
--     trace churn that Phase 2 eliminated (163-1009 traces for
--     bench/algorithms.lua) is noticed.
--
-- The run also validates the BENCH output format that bench/run_bench.sh
-- parses, so a broken report cannot silently empty the benchmark log.
local script = (arg and arg[0]) or "test/regression/tests/test_bench_suite.lua"
local dir = script:match("^(.*)[/\\]") or "."
local h = dofile(dir .. "/../lib/harness.lua")

local root = dir .. "/../../.."
local benchdir = root .. "/bench"
local exe = (arg and arg[-1]) or (root .. "/src/luajit")

-- Per-benchmark checksums. These mirror the constants in bench/*.lua on
-- purpose: the benchmark asserts its own value, and this test asserts that the
-- harness reported the same benchmark inventory without drift.
local EXPECTED = {
  ["algorithms/fib"] = "25000000",
  ["algorithms/matmul"] = "5212",
  ["algorithms/quicksort"] = "106426113807872",
  ["algorithms/search"] = "59994",
  ["algorithms/sieve"] = "216816",
  ["coroutine/resume"] = "80000200000",
  ["coroutine/wrap"] = "320000400000",
  ["ffi/memcpy"] = "120",
  ["ffi/struct_sum"] = "1200000000000",
  ["numeric/bit_mix"] = "377065184",
  ["numeric/float_mix"] = "125000011250000",
  ["numeric/int_sum"] = "400000020000000",
  ["string/concat"] = "4735200",
  ["string/find"] = "12000000",
  ["string/format"] = "3866680",
  ["table/alloc_sum"] = "2000040000000",
  ["table/array_sum"] = "200010000000",
  ["table/hash_sum"] = "800400000",
}

-- Expected benchmark count, trace ceiling and abort budget per file. Trace
-- ceilings are ~1.4x the stable counts (algorithms 48-58 because aborting runs
-- record more side traces; every other file is deterministic) and stay well
-- below the pre-Phase-2 churn.
local FILES = {
  ["algorithms.lua"] = { benchmarks = 5, trace_limit = 72, abort_budget = 1 },
  ["coroutine.lua"] = { benchmarks = 2, trace_limit = 20, abort_budget = 0 },
  ["ffi.lua"] = { benchmarks = 2, trace_limit = 16, abort_budget = 0 },
  ["numeric.lua"] = { benchmarks = 3, trace_limit = 12, abort_budget = 0 },
  ["string.lua"] = { benchmarks = 3, trace_limit = 20, abort_budget = 0 },
  ["table.lua"] = { benchmarks = 3, trace_limit = 30, abort_budget = 0 },
}

-- The only tolerated aborted recording: the two loops of the explicit-stack
-- quicksort (stack drain and partition) can occasionally become the root trace
-- in either order. Documented in BENCH_LOG.md; line numbers are deliberately
-- not matched. The binary search used to contribute two abort families too;
-- its flattened single-loop query driver removed them (Phases 3).
local ALLOWED_ABORT_FILES = { "quicksort.lua:" }
local ALLOWED_ABORT_REASONS = {
  "inner loop in root trace",
}

local function allowed_abort(line)
  local file_ok = false
  for _, name in ipairs(ALLOWED_ABORT_FILES) do
    if line:find(name, 1, true) then file_ok = true break end
  end
  if not file_ok then return false end
  for _, reason in ipairs(ALLOWED_ABORT_REASONS) do
    if line:find(reason, 1, true) then return true end
  end
  return false
end

local function sh_quote(s)
  return "'" .. s:gsub("'", "'\\''") .. "'"
end

-- Runs `luajit -jv <path>` with src/jit on package.path (the jit.v/abort
-- diagnostics live there and are not on a fresh tree's default path) and
-- returns the exit status plus the combined stdout/stderr.
local function run_bench(path)
  local tmp = os.tmpname()
  local cmd = table.concat({
    "LUA_PATH=" .. sh_quote(root .. "/src/?.lua;;"),
    sh_quote(exe), "-jv", sh_quote(path),
    ">", sh_quote(tmp), "2>&1",
  }, " ")
  local status = os.execute(cmd)
  local f = assert(io.open(tmp, "r"), "cannot read diagnostics for " .. path)
  local out = f:read("*a")
  f:close()
  os.remove(tmp)
  return status, out
end

local function parse(out)
  local traces, aborts, benches = 0, {}, {}
  for line in out:gmatch("[^\n]+") do
    if line:match("^%[TRACE +%d") then
      traces = traces + 1
    elseif line:match("^%[TRACE %-%-%-") or line:match("^%[ABORT") then
      aborts[#aborts + 1] = line
    end
    local name, checksum = line:match("^BENCH\t([^\t]+)\t[^\t]+\t(.+)$")
    if name then
      benches[#benches + 1] = { name = name, checksum = checksum }
    end
  end
  return traces, aborts, benches
end

local function list_bench_files()
  local files = {}
  local pipe = io.popen("ls " .. sh_quote(benchdir) .. "/*.lua 2>/dev/null")
  if pipe then
    for path in pipe:lines() do
      files[#files + 1] = path
    end
    pipe:close()
  end
  return files
end

local files = list_bench_files()
h.eq(#files, 6, "bench/ contains the expected six benchmark files")

for _, path in ipairs(files) do
  local base = path:match("([^/\\]+)$") or path
  local spec = FILES[base]
  h.ok(spec ~= nil, base .. ": is a known benchmark file")
  if spec then
    local status, out = run_bench(path)
    local traces, aborts, benches = parse(out)

    h.eq(status, 0, base .. ": every benchmark checksum passed")
    h.ok(traces >= 1, base .. ": recorded at least one JIT trace")
    h.ok(traces <= spec.trace_limit,
      base .. ": trace count " .. traces .. " is within " ..
      spec.trace_limit .. " (no trace churn)")
    h.eq(#benches, spec.benchmarks,
      base .. ": reports every expected benchmark")

    for _, bench in ipairs(benches) do
      h.eq(EXPECTED[bench.name], bench.checksum,
        base .. ": checksum for " .. bench.name)
    end

    local undocumented = 0
    for _, line in ipairs(aborts) do
      if not allowed_abort(line) then
        undocumented = undocumented + 1
      end
    end
    h.eq(undocumented, 0, base .. ": no undocumented abort reasons")
    h.ok(#aborts <= spec.abort_budget,
      base .. ": " .. #aborts .. " aborted recording(s) within budget " ..
      spec.abort_budget)
  end
end

h.done()
