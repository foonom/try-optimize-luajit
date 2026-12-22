-- Regression: the benchmark harness (bench/run_bench.sh) stays usable.
--
-- test_bench_suite.lua gates each bench/*.lua file under `-jv`, but the script
-- that actually produces BENCH_LOG.md entries was untested: its argument
-- handling, its median/checksum report table (the awk pipeline), the per-file
-- `-jv` diagnostics table and `--append` could all break while the suite stays
-- green, silently emptying or corrupting the benchmark log.
--
-- This test runs the real script at the smallest legal sample count (RUNS=1)
-- against one file, so it does not depend on timing:
--
--   * `algorithms.lua` as a positional filter runs exactly that file. Before
--     this filter existed the script accepted extra arguments and silently ran
--     every benchmark, which made single-file iteration (and any test of it)
--     impossible.
--   * the report parses as the documented markdown: the benchmark inventory and
--     pinned checksums of that file, numeric medians, exactly one diagnostics
--     row with at least one trace, and no row for any other bench file,
--   * the abort-reason rows, when any appear, only name the selected file,
--   * `--append FILE` writes exactly the printed report to FILE,
--   * `--baseline FILE` diffs a later run against a recorded report: a
--     re-recorded report passes (within tolerance) and baseline-only
--     benchmarks are ignored, while a slowed benchmark or a changed checksum
--     fails the run without suppressing the report,
--   * an unknown file name and `RUNS=0` both exit non-zero with a diagnostic
--     instead of running the whole suite or dividing by zero.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local root = dir .. "/../../.."
local script = root .. "/bench/run_bench.sh"
local exe = (arg and arg[-1]) or (root .. "/src/luajit")

-- The algorithms checksums, mirrored from test_bench_suite.lua so a workload
-- change has to be a deliberate edit in both gates.
local EXPECTED = {
  ["algorithms/comparator_sort"] = "963484782",
  ["algorithms/fib"] = "25000000",
  ["algorithms/matmul"] = "5212",
  ["algorithms/quicksort"] = "106426113807872",
  ["algorithms/search"] = "59994",
  ["algorithms/sieve"] = "216816",
}

local function sh_quote(s)
  return "'" .. s:gsub("'", "'\\''") .. "'"
end

-- Runs the harness with a fixed interpreter and returns exit status plus the
-- combined stdout/stderr. `args` are passed through verbatim; `env` is an
-- optional list of KEY=VALUE overrides for the harness environment.
local function run(runs, args, env)
  local outfile = os.tmpname()
  local cmd = {
    "env",
    "RUNS=" .. runs,
    "LUAJIT=" .. sh_quote(exe),
  }
  for _, e in ipairs(env or {}) do
    cmd[#cmd + 1] = e
  end
  cmd[#cmd + 1] = sh_quote(script)
  for _, a in ipairs(args) do
    cmd[#cmd + 1] = sh_quote(a)
  end
  cmd[#cmd + 1] = "> " .. sh_quote(outfile) .. " 2>&1"
  local status = os.execute(table.concat(cmd, " "))
  local f = assert(io.open(outfile, "r"), "cannot read harness output")
  local out = f:read("*a")
  f:close()
  os.remove(outfile)
  return status, out
end

local function write_file(path, text)
  local f = assert(io.open(path, "w"), "cannot write " .. path)
  f:write(text)
  f:close()
end

-- Returns the body of the section started by `heading`, up to the next `##`.
local function section(text, heading)
  local start = text:find(heading, 1, true)
  if not start then return nil end
  local newline = text:find("\n", start, true)
  if not newline then return "" end
  local stop = text:find("\n## ", newline + 1, true)
  return text:sub(newline + 1, (stop or (#text + 1)) - 1)
end

-- Parses the benchmark report table into name -> { median, checksum }.
local function benchmarks(body)
  local rows, medians_numeric = {}, true
  for line in body:gmatch("[^\n]+") do
    local name, median, checksum =
      line:match("^|%s*([%w_/]+)%s*|%s*([%d%.]+)%s*|%s*([%d%.]+)%s*|$")
    if name then
      rows[name] = { median = tonumber(median), checksum = checksum }
      if not tonumber(median) or tonumber(median) < 0 then
        medians_numeric = false
      end
    end
  end
  return rows, medians_numeric
end

-- Parses the per-file `-jv` diagnostics table into file -> { traces, aborts }.
local function diagnostics(body)
  local rows = {}
  for line in body:gmatch("[^\n]+") do
    local file, traces, aborts =
      line:match("^|%s*([%w_%.]+%.lua)%s*|%s*(%d+)%s*|%s*(%d+)%s*|$")
    if file then
      rows[file] = { traces = tonumber(traces), aborts = tonumber(aborts) }
    end
  end
  return rows
end

-- Positive run: one filtered file and one appendix.
local appendix = os.tmpname()
local status, out = run("1", { "--append", appendix, "algorithms.lua" })
h.eq(status, 0, "filtered run exits 0")

h.ok(out:find("## Benchmark results", 1, true) ~= nil,
  "report has a benchmark results heading")
h.ok(out:find("Timed runs per benchmark: 1 (median).", 1, true) ~= nil,
  "report records the requested sample count")

local report = section(out, "## Benchmark results") or ""
local rows, medians_numeric = benchmarks(report)
h.eq(medians_numeric, true, "every reported median is numeric and non-negative")

local names = {}
for name in pairs(rows) do names[#names + 1] = name end
table.sort(names)
h.eq(table.concat(names, ","),
  "algorithms/comparator_sort,algorithms/fib,algorithms/matmul," ..
  "algorithms/quicksort,algorithms/search,algorithms/sieve",
  "filtered run reports exactly the selected file's benchmarks")

for name, checksum in pairs(EXPECTED) do
  h.eq(rows[name] and rows[name].checksum, checksum,
    "checksum for " .. name)
end

h.ok(out:find("numeric/", 1, true) == nil and out:find("string/", 1, true) == nil,
  "filtered run does not report other bench files")

local diag = diagnostics(section(out, "### JIT trace diagnostics") or "")
local diag_names = {}
for file in pairs(diag) do diag_names[#diag_names + 1] = file end
table.sort(diag_names)
h.eq(table.concat(diag_names, ","), "algorithms.lua",
  "diagnostics cover exactly the selected file")
h.eq(diag["algorithms.lua"] and diag["algorithms.lua"].traces >= 1, true,
  "diagnostics recorded at least one trace")
-- The Lua-comparator table.sort helper can start a builtin:sort_lua trace
-- that hits a retried "guard would always fail" abort before the retry
-- records. Depending on the hotcount schedule, the algorithms.lua:28 return
-- trace can also record first, after which the builtin:sort_lua side trace
-- retries "loop unroll limit reached at builtin:sort_lua" before falling back
-- to the interpreter. Both shapes are fully retried (test_bench_suite gates on
-- unretried aborts, not raw ones). Accept zero aborts or one of those known
-- shapes, and require the report's reason rows to match the diagnostics count.
local alg_aborts = diag["algorithms.lua"] and diag["algorithms.lua"].aborts
local reasons = section(out, "### Abort reasons") or ""
local stray_reasons = 0
local guard_reasons = 0
local unroll_reasons = 0
local reported_aborts = 0
for line in reasons:gmatch("[^\n]+") do
  local file, count, reason =
    line:match("^|%s*([%w_%.]+%.lua)%s*|%s*(%d+)%s*|%s*(.-)%s*|$")
  if file then
    count = tonumber(count)
    reported_aborts = reported_aborts + count
    if file ~= "algorithms.lua" then
      stray_reasons = stray_reasons + 1
    elseif reason == "guard would always fail" then
      guard_reasons = guard_reasons + count
    elseif reason == "loop unroll limit reached at builtin:sort_lua" then
      unroll_reasons = unroll_reasons + count
    end
  end
end
h.eq(stray_reasons, 0, "abort reasons only name the selected file")
h.eq(reported_aborts, alg_aborts,
  "abort reason counts match the diagnostics abort count")
local known_shape =
  (alg_aborts == 0 and guard_reasons == 0 and unroll_reasons == 0) or
  (alg_aborts == 1 and guard_reasons == 1 and unroll_reasons == 0) or
  (guard_reasons == 1 and unroll_reasons > 0 and
   alg_aborts == guard_reasons + unroll_reasons)
h.ok(known_shape,
  "diagnostics recorded only a known benign retried abort shape")

-- The appendix must be byte-identical to the printed report.
local printed = out:gsub("run_bench%.sh: appended report to [^\n]*\n$", "")
local f = assert(io.open(appendix, "r"), "cannot read appended report")
local appended = f:read("*a")
f:close()
os.remove(appendix)
h.eq(appended, "\n" .. printed, "--append writes exactly the printed report")

-- Baseline comparison mode: a recorded report (the one just printed) gates a
-- later run. The 100% tolerance keeps this deterministic on a shared machine;
-- the extra baseline-only row proves filtered runs ignore unmeasured files.
local baseline_ok = os.tmpname()
write_file(baseline_ok, printed .. "\n| numeric/int_sum | 1.000 | 0 |\n")
local bstatus, bout = run("1", { "--baseline", baseline_ok, "algorithms.lua" },
  { "BASELINE_TOLERANCE=100" })
os.remove(baseline_ok)
h.eq(bstatus, 0, "baseline comparison passes within tolerance")
h.ok(bout:find("### Baseline comparison", 1, true) ~= nil,
  "baseline comparison section is reported")
h.ok(bout:find("Baseline comparison passed.", 1, true) ~= nil,
  "baseline comparison summary reports success")
h.ok(bout:find("Baseline-only benchmarks (not measured in this run): numeric/int_sum",
  1, true) ~= nil, "baseline-only benchmarks are listed, not failed")
h.ok(bout:match("| algorithms/fib | %d+%.%d+ | %d+%.%d+ | %+?%-?%d+%.%d%% | 25000000 | ok |")
  ~= nil, "comparison table pairs baseline and current medians with a verdict")

-- The 100% tolerance above would hide everything, so a tighter default run
-- must fail on a measured slowdown and on a changed checksum, while still
-- printing (and appending) the full report.
local baseline_bad = os.tmpname()
local slowed, nslow = printed:gsub("(| algorithms/fib | )%d+%.%d+", "%10.001")
h.eq(nslow, 1, "test baseline slowed exactly one benchmark")
local changed, nchange =
  slowed:gsub("(| algorithms/matmul | %d+%.%d+ | )%d+", "%1999", 1)
h.eq(nchange, 1, "test baseline changed exactly one checksum")
write_file(baseline_bad, changed)
local bad_status, bad_bout = run("1", { "--baseline", baseline_bad, "algorithms.lua" })
os.remove(baseline_bad)
h.ok(bad_status ~= 0, "baseline regression exits non-zero")
h.ok(bad_bout:find("REGRESSION", 1, true) ~= nil,
  "slowed benchmark is reported as a regression")
h.ok(bad_bout:find("CHECKSUM 999 -> 5212", 1, true) ~= nil,
  "changed checksum is reported")
h.ok(bad_bout:find("Baseline comparison FAILED", 1, true) ~= nil,
  "failed comparison summary names the failure")
h.ok(bad_bout:find("## Benchmark results", 1, true) ~= nil,
  "report is still printed when the comparison fails")
h.ok(bad_bout:find("run_bench.sh: baseline comparison failed", 1, true) ~= nil,
  "failed comparison is announced on stderr")

-- A missing or row-less baseline must fail before any timing run rather than
-- comparing against nothing.
local empty_baseline = os.tmpname()
write_file(empty_baseline, "no benchmark table here\n")
local empty_status, empty_out = run("1", { "--baseline", empty_baseline, "algorithms.lua" })
os.remove(empty_baseline)
h.ok(empty_status ~= 0, "row-less baseline exits non-zero")
h.ok(empty_out:find("no benchmark rows in baseline report", 1, true) ~= nil,
  "row-less baseline is explained")

local missing_status, missing_out =
  run("1", { "--baseline", root .. "/bench/does_not_exist.md", "algorithms.lua" })
h.ok(missing_status ~= 0, "missing baseline file exits non-zero")
h.ok(missing_out:find("cannot read baseline report", 1, true) ~= nil,
  "missing baseline file is explained")

local tol_status, tol_out = run("1", { "algorithms.lua" },
  { "BASELINE_TOLERANCE=0" })
h.ok(tol_status ~= 0, "zero tolerance is rejected")
h.ok(tol_out:find("BASELINE_TOLERANCE must be a positive number", 1, true) ~= nil,
  "invalid tolerance is explained")

-- The jit.* diagnostic modules are generated per build and vmdef.lua asserts
-- the version of the interpreter that generated it. An overridden LUAJIT must
-- therefore be diagnosed with the jit/ directory next to it; before this was
-- pinned, the script always loaded this tree's modules and an external build
-- failed with "LuaJIT core/library version mismatch" (or, if the versions
-- happened to match, silently dumped this tree's bytecode names).
local cwd
do
  local pipe = assert(io.popen("pwd"), "cannot determine working directory")
  cwd = pipe:read("*l")
  pipe:close()
end

local function absolute(path)
  if path:sub(1, 1) == "/" then return path end
  return cwd .. "/" .. (path:gsub("^%./", ""))
end

local override_base = os.tmpname()
os.remove(override_base)
assert(os.execute("mkdir -p " .. sh_quote(override_base)) == 0,
  "cannot create temp dir")

-- A binary in a directory without jit/ keeps working: the script falls back to
-- this tree's modules (the historical behaviour).
local plain_dir = override_base .. "/plain"
assert(os.execute("mkdir -p " .. sh_quote(plain_dir)) == 0,
  "cannot create fixture dir")
assert(os.execute("ln -s " .. sh_quote(absolute(exe)) .. " " ..
  sh_quote(plain_dir .. "/luajit")) == 0, "cannot link the interpreter")
local plain_status, plain_out = run("1", { "algorithms.lua" },
  { "LUAJIT=" .. plain_dir .. "/luajit" })
h.eq(plain_status, 0, "a sibling-less binary falls back to this tree's jit modules")
h.ok(plain_out:find("| algorithms/fib |", 1, true) ~= nil,
  "fallback run still reports benchmark rows")

-- A sibling jit/ directory is authoritative: with a vmdef.lua that raises,
-- `-jv` cannot run. If the script ignored the override's directory and reached
-- for this tree's modules, the run would succeed instead.
local broken_dir = override_base .. "/broken"
assert(os.execute("mkdir -p " .. sh_quote(broken_dir .. "/jit")) == 0,
  "cannot create fixture jit dir")
assert(os.execute("cp -r " .. sh_quote(root .. "/src/jit/.") .. " " ..
  sh_quote(broken_dir .. "/jit")) == 0, "cannot populate the fixture jit dir")
write_file(broken_dir .. "/jit/vmdef.lua",
  'error("bench harness fixture jit used")\n')
assert(os.execute("ln -s " .. sh_quote(absolute(exe)) .. " " ..
  sh_quote(broken_dir .. "/luajit")) == 0, "cannot link the interpreter")
local broken_status, broken_out = run("1", { "algorithms.lua" },
  { "LUAJIT=" .. broken_dir .. "/luajit" })
h.ok(broken_status ~= 0,
  "the overridden binary's own jit modules are used, not this tree's")
h.ok(broken_out:find("not executable", 1, true) == nil,
  "the override fixture itself is executable")
h.ok(broken_out:find("## Benchmark results", 1, true) == nil,
  "a failed -jv run reports no benchmark table")
os.execute("rm -rf " .. sh_quote(override_base))

-- Negative runs: a misspelled filter must fail loudly and list the choices,
-- and an invalid RUNS must not reach the timing loop.
local bad_status, bad_out = run("1", { "does_not_exist.lua" })
h.ok(bad_status ~= 0, "an unknown benchmark file exits non-zero")
h.ok(bad_out:find("no such benchmark file: does_not_exist.lua", 1, true) ~= nil,
  "unknown benchmark file is named in the diagnostic")
h.ok(bad_out:find("algorithms.lua", 1, true) ~= nil,
  "unknown benchmark file diagnostic lists the available files")

local runs_status, runs_out = run("0", { "algorithms.lua" })
h.ok(runs_status ~= 0, "RUNS=0 exits non-zero")
h.ok(runs_out:find("RUNS must be a positive integer", 1, true) ~= nil,
  "invalid RUNS is explained")

h.done()
