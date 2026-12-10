# LuaJIT Benchmark & Diagnostics Log

All measurements are recorded with the environment and upstream revision below.
Re-run the same commands when comparing against a new baseline.

## Environment baseline

| Item | Value |
| --- | --- |
| Date | 2026-12-10 |
| Upstream | LuaJIT/LuaJIT `b82d612` (shallow clone) |
| Version | LuaJIT 2.1 (rolling; generated version string varies per build) |
| Compiler | gcc (Ubuntu 15.2.0-16ubuntu1) 15.2.0 |
| OS / arch | Linux, x86_64 |
| Build | `make -j$(nproc)` (default flags) |

## Smoke build check

`./check.sh` builds the tree, runs a trivial Lua sanity assertion, and executes
every `test/regression/*.lua` and `test/unit/*.lua` script. Result at bootstrap: **OK**.

## Unit tests

`test/unit/` is a deterministic, self-contained suite (no network required) that
is run by `./check.sh`. It uses the shared helper `test/unit/lib/tap.lua`.

| File | Covers | Assertions |
| --- | --- | --- |
| `test_core.lua` | control flow, goto, strings, tables, closures, varargs, metatables, coroutines, errors, math | 46 |
| `test_bit.lua` | `bit.*` operations | 13 |
| `test_ffi.lua` | `ffi.cdef`, structs, arrays, casts, `ffi.string`, cdata | 14 |
| `test_jit.lua` | `jit.status`/`flush`/`off`/`on`, hot-loop results, trace creation via `jit.util` | 28 |

Baseline total: **101 assertions, all passing**. The external
`LuaJIT/LuaJIT-test` corpus is not vendored: that repository does not exist
(HTTP 404), and the nearest candidate, `LuaJIT/LuaJIT-test-cleanup`, currently
reports 505/508 tests passing on this build. This is tracked as a follow-up in
`TASKS.md`.

## Benchmarks

`bench/run_bench.sh` builds a markdown report from every `bench/*.lua` file:

```sh
./bench/run_bench.sh                 # print report
RUNS=5 ./bench/run_bench.sh          # 5 timed runs, report median (default)
./bench/run_bench.sh --append BENCH_LOG.md
```

Each benchmark warms up once, then times a single deterministic workload and
asserts a known-good checksum. The runner repeats each file `RUNS` times and
reports the median; it also performs one `luajit -jv` run per file and counts
successful trace starts plus aborted trace recordings (`[TRACE --- ...]` /
`[ABORT ...]`). Trace counts are informational (they can vary with JIT state);
abort counts are the main diagnostics target for Phase 2.

Coverage:

| File | Benchmarks |
| --- | --- |
| `bench/numeric.lua` | integer/float loops, `bit` operations |
| `bench/table.lua` | array/hash access, object allocation |
| `bench/string.lua` | concatenation, substring search, formatting |
| `bench/coroutine.lua` | `coroutine.resume`/`yield`, `coroutine.wrap` |
| `bench/algorithms.lua` | sieve, quicksort, Fibonacci, matrix multiply, binary search |
| `bench/ffi.lua` | struct field access, `memcpy` C calls |

### Baseline (2026-12-10, `RUNS=5`)

Measured with the default build above; runtimes are CPU milliseconds.

| Benchmark | Median (ms) | Checksum |
| --- | ---: | ---: |
| algorithms/fib | 24.969 | 25000000 |
| algorithms/matmul | 13.667 | 5212 |
| algorithms/quicksort | 15.595 | 106426113807872 |
| algorithms/search | 21.311 | 59994 |
| algorithms/sieve | 27.069 | 216816 |
| coroutine/resume | 18.142 | 80000200000 |
| coroutine/wrap | 18.270 | 320000400000 |
| ffi/memcpy | 18.193 | 120 |
| ffi/struct_sum | 15.787 | 1200000000000 |
| numeric/bit_mix | 20.443 | 377065184 |
| numeric/float_mix | 19.081 | 125000011250000 |
| numeric/int_sum | 16.923 | 400000020000000 |
| string/concat | 19.372 | 4735200 |
| string/find | 15.343 | 12000000 |
| string/format | 20.554 | 3866680 |
| table/alloc_sum | 32.730 | 2000040000000 |
| table/array_sum | 24.729 | 200010000000 |
| table/hash_sum | 33.389 | 800400000 |

### Baseline JIT diagnostics (`-jv`, one run per file)

| File | Traces | Aborts |
| --- | ---: | ---: |
| algorithms.lua | 844 | 14 |
| coroutine.lua | 9 | 0 |
| ffi.lua | 6 | 0 |
| numeric.lua | 3 | 0 |
| string.lua | 8 | 0 |
| table.lua | 12 | 0 |

`algorithms.lua` is the first Phase 2 lead: its sieve/search/quicksort loops
produce hundreds of side traces and a double-digit number of aborted
recordings, dominated by "inner loop in root trace" and "call unroll limit
reached". Both the trace count and abort count vary between runs, so treat them
as qualitative diagnostics until Phase 2 makes them reproducible. All other
benchmark files record no aborts at baseline.
