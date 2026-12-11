# Showcase

**TL;DR: this repository does not contain a faster LuaJIT.** The VM source is
upstream LuaJIT `b82d612`, byte-for-byte. What this repository adds is a
benchmark suite, a regression/trace-diagnostic harness and a lot of measured,
gated detail about what the VM actually does. Measured honestly against
upstream, the performance difference is zero: geometric mean
**1.0015 (+0.15%)** over 103 benchmarks, median absolute difference **0.08%**,
99/103 within ±1% and 100/103 within ±2%. That is the result, and this page
explains how it was obtained and why you should not believe any smaller
difference you see in a microbenchmark table, including this one.

## The VM is upstream, unchanged

The vendored source was imported in
`8f1bf88 Vendor upstream LuaJIT b82d612 and harden check.sh`; no commit since
then has changed `src/`. A fresh upstream clone at the same commit differs only
in the generated version stamp:

```sh
git clone --depth 50 https://github.com/LuaJIT/LuaJIT.git /tmp/opencode/upstream-luajit
(cd /tmp/opencode/upstream-luajit && make -j"$(nproc)")
diff -r --exclude='*.o' --exclude='*.a' --exclude='*.so' --exclude=luajit \
  --exclude=minilua --exclude=buildvm --exclude=jit --exclude=host \
  --exclude=buildvm_arch.h /tmp/opencode/upstream-luajit/src src
# only src/luajit.h and src/luajit_relver.txt differ (version stamp)
```

The one-line version strings are the only byte difference in the built
binaries, too: `cmp -l` reports 240 differing bytes between the two 612,584-byte
executables, all of them the version literal.

So any performance work in this repository has been on the *measurements*, not
on the VM: finding trace-abort shapes in benchmark programs, documenting them,
and gating them. Phase 2 of `TASKS.md` is explicit that its "optimizations"
changed benchmark workloads (for example a single-loop three-way quicksort
partition) and not `src/`.

## The numbers, measured properly

The comparison is rerun in `BENCH_LOG.md`
("Upstream comparison, path-controlled"), using `bench/run_bench.sh` — the same
harness that produces every other row in that log — with both builds installed
at **equal-length paths**, five timed runs per benchmark, three interleaved
reports per build, median of medians.

| Metric | Value |
| --- | ---: |
| Benchmarks compared | 103 |
| Checksums identical | 103/103 |
| Geometric mean (ours / upstream) | 1.0015 (+0.15%) |
| Median absolute delta | 0.08% |
| Within ±1% | 99/103 |
| Within ±2% | 100/103 |
| `-jv` trace counts identical | 24/24 benchmark files |

The raw per-benchmark table is in `BENCH_LOG.md`. The only non-trivial deltas
are `refl/getmetatable` (+10.1%, but the upstream build's own three medians
span 12.1%), `buffer/reserve` (+5.0%, ours span 5.5%) and
`algorithms/comparator_sort` (-2.7%). None of them is attributable to the
code, as the next section shows.

## Why per-benchmark numbers are not a scoreboard

The first version of this comparison (also in `BENCH_LOG.md`) reported
`ffi/fill_big` as 5.5% faster in this tree. `src/` is identical, so that
looked like noise — until the same binary was measured from a second path:

| Interpreter | `ffi/fill_big` median, 3 reports |
| --- | --- |
| `src/luajit` in this repository (68-byte path) | 18.309 / 18.320 / 18.303 ms |
| the same file copied to `/tmp/opencode/build-ours-26/src/luajit` (38-byte path) | 19.306 / 19.253 / 19.310 ms |

Identical bytes, 5.4% apart, purely from where the binary and its `jit/`
modules were installed. The earlier "5.5% win" was exactly this artifact; at
equal paths the same benchmark is -0.1%.

That is not unusual for microbenchmarks: the JIT writes machine code into
freshly mapped memory, and its layout, alignment and cache-colouring can move
a tight loop by several percent. The suite already contains another instance:
`refl/getmetatable` varies by more than 10% between runs on this host, and an
earlier phase found a ~1.5% phantom difference in `ffi/memcpy` that vanished
when the two scripts were compared under equal-length file names.

Practical consequences, which this repository enforces rather than just
states:

- Differences below roughly 5% are not evidence of a code change.
- Compare interleaved runs of both builds, at equal-length install paths.
- Never compare absolute numbers across machines, compilers or CPU governors.
- `bench/run_bench.sh --baseline FILE` makes this concrete: it fails a run
  only when a benchmark is slower than the recorded median by more than
  `BASELINE_TOLERANCE` (default 20%) plus a small absolute slack, and it
  treats a changed checksum as a hard failure because the workload itself
  changed.

## What this repository actually adds

The VM is upstream; the value is the ability to make claims about it and catch
regressions in them.

- **24 benchmark files** and **103 benchmarks** covering numeric loops, tables and
  table allocation, iterators, strings and patterns, string fast functions,
  string case/order, formatting, conversions, `unpack`, closures, coroutines,
  calls (`pcall`/`xpcall`/vararg/tail call), metamethod dispatch, raw access,
  reflection, bit operations (32- and 64-bit), FFI (structs, casts,
  allocation, `memcpy`-family moves, reflection), I/O, the string buffer and
  its serializer, int64 cdata arithmetic, and the standard algorithms.
- Every benchmark has a **pinned checksum** and runs under `-jv` in the health
  gate, with **per-file trace ceilings** and a **zero-unretried-abort budget**,
  so a workload that silently stops compiling, or one that starts aborting,
  fails `./check.sh`.
- **38 regression files** (2,300+ assertions at the time of writing) check
  JIT/interpreter parity, closed-form properties and dispatch behaviour of the
  exact functions the benchmarks time, and the harness scripts are themselves
  gated end to end: `check.sh`, the regression runner, the benchmark driver,
  the report script, the `-jv` parser, the unit suite and the external corpus
  wrapper all have tests that fail when they stop judging anything.
- The unit suite (101 assertions) and the vendored external corpus
  (505/508 passing, 3 allowlisted 2016-era expectations) run on every check.

### Things the harness found that are worth knowing

These are real results from the trace diagnostics, not benchmark wins:

- A three-way partition expressed as one flat loop keeps quicksort in a single
  root trace with no aborts; splitting it into a partition function or a
  flag-first state machine reintroduced aborts or cost 3–66%.
- An explicit stack replaced recursive quicksort's ~120 side traces with ~50;
  a small-range insertion sort did not reduce trace count and introduced new
  aborts.
- `table.sort` with a Lua comparator is stitched into the trace
  (`stitch table.sort`), so it needs no `jit.off` and no allowlist entry.
- Advancing an *array* cdata pointer one element at a time aborts recording
  (`guard would always fail`); the benchmark casts to a typed pointer instead.
  This is documented as a rejection, not papered over.
- Creating a closure inside a traced loop (`FNEW`) and unwinding through
  `pcall` are NYI in the recorder; `xpcall` with a hot Lua callee occasionally
  aborts (`NYI: return to lower frame`), which is why the benchmark uses a C
  fast-function callee.
- A GC finalizer running during trace recording aborts and is retried at the
  same origin. The gate distinguishes *retried* from *unretried* aborts so the
  asynchronous case cannot hide a structural one.
- `string.sub` results only survive if something observes the bytes (a key, a
  length); otherwise the allocation is folded away. Checksums cannot catch
  that, so the gate pins trace shapes too.
- `bit.tobit(1.5) == 2` on this host: the double-to-int32 conversion rounds
  half to even, in the interpreter and JIT alike.

The harness has also caught itself: a stale checksum pair in the 64-bit bit
benchmarks and a stale benchmark-file count in `BENCH_LOG.md` were both found
and fixed by adding gates and cross-checks, which is the point.

## Reproduce it

```sh
make -j"$(nproc)"
./check.sh                          # build, unit, regression, external corpus
RUNS=5 ./bench/run_bench.sh         # full markdown report
./bench/run_bench.sh numeric.lua    # one file while iterating
./bench/run_bench.sh --append BENCH_LOG.md
```

For an upstream comparison, build the clone, copy both interpreters (with
their sibling `jit/` directories) to equal-length paths, and run the harness
interleaved with `LUAJIT=/path/to/build/src/luajit`. The exact commands and
the 103-row table are in `BENCH_LOG.md`.

## What a real win would look like

Changing `src/`, keeping every checksum identical, adding no unretried trace
abort, and then showing a delta that survives (a) repeated interleaved runs of
both builds at equal-length paths and (b) a rebuild of each, because binary
layout alone can move a microbenchmark by several percent. Until then, the
honest number for this repository versus upstream LuaJIT is **+0.15%
geometric mean over 103 benchmarks**, i.e. no measurable difference.

## Non-goals and limitations

- No VM changes; no claim of a speedup. Any statement to the contrary in the
  history is a measurement note, not a patch to `src/`.
- The suite measures single-threaded desktop x86-64 LuaJIT behavior with
  tens-of-milliseconds microbenchmarks. It says nothing about memory use,
  startup latency, GC throughput, ARM/MIPS/PowerPC, or large real programs.
- Absolute times are host-specific; only checksums, trace shapes and
  same-host, same-path, interleaved comparisons are portable.
