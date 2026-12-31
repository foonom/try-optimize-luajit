# LuaJIT 2.1 optimized tree with measurement and regression harness

This repository starts from [LuaJIT 2.1](https://luajit.org/) at upstream
commit `b82d612` (the rolling branch) and adds measured, regression-tested
optimizations in `src/`. It also carries the harness used to judge those
changes and catch silent regressions: a microbenchmark suite with pinned
checksums and `-jv` trace diagnostics, a JIT/interpreter parity regression
suite, a small TAP unit suite, and a vendored external test corpus.

On this host, the latest pinned comparison against pristine upstream `b82d612`
over **103 benchmarks** in **24 benchmark files** measures the optimized tree
at **0.658716 geometric mean (-34.13%)**, with all 103 checksums identical.
The gain is real but concentrated in string/pattern/table/FFI/formatting fast
paths rather than a uniformly faster interpreter; `SHOWCASE.md` gives the
per-row detail, the noise and invocation-layout caveats, and the full
methodology. `BENCH_LOG.md` holds every recorded report, and `TASKS.md` is the
task queue and index. The latest phase-144 change (x64 8-byte word paths for
`string.lower`/`upper`/`reverse` in `lj_buf.c`) measures **-2.80%**,
**-3.08%** and **-4.59%** on those three operations in a targeted 15-pair A/B,
is neutral on the rest of the full suite (excluding the targets and the
layout-sensitive `cdata/divmod` row, the other 99 rows read +0.0170% geomean /
+0.0105% totals) and leaves the five-round full-suite total within 0.05%.

## Requirements

- Linux on x86-64 (what every recorded number was measured on)
- `make` and a C compiler (`gcc` built the reference tree), plus `bash`
- No network access: the external corpus is vendored

## Quick start

```sh
make -j"$(nproc)"   # build ./src/luajit
./check.sh          # the full gate: build + unit + regression + corpus
```

`./check.sh` exits 0 only when every stage passes and prints `check.sh: OK` as
its last line. It is the single pass/fail entry point used by CI.

### What `./check.sh` runs

| Stage | What runs | What it enforces |
| --- | --- | --- |
| Build | `make`, then `./src/luajit -e 'assert(1 + 1 == 2)'` | the VM builds and starts |
| Unit | every `test/unit/*.lua` | core language, `bit`, `jit` and FFI basics through the shared TAP helper |
| Regression | `test/regression/run.lua` | 157 files covering JIT/interpreter parity, closed-form properties and dispatch checks for the exact code the benchmarks time, plus gates for the harness itself |
| Corpus | `test/luajit-test/run.lua` | 504/508 vendored tests pass; the 4 allowlisted 2016-era expectations are documented, and a stale allowlist fails the build |

Each regression test runs in its own interpreter process, so a crash or a
global-state leak cannot affect the rest of the suite. The harness scripts are
tested too: `check.sh`, the regression runner, the benchmark driver, the report
script, the `-jv` parser, the unit suite and the corpus wrapper all have
regression tests that fail when they stop judging anything.

## Benchmarks

The suite has 24 benchmark files containing 103 benchmarks: numeric loops,
tables and table allocation, iterators, strings and patterns, string fast
functions, case/order, formatting, conversions, `unpack`, closures, coroutines,
calls (`pcall`/`xpcall`/vararg/tail call), metamethod dispatch, raw access,
reflection, bit operations (32- and 64-bit), FFI (structs, casts, allocation,
`memcpy`-family moves, reflection), I/O, the string buffer and its serializer,
int64 cdata arithmetic, and the standard algorithms.

```sh
./bench/run_bench.sh                             # markdown report, median of 5 runs
RUNS=10 ./bench/run_bench.sh                     # more samples
./bench/run_bench.sh numeric.lua                 # one file while iterating
./bench/run_bench.sh --append BENCH_LOG.md       # record a report
./bench/run_bench.sh --baseline BENCH_LOG.md     # fail on a regression
LUAJIT=/path/to/src/luajit ./bench/run_bench.sh  # measure a different build
```

Every benchmark prints `BENCH<TAB>name<TAB>milliseconds<TAB>checksum`, where
the checksum is a deterministic property of the workload, so a workload change
is visible even when the timing looks fine. The script also performs one `-jv`
run per file and reports trace starts and aborted recordings.

The health gate (`test/regression/tests/test_bench_suite.lua`) runs on every
`./check.sh` and pins the checksums, the benchmark inventory, per-file trace
ceilings, the exact root-loop trace shapes and a zero-unretried-abort budget.
`--baseline FILE` turns the report into a pass/fail check against any recorded
report, failing when a benchmark is more than `BASELINE_TOLERANCE` percent
slower (default 20%) plus `BASELINE_SLACK_MS` (default 0.5 ms), or when a
checksum changed. `bench/README.md` covers the workload conventions and how to
add a benchmark.

## Layout

| Path | Contents |
| --- | --- |
| `src/` | modified LuaJIT 2.1 VM: upstream `b82d612` plus the optimizations recorded in `SHOWCASE.md` and `BENCH_LOG.md` |
| `bench/` | benchmark files, shared driver `bench/lib/bench.lua`, `-jv` parser `bench/lib/jv.lua`, report script `bench/run_bench.sh` |
| `test/unit/` | TAP unit suite and its helper `test/unit/lib/tap.lua` |
| `test/regression/` | runner `test/regression/run.lua`, shared helpers, `test/regression/tests/` (157 files) |
| `test/luajit-test/` | vendored external corpus plus its allowlist wrapper |
| `doc/` | upstream LuaJIT documentation (`doc/luajit.html`) |
| `BENCH_LOG.md` | every recorded benchmark report and the measurement notes |
| `SHOWCASE.md` | honest upstream comparison, measurement pitfalls, findings |
| `TASKS.md` | optimization queue and the index of completed phases |
| `check.sh` | the single pass/fail entry point |

## Reading the numbers

Absolute times are host-specific: do not compare them across machines,
compilers, CPU governors, or even install paths (the same bytes can move a
tight loop by several percent because JIT code layout changes, and host timing
noise can occasionally spike individual rows). The build gate never uses
absolute times; it uses checksums and trace shapes. For performance
comparisons, run both builds interleaved at equal-length install paths, prefer
medians of several reports, inspect per-row spreads and checksums, and treat
small full-suite differences as noise unless a targeted workload and the full
suite agree.

`-jv` needs the version-matched `src/jit/*.lua` modules. The harness loads them
from the directory of the interpreter it runs, so
`LUAJIT=/other/build/src/luajit` uses that build's own modules instead of this
tree's.

## Documentation and license

`TASKS.md` is the queue and per-phase completion index, `BENCH_LOG.md` the
measured record, `SHOWCASE.md` the honest comparison with upstream,
`bench/README.md` the benchmark guide, and `test/luajit-test/VENDORED.md` the
corpus provenance (source, pinned commit, allowlist). Upstream documentation
ships as HTML in `doc/luajit.html`.

LuaJIT is free software under the MIT license, copyright (C) 2005-2026 Mike
Pall; see `COPYRIGHT` for the full notice. The harness is part of this
repository.
