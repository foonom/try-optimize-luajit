# Showcase

**TL;DR:** measured against pristine upstream LuaJIT `b82d612` on this host,
this tree is **0.8319 geometric mean (-16.81%)** over **103 benchmarks** in
**24 benchmark files**, with all 103 checksums identical and `-jv` trace
counts identical between the pre-change and current builds. The gain is real
but concentrated: it comes from string creation/formatting, pattern matching,
dead-allocation elimination and GC/allocator work, not from a uniformly faster
interpreter. The one large regression found by an earlier comparison
(`buffer/putf`, +45.9%) is fixed: it now runs 7.0% faster than upstream.

Phase 47 (inline short-string payload copies) is a further incremental
-0.32% full-suite geometric mean, -0.30% totals, measured against the
phase-46 build; it is reported below as an incremental row and is not folded
into the headline figures, which come from the phase-46 upstream run.

Phase 48 (adaptive short-string pool budget, peak-aware intern-table shrink)
is **-13.6% on the macro JSON/inspect workload** (median of 30 interleaved
pairs) and neutral on this suite (+0.21% geometric mean, inside the +-1.3%
same-build noise). It is an incremental result in the same sense: the headline
numbers above still come from the phase-46 upstream run, and the suite does
not exercise the churn pattern the phase targets.

Phase 49 (inline the length-specialized 1..8 byte string hash into `lj_str_new`
instead of calling the sparse hash out of line) is **-15.1% on a pure C
`lua_pushlstring()` intern-hit microbenchmark for 1..8 byte keys** (9.09 ->
7.72 ns/key), -10.7% for mixed 1..12 byte keys, about **-1.9% on the macro
workload** (per-pair median, 31 interleaved pairs) and **-1.3% on the
string-heavy 38-benchmark subset**, while the full 103-benchmark suite is
neutral (+0.07% median per-round geometric mean, inside a +-3-4% split-half
noise band). It changes no hash value, `sid` or intern identity, only the call
structure. It is an incremental result in the same sense: the headline numbers
above still come from the phase-46 upstream run.

Earlier revisions of this file said the opposite: that "this repository does not contain a faster LuaJIT", which was correct at the time. `src/` was
byte-identical to upstream and the only deltas were measurement artifacts.
Since then, phases 36-49 changed `src/`; downstream sections keep the old
methodology and its lessons, and the numbers are new.

## The comparison

| Metric | Value |
| --- | ---: |
| Benchmarks compared | 103 |
| Checksums identical | 103/103 |
| Geometric mean (ours / upstream) | 0.8319 (-16.81%) |
| Median absolute delta | 0.258% |
| Within ±1% | 60/103 |
| Within ±2% | 65/103 |
| `-jv` trace counts identical | 24/24 files, base vs this build |
| `-jv` trace counts vs upstream | 23/24 (one extra pre-existing sieve trace) |
| `-jv` aborts | 0 unretried |

The full 103-row table, the method and the raw reports are in `BENCH_LOG.md`
("Upstream comparison, phase 46"). Pristine `b82d612` was cloned and built
with plain `make`; the pre-change build (phase 45, `4b015da`) and the current
build were installed at equal-length paths with their own `jit/` directories,
and `bench/run_bench.sh` (`RUNS=5`, all 24 files) ran three times per build.
Each cell is the median of that build's three report medians, and the spread
columns in the log are its own max-min, so a row that moves with process
layout cannot masquerade as a win.

Per-optimization contributions, measured against the same baseline (ph45/46
rows are incremental against the pre-change build):

| Change | Benchmark | Delta |
| --- | --- | ---: |
| `TNEW` range guard + sinking (ph39) | `table/new_var` | -97.9% |
| buffer length folding (ph38) | `strfast/rep`, `rep_sep` | -96.9%, -95.7% |
| integral + `k/8` number formatting (ph43/44) | `table/concat_num` | -61.7% |
| ... same formatting path | `table/concat_bounds` | -54.4% |
| ... same formatting path | `table/concat_sepnum` | -54.0% |
| cdata `div` reuse for `%` (ph42c) | `cdata/divmod` | -42.9% |
| pattern prefix scans + expansion (ph46) | `pattern/gsub` | -36.3% |
| ... same matcher | `pattern/match`, `gmatch` | -35.0%, -25.9% |
| ... number formatting + short-string arena | `conv/tostring` | -34.1% |
| short-string arena (ph42) | `bit/hex`, `bit64/tohex` | -32.1%, -31.7% |
| ... short-string arena | `conv/tonumber` | -30.3% |
| ... short-string arena | `buffer/codec` | -22.2% |
| out-of-line G14 fast paths (ph44b) | `buffer/putf` | +45.9% -> -7.0% |
| two-digit writers (ph45, vs `339f81c`) | `buffer/putf`, `string/format` | -8.0%, -7.0% |
| ... same writers | `buffer/put`, `conv/tostring` | -4.8%, -3.9% |
| pattern prefix scans (ph46, vs phase 45) | `gsub`, `gmatch`, `match` | -24.8%, -22.2%, -7.2% |
| inline short-string copy (ph47, vs phase 46) | `buffer/put` | -5.6% |
| ... same copy, no libc call for <=32-byte payloads | `table/concat_bounds` | -4.4% |
| ... same copy | `fmt/int`, `string/format` | -3.1%, -3.1% |
| ... same copy | `bit/hex`, `conv/tostring` | -2.0%, -2.4% |
| adaptive pool budget + peak-gated shrink (ph48, vs phase 47) | macro JSON/inspect churn | -13.6% |
| ... intern table, same macro run | 384 -> 7 resizes, 1.89M -> 16K rehashes | -99.1% |
| ... short-string pool, same macro run | allocator misses 15.6% -> 1.1% | -93.4% |
| inline short-key hash (ph49, vs phase 48) | C interning, 1..8 byte keys | -15.1% |
| ... same inlining | macro JSON/keyed/tostr/tokenize | -1.9% |
| ... same inlining | string-heavy subset (38 benchmarks) | -1.3% |

## Two rows are not a speedup you can spend

`table/new_var` and `strfast/rep` are allocation-elimination wins on
deliberately minimal workloads: one stores and reloads a single value through
a fresh table (the `TNEW` sinks, the loop becomes scalar code), the other only
observes `#string.rep` (the length folds to arithmetic, the allocation is
dropped). The official run_bench rows are honest measurements of those
programs, and the optimizer change is real - `table.lua` drops from 832 to 826
recorded IR instructions and `strfast.lua` from 699 to 685 - but a real
program that consumes the table or the string bytes does not get 50x. The
string-pool and formatting rows above are the ones backed by realistic work.

## The one real regression, and the layout canaries

`buffer/putf` used to be 39.433 ms versus upstream's 27.029 ms (+45.9%),
stable within each process but bimodal across processes (31.3-32.6, 39.4-39.8,
49.4 ms). Nine fresh processes per build put the blame on the phase-44 `k/8`
block inside `lj_strfmt_wfnum`: removing only that block from this tree
restored 26.5-27.1 ms, while adding it to pristine upstream cost +3%
(27.7-29.3 ms). Phase 44b moved both G14 fast paths out of line, and the row
now runs 7.0% faster than upstream; its present 23.6-28.4 ms bimodality is
shared with the base build and is not a code change.

Phase 46's pattern code adds about 1.2 KB to `lib_string.o` and shifts the
serializer that `buffer/codec` exercises; that row reads 19.54-19.68 ms for
the pre-change build and 21.06-21.24 ms here (+7.4%), although it never calls
the string library and is still 22.2% faster than upstream because of the
short-string arena. This is the same class of offset artifact as the
path-length experiment below, not an algorithmic loss.

The remaining slow rows against upstream (`iter/next` +3.2%, `raw/equal`
+1.9%, `algorithms/sieve` +1.1%, plus everything else below 1%) are within or
next to their own three-report spreads; `math/random`, this host's layout
canary, is +0.0%.

## Why the old file said "no speedup", and what that taught us

The previous version of this page was a warning about microbenchmark
arithmetic, and its central experiment is still the reason every number here
is path-controlled. That version reported `ffi/fill_big` as 5.5% faster in
this tree even though `src/` was byte-identical to upstream. Re-measuring the
**same binary bytes** from two install paths:

| Interpreter | `ffi/fill_big` median (ms), 3 reports |
| --- | --- |
| `src/luajit` in this repository (68-byte path) | 18.309 / 18.320 / 18.303 |
| the same file at a 38-byte path | 19.306 / 19.253 / 19.310 |

Identical bytes, 5.4% apart. The JIT writes machine code into freshly mapped
memory, and its placement/alignment moves a tight loop by several percent. So
the rules this repository enforces are unchanged:

- Differences below roughly 5% are not evidence of a code change *per row*;
  the geometric mean over 103 rows is the signal, and the per-row spreads are
  printed next to every delta.
- Compare interleaved runs of both builds at equal-length install paths.
- Treat a changed checksum as "the workload changed", never as a speedup.
- Rebuild and re-run before believing a large win: `table/new_var` and
  `strfast/rep` were re-verified with a separate control build for exactly
  this reason.

## CPU-side profiling of realistic workloads

The benchmark suite is useful but JIT-dominated: a 1 kHz SIGPROF sample of a
full suite pass lands 59.8% in JIT mcode and 9.0% in libc, leaving little C
headroom. A mixed macro workload (rxi `json.lua` encode/decode of 3,000
nested records, `inspect.lua`, `dkjson`, Lua-source tokenizing, comparator
sort, 20k `string.format` rows, 60k string-keyed inserts, small N-body) has a
much larger C share, and profiling it (sampler + gprof -pg) is where the new
`TASKS.md` entries come from:

| C hotspot | macro workload | whole suite |
| --- | ---: | ---: |
| `lj_str_new` + `hash_sparse` | 19.0% | 10.7% |
| pattern matcher (`match`, `matchbracketclass`, `classend`, ...) | 14.3% | <1% |
| GC (`gc_sweepstr`, `propagatemark`, `gc_sweep`) | 10.0% | <2% |
| allocator (`lj_alloc_free`, `lj_alloc_malloc`) | 7.1% | 1.4% |

Same-runner A/B of that macro workload (seven interleaved fresh processes per
build) was 633 ms vs 630 ms: **+0.5%, inside the ±1.5% spread**, because the
JIT executes most of the real work. Phase 46's pattern-prefix scans and the
string arena address that C share directly; the remaining interning and
allocator tasks are in `TASKS.md`.

## What is in `src/` now

- Recorder/optimizer: `TNEW` bound analysis in `lj_ffrecord.c`, buffer-length
  folding in `lj_opt_fold.c`, cdata `%`/`div` node reuse in `lj_crecord.c`.
- Machine code: SSE2 `math.ldexp()` scaling in `lj_asm_x86.h`.
- Runtime C: chunked `string.rep` fill, inline short-string compare, inline
  short-string payload copy (no `memcpy` call for payloads up to 32 bytes),
  bounded short-string arena with batched GC string-chain sweeps, an adaptive
  arena budget that doubles only under sustained churn, a cycle-peak guard on
  intern-table shrink, integral and `k/8` number-formatting fast paths,
  pattern-prefix scans and class expansion loops, and direct capture copies
  in `gsub()` replacements.
- Every change is paired with a regression file: the suite now has 52
  regression files, the 101-assertion unit suite and the vendored external
  corpus at 505/508 (3 allowlisted 2016-era expectations), all driven by
  `./check.sh`.
- The benchmark gate is unchanged and still fails on a checksum change, a
  trace-count change, an unretried abort or a missing benchmark. Between the
  pre-change build and this build, `-jv` reports identical per-file trace
  counts in all 24 files in every round; against upstream 23/24 agree (the
  known `algorithms.lua` table-shrink difference), with zero unretried
  aborts.

## Reproduce it

```sh
make -j"$(nproc)"
./check.sh                          # build, unit, regression, external corpus
RUNS=5 ./bench/run_bench.sh         # full markdown report
./bench/run_bench.sh --append BENCH_LOG.md --baseline BENCH_LOG.md
```

For the upstream comparison: `git clone` LuaJIT at `b82d612`, `make` it, copy
both interpreters (with their sibling `jit/` directories) to equal-length
paths, then run `bench/run_bench.sh` interleaved with
`LUAJIT=/path/to/build/src/luajit`. The exact commands, the 103-row table and
the control-build checks are in `BENCH_LOG.md`.

## Non-goals and limitations

- The suite measures single-threaded desktop x86-64 LuaJIT behavior with
  tens-of-milliseconds microbenchmarks. It says nothing about memory use,
  startup latency, GC throughput, ARM/MIPS/PowerPC, or large real programs.
- Absolute times are host-specific; only checksums, trace shapes and
  same-host, same-path, interleaved comparisons are portable.
- The geometric mean mixes two allocation-elimination microbenchmarks with
  realistic ones; the per-row table is the honest unit of comparison, and the
  macro-workload A/B is the honest check on real code.
- One old row regressed by 45.9% before it was fixed; today the largest
  upstream deficit is 3.2% (`iter/next`), and phase 46's `buffer/codec` offset
  shift is reported rather than averaged away.
