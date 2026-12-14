# Showcase

**TL;DR:** measured against pristine upstream LuaJIT `b82d612` on this host,
this tree is **0.8386 geometric mean (-16.14%)** over **103 benchmarks** in
**24 benchmark files**, with all 103 checksums identical and `-jv` trace
counts identical between the pre-change and current builds. The gain is real
but concentrated: it comes from string creation/formatting, dead-allocation
elimination and GC/allocator work, not from a uniformly faster interpreter.
The one large regression found by the previous comparison (`buffer/putf`,
+45.9%) is fixed: it now runs 11.0% faster than upstream.

Earlier revisions of this file said the opposite: that "this repository does not contain a faster LuaJIT", which was correct at the time. `src/` was
byte-identical to upstream and the only deltas were measurement artifacts.
Since then, phases 36-45 changed `src/`; downstream sections keep the old
methodology and its lessons, and the numbers are new.

## The comparison

| Metric | Value |
| --- | ---: |
| Benchmarks compared | 103 |
| Checksums identical | 103/103 |
| Geometric mean (ours / upstream) | 0.8386 (-16.14%) |
| Median absolute delta | 0.365% |
| Within ±1% | 61/103 |
| Within ±2% | 64/103 |
| `-jv` trace counts identical | 24/24 files, base vs this build |
| `-jv` trace counts vs upstream | 23/24 (one extra pre-existing sieve trace) |
| `-jv` aborts | 0 unretried |

The full 103-row table, the method and the raw reports are in `BENCH_LOG.md`
("Upstream comparison, phase 45"). Pristine `b82d612` was cloned and built
with plain `make`; the pre-change build (`339f81c`) and the current build were
installed at equal-length paths with their own `jit/` directories, and
`bench/run_bench.sh` (`RUNS=5`, all 24 files) ran three times per build in
rotated order. Each cell is the median of that build's three report medians,
and the spread columns in the log are its own max-min, so a row that moves
with process layout cannot masquerade as a win.

Per-optimization contributions, measured against the same baseline (ph45 rows
are incremental against the pre-change build):

| Change | Benchmark | Delta |
| --- | --- | ---: |
| `TNEW` range guard + sinking (ph39) | `table/new_var` | -97.9% |
| buffer length folding (ph38) | `strfast/rep`, `rep_sep` | -96.9%, -95.7% |
| integral + `k/8` number formatting (ph43/44) | `table/concat_num` | -60.9% |
| ... same formatting path | `table/concat_bounds` | -54.3% |
| ... same formatting path | `table/concat_sepnum` | -54.0% |
| cdata `div` reuse for `%` (ph42c) | `cdata/divmod` | -42.8% |
| ... number formatting + short-string arena | `conv/tostring` | -34.1% |
| short-string arena (ph42) | `bit/hex`, `bit64/tohex` | -32.0%, -32.1% |
| ... short-string arena | `conv/tonumber`, `pattern/match` | -30.3%, -29.6% |
| ... short-string arena | `buffer/codec` | -26.7% |
| out-of-line G14 fast paths (ph44b) | `buffer/putf` | +45.9% -> -11.0% |
| two-digit writers (ph45, vs `339f81c`) | `buffer/putf`, `string/format` | -8.0%, -7.0% |
| ... same writers | `buffer/put`, `conv/tostring` | -4.8%, -3.9% |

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

## The one real regression

`buffer/putf` is 39.433 ms versus upstream's 27.029 ms (+45.9%), stable
within each process but bimodal across processes (31.3-32.6, 39.4-39.8, 49.4
ms). Nine fresh processes per build put the blame on the phase-44 `k/8` block
inside `lj_strfmt_wfnum`: removing only that block from this tree restores
26.5-27.1 ms, while adding it to pristine upstream costs +3% (27.7-29.3 ms).
`%.1f` never takes either fast path, so the cost is the extra call/frame the
`strfmt_wfrac8()` call site imposes on `lj_strfmt_wfnum`, amplified by code
layout in an already shifted binary. Dispatching the G14 fast path out of
line, so `lj_strfmt_wfnum` keeps its upstream shape, is the first task in
`TASKS.md`.

The remaining slow rows (`refl/debug_getmetatable` +5.0%, `iter/next` +2.9%,
`algorithms/sieve` +2.2%, `ffi/memcpy` +1.5%, `buffer/ref` +1.3%,
`refl/type` +1.2%) are within or next to their own three-report spreads;
`math/random`, this host's layout canary, is +0.0%.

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
build) is 633 ms vs 630 ms: **+0.5%, inside the ±1.5% spread**, because the
JIT executes most of the real work. The interning, pattern-matching, string
arena and integer-writer tasks in `TASKS.md` target the remaining C share.

## What is in `src/` now

- Recorder/optimizer: `TNEW` bound analysis in `lj_ffrecord.c`, buffer-length
  folding in `lj_opt_fold.c`, cdata `%`/`div` node reuse in `lj_crecord.c`.
- Machine code: SSE2 `math.ldexp()` scaling in `lj_asm_x86.h`.
- Runtime C: chunked `string.rep` fill, inline short-string compare,
  bounded short-string arena with batched GC string-chain sweeps, integral
  and `k/8` number-formatting fast paths.
- Every change is paired with a regression file: the suite now has 47
  regression files, the 101-assertion unit suite and the vendored external
  corpus at 505/508 (3 allowlisted 2016-era expectations), all driven by
  `./check.sh`.
- The benchmark gate is unchanged and still fails on a checksum change, a
  trace-count change, an unretried abort or a missing benchmark: `-jv`
  reports exactly the same per-file trace counts as upstream in all 144 runs
  of this comparison, and zero aborts.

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
- One row regressed by 45.9%; it is listed rather than averaged away.
