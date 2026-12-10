# LuaJIT Autonomous Roadmap
This is a draft and must be expanded upon and revised.

## Phase 0: Bootstrap Repo & Baseline
- [x] Clone upstream LuaJIT (`https://github.com/LuaJIT/LuaJIT.git`) into the repository (preserving `.github/`, `AGENTS.md`, `TASKS.md`, `check.sh`), build `src/luajit`, and verify `./check.sh` passes. (vendored upstream `b82d612`, LuaJIT 2.1 rolling; see `BENCH_LOG.md`)
- [x] Vendor a self-contained LuaJIT unit-test suite (`test/unit/`: core, bit, jit, ffi) with a shared TAP-style helper and run it from `./check.sh`. (101 assertions, see `BENCH_LOG.md`)
- [ ] Vendor the external `LuaJIT/LuaJIT-test` corpus under `test/luajit-test/` and run its driver from `./check.sh`. **Blocked:** `LuaJIT/LuaJIT-test` returns 404; the nearest corpus (`LuaJIT/LuaJIT-test-cleanup`, 508 tests) has 3 failures on this build, so it needs a skip list before it can gate `check.sh`.

## Phase 1: Benchmark & Trace Diagnostics Harness
- [x] Create `bench/run_bench.sh` and core microbenchmarks (`bench/*.lua`) covering numeric loops, table operations, string manipulation, coroutines, many standard algorithms, and FFI calls, logging median runtime and `luajit -jv` trace/abort counts to `BENCH_LOG.md`. (18 benchmarks, median of 5 runs; baseline recorded 2026-12-10)
- [x] Add regression test runner in `test/regression/` executed by `./check.sh`. (runner `test/regression/run.lua` discovers `test/regression/tests/test_*.lua`, runs each in its own interpreter process; first test `test_jit_core.lua` asserts JIT/interpreter result parity, see `BENCH_LOG.md`)

## Phase 2: Targeted Optimizations & Regression Hardening
- [x] Audit `luajit -jv` trace aborts across `bench/*.lua`, document findings in `BENCH_LOG.md`, and add subtasks below for the top optimization opportunities. (2026-12-10: only `algorithms.lua` aborts; quicksort partition dominates, quicksort recursion hits the unroll limit, binary search adds one abort per run, sieve records none. Per-file abort-reason aggregation added to `bench/run_bench.sh`; totals vary 4-31 aborts / 271-1009 traces between runs, so reason classes and medians are the comparison basis.)
- [ ] Implement first targeted hotspot or trace-abort optimization with regression tests and verify improvement against baseline. (Pick from the audit subtasks below; recommended first: quicksort partition.)
  - [ ] Quicksort partition trace shape (`bench/algorithms.lua:21-24,29`): replace the `inner loop in root trace` / `leaving loop in root trace` aborts with a root partition trace plus side exits. Add regression tests over sorted, reverse-sorted, all-equal and duplicate-heavy arrays against the interpreter.
  - [ ] Recursive quicksort unroll limit (`bench/algorithms.lua:17-18`, 0-11 `call unroll limit reached` aborts per run): evaluate a small-range recursion cutoff / insertion sort and its effect on the `algorithms/quicksort` median and trace count. Guard with a sorted-input (worst-case depth) JIT/interpreter parity test.
  - [ ] Binary search inner loop (`bench/algorithms.lua:76-84`, one `inner loop in root trace` per run): make the search loop record as the root trace (or a real inner loop) instead of aborting the enclosing `for`. Add a `search_count` JIT/interpreter parity test covering misses and both range edges.
- [ ] Grow `test/regression/` beyond the JIT/interpreter parity test: add cases for each Phase 2 optimization and for the `algorithms.lua` trace-abort hotspots (sieve, quicksort, binary search).
