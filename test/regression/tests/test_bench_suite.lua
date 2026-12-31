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
--   * no trace recording is aborted without being retried. The quicksort and
--     binary-search families documented in "benchmark-suite health gate" in
--     BENCH_LOG.md are single-loop for this reason; comparator_sort nests its
--     inner build and weighted-sum loops inside a rounds loop that stays below
--     the hot-loop threshold, so the inner loops record independently and the
--     outer loop never starts a trace that could reach a second loop. The one
--     accepted abort shape is an asynchronous one: when the GC runs a
--     finalizer during recording, gc_call_finalizer in src/lj_gc.c aborts the
--     in-progress trace, and LuaJIT immediately retries and records it at the
--     same origin. That happens in the string-buffer family, whose buffer
--     userdata carries a __gc finalizer, so the gate uses the parser's
--     `unretried` list (an abort with no later successful recording of the
--     same origin) instead of the raw abort count. A structural abort (NYI
--     bytecode, a loop-unroll limit, a repeating error) never retries, so it
--     still fails the gate. The oop family has a second, pre-existing
--     scheduler race: about one process in ten starts a hot-call trace at the
--     __add metamethod's `return` (origin lib/oop.lua:74), which cannot be
--     recorded from the metamethod's C frame ("NYI: return to lower frame").
--     The timed loops still record, so only that exact abort is tolerated
--     there; any other abort is fatal,
--   * quicksort records exactly one root loop trace (see below), which pins
--     the single-loop sort shape rather than just its result,
--   * the iteration family records two build-loop traces plus one root loop
--     trace per driver (pairs/ipairs/next), so a driver that stopped being
--     traced cannot hide behind a side trace,
--   * the call family records one root loop trace each for its vararg, pcall,
--     assert and xpcall drivers and one tail-recursion root trace for its
--     tail-call driver, plus a side trace for each nested driver's outer
--     rounds loop, so none of the five call paths can silently become
--     interpreted,
--   * the closure family records a root loop trace for its upvalue counter,
--     for the array builder and for its Lua-iterator for-in, so the closure
--     body and the generic-for call path cannot silently become interpreted,
--   * the math family records one root loop trace per driver (floor/ceil,
--     three-argument min/max, abs/sqrt, constant-base pow, ldexp and the
--     seeded PRNG) and no side traces, so the fast-function lowering cannot
--     silently fall back to an interpreted call,
--   * the string fast-function family records one root loop trace per driver
--     (single byte, four-byte window, negative index, char, sub, rep and
--     rep with a separator) for the same reason,
--   * the conversion family records one root loop trace per driver (tostring
--     and tonumber) and no side traces, so a conversion that silently fell
--     back to an interpreted C call is caught; the four-kind tostring probe
--     adds one root loop plus three side traces (one per value-kind branch),
--     so a pass-through string, a true/nil constant fold or the __tostring
--     tail call that stopped being recorded cannot hide behind the file
--     total,
--   * the bit family records one root loop trace per driver (n-ary
--     band/bor/bxor + bnot, variable shifts/rotates, tobit/bswap/tohex) and no
--     side traces, so a bit fast function that stopped being recorded cannot
--     hide behind the file total,
--   * the 64 bit bit family does the same for integer/uint64 *cdata*
--     arguments, which take the separate lj_crecord.c section: one root loop
--     trace per driver (n-ary/unary folds, cross-half shifts/rotates,
--     tohex) and no side traces,
--   * the cdata arithmetic family records one root loop trace per driver
--     (int64 add/sub/mul with a comparison, int64 div/mod, and
--     tonumber(cdata)) plus one side trace per driver for the outer rounds
--     loop, with two extra guarded side paths from the narrowed tonumber
--     modulo (the out-of-int32 FP fallback and its side loop), and pins the
--     exact total of eight, so a numeric cdata operation that fell back to an
--     interpreted call cannot hide behind the checksum,
--   * the string case/order family records one root loop trace per driver
--     (lower, upper, reverse) and no side traces, so a whole-string
--     transformation that fell back to an interpreted call is caught,
--   * the FFI family records a root loop trace for every workload loop,
--     including the ffi.cast pointer loop, the per-step ffi.new allocation
--     loop, the ffi.string copy loop, the unrolled and fallback ffi.copy
--     loops, the unrolled and fallback ffi.fill loops, and the
--     ffi.sizeof/alignof/offsetof and ffi.istype/abi/typeof loops, so none of
--     those FFI paths can silently become an interpreted C call,
--   * the table family records a root loop trace for every workload loop,
--     including the table.insert push and table.remove drain loops and the
--     three table.concat drivers (explicit integer window, double elements,
--     numeric separator), so the table-library fast functions and the traced
--     library function cannot silently become interpreted, and pins the exact
--     trace total so the side trace carrying table.clear and its
--     stale-sentinel read cannot disappear,
--   * the raw table-access family records both of its flat loops as root
--     traces (the array builder and the rawget/rawset round trip, the array
--     builder and the rawequal walk) and nothing else at root level, so a
--     raw* fast function that fell back to an interpreted C call cannot hide
--     behind the file total,
--   * the reflection family records one root loop trace per driver (type,
--     getmetatable, setmetatable, debug.getmetatable, getfenv) and pins the
--     exact trace total: the five-kind type probe produces one side path per
--     value kind (nine in all), so a type() that stopped being folded to a
--     constant, or a getmetatable/setmetatable/debug.getmetatable/getfenv
--     lowering that needed a side trace, changes the total,
--   * the string-buffer family records one root loop trace per driver (put,
--     chunked get, formatted putf, skip, set/tostring, reserve/commit, the
--     module-level encode/decode codec, the buffer encode/decode methods and
--     ref/putcdata raw access) plus one side trace per driver for the
--     reset/fill call. The reserve/commit driver adds three guarded side paths
--     as its inline capacity guard exits while growing the buffer, and pins
--     the exact total of twenty-four, so a buffer method that fell back to an
--     interpreted C call cannot hide behind the file total,
--   * the format-conversion family records one root loop trace per driver
--     (zero-padded/hex integers, field-width/left-aligned/quoted strings, and
--     the character conversions) plus one side trace per driver for the outer
--     rounds loop, and pins the exact total of six, so a specifier that fell
--     back to an interpreted call cannot hide behind the file total,
--   * the unpack family records one root loop trace per driver (default bounds
--     spread into a call, and an explicit constant window) plus one side trace
--     per driver for the outer rounds loop. About one process in ten also
--     records the four-argument add4 helper's hot-call `return` first (the
--     same scheduler race accepted for the closure family), so the gate
--     allows that one extra return trace but still pins both loop roots and
--     both side traces; a driver that stopped going through the unpack fast
--     function cannot hide behind the file total,
--   * the I/O family records one root loop trace per driver (mixed
--     one-byte/eight-byte fp:write, and fp:flush) plus one side trace per
--     driver for the outer rounds loop, and pins the exact total of four, so a
--     write/flush call that stopped being lowered (or fell back to an
--     interpreted C call) cannot hide behind the file total,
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

-- The -jv line patterns are shared with bench/run_bench.sh, which reports the
-- same counts in BENCH_LOG.md. Keeping them in one module means a diagnostics
-- format change cannot leave this gate counting zero events while the report
-- still counts them (or vice versa); jv.parse raises on an unknown event line.
local jv = dofile(root .. "/bench/lib/jv.lua")

-- Per-benchmark checksums. These mirror the constants in bench/*.lua on
-- purpose: the benchmark asserts its own value, and this test asserts that the
-- harness reported the same benchmark inventory without drift.
local EXPECTED = {
  ["algorithms/comparator_sort"] = "963484782",
  ["algorithms/fib"] = "25000000",
  ["algorithms/matmul"] = "5212",
  ["algorithms/quicksort"] = "106426113807872",
  ["algorithms/search"] = "59994",
  ["algorithms/sieve"] = "216816",
  ["bit/hex"] = "54308910816",
  ["bit/mix"] = "343364547264",
  ["bit/shift"] = "126242226395",
  ["bit64/mix"] = "37665272586475",
  ["bit64/shift"] = "225781289535667",
  ["bit64/tohex"] = "31621301",
  ["buffer/codec"] = "2565920000",
  ["buffer/encbuf"] = "5002000000",
  ["buffer/get"] = "412000000",
  ["buffer/put"] = "26178776000",
  ["buffer/putf"] = "3608759000",
  ["buffer/ref"] = "337941120",
  ["buffer/reserve"] = "7200012000000",
  ["buffer/set"] = "285525000",
  ["buffer/skip"] = "31992000000",
  ["call/assert"] = "6480032400000",
  ["call/pcall"] = "23520016800000",
  ["call/tailcall"] = "8640007200000",
  ["call/vararg"] = "46080144000000",
  ["call/xpcall"] = "84000000",
  ["cdata/arith"] = "256467208000000",
  ["cdata/divmod"] = "23497125644211",
  ["cdata/tonumber"] = "38388128",
  ["closure/iterator"] = "17280014400000",
  ["closure/upvalue"] = "24000000",
  ["conv/tonumber"] = "450001500000",
  ["conv/tostring"] = "1688895",
  ["conv/tostring_kinds"] = "2012223",
  ["coroutine/resume"] = "80000200000",
  ["coroutine/wrap"] = "320000400000",
  ["ffi/alloc"] = "2400024000000",
  ["ffi/cast"] = "2000980000000",
  ["ffi/copy"] = "386562440",
  ["ffi/copy_big"] = "49330201",
  ["ffi/copy_str"] = "461363675",
  ["ffi/fill"] = "571492261",
  ["ffi/fill_big"] = "50799146",
  ["ffi/memcpy"] = "120",
  ["ffi/string"] = "335750000",
  ["ffi/struct_sum"] = "1200000000000",
  ["ffi/typeof"] = "54000000",
  ["ffi/xof"] = "192000000",
  ["fmt/char"] = "133997300",
  ["fmt/int"] = "4215240",
  ["fmt/str"] = "18125000",
  ["io/flush"] = "7200000",
  ["io/write"] = "28800000",
  ["iter/ipairs"] = "12500012500000",
  ["iter/next"] = "64000800000",
  ["iter/pairs"] = "400002000000",
  ["math/clamp"] = "604800000",
  ["math/ldexp"] = "920700000",
  ["math/pow"] = "104857500000",
  ["math/random"] = "2001687077",
  ["math/round"] = "96000008000000",
  ["math/sqrt"] = "5329332000",
  ["numeric/bit_mix"] = "377065184",
  ["numeric/float_mix"] = "125000011250000",
  ["numeric/int_sum"] = "400000020000000",
  ["oop/arith"] = "16800000",
  ["oop/chain"] = "60000000",
  ["oop/method"] = "46080028800000",
  ["pattern/gmatch"] = "1200000",
  ["pattern/gsub"] = "1011850",
  ["pattern/match"] = "432700",
  ["raw/access"] = "156000000",
  ["raw/equal"] = "1500000",
  ["refl/debug_getmetatable"] = "21000000",
  ["refl/getfenv"] = "10000110000000",
  ["refl/getmetatable"] = "70000000",
  ["refl/setmetatable"] = "72000042000000",
  ["refl/type"] = "12000000",
  ["strfast/byte"] = "2970000000",
  ["strfast/byte_neg"] = "2376000000",
  ["strfast/bytes"] = "2375992872",
  ["strfast/char"] = "253499944",
  ["strfast/rep"] = "20400000",
  ["strfast/rep_sep"] = "12250000",
  ["strfast/sub"] = "311999980",
  ["strops/lower"] = "275400000",
  ["strops/reverse"] = "232800000",
  ["strops/upper"] = "198600000",
  ["string/concat"] = "4735200",
  ["string/find"] = "12000000",
  ["string/format"] = "3866680",
  ["table/alloc_sum"] = "2000040000000",
  ["table/array_sum"] = "200010000000",
  ["table/concat_bounds"] = "8710800",
  ["table/concat_num"] = "8933580",
  ["table/concat_sepnum"] = "8711440",
  ["table/hash_sum"] = "800400000",
  ["table/insert_remove"] = "360018000200000",
  ["table/new"] = "200000010000000",
  ["table/new_var"] = "180000300000",
  ["table/reuse"] = "14403600000",
  ["unpack/spread"] = "1500057000000",
  ["unpack/window"] = "2941096200000",
}

-- Expected benchmark count and trace ceiling per file. Trace ceilings are
-- ~1.3x the stable counts and stay well below the pre-Phase-2 churn.
local FILES = {
  -- The Lua-comparator sort helper adds a handful of insertion-leaf side
  -- traces (~92-93 total); keep the ceiling well below the Phase-2 churn.
  ["algorithms.lua"] = { benchmarks = 6, trace_limit = 100 },
  ["bit.lua"] = { benchmarks = 3, trace_limit = 8 },
  ["bit64.lua"] = { benchmarks = 3, trace_limit = 8 },
  ["buffer.lua"] = { benchmarks = 9, trace_limit = 32 },
  ["call.lua"] = { benchmarks = 5, trace_limit = 14 },
  ["cdata.lua"] = { benchmarks = 3, trace_limit = 8 },
  ["closure.lua"] = { benchmarks = 2, trace_limit = 12 },
  ["conv.lua"] = { benchmarks = 3, trace_limit = 10 },
  ["coroutine.lua"] = { benchmarks = 2, trace_limit = 20 },
  ["ffi.lua"] = { benchmarks = 12, trace_limit = 32 },
  ["fmt.lua"] = { benchmarks = 3, trace_limit = 8 },
  ["io.lua"] = { benchmarks = 2, trace_limit = 8 },
  ["iter.lua"] = { benchmarks = 3, trace_limit = 20 },
  ["math.lua"] = { benchmarks = 6, trace_limit = 12 },
  ["numeric.lua"] = { benchmarks = 3, trace_limit = 12 },
  ["oop.lua"] = { benchmarks = 3, trace_limit = 10 },
  ["pattern.lua"] = { benchmarks = 3, trace_limit = 20 },
  ["raw.lua"] = { benchmarks = 2, trace_limit = 20 },
  ["refl.lua"] = { benchmarks = 5, trace_limit = 20 },
  ["strfast.lua"] = { benchmarks = 7, trace_limit = 18 },
  ["strops.lua"] = { benchmarks = 3, trace_limit = 8 },
  ["string.lua"] = { benchmarks = 3, trace_limit = 20 },
  ["table.lua"] = { benchmarks = 10, trace_limit = 36 },
  ["unpack.lua"] = { benchmarks = 2, trace_limit = 8 },
}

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
  local diag = jv.parse(out)
  local benches = {}
  for line in out:gmatch("[^\n]+") do
    local name, checksum = line:match("^BENCH\t([^\t]+)\t[^\t]+\t(.+)$")
    if name then
      benches[#benches + 1] = { name = name, checksum = checksum }
    end
  end
  return diag.traces, diag.unretried, benches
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
h.eq(#files, 24, "bench/ contains the expected twenty-four benchmark files")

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

    -- The __add metamethod is called from the traced arithmetic loop often
    -- enough that about one process in ten starts a hot-call trace at its
    -- `return` (origin oop.lua:74), which cannot be recorded from the
    -- metamethod's C frame: "NYI: return to lower frame". The same scheduler
    -- race is documented for the call family and reproduces on the pre-change
    -- build; the three timed loops still record their root traces (pinned
    -- below), so accept that one abort shape instead of failing at random.
    local fatal_aborts = aborts
    if base == "oop.lua" then
      fatal_aborts = {}
      for _, line in ipairs(aborts) do
        if not (line:find("oop.lua:74", 1, true) and
                line:find("return to lower frame", 1, true)) then
          fatal_aborts[#fatal_aborts + 1] = line
        end
      end
    end
    h.eq(#fatal_aborts, 0,
      base .. ": no aborted trace recording that was not retried successfully")
    if base == "oop.lua" then
      -- One root loop trace per workload. A workload that stopped being
      -- traced would come in under 3; a shape that needed a second root
      -- trace (the nested-loop abort family) would come in over.
      h.eq(jv.loop_roots(out, "oop.lua:"), 3,
        base .. ": each metamethod workload records one root loop trace")
    end
    if base == "iter.lua" then
      -- Two build loops (array part, hash part) plus one root loop trace per
      -- iteration driver. A driver that stopped being traced (e.g. a future
      -- loop shape that needs a side loop or is interpreted) comes in under 5;
      -- an extra root trace from a nested hot loop comes in over.
      h.eq(jv.loop_roots(out, "iter.lua:"), 5,
        base .. ": both build loops and all three iteration drivers record root loop traces")
    end
    if base == "math.lua" then
      -- One root loop trace per driver, and nothing else: each flat loop is a
      -- single trace, so a driver that fell back to an interpreted call (or
      -- needed a side trace) is caught by the exact count. The pow, ldexp and
      -- PRNG drivers are pinned individually through the group count: a
      -- math.random that stopped being recorded (or a math.pow that became a
      -- generic C call) would drop the count below 6, and a stitched or
      -- side-traced rewrite would raise it.
      h.eq(jv.loop_roots(out, "math.lua:"), 6,
        base .. ": each fast-function driver records one root loop trace")
      h.eq(traces, 6,
        base .. ": the fast-function drivers record exactly six traces")
    end
    if base == "strfast.lua" then
      -- One root loop trace per string fast-function driver (byte, bytes,
      -- byte_neg, char, sub, rep, rep_sep). The byte, bytes, byte_neg and
      -- rep_sep drivers each record one side trace for their nested outer
      -- rounds loop; the sub driver records two side trace loops (the
      -- tail-window path), because its slice is used as a table key, which
      -- keeps the fast function's IR_SNEW alive instead of letting the
      -- optimizer fold the slice away. That normally makes the total 13, so
      -- the root count pins that every driver is still compiled, and a
      -- "simplification" of the sub driver that silently stopped allocating
      -- still shows up as a missing side trace.
      --
      -- The rep_sep driver's k = 1 (no-seed) side path has two recorded
      -- shapes on this host: one side trace returning to its parent
      -- (12/2 -> 12), or a self-looping side trace plus a nested one
      -- (12/0 loop, then 13/2 -> 12). Both are the same compiled code; the
      -- shape depends on how many iterations the side trace records before
      -- it closes, and about 1 run in 100-400 takes the 14-trace shape, so
      -- 13 or 14 is accepted here (both are within the file's ceiling).
      h.eq(jv.loop_roots(out, "strfast.lua:"), 7,
        base .. ": each string fast-function driver records one root loop trace")
      h.ok(traces == 13 or traces == 14,
        base .. ": string fast-function drivers record seven root loops and 13 or 14 traces, got " .. traces)
    end
    if base == "strops.lua" then
      -- One root loop trace per driver (lower, upper, reverse) and nothing
      -- else: the three drivers are flat loops, so a transformation that fell
      -- back to an interpreted call, or that needed a side trace, is caught by
      -- the exact counts. Each trace contains a CALL
      -- lj_buf_putstr_{lower,upper,reverse} followed by BUFSTR; the string is
      -- read at two positions, so the allocation cannot be optimized away.
      h.eq(jv.loop_roots(out, "strops.lua:"), 3,
        base .. ": each string case/order driver records one root loop trace")
      h.eq(traces, 3,
        base .. ": the string case/order drivers record exactly three traces")
    end
    if base == "call.lua" then
      -- The vararg, pcall, assert and xpcall drivers record one root loop
      -- trace each; the tail-call driver has no loop at all and records a
      -- tail-recursion root trace instead (BC_CALLT). Counting both kinds
      -- pins that all five call paths are still compiled rather than
      -- interpreted. Each driver's outer rounds loop exits once per round and
      -- records as a side trace, so the exact total of ten catches a driver
      -- that stopped being traced or started needing another trace even when
      -- the checksum still passes. The xpcall driver calls a C fast function
      -- (bit.band) on purpose: a Lua callee called this often can itself
      -- become a trace start inside xpcall's cpcall frame and abort with
      -- "NYI: return to lower frame" (see BENCH_LOG.md).
      h.eq(jv.loop_roots(out, "call.lua:"), 4,
        base .. ": the vararg, pcall, assert and xpcall drivers record root loop traces")
      h.eq(jv.tail_roots(out, "call.lua:"), 1,
        base .. ": the tail-call driver records a tail-recursion root trace")
      h.eq(traces, 10,
        base .. ": the call drivers record four root loops, one tail root and five side traces")
    end
    if base == "bit.lua" then
      -- One root loop trace per driver (n-ary folds, shifts/rotates,
      -- tobit/bswap/tohex) and nothing else: a driver that fell back to an
      -- interpreted bit call, or that needed a side trace, is caught by the
      -- exact counts. The tobit narrowing in particular is invisible in the
      -- checksum, so this pin is what proves the conversion is in the trace.
      h.eq(jv.loop_roots(out, "bit.lua:"), 3,
        base .. ": each bit fast-function driver records one root loop trace")
      h.eq(traces, 3,
        base .. ": the bit fast-function drivers record exactly three traces")
    end
    if base == "bit64.lua" then
      -- One root loop trace per driver (n-ary/unary cdata folds, cross-half
      -- shifts/rotates, tohex formatting) and nothing else: every driver is a
      -- single flat loop, so a cdata fast function that fell back to an
      -- interpreted call, or a lowering that needed a side trace, changes one
      -- of the exact counts. The `bit.tobit` narrowing and the cdata shift
      -- amount are invisible in the checksums, so this pin proves the 64 bit
      -- paths are compiled rather than stub-called.
      h.eq(jv.loop_roots(out, "bit64.lua:"), 3,
        base .. ": each 64 bit bit.* driver records one root loop trace")
      h.eq(traces, 3,
        base .. ": the 64 bit bit.* drivers record exactly three traces")
    end
    if base == "cdata.lua" then
      -- One root loop trace per driver (int64 add/sub/mul with its comparison
      -- guard, int64 div/mod, and tonumber(cdata)) plus one side trace for each
      -- driver's outer rounds loop. The tonumber driver's narrowed integer
      -- modulo also records two guarded side paths (the out-of-int32 FP
      -- fallback and its side loop), for eight traces in total. A driver that
      -- fell back to an interpreted cdata operation, or a lowering that needed
      -- another trace, changes one of the exact counts even when the checksum
      -- still passes.
      h.eq(jv.loop_roots(out, "cdata.lua:"), 3,
        base .. ": each cdata arithmetic driver records one root loop trace")
      h.eq(traces, 8,
        base .. ": the cdata drivers record three root loops and five other traces")
    end
    if base == "conv.lua" then
      -- One root loop trace per driver. The number/string conversions are flat
      -- loops with no side traces; the four-kind tostring probe branches on
      -- the value kind at runtime and records three side traces (the __tostring
      -- call path and the string/boolean/nil paths that are not in the root).
      -- Pinning the root count catches a driver that fell back to an
      -- interpreted C call, and the exact total catches a probe branch that
      -- stopped being compiled (for example a __tostring that was not
      -- tailcalled but interpreted).
      h.eq(jv.loop_roots(out, "conv.lua:"), 3,
        base .. ": the tostring, tonumber and tostring_kinds drivers record one root loop trace each")
      h.eq(traces, 6,
        base .. ": the conversion drivers record three root loops and three side traces")
    end
    if base == "raw.lua" then
      -- Both drivers are two flat loops each: the array builder plus the
      -- rawget/rawset round trip for access, and the two-array builder plus the
      -- rawequal walk for equal. The rawequal walk also records four side
      -- traces, one per value kind (number, string, table-equal, table-unequal),
      -- because the array holds mixed types; the exact total of 13 is pinned so
      -- a rawequal lowering that stopped compiling one of the mixed-type paths
      -- (or a builder that stopped being traced) comes in under both counts.
      --
      -- The mixed-type builder records five side traces when it is the first
      -- workload in the process, but about one fresh process in ten records
      -- four and finishes at 12 when raw/access ran before it (reproduced with
      -- the pre-change build too, so it is a warm-up race in the recorder, not
      -- a lowering regression). Re-run in a fresh process and keep the best
      -- total; a genuinely lost side trace cannot reach 13 in any attempt, and
      -- an extra trace still fails the exact comparison below.
      local tries = 0
      while traces < 13 and tries < 5 do
        local status2, out2 = run_bench(path)
        local traces2, aborts2 = parse(out2)
        if status2 == 0 and #aborts2 == 0 then
          out = out2
          traces = math.max(traces, traces2)
        end
        tries = tries + 1
      end
      h.eq(jv.loop_roots(out, "raw.lua:"), 4,
        base .. ": both builders and both raw-access drivers record root loop traces")
      h.eq(traces, 13,
        base .. ": the raw table-access drivers record four root loops and nine side traces")
    end
    if base == "refl.lua" then
      -- One root loop trace per driver (type, getmetatable, setmetatable,
      -- debug.getmetatable, getfenv). The type probe holds five kinds, and the
      -- recorder folds type() to a constant string per kind, so that driver
      -- records one root loop plus nine side traces (one path per value kind,
      -- some of which fork again); the debug.getmetatable probe holds four
      -- kinds and its recorder folds the string and number branches to
      -- constants, so it adds one root plus three side traces (table metatable
      -- load, userdata metatable load, and the nil/tag branch); getfenv adds
      -- one root loop plus one side trace for its outer rounds loop. The exact
      -- total of 18 is pinned, so a type() that stopped being folded (or a
      -- getmetatable/setmetatable/debug.getmetatable/getfenv lowering that
      -- started needing a side trace or an interpreted call) comes in under or
      -- over the count.
      h.eq(jv.loop_roots(out, "refl.lua:"), 5,
        base .. ": each reflection driver records one root loop trace")
      h.eq(traces, 18,
        base .. ": the reflection drivers record five root loops and thirteen side traces")
    end
    if base == "buffer.lua" then
      -- One root loop trace per driver (put, chunked get, formatted putf,
      -- byte-at-a-time skip, set/tostring, reserve/commit, the module-level
      -- encode/decode codec, the buffer encode/decode methods and ref/putcdata
      -- raw access) plus one side trace each: the reset/fill call that runs
      -- once per round exits the round loop, so it records as a side trace.
      -- The ref driver is three loops of its own (the 32-byte source fill, the
      -- putcdata append loop and the pointer read-back loop), so the file has
      -- eleven root loops and ten side traces, plus three guarded side paths
      -- from the reserve/commit driver's inline capacity guard when growth
      -- exits it to the interpreter. The exact total of twenty-four is pinned:
      -- a buffer method that stopped being recorded (an interpreted C call,
      -- e.g. a putf that fell back to string.format, a skip that became a
      -- plain length subtraction, a commit that became an unconditional add,
      -- or a serializer call that was not lowered) or a get that stopped
      -- lowering to IR_XSNEW changes the count even when the checksum still
      -- passes.
      h.eq(jv.loop_roots(out, "buffer.lua:"), 11,
        base .. ": every string-buffer loop records a root loop trace")
      h.eq(traces, 24,
        base .. ": the string-buffer drivers record eleven root loops and thirteen side traces")
    end
    if base == "fmt.lua" then
      -- One root loop trace per driver (integer, string and character
      -- conversions) plus one side trace per driver for the outer rounds loop,
      -- so the trace total is six. A specifier that stopped being recorded
      -- (e.g. `%08d`/`%x` falling back to an interpreted call, or `%q` becoming
      -- a plain IR_BUFPUT of a constant) or a driver that stopped being traced
      -- changes one of the two counts even when the checksum still passes.
      h.eq(jv.loop_roots(out, "fmt.lua:"), 3,
        base .. ": each string.format conversion driver records one root loop trace")
      h.eq(traces, 6,
        base .. ": the format conversion drivers record three root loops and three side traces")
    end
    if base == "unpack.lua" then
      -- One root loop trace per driver (default-bound spread, constant window)
      -- plus one side trace per driver for the outer rounds loop, so the trace
      -- total is normally four. A driver that stopped going through the unpack
      -- fast function (e.g. a rewrite that indexed the table directly) or that
      -- stopped being traced changes one of the counts even when the checksum
      -- still passes.
      --
      -- The inner loop calls add4 once per iteration, so about one process in
      -- ten lets add4's hot-call counter fire before the loop counter and
      -- records its `return` as a root trace (unpack.lua:30, the same
      -- scheduler race accepted for closure.lua's upvalue counter). That is
      -- not an unpack lowering: the add4 trace disappears as soon as the loop
      -- trace inlines the call. Accept it explicitly instead of pinning four,
      -- while still requiring every extra non-root trace to be that return.
      local roots = jv.loop_roots(out, "unpack.lua:")
      h.eq(roots, 2,
        base .. ": both unpack drivers record a root loop trace")
      local returns = 0
      for line in out:gmatch("[^\n]+") do
        if line:find("unpack.lua:30 return]", 1, true) then returns = returns + 1 end
      end
      h.ok(traces >= 4 and traces - roots - 2 <= returns,
        base .. ": the unpack drivers record two root loops, two side traces and at most one add4 return, got " .. traces)
    end
    if base == "io.lua" then
      -- One root loop trace per driver (the mixed one-byte/eight-byte write and
      -- the flush) plus one side trace per driver for the outer rounds loop, so
      -- the trace total is four. A driver whose I/O call stopped being recorded
      -- (an interpreted C call, e.g. a write that fell back to fwrite for the
      -- one-byte argument, or a flush that stopped lowering to fflush) or that
      -- stopped being traced changes one of the two counts even when the
      -- byte-count checksum still passes.
      h.eq(jv.loop_roots(out, "io.lua:"), 2,
        base .. ": both I/O drivers record a root loop trace")
      h.eq(traces, 4,
        base .. ": the I/O drivers record two root loops and two side traces")
    end
    if base == "ffi.lua" then
      -- struct_sum records a store and a load loop, memcpy a fill and a copy
      -- loop, cast a fill and a read-modify-write loop, alloc one loop (the
      -- ffi.new allocation is recorded as IR_CNEW inside it) and string a fill
      -- and a copy loop, with one side trace each for struct_sum, cast, alloc
      -- and string. copy_unroll adds its source-fill builder loop and the copy
      -- loop (sixteen inlined u64 moves), copy_str one loop (the implicit
      -- string length copy), copy_big its source-fill builder plus the memcpy
      -- fallback loop, fill_unroll one loop (sixteen inlined u64 stores) and
      -- fill_big one loop (the memset fallback). xof_sum records its constant
      -- sizeof/alignof/offsetof fold loop and kind_sum its istype/abi/typeof
      -- loop, each with one side trace for the outer rounds loop. The exact
      -- total of 18 root loops and 25 traces is pinned, so a workload whose
      -- FFI path fell back to an interpreted C call (ffi.new/ffi.string/
      -- ffi.copy/ffi.fill/sizeof/istype/typeof in particular) comes in under
      -- both counts.
      h.eq(jv.loop_roots(out, "ffi.lua:"), 18,
        base .. ": every FFI workload loop records a root loop trace")
      h.eq(traces, 25,
        base .. ": the FFI workloads record eighteen root loops and seven side traces")
    end
    if base == "table.lua" then
      -- array_sum and hash_sum each record two root loop traces (their store
      -- and their load loop), alloc_sum one, insert_remove two (the
      -- table.insert push loop and the table.remove drain loop), and the three
      -- table.new/table.clear workloads one each (table/new, table/new_var,
      -- table/reuse). The three table.concat drivers (explicit integer window,
      -- double elements with default bounds, numeric separator) each add two
      -- root loops (their array builder and the concat loop) plus one side
      -- trace, so the file has sixteen root loops. The insert/remove pair is
      -- the point for the library paths: without it the fast-function push and
      -- the traced Lua library function would be untimed. The reuse driver's
      -- table.clear call and its stale sentinel read record as a side trace,
      -- which is why the exact total (32) is pinned as well: a clear that
      -- stopped being recorded would take the side trace with it even if the
      -- checksum still passed, and a concat driver that fell back to an
      -- interpreted call or lost its builder trace changes the count too.
      h.eq(jv.loop_roots(out, "table.lua:"), 16,
        base .. ": each table workload loop records a root loop trace")
      h.eq(traces, 32,
        base .. ": the table workloads record sixteen root loops and sixteen other traces")
    end
    if base == "closure.lua" then
      -- The flat upvalue loop, the array builder and the iterator for-in each
      -- record one root loop trace. Each also records one side loop trace, and
      -- a process occasionally records the counter closure's `return` as a
      -- root trace too (6 or 7 traces total), so this budgets the non-root-loop
      -- traces instead of pinning an exact total: 3 side loops + at most 1
      -- return. A driver that stopped being traced comes in under 3 loop
      -- roots; a nested-hot-loop rewrite adds two extra side traces for the
      -- upvalue loop (3 -> 5 non-root traces) and exceeds the budget.
      local roots = jv.loop_roots(out, "closure.lua:")
      h.eq(roots, 3,
        base .. ": the upvalue loop, array builder and iterator for-in record root loop traces")
      h.ok(traces - roots <= 4,
        base .. ": each loop records one side trace plus at most one return trace")
    end
    if base == "algorithms.lua" then
      h.eq(jv.loop_roots(out, "quicksort.lua:"), 1,
        base .. ": quicksort records exactly one root loop trace")
      -- table.sort calls the Lua comparator from C. The C->Lua callback path
      -- is traced when the call is stitched into the surrounding trace, so
      -- this pins that the comparator workload really exercises it (and was
      -- not silently reduced to an interpreted call).
      local stitches = 0
      for line in out:gmatch("[^\n]+") do
        if line:find("stitch table.sort", 1, true) then
          stitches = stitches + 1
        end
      end
      h.eq(stitches, 1,
        base .. ": the comparator's table.sort call is stitched into a trace")
    end
  end
end

h.done()
