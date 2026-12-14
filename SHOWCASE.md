# Showcase

**TL;DR:** measured against pristine upstream LuaJIT `b82d612` on this host,
this tree is **0.7985 geometric mean (-20.15%)** over **103 benchmarks** in
**24 benchmark files**, with all 103 checksums identical and `-jv` recording
303 traces / 0 aborts on both builds. The gain is real but concentrated: it
comes from string creation/formatting, pattern matching, dead-allocation
elimination, integer modulo lowering and GC/allocator work, not from a
uniformly faster interpreter. The one large regression found by an earlier
comparison (`buffer/putf`, +45.9%) is fixed: it now runs 13.8% faster than
upstream. The one large regression in this run, `iter/next` (+15.9%), is
explained below: it is a memory-locality cost of the phase-47 string-pool
change, not a JIT artifact, and it is the last item in `TASKS.md`.

Phase 47 (inline short-string payload copies) was a further incremental
-0.32% full-suite geometric mean, -0.30% totals, measured against the
phase-46 build; it is reported below as an incremental row and is not part of
the headline figure, which is a direct upstream run at phase 50.

Phase 48 (adaptive short-string pool budget, peak-aware intern-table shrink)
is **-13.6% on the macro JSON/inspect workload** (median of 30 interleaved
pairs) and neutral on this suite (+0.21% geometric mean, inside the +-1.3%
same-build noise).

Phase 49 (inline the length-specialized 1..8 byte string hash into `lj_str_new`
instead of calling the sparse hash out of line) is **-15.1% on a pure C
`lua_pushlstring()` intern-hit microbenchmark for 1..8 byte keys** (9.09 ->
7.72 ns/key), -10.7% for mixed 1..12 byte keys, about **-1.9% on the macro
workload** and **-1.3% on the string-heavy 38-benchmark subset**, while the
full 103-benchmark suite was neutral (+0.07%, inside a +-3-4% split-half
noise band). It changes no hash value, `sid` or intern identity, only the call
structure.

Phase 50 (constant integer modulo) turns `i % k` into a ceil-magic
multiply/shift plus a three-op sign fixup, so no constant divisor reaches
`lj_vm_modi` any more. Against the pre-fold parent `b08edbb` it is **-3.66%
on the full 103-benchmark geometric mean / -2.68% on the totals**, with every
round between -3.58% and -3.81%; `ffi/copy_str` -64.9%, `math/ldexp` -63.9%,
`bit/shift` -51.4%, `math/clamp` -50.4%, `ffi/fill` -22.0%,
`buffer/reserve` -19.7%. The three-op fixup alone is another -1.62% on a
39-benchmark modulo-heavy subset and -10.7% on a pure `i % k` loop over the
`ac98c26` build.

Phase 51 (compiled bracket classes) compiles each `[...]` class once into a
256-bit accept set cached in `global_State`, so the matcher's run-length loops
test one bit per byte instead of re-parsing the class source for every byte.
Against the phase-50 build (`2806d44`) on a lexer-like 156 KB source:
`gsub [%d]+` **-59.2%**, `gsub` / `gmatch [%a_][%w_]*` **-33.6% / -33.9%**,
`gsub [0-9a-f]+` -19.1%, `gmatch [0-9a-f]+` -17.6%, and a `find [0-9a-f]+`
loop -5.6%. One-off tiny patterns are unchanged (worst +0.8%, and runs under
16 bytes keep the old scan), and the 103-benchmark suite is neutral (-0.32%
geometric mean, -0.42% totals, all checksums identical) because
`bench/pattern.lua` uses `%d+`/`%a+` and contains no bracket classes.
Byte-exact equivalence with upstream is pinned by a 0..255 byte matrix over 39
class forms (identical 10,553-byte digest on both builds) and by a
268-assertion regression test that also passes on pristine `b82d612`.

The 2026-12-14 refresh re-ran the whole upstream comparison at `HEAD`
(phase 50) with five interleaved `RUNS=5` reports per build. The headline
numbers above are that run; the macro workload moved from the phase-46
"+0.5%, inside the noise" to **-5.6%**, so phases 46-49 show up in
realistic code as well as in the microbenchmarks, and phase 50 adds the
constant-modulo rows on top.

Earlier revisions of this file said the opposite: that this repository does not contain a faster LuaJIT,
which was correct at the time. `src/` was
byte-identical to upstream and the only deltas were measurement artifacts.
Since then, phases 36-50 changed `src/`; downstream sections keep the old
methodology and its lessons, and the numbers are new.

## The comparison

| Metric | Value |
| --- | ---: |
| Benchmarks compared | 103 |
| Checksums identical | 103/103 |
| Geometric mean (ours / upstream) | 0.7985 (-20.15%) |
| Median absolute delta | 0.460% |
| Within ±1% | 60/103 |
| Within ±2% | 65/103 |
| `-jv` trace counts identical | 24/24 files, upstream vs this build |
| `-jv` aborts | 0 on both builds, 303 traces each |

The full 103-row table, the method and the raw reports are in `BENCH_LOG.md`
("Upstream comparison, phase 50"). Pristine `b82d612` was cloned and built
with plain `make`; both builds were installed at equal-length paths with their
own `jit/` directories, and `bench/run_bench.sh` (`RUNS=5`, all 24 files) ran
five interleaved rounds per build under `taskset -c 2`. Each cell is the
median of that build's five report medians, and the spread columns in the log
are its own max-min, so a row that moves with process layout cannot
masquerade as a win.

Per-optimization contributions. Rows in the first block are cumulative versus
upstream at this `HEAD`; the phase-47/48/49 rows are incremental measurements
against the pre-change build named in the log.

| Change | Benchmark | Delta |
| --- | --- | ---: |
| `TNEW` range guard + sinking (ph39) | `table/new_var` | -97.9% |
| buffer length folding (ph38) | `strfast/rep`, `rep_sep` | -96.9%, -96.0% |
| integral + `k/8` number formatting (ph43/44) | `table/concat_num` | -61.0% |
| ... same formatting path | `table/concat_bounds` | -54.3% |
| ... same formatting path | `table/concat_sepnum` | -53.9% |
| cdata `div` reuse for `%` (ph42c) | `cdata/divmod` | -42.8% |
| pattern prefix scans + expansion (ph46) | `pattern/match` | -43.4% |
| ... same matcher | `pattern/gsub`, `gmatch` | -33.6%, -28.9% |
| number formatting + short-string arena | `conv/tostring` | -45.8% |
| short-string arena (ph42) | `bit/hex`, `bit64/tohex` | -42.4%, -41.4% |
| ... short-string arena | `conv/tonumber` | -40.7% |
| ... short-string arena | `buffer/codec` | -32.8% |
| short-string copy + recycling (ph47-49) | `buffer/get`, `buffer/set` | -23.4%, -13.9% |
| ... same phases | `strfast/sub`, `string/concat` | -20.9%, -12.0% |
| out-of-line G14 fast paths (ph44b) | `buffer/putf` | +45.9% -> -5.0% |
| two-digit writers (ph45) | `string/format`, `buffer/put` | -41.6%, -4.4% |
| inline short-string copy (ph47, vs phase 46) | `buffer/put` | -5.6% |
| ... same copy, no libc call for <=32-byte payloads | `table/concat_bounds` | -4.4% |
| ... same copy | `fmt/int`, `string/format` | -3.1%, -3.1% |
| adaptive pool budget + peak-gated shrink (ph48, vs phase 47) | macro JSON/inspect churn | -13.6% |
| ... intern table, same macro run | 384 -> 7 resizes, 1.89M -> 16K rehashes | -99.1% |
| ... short-string pool, same macro run | allocator misses 15.6% -> 1.1% | -93.4% |
| inline short-key hash (ph49, vs phase 48) | C interning, 1..8 byte keys | -15.1% |
| ... same inlining | macro JSON/keyed/tostr/tokenize | -1.9% |
| ... same inlining | string-heavy subset (38 benchmarks) | -1.3% |
| constant int `%` fold (ph50, vs phase 49) | `ffi/copy_str`, `math/ldexp` | -64.9%, -63.9% |
| ... same fold | `bit/shift`, `math/clamp` | -51.4%, -50.4% |
| ... same fold | `ffi/fill`, `buffer/reserve` | -22.0%, -19.7% |
| ... same fold, full suite | 103-benchmark geomean / totals | -3.66%, -2.68% |
| three-op positive-divisor fixup (ph50, vs `ac98c26`) | pure `i % k`, 30M iterations | -10.7% |
| ... same fixup | 39-benchmark modulo subset | -1.62% |
| compiled bracket classes (ph51, vs phase 50) | `gsub [%d]+`, 156 KB text | -59.2% |
| ... same phase | `gmatch [%d]+` | -56.4% |
| ... same phase | `gsub`/`gmatch [%a_][%w_]*` | -33.6%, -33.9% |
| ... same phase | `gmatch [0-9a-f]+`, `find` loop | -17.6%, -5.6% |
| ... same phase, full suite | 103-benchmark geomean / totals | -0.32%, -0.42% |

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

## The real regression in this run: `iter/next` locality

`iter/next` measures 19.007 ms versus upstream's 16.401 ms (**+15.9%**), with
a 0.5% spread in both builds, and it is a genuine data-locality cost of the
phase-47 string pool. Bisecting the source in the phase-49 layout gave phase
45 19.9 ms, phase 46 19.7 ms, phase 47 22.2 ms and phase 49 22.2 ms; the
phase-50 pre-fold A/B moves this row by -0.26% (inside its 0.6% spread), so
the fold is not involved. Phase 47 replaced the contiguous
short-string arena with per-size-class free lists, so each `"k"..i` key header
is now an individual malloc. `next(t, k)` re-hashes the string key
(`lj_tab_keyindex()` reads `str->hash`), so an explicit-next loop dereferences
80k scattered headers per pass; `pairs`/`ipairs` never hash the key and stay
at +0.0%/+0.2%. The same split appears with `jit.off()` on both sides, which
rules out machine-code placement. It is not averaged away: the headline
geometric mean includes it, and restoring bump-chunk allocation under the
pool is queued in `TASKS.md`.

The one real regression found earlier, `buffer/putf`, used to be 39.433 ms
versus upstream's 27.029 ms (+45.9%), stable within each process but bimodal
across processes (31.3-32.6, 39.4-39.8, 49.4 ms). Nine fresh processes per
build put the blame on the phase-44 `k/8` block inside `lj_strfmt_wfnum`:
removing only that block restored 26.5-27.1 ms, while adding it to pristine
upstream cost +3%. Phase 44b moved both G14 fast paths out of line, and the
row now runs 13.8% faster than upstream (17.862 vs 20.714 ms, 1.6% spread);
its earlier 23.6-28.4 ms bimodality is shared with the base build and is not
a code change.

The remaining slow rows against upstream are `ffi/string` +4.7%,
`algorithms/comparator_sort` +3.6% (4.0%/5.3% spreads in the two builds),
`strfast/char` +2.5%, `ffi/memcpy` +1.5%, `buffer/encbuf` +1.1% (4.3%/4.1%
spreads) and `buffer/ref` +1.0%; `refl/getmetatable` is -0.2% with an 8.9%
spread, so the +8.7% row from the phase-49 layout does not reproduce.
`math/random`, this host's layout canary, is -0.3%.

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

The benchmark suite is useful but JIT-dominated: a SIGPROF profile of five
full-suite passes lands 62.0% in JIT mcode and 9.7% in libc, leaving little C
headroom. A mixed macro workload (JSON-ish encode/decode of nested records,
inspect-style pretty printing, Lua-source tokenizing, comparator sort, 120k
`string.format` rows, 360k string-keyed inserts, small N-body) has a much
larger C share, and profiling it (sampler + gprof call counts) is where the
new `TASKS.md` entries come from:

| C hotspot | macro workload | whole suite |
| --- | ---: | ---: |
| string interning (`lj_str_new` + sparse hash) | 16.3% | 10.6% |
| pattern matcher (`match`, `matchbracketclass`, `classend`, ...) | 25.7% | <1% |
| GC (`gc_sweepstr`, `propagatemark`, `gc_onestep`, `gc_sweep`) | 5.3% | <2% |
| allocator (`lj_alloc_free`, `lj_alloc_malloc`) | 6.3% | 0.9% |
| integer `%` helper (`lj_vm_modi`) | <0.1% | 1.1% before ph50, 0% now (folded) |

Same-runner A/B of that macro workload (15 interleaved fresh processes per
build) is 506.0 ms vs 535.0 ms: **-5.6%**, identical checksum. The phase-46
pattern-prefix scans and the string/format work address that C share directly;
the remaining interning, modulo, trace-abort and locality tasks are in
`TASKS.md`.

The macro trace diagnostics are the other half of the profile: 64 aborted
recordings, of which 21 are `NYI: bytecode UCLO` and 17 `NYI: bytecode FNEW`
(the per-record `gsub` callback), followed by `enc` being blacklisted at its
first line. Hoisting that one callback out of the loop (same output) is -10%
on upstream and -3% here, which is why recording those bytecodes is in the
queue even though the benchmark suite itself records zero aborts.

## What is in `src/` now

- Recorder/optimizer: `TNEW` bound analysis in `lj_ffrecord.c`, buffer-length
  folding and the constant-integer `%` magic reciprocal in `lj_opt_fold.c`,
  cdata `%`/`div` node reuse in `lj_crecord.c`.
- Machine code: SSE2 `math.ldexp()` scaling in `lj_asm_x86.h`.
- Runtime C: chunked `string.rep` fill, inline short-string compare, inline
  short-string payload copy (no `memcpy` call for payloads up to 32 bytes),
  bounded short-string recycling with batched GC string-chain sweeps, an
  adaptive budget that doubles only under sustained churn, a cycle-peak guard
  on intern-table shrink, integral and `k/8` number-formatting fast paths,
  pattern-prefix scans and class expansion loops, and direct capture copies
  in `gsub()` replacements.
- Every change is paired with a regression file: the suite now has 54
  regression files, the 101-assertion unit suite and the vendored external
  corpus at 505/508 (3 allowlisted 2016-era expectations), all driven by
  `./check.sh`.
- The benchmark gate is unchanged and still fails on a checksum change, a
  trace-count change, an unretried abort or a missing benchmark. Between
  upstream and this build, `-jv` records 303 traces and zero aborts on both
  in the canonical round, where per-file counts agree in all 24 files; the
  transient `raw.lua` 13 -> 12, `strfast.lua` 13 -> 14 and `algorithms.lua`
  71 -> 70 races appear in some rounds within one build or the other (the
  raw one is retried by the gate, see `test_bench_suite.lua`).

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
- One old row regressed by 45.9% before it was fixed and one new row
  (`iter/next`) regressed by 15.9% through string-header locality; both are
  reported rather than averaged away, and the second is queued as a `src/`
  task.
