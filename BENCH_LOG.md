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

`./check.sh` builds the tree, runs a trivial Lua sanity assertion, runs every
`test/unit/*.lua` script, then the regression suite via
`test/regression/run.lua`, and finally the vendored external corpus via
`test/luajit-test/run.lua`. Result at bootstrap: **OK**.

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

## Regression suite

`test/regression/` guards semantics rather than individual library calls. The
runner `test/regression/run.lua` (invoked by `./check.sh`) discovers
`test/regression/tests/test_*.lua`, prints `==> running <file>` for each, runs
every file in its own interpreter process so a crash or global-state leak cannot
hide later failures, and exits non-zero if any file fails. A new case only needs
to be dropped into `test/regression/tests/`; no registration list or change to
`check.sh` is required.

Shared helpers live in `test/regression/lib/harness.lua`, which reuses
`test/unit/lib/tap.lua` and adds:

| Helper | Purpose |
| --- | --- |
| `h.jit_consistent(fn, label, ...)` | runs `fn` with the JIT off, then hot with the JIT on, and asserts identical results (this is the primary optimizer-safety check) |
| `h.trace_count([limit])` | counts live traces via `jit.util.traceinfo` |
| `h.assert_traced(fn, label)` | asserts `fn` produces at least one compiled trace |

| File | Covers | Assertions |
| --- | --- | --- |
| `test_jit_core.lua` | JIT/interpreter parity for integer and float loops, `bit.*`, string building, table insert/lookup/delete, loop edge cases; verifies the integer loop is actually traced | 7 |
| `test_quicksort.lua` | the benchmark's exact sort (`bench/lib/quicksort.lua`) on random, sorted, reverse-sorted, all-equal, duplicate-heavy and organ-pipe arrays; empty/single/two-element and sub-range edges; JIT/interpreter parity; verifies a trace is created | 32 |
| `test_binary_search.lua` | the benchmark's exact search (`bench/lib/binary_search.lua`): hits at both ends and the middle, misses below/above the range and in a hole, empty array, default `#t` bound; `count` against a linear scan and the interpreter; benchmark checksum; verifies traces are created | 14 |
| `test_sieve.lua` | the benchmark's exact sieve (`bench/lib/sieve.lua`): known `pi(n)` for `n` in 0-10000, every `n <= 400` cross-checked against trial division, JIT/interpreter parity at `n = 50000`, benchmark checksum, verifies a trace is created | 14 |
| `test_bench_suite.lua` | runs every `bench/*.lua` under `-jv` in a child process: all 18 benchmark checksums/inventory pinned, `traces >= 1`, per-file trace ceilings, documented abort budget for `algorithms.lua` (see the health-gate section) | 61 |

Baseline total: **5 files, 128 assertions, all passing** (~0.7 s for the gate).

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
`[ABORT ...]`), and aggregates the abort *reasons* (e.g. `inner loop in root
trace at algorithms.lua:23`) because the totals alone are too noisy to act on.
Trace counts are informational (they can vary with JIT state); abort reasons are
the main diagnostics target for Phase 2.

Coverage:

| File | Benchmarks |
| --- | --- |
| `bench/numeric.lua` | integer/float loops, `bit` operations |
| `bench/table.lua` | array/hash access, object allocation |
| `bench/string.lua` | concatenation, substring search, formatting |
| `bench/coroutine.lua` | `coroutine.resume`/`yield`, `coroutine.wrap` |
| `bench/algorithms.lua` | sieve, quicksort, Fibonacci, matrix multiply, binary search, `table.sort` with a Lua comparator |
| `bench/pattern.lua` | `string.gsub`, `string.gmatch`, pattern `string.match` |
| `bench/oop.lua` | method calls through `__index`, prototype-chain reads, `__add` arithmetic |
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

`algorithms.lua` is the first Phase 2 lead: its loops produce hundreds of side
traces and a double-digit number of aborted recordings (see the audit below).
Both the trace count and abort count vary between runs, so treat them as
qualitative diagnostics until Phase 2 makes them reproducible. All other
benchmark files record no aborts at baseline.

## Phase 2 trace-abort audit (`bench/algorithms.lua`, 2026-12-10)

Method: `LUA_PATH=src/?.lua ./src/luajit -jv bench/algorithms.lua 2>&1 >/dev/null`
five times, aggregating each recording abort by reason. To attribute aborts to
individual algorithms, each function (`sieve`, `sort_sum`/`quicksort`,
`search_count`) was also run alone in a scratch script. Line numbers below refer
to `bench/algorithms.lua` as of this audit.

### Attribution

| Algorithm | Lines | Abort reasons observed | Frequency |
| --- | --- | --- | --- |
| quicksort partition | 21-24, 29 | `inner loop in root trace at :22/:23`, `leaving loop in root trace at :23/:24/:29`, `loop unroll limit reached at :22` | every run, most aborts |
| quicksort recursion | 17-18 | `call unroll limit reached at :17` | 0-11 per run |
| binary search | 76-84 | `inner loop in root trace at :80` | 0-1 per run |
| sieve | 5-15 | none | 0 |
| fib, matmul | 46-70 | none | 0 |

Correction to the first baseline note: the aborts are **not** dominated by the
sieve. Sieve's inner `for j = i*i, n, i` loop is recorded cleanly (its loop
condition has no side exit worth aborting over). Quicksort's partition carries
nearly all abort traffic; the binary search contributes exactly one "inner loop
in root trace" per run when it manages to start a root trace at all.

Per-run totals for the whole file (same program, five processes):

| Run | Traces | Aborts | Dominant reasons |
| --- | ---: | ---: | --- |
| 1 | 271 | 4 | `inner loop in root trace` at partition :23 and search :80 |
| 2 | 484 | 7 | partition :22/:23, `call unroll limit` at :17 |
| 3 | 294 | 13 | partition :22/:23/:24, search :80 |
| 4 | 836 | 31 | `call unroll limit` at :17, partition :22/:23/:24/:29 |
| 5 | 503 | 21 | partition :22/:23/:24, search :80 |

The trace count (271-1009) and abort count (4-31) are not reproducible between
processes even though the benchmark checksums are: trace recording depends on
when hot loops cross their hotcount thresholds relative to GC/allocation
activity, and recursive quicksort re-enters the partition loop at different
depths. The **reason classes** are stable; only their multiplicities move. Any
optimization must therefore be judged on the reason classes (and on benchmark
medians), not on a single `Traces`/`Aborts` cell.

### Why these loops abort

- **Quicksort partition** (`while i <= j do while t[i] < pivot ... while t[j] >
  pivot ... end`): the recorder starts a root trace at the outer partition loop
  and then runs into the two inner scan loops. "Inner loop in root trace" means
  the recorder refuses to close the partition trace across a nested loop;
  "leaving loop in root trace" is the mirror-image abort when the scan exits the
  partition loop's range. The recursive calls (`quicksort(t, lo, j)` /
  `quicksort(t, i, hi)`) additionally hit the unroll limit (`call unroll limit
  reached at :17`) and occasionally the loop unroll limit on the scan.
- **Binary search** (`while lo <= hi do ... end` inside `for i = 1, searches`):
  the outer counted loop becomes the root trace and the search loop is an inner
  loop, so every search iteration aborts the outer recording at `:80`; the loop
  still executes interpreted/side-traced, which is why the benchmark is not
  pathologically slow.
- **Sieve**: the inner loop bound `i*i` is loop-invariant and the body has no
  data-dependent branch, so the recorder can emit a single inner-loop trace
  without abort.

### Derived Phase 2 subtasks

Ranked by estimated payoff; added to `TASKS.md`.

1. **Quicksort partition trace shape** (highest volume, all aborts): make the
   partition loop record as a root trace with side exits instead of aborting on
   the nested scans. Guard with regression tests over sorted, reverse-sorted,
   all-equal and duplicate-heavy inputs (the degenerate pivot cases are also
   where interpreter/JIT divergence would show up first).
2. **Recursive quicksort unroll limit**: measure whether a small-range insertion
   sort / recursion cutoff removes the `call unroll limit reached` aborts and
   the trace explosion (271-1009 traces is evidence of side-trace churn), then
   check the effect on the `algorithms/quicksort` median.
3. **Binary search inner loop**: restructure the search loop so it is the root
   trace (or a proper inner loop) rather than aborting the enclosing `for`.
   Regression-test `search_count` against the interpreter, including misses and
   the below-range/above-range edges.

## Phase 2 optimization 1: quicksort partition trace shape (2026-12-10)

Change: the Hoare partition in `bench/algorithms.lua` (two scan loops nested
inside `while i <= j do`) was replaced by a **single flat three-way partition
loop**, moved to `bench/lib/quicksort.lua` so the regression suite tests the
benchmark's exact sort. Values below the pivot move to the front, values above
move to the back, and values equal to the pivot stay in place:

```lua
while i <= gt do
  local v = t[i]
  if v < pivot then ... lt, i advance ...
  elseif v > pivot then ... gt retreats ...
  else i = i + 1 end
end
```

There are no nested loops, so the recorder can compile the partition as a root
trace with side exits at the three data-dependent branches. Equal elements never
enter the recursive calls, which keeps duplicate-heavy inputs linear.

### Result: abort reasons and trace volume

| Metric (`luajit -jv bench/algorithms.lua`) | Before | After (5 consecutive runs) |
| --- | ---: | ---: |
| `algorithms.lua` traces | 271-1009 | 165, 165, 165, 165, 165 |
| `algorithms.lua` aborts | 4-31 | 1, 1, 1, 1, 1 |
| quicksort abort reasons | partition `:22/:23/:24/:29`, recursion `:17`, loop unroll `:22` | **none** |
| remaining abort | binary search `:80` | binary search `:69` (pre-existing, see subtask 3) |

Quicksort now contributes zero aborted recordings; the only remaining abort is
the already-documented binary-search inner loop. The `call unroll limit
reached` aborts that came from tracing through the recursive calls also
disappeared with the new trace shape (re-check before implementing the recursion
cutoff subtask).

### Result: runtime

Checksum is unchanged (`106426113807872`), so the sorted multiset is identical.

`RUNS=5 ./bench/run_bench.sh`: `algorithms/quicksort` median **15.772 ms**
(baseline 15.595 ms; the difference is within run-to-run noise).

An interleaved 10-process comparison (same machine, same day) shows the new
partition is also more *stable*: the old bench ranged 14.903-26.194 ms with
median ~16.1 ms (JIT trace churn produced multi-ms outliers), while the new one
ranged 15.603-15.974 ms with median ~15.71 ms.

Degenerate-input check (scratch script, `n = 100000`, one warm-up call, CPU ms;
random is the mean of 10 timed calls, the rest a single call):

| Input shape | Hoare partition (before) | Three-way partition (after) |
| --- | ---: | ---: |
| random | 15.490 | 15.536 |
| sorted | 2.995 | 6.963 |
| reverse-sorted | 3.072 | 6.896 |
| all-equal | 3.016 | 0.781 |
| duplicate-heavy | 4.427 | 1.388 |

The new partition matches Hoare on the benchmark's random input, is much faster
when duplicates are common, and is slower but still `O(n log n)` on already
sorted/reverse-sorted input (median pivot avoids the quadratic case). The
benchmark itself only feeds random input.

Regression coverage: `test/regression/tests/test_quicksort.lua` (18 assertions)
checks random, sorted, reverse-sorted, all-equal and duplicate-heavy arrays
against `table.sort`, covers empty/single/two-element arrays and a sub-range,
asserts JIT/interpreter parity for every shape, and verifies the sort actually
creates a trace.

## Phase 2 optimization 2: binary search root trace (2026-12-10)

Change: `search_count` in `bench/algorithms.lua` ran the search in a `while`
loop **inside** a `for i = 1, searches` driver. The recorder made the counted
`for` the root trace and then aborted it once per run with
`inner loop in root trace` when it reached the nested search loop.

The workload now lives in `bench/lib/binary_search.lua` (shared with the
regression suite). Queries are driven by a tail-recursive helper that has **no
enclosing loop**, and the search `while` loop is inline in that helper, so it
records as the root trace itself:

```lua
local function search_queries(t, i, searches, modulus, n, hits)
  if i > searches then return hits end
  ...
  while lo <= hi do ... end          -- root trace, side exits at the branches
  return search_queries(t, i + 1, searches, modulus, n, hits)
end
```

The tail call keeps the driver stack-constant for 120,000 queries. `M.search`
remains the plain reusable lookup; the test checks the duplicated inlined logic
against it.

### Result: trace shape and aborts

`luajit -jv bench/algorithms.lua`, five consecutive runs:

| Metric | Before | After |
| --- | ---: | ---: |
| `algorithms.lua` traces | 165 | 165, 165, 168, 165, 165 |
| `algorithms.lua` aborts | 1 (`inner loop in root trace` at search loop) | **0, 0, 0, 0, 0** |
| search trace shape | aborted inside the driver `for` | root `loop` at `binary_search.lua:33` plus side exits `:37/:39/:44` |

With this change every `bench/*.lua` file records **zero aborted trace
recordings** in the five-run samples used at the time (`./bench/run_bench.sh`
prints "No aborted trace recordings"), so from here on a new abort *class* is a
regression signal. Correction (2026-12-10): zero aborts is not deterministic
over many runs — `bench/algorithms.lua` records exactly one abort in ~9% of
fresh processes, seen in the benchmark-suite health gate section at the end of
this log.

### Result: runtime

This is a diagnostics fix, not a speedup. The full `RUNS=5` report this day put
`algorithms/search` at **15.654 ms**, but the same report also shows large
machine-level drift on untouched benchmarks (sieve 27.1 -> 35.3 ms, matmul
13.7 -> 9.9 ms), so the earlier 21.311 ms baseline is not comparable.

A direct interleaved comparison in one process (old `for`-driven `search_count`
vs new tail-recursive `count`, `n = 10000`, `searches = 120000`, 10 timed calls
each, three separate processes) shows parity:

| Process | Old median (ms) | New median (ms) |
| --- | ---: | ---: |
| 1 | 15.521 | 15.693 |
| 2 | 15.532 | 15.590 |
| 3 | 15.431 | 15.707 |

So the value is the clean, abort-free trace baseline, not wall-clock gains.

Regression coverage: `test/regression/tests/test_binary_search.lua`
(14 assertions) checks `search` hits at the first/last/middle element, misses
below the range, above the range and in a hole, the empty array and the default
`#t` bound; compares `count` with a naive linear scan and with the interpreter
(`h.jit_consistent`); pins the benchmark checksum (`59994`); and requires that
both `count` and `search` actually compile.

## Regression hardening: sieve coverage (2026-12-10)

Change: the sieve in `bench/algorithms.lua` moved verbatim to
`bench/lib/sieve.lua`, so the regression suite can exercise the benchmark's
exact implementation (same pattern as `quicksort.lua` and
`binary_search.lua`). The loop shape is unchanged: the inner
`for j = i * i, n, i do composite[j] = true end` marking loop has a
loop-invariant bound and no data-dependent branch, which is why the Phase 2
audit found no aborts there.

This is test-only hardening, not an optimization. Verification:

- `./src/luajit -jv bench/algorithms.lua` still records **0 aborts**.
- `RUNS=5 ./bench/run_bench.sh` keeps the `algorithms/sieve` checksum at
  `216816` and reports "No aborted trace recordings". The median this run was
  35.669 ms, but the machine showed the same drift on untouched benchmarks as
  in the previous entry (baseline 27.069 ms was measured on a faster pass), so
  no runtime claim is made.
- `./check.sh` passes: 4 regression files, 53 assertions.

Regression coverage: `test/regression/tests/test_sieve.lua` (14 assertions)
pins the known prime counts for `n = 0, 1, 2, 3, 4, 10, 100, 1000, 10000`,
cross-checks the sieve against an independent trial-division reference for
every `n <= 400` (so a wrongly pinned constant would be caught), asserts
JIT/interpreter parity at `n = 50000` (reference count 5133), pins the
benchmark checksum `sieve(3000000) == 216816` and requires that the marking
loop actually compiles. This closes the "sieve still needs a case" item in
`TASKS.md`.

## Phase 2 evaluation: quicksort recursion cutoff (2026-12-10)

This closes the "recursive quicksort unroll limit" subtask. The question was
whether a small-range recursion cutoff (insertion sort) is still worth adding
after the single-loop partition, and what it does to the
`algorithms/quicksort` median and trace count.

### Current state: the unroll aborts are already gone

`luajit -jv bench/algorithms.lua`, eight consecutive processes after the
partition change: **165 traces / 0 aborts** in every run. The former
`call unroll limit reached` class no longer appears, confirming the note left
in `TASKS.md`.

### Method

Isolated workload mirroring `sort_sum(100000)` in `bench/algorithms.lua`
(LCG-filled array, one warm-up sort, then a second pass) to keep
`algorithms.lua`'s other benchmarks out of the trace count. The cutoff variant
is the same three-way partition with `if hi - lo < CUTOFF then insert_sort(...)`
at the top of each recursive call; `insert_sort` is a standard insertion sort
over the small range. Runtimes are the median of 10 interleaved timed sorts per
process (baseline and variant alternate to spread machine drift), three
processes per cutoff (CPU ms).

### Runtime: no measurable win

| Cutoff | Process medians, baseline vs variant (ms) |
| ---: | --- |
| 4 | 11.108/11.243, 11.071/11.262, 11.091/11.303 |
| 8 | 11.063/11.322, 11.091/11.394, 11.082/11.261 |
| 12 | 11.082/11.031, 11.096/11.055, 11.105/11.046 |
| 16 | 11.077/11.245, 11.096/11.230, 11.067/11.212 |
| 24 | 11.047/10.992, 11.105/11.025, 11.088/11.022 |

Every pair is within ~2%, and the sign flips with the cutoff (small cutoffs are
slower, 12/24 marginally faster), so this is noise rather than an effect.

### Trace diagnostics: the cutoff makes them worse

`luajit -jv` on the isolated workload, traces / aborts per process:

| Cutoff | Run 1 | Run 2 | Run 3 |
| ---: | ---: | ---: | ---: |
| none (current) | 120 / 0 | 120 / 0 | 120 / 0 |
| 4 | 164 / 15 | 161 / 16 | 178 / 11 |
| 8 | 179 / 9 | 188 / 6 | 183 / 8 |
| 12 | 229 / 1 | 116 / 1 | 199 / 0 |
| 16 | 199 / 0 | 203 / 1 | 202 / 1 |
| 24 | 93 / 0 | 133 / 3 | 119 / 3 |
| 32 | 112 / 2 | 116 / 3 | 98 / 2 |

The baseline is the only shape with *both* a stable count and zero aborts. The
cutoff's nested insertion loops re-introduce the previously eliminated abort
classes: aggregated over four runs each, cutoff 4 produced `leaving loop in
root trace` at the insertion loop and `inner loop in root trace` at the
partition loop, and cutoff 24 produced the same `inner loop in root trace` at
the partition loop. A few cutoff sizes sometimes show fewer traces, but they
buy that with aborted recordings, i.e. partially interpreted code.

### Decision

**Do not add a quicksort cutoff.** It does not speed up the benchmark, does not
reliably reduce traces, and regresses the abort-free trace baseline that the
earlier Phase 2 work established. `bench/lib/quicksort.lua` is unchanged.

### Regression coverage

`test/regression/tests/test_quicksort.lua` grew from 18 to **27 assertions**:

- deep-recursion parity on 20,000-element already-sorted and reverse-sorted
  arrays (the worst-case recursion depth this subtask was concerned about),
  checked against `table.sort` and the interpreter;
- a small-range sweep that sorts every size `0..32` for all five shapes, so an
  insertion-sort cutoff (or any other size-dependent special case) cannot be
  added later without keeping these boundary sizes identical to the reference.

`./check.sh` passes with the new suite (4 files / 62 assertions).

## Phase 2 optimization 3: explicit-stack quicksort (2026-12-10)

This closes the "quicksort recursion side-trace volume" subtask. Even after the
partition and unroll fixes, a standalone 100k-element sort recorded ~120 traces
because recursive calls are traced at many different points. Three candidate
shapes were measured with the two required metrics: `luajit -jv
bench/algorithms.lua` trace count and the `algorithms/quicksort` median.

Variants (each linked into a private copy of `bench/` so the numbers describe
the real benchmark file):

| Variant | Shape |
| --- | --- |
| baseline | current two-way recursion over the flat three-way partition |
| pure | recurse into the smaller half and tail-call the larger half (no enclosing loop, so the partition stays the only loop) |
| stack | explicit range stack, no recursion at all (**adopted**) |
| stacksmall | explicit stack that pushes the larger range first to bound stack growth (extra size branch) |

A small-range insertion-sort cutoff was not retried; the earlier evaluation
already showed it adds aborts and does not reduce traces (see above).

### Trace volume

`luajit -jv bench/algorithms.lua`, two or more processes per variant. Traces are
the `[TRACE <n> ...]` lines, aborts are `[TRACE --- ...]` / `[ABORT ...]`:

| Variant | Traces per process | Aborts | Abort reasons |
| --- | --- | ---: | --- |
| baseline | 163, 165 | 0-5 | `inner loop in root trace` at the partition loop |
| pure | 79, 79 | 2 | `inner loop in root trace` at the partition loop |
| stack | 52, 52, 52, 52, 52 | **0** | none |
| stacksmall | 72, 72, 72 | 3 | `inner loop in root trace` |

The recursive shapes are *not* deterministic: the recorder sometimes starts a
root trace from inside a recursive call (at the function line) and aborts when
it reaches the partition loop. That is exactly the side-trace churn this
subtask targeted. The explicit stack keeps the partition loop as the only
*hot* loop, so the count is stable at 52 in the five-run samples and every
recording completed. Correction (2026-12-10): the stack drain is still a
second loop, so in ~4% of fresh processes it becomes the root trace first and
the partition loop aborts the recording; see the benchmark-suite health gate
section at the end of this log.

All other benchmark files are unaffected: `coroutine.lua` 9, `ffi.lua` 6,
`numeric.lua` 3, `string.lua` 8, `table.lua` 12 traces, each 0 aborted
recordings across 15 fresh processes per file, so the other files keep a
deterministic abort-free baseline.

### Runtime: `algorithms/quicksort` median

Nine interleaved runs of the real benchmark file per variant (same process
layout, four variants alternated; CPU ms):

| Variant | Range | Median |
| --- | ---: | ---: |
| baseline | 12.265-12.365 | 12.324 |
| pure | 12.038-12.119 | 12.065 |
| stack | 12.078-12.480 | 12.095 |

The explicit stack is ~1.8% faster than the recursive baseline on the benchmark
workload; it is within 0.3% of the smaller-first recursion variant (the one
12.480 ms sample is an outlier, the other eight are 12.06-12.19 ms). An
in-process comparison (one warm-up sort, then the median of 10 timed sorts in
three separate processes) agrees: baseline 12.10 ms, pure 11.95 ms, stack
12.01 ms.

The `RUNS=7 ./bench/run_bench.sh` report after the change gives
`algorithms/quicksort` **12.101 ms** with the unchanged checksum
`106426113807872`, and "No aborted trace recordings".

### Degenerate inputs

Second sort of an already-sorted 100k array (so the partition runs the full
O(n log n) path), median of three interleaved processes (ms):

| Shape | baseline | pure | stack |
| --- | ---: | ---: | ---: |
| random (re-sorted) | 4.47 | 4.30 | 4.35 |
| sorted | 5.97 | 5.75 | 6.12 |
| reverse-sorted | 5.93 | 5.74 | 6.10 |
| all-equal | 0.28 | 0.27 | 0.27 |
| duplicate-heavy | 0.85 | 0.85 | 0.87 |

The explicit stack is ~2.5% slower than the recursion on already-sorted input
(the range-table stores cost a little), still faster than the original baseline
on unsorted input, and equal on the duplicate cases.

### Range-stack occupancy

Peak number of pending `(lo, hi)` pairs for `n = 100000` (instrumented copy,
sorted afterwards):

| random | sorted | reverse | all-equal | organ pipe | sawtooth |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 19 | 17 | 17 | 2 | 329 | 14 |

The median-of-middle pivot keeps sorted/reverse balanced. The organ-pipe
pattern (`t[i] = |i - n/2|`, the case the new regression shape models) gives
maximally unbalanced partitions and is the worst practical occupancy, still
only 329 pairs. The table is allocated once per `quicksort` call and holds
`O(log n)` ranges on the benchmark input; empty ranges are pushed and skipped
by the `lo < hi` guard. Being non-recursive, the sort also cannot overflow the
C stack on adversarial inputs that would drive a recursion-based pivot deep.

### Decision

**Adopt the plain explicit-stack sort.** It is the only variant with both a
deterministic, much lower trace count (52 vs 163-165) and zero aborted
recordings, and it is slightly faster than the recursive baseline on the
benchmark. The smaller-first recursion variant was rejected because it
re-introduces two aborts per run; the size-balanced push order was rejected
because its extra branch produced more traces and three aborts; the insertion
cutoff was already rejected. `bench/lib/quicksort.lua` now contains the
explicit-stack implementation.

### Regression coverage

`test/regression/tests/test_quicksort.lua` grew from 27 to **32 assertions**:
a new `organ_pipe` shape is checked against `table.sort`, for JIT/interpreter
parity, for every size `0..32`, and at 20,000 elements (where it is added to
the deep-shape guard because it maximizes pending ranges). The existing deep
sorted/reverse and degenerate-shape cases now exercise the non-recursive
implementation unchanged.

`./check.sh` passes: 4 regression files / 67 assertions, 101 unit assertions.

## External test corpus gate: LuaJIT-test-cleanup (2026-12-10)

This closes the last unchecked Phase 0 item, which was blocked on the missing
`LuaJIT/LuaJIT-test` repository (still HTTP 404) and on the three failures the
nearest corpus reports on this build.

### What was vendored

`test/luajit-test/` is the `test/` subtree of `LuaJIT/LuaJIT-test-cleanup` at
commit `014708b` (2016-10-19), unmodified; `test/luajit-test/VENDORED.md`
records the source, commit, license note and excludes the upstream `bench/`
tree. The corpus index selects **508 tests**: `lang/`, `lib/` (including
`lib/ffi` and the bytecode-dump cases under `bc/`), `computations.lua`,
`trace/` (trace-start/abort expectations) and `opt/` (the optimizer corpus:
sink, DSE, fold, fwd, loop). It needs no network, no writable cwd and no
`$HOME`; a full run takes ~0.3 s.

### Why there is a skip list, and how it is expressed

The three failures are 2016-era expectations that LuaJIT 2.1 has since changed,
not defects in this tree:

| Test (`lib/contents.lua`) | Failure | Cause |
| --- | --- | --- |
| `pre-5.2 math` (line 58) | `assert(math.mod)` | `math.mod` alias removed in LuaJIT 2.1 |
| `pre-5.2 string` (line 72) | `assert(string.gfind)` | `string.gfind` alias removed in LuaJIT 2.1 |
| `pre-5.2 table` (line 80) | exact table contents | `table.move` added in LuaJIT 2.1 |

Expected failures are keyed by **test name** in
`test/luajit-test/known_failures.lua`, not by the corpus driver's positional
test numbers (363/365/366 today, but they shift as soon as the corpus changes).
`test/luajit-test/run.lua` runs the driver once with `--quiet` (which makes it
print only failures), then:

- fails if a failure is **not** in the allowlist (new regression),
- fails if an allowlisted test **starts passing** (stale allowlist, so the list
  cannot silently rot),
- fails if the reported test count differs from the pinned `EXPECTED_TESTS`
  (508), so a corpus update is always noticed.

Both failure directions were checked by temporarily editing the allowlist: a
removed entry produced `1 unexpected failure(s): lib/contents.lua --- pre-5.2
math`, and an extra entry produced `allowlist is stale, these now pass:
lib/contents.lua --- base`.

### Result

`./src/luajit test/luajit-test/run.lua` prints

```
luajit-test: 505/508 passed, 3 known failure(s)
```

and exits 0; `./check.sh` now runs unit tests (101 assertions), the regression
suite (4 files / 67 assertions) and this corpus, then prints `check.sh: OK`.
This is test hardening only — no benchmark numbers change, and the `-jv`
baseline for `bench/*.lua` is untouched (see the health-gate section below for
the correct reading of that baseline).

## Regression hardening: benchmark-suite health gate (2026-12-10)

This adds `test/regression/tests/test_bench_suite.lua`, which runs every
`bench/*.lua` once under `luajit -jv` in a child process and gates `./check.sh`
on the health of the benchmark suite instead of only on the algorithm
libraries. It also corrects the "zero aborts" claims above: over 85 fresh
processes, `bench/algorithms.lua` recorded exactly one aborted recording in
8 runs (~9%), never more than one per run.

### What the gate asserts (61 assertions, ~0.7 s)

For each of the six benchmark files:

| Check | Why |
| --- | --- |
| child exits 0 | every benchmark's own checksum assertion passed (`bench/lib/bench.lua` raises on a mismatch) |
| exactly the expected benchmark names and checksums (18 total) | workload sizes cannot drift silently and the report cannot be emptied |
| `traces >= 1` | the file really ran under the recorder; a JIT-less run would make the abort checks vacuous |
| traces <= per-file ceiling | the pre-Phase-2 churn (163-1009 traces for `algorithms.lua`) fails the gate |
| aborts limited to the documented reasons, at most 2 | a *new* abort class (or a sieve/unroll abort) fails immediately |
| the other five files: zero aborts | those files are deterministically clean (15 fresh processes each) |

`-jv` needs `src/jit` on `package.path`; without it `luajit` exits 1 with
`unknown luaJIT command or jit.* modules not installed`. The gate injects
`LUA_PATH=<repo>/src/?.lua;;` into the child environment itself, and the
`traces >= 1` check stays as defense in depth for a build where `-jv` loads but
records nothing.

### The residual, non-deterministic aborts

Method: `LUA_PATH=src/?.lua ./src/luajit -jv bench/algorithms.lua` in 85 fresh
processes (25 + 60), parsing the `[TRACE --- ...]` lines (one process per run,
never reusing JIT state).

| Abort (trace start -- reason) | Occurrences |
| --- | ---: |
| `quicksort.lua:24 -- inner loop in root trace at quicksort.lua:32` (stack-drain loop becomes root, partition loop is nested) | 3 |
| `inner loop in root trace at binary_search.lua:34` (a driver-loop root reaches the search loop) | 4 |
| `binary_search.lua:33 -- leaving loop in root trace at binary_search.lua:29` (search loop root, tail-recursive query transition leaves it) | 1 |

That is 8 aborting runs out of 85 (~9%), and no run recorded two aborts. The
other five benchmark files recorded **zero** aborted recordings in 15 fresh
processes each, with stable trace counts: `coroutine.lua` 9, `ffi.lua` 6,
`numeric.lua` 3, `string.lua` 8, `table.lua` 12.

Why this is non-deterministic: both residual cases have two loops in one traced
call graph. Whichever loop crosses its hot count first becomes the root trace;
when the recorder then reaches the other loop it cannot record a nested loop
and aborts the recording (`inner loop in root trace`), and the tail-recursive
query transition can instead produce `leaving loop in root trace`. Trace/GC
timing decides the winner, so the reason *classes* are stable but the rate is
not. This is the same effect the Phase 2 audit described for the recursive
sort; the explicit stack reduced it from 0-5 aborts to ~0.04 per run but did
not remove the second loop.

### Result of the gate

- `./check.sh` passes: 101 unit assertions, **5 regression files / 128
  assertions**, 505/508 vendored corpus tests, `check.sh: OK` in ~4.7 s.
- 20 consecutive gate runs passed; the ~9% algorithms abort rate fits inside
  the per-run budget of 2.
- Mutation checks: an injected `sieve.lua` abort failed with `algorithms.lua:
  no undocumented abort reasons: expected 0, got 1`, while an injected real
  quicksort abort passed; pointing the gate's `LUA_PATH` at a missing directory
  failed at the exit-status assertion.
- Observed trace counts used for the ceilings: `algorithms.lua` 50-60 (aborting
  runs record extra side traces), the other files as listed above. Ceilings are
  120 / 20 / 16 / 12 / 20 / 30 (algorithms / coroutine / ffi / numeric /
  string / table). The algorithms ceiling and abort allowlist were tightened
  later when the flat binary-search driver removed one abort family — see
  "Flat binary-search query driver" below.

### Rejected fixes for the residual aborts

A single flat state-machine loop (stack drain and partition in one loop) would
make aborts structurally impossible. It was measured on the isolated
100k-element LCG sort (the `sort_sum` workload), median of 9 interleaved A/B
pairs of 5 sorts each, checksum-verified:

| Merged-loop shape | Current | Merged | Delta |
| --- | ---: | ---: | ---: |
| flag tested first (`if scan then if i <= gt ...`) | 10.94 ms | 11.31 ms | +3.4% |
| reordered flag, hot path identical to the partition loop | 13.62 ms | 20.03 ms | +47% |
| no-flag state machine | 11.59 ms | 19.27 ms | +66% |

The flag-first variant is the cheapest but still costs twice the ~1.8% the
explicit stack gained, so it was rejected: a diagnostics improvement is not
worth a benchmark regression. Extracting the partition into its own function
(the stack loop calls `partition`) still aborted in 1 of 40 fresh processes,
confirming that the recorder follows Lua calls into the callee's loop either
way.

That rejection was later overturned by a cheaper shape: if the partition's
own exit test (`i > gt`) doubles as the range-bookkeeping branch instead of a
separate flag test, the merged loop is free. See "Single-loop quicksort" at the
end of this file.

A flattened binary-search driver (query transition and search step in one loop)
matched the checksum (`59994`) and measured only 15.54 -> 15.58 ms (+0.4%), so
it is a viable follow-up that would remove one abort family; it is left
unchecked in `TASKS.md` for a later iteration.

## Flat binary-search query driver (2026-12-10)

Implemented the follow-up: `bench/lib/binary_search.lua`'s `M.count` no longer
drives queries from a tail-recursive helper. It is now one flat loop whose
`lo <= hi` arm performs a search step (advancing to the next query and resetting
the bounds on a hit) and whose other arm advances to the next query on a miss.
The function therefore contains exactly one loop: neither the old
`inner loop in root trace` family (search loop nested in the driver) nor the
`leaving loop in root trace` family (tail-recursive transition leaving the
search loop) is reachable. `M.search` is unchanged and the duplicate lookup
logic is still cross-checked against it.

### Abort measurements

Each sample is a fresh `LUA_PATH=src/?.lua ./src/luajit -jv
bench/algorithms.lua` process.

| Version | Processes | binary_search aborts | quicksort aborts |
| --- | ---: | ---: | ---: |
| tail-recursive driver (before) | 100 | 3 | 9 |
| flat loop (after) | 200 + 60 | **0** | 16 + 5 |

So the binary-search family is gone (0/260) and the only residual family is
the quicksort stack-drain/partition pair at ~8% of runs. Trace counts with the
flat driver: 48-50 on clean runs, 57-58 when the quicksort abort fires (the
aborting run records extra side traces). The `algorithms/search` checksum is
unchanged at `59994`.

### Runtime cost

The isolated search workload (`n = 10000`, `searches = 120000`, best of 3 calls
per process) was A/B measured with 15 interleaved process pairs, each loading
the old and new module:

| Version | Median |
| --- | ---: |
| tail-recursive driver | 15.49 ms |
| flat loop | 15.67 ms |

That is **+1.1%**, higher than the +0.4% estimate made with fewer samples
before this change, but still far below the +3.4% that made the merged
quicksort loop unacceptable. The trade was accepted because it removes an
entire non-deterministic abort family and lets the health gate become
strictly tighter.

### Health-gate tightening

`test/regression/tests/test_bench_suite.lua` now enforces:

- `algorithms.lua` abort budget **1** (was 2; no run in 285 has ever recorded
  two aborts),
- the abort allowlist is only `quicksort.lua:` with reason `inner loop in root
  trace`; `binary_search.lua:` and the reason `leaving loop in root trace` were
  removed (the latter was only produced by the deleted tail-recursive driver),
- the `algorithms.lua` trace ceiling drops from **120 to 72** (twice the
  worst observed 57-58, still far below the pre-Phase-2 163-1009 churn).

`test/regression/tests/test_binary_search.lua` grew from 13 to 17 assertions:
besides the existing linear-scan comparison it now cross-checks `M.count`
against `M.search` on a small array and pins the zero-query and few-query
boundary workloads (the flat loop's transition arm). `./check.sh` therefore
runs 5 regression files / **132** assertions.



## Single-loop quicksort (2026-12-10)

Adopted the last structural fix from the Phase 3 trace work: `bench/lib/quicksort.lua`
now contains exactly one loop. The explicit range stack is still there, but the
stack drain is no longer a loop of its own. The partition step is the loop body,
and its natural end (`i > gt`) is also the range-bookkeeping step: push the
non-empty children, pop the next pending range and re-arm `pivot`/`lt`/`gt` in
the same iteration. Before, whichever of the two loops (drain at the old line
24, partition at the old line 31) reached its hot count first became the root
trace; when the recorder then reached the other loop it aborted with
`inner loop in root trace` (~8% of fresh processes in the original sample).

### Why the earlier merged-loop rejections do not apply

The merged shapes measured in the Phase 3 audit put the drain behind a separate
flag test in the loop head (`if scan then ...`), or reordered the hot path; they
cost +3.4%, +47% and +66%. The done-test shape here does not add a test to the
hot path: the loop is `while true`, the three-way partition body is unchanged,
and the `i > gt` comparison that the old inner loop used as its continuation
test now doubles as the "partition finished" branch. Only the
once-per-partition bookkeeping moved into that branch, so `pivot`/`lt`/`i`/`gt`
stay in locals and the hot path is byte-for-byte the old partition body.

An alternative was tried and rejected: keep the two-loop driver but mark it
`jit.off` and extract the partition into a function, expecting the partition
loop to record as a clean root. It does not work: `-jv` then prints `JIT
compilation disabled for function` for every exit back into the driver, plus
`fallback to interpreter` traces — a new abort class and several fresh traces
per sort. Discarded.

### Measurements

Absolute runtimes on this machine are ~19.8 ms for `algorithms/quicksort` (the
Phase 2 numbers, ~11 ms, came from different measurement runs), so only
interleaved A/B process pairs are comparable.

| Metric | Two-loop (before) | Single loop (after) |
| --- | ---: | ---: |
| isolated 100k LCG sort, mean of 15 process pairs | 19.571 ms | 19.634 ms (+0.3%) |
| `bench/algorithms.lua` quicksort, median of 15 process pairs | 19.796 ms | 19.807 ms (+0.06%) |
| same, mean | 19.813 ms | 19.914 ms (+0.5%) |
| root loop traces per run (`-jv`) | 2 (`quicksort.lua:24`, `:31`) | **1** (`quicksort.lua:29`) |
| aborted recordings, fresh processes | 0/260 this session (8% in the original sample) | **0/300** |
| traces per `bench/algorithms.lua` run | 49-50 | 59-61 |

`bench/run_bench.sh` with `RUNS=7` reports 19.792 ms for `algorithms/quicksort`,
61 traces / 0 aborts for `algorithms.lua` and zero aborts for the other five
files.

The trace count rises by ~11 side traces because the done-test branch adds
data-dependent guards (`lt - 1 > lo`, `gt + 1 < hi`, `top == 0`) that the old
inner loop did not have. That is still far below the Phase 2 churn
(163-1009 traces) and below the gate ceiling.

Note: the two-loop abort could not be reproduced on this machine (0/260 fresh
`bench/algorithms.lua` processes), which is exactly why the fix is judged by
the structural trace shape instead of by abort rates.

### Regression coverage and gate changes

`test/regression/tests/test_bench_suite.lua` now:

- asserts **zero** aborted recordings for every benchmark file. The abort
  allowlist (and its only `quicksort.lua:` entry) is gone; the binary-search
  family had already been removed with its flat driver,
- asserts that `bench/algorithms.lua` records **exactly one** root loop trace
  mentioning `quicksort.lua` (`[TRACE n quicksort.lua:29 loop]`), pinning the
  one-loop shape rather than only the result. Mutation-checked by putting the
  old two-loop implementation back: it fails with
  `algorithms.lua: quicksort records exactly one root loop trace: expected 1, got 2`,
- raises the `algorithms.lua` trace ceiling from 72 to 78 (observed 59-61, so
  ~1.3x headroom; still less than half of the pre-Phase-2 minimum of 163).

The gate passed 25/25 consecutive runs. `test_quicksort.lua` keeps its 32
assertions: all correctness, degenerate-shape, deep-stack and JIT/interpreter
parity checks are unchanged; only the comments were updated to match the new
stack semantics (sorted/reverse input now produces the deepest pending-range
stack, `organ_pipe` the smallest). The regression suite is 5 files /
127 assertions.



## Numeric benchmark parity coverage (2026-12-10)

First slice of the Phase 3 task "extend JIT/interpreter parity coverage to the
non-algorithmic workloads". The benchmark hot loops moved from `bench/numeric.lua`
into `bench/lib/numeric.lua`, and `bench/numeric.lua` is now a thin caller of
`numeric.int_sum`, `numeric.float_mix` and `numeric.bit_mix` at the original
sizes. This follows the sieve/quicksort/binary-search pattern: the regression
test loads the exact module the benchmark times instead of a re-typed copy.

- All three benchmark checksums are unchanged
  (`400000020000000`, `125000011250000`, `377065184`).
- `luajit -jv bench/numeric.lua` records exactly three root loop traces
  (`numeric.lua:17`, `:26`, `:37` in the module), one per workload, with no
  aborts. That is the same shape as before the move; the health gate's
  `numeric.lua` ceiling of 12 traces and zero-abort rule still hold.
- Runtime is unchanged within run-to-run noise (one `RUNS=5` sample of
  `bench/numeric.lua`: 21.9 / 24.6 / 26.4 ms for `int_sum` / `float_mix` /
  `bit_mix`, matching the pre-move sample).

### New `test/regression/tests/test_numeric.lua` (25 assertions)

- `int_sum`: pins `n = 0, 1, 2, 10, 1000` and cross-checks every `n <= 200`
  against the closed form `n * (n + 1)`.
- `float_mix`: cross-checks every `n <= 200` against the exact closed form
  `floor(0.25n + 0.3125n(n+1))` (all terms are dyadic at these sizes, so the
  comparison is exact) and pins `n = 1000`.
- `bit_mix`: pins prefixes at `n = 0, 1, 2, 3, 10, 100, 1000, 2000` against
  values produced by an independent Python 32-bit rotate/xor/mask reference,
  which catches a wrong rotation direction or a missing final mask.
- JIT/interpreter parity via `h.jit_consistent` at `n = 20000` for all three
  loops, and `h.assert_traced` for each loop so the parity comparison cannot
  silently run only in the interpreter.

`./check.sh` now runs 6 regression files / 152 assertions. The remaining
families (table, string, coroutine, ffi) are split into per-family subtasks in
`TASKS.md`.



## Table benchmark parity coverage (2026-12-10)

Second slice of the Phase 3 task "extend JIT/interpreter parity coverage to the
non-algorithmic workloads". The three table workloads moved verbatim from
`bench/table.lua` into `bench/lib/table.lua` (`array_sum`, `hash_sum`,
`alloc_sum`), and `bench/table.lua` is now a thin caller at the original sizes.
As with numeric/sieve/quicksort/binary-search, the regression test loads the
exact module the benchmark times.

- All three benchmark checksums are unchanged
  (`200010000000`, `800400000`, `2000040000000`).
- `luajit -jv bench/table.lua` still records 12 traces / 0 aborts. The loops are
  unchanged, only their enclosing function locals moved into the module; the
  health gate's `table.lua` ceiling of 30 traces and zero-abort rule still hold.
- A `RUNS=3` sample of the full suite gives `table/array_sum` 31.949 ms,
  `table/hash_sum` 42.881 ms and `table/alloc_sum` 42.165 ms, consistent with
  earlier table samples (`~32 / ~44 / ~42 ms`), i.e. no measurable change.

### New `test/regression/tests/test_table.lua` (26 assertions)

- Pins small values for all three loops, including the zero-round and
  zero-element edges.
- Cross-checks a `rounds = 0..5` x `n = 0..100` grid against closed forms
  instead of another copy of the loops:
  `array_sum`/`hash_sum` = `rounds * n(n + 1) / 2`, `alloc_sum` =
  `rounds * n(n + 2)`. All products are well below 2^53, so the comparisons are
  exact. The hash loop is included so a broken string-key path (e.g. a wrong
  key shape that collides for all `i`) cannot pass unnoticed.
- JIT/interpreter parity via `h.jit_consistent` at `20x2000`, `10x200` and
  `20x2000` respectively, with the expected value supplied from the closed form
  so a parity pass cannot hide a wrong result.
- `h.assert_traced` for each loop, so the parity checks cannot silently run only
  in the interpreter.

`./check.sh` now runs 7 regression files / 177 assertions. The remaining
families (string, coroutine, ffi) stay as per-family subtasks in `TASKS.md`.



## String benchmark parity coverage (2026-12-10)

Third slice of the Phase 3 task "extend JIT/interpreter parity coverage to the
non-algorithmic workloads". The `concat_rounds`, `find_rounds` and
`format_rounds` loops plus the shared 10 KB `haystack` moved verbatim from
`bench/string.lua` into `bench/lib/string.lua`, and `bench/string.lua` is now a
thin caller at the original sizes. As with the other families, the regression
test loads the exact module the benchmark times.

- All three benchmark checksums are unchanged (`4735200`, `12000000`,
  `3866680`).
- `luajit -jv bench/string.lua` records the same 8 traces / 0 aborts before and
  after the move, in 10/10 fresh processes each. That is still well under the
  health gate's `string.lua` ceiling of 20 traces and its zero-abort rule.
- Process runtime is unchanged: 15 interleaved runs of the whole benchmark
  against the pre-move file (`git show HEAD:bench/string.lua`) give a 153 ms
  median for both; a `RUNS=3` suite sample reports 24.880 / 22.168 / 26.381 ms
  for concat / find / format, matching earlier string samples.

### New `test/regression/tests/test_string.lua` (26 assertions)

- Pins the haystack (`string.rep("abc123xyz,", 1000)`, 10000 bytes), so a
  changed block count or needle in the library cannot silently move the search
  total.
- Pins small values for all three loops, including the zero-round and
  zero-element edges.
- Cross-checks whole ranges against independent byte-length models instead of
  another copy of the loops:
  - `concat_rounds` on a `rounds = 0..5` x `n = 0..100` grid against
    `rounds * (4n + decimal digits of 1..n + n - 1)`,
  - `find_rounds` on `rounds = 0..5` against `rounds * 1000 matches * 6 bytes`
    (one `123xyz` per block, none crossing a block boundary),
  - `format_rounds` for `n = 0..300` against
    `sum(#i + 9 + #floor(i/2))`, because `%.2f` always renders `i * 0.5` as
    `floor(i/2)` plus `.00`/`.50`.
- JIT/interpreter parity via `h.jit_consistent` at `5x300` (11455 bytes),
  `3` scans (18000 bytes) and `2000` records (30676 bytes), with the expected
  value supplied from the models above so a parity pass cannot hide a wrong
  result.
- `h.assert_traced` for each loop, so the parity checks cannot silently run only
  in the interpreter.

`./check.sh` now runs 8 regression files / 205 assertions. The remaining
families (coroutine, ffi) stay as per-family subtasks in `TASKS.md`.

## Coroutine benchmark parity coverage (2026-12-10)

Fourth slice of the Phase 3 task "extend JIT/interpreter parity coverage to the
non-algorithmic workloads". The `resume_sum` and `wrap_sum` loops moved verbatim
from `bench/coroutine.lua` into `bench/lib/coroutine.lua`, and
`bench/coroutine.lua` is now a thin caller at the original sizes. As with the
other families, the regression test loads the exact module the benchmark times.

- Both benchmark checksums are unchanged (`80000200000`,
  `320000400000`).
- `luajit -jv bench/coroutine.lua` records the same 9 traces / 0 aborts before
  and after the move, in 10/10 fresh processes each. That is still well under
  the health gate's `coroutine.lua` ceiling of 20 traces and its zero-abort
  rule. Moving the loop bodies also moves the line numbers in the trace
  diagnostics (`coroutine.lua:19-38` instead of `:7-24`), which the gate does
  not pin.
- Runtime is unchanged within noise: 7 interleaved runs of the whole benchmark
  against the pre-move file (`git show HEAD:bench/coroutine.lua`) give medians
  of 24.245 -> 23.837 ms for `coroutine/resume` and 23.626 -> 24.059 ms for
  `coroutine/wrap` (-1.7% / +1.8%, i.e. the run-to-run spread of this
  coroutine-heavy workload).

### New `test/regression/tests/test_coroutine.lua` (16 assertions)

- Pins small values for both drivers, including `n = 0`, which exercises the
  "first resume already reports dead" arm of `resume_sum` and the zero-trip
  driver loop in `wrap_sum`.
- Cross-checks every `n = 0..200` against `n(n + 1) / 2`, computed independently
  of the loops. Both drivers yield 1..n exactly once, so any wrong yield count
  or a skipped/duplicated value shows up as a mismatch.
- JIT/interpreter parity via `h.jit_consistent` at `n = 5000` (12502500) and
  `n = 10000` (50005000), with the expected value supplied from the closed form
  so a parity pass cannot hide a wrong result.
- `h.assert_traced` for both drivers, so the parity checks cannot silently run
  only in the interpreter. The resume/yield pairs are stitched, so a trace
  appears within a couple of calls.
- Mutation-checked: yielding `i + 1` instead of `i` makes the small-value
  assertion fail, and yielding `n - 1` values while still resuming `n` times
  makes `wrap_sum` raise inside the benchmark module.

`./check.sh` now runs 9 regression files / 219 assertions. The remaining family
is `ffi`, still a subtask in `TASKS.md`.

## FFI benchmark parity coverage (2026-12-10)

Fifth and last slice of the Phase 3 task "extend JIT/interpreter parity coverage
to the non-algorithmic workloads". The `ffi.cdef` plus the `struct_sum` and
`memcpy_rounds` loops moved verbatim from `bench/ffi.lua` into
`bench/lib/ffi.lua`, and `bench/ffi.lua` is now a thin caller at the original
sizes. As with the other families, the regression test loads the exact module
the benchmark times, so it gets the same struct layout and the same C symbol
declaration.

- Both benchmark checksums are unchanged (`1200000000000`, `120`).
- `luajit -jv bench/ffi.lua` still records 6 traces / 0 aborts in 10/10 fresh
  processes before and after the move, well under the health gate's `ffi.lua`
  ceiling of 16 traces and its zero-abort rule.
- Runtime is unchanged. The first A/B looked like a ~1.5% memcpy regression
  (17.9 -> 18.16 ms), but that was trace-code placement, not the refactor:
  running the *same file content* copied to a different filename reproduces
  either 17.9 or 18.2 ms, and the call form (module field vs. local alias) flips
  with it. The controlled comparison below puts both versions in copies with
  equal-length names: 9 interleaved process pairs give `ffi/memcpy`
  18.147-18.191 ms (new) vs 18.137-18.226 ms (old), and `ffi/struct_sum`
  15.690-15.961 ms (new) vs 15.703-15.950 ms (old), i.e. identical. The trace
  count is 6 for both, so the split adds no trace churn.

### New `test/regression/tests/test_ffi.lua` (24 assertions)

- Pins small values for both loops, including the zero-round and zero-element
  edges: `struct_sum(rounds = 0, n)` is 0 because no pass runs, and
  `memcpy_rounds(0, size)` is 0 because a fresh `ffi.new` buffer is zero-filled
  and nothing is copied. That second edge is what proves the workload really
  goes through `memcpy`: with `rounds >= 1` the copied `i % 251` pattern yields
  20 (1025 bytes), 120 (4096 bytes) and 900 (10000 bytes).
- Cross-checks `rounds = 0..5` x `n = 0..100` of `struct_sum` against the closed
  form `rounds * n^2` (per round `2 * n(n-1)/2 + n`), and a
  `rounds = 0..5` x `{0, 1, 1024, 1025, 2048, 4096, 8192, 10000}` byte-size grid
  of `memcpy_rounds` against a stepped source sum computed in the test. All
  values are far below 2^53, so the comparisons are exact.
- Asserts the checksum is independent of the copy count for `rounds = 1..5`
  (the copies preserve the buffer), so a partial-copy or off-by-one `size`
  bug in `memcpy_rounds` cannot pass.
- JIT/interpreter parity via `h.jit_consistent` at `2x5000` points
  (50,000,000) and `300x10000` bytes (900), with expected values supplied from
  the models above, so a parity pass cannot hide a wrong result.
- `h.assert_traced` for both loops, so the parity checks cannot silently run
  only in the interpreter.
- Mutation-checked: changing `p[i].y = i + 1` to `i + 2` fails the pinned
  small values, and changing the 1024-byte sampling stride to 512 fails the
  1025-byte edge.

`./check.sh` now runs 10 regression files / 243 assertions. All five
non-algorithmic benchmark families (numeric, table, string, coroutine, ffi) now
have JIT/interpreter parity coverage of their exact benchmark code.

## Algorithms benchmark parity coverage (2026-12-10)

Last slice of the Phase 3 task "extend JIT/interpreter parity coverage"; it
finishes `bench/algorithms.lua`, whose `sieve`, `quicksort` and `search`
workloads were already covered. The remaining `sort_sum`, `fib_sum` and
`matmul` drivers moved verbatim from `bench/algorithms.lua` into
`bench/lib/algorithms.lua`, which also loads `bench/lib/quicksort.lua` through
`debug.getinfo(1, "S").source`, so the module does not depend on the caller's
cwd. `bench/algorithms.lua` is now a thin caller at the original sizes.

- Both checksums are unchanged (`106426113807872` for `sort_sum(100000)`,
  `25000000` for `fib_sum(1000000)`), and `matmul(200)` still returns `5212`.
- `luajit -jv bench/algorithms.lua` records the same 61 traces / 0 aborts
  before and after the move, in 25/25 fresh processes for each version; the
  health gate's `algorithms.lua` ceiling of 78 and its zero-abort rule are
  untouched. In particular the "exactly one quicksort root loop trace"
  assertion still holds, because the sort itself stayed in
  `bench/lib/quicksort.lua`.
- Runtime is unchanged: 9 interleaved whole-benchmark process pairs give
  medians `fib` 31.945 -> 31.890 ms, `quicksort` 15.367 -> 15.357 ms,
  `matmul` 13.504 -> 13.446 ms, `search` 21.582 -> 21.575 ms and `sieve`
  28.489 -> 28.787 ms (the sieve code is untouched; a separate 10-pair sample
  gives 27.494 -> 27.932 ms, i.e. run-to-run noise). Two same-length filename
  copies were used for the A/B, so JIT code placement does not confound it.

### New `test/regression/tests/test_algorithms.lua` (25 assertions)

- `sort_sum`: pins `n = 0, 1, 2, 3`, then compares every `n = 0..200` and
  `n = 10000` against an independent LCG sum. This is the strongest cheap
  oracle for the sort-and-sum driver: sorting cannot change the sum, so a sort
  that drops, duplicates or truncates elements changes the result.
- `fib_sum`: replicates the recurrence to pin F(50) = 12586269025 and
  F(51) = 20365011074, pins `rounds = 0` and `rounds = 1`
  (586269025 = F(50) mod 1e9), then checks the closed form
  `(rounds * F(50)) % 1e9` for every `rounds = 0..100`, which catches an
  off-by-one in the 50-round inner loop or a missing per-round reduction.
- `matmul`: reference evaluation with `k` as the outer loop (the transpose of
  the benchmark's loop order) plus the row/column build in the test, compared
  for every `n = 1..40`; pins `n = 1` (8) and the benchmark `n = 200` (5212).
- JIT/interpreter parity via `h.jit_consistent` at `sort_sum(20000)`,
  `fib_sum(20000)` and `matmul(60)`, with expected values supplied from the
  models above, so a parity pass cannot hide a wrong result.
- `h.assert_traced` for all three workloads, so the parity checks cannot
  silently run only in the interpreter.
- Pins the two full-size benchmark checksums directly and mutation-checked:
  shifting `a[i][j]` to `(i + j + 1) % 7` fails the `n = 1` pin, using 49
  Fib rounds fails the `rounds = 1` pin, and summing `1..n-1` in `sort_sum`
  fails the first LCG-sum pin.

`./check.sh` now runs 11 regression files / 268 assertions. Every benchmark
family in `bench/` (all 18 benchmarks, including the five algorithms
workloads) is now parity- and model-checked against the exact code the
benchmark times.

## Benchmark-harness filter and regression gate (2026-12-10)

First slice of the new Phase 4 task. `test/regression/tests/test_bench_suite.lua`
gates each `bench/*.lua` file under `-jv`, but `bench/run_bench.sh` -- the script
that produces every table in this log -- had no test at all, and it silently
ignored positional arguments (`./bench/run_bench.sh algorithms.lua` ran all six
files), so single-file iteration could not be tested either.

### `bench/run_bench.sh` change

- Arguments are now parsed in a loop: `--append FILE` keeps its meaning and any
  other positional argument is a benchmark file filter, accepted either as a
  bare basename (`algorithms.lua`) or as a path (`bench/algorithms.lua`).
- An unknown name exits 1 and prints the available files, instead of silently
  falling back to the whole suite. The check happens before the timing loop, so
  a typo cannot produce a report that looks complete.
- Filtered runs are the same code path as full runs: one `-jv` diagnostics run
  and `RUNS` timed runs per selected file, same markdown sections, same
  abort-reason aggregation.
- Measured at `RUNS=1`: `algorithms.lua` alone takes 0.50 s vs 1.70 s for the
  full suite (3 samples each), which is what makes gating the script in
  `./check.sh` affordable.

### New `test/regression/tests/test_bench_harness.lua` (21 assertions, ~0.5 s)

The test runs the real script (never a copy) with `RUNS=1` and a fixed
`LUAJIT=<arg[-1]>`, so a failure points at the shipped harness:

- Report structure: the `## Benchmark results` heading, the
  `Timed runs per benchmark: 1 (median).` line, and numeric non-negative medians
  parsed out of the report table.
- Inventory and checksums: exactly `algorithms/{fib,matmul,quicksort,search,sieve}`
  are reported, each with the checksum already pinned in `test_bench_suite.lua`.
  This pins the awk pipeline that computes medians and joins them with the
  checksum column.
- Filtering: no `numeric/` or `string/` benchmark row appears, and the
  `### JIT trace diagnostics` table has exactly one row, `algorithms.lua`, with
  at least one trace and zero aborts. Abort-reason rows are timing dependent
  (the health gate documents zero), so the test only asserts that any reason row
  names the selected file.
- `--append FILE`: the appendix is compared byte-for-byte with the printed
  report (leading blank line included), so the log-writing path cannot drift.
- Failure modes: `does_not_exist.lua` exits non-zero, names the file and lists
  the available files; `RUNS=0` exits non-zero with
  `RUNS must be a positive integer`.
- Mutation-checked: forcing the filter branch off (`if false`) makes the test
  fail on the benchmark inventory with all 18 benchmarks listed, i.e. the test
  really distinguishes filtered from unfiltered runs. The suite passes 5/5
  consecutive runs.

`./check.sh` now runs 12 regression files / 289 assertions. Remaining Phase 4
subtasks (baseline comparison mode, shared `-jv` parsing between the harness and
the health gate) are recorded in `TASKS.md`.

## Baseline comparison mode for the benchmark harness (2026-12-10)

Second slice of the Phase 4 harness task. Every table in this log was written
by `bench/run_bench.sh`, but comparing a new run against an old one was a
by-eye exercise: medians drift a few percent between processes, and a real
regression is easy to miss or over-read. `--baseline FILE` now gates that
comparison.

### Usage and semantics

- `./bench/run_bench.sh --baseline FILE [filters...]` prints the usual report
  plus a `### Baseline comparison` section, and exits 1 if any measured
  benchmark is a regression.
- `FILE` is any markdown report containing benchmark rows
  `| name | median | checksum |`: this script's own output, an appended report
  file, or `BENCH_LOG.md`. Rows are recognised by a `name/benchmark` key
  (e.g. `algorithms/fib`), so the `-jv` diagnostics table (`| algorithms.lua |
  61 | 0 |`) and abort-reason rows are ignored. When a file holds several
  reports (this log does), the **last** one wins.
- A benchmark is a regression when its median exceeds
  `baseline * (1 + BASELINE_TOLERANCE / 100) + BASELINE_SLACK_MS`. Defaults are
  **20% and 0.5 ms**; both are environment overrides, and the report prints the
  values it used. A changed checksum is reported as `CHECKSUM a -> b` and also
  fails: the workload no longer matches, so the timing is not comparable.
- Baseline-only benchmarks print as "not measured", so a filtered run
  (`--baseline BENCH_LOG.md algorithms.lua`) compares just the selected file.
  Benchmarks absent from the baseline are marked `new` and do not fail.
- A missing baseline file, a file with no benchmark rows, a non-positive
  `BASELINE_TOLERANCE` and a negative `BASELINE_SLACK_MS` all exit 1 *before*
  any timing run, so a typo cannot produce a comparison against nothing.
- The report is printed (and appended when `--append` is used) before the
  non-zero exit, so a failing run still leaves the evidence in the log.

Baselines are machine- and source-specific. Comparing the current tree against
the 2026-12-10 initial table in this log flags `algorithms/fib` as a ~28%
"regression" (24.969 -> ~31.9 ms) even though nothing regressed: the recorded
numbers came from a different build/placement. Re-record a baseline on the
same machine with `--append FILE` before gating a branch on it.

### New coverage in `test/regression/tests/test_bench_harness.lua` (21 -> 40 assertions)

The test reuses the report captured from its existing `RUNS=1` filtered run, so
the primary use case is tested against real output without another synthetic
format:

- Passing comparison: the captured report, saved with one extra
  `numeric/int_sum` row and a 100% tolerance, exits 0, prints the comparison
  section and "passed" summary, lists the extra row as baseline-only, and the
  comparison row for `algorithms/fib` matches
  `| name | baseline | current | delta | 25000000 | ok |`, which pins the
  five-column table shape.
- Failing comparison: rewriting the `algorithms/fib` median to `0.001` and the
  `algorithms/matmul` checksum to `999` makes the run exit non-zero, print
  `REGRESSION`, `CHECKSUM 999 -> 5212` and `Baseline comparison FAILED`, and
  still print `## Benchmark results`. Both failure classes are checked in one
  run because the harness accumulates verdicts.
- Failure modes: a row-less baseline prints "no benchmark rows in baseline
  report", a missing file prints "cannot read baseline report", and
  `BASELINE_TOLERANCE=0` is rejected before timing.
- Mutation-checked: forcing every measured benchmark to `REGRESSION` fails the
  passing-case assertion, removing the checksum branch fails the
  `CHECKSUM 999 -> 5212` assertion, and listing every baseline row as
  baseline-only fails the "not measured" assertion.
- `run()` in the test now takes optional `KEY=VALUE` environment overrides, so
  the tolerance is exercised without changing global test state. The whole
  file runs in ~1.6 s (the original run plus two timed baseline runs; the
  argument/parse failure modes exit before timing).

`./check.sh` now runs 12 regression files / 308 assertions. The remaining
Phase 4 subtask (sharing the `-jv` trace/abort parsing between the harness and
the health gate) was completed in the next change: `bench/lib/jv.lua` is now
the single parser (see "Shared `-jv` diagnostics parser" below).

## Shared `-jv` diagnostics parser (2026-12-10)

`bench/run_bench.sh` (which writes the diagnostics tables in this log) and
`test/regression/tests/test_bench_suite.lua` (which fails the suite on any
aborted trace recording) counted the same `-jv` events with two separate copies
of the patterns: bash `grep -Ec '^\[TRACE +[0-9]'` / `grep -Ec '^\[(TRACE ---|ABORT)'`
plus a `sed` for reasons, and Lua `line:match` equivalents. If the output
format in `src/jit/v.lua` changed, one copy could stop matching while the other
still counted: the report would keep printing events (`0` aborts included) and
the health gate would be silently vacuous. This was the last open Phase 4
subtask.

### `bench/lib/jv.lua`: one definition, two consumers

The patterns now live in `bench/lib/jv.lua`, a plain-Lua module (it needs no
`jit.*` module, so both consumers load it the same way):

- `jv.parse(text)` returns `{ traces, aborts, reasons }`. Trace lines are
  `^[TRACE +%d` (including `-- fallback to interpreter` lines); abort lines are
  `^[TRACE ---` or `^[ABORT`. Abort reasons are the text after the **last**
  ` -- ` before the closing `]`, aggregated worst-first with alphabetical ties,
  preserving the old `sort | uniq -c | sort -rn` ordering.
- `jv.is_root_loop(line)` / `jv.loop_roots(text, needle)` keep the unchanged
  definition used to pin the quicksort shape: a ` loop]` trace with no
  `(parent/exit)` side-trace prefix.
- **Drift guard:** any other line that starts with `[` and mentions trace or
  abort raises `jv: unrecognized JIT diagnostic line: ...`. Ordinary output
  that merely contains the word "trace" is ignored.
- Script mode (`luajit bench/lib/jv.lua CAPTURED_OUTPUT`) prints
  `traces<TAB>n`, `aborts<TAB>n`, `reason<TAB>count<TAB>reason` rows and exits
  non-zero on an unreadable file or on drift.

`bench/run_bench.sh` now runs that script mode on the captured `-jv` stderr and
reads the three row kinds with one `awk` each (the diagnostics count row and
the abort-reason rows are unchanged). With `set -e`, a drift error aborts the
report instead of publishing zero counts. `test_bench_suite.lua` `dofile`s the
same module instead of its own `parse`/`loop_roots` copies.

### Verification

- Report parity: `RUNS=1 ./bench/run_bench.sh algorithms.lua` still reports
  `| algorithms.lua | 61 | 0 |` and "No aborted trace recordings.", identical
  to the pre-change output; the five medians/checksums are unchanged.
- Reason extraction was checked on a synthetic summary with two abort reasons:
  rows render as `| x.lua | 2 | inner loop in root trace at x.lua:3 |` and
  `| x.lua | 1 | NYI: bytecode 42 at x.lua:9 |`, so the reason text keeps its
  spaces.
- Mutation check: changing the trace pattern in `bench/lib/jv.lua` to
  `^[TRACEX` makes `test_jv_parser.lua` fail immediately with
  `jv: unrecognized JIT diagnostic line: [TRACE   1 sieve.lua:16 loop]`
  (and non-zero script mode), so the gate cannot go quiet.
- `./check.sh` passes: 13 regression files / 338 assertions (was 12 / 308).

### New `test/regression/tests/test_jv_parser.lua` (30 assertions)

Pins the parser against the exact line shapes `src/jit/v.lua` emits (root and
side loop traces, recorded side traces, a root side trace with `-> N`, a
fallback trace, `[TRACE --- ... -- reason]` with both reason locations, and a
legacy `[ABORT ...]`):

- counts 6 recorded traces / 3 aborts from the sample and aggregates 3 reasons,
  with padded 3-column trace numbers accepted,
- counts 2 root loop traces, excludes side loop traces (`[TRACE 2 (1/0) ... loop]`),
  excludes aborted quicksort lines and the `-> N` root side trace, and matches
  plain-text needles (`sieve.lua:`, `algorithms.lua:`),
- pins the drift guard for a renamed trace-number field and a lowercased tag,
  and that ties/multiplicities sort worst-first,
- runs the script mode on the sample and on a **real** `-jv` run of a small
  loop (at least one trace) and compares its `traces`/`aborts` rows with the
  library result, so the shell harness and the health gate demonstrably parse
  identically,
- pins both script-mode failure modes (`cannot read diagnostics file`,
  `unrecognized JIT diagnostic line`) because `run_bench.sh` relies on the
  exit status.

## Regression-runner self-coverage (2026-12-10)

`./check.sh` runs every `test/regression/tests/test_*.lua` through
`test/regression/run.lua`, but the runner was the last untested piece of the
harness. Its discovery used `ls <dir>/*.lua`, while its own comment (and this
log) documented `test_*.lua`: a helper module dropped into `tests/` would have
been executed as a test. More importantly, `--list`, the failure summary and
the per-file status handling had no coverage, so a regression there could
silently shrink the suite or report a green run after failures.

### `test/regression/run.lua` changes

- Discovers only `test_*.lua` files, matching the documented contract.
- New `--dir DIR` selects the test directory (default is still
  `<script dir>/tests`), so the runner can be driven against fixtures.
- `--list` and `--dir` are parsed independently, in either order.
- Unknown options and a `--dir` without a value now exit 1 with a `usage:`
  message. Previously any extra argument was ignored and the default suite ran,
  which is exactly the kind of silent misdirection this gate exists to catch.
- An empty or missing directory still exits 1 with
  `regression: no test files found in <dir>`, and a failed child still makes
  the runner exit 1 after every remaining file has run.

### New `test/regression/tests/test_regression_runner.lua` (41 assertions)

The test creates fixtures under a temporary directory and invokes the real
runner with the same interpreter (`arg[-1]`) that `check.sh` uses:

- all-passing fixture: exit 0, every file announced, sorted execution order,
  the `regression: ok - 2 files` summary, and each child sees the runner's own
  interpreter through `arg[-1]`,
- `--list`: exact path-per-line output, in both argument orders, with zero
  `==> running` lines (listing executes nothing),
- failing fixture: the failing file is named in `regression: FAIL ...`, the
  summary counts `1 of 2 files failed`, the exit status is non-zero, the
  failing test's stderr is not swallowed, and the later test still runs
  (`fixture-after-ran`), so one failure cannot hide the rest,
- discovery contract: a `helper.lua` in `tests/` is neither listed nor
  executed, while `test_real.lua` runs,
- empty and missing directories, and `--list` on an empty directory, all exit
  non-zero with the directory named,
- a `--dir` path containing a space works (covers the `ls`/`os.execute`
  quoting),
- `--bogus` and a bare `--dir` exit non-zero with the option named and
  `usage:` printed,
- the real suite lists through the same entry point: this test and the
  benchmark health gate are discoverable, every listed path exists and matches
  `test_*.lua`, and listing runs nothing.

The file runs in ~0.1 s (14 child processes, no timing).

### Verification

- Mutation checks: broadening the discovery glob to `*.lua` fails
  `only test_*.lua files are counted`; replacing `failed = failed + 1` with
  `failed = failed` fails `a failing test makes the runner exit non-zero`.
  Both mutations were reverted.
- `./check.sh` passes: 14 regression files / 379 assertions (was 13 / 338),
  plus the unchanged unit suite (101 assertions) and external corpus
  (505/508, 3 known failures).

## External-corpus gate self-coverage (2026-12-10)

`./check.sh` depends on `test/luajit-test/run.lua` for the whole external
corpus: it runs the 508-test LuaJIT-test-cleanup corpus and fails the build on
an unexpected failure, a stale allowlist entry, or a changed test count. That
was the last untested piece of the harness — its parsing and verdict logic had
no coverage at all, so a parse regression could either make the gate report
success while tests fail (silently weakening `check.sh`) or make the allowlist
stale-fail on every run.

### `test/luajit-test/gate.lua`: pure parsing and verdict

The driver's output parsing and the allowlist decision moved out of `run.lua`
into `gate.lua`, which has no IO:

- `M.parse(out)` returns `passed`, `failed` (or `passed == nil` when the driver
  never reported a result), a set of failing test keys and their first-seen
  order. Under `--quiet` the corpus driver only prints `[n/m] <file> --- <name>`
  progress lines for failures, and that format is the allowlist key.
- `M.check(expected, passed, failed, failures, order, known)` returns a list of
  errors: driver crash, total-count change, unexpected failures, stale
  allowlist entries. Every problem is reported, not just the first, and the
  count error comes first as before.
- The stale-allowlist message now sorts its keys. It used `pairs()` order
  before, so the same failure could print its two keys in either order.

`run.lua` keeps all IO and gained two options so fixtures can drive the real
wrapper: `--dir DIR` (corpus directory, default this script's directory) and
`--expect N` (test count, default the vendored 508). Unknown options, a missing
option value, and a missing corpus `test.lua`/`known_failures.lua` exit 1 with
a `luajit-test:` diagnostic; the last case fails before any timing run.

### New `test/regression/tests/test_luajit_test_gate.lua` (51 assertions)

- parse: the real 3-test shape with an interleaved traceback and a glued
  summary, a summary without a failed count, `0 passed, 1 failed`, a crashing
  driver (`passed == nil`), and duplicate progress lines deduplicated.
- verdict: healthy, allowlisted failure, unexpected failure (named), stale
  allowlist (named and sorted), count change (message explains the fix),
  count + unexpected reported together in order, crash, and several unexpected
  failures kept in corpus order.
- real wrapper on fixture corpora (`test.lua` replays a canned output file):
  exit 0 and exact summary line for a healthy corpus and for an allowlisted
  failure, non-zero with the expected message for unexpected / stale / count
  change / crash, the corpus output echoed on failure, the corpus driver
  started under the wrapper's own interpreter (`arg[-1]`, proved by a fixture
  that only reports a result when `jit` is present), unknown option, missing
  `--dir`/`--expect` values, and a missing corpus directory.

### Verification

- Mutation checks: changing the progress-line pattern from `^[%d+/%d+] ...` to
  `^[%d+%d+] ...` fails `parse collects only progress-tagged lines as
  failures`; disabling the stale check (`if false then`) fails `a stale
  allowlist is one error`. Both mutations were reverted.
- Real wrapper unchanged: `luajit-test: 505/508 passed, 3 known failure(s)`,
  exit 0; `--bogus` and `--dir /nope` exit 1 with the documented messages.
- The new test runs in ~0.05 s (8 fixture child processes, no timing).
- `./check.sh` passes: 15 regression files / 430 assertions (was 14 / 379),
  plus the unchanged unit suite (101 assertions) and the external corpus
  (505/508, 3 known failures).

## Unit-suite gate self-coverage (2026-12-10)

`./check.sh` runs `test/unit/*.lua` with a bare bash glob and nothing checked
the suite's shape. That was the last untested piece of the harness: a deleted
unit file, a file that stopped asserting (or forgot `h.done()`, which is the
only thing that prints the `ok - N assertions` summary), or a counting bug in
the shared `test/unit/lib/tap.lua` helper would all leave the build green
while coverage silently shrank.

### New `test/regression/tests/test_unit_suite.lua` (44 assertions, ~0.15 s)

- Inventory: exactly `test_bit.lua`, `test_core.lua`, `test_ffi.lua`,
  `test_jit.lua` (sorted), so adding or removing a unit file is deliberate.
- Runs each real unit file in a child process of the same interpreter
  (`arg[-1]`) and asserts exit 0, the exact `ok - N assertions` summary
  (13 / 46 / 14 / 28), no `not ok` line and no traceback. A test file that
  forgets `h.done()` therefore fails (no summary line), and an assertion
  deleted from a file fails on the count.
- Pins the total at 101 assertions, the number `BENCH_LOG.md` reports.
- Unit-tests the TAP helper itself, freshly `dofile`d per case: `ok`/`eq`/
  `raises` increment the count, passes record no failure, `eq` and `raises`
  failures raise with `not ok <n>` plus the expected/got values, `done()`
  raises with the failure tally, and a clean `done()` prints exactly
  `ok - 2 assertions` (captured by swapping `print`). Without this, a helper
  that stopped counting would make every count pin vacuous.
- Asserts `check.sh` still loops over `test/unit/*.lua`, runs each file, and
  still invokes the regression runner and the external corpus, so a harness
  edit cannot drop a suite from the build.

No production code or benchmark workload changed; runtimes and checksums are
untouched by this gate.

### Verification

- Mutation checks (all reverted): deleting `bit.tohex` width from
  `test_bit.lua` fails the per-file count; removing `h.done()` from
  `test_ffi.lua` fails `test_ffi.lua: assertion count`; changing `M.count =
  M.count + 1` to a no-op in `tap.lua` fails the helper assertions.
- `./check.sh` passes: 16 regression files / 474 assertions (was 15 / 430),
  plus the unchanged unit suite (101 assertions, pinned by this gate) and the
  external corpus (505/508, 3 known failures).

## Regression-harness self-coverage (2026-12-10)

`test/regression/lib/harness.lua` is the single source of every
JIT/interpreter parity verdict and every "this workload really compiled"
verdict in the regression suite, but it was the one helper nothing tested. A
bug in its result comparison (never finding a difference, or treating distinct
tables as equal), a `jit_consistent` that silently ran both passes in the
interpreter, or a `trace_count` that always returned 0 would make every parity
and trace assertion in `test/regression/` vacuous while all tests still passed.

### `harness.lua` changes

- Exports `M.results_equal`, so the comparison definition itself can be tested
  directly instead of only through end-to-end parity cases.
- `jit_consistent` now reads the caller's global JIT state (`jit.status()`
  returns the on/off boolean first, followed by the enabled optimization
  names) and restores it after the 30 compiled calls. Previously it always
  left the JIT on, which silently changed global state for any caller that had
  disabled it. With the JIT enabled (every existing caller) behavior is
  identical, so no workload, checksum, trace count or existing test count
  changed.

### New `test/regression/tests/test_regression_harness.lua` (52 assertions)

- `results_equal`: equal/different scalars, `NaN == NaN` parity, `nil` vs
  `false`, array tables, missing/extra elements, hash fields in either order,
  holes, nested tables, packed-result arity (`n`) and cyclic tables (match,
  mismatch, and cycle-vs-non-cycle).
- `jit_consistent`: returns only the first compiled result, performs exactly
  1 interpreted + 30 compiled calls (`calls == 31`), asserts through the shared
  TAP helper with `<label>: JIT result matches interpreter`, and leaves the JIT
  enabled when it was enabled and disabled when it was disabled.
- `trace_count`: zero after `jit.flush()`, zero with limit 0, non-zero after a
  hot loop, respects explicit limits, and returns to zero after another flush.
- `assert_traced`: passes and counts an assertion for a hot function; with the
  JIT globally off it records exactly one failed assertion with the documented
  message instead of raising or looping forever.

Each helper is loaded with a fresh `dofile`, so its assertion counter is
independent of this test's own count.

### Verification

- Mutation checks (all reverted): making `results_equal` always return true
  fails `different numbers differ`; dropping the JIT-state restore fails
  `jit_consistent restores a disabled JIT`; making `trace_count` always return
  0 fails the trace assertions; running 1 instead of 30 compiled calls fails
  `jit_consistent runs once interpreted and 30 times compiled`.
- New test runs in ~0.05 s (no child processes, no timing).
- `./check.sh` passes: 17 regression files / 526 assertions (was 16 / 474),
  plus the unchanged unit suite (101 assertions) and external corpus
  (505/508, 3 known failures).

## Benchmark-driver self-coverage (2026-12-10)

`bench/lib/bench.lua` is the shared driver behind all 18 benchmarks, and
therefore behind every number in this log: it runs one warm-up call, one timed
call, compares the checksum and prints the `BENCH<TAB>name<TAB>milliseconds<TAB>checksum`
line that `bench/run_bench.sh` turns into the results and baseline tables. It
was the last untested piece of `bench/`, so a wrong call order, a dropped
checksum comparison, a changed unit or a changed line shape could corrupt or
invalidate every recorded report while the suite (which only checks the final
numbers) stayed green.

### New `test/regression/tests/test_bench_driver.lua` (38 assertions, ~0.1 s)

- Output contract: exactly one `BENCH` line per run with exactly four
  tab-separated fields, the benchmark name verbatim, milliseconds matching
  `%d+%.%d%d%d`, and the reported checksum taken from the *timed* call (proved
  in discover mode, where the two calls can return different values).
- Call sequence: one warm-up plus one timed call on success; a warm-up
  mismatch must skip the timed call, so a failing benchmark never contributes
  a timing to the median.
- Checksum rendering: integers and negative integers keep all digits,
  fractional values are not rounded, strings are reported raw, `2^53-1` keeps
  all digits and `2^53` falls back to `9.007199254741e+15` (the `%.0f`/
  `tostring` boundary the report depends on).
- Checksums are compared as values, not as formatted text: a `"42"` string
  does not match the number `42`, even though both print as `42`. Both failure
  messages are pinned exactly, including their level-2 attribution to the
  benchmark's call site rather than to `bench.lua`, and a failed run prints no
  report line.
- Discover mode: `BENCH_DISCOVER=1` disables both checks and still reports a
  line; `"0"`, `"true"` and an unset variable all keep the checks enabled (the
  flag is compared with `== "1"` at load time).
- Units: a workload that burns 25 ms of CPU reports at least 10 ms, and a
  trivial workload reports under 10 ms, so a `ms`/`s` mix-up cannot pass.

### Verification

- Mutation checks (all reverted): `%.3f` -> `%.6f` fails "milliseconds are
  reported with exactly three decimals"; integer `%.0f` -> `tostring` fails
  the 2^53 digit pin; removing the timed call fails "runs once for warm-up and
  once timed"; disabling the checksum checks fails "a string checksum does not
  match the number 42"; `BENCH_DISCOVER ~= nil` fails "BENCH_DISCOVER=0 keeps
  checksum checks enabled"; `dt * 1000` -> `dt` fails the millisecond pin.
- No production code or benchmark workload changed; runtimes, checksums and
  trace counts are untouched by this gate.
- `./check.sh` passes: 18 regression files / 564 assertions (was 17 / 526),
  plus the unchanged unit suite (101 assertions) and the external corpus
  (505/508, 3 known failures).

## Top-level entry-point self-coverage (2026-12-10)

Every other gate in this repository tests a piece of the harness. `./check.sh`
is the piece that produces the verdict: it builds, runs the `test/unit/` bash
glob, then `test/regression/run.lua`, then `test/luajit-test/run.lua`, and its
exit status is what CI reports. Nothing exercised it, so a dropped `set -e`
(a failing stage would no longer fail the build), a lost `shopt -s nullglob`
(an empty `test/unit/` would pass the literal glob to the interpreter and fail
or silently skip), a dropped stage, or a reordering that hides a failure could
all change the verdict while this suite stayed green.

### New `test/regression/tests/test_check_script.lua` (46 assertions, ~0.27 s)

The test copies the **real** `check.sh` into small fixture trees under
`os.tmpname()` and runs it with `bash ./check.sh` from inside each tree, so it
exercises the actual file. Each fixture has a trivial `Makefile` with an `all`
target and a `src/luajit` shim that appends its first argument to
`calls.log` and then `exec`s this test's interpreter. The interpreter path is
absolutized, because `check.sh` starts the runner as `./src/luajit` and
`arg[-1]` is therefore relative to the repository root.

Pinned behaviour:

- Both half-initialized trees (no `Makefile`; `Makefile` without `src/`) print
  the skip message, exit 0, print no `check.sh: OK` and invoke no interpreter.
- A healthy tree: the build runs before the unit suite, both `test/unit/*.lua`
  files are announced and really executed, the regression stub runs before the
  corpus stage, and `check.sh: OK` is the last line. The interpreter-call log
  has exactly five entries in order: `-e`, the two unit files (order-insensitive
  because it is glob order), `test/regression/run.lua`,
  `test/luajit-test/run.lua`.
- An empty `test/unit/` announces nothing, makes only the sanity + regression +
  corpus calls, and still exits 0. This is the `nullglob` contract.
- Each failing stage (build, unit file, regression run, corpus) exits non-zero,
  prints no `check.sh: OK`, and stops the later stages: a failing build makes
  no interpreter call, a failing unit file stops before the regression suite,
  a failing regression run stops before the corpus, and a failing corpus leaves
  the corpus as the last call.
- The real `check.sh` still starts with `#!/usr/bin/env bash` and contains
  `set -euo pipefail`; the fail-fast expectations above depend on both. The
  file under test is read from the repository, so a paraphrase cannot pass.

### Verification

- Mutation checks (all reverted): removing `set -e` fails the strict-mode pin,
  removing `shopt -s nullglob` fails "an empty unit suite still exits 0"
  (status 256), deleting the corpus stage fails "the external corpus runs", and
  swapping the regression and corpus stages fails "the regression suite runs
  before the corpus".
- No production code, benchmark workload, checksum, trace count or timing
  changed; this is a pure gate. The new test runs in ~0.27 s (bash + `make` +
  five interpreter processes per healthy fixture).
- `./check.sh` passes: 19 regression files / 610 assertions (was 18 / 564),
  plus the unchanged unit suite (101 assertions) and external corpus
  (505/508, 3 known failures).

## String pattern-matching benchmark family (2026-12-10)

The suite had no workload that enters the string library's **pattern
matcher**: `bench/lib/string.lua` covers `table.concat`, a *plain*
`string.find` (`pos, true`, which takes the memchr-style fast path) and
`string.format`. `string.gsub`, `gmatch` and pattern `match` are C code that a
traced Lua loop calls into, so they measure the C-call/trace boundary around
the matcher — a family every other benchmark file misses.

### New family (`bench/pattern.lua` + `bench/lib/pattern.lua`)

Three single-loop workloads, each returning a byte count so the result cannot
be computed and discarded by the JIT:

| Benchmark | Workload | Checksum |
| --- | --- | ---: |
| `pattern/gsub` | 350 rounds of building a 500-token `x<i>` line and rewriting it with `"x(%d+)"` -> `"<%1>"` (each token grows by the two angle brackets) | 1011850 |
| `pattern/gmatch` | 1500 scans of a 40-block `alpha=1,beta=22,gamma=333,` line with `("(%a+)=(%d+)")`, summing capture lengths (20 bytes per block) | 1200000 |
| `pattern/match` | 25 rounds of 2000 anchored `("k<i>=<7i>"):match("^(k%d+)=(%d+)$")` calls, summing key + value lengths | 432700 |

Sizes are chosen for the documented 15-30 ms band on the reference machine;
five-sample medians:

| Benchmark | Sample 1 | Sample 2 | Sample 3 |
| --- | ---: | ---: | ---: |
| `pattern/gsub` | 20.276 | 20.226 | 20.153 |
| `pattern/gmatch` | 19.782 | 19.968 | 19.702 |
| `pattern/match` | 19.368 | 19.389 | 19.430 |

### Trace diagnostics

`bench/pattern.lua` records 14 traces (3 root loops + their side/stitch traces
through `string.gsub`, `string.gmatch`, `string.gmatch_aux` and
`string.match`) and **zero aborts in 25/25 fresh `-jv` processes**, with the
trace count pinned at exactly 14 in all 25. Unlike the quicksort/binary-search
families, the callbacks here never change the root trace, so no allowlist
entry is needed; the gate ceiling is 20 (~1.4x).

### New `test/regression/tests/test_pattern.lua` (28 assertions)

The loops live in `bench/lib/pattern.lua`, so the test exercises the exact
code the benchmark times, following the numeric/table/string/coroutine/ffi/
algorithms pattern. It pins:

- the two properties the byte models rely on, assertable directly:
  `"x1,x2,x3":gsub("x(%d+)", "<%1>")` yields `"<1>,<2>,<3>"` (the leading `x`
  and all digits are consumed, so each token grows by exactly 2 bytes), a
  second match starts at the next non-digit, and `gmatch` yields exactly
  `alpha:1,beta:22,gamma:333` (greedy `%a+`, so `(%d+)` never eats the comma),
- independent byte counts built from plain concatenation and `tostring`
  (never from the pattern calls under test), checked on full grids:
  `rounds = 0..5` x `n = 0..100` for `gsub`/`match` and `rounds = 0..5` x
  `blocks = 0..10` for `gmatch`,
- pinned small values for every workload, including the zero-round, empty-line
  and zero-record edges (`gsub_rounds(1, 3) = 11`, `gmatch_rounds(1, 1) = 20`,
  `match_rounds(1, 10) = 40`),
- JIT/interpreter parity at tracing sizes (20 x 200, 20 x 30, 5 x 500) plus
  `assert_traced` for all three loops, so the parity checks cannot pass on the
  interpreter alone.

Mutation checks (all reverted): `"<%1>"` -> `"%1"` (one byte short per token),
`(%d+)` -> `(%d)` in the gmatch pattern (drops digits), and `i * 7` -> `i` in
the match workload each fail the corresponding pattern-semantics assertion or
byte-model grid immediately.

### Gate changes

`test/regression/tests/test_bench_suite.lua` now expects **seven** benchmark
files and 21 benchmarks: the three new checksums are pinned, `pattern.lua` has
`benchmarks = 3` and `trace_limit = 20`, and the file keeps the universal
"zero aborted recordings" rule. No other file's checksum, ceiling or count
changed. (56 -> 65 assertions.)

### Verification

- `bench/algorithms.lua`, `numeric.lua`, `table.lua`, `string.lua`,
  `coroutine.lua` and `ffi.lua` reports are byte-identical to before the new
  file was added (same medians within noise, same checksums, same trace
  counts), since no existing workload changed.
- `./check.sh` passes: 20 regression files / 647 assertions (was 19 / 610),
  plus the unchanged unit suite (101 assertions) and external corpus
  (505/508, 3 known failures).

## `table.sort` with a Lua comparator (2026-12-10)

`bench/lib/algorithms.lua` sorted only with the **default** comparator, i.e. the
C `lj_tab_sort` comparison function; `table.sort(t, cmp)` with a Lua comparator
is a C-to-Lua callback and was the last hot path in the suite with no coverage.
The pattern family covers C library calls from a traced loop, but not a C
function that calls *back* into Lua while the trace is live.

### New workload (`bench/lib/algorithms.lua`)

`M.comparator_sort(rounds, n)` builds a fresh LCG array (the same sequence the
existing `sort_sum` uses), sorts it with `table.sort(t, ascending)` where
`ascending` is a Lua function, and returns a checksum. The checksum is the
**position-weighted** sum `sum(i * t[i])` of the sorted array, reduced mod
1e9+7 per round. `sort_sum`'s plain sum is sort-invariant, so it cannot detect
an ordering bug; the weight makes the checksum depend on the exact order, and
one round's weight sum (6.5e15 at n = 3000) stays below 2^53, so the per-round
accumulation is exact in a double before the reduction bounds the total.

| Benchmark | Workload | Median 1 | Median 2 | Median 3 | Checksum |
| --- | --- | ---: | ---: | ---: | ---: |
| `algorithms/comparator_sort` | 12 rounds x 3000 elements | 22.042 | 22.136 | 22.832 | 963484782 |

Three `RUNS=5` reports; all inside the documented 15-30 ms band.

### Trace diagnostics: clean, no new abort family

100 fresh `bench/algorithms.lua` processes under `-jv`: **zero aborts**, trace
count 69-71 (4 x 69, 7 x 70, 89 x 71). The new workload contributes the same 10
traces every time:

- the build loop and the weight loop each record as their own root loop trace,
- the Lua comparator records as its own `return` trace plus one side trace,
- `table.sort`'s C->Lua callback is **stitched** into the surrounding trace:
  exactly one `stitch table.sort` line in 100/100 runs.

Unlike the quicksort and binary-search families there is no allowlist entry and
no `jit.off` fallback: the 12-round outer loop never reaches the hot-loop
threshold, and the inner loops (n = 3000) do, so the outer loop never starts a
trace that could reach a second loop. This is a sizing property, not luck:
sweeping `rounds` in {1, 2, 5, 12, 40, 56, 60, 120} x `n` in
{0, 1, 2, 10, 100, 1000, 3000} gives 23 aborts over 56 configurations, all at
`n <= 2` with `rounds >= 40`, where the inner loops are too short to get hot:
the rounds loop becomes the root trace and aborts with
`leaving loop in root trace at algorithms.lua:47/50`. That is the existing
nested-loop family, not a new one, and the benchmark configuration is far from
the boundary. A `table.move`-based variant (copy in C, then sort) hits the same
boundary, so the shape does not matter once the inner loops are cold.

### No effect on the existing benchmarks

Five interleaved old/new `bench/algorithms.lua` process pairs (the HEAD version
run from a copy next to the same `lib/`) show every existing benchmark within
noise, e.g. sieve 34.6/35.1, 36.0/33.9, 34.8/34.6, 33.7/35.0, 34.2/35.1 ms;
quicksort 19.7/20.2, 19.8/19.6, 19.6/19.8, 19.7/19.7, 19.8/19.7 ms. All
checksums are unchanged.

### New coverage in `test/regression/tests/test_algorithms.lua` (25 -> 34 assertions)

- zero-round, empty-array, one-element and two-element pins (the last proves the
  comparator orders the pair ascending),
- a `rounds = 0..5` x `n = 0..80` grid against a reference that sorts the same
  LCG values with the **default** comparator, i.e. the other comparison path,
- an independent **insertion sort** model for every `n = 0..200`, so the order
  is verified without relying on `table.sort` at all,
- JIT/interpreter parity at 5 x 300 (small enough for 31 calls) plus
  `assert_traced`, so the comparator workload really compiles.

### Gate changes

`test/regression/tests/test_bench_suite.lua` pins the new checksum, raises
`algorithms.lua` to `benchmarks = 6`, raises its trace ceiling 78 -> 92 (~1.3x
the stable 69-71) and asserts exactly one `stitch table.sort` line, which pins
that the C->Lua callback path is actually traced rather than interpreted.
(65 -> 67 assertions.) `test_bench_harness.lua`, which mirrors the algorithms
inventory and checksums for the filtered `run_bench.sh` report, gained the new
benchmark too (40 -> 41 assertions).

### Verification

- `./check.sh` passes: 20 regression files / 659 assertions (was 647), plus the
  unchanged unit suite (101 assertions) and external corpus (505/508, 3 known
  failures).

## Metamethod / object-dispatch benchmark family (2026-12-10)

Every earlier family measured field access, library calls or algorithms, but
none entered the VM's **metamethod dispatch**: `__index` on a miss and `__add`
on a metatable-bearing value. That is the path object-oriented Lua spends most
of its time in, and it has its own traced fast path (the trace guards the
metatable shape and caches the lookup), so a dispatch regression would be
invisible in the rest of the suite.

### New family (`bench/oop.lua` + `bench/lib/oop.lua`)

| Benchmark | Workload | Checksum |
| --- | --- | ---: |
| `oop/method` | 12 rounds of 1.6M `obj:advance()` calls; the method is found through `__index` on the class table and the body writes a field | 46080028800000 |
| `oop/chain` | 12 rounds of 500k reads of `leaf.unit` / `leaf.extra` / `leaf.own` through a two-hop prototype chain | 60000000 |
| `oop/arith` | 12 rounds of 1.4M `acc + one` additions on vectors whose class defines `__add` | 16800000 |

Each workload returns an exact integer, so the regression test recomputes it
from a plain-loop model (no metatables) and the benchmark pins it:

- `method_rounds` = `rounds * step * n * (n + 1) / 2` with `step = 3`,
- `chain_rounds` = `rounds * n * 10` (`unit` 7 + `extra` 1 + `own` 2),
- `arith_rounds` = `rounds * n`.

Five-sample medians from three `RUNS=5` reports:

| Benchmark | Sample 1 | Sample 2 | Sample 3 |
| --- | ---: | ---: | ---: |
| `oop/method` | 20.255 | 20.246 | 20.262 |
| `oop/chain` | 18.977 | 18.978 | 18.986 |
| `oop/arith` | 17.722 | 17.736 | 17.743 |

All inside the documented 15-30 ms band. The outer round loop stays below the
hot-loop threshold, so the inner loops record independently (the same sizing
rule the comparator workload uses).

### Trace diagnostics: 6 traces, zero aborts, in 25/25 fresh processes

`bench/oop.lua` records **exactly 6 traces and zero aborts in 25/25 fresh
`-jv` processes**: one root loop trace per workload plus one side trace each.

```
[TRACE   1 oop.lua:39 loop]            oop/method inner loop
[TRACE   2 (1/4) oop.lua:37 -> 1]      side: advance() return
[TRACE   3 oop.lua:56 loop]            oop/chain inner loop
[TRACE   4 (3/3) oop.lua:55 -> 3]      side: chain re-lookup
[TRACE   5 oop.lua:83 loop]            oop/arith inner loop
[TRACE   6 (5/4) oop.lua:86 -> 5]      side: vector allocation
```

`-jdump` confirms the dispatch is *compiled*, not an interpreter fallback,
which is the point of the family:

- `oop/method` guards the looked-up function identity and walks the metatable
  explicitly: `HREFK "__index"` on the class table's node, `HLOAD`, then
  `HREFK "advance"` and `EQ` against `oop.lua:26`;
- `oop/arith` inlines the `__add` body into the loop trace (`FUNCF` of the
  metamethod, then `CALLT setmetatable` for the result).

No allowlist entry, no `jit.off` fallback, and no new abort class.

### New `test/regression/tests/test_oop.lua` (41 assertions)

The loops live in `bench/lib/oop.lua`, so the test runs the benchmark's exact
code:

- pinned values including every edge (`0` rounds, `0` iterations,
  `method_rounds(1, 3) = 18`, `chain_rounds(1, 4) = 40`,
  `arith_rounds(3, 7) = 21`),
- a `rounds = 0..5` x `n = 0..100` grid against plain-loop models that use no
  metatables at all,
- **dispatch** assertions, because a workload can be "optimized" into a plain
  field read or an inlined method body and still return the right number:
  the objects carry no `advance`/`__add` field of their own, the class and
  prototype links are pinned, and mutating the exposed
  `Counter.advance` / `chain_mid.extra` / `Vec.__add` must change the
  workload's result (then be restored),
- JIT/interpreter parity at 3 x 200 plus `assert_traced` for all three loops.

Mutation checks (all reverted): inlining `advance`'s body into the loop (same
checksum, so only the dispatch assertion catches it — `expected 3000, got 18`),
changing `chain_mid.extra` to `99` (caught by the grid), and dropping the
`__add` `+1000` stub (caught by the dispatch assertion). Breaking the `-jv`
root-loop count (`oop.lua:` needle) fails the health gate.

### Gate changes

`test/regression/tests/test_bench_suite.lua` now expects **eight** benchmark
files and 25 benchmarks: the three new checksums are pinned, `oop.lua` has
`benchmarks = 3` and `trace_limit = 10` (~1.7x the stable 6), and it asserts
exactly **3 root loop traces**, so a workload that stopped tracing cannot hide
behind a side trace. No other file's checksum, ceiling or count changed.
(67 -> 77 assertions.)

### Verification

- No existing workload changed: the other seven files report the same
  checksums, trace counts and medians within noise.
- `./check.sh` passes: 21 regression files / 710 assertions (was 20 / 659),
  plus the unchanged unit suite (101 assertions) and external corpus
  (505/508, 3 known failures).

## Table-iteration benchmark family (2026-12-10)

The `table.lua` family walks tables with numeric `for` loops, and no other
family entered the Lua iteration protocol at all. That protocol is where the
JIT replaces a function call with a loop continuation: `pairs` compiles to the
specialized `ITERN` bytecode (recorded by `rec_itern`, no per-entry `next`
call), `ipairs` is the generic `ITERC`/`ITERL` loop over the `ipairs_aux` fast
function (`recff_ipairs_aux`), and explicit `next(t, k)` calls the `next` fast
function (`recff_next`). None of those three traced paths was timed or
diagnosed before, so a dispatch regression there would have been invisible.

### New family (`bench/iter.lua` + `bench/lib/iter.lua`)

| Benchmark | Workload | Checksum |
| --- | --- | ---: |
| `iter/pairs` | 10 rounds of `for _, v in pairs(t)` over 200k array entries plus 200k string-keyed hash entries | 400002000000 |
| `iter/ipairs` | 25 rounds of `for _, v in ipairs(t)` over a 1M-entry array | 12500012500000 |
| `iter/next` | 10 rounds of an explicit `next(t, k)` walk over an 80k + 80k table | 64000800000 |

`M.build(n, with_hash)` fills `t[i] = i` (and `t["k"..i] = i`), so every
driver sums known values and expects a closed form instead of a recorded magic
number:

- `pairs_sum` / `next_sum` = `rounds * n * (n + 1)` (array sum plus hash sum),
- `ipairs_sum` = `rounds * n * (n + 1) / 2` (array part only, stops at nil).

The `ipairs` array is larger because that iterator is much cheaper per element;
rounds stay below the hot-loop threshold so each inner loop records its own
root trace (the same sizing rule the comparator workload uses). Five-sample
medians from three `RUNS=5` reports:

| Benchmark | Sample 1 | Sample 2 | Sample 3 |
| --- | ---: | ---: | ---: |
| `iter/pairs` | 22.635 | 22.674 | 22.680 |
| `iter/ipairs` | 26.482 | 26.518 | 26.527 |
| `iter/next` | 21.379 | 21.389 | 21.309 |

All inside the documented 15-30 ms band.

### Trace diagnostics: 13 traces, zero aborts, in 25/25 fresh processes

`bench/iter.lua` records **exactly 13 traces and zero aborts in 25/25 fresh
`-jv` processes**, with 5 root loop traces every time:

```
[TRACE   1 iter.lua:25 loop]            build: array part
[TRACE   3 iter.lua:27 loop]            build: hash part
[TRACE   4 iter.lua:35 loop]            iter/pairs driver (ITERN)
[TRACE   8 iter.lua:43 loop]            iter/ipairs driver (ITERC/ITERL + ipairs_aux)
[TRACE  10 iter.lua:52 loop]            iter/next driver (next fast function)
```

`-jdump=b` confirms the intended bytecode rather than three copies of the same
generic loop: the `pairs` loop is `ITERN 10 3 3`, the `ipairs` loop is
`ITERC ...; . FUNCC ipairs_aux` / `ITERL`, and the explicit driver emits
`GGET "next"; . FUNCC next`. No allowlist entry, no `jit.off` fallback, no new
abort class.

### New `test/regression/tests/test_iter.lua` (42 assertions)

The loops live in `bench/lib/iter.lua`, so the test runs the benchmark's exact
code:

- the builder's shape (`t[i]`, `t["k"..i]`, contiguous array, no hash keys when
  `with_hash` is false),
- the no-round and empty-table edges,
- a `rounds = 0..5` x `n = 0..40` grid against the closed forms,
- **protocol-semantics** assertions, because every driver could be rewritten
  as a numeric array walk with the same result on `M.build`'s tables: `pairs`
  and `next` must visit string-keyed entries and `ipairs` must not, `ipairs`
  must stop at the first nil while `pairs`/`next` walk past it, none of them
  may follow an `__index` metamethod, and mutating an array or hash entry must
  move the result by exactly the value delta,
- JIT/interpreter parity at 5 x 300 (both parts) and 5 x 600 (array only) plus
  `assert_traced` for all three drivers.

Mutation checks (all reverted): rewriting `pairs_sum` as `for i = 1, #t`
fails the grid (`expected 0, got 200` on the hash-key cases) and rewriting
`ipairs_sum` as `pairs` fails it the same way, so the two drivers cannot
collapse into each other.

### Gate changes

`test/regression/tests/test_bench_suite.lua` now expects **nine** benchmark
files and 28 benchmarks: the three new checksums are pinned, `iter.lua` has
`benchmarks = 3` and `trace_limit = 20` (~1.5x the stable 13), and it asserts
exactly **5 root loop traces** (two build loops plus one per driver), so a
driver that stopped being traced cannot hide behind a side trace. That
assertion was mutation-checked by disabling the JIT inside `ipairs_sum`, which
drops the count to 4 and fails. (77 -> 87 assertions.) No other file's
checksum, ceiling or count changed.

### Verification

- Whole-suite `-jv` diagnostics after the change match the previously recorded
  counts: algorithms 71, coroutine 9, ffi 6, numeric 3, oop 6, pattern 14,
  string 8, table 12, and the new iter 13 — all with 0 aborts. Each file runs
  in its own process, so the existing families are untouched.
- `./check.sh` passes: 22 regression files / 762 assertions (was 21 / 710),
  plus the unchanged unit suite (101 assertions) and external corpus
  (505/508, 3 known failures).

## Call-boundary benchmark family (2026-12-10)

Every workload in the suite up to here either stayed inside one function or
called library code. The JIT's function-entry and function-exit paths were
never timed: a vararg callee (`BC_FUNCV` header, `BC_VARG` reads, plus the
`select` fast function), a protected call (`recff_pcall`) and a tail call
(`BC_CALLT`), which the recorder compiles as a `tail-recursion` root trace
instead of a loop. A dispatch regression in any of those paths was invisible.

### New family (`bench/call.lua` + `bench/lib/call.lua`)

| Benchmark | Workload | Checksum |
| --- | --- | ---: |
| `call/vararg` | 12 x 1.6M calls to a vararg helper that sums `select(1..3, ...)` and adds `select("#", ...)` | 46080144000000 |
| `call/pcall` | 12 x 1.4M successful `pcall(callee, i)` calls | 23520016800000 |
| `call/tailcall` | 12 x 1.2M-element tail-recursive sum (`return step(i + 1, n, acc + i)`) | 8640007200000 |

Each checksum is a closed form, not a recorded magic number:

- `vararg_sum` = `rounds * 3 * n * (n + 5) / 2` — the three forwarded values
  contribute `3i + 3`, the argument count contributes `3`,
- `pcall_sum` = `rounds * n * (n + 1)` — each protected call returns `2i`,
- `tail_sum` = `rounds * n * (n + 1) / 2` — each tail step adds one element.

The vararg and pcall helpers/callees are exported as `M.pick` / `M.double` and
read once per call (outside the timed loop), so the hot loop has no extra table
lookup while the regression test can still swap them (below). Five-sample
medians from three `RUNS=5` reports:

| Benchmark | Sample 1 | Sample 2 | Sample 3 |
| --- | ---: | ---: | ---: |
| `call/vararg` | 23.682 | 23.745 | 23.615 |
| `call/pcall` | 18.484 | 18.466 | 18.447 |
| `call/tailcall` | 19.133 | 19.156 | 19.187 |

All inside the documented 15-30 ms band.

### Trace diagnostics: 6 traces, zero aborts, in 40/40 fresh processes

`bench/call.lua` records **exactly 6 traces and zero aborts in 40/40 fresh
`-jv` processes** (20 before and 20 after the final helper hoist):

```
[TRACE   1 call.lua:47 loop]              call/vararg driver
[TRACE   2 (1/3) call.lua:46 -> 1]        side trace of the rounds loop
[TRACE   3 call.lua:60 loop]              call/pcall driver
[TRACE   4 (3/4) call.lua:59 -> 3]        side trace of the rounds loop
[TRACE   5 call.lua:70 tail-recursion]    call/tailcall driver (BC_CALLT)
[TRACE   6 (5/6) call.lua:71 -> 5]        side trace of the rounds loop
```

`-jdump=b` confirms that each driver really enters the recorder path it claims:

- `call/vararg`: the trace starts at the caller's loop and contains the inlined
  helper as `. FUNCV 6`, four `VARG` reads and four `. FUNCC select` calls, then
  `FORL`;
- `call/pcall`: `GGET "pcall"; FUNCC pcall` with the callee inlined as
  `. FUNCF 2`, so the protected call, the callee and its return value all stay
  inside the trace;
- `call/tailcall`: repeated `CALLT 3 4` + `FUNCF`, and the trace stops with
  `---- TRACE 5 stop -> tail-recursion` (a root trace, no loop bytecode).

`-jdump=i` additionally shows the `HREFK "select"`/`EQ select` and
`HREFK "pcall"`/`EQ pcall` identity guards, i.e. the fast functions are really
resolved rather than called through a slow path.

### Documented rejections: `FNEW` and the `pcall` error path

Two obviously related shapes cannot be kept abort-free, so they are **not**
workloads (a benchmark of either would be interpreted and would trip the health
gate):

| Shape | `-jv` result (12 x 400k) | Isolated time |
| --- | --- | ---: |
| closure created inside a loop | 1 trace, **11 aborts** (`NYI: bytecode`, `FNEW` at `lj_record.c:2764`) | ~372 ms |
| `error` raised out of `pcall` | 3 traces, **5 aborts** (`NYI: return to lower frame`) | ~1.7 s |

Both are recorder limitations, not workload bugs: `BC_FNEW` is in the NYI list
next to `BC_UCLO`, and an unwind out of a protected call cannot be recorded. The
traced equivalents of the same work take ~6 ms (vararg call) and ~9 ms
(success-only `pcall`), which is why the compiled variants are the workloads.
An inline closure as the `xpcall` handler hits the `FNEW` abort as well.

### New `test/regression/tests/test_call.lua` (29 assertions)

The loops live in `bench/lib/call.lua`, so the test runs the benchmark's exact
code:

- the no-round / no-iteration edges and a `rounds = 0..5` x `n = 0..40` grid
  against the three closed forms,
- **vararg forwarding**: swapping `M.pick` for `function(...) return
  select("#", ...) end` must turn 2 x 5 into `2 * 5 * 3 = 30` (values gone,
  count kept), for a constant helper into `2 * 5 * 1000`, and a fixed-arity
  helper must still work because it is the caller that forwards; restoring the
  helper restores 150,
- **protected call**: swapping `M.double` for a raising function must *not*
  escape `pcall_sum` (a direct call would) and must yield 0, a `return 7`
  callee must yield `2 * 10 * 7`, and restoring the callee restores 220,
- **tail call**: `tail_sum(1, 200000)` returns the closed form, which a
  non-tail recursion cannot do without overflowing the stack,
- JIT/interpreter parity at 5 x 3000 for all three drivers plus
  `assert_traced`, so the parity checks are not running interpreted only.

Mutation checks (all reverted):

| Mutation | Caught by |
| --- | --- |
| compute `3i + 6` in the loop instead of calling the helper | "forwards exactly three arguments" (150 vs 30) |
| plain call instead of `pcall` | "a raising callee does not escape pcall_sum" |
| helper drops `select(3, ...)` and the count | closed-form grid, then the benchmark checksum |
| rewrite the tail recursion as a loop | health gate: root loop traces 2 -> 3 (and the tail trace count drops to 0) |

### Shared parser and gate changes

`bench/lib/jv.lua` already knew the `loop` root-trace shape, but the tail-call
family records `tail-recursion` root traces, which `loop_roots` must not count
and the gate must count separately. The module now exposes `is_root`,
`is_root_loop`, `is_root_tail`, `loop_roots` and `tail_roots`, implemented on
top of one root-trace predicate, and its header documents the new line shape.
`test/regression/tests/test_jv_parser.lua` pins it (a `tail-recursion` line is a
root trace but not a root *loop* trace; side/linked/aborted forms are none of
them), 30 -> 39 assertions. Script-mode output is unchanged (`traces`/`aborts`/
`reason` rows only), so `bench/run_bench.sh` needed no edit.

`test/regression/tests/test_bench_suite.lua` now expects **ten** benchmark
files and 31 benchmarks: the three new checksums are pinned, `call.lua` has
`benchmarks = 3` and `trace_limit = 12` (2x the stable 6), and it asserts
exactly **2 root loop traces** plus exactly **1 tail-recursion root trace**, so
neither the traced call paths nor the tail shape can silently become
interpreted. (87 -> 98 assertions.)

### Verification

- No existing workload changed: the whole-suite `-jv` run still reports
  algorithms 71, coroutine 9, ffi 6, iter 13, numeric 3, oop 6, pattern 14,
  string 8, table 12 traces, all with 0 aborts; the new call.lua adds 6.
- `./check.sh` passes: 23 regression files / 811 assertions (was 22 / 762),
  plus the unchanged unit suite (101 assertions) and external corpus
  (505/508, 3 known failures).

## Benchmark results (2026-12-10T22:25:25Z)

LuaJIT: `LuaJIT 2.1.1796941180 -- Copyright (C) 2005-2026 Mike Pall. https://luajit.org/`

Timed runs per benchmark: 5 (median).

| Benchmark | Median (ms) | Checksum |
| --- | ---: | ---: |
| algorithms/comparator_sort | 22.234 | 963484782 |
| algorithms/fib | 41.121 | 25000000 |
| algorithms/matmul | 17.264 | 5212 |
| algorithms/quicksort | 19.804 | 106426113807872 |
| algorithms/search | 27.810 | 59994 |
| algorithms/sieve | 35.179 | 216816 |
| call/pcall | 18.639 | 23520016800000 |
| call/tailcall | 19.150 | 8640007200000 |
| call/vararg | 23.622 | 46080144000000 |
| closure/iterator | 20.457 | 17280014400000 |
| closure/upvalue | 25.371 | 24000000 |
| coroutine/resume | 24.068 | 80000200000 |
| coroutine/wrap | 24.255 | 320000400000 |
| ffi/memcpy | 23.478 | 120 |
| ffi/struct_sum | 20.250 | 1200000000000 |
| iter/ipairs | 26.500 | 12500012500000 |
| iter/next | 21.111 | 64000800000 |
| iter/pairs | 22.635 | 400002000000 |
| numeric/bit_mix | 26.353 | 377065184 |
| numeric/float_mix | 24.595 | 125000011250000 |
| numeric/int_sum | 21.953 | 400000020000000 |
| oop/arith | 17.729 | 16800000 |
| oop/chain | 18.977 | 60000000 |
| oop/method | 20.257 | 46080028800000 |
| pattern/gmatch | 19.535 | 1200000 |
| pattern/gsub | 20.088 | 1011850 |
| pattern/match | 19.341 | 432700 |
| string/concat | 24.607 | 4735200 |
| string/find | 22.149 | 12000000 |
| string/format | 26.145 | 3866680 |
| table/alloc_sum | 42.190 | 2000040000000 |
| table/array_sum | 31.939 | 200010000000 |
| table/hash_sum | 43.142 | 800400000 |

### JIT trace diagnostics (`-jv`, one run per file)

| File | Traces | Aborts |
| --- | ---: | ---: |
| algorithms.lua | 71 | 0 |
| call.lua | 6 | 0 |
| closure.lua | 7 | 0 |
| coroutine.lua | 9 | 0 |
| ffi.lua | 6 | 0 |
| iter.lua | 13 | 0 |
| numeric.lua | 3 | 0 |
| oop.lua | 6 | 0 |
| pattern.lua | 14 | 0 |
| string.lua | 8 | 0 |
| table.lua | 12 | 0 |

### Abort reasons (`-jv`, one run per file)

No aborted trace recordings.

## Phase 8: Closure & Lua-Iterator Coverage (2026-12-10)

### New `bench/closure.lua` family

Every earlier family either stayed inside one function, called library code, or
walked a table through a JIT fast path (`pairs`/`ipairs`/`next`). Two VM paths
had no timed workload at all:

* an upvalue read/write inside a Lua closure (`UGET`/`USETV`), which the JIT
  inlines into the surrounding loop trace as a `FUNCF` section, and
* a generic `for ... in f, state, var` loop whose iterator is an ordinary Lua
  function (`ITERC`/`ITERL` around a `FUNCC` call), i.e. the per-yield call
  every hand-written iterator pays.

`bench/lib/closure.lua` holds the workloads (the sieve/quicksort/... pattern, so
the regression test runs the benchmark's exact code):

| Benchmark | Workload | Closed form | Checksum |
| --- | --- | --- | ---: |
| `closure/upvalue` | 2,000,000 x 12 counter-closure increments | `rounds * n` | 24000000 |
| `closure/iterator` | 12 rounds of a Lua-iterator generic-for over `t[i] = i` | `rounds * m * (m + 1)`, `m = n / 2` | 17280014400000 |

The iterator yields every second element, so its result differs from any full
walk (an `ipairs` rewrite would change the checksum). Medians across three
5-sample reports: upvalue 25.336 / 25.373 / 25.365 ms, iterator 20.382 / 20.464 /
20.457 ms.

Both loops are trace-clean: **zero aborts in 90 fresh processes** and 6 or 7
traces. `-jdump=b` confirms the paths:

* `closure/upvalue` records a `FUNCF` section with `UGET ; n`, `ADDVN 1`,
  `USETV ; n` inside the loop trace, so the upvalue really is read and written
  per iteration (not constant-folded),
* `closure/iterator` records `UGET ; step_iter`, `FUNCC` into the iterator body
  (`ADDVN 2`, `TGETV`, `ISEQP` for the nil test) and `ITERC`/`ITERL`, i.e. the
  distinct generic-for-with-a-Lua-function path.

The upvalue loop is flat (`n * rounds` iterations) on purpose: the nested
rounds/inner-loop shape recorded three side traces for the upvalue driver
instead of one, which only pads the trace count the gate budgets. The remaining variance is one extra root `return`
trace when the counter closure's `return` gets hot before the loop trace inlines
it (6 traces in 54/60 absolute-path runs, 7 in 6/60, always 3 root **loop**
traces and 3 side traces). The health gate therefore asserts 3 root loop traces
plus a budget (`traces - root loops <= 4`, i.e. 3 side loops + at most 1 return
trace) instead of an exact total, and the trace ceiling is 12.

### New `test/regression/tests/test_closure.lua` (30 assertions)

- the `range` builder fixture and the no-round / zero-element edges,
- a `rounds = 0..5` x `n = 0..40` grid against `rounds * n` and
  `rounds * m * (m + 1)`,
- iterator-protocol semantics: only even indices are yielded, a hole at an odd
  index is stepped over (an `ipairs` rewrite would stop), hash keys are ignored,
  and only even-element writes change the result,
- a fresh counter per `upvalue_sum` call (a leaked global would accumulate),
- **dispatch**: replacing `M.make_counter` with a counter starting at 1000 must
  change the result to 1006, and replacing `M.step_iter` with a full-range
  iterator must change 2 x `range(3)` from 4 to 12, so neither workload can be
  "optimized" into plain local arithmetic or an `ipairs` walk,
- JIT/interpreter parity at 5 x 200,000 (upvalue) and 5 x 100,000 (iterator),
  plus `assert_traced` for both drivers.

Mutation checks (all reverted):

| Mutation | Caught by |
| --- | --- |
| plain local arithmetic instead of the closure | dispatch: counter ends at 6, not 1006 |
| `ipairs` instead of the Lua-iterator generic-for | closed-form grid (0 vs 200) |
| iterator stride 1 instead of 2 | closed-form grid (0 vs 200) |
| nested upvalue loop | health gate: non-root traces 3 -> 5 (budget 4) |
| change the upvalue workload size | health gate: benchmark exit 256 (checksum) |

### Gate changes

`test/regression/tests/test_bench_suite.lua` now expects **eleven** benchmark
files and 33 benchmarks, pins the two new checksums, gives `closure.lua`
`benchmarks = 2` and `trace_limit = 12`, and asserts the file's loop-root /
side-trace shape described above. (98 -> 108 assertions.)

### Verification

- No existing workload changed: the whole-suite `-jv` run still reports
  algorithms 71, call 6, coroutine 9, ffi 6, iter 13, numeric 3, oop 6,
  pattern 14, string 8, table 12 traces, all with 0 aborts; closure.lua adds 6-7.
- `./check.sh` passes: 24 regression files / 851 assertions (was 23 / 811),
  plus the unchanged unit suite (101 assertions) and external corpus
  (505/508, 3 known failures).

## Benchmark results (2026-12-10T22:35:57Z)

LuaJIT: `LuaJIT 2.1.1796941750 -- Copyright (C) 2005-2026 Mike Pall. https://luajit.org/`

Timed runs per benchmark: 5 (median).

| Benchmark | Median (ms) | Checksum |
| --- | ---: | ---: |
| algorithms/comparator_sort | 12.432 | 963484782 |
| algorithms/fib | 16.424 | 25000000 |
| algorithms/matmul | 7.432 | 5212 |
| algorithms/quicksort | 12.020 | 106426113807872 |
| algorithms/search | 19.091 | 59994 |
| algorithms/sieve | 19.265 | 216816 |
| call/pcall | 10.256 | 23520016800000 |
| call/tailcall | 8.670 | 8640007200000 |
| call/vararg | 11.832 | 46080144000000 |
| closure/iterator | 12.888 | 17280014400000 |
| closure/upvalue | 10.736 | 24000000 |
| coroutine/resume | 12.162 | 80000200000 |
| coroutine/wrap | 12.506 | 320000400000 |
| ffi/memcpy | 9.844 | 120 |
| ffi/struct_sum | 9.243 | 1200000000000 |
| iter/ipairs | 11.183 | 12500012500000 |
| iter/next | 12.704 | 64000800000 |
| iter/pairs | 12.287 | 400002000000 |
| math/clamp | 18.765 | 604800000 |
| math/round | 18.847 | 96000008000000 |
| math/sqrt | 21.103 | 5329332000 |
| numeric/bit_mix | 16.704 | 377065184 |
| numeric/float_mix | 10.075 | 125000011250000 |
| numeric/int_sum | 12.625 | 400000020000000 |
| oop/arith | 14.969 | 16800000 |
| oop/chain | 8.023 | 60000000 |
| oop/method | 10.173 | 46080028800000 |
| pattern/gmatch | 10.625 | 1200000 |
| pattern/gsub | 10.860 | 1011850 |
| pattern/match | 12.015 | 432700 |
| string/concat | 14.133 | 4735200 |
| string/find | 10.166 | 12000000 |
| string/format | 15.844 | 3866680 |
| table/alloc_sum | 24.420 | 2000040000000 |
| table/array_sum | 13.538 | 200010000000 |
| table/hash_sum | 27.393 | 800400000 |

### JIT trace diagnostics (`-jv`, one run per file)

| File | Traces | Aborts |
| --- | ---: | ---: |
| algorithms.lua | 71 | 0 |
| call.lua | 6 | 0 |
| closure.lua | 6 | 0 |
| coroutine.lua | 9 | 0 |
| ffi.lua | 6 | 0 |
| iter.lua | 13 | 0 |
| math.lua | 3 | 0 |
| numeric.lua | 3 | 0 |
| oop.lua | 6 | 0 |
| pattern.lua | 14 | 0 |
| string.lua | 8 | 0 |
| table.lua | 12 | 0 |

### Abort reasons (`-jv`, one run per file)

No aborted trace recordings.

## Phase 9: Library Fast-Function Coverage (2026-12-10)

### New `bench/math.lua` family

The numeric family only times plain arithmetic, and the pattern/string/iter
families enter their library code through generic C calls or the iterator fast
paths. The recorder's *math* fast functions (`src/lj_ffrecord.c`, "Math library
fast functions") had no timed workload at all, even though they are the path
that turns a library call into a single IR operation instead of a call:

* `math.floor` / `math.ceil` -> `IR_FPMATH` floor/ceil plus the guarded int
  narrowing in `recff_math_round`,
* `math.min` / `math.max` -> `IR_MIN` / `IR_MAX`, folded over every argument by
  `recff_math_minmax`,
* `math.abs` -> `IR_ABS`, `math.sqrt` -> `IR_FPMATH` sqrt.

`bench/lib/math.lua` holds the workloads (the sieve/quicksort/... pattern, so
the regression test runs the benchmark's exact code). Each driver is one flat
loop, the shape the numeric and closure families use:

| Benchmark | Workload | Model | Checksum |
| --- | --- | --- | ---: |
| `math/round` | 80 x 200000 steps of `floor(i / 2) + ceil(i / 4)` | integer arithmetic | 96000008000000 |
| `math/clamp` | 30 x 200000 steps of `min(a, b, 40) + max(a, b, 60)`, `a = i % 100 + 1`, `b = 101 - a` | plain conditionals, period 100 = 10080 | 604800000 |
| `math/sqrt` | 8 rounds of `floor(sqrt(abs(i % span - (span - 1))))`, `span = 1000 * 1000` | `sum(k * (2k + 1))`, `k = 1 .. 999` | 5329332000 |

The three-argument min/max is not decorative: `min(a, b)` reaches 50, so
`min(a, b, 40)` clamps, and `max(a, b)` drops to 51, so `max(a, b, 60)` clamps,
i.e. both arguments of `recff_math_minmax`'s loop are live. In `math/sqrt` every
value handed to `math.sqrt` is negative before `math.abs`, and `math.floor`
turns the root back into an integer, so none of the four operations can be
folded away without changing the checksum. Medians in the report above: round
18.847 ms, clamp 18.765 ms, sqrt 21.103 ms.

### Trace diagnostics: 3 traces, zero aborts, in 25/25 fresh processes

The file records **exactly 3 traces, 3 root loop traces and 0 aborts in 25/25**
fresh `-jv` processes: one flat loop per driver with no side traces, so the
benchmark-suite health gate can pin the exact trace shape. `-jdump=i` confirms
the fast-function lowering (all guards are on the library function identity, so
a monkey-patched `math` table would exit the trace):

* `math/round`: `fun EQ math.floor` + `num FPMATH floor`, then `fun EQ math.ceil`
  + `num FPMATH ceil`,
* `math/clamp`: `fun EQ math.min` + `int MIN`/`int MIN +40` and `fun EQ math.max`
  + `int MAX`/`int MAX +60` (integer specialization, third argument folded on
  top of the first two),
* `math/sqrt`: `fun EQ math.abs` + `num ABS`, `fun EQ math.sqrt` +
  `num FPMATH sqrt`, `fun EQ math.floor` + `num FPMATH floor`.

No new abort family, no `jit.off` fallback, no allowlist entry.

### New `test/regression/tests/test_math.lua` (33 assertions)

- pinned small values and the zero-round / no-iteration edges for all three
  drivers, including the clamp period boundary (`clamp_sum(1, 50) = 5039`, i.e.
  5050 minus the eleven clamped steps) and the sqrt mirror pins
  (`sqrt_sum(1, 2) = 3`, `1, 3 = 13`),
- a `rounds = 0..5` x `n = 0..40` model grid for rounding and clamping and a
  `rounds = 0..5` x `m = 0..12` grid for the sqrt driver, where the models use
  integer arithmetic (`(i - i % 2) / 2`, `(i + 3 - (i + 3) % 4) / 4`), plain
  conditionals and the `k * (2k + 1)` count - never `math.floor`/`math.ceil`/
  `math.min`/`math.max`/`math.sqrt` themselves,
- sensitivity assertions (`round_sum(1, 5) = 12`, not the plain 15;
  `clamp_sum(1, 50)` is not the unclamped 5050; `sqrt_sum(1, 4) = 34`),
- JIT/interpreter parity at 5 x 20000 (round, clamp) and 3 x 300 (sqrt), plus
  `assert_traced` for all three drivers.

Mutation checks (all reverted, each caught by a pinned value):

| Mutation | Caught by |
| --- | --- |
| `math.floor` -> `math.ceil` in the rounding driver | pin 3 (1 vs 2) |
| `math.min` -> `math.max` | pin 9 (101 vs 198) |
| drop the `40` clamp from `math.min` | pin 11 (5039 vs 5104) |
| drop the `60` clamp from `math.max` | pin 11 (5039 vs 4985) |
| drop `math.sqrt` | pin 16 (3 vs 6) |
| drop `math.abs` (sqrt of a negative) | pin 16 (3 vs nan) |
| `math.floor` -> `math.ceil` around the root | pin 16 (3 vs 5) |

### Gate changes

`test/regression/tests/test_bench_suite.lua` now expects **twelve** benchmark
files and 36 benchmarks, pins the three new checksums, gives `math.lua`
`benchmarks = 3` and `trace_limit = 8` (stable count 3), and asserts the exact
"3 root loop traces" shape, so a driver that stopped being compiled or needed a
side trace fails the gate. (108 -> 118 assertions.)

### Verification

- No existing workload changed: every checksum in the appended report is
  identical to the previous one, and the whole-suite `-jv` counts are unchanged
  (algorithms 71, call 6, closure 6-7, coroutine 9, ffi 6, iter 13, numeric 3,
  oop 6, pattern 14, string 8, table 12 traces, all 0 aborts); `math.lua` adds 3.
- The fresh report appended above was recorded with the same 5-sample median
  method; that run was faster overall than the previous one (e.g.
  `algorithms/fib` 41.1 -> 16.4 ms), so absolute medians are only comparable
  within a report.
- `./check.sh` passes: 25 regression files / 894 assertions (was 24 / 851 at the
  Phase 8 commit, plus 33 new and 10 gate assertions), plus the unchanged unit
  suite (101 assertions) and external corpus (505/508, 3 known failures).


## Benchmark results (2026-12-10T22:45:07Z)

LuaJIT: `LuaJIT 2.1.1796942212 -- Copyright (C) 2005-2026 Mike Pall. https://luajit.org/`

Timed runs per benchmark: 5 (median).

| Benchmark | Median (ms) | Checksum |
| --- | ---: | ---: |
| algorithms/comparator_sort | 12.643 | 963484782 |
| algorithms/fib | 16.368 | 25000000 |
| algorithms/matmul | 7.186 | 5212 |
| algorithms/quicksort | 12.082 | 106426113807872 |
| algorithms/search | 19.084 | 59994 |
| algorithms/sieve | 21.028 | 216816 |
| call/pcall | 10.253 | 23520016800000 |
| call/tailcall | 8.635 | 8640007200000 |
| call/vararg | 11.803 | 46080144000000 |
| closure/iterator | 13.003 | 17280014400000 |
| closure/upvalue | 10.718 | 24000000 |
| coroutine/resume | 12.076 | 80000200000 |
| coroutine/wrap | 12.457 | 320000400000 |
| ffi/memcpy | 9.882 | 120 |
| ffi/struct_sum | 9.266 | 1200000000000 |
| iter/ipairs | 11.220 | 12500012500000 |
| iter/next | 12.758 | 64000800000 |
| iter/pairs | 12.426 | 400002000000 |
| math/clamp | 18.779 | 604800000 |
| math/round | 18.835 | 96000008000000 |
| math/sqrt | 20.981 | 5329332000 |
| numeric/bit_mix | 17.028 | 377065184 |
| numeric/float_mix | 10.079 | 125000011250000 |
| numeric/int_sum | 12.599 | 400000020000000 |
| oop/arith | 14.971 | 16800000 |
| oop/chain | 8.018 | 60000000 |
| oop/method | 10.167 | 46080028800000 |
| pattern/gmatch | 10.559 | 1200000 |
| pattern/gsub | 10.883 | 1011850 |
| pattern/match | 11.959 | 432700 |
| strfast/byte | 18.840 | 2970000000 |
| strfast/char | 17.690 | 253499944 |
| strfast/rep | 20.526 | 20400000 |
| strfast/sub | 18.248 | 311999980 |
| string/concat | 14.200 | 4735200 |
| string/find | 10.210 | 12000000 |
| string/format | 16.054 | 3866680 |
| table/alloc_sum | 24.365 | 2000040000000 |
| table/array_sum | 13.583 | 200010000000 |
| table/hash_sum | 28.000 | 800400000 |

### JIT trace diagnostics (`-jv`, one run per file)

| File | Traces | Aborts |
| --- | ---: | ---: |
| algorithms.lua | 71 | 0 |
| call.lua | 6 | 0 |
| closure.lua | 7 | 0 |
| coroutine.lua | 9 | 0 |
| ffi.lua | 6 | 0 |
| iter.lua | 13 | 0 |
| math.lua | 3 | 0 |
| numeric.lua | 3 | 0 |
| oop.lua | 6 | 0 |
| pattern.lua | 14 | 0 |
| strfast.lua | 7 | 0 |
| string.lua | 8 | 0 |
| table.lua | 12 | 0 |

### Abort reasons (`-jv`, one run per file)

No aborted trace recordings.

## Phase 10: String Fast-Function Coverage (2026-12-10)

### New `bench/strfast.lua` family

The string family only covers `table.concat` / `string.find` /
`string.format` and the pattern family only `gsub` / `gmatch` / `match`, so the
recorder's *string* fast functions (`src/lj_ffrecord.c`, "String library fast
functions") had no timed workload, even though they are the path that turns a
library call into IR instead of a C call:

* `string.byte` -> `IR_STRREF` + `IR_XLOAD` of one byte (the one-character case
  of `recff_string_range`),
* `string.char` -> `IR_TOSTR` per argument plus `IR_BUFPUT` / `IR_BUFSTR`,
* `string.sub` -> `IR_SNEW` over the string's bytes (`recff_string_range`'s
  string path),
* `string.rep` -> `IRCALL_lj_buf_putstr_rep` plus `IR_BUFSTR`.

`bench/lib/strfast.lua` holds the workloads (the sieve/quicksort/... pattern, so
the regression test runs the benchmark's exact code). Every checksum is an
exact integer well below 2^53 and is recomputed by an independent plain-Lua
model in the test, never by calling the function under test:

| Benchmark | Workload | Model | Checksum |
| --- | --- | --- | ---: |
| `strfast/byte` | 30 rounds of `string.byte(s, i)` over `("abcde"):rep(200000)` | `495 * n * rounds` (`"abcde"` sums to 495) | 2970000000 |
| `strfast/char` | 4 x 250000 steps of `string.char(65 + i%26, 97 + (7i)%26, 48 + i%10, 10)` plus the length and all four bytes | `224 + i%26 + (7i)%26 + i%10` per step | 253499944 |
| `strfast/sub` | 2 rounds of a five-byte `string.sub` window per start of `("abcde"):rep(300000)`, slice used as a table key | `rounds * (520 * n - 10)` | 311999980 |
| `strfast/rep` | 12 x 100000 steps of `string.rep("ab", i % 16 + 1)` | 272 bytes per 16-step cycle = `17 * n * rounds` | 20400000 |

Medians in the report above: byte 18.840 ms, char 17.690 ms, sub 18.248 ms,
rep 20.526 ms.

The `string.sub` driver feeds the slice to a table key on purpose. With only
its length observed (`b = b + #string.sub(...)`) the optimizer folds the whole
`IR_SNEW` away: `-jdump=i` then shows a `STRREF` + `XLOAD` straight from the
source string, i.e. the fast function's allocation path never runs. Keying the
slice forces the real string. The checksum is the same either way (the sum of
the window lengths and their first bytes does not depend on the table), so the
health gate pins the trace count - see below - to keep the allocation path
covered.

### Trace diagnostics: 7 traces, 4 root loops, zero aborts in 140/140 processes

The file records **exactly 7 traces / 4 root loop traces / 3 side traces and 0
aborts in 140/140** fresh `-jv` processes:

* `byte`: the inner per-byte loop is the root loop trace, the nested `rounds`
  loop records one side trace,
* `char`: one flat loop, one root loop trace,
* `sub`: the inner loop is the root loop trace, the tail-window path and the
  table-keyed store record two side traces,
* `rep`: one flat loop, one root loop trace.

`-jdump=i` confirms the lowering: `STRREF` + `u8 XLOAD` for `string.byte`,
`TOSTR CHAR` x4 + `BUFPUT` + `BUFSTR` for `string.char`, `str SNEW` for
`string.sub`, and `CALLL lj_buf_putstr_rep` + `BUFSTR` for `string.rep`. No new
abort family, no `jit.off` fallback, no allowlist entry.

### New `test/regression/tests/test_strfast.lua` (36 assertions)

- Pins the byte-workload pattern itself (`"abcde"` sums to 495) before using
  that constant in the model, so a rewritten pattern cannot silently make the
  model agree with a workload it no longer describes.
- Pinned small values and the zero-round / empty-input edges for all four
  drivers, including `char_sum(1, 1) = 233`, `sub_sum(1, 1) = 510` (with an
  explicit assertion that it is *not* the unclipped 520) and
  `rep_sum(1, 16) = 272`.
- `rounds = 0..3` x `n = 0..20` grids for byte/char/sub and a `0..3` x `0..32`
  grid for rep, against models built from the documented byte formulas with
  plain arithmetic (no `string.byte` / `char` / `sub` / `rep` in the model).
- JIT/interpreter parity at 5 x 2000 (byte, char), 3 x 1000 (sub) and 5 x 1000
  (rep), plus `assert_traced` for all four drivers.

Mutation checks (all reverted, each caught by a pinned value):

| Mutation | Caught by |
| --- | --- |
| `string.byte(s, i)` -> `+ 1` | pin 4 (495 vs 500) |
| pattern `"abcde"` -> `"abcdx"` | pin 4 (495 vs 514) |
| `65 + i % 26` -> `64 + i % 26` in `string.char` | pin 7 (233 vs 232) |
| `string.sub(s, i, i + 4)` -> `i + 3` | pin 12 (510 vs 509) |
| drop the `string.byte(t, 1)` term | pin 12 (510 vs 15) |
| `i % 16` -> `i % 8` in `string.rep` | pin 19 (272 vs 144) |
| drop `seen[t] = true` (allocation path) | health gate: 7 -> 6 traces |

### Gate changes

`test/regression/tests/test_bench_suite.lua` now expects **thirteen** benchmark
files and 40 benchmarks, pins the four new checksums, gives `strfast.lua`
`benchmarks = 4` and `trace_limit = 10`, and asserts the exact shape: 4 root
loop traces (one per driver) and 7 traces in total (4 root loops + 3 side
traces). The exact total is what catches a "simplification" of the `sub` driver
that stops allocating. (118 -> 130 assertions.)

### Verification

- No existing workload changed: every checksum in the appended report is
  identical to the previous one and the whole-suite `-jv` counts are unchanged
  (algorithms 71, call 6, closure 6-7, coroutine 9, ffi 6, iter 13, math 3,
  numeric 3, oop 6, pattern 14, string 8, table 12 traces, all 0 aborts);
  `strfast.lua` adds 7.
- Trace stability was measured over 140 fresh processes (40 for the first
  layout, 100 for the final one): always 7 traces, 4 root loops, 0 aborts. That
  is why this family, unlike `closure.lua`, can pin the exact total.
- `./check.sh` passes: 26 regression files / 942 assertions (was 25 / 894 at the
  Phase 9 commit, plus 36 new and 12 gate assertions), plus the unchanged unit
  suite (101 assertions) and external corpus (505/508, 3 known failures).

## Benchmark results (2026-12-10T22:49:15Z)

LuaJIT: `LuaJIT 2.1.1796942212 -- Copyright (C) 2005-2026 Mike Pall. https://luajit.org/`

Timed runs per benchmark: 5 (median).

| Benchmark | Median (ms) | Checksum |
| --- | ---: | ---: |
| algorithms/comparator_sort | 12.888 | 963484782 |
| algorithms/fib | 17.204 | 25000000 |
| algorithms/matmul | 7.441 | 5212 |
| algorithms/quicksort | 12.724 | 106426113807872 |
| algorithms/search | 19.722 | 59994 |
| algorithms/sieve | 20.781 | 216816 |
| call/pcall | 10.571 | 23520016800000 |
| call/tailcall | 8.973 | 8640007200000 |
| call/vararg | 12.364 | 46080144000000 |
| closure/iterator | 13.504 | 17280014400000 |
| closure/upvalue | 11.267 | 24000000 |
| coroutine/resume | 12.488 | 80000200000 |
| coroutine/wrap | 12.989 | 320000400000 |
| ffi/memcpy | 9.915 | 120 |
| ffi/struct_sum | 9.480 | 1200000000000 |
| iter/ipairs | 11.752 | 12500012500000 |
| iter/next | 13.374 | 64000800000 |
| iter/pairs | 13.023 | 400002000000 |
| math/clamp | 19.576 | 604800000 |
| math/round | 19.336 | 96000008000000 |
| math/sqrt | 21.621 | 5329332000 |
| numeric/bit_mix | 17.349 | 377065184 |
| numeric/float_mix | 10.474 | 125000011250000 |
| numeric/int_sum | 13.133 | 400000020000000 |
| oop/arith | 15.213 | 16800000 |
| oop/chain | 8.152 | 60000000 |
| oop/method | 10.296 | 46080028800000 |
| pattern/gmatch | 11.014 | 1200000 |
| pattern/gsub | 11.444 | 1011850 |
| pattern/match | 12.490 | 432700 |
| strfast/byte | 18.875 | 2970000000 |
| strfast/char | 16.784 | 253499944 |
| strfast/rep | 20.526 | 20400000 |
| strfast/sub | 18.315 | 311999980 |
| string/concat | 14.006 | 4735200 |
| string/find | 10.183 | 12000000 |
| string/format | 15.925 | 3866680 |
| table/alloc_sum | 24.585 | 2000040000000 |
| table/array_sum | 13.614 | 200010000000 |
| table/hash_sum | 28.086 | 800400000 |
| table/insert_remove | 23.489 | 360018000200000 |

### JIT trace diagnostics (`-jv`, one run per file)

| File | Traces | Aborts |
| --- | ---: | ---: |
| algorithms.lua | 71 | 0 |
| call.lua | 6 | 0 |
| closure.lua | 7 | 0 |
| coroutine.lua | 9 | 0 |
| ffi.lua | 6 | 0 |
| iter.lua | 13 | 0 |
| math.lua | 3 | 0 |
| numeric.lua | 3 | 0 |
| oop.lua | 6 | 0 |
| pattern.lua | 14 | 0 |
| strfast.lua | 7 | 0 |
| string.lua | 8 | 0 |
| table.lua | 19 | 0 |

### Abort reasons (`-jv`, one run per file)

No aborted trace recordings.

## Phase 11: Table-Library Coverage (2026-12-10)

### Why the table family had a gap

`bench/table.lua` only timed raw array stores, hash stores and table
allocation, i.e. `TNEW`/`HSTORE`/`ALOAD`. The two library entry points that
mutate an array's *length* were never timed or trace-checked:

* `table.insert(t, v)` with two arguments is the recorder's simple-push fast
  function (`recff_table_insert` in `src/lj_ffrecord.c`): it reads the array
  length with `IR_ALEN` and records an ordinary index store at `#t + 1`, so the
  length guard and the array-growth path are part of the trace,
* `table.remove(t)` is *not* a fast function - `src/lib_table.c` implements it
  as `LJLIB_LUA(table_remove)`, i.e. ordinary Lua bytecode (`#`, `rawget`,
  `rawset`). It is traced in the caller's trace through the normal Lua
  function-call path, which makes it the only timed workload that inlines a
  library function's own bytecode rather than a fast function or an FFI call.

### New `table/insert_remove` benchmark

`bench/lib/table.lua` gained `M.insert_remove(rounds, n)`: each round builds a
fresh array with `table.insert(t, i)` and then drains it from the tail with
`table.remove(t)`, accumulating `removed * i` (the removal step). The
position weight matters: removing `n, n-1, ..., 1` gives
`sum(i * (n + 1 - i)) = n(n + 1)(n + 2)/6` per round, while removing from the
front would give `sum(i * i) = n(n + 1)(2n + 1)/6`. Without the weight both
drains sum to `n(n + 1)/2` and the checksum could not tell them apart.

`bench/table.lua` runs it at 10 rounds x 60000: checksum 360018000200000
(= `10 * 60000*60001*60002 / 6`, exact and far below 2^53), 23.489 ms in the
appended report and 22.464 / 22.652 ms in two filtered 5-sample reports, so it
sits inside the 15-30 ms band.

`-jdump=i` confirms the lowering: a `HREFK "insert"` function guard followed by
`int ALEN <tab> nil` (the guard-less length read the fast function emits) and
the sparse store for the push, plus `int ALEN <tab> <len>` for the `#t` read
inside `table.remove`'s bytecode. The drain loop's weight and the push loop are
both compiled.

### Trace diagnostics: 19 traces, 7 root loops, zero aborts in 25/25 processes

`bench/table.lua` rises from 12 to **19 traces and 0 aborts, identical in 25/25
fresh `-jv` processes**, still well under the unchanged ceiling of 30. The
seven root loop traces are the two loops of `array_sum` (store, load), the two
of `hash_sum`, the record loop of `alloc_sum`, and the new push and drain loops
of `insert_remove`. No new abort family, no `jit.off` fallback, no allowlist
entry. (The drain loop also records one side loop trace and the push loop two
side traces, because the first iterations of a fresh table start in a
different array-growth state.)

### New coverage in `test/regression/tests/test_table.lua` (26 -> 40 assertions)

- Pinned values and the zero-round / zero-element edges, including
  `insert_remove(1, 1) = 1`, `insert_remove(1, 10) = 220` and
  `insert_remove(2, 10) = 440`, plus an explicit assertion that the result is
  220 and *not* the front-removal 385.
- `insert_remove` added to the existing `rounds = 0..5` x `n = 0..100` grid,
  against `rounds * n(n + 1)(n + 2)/6` (exact: the largest product is
  `5 * 100 * 101 * 102 / 6 = 858500`).
- JIT/interpreter parity at 5 x 300 (22,725,500) and `assert_traced`.
- Dispatch assertions: wrapping `table.insert` / `table.remove` with counting
  wrappers keeps the result at 440 but must observe exactly 20 calls each, so
  a rewrite that appends with `t[i] = i` (same checksum) is still caught; the
  wrappers are then restored and the result is re-checked.

Mutation checks (all reverted):

| Mutation | Caught by |
| --- | --- |
| `table.remove(t)` -> `table.remove(t, 1)` (front drain) | pin 18 (220 vs 385) |
| drop the `* i` weight | grid (220 vs 55) |
| `table.insert(t, i)` -> `t[i] = i` | dispatch assertion (20 inserts vs 0) |
| delete `table.remove` call from the loop | pin 18 (0 vs 220) |

### Gate changes

`test/regression/tests/test_bench_suite.lua` pins the new checksum, gives
`table.lua` `benchmarks = 4` (ceiling unchanged at 30), and adds a
deterministic "7 root loop traces" assertion for the table family - the same
shape as the `oop`/`iter`/`math`/`strfast` assertions - so a workload loop that
stops being traced cannot hide behind the file total. (130 -> 132 assertions.)

### Verification

- No existing workload changed: every checksum in the appended report is
  identical to the previous report's (verified by diffing the two report
  tables: 40 -> 41 rows, the only new row is `table/insert_remove`) and the
  `-jv` counts of the other twelve files are unchanged.
- Trace stability: 19 traces / 7 root loops / 0 aborts in 25/25 fresh
  processes.
- `./check.sh` passes: 26 regression files / 958 assertions (was 26 / 942;
  `test_table.lua` 26 -> 40, the gate 130 -> 132), plus the unchanged unit
  suite (101 assertions) and external corpus (505/508, 3 known failures).

## Benchmark results (2026-12-10T22:53:51Z)

LuaJIT: `LuaJIT 2.1.1796943018 -- Copyright (C) 2005-2026 Mike Pall. https://luajit.org/`

Timed runs per benchmark: 5 (median).

| Benchmark | Median (ms) | Checksum |
| --- | ---: | ---: |
| algorithms/comparator_sort | 12.572 | 963484782 |
| algorithms/fib | 16.417 | 25000000 |
| algorithms/matmul | 7.145 | 5212 |
| algorithms/quicksort | 12.040 | 106426113807872 |
| algorithms/search | 19.090 | 59994 |
| algorithms/sieve | 20.906 | 216816 |
| call/pcall | 10.396 | 23520016800000 |
| call/tailcall | 8.831 | 8640007200000 |
| call/vararg | 11.777 | 46080144000000 |
| closure/iterator | 12.976 | 17280014400000 |
| closure/upvalue | 10.733 | 24000000 |
| conv/tonumber | 20.413 | 450001500000 |
| conv/tostring | 18.737 | 1688895 |
| coroutine/resume | 12.014 | 80000200000 |
| coroutine/wrap | 12.455 | 320000400000 |
| ffi/memcpy | 9.836 | 120 |
| ffi/struct_sum | 9.392 | 1200000000000 |
| iter/ipairs | 11.392 | 12500012500000 |
| iter/next | 12.896 | 64000800000 |
| iter/pairs | 12.355 | 400002000000 |
| math/clamp | 18.760 | 604800000 |
| math/round | 18.827 | 96000008000000 |
| math/sqrt | 21.040 | 5329332000 |
| numeric/bit_mix | 16.753 | 377065184 |
| numeric/float_mix | 10.082 | 125000011250000 |
| numeric/int_sum | 12.593 | 400000020000000 |
| oop/arith | 15.003 | 16800000 |
| oop/chain | 8.039 | 60000000 |
| oop/method | 10.167 | 46080028800000 |
| pattern/gmatch | 10.558 | 1200000 |
| pattern/gsub | 10.937 | 1011850 |
| pattern/match | 12.083 | 432700 |
| strfast/byte | 18.855 | 2970000000 |
| strfast/char | 17.292 | 253499944 |
| strfast/rep | 20.528 | 20400000 |
| strfast/sub | 18.481 | 311999980 |
| string/concat | 14.269 | 4735200 |
| string/find | 10.373 | 12000000 |
| string/format | 16.098 | 3866680 |
| table/alloc_sum | 24.437 | 2000040000000 |
| table/array_sum | 13.587 | 200010000000 |
| table/hash_sum | 27.869 | 800400000 |
| table/insert_remove | 23.295 | 360018000200000 |

### JIT trace diagnostics (`-jv`, one run per file)

| File | Traces | Aborts |
| --- | ---: | ---: |
| algorithms.lua | 71 | 0 |
| call.lua | 6 | 0 |
| closure.lua | 7 | 0 |
| conv.lua | 2 | 0 |
| coroutine.lua | 9 | 0 |
| ffi.lua | 6 | 0 |
| iter.lua | 13 | 0 |
| math.lua | 3 | 0 |
| numeric.lua | 3 | 0 |
| oop.lua | 6 | 0 |
| pattern.lua | 14 | 0 |
| strfast.lua | 7 | 0 |
| string.lua | 8 | 0 |
| table.lua | 19 | 0 |

### Abort reasons (`-jv`, one run per file)

No aborted trace recordings.

### Baseline comparison (`--baseline BENCH_LOG.md`)

Allowed slowdown: +20.0% and +0.5 ms per benchmark.

| Benchmark | Baseline (ms) | Current (ms) | Delta | Checksum | Verdict |
| --- | ---: | ---: | ---: | --- | --- |
| algorithms/comparator_sort | 12.888 | 12.572 | -2.5% | 963484782 | ok |
| algorithms/fib | 17.204 | 16.417 | -4.6% | 25000000 | ok |
| algorithms/matmul | 7.441 | 7.145 | -4.0% | 5212 | ok |
| algorithms/quicksort | 12.724 | 12.040 | -5.4% | 106426113807872 | ok |
| algorithms/search | 19.722 | 19.090 | -3.2% | 59994 | ok |
| algorithms/sieve | 20.781 | 20.906 | +0.6% | 216816 | ok |
| call/pcall | 10.571 | 10.396 | -1.7% | 23520016800000 | ok |
| call/tailcall | 8.973 | 8.831 | -1.6% | 8640007200000 | ok |
| call/vararg | 12.364 | 11.777 | -4.7% | 46080144000000 | ok |
| closure/iterator | 13.504 | 12.976 | -3.9% | 17280014400000 | ok |
| closure/upvalue | 11.267 | 10.733 | -4.7% | 24000000 | ok |
| conv/tonumber | - | 20.413 | - | 450001500000 | new |
| conv/tostring | - | 18.737 | - | 1688895 | new |
| coroutine/resume | 12.488 | 12.014 | -3.8% | 80000200000 | ok |
| coroutine/wrap | 12.989 | 12.455 | -4.1% | 320000400000 | ok |
| ffi/memcpy | 9.915 | 9.836 | -0.8% | 120 | ok |
| ffi/struct_sum | 9.480 | 9.392 | -0.9% | 1200000000000 | ok |
| iter/ipairs | 11.752 | 11.392 | -3.1% | 12500012500000 | ok |
| iter/next | 13.374 | 12.896 | -3.6% | 64000800000 | ok |
| iter/pairs | 13.023 | 12.355 | -5.1% | 400002000000 | ok |
| math/clamp | 19.576 | 18.760 | -4.2% | 604800000 | ok |
| math/round | 19.336 | 18.827 | -2.6% | 96000008000000 | ok |
| math/sqrt | 21.621 | 21.040 | -2.7% | 5329332000 | ok |
| numeric/bit_mix | 17.349 | 16.753 | -3.4% | 377065184 | ok |
| numeric/float_mix | 10.474 | 10.082 | -3.7% | 125000011250000 | ok |
| numeric/int_sum | 13.133 | 12.593 | -4.1% | 400000020000000 | ok |
| oop/arith | 15.213 | 15.003 | -1.4% | 16800000 | ok |
| oop/chain | 8.152 | 8.039 | -1.4% | 60000000 | ok |
| oop/method | 10.296 | 10.167 | -1.3% | 46080028800000 | ok |
| pattern/gmatch | 11.014 | 10.558 | -4.1% | 1200000 | ok |
| pattern/gsub | 11.444 | 10.937 | -4.4% | 1011850 | ok |
| pattern/match | 12.490 | 12.083 | -3.3% | 432700 | ok |
| strfast/byte | 18.875 | 18.855 | -0.1% | 2970000000 | ok |
| strfast/char | 16.784 | 17.292 | +3.0% | 253499944 | ok |
| strfast/rep | 20.526 | 20.528 | +0.0% | 20400000 | ok |
| strfast/sub | 18.315 | 18.481 | +0.9% | 311999980 | ok |
| string/concat | 14.006 | 14.269 | +1.9% | 4735200 | ok |
| string/find | 10.183 | 10.373 | +1.9% | 12000000 | ok |
| string/format | 15.925 | 16.098 | +1.1% | 3866680 | ok |
| table/alloc_sum | 24.585 | 24.437 | -0.6% | 2000040000000 | ok |
| table/array_sum | 13.614 | 13.587 | -0.2% | 200010000000 | ok |
| table/hash_sum | 28.086 | 27.869 | -0.8% | 800400000 | ok |
| table/insert_remove | 23.489 | 23.295 | -0.8% | 360018000200000 | ok |

Baseline comparison passed.

## Phase 12: Conversion Fast-Function Coverage (2026-12-10)

### Why the suite had a gap

Every family so far times arithmetic, table/iterator walks, or library calls
that the recorder lowers to a fixed fast function. The two number/string
conversions were never timed or trace-checked, although they are two distinct
recorder paths in `src/lj_ffrecord.c` (see "Conversion library fast
functions"):

* `tostring(number)` (`recff_tostring`) emits `IR_TOSTR`, i.e. `lj_strfmt`'s
  number formatting and a string allocation happen *inside* the trace, after a
  guard on the `tostring` function object,
* `tonumber(string)` (`recff_tonumber`) emits `IR_STRTO`, i.e. the string scan
  that turns a runtime string back into a number. The recorded string only
  fixes the parse; the conversion itself is in the trace.

Both are used by ordinary code (logging, serialization, config parsing), and
both mix a library fast function with string allocation/scanning, which no
other family does.

### New `conv` family

`bench/lib/conv.lua` has two flat loops (`n * rounds` iterations, the shape the
numeric/math/strfast families use, so each records one root loop trace):

* `M.tostring_sum(rounds, n)` adds the decimal length of every integer in
  `1 .. n * rounds` (`#tostring(i)`), i.e. `IR_TOSTR` plus a `str.len` load.
* `M.tonumber_sum(rounds, n)` formats `i`, appends a zero and parses the result
  back (`tonumber(tostring(i) .. "0")`), so the value really travels through a
  string and both `IR_TOSTR` and `IR_STRTO` are in the same loop.

`bench/conv.lua` runs them at 3 x 100000 and 2 x 150000: checksums 1688895
(`sum of digit counts 1..300000`) and 450001500000 (`10 * sum(1..300000)`),
both exact integers far below 2^53. The appended report gives a 18.737 ms
median for `conv/tostring` and 20.413 ms for `conv/tonumber`; three filtered
5-sample reports give 18.593 / 18.774 / 18.780 and 20.117 / 20.408 / 20.426 ms,
so both sit inside the 15-30 ms band.

The appended zero in `tonumber_sum` is deliberate: a plain round trip
(`tonumber(tostring(i))`) sums to `sum(i)`, which is exactly the value a
"simplification" to `s + i` would produce, so the checksum could not tell the
conversion from arithmetic. Appending the zero makes the result 10x the plain
sum, and a dispatch assertion (below) covers the remaining "same result, no
call" rewrite.

### Trace diagnostics: 2 traces / 2 root loops / zero aborts in 25/25 processes

`-jv` records **exactly 2 traces, both root loop traces, and 0 aborts in 25/25
fresh processes**. `-jdump` confirms the lowering:

```
TRACE 1 (conv.lua:27, tostring_sum)
0009 >  p64 HREFK  0008  "tostring" @54
0010 >  fun HLOAD  0009
0011 >  fun EQ     0010  tostring
0012    str TOSTR  0003  INT
0013    int FLOAD  0012  str.len
...
0020    str TOSTR  0017  INT      (inside the loop body)
0021    int FLOAD  0020  str.len

TRACE 2 (conv.lua:41, tonumber_sum)
0014    str TOSTR  0003  INT
0018 >  str BUFSTR 0017  0015     (concat with "0")
0020 >  num STRTO  0018           (tonumber of the built string)
...
0030 >  str BUFSTR 0029  0027
0031 >  num STRTO  0030
```

No `NYI` fallback, no `jit.off`, no allowlist entry: both conversions are
compiled, including the allocation (`TOSTR`/`BUFSTR`) and the scan (`STRTO`).

### New coverage in `test/regression/tests/test_conv.lua` (35 assertions)

* Models that do not call the conversions: `digit_count()` counts decimal
  digits with repeated integer division (pinned at 1, 9, 10, 999, 1000), and
  `tonumber_model(rounds, n) = 5 * N * (N + 1)` with `N = n * rounds` is the
  closed form of `10 * sum(1..N)`.
* Pinned values and the zero-round / zero-step edges, including the
  power-of-ten digit boundaries (`tostring_sum(1, 99) = 189`,
  `tostring_sum(1, 100) = 192`, `tostring_sum(1, 1000) = 2893`) and
  `tonumber_sum(1, 10) = 550` with an explicit assertion that it is *not* 55.
* The full `rounds = 0..3` x `n = 0..40` grid for both drivers against those
  models.
* JIT/interpreter parity at 5 x 2000 and `assert_traced` for both drivers.
* Dispatch assertions: wrapping the global `tostring` / `tonumber` in counting
  wrappers must keep the results (5 and 150 at 1 x 5) and must observe exactly
  one call per loop step, so a rewrite that formats or parses differently (or
  replaces the conversion with arithmetic) is caught even when the checksum
  agrees. The wrappers are always restored, and the results are re-checked
  afterwards.

Mutation checks (all reverted):

| Mutation | Caught by |
| --- | --- |
| `tostring(i)` -> `string.format("%d", i)` (same checksum) | dispatch assertion (5 tostring calls vs 0) |
| `tonumber(tostring(i) .. "0")` -> `10 * i` (same checksum) | dispatch assertion (5 tonumber calls vs 0) |
| drop the appended `"0"` | pin 16 (`tonumber_sum(1, 1)` 1 vs 10) |
| `tostring(i)` -> `tostring(i * 10)` | digit grid against the model |

### Gate changes

`test/regression/tests/test_bench_suite.lua` expects **fourteen** benchmark
files / 43 benchmarks, pins the two new checksums, gives `conv.lua` a trace
ceiling of 8 and an exact "2 root loop traces and exactly 2 traces" assertion,
so a conversion that fell back to an interpreted C call (or needed a side
trace) cannot hide behind the file total. (132 -> 142 assertions.)

### Verification

* No existing workload changed: the appended report's 41 previous rows are
  byte-identical in checksum, and `--baseline BENCH_LOG.md` reports every one
  of them `ok` (largest delta +3.0%, within the 20% tolerance), with the two
  new rows marked `new`.
* Trace stability: 2 traces / 2 root loops / 0 aborts in 25/25 fresh
  processes.
* `./check.sh` passes: 27 regression files / 1003 assertions (was 26 / 958;
  `test_conv.lua` 35 new, the gate 132 -> 142), plus the unchanged unit suite
  (101 assertions) and external corpus (505/508, 3 known failures).

## Benchmark results (2026-12-10T23:01:54Z)

LuaJIT: `LuaJIT 2.1.1796943306 -- Copyright (C) 2005-2026 Mike Pall. https://luajit.org/`

Timed runs per benchmark: 5 (median).

| Benchmark | Median (ms) | Checksum |
| --- | ---: | ---: |
| bit/hex | 27.319 | 54308910816 |
| bit/mix | 28.258 | 343364547264 |
| bit/shift | 26.155 | 126242226395 |

### JIT trace diagnostics (`-jv`, one run per file)

| File | Traces | Aborts |
| --- | ---: | ---: |
| bit.lua | 3 | 0 |

### Abort reasons (`-jv`, one run per file)

No aborted trace recordings.

### Baseline comparison (`--baseline BENCH_LOG.md`)

Allowed slowdown: +20.0% and +0.5 ms per benchmark.

| Benchmark | Baseline (ms) | Current (ms) | Delta | Checksum | Verdict |
| --- | ---: | ---: | ---: | --- | --- |
| bit/hex | - | 27.319 | - | 54308910816 | new |
| bit/mix | - | 28.258 | - | 343364547264 | new |
| bit/shift | - | 26.155 | - | 126242226395 | new |

Baseline-only benchmarks (not measured in this run): algorithms/comparator_sort, algorithms/fib, algorithms/matmul, algorithms/quicksort, algorithms/search, algorithms/sieve, call/pcall, call/tailcall, call/vararg, closure/iterator, closure/upvalue, conv/tonumber, conv/tostring, coroutine/resume, coroutine/wrap, ffi/memcpy, ffi/struct_sum, iter/ipairs, iter/next, iter/pairs, math/clamp, math/round, math/sqrt, numeric/bit_mix, numeric/float_mix, numeric/int_sum, oop/arith, oop/chain, oop/method, pattern/gmatch, pattern/gsub, pattern/match, strfast/byte, strfast/char, strfast/rep, strfast/sub, string/concat, string/find, string/format, table/alloc_sum, table/array_sum, table/hash_sum, table/insert_remove

Baseline comparison passed.

## Phase 13: Bit-Library Fast-Function Coverage (2026-12-10)

### Why the suite had a gap

The numeric family reaches `bit.rol`, `bit.bxor` and `bit.band` inside one
mixed loop, and the patterns family reaches nothing else; no other family
enters the bit library at all. So all but three of the recorder's bit fast
functions were never timed or trace-checked, although they are the paths every
32-bit hashing / checksum / PRNG loop in LuaJIT uses:

| fast function | recorder | IR |
| --- | --- | --- |
| `bit.band` / `bit.bor` / `bit.bxor` (n-ary) | `recff_bit_nary` | folded `IR_BAND` / `IR_BOR` / `IR_BXOR` chain |
| `bit.bnot`, `bit.bswap` | `recff_bit_unary` | `IR_BNOT`, `IR_BSWAP` |
| `bit.lshift` / `bit.rshift` / `bit.arshift` | `recff_bit_shift` | `IR_BSHL` / `IR_BSHR` / `IR_BSAR` |
| `bit.rol` / `bit.ror` | `recff_bit_shift` | `IR_BROL` / `IR_BROR` (flipped + negated on `LJ_TARGET_UNIFYROT`) |
| `bit.tobit` | `recff_bit_tobit` | `lj_opt_narrow_tobit` (a double -> int32 narrowing) |
| `bit.tohex` | `recff_bit_tohex` | `IR_BUFSTR` around a formatting buffer (allocates a string in the trace) |

### New `bit` family

`bench/lib/bit.lua` has three flat loops (`n * rounds` steps, the
numeric/math/strfast shape), so each records one root loop trace:

* `M.mix_sum(rounds, n)` — three-argument `bit.bor` / `bit.bxor` (the argument
  loop of `recff_bit_nary`), two-argument `bit.band`, `bit.bnot`, final
  `band(..., 0x7fff)` to keep the accumulator non-negative.
* `M.shift_sum(rounds, n)` — `lshift` / `rshift` / `rol` / `ror` with the
  varying amount `i % 31 + 1` (so the non-constant amount path is taken; on
  x64 the optimizer knows the modulo range and folds the 5-bit mask away), plus
  `arshift` of a value with bit 31 set, i.e. a real arithmetic shift.
* `M.hex_sum(rounds, n)` — `bit.tobit(4294967296.0 + i)` narrows a double,
  `bit.bswap` reverses the low half, `bit.tohex(b, 8)` formats an 8-character
  string, and both the string length and the narrowed value are accumulated so
  neither the allocation nor the narrowing can be dropped.

`bench/bit.lua` runs them at 4 x 5,500,000 (checksum 343364547264), 4 x
1,400,000 (126242226395) and 2 x 150,000 (54308910816). The appended report
gives 28.258 / 26.155 / 27.319 ms medians, and three filtered 5-sample reports
give 28.24-28.38 / 26.15 / 27.23-27.33 ms.

**Host note.** This session's machine measures 1.5-2x slower than the host that
recorded the Phase 1-12 baseline (same binary and checksums; `numeric/int_sum`
18.680 vs 12.593 ms, `math/round` 29.861 vs 18.827 ms, `table/array_sum`
28.434 vs 13.587 ms), so a full-suite `--baseline BENCH_LOG.md` run fails on
every family for environmental reasons. The report appended above was
therefore produced with a `bit.lua` filter: it records the new family's real
medians without overwriting the other 43 rows, which stay comparable to the
Phase 12 report (`--baseline` takes the last row per benchmark). The workload
sizes were scaled up ~1.4x from the first measurement so that they land in the
15-30 ms band on the reference host as well.

### Trace diagnostics: 3 traces / 3 root loops / zero aborts in 25/25 processes

`-jv` records **exactly 3 traces, all root loop traces, and 0 aborts in 25/25
fresh processes**. `-jdump` confirms every lowering:

```
TRACE 1 (bit.lua:36, mix_sum)
0013    int BAND   0003  +65535
0018    int BOR    0013  +37428          (bor(a, 0x1234, 0x8000), second arg folded)
0025    int BXOR   0024  0018            (bxor(b, i * 3, a) -> two chained BXOR)
0026    int BXOR   0025  0013
0030    int BNOT   0026
0031    int BAND   0030  +32767

TRACE 2 (bit.lua:61, shift_sum)
0020    int BSHL   0013  0019            (variable amount)
0024    int BSHR   0020  +8
0028    int BROL   0024  0019            (bit.rol)
0032    int BROL   0028  +29             (bit.ror -> flipped rotate, negated amount)
0037    int BSAR   0035  0019            (arshift of a negative value)
0042    int BSHR   0037  +16

TRACE 3 (bit.lua:86, hex_sum)
0012    num CONV   0003  num.int         (bit.tobit narrowing of 2^32 + i)
0023    int BSWAP  0021
0028    u64 CONV   0023  u64.int
0032 >  str BUFSTR 0031  0027           (bit.tohex allocation)
```

No `NYI` fallback, no `jit.off`, no allowlist entry. `i % 31 + 1` is a
non-constant shift amount, and `bit.ror` shows up as the unified `BROL` with
`+29`, both visible above.

**Discovered quirk (why the workload uses `2^32 + i`).** The first draft used
`bit.tobit(i * 1.5)`; `bit.tobit(1.5)` is **2**, not 1 — `lj_vm_tobit` adds
`2^52` and keeps the low dword, i.e. the hardware double-to-int conversion
rounds half to even. That is identical in the interpreter and the JIT (checked),
but it makes the expected value depend on the conversion's rounding mode. The
workload therefore narrows `4294967296.0 + i`, which wraps to `i` on any
platform, and the regression test models it as `to_int32(i)`.

### New coverage in `test/regression/tests/test_bit.lua` (42 assertions)

* An independent 32-bit model library built from plain arithmetic only: per-bit
  folds for `band`/`bor`/`bxor` (no `bit` calls), `shl` by repeated exact
  doubling modulo 2^32, `shr` by division, `sar` by floor division of the
  signed value, `rotl`/`rotr` from those, `bswap` by byte extraction.
* Pinned values and zero-round/no-iteration edges for all three drivers,
  including `shift_sum(1, 2048) = 10857935` (the first size where `a << 20` is
  negative, so the sign extension is observable).
* A `rounds = 0..3` x `n = 0..40` grid against the models for all three, plus a
  sensitivity assertion that the arithmetic-shift model differs from a logical
  one (10857935 vs 10833359 at 2048 steps).
* JIT/interpreter parity at 4 x 5000, 4 x 2000 and 2 x 500, plus
  `assert_traced` for every driver.

Mutation checks (all reverted):

| Mutation | Caught by |
| --- | --- |
| `bit.rol(w, k)` -> `bit.lshift(w, k)` | pin `shift_sum(1, 20)` (50994 vs 50982) |
| `bit.arshift` -> `bit.rshift` | pin `shift_sum(1, 2048)` (10857935 vs 10833359) |
| `bit.bor(a, 0x1234, 0x8000)` -> `bit.band(...)` | pin `mix_sum(1, 1)` |
| `bit.bxor(b, i * 3, a)` -> `bit.bxor(b, i, a)` | pin `mix_sum(1, 1)` |
| drop `bit.bnot` | pin `mix_sum(1, 1)` (28104 vs 4663) |
| `bit.tohex(b, 8)` -> `bit.tohex(b, 4)` | pin `hex_sum(1, 1)` (10 vs 6) |
| drop `bit.bswap` | pin `hex_sum(1, 1)` (10 vs 9) |
| `bit.tobit(2^32 + i)` -> `2^32 + i` | pin `hex_sum(1, 1)` (10 vs 4294967306) |

### Gate changes

`test/regression/tests/test_bench_suite.lua` now expects **fifteen** benchmark
files / 46 benchmarks, pins the three new checksums, gives `bit.lua` a trace
ceiling of 8, and asserts both "3 root loop traces" and "exactly 3 traces", so
a bit fast function that fell back to an interpreted call (or a driver that
needed a side trace) cannot hide behind the file total. The exact total also
pins the `bit.tohex` allocation path, which the checksum alone would not
(142 -> 153 assertions).

### Verification

* `./check.sh` passes: 28 regression files / 1056 assertions (was 27 / 1003;
  `test_bit.lua` 42 new, the gate 142 -> 153), plus the unchanged unit suite
  (101 assertions) and external corpus (505/508, 3 known failures).
* Trace stability: 3 traces / 3 root loops / 0 aborts in 25/25 fresh
  processes (75 traces total, all root loops).
* No existing workload changed: the appended filtered report contains only the
  three new `bit/*` rows, and its `--baseline BENCH_LOG.md` comparison reports
  them as `new` while leaving the other 43 rows untouched.

## Benchmark results (2026-12-10T23:10:20Z)

LuaJIT: `LuaJIT 2.1.1796943781 -- Copyright (C) 2005-2026 Mike Pall. https://luajit.org/`

Timed runs per benchmark: 5 (median).

| Benchmark | Median (ms) | Checksum |
| --- | ---: | ---: |
| strops/lower | 27.952 | 275400000 |
| strops/reverse | 25.773 | 232800000 |
| strops/upper | 28.123 | 198600000 |

### JIT trace diagnostics (`-jv`, one run per file)

| File | Traces | Aborts |
| --- | ---: | ---: |
| strops.lua | 3 | 0 |

### Abort reasons (`-jv`, one run per file)

No aborted trace recordings.

### Baseline comparison (`--baseline BENCH_LOG.md`)

Allowed slowdown: +20.0% and +0.5 ms per benchmark.

| Benchmark | Baseline (ms) | Current (ms) | Delta | Checksum | Verdict |
| --- | ---: | ---: | ---: | --- | --- |
| strops/lower | - | 27.952 | - | 275400000 | new |
| strops/reverse | - | 25.773 | - | 232800000 | new |
| strops/upper | - | 28.123 | - | 198600000 | new |

Baseline-only benchmarks (not measured in this run): algorithms/comparator_sort, algorithms/fib, algorithms/matmul, algorithms/quicksort, algorithms/search, algorithms/sieve, bit/hex, bit/mix, bit/shift, call/pcall, call/tailcall, call/vararg, closure/iterator, closure/upvalue, conv/tonumber, conv/tostring, coroutine/resume, coroutine/wrap, ffi/memcpy, ffi/struct_sum, iter/ipairs, iter/next, iter/pairs, math/clamp, math/round, math/sqrt, numeric/bit_mix, numeric/float_mix, numeric/int_sum, oop/arith, oop/chain, oop/method, pattern/gmatch, pattern/gsub, pattern/match, strfast/byte, strfast/char, strfast/rep, strfast/sub, string/concat, string/find, string/format, table/alloc_sum, table/array_sum, table/hash_sum, table/insert_remove

Baseline comparison passed.

## Phase 14: String Transformation Coverage (2026-12-10)

### Why the suite had a gap

String coverage had grown sideways but not over the whole-string
transformations. `bench/string.lua` times `table.concat`, plain `string.find`
and `string.format`; `bench/pattern.lua` times `gsub` / `gmatch` / `match`;
`bench/strfast.lua` times `byte` / `char` / `sub` / `rep`. None of them enters
`string.lower`, `string.upper` or `string.reverse`, which `src/lib_string.c`
declares as bytecode builtins (`LJLIB_ASM` + `LJLIB_REC(string_op ...)`) and
`src/lj_ffrecord.c` records through one shared entry point, `recff_string_op`:

| fast function | IR call | result |
| --- | --- | --- |
| `string.lower` | `IRCALL_lj_buf_putstr_lower` | `IR_BUFSTR` allocation |
| `string.upper` | `IRCALL_lj_buf_putstr_upper` | `IR_BUFSTR` allocation |
| `string.reverse` | `IRCALL_lj_buf_putstr_reverse` | `IR_BUFSTR` allocation |

This is the path parsing, normalization and serialization code spends its
string time in, and it had neither a timed workload nor a trace assertion.

### New `strops` family

`bench/lib/strops.lua` (shared with the regression test, like every other
family) exposes eight 10-character words that alternate upper/lower case from
an upper-case first letter, and three flat loops over `n * rounds` steps
(`i % 8 + 1` walks the word table, so each step's argument is a runtime string,
not a constant the recorder could specialize away):

* `M.lower_sum(rounds, n)` — `string.lower`.
* `M.upper_sum(rounds, n)` — `string.upper`.
* `M.reverse_sum(rounds, n)` — `string.reverse`.

`bench/strops.lua` runs them at 3 x 400,000 (1.2M = 150,000 full word cycles)
with checksums 275400000 / 198600000 / 232800000. Three filtered 5-sample
reports give lower 28.135 / 27.994 / 28.016 ms, upper 28.000 / 27.984 /
28.025 ms and reverse 25.800 / 25.658 / 25.703 ms; the appended report records
27.952 / 28.123 / 25.773 ms.

**Design note (a real trap this family had to avoid).** The accumulator is
`#w + string.byte(w, 1) + string.byte(w, 2)`. The obvious shape — length plus
the two *end* bytes — would have been blind to `string.reverse`: for the eight
words one cycle sums to 1566 with `#w + first + last` whether or not the word is
reversed, because the addition is symmetric. Reading two ordered positions from
the front instead separates them (untouched cycle 1580, reversed 1552), and it
also keeps `lower` (moves byte 1) and `upper` (moves byte 2) distinguishable
from each other and from a no-op. The regression test pins exactly those four
cycle sums.

The third loop is written per driver and not through a shared helper function:
a helper is hot enough to record its own root `return` trace, which would make
the trace count 4 and prevent the gate from pinning one trace per workload.

### Trace diagnostics: 3 traces / 3 root loops / zero aborts in 25/25 processes

`-jv` records **exactly 3 traces, all root loop traces, and 0 aborts in 25/25
fresh processes**. `-jdump=i` shows the lowering for each driver (the two
copies are the unrolled entry iteration plus the loop body):

```
TRACE 1 (strops.lua:62, lower_sum)
0029 >  p64 CALLL  lj_buf_putstr_lower  (0027 0025)
0030 >  str BUFSTR 0029  0027
0061 >  p64 CALLL  lj_buf_putstr_lower  (0059 0058)
0062 >  str BUFSTR 0061  0059

TRACE 2 (strops.lua:74, upper_sum)  -> CALLL lj_buf_putstr_upper + BUFSTR
TRACE 3 (strops.lua:86, reverse_sum) -> CALLL lj_buf_putstr_reverse + BUFSTR
```

`CALLL` (not plain `CALL`) is expected: the buffer call can throw, so the trace
carries a snapshot. No `NYI` fallback, no `jit.off`, no allowlist entry.

### New coverage in `test/regression/tests/test_strops.lua` (42 assertions)

* Models built from the word table plus ASCII byte arithmetic only — no
  `string.lower` / `string.upper` / `string.reverse` anywhere in the test — so a
  changed transformation cannot make the model agree with it.
* The word table's documented shape is pinned (8 words, each 10 characters
  alternating upper/lower from an upper-case first letter, first and last
  literals), so a rewritten table cannot make a model describe a workload the
  benchmark no longer runs.
* Pinned one-step values (225 / 161 / 209 for the second word the rotating
  index selects first), zero-round and zero-step edges, the four one-cycle sums
  (1836 lower, 1324 upper, 1552 reversed, 1580 untouched) and the explicit
  "each driver differs from the untouched accumulator, reverse differs *by
  value*" assertions.
* A `rounds = 0..3` x `n = 0..40` grid against the models, JIT/interpreter
  parity at 3 x 2000 and `assert_traced` for all three drivers.
* A dispatch assertion that replaces the exposed word and verifies each driver
  picks it up and still matches the models.

Mutation checks (all reverted):

| Mutation | Caught by |
| --- | --- |
| `lower_sum` calls `string.upper` | pin `lower_sum(1, 1)` (225 vs 161) |
| `upper_sum` calls `string.lower` | pin `upper_sum(1, 1)` |
| `reverse_sum` returns the word unchanged | pin `reverse_sum(1, 1)` (209 vs 225) |
| `reverse_sum` calls `string.lower` | pin `reverse_sum(1, 1)` |
| accumulator drops `string.byte(w, 2)` | pin and grid |
| `words[i % 8 + 1]` -> `words[1]` | pin `lower_sum(1, 1)` |
| a word literal edited | pin and grid |

### Gate changes

`test/regression/tests/test_bench_suite.lua` now expects **sixteen** benchmark
files / 49 benchmarks, pins the three new checksums, gives `strops.lua` a trace
ceiling of 8, and asserts "3 root loop traces" plus "exactly 3 traces", so a
transformation that fell back to an interpreted call (or a driver that needed a
side trace) cannot hide behind the file total (153 -> 164 assertions). Dropping
one `b.run` from `bench/strops.lua` fails "reports every expected benchmark",
and changing a workload size fails "every benchmark checksum passed" (both
checked).

### Host note

A full-suite `--baseline BENCH_LOG.md` run on this host reports 36 regressions
at +27% to +131% for many families (`pattern/gsub` +84%, `strfast/rep` +131%,
`table/hash_sum` +79%) while `numeric/int_sum` is only +7.1% — the same
hardware mismatch Phase 13 documented, still present. To avoid overwriting the
43 comparable rows with host-specific numbers, the appended report is filtered
to `strops.lua`; its baseline comparison marks the three new rows `new` and
leaves the other 43 untouched.

### Verification

* `./check.sh` passes: 29 regression files / 1109 assertions (was 28 / 1056;
  `test_strops.lua` 42 new, the gate 153 -> 164), the unchanged unit suite
  (101 assertions) and the external corpus (505/508, 3 known failures).
* Trace stability: 3 traces / 3 root loops / 0 aborts in 25/25 fresh processes.
* Bench inventory: 16 files / 49 benchmarks; the filtered appended report adds
  only the three new `strops/*` rows.

## Benchmark results (2026-12-10T23:18:57Z)

LuaJIT: `LuaJIT 2.1.1796944312 -- Copyright (C) 2005-2026 Mike Pall. https://luajit.org/`

Timed runs per benchmark: 5 (median).

| Benchmark | Median (ms) | Checksum |
| --- | ---: | ---: |
| ffi/alloc | 22.390 | 2400024000000 |
| ffi/cast | 19.148 | 2000980000000 |
| ffi/memcpy | 20.618 | 120 |
| ffi/string | 18.859 | 335750000 |
| ffi/struct_sum | 16.996 | 1200000000000 |

### JIT trace diagnostics (`-jv`, one run per file)

| File | Traces | Aborts |
| --- | ---: | ---: |
| ffi.lua | 14 | 0 |

### Abort reasons (`-jv`, one run per file)

No aborted trace recordings.

### Baseline comparison (`--baseline BENCH_LOG.md`)

Allowed slowdown: +20.0% and +0.5 ms per benchmark.

| Benchmark | Baseline (ms) | Current (ms) | Delta | Checksum | Verdict |
| --- | ---: | ---: | ---: | --- | --- |
| ffi/alloc | - | 22.390 | - | 2400024000000 | new |
| ffi/cast | - | 19.148 | - | 2000980000000 | new |
| ffi/memcpy | 9.836 | 20.618 | +109.6% | 120 | REGRESSION |
| ffi/string | - | 18.859 | - | 335750000 | new |
| ffi/struct_sum | 9.392 | 16.996 | +81.0% | 1200000000000 | REGRESSION |

Baseline-only benchmarks (not measured in this run): algorithms/comparator_sort, algorithms/fib, algorithms/matmul, algorithms/quicksort, algorithms/search, algorithms/sieve, bit/hex, bit/mix, bit/shift, call/pcall, call/tailcall, call/vararg, closure/iterator, closure/upvalue, conv/tonumber, conv/tostring, coroutine/resume, coroutine/wrap, iter/ipairs, iter/next, iter/pairs, math/clamp, math/round, math/sqrt, numeric/bit_mix, numeric/float_mix, numeric/int_sum, oop/arith, oop/chain, oop/method, pattern/gmatch, pattern/gsub, pattern/match, strfast/byte, strfast/char, strfast/rep, strfast/sub, string/concat, string/find, string/format, strops/lower, strops/reverse, strops/upper, table/alloc_sum, table/array_sum, table/hash_sum, table/insert_remove

Baseline comparison FAILED: 2 regression(s) or checksum change(s).

## Phase 15: FFI Memory & Allocation Coverage (2026-12-10)

### Why the suite had a gap

The FFI family only timed two things: struct field access through an array
element (`ffi/struct_sum`) and a `ffi.C.memcpy` library call (`ffi/memcpy`).
That leaves the FFI paths real programs use most of the time untimed and
untrace-checked:

* `ffi.cast` on a byte buffer plus typed pointer indexing (`lj_crecord.c`
  `cdata_index`, which lowers to `IR_XLOAD`/`IR_XSTORE` with a `CONV` and no
  Lua table involved),
* `ffi.new` on every loop step, i.e. the per-call cdata allocation path
  (`IR_CNEW`) rather than an element of a pre-allocated array — the allocation
  that shows up in parsers, FFI-backed records and C interop,
* `ffi.string`, the C buffer -> Lua string copy (`IR_XSNEW`), which is how a
  traced loop turns foreign memory back into an interned Lua string.

The question "does the FFI really compile inside a trace?" was unanswered for
all three: no workload ever recorded `IR_CNEW` or `IR_XSNEW`.

### New workloads in `bench/lib/ffi.lua` and `bench/ffi.lua`

All three are exact-integer loops with closed-form checksums, so the test can
recompute them with plain arithmetic (no ffi call in the model):

| Benchmark | Workload | Checksum |
| --- | --- | --- |
| `ffi/cast` | 100 x 200000 read-modify-write steps over an `int32_t *` cast onto a byte buffer | 2000980000000 |
| `ffi/alloc` | 60 x 200000 `ffi.new("bench_pair")` allocations, both fields written and read back | 2400024000000 |
| `ffi/string` | 20 x 100000 `ffi.string(buf + (i % 16), 16)` copies, first and last byte summed | 335750000 |

`cast_rounds` reads each element before incrementing it, so the checksum
depends on the read-then-store order (`rounds*n(n-1)/2 + n*rounds(rounds-1)/2`).
`alloc_rounds` sums `i + (i + 1)` per step (`rounds*n*(n+2)`), which only holds
if every step really allocates a fresh struct (a hoisted or shared allocation
would change nothing, so the counting-`ffi.new` wrapper in the test pins that
instead). `string_rounds` copies a 16-byte window whose start is `i % 16` out of
a 64-byte buffer filled with `65 + (k % 26)`; window starts above 10 cross the
26-letter wrap, which is exactly what makes the "naive no-wrap" model
(161 + 2m) disagree — pinned in the test so a "simplification" of the buffer
cannot silently stop exercising the copy.

Medians across three filtered 5-run reports: `ffi/cast` 19.16/19.21/19.30 ms,
`ffi/alloc` 22.37/22.42/22.43 ms, `ffi/string` 19.35/18.73/18.70 ms (this host;
see the host note below).

### Trace diagnostics: 14 traces / 9 root loops / zero aborts in 25/25 processes

`-jv` records exactly **14 traces, 9 root loop traces and 5 side traces, with
0 aborts in 25/25** fresh processes. The per-workload split, pinned by the gate:

| Workload | Root loops | Side traces | Trace lines |
| --- | ---: | ---: | --- |
| struct_sum | 2 (store, load) | 2 | `ffi.lua:38`, `:42` |
| memcpy | 2 (fill, copy) | 0 | `ffi.lua:50`, `:51` |
| cast | 2 (fill, read-modify-write) | 1 | `ffi.lua:65`, `:68` |
| alloc | 1 (allocation loop) | 1 | `ffi.lua:82` |
| string | 2 (fill, copy) | 1 | `ffi.lua:100`, `:103` |

`-jdump=i` confirms all three new lowerings:

```
TRACE 7/8 (cast_rounds)
0010    int XLOAD  0009            <- typed pointer read through the cast
0013    int XSTORE 0009  0012      <- typed pointer write, no table store

TRACE 10 (alloc_rounds)
0010 >  p64 HREFK  0009  "new"
0013 }  cdt CNEW   +106            <- the ffi.new allocation inside the trace
0017 }  int XSTORE 0016  +0        <- field writes straight into the cdata
0018 }  int XSTORE 0014  0003

TRACE 13 (string_rounds)
0020 >  fun EQ     0011  ffi.string
0021    str XSNEW  0018  +16      <- 16-byte copy out of the char buffer
0022    int FLOAD  0021  str.len
0040    u8  XLOAD  0039  R        <- t:byte(1) reads the copied string
0048    u8  XLOAD  0047  R        <- t:byte(-1)
```

No `NYI` fallback, no `jit.off`, no allowlist entry: the three paths record as
ordinary traces with `IR_CNEW`, `IR_XSNEW` and `IR_XLOAD`/`IR_XSTORE`.

### A rejected variant: pointer advance over an array cdata

The obvious "walk the pointer" rewrite (`local p = ip; p = p + 1`) was measured
in two shapes and only one is clean:

* **array cdata** (`local p = buf` where `buf` is `int32_t[?]`, then
  `p = p + 1`): **4 `guard would always fail` aborts plus one `fallback to
  interpreter` trace per process** (3/3 processes), because every iteration
  re-derives a pointer from the array cdata and the recorded ctype guard cannot
  hold for the next iteration;
* **cast pointer** (`ffi.cast("int32_t *", buf)`, then `p = p + 1`): clean, but
  it is the same lowering as the `ip[i]` shape, so it buys nothing.

The array-cdata shape is rejected for the suite: it runs at the same speed
(2.29-2.56 ms vs 2.30-2.31 ms for 2 M steps), so it would only add a new abort
family to the health gate. `bench/lib/ffi.lua` casts first for that reason.

### New coverage in `test/regression/tests/test_ffi.lua` (24 -> 62 assertions)

* Models built from plain arithmetic over the documented loops (triangular
  sums, `rounds*n*(n+2)` and the per-window byte sum), never from ffi calls, so
  a changed workload cannot make the model agree with it.
* Pinned small values including every zero-round / zero-element edge, the
  read-before-store order pin (`cast_rounds(2, 2) = 4`, not 3), and the
  alphabet-wrap pin (`string_rounds(1, 16) = 2686` vs the naive no-wrap 2736).
* A `rounds = 0..5` x `n = 0..40` grid against the three models.
* JIT/interpreter parity at fully traced sizes (`5 x 20000`, `5 x 2000`,
  `5 x 20000`) plus `assert_traced` for all three drivers.
* Counting wrappers around `ffi.cast` / `ffi.new` / `ffi.string` that keep the
  results and observe exactly 1 cast, 10 allocations and 10 string copies, so
  the allocation and copy paths cannot be optimized away or hoisted.

Mutation checks (all reverted):

| Mutation | Caught by |
| --- | --- |
| `cast_rounds` drops the increment | pin `cast_rounds(1, 2)` and the grid |
| `cast_rounds` fills with 0 instead of `i` | pin `cast_rounds(1, 2)` |
| `ffi.string` window 16 -> 15 | pin `string_rounds(1, 1)` and the grid |
| `string_rounds` drops `t:byte(-1)` | pin `string_rounds(1, 1)` |
| `alloc_rounds` writes `y = i + 2` | pin `alloc_rounds(1, 1)` |
| gate checksum for `ffi/cast` changed | "checksum for ffi/cast" |
| `ffi/alloc` `b.run` removed | "reports every expected benchmark" |

### Gate changes

`test/regression/tests/test_bench_suite.lua` now pins the three new checksums,
expects **five** `ffi.lua` benchmarks with a trace ceiling of 18, and asserts
the exact "9 root loop traces / 14 traces" shape, so a workload whose FFI path
fell back to an interpreted call cannot hide behind the file total
(164 -> 169 assertions). The five benchmark checksums were cross-checked by
running the file in `BENCH_DISCOVER=1` mode and diffing against the closed
forms before they were pinned.

### Host note

The Phase 13/14 hardware mismatch is still present: the appended filtered
report re-measures the two pre-existing rows on this (1.8-2.2x slower) host, so
`ffi/memcpy` and `ffi/struct_sum` show up as `+109.6%` / `+81.0%` against the
last recorded values while the three new rows are marked `new`. Absolute
numbers for the new workloads are therefore only comparable to future runs on
the same machine; the trace counts, abort count and checksums are
host-independent and are what the gate enforces.

### Verification

* `./check.sh` passes: 29 regression files / 1152 assertions (was 1109;
  `test_ffi.lua` 24 -> 62, the gate 164 -> 169), the unchanged unit suite
  (101 assertions) and the external corpus (505/508, 3 known failures).
* Trace stability: 14 traces / 9 root loops / 0 aborts in 25/25 fresh processes.
* Bench inventory: 16 files / 52 benchmarks (was 49); the filtered appended
  report adds only the five `ffi/*` rows.

## Phase 16: Math Fast-Function Coverage, Part 2 (2026-12-10)

Phase 9 timed the `IR_FPMATH` / `IR_MIN` / `IR_MAX` / `IR_ABS` half of the
"Math library fast functions" section of `src/lj_ffrecord.c` (floor/ceil,
three-argument min/max, abs/sqrt). Three recorder paths from the same section
were still untimed and had no trace assertion:

| Recorder | Lowering |
| --- | --- |
| `recff_math_pow` | `IR_POW` through `lj_opt_narrow_arith`, with a constant base and a variable integer exponent |
| `recff_math_ldexp` | the only producer of `IR_LDEXP` |
| `recff_math_random` | `IR_CALLN lj_prng_u64d`, a multiply by the range and `IR_FPMATH floor`, all inside the trace |

### New workloads

| Benchmark | Workload (`rounds` x `n`) | Checksum | Median (ms) |
| --- | --- | --- | ---: |
| `math/pow` | `20 x 100000` steps of `math.pow(2, i % 20)` | `104857500000` | 22.5 |
| `math/ldexp` | `60 x 100000` steps of `math.ldexp(1.5, i % 10)` | `920700000` | 22.4 |
| `math/random` | `40 x 100000` draws of `math.random(1, 1000)` after `math.randomseed(42)` | `2001687077` | 18.7 |

All three are flat loops, and all three checksums are exact and
host-independent:

* `math/pow` only takes exponents `0 .. 19`, so every term is an integer and a
  full period of `i % 20` sums `2^20 - 1 = 1048575` (20 rounds x 100000 steps
  is 100000 full periods).
* `math.ldexp` only takes exponents `0 .. 9` with a mantissa of `1.5`, so every
  term is a dyadic rational (`1.5, 3, 6, ..., 768`) and a full period is
  `1.5 * 1023 = 1534.5`; the chosen step count makes the total integral.
* `math.random(1, 1000)` returns integers, and the driver applies the seed
  itself so the benchmark's warm-up and timed call compute the same stream and
  the checksum does not depend on how many draws an earlier caller consumed.

The seeded PRNG is the one driver without an independent closed-form model
(reimplementing the Tausworthe generator would just duplicate
`src/lib_math.c`). Its regression coverage is therefore a pinned prefix of the
stream plus range, reseed and seed-sensitivity assertions, and the gate pins the
full checksum.

### `-jdump=i` evidence

```
num  POW    +2      <exp>          <- math.pow, constant base
num  LDEXP  +1.5    <exp>          <- math.ldexp
num  CALLS  lj_prng_u64d  (...)    <- math.random
num  MUL    <rnd>   +1000
num  FPMATH <mul>   floor
```

### Trace shape

`bench/math.lua` now records **exactly 6 traces / 6 root loop traces / 0
aborts in 25/25** fresh `-jv` processes (was 3 traces for the three Phase 9
drivers). There are no side traces: every driver is a single flat loop, so a
driver that fell back to an interpreted C call would come in under 6 and a
stitched or side-traced rewrite would come in over it.

### Paths that stay out of the family (documented, not rejected as broken)

* `math.fmod` has no recorder: `src/lib_math.c` registers it without
  `LJLIB_REC`, so a hot `math.fmod` loop records as a stitched C call
  (`TRACE 2 stitch math.fmod` plus a `(2/stitch)` side trace) and never as a
  root loop trace. It works and is exact, but it is not a fast-function
  lowering, so adding it would break the family's exact "one root loop trace
  per driver" shape without covering a lowering.
* `math.log`, `math.exp`, `math.sin`, ... are recorded (through
  `recff_math_log`/`recff_math_call`), but their results are libm-dependent, so
  a checksum would not be comparable across hosts. They are excluded for the
  same reason the suite has no float-transcendental workload anywhere else.

### Regression coverage in `test_math.lua` (33 -> 71 assertions)

* Repeated-doubling models for `pow_sum` (`2^e` for `e = 0..19`) and
  `ldexp_sum` (`1.5 * 2^e` for `e = 0..9`) that never call `math.pow` or
  `math.ldexp`, and a reference loop for `random_sum` that calls
  `math.random` directly.
* Pinned small values and edges, including a full power period
  (`pow_sum(1, 20) = 1048575`), the period wrap (step 21 adds `2^1` again),
  `ldexp_sum(1, 10) = 1534.5`, and the first three seed-42 draws
  (`957`, `966` cumulative, `5403` for ten draws) plus the seed-7 first ten
  (`6154`).
* A `rounds = 0..5` x `n = 0..40` grid against all three models, plus a
  `[steps, 1000 * steps]` range check for every `random_sum` cell.
* Reseed reproducibility (two calls agree) and seed sensitivity (seed 42 and
  seed 7 differ) for `random_sum`.
* Explicit "not plain arithmetic" pins (`pow_sum(1, 20)` is 1048575, not
  `2 * sum(1..20) = 420`; `ldexp_sum(1, 10)` is 1534.5, not `1.5 * 10 = 15`).
* JIT/interpreter parity at 5 x 20000 for `pow`/`ldexp` and 2 x 2000 for
  `random`, and `assert_traced` for all six drivers.

Mutation checks (all reverted):

| Mutation | Caught by |
| --- | --- |
| `math.pow(2, ...)` -> `math.pow(3, ...)` | pin `pow_sum(1, 1)` (2 vs 3) |
| pow exponent period `% 20` -> `% 19` | pin `pow_sum(1, 19)` |
| `math.ldexp(1.5, ...)` -> `math.ldexp(2.5, ...)` | pin `ldexp_sum(1, 1)` (3 vs 5) |
| ldexp exponent period `% 10` -> `% 9` | pin `ldexp_sum(1, 10)` (1534.5 vs 769.5) |
| `math.random(1, 1000)` -> `math.random(1, 999)` | pinned stream prefix (957 -> 956) |
| the driver's `math.randomseed` line removed | pinned prefix (stream continues) and the seed-sensitivity assertion |
| gate checksum for `math/pow` changed | "checksum for math/pow" |
| gate root-loop count 6 -> 5 | "each fast-function driver records one root loop trace" |

### Gate changes

`test/regression/tests/test_bench_suite.lua` pins the three new checksums,
expects **six** `math.lua` benchmarks with a trace ceiling of 12, and asserts
"6 root loop traces" plus "exactly 6 traces" (169 -> 173 assertions), so a
`math.pow`/`math.ldexp`/`math.random` that became a generic C call cannot hide
behind the file total.

### Host note

The Phase 13-15 hardware mismatch is still present. The three pre-existing math
rows re-measured here are ~1.5-1.6x the values recorded on the Phase 1-12 host
(`math/round` 18.8 -> 29.9 ms, `math/clamp` 18.8 -> 28.0 ms, `math/sqrt` 21.1
-> 33.9 ms), and a filtered `numeric/int_sum` control run is 18.7 ms against
the recorded 12.6 ms (+48%). The appended report is therefore filtered to
`math.lua`: its three new rows are `new`, its three old rows are host-specific
re-measurements, and the other 49 rows are untouched. Trace counts and
checksums are host-independent and are what the gate enforces.


## Benchmark results (2026-12-10T23:26:12Z)

LuaJIT: `LuaJIT 2.1.1796944817 -- Copyright (C) 2005-2026 Mike Pall. https://luajit.org/`

Timed runs per benchmark: 5 (median).

| Benchmark | Median (ms) | Checksum |
| --- | ---: | ---: |
| math/clamp | 27.998 | 604800000 |
| math/ldexp | 22.393 | 920700000 |
| math/pow | 22.500 | 104857500000 |
| math/random | 18.708 | 2001687077 |
| math/round | 29.881 | 96000008000000 |
| math/sqrt | 33.928 | 5329332000 |

### JIT trace diagnostics (`-jv`, one run per file)

| File | Traces | Aborts |
| --- | ---: | ---: |
| math.lua | 6 | 0 |

### Abort reasons (`-jv`, one run per file)

No aborted trace recordings.


## Phase 17: Table Allocator Reuse Coverage (2026-12-10)

### Why the suite had a gap

`table.new` and `table.clear` are LuaJIT's pre-sizing and reset API, the
canonical way to avoid rehashing a table that is filled in a loop. They are
also **not fields of the table library**: `table.new` and `table.clear` are
both `nil`, and the constructors are registered as preloaded modules
(`lj_lib_prereg` at the end of `luaopen_table` in `src/lib_table.c`), so real
code gets them with `local tnew = require("table.new")`. Nothing in the suite
used either one, which left three recorder paths in `src/lj_ffrecord.c` never
timed or trace-checked:

| Recorder path | Emitted IR |
| --- | --- |
| `recff_table_new`, constant sizes | `IR_TNEW` (the allocation the optimizer can sink) |
| `recff_table_new`, computed size | `IRCALL lj_tab_new_ah` (a real allocation per call) |
| `recff_table_clear` | `IRCALL lj_tab_clear` plus `J->needsnap = 1` |

The table family only had raw array/hash stores, object allocation,
`table.insert`/`table.remove` and `table.sort` (algorithms family), so a
regression in any of these three paths would have been invisible.

### New workloads in `bench/lib/table.lua` and `bench/table.lua`

`M.tnew`/`M.tclear` hold the two preloaded constructors on the module table so
`test_table.lua` can swap in counting wrappers (the checksum alone cannot tell
a pre-sized table from a plain `{}`).

| Benchmark | Workload | Checksum | Closed form |
| --- | --- | ---: | --- |
| `table/new` | 50 x 400000 fresh `table.new(8, 0)` per element, store/load `t[1]` | 200000010000000 | `sum(1 .. rounds*n)` |
| `table/new_var` | 2 x 300000 fresh `table.new(step % 8 + 1, 0)` per element | 180000300000 | `sum(1 .. rounds*n)` |
| `table/reuse` | 1800 x 4000: one `table.new(4096, 0)`, fill/sum, `table.clear` per round | 14403600000 | `rounds * n(n+1)/2` |

The `new`/`new_var` loops sum their global step counter, so their closed form
is `sum(1 .. rounds*n)`, *not* `rounds * sum(1 .. n)` — the test pins
`new(2, 10) = 210` to keep that distinction honest.

`reuse` is written as one flat loop (`(step - 1) % n + 1`) with the round
boundary as `step % n == 0`. It stores a stale sentinel `t[n + 1] = 999` once,
outside the loop, and adds `t[n + 1] or 0` after each clear. If `table.clear`
runs, the sentinel is gone and adds nothing; if the clear were dropped, every
round would add 999 again (ten elements, one round: 55 instead of 1054). That
sentinel is what makes a dropped clear observable at all.

### `-jdump=i` evidence

The three lowerings really are in the traces (colors stripped):

```
table/new     0012 > fun EQ  table.new
              0013 } tab TNEW  #9 #0
table/new_var 0014 > fun EQ  table.new
              0017 > tab CALLA lj_tab_new_ah  (0015 +0)
table/reuse   0014 > fun EQ  table.clear
              0015   nil CALLS lj_tab_clear  (0013)
```

`TNEW #9 #0` is the folded `table.new(8, 0)` (array slots 8+1, no hash slots);
the `CALLA` carries the computed size and allocates every iteration, and the
`CALLS` is `table.clear`. The reuse side trace also contains the sentinel
`ALOAD` and the `tab.meta == NULL` guard, i.e. the array read is raw.

### Trace shape: 23 traces / 10 root loops / zero aborts in 100/100 processes

`bench/table.lua` now records 23 traces, 10 root loop traces and 0 aborts in
**100/100** fresh `-jv` processes (another 25-run sample agreed on 23 traces /
0 aborts). The seven existing workloads keep their two/one/two root loops; each
new driver records exactly one root loop. `table/reuse`'s clear path is the one
side trace (`(1/5) table.lua:... -> 1`): the root loop covers the fill path and
the side trace covers `tclear` + the sentinel read, so the exact total of 23 is
pinned in the gate as well — a clear that stopped being recorded would take the
side trace with it even if the checksum still passed.

### Rejected loop shapes (documented, not weaknesses in the gate)

Both were measured before the flat loop was adopted; each aborts, so neither
can be in the suite:

| Shape | `-jv` result |
| --- | --- |
| `for rounds do for i = 1, n do t[i] = i end; for i = 1, n do s = s + t[i] end; ...` | `loop unroll limit reached` on the read-back loop (the inner loop's bounds change per round) |
| flat loop, but reading `#t` before and after `table.clear` | `loop unroll limit reached` at the second `ALEN` (the guarded length changes inside the loop) |

The adopted shape uses one flat loop and a nil-valued sentinel read instead of
a length read, which records cleanly.

### New coverage in `test/regression/tests/test_table.lua` (40 -> 81 assertions)

* Pinned small values and the zero-round / zero-element edges for `new`,
  `new_var` and `reuse`, including `new(2, 10) = 210` (`sum(1..20)`, not
  `2 * 55`) and `reuse(1, 10) = 55` (the clear removed the sentinel, it did not
  add `55 + 999 = 1054`).
* A `rounds = 0..5` x `n = 0..100` grid for all three new workloads against
  `steps * (steps + 1) / 2` and `rounds * n(n + 1) / 2`.
* JIT/interpreter parity at 5 x 2000 (`new`, `new_var`) and 20 x 2000
  (`reuse`), plus `assert_traced` for all three.
* Dispatch assertions: wrapping `M.tnew`/`M.tclear` keeps every result but must
  observe exactly one `table.new` call for `reuse` (with `4096x0`), one
  `table.clear` call per round, one `table.new` per element for the other two
  drivers, the literal `8x0` arguments, and the exact `1..8` cycling argument
  list for `new_var`.
* A deliberately no-op `table.clear` must change the result back to 1054, which
  pins the sentinel read that makes a dropped clear detectable.

Mutation checks (all reverted):

| Mutation | Caught by |
| --- | --- |
| `M.tclear(t)` dropped from `reuse` | `reuse(1, 1)` returns 1000 instead of 1 |
| `M.tnew(8, 0)` -> `{}` in `new` | "new allocates one pre-sized table per element" (20 vs 0) |
| `new_var` size `% 8 + 1` -> `% 7 + 1` | the pinned `1..8` cycling argument list |
| the sentinel read `s + (t[n + 1] or 0)` dropped | the no-op-clear assertion (55 instead of 1054) |
| gate checksum for `table/reuse` changed | "checksum for table/reuse" |

### Gate changes

`test/regression/tests/test_bench_suite.lua` pins the three new checksums,
expects **seven** `table.lua` benchmarks, raises the root-loop count from 7 to
10 and adds an exact "23 traces" assertion for the clear/sentinel side trace
(173 -> 177 assertions). The trace ceiling of 30 is unchanged.

### Host note

This host is still the slower Phase 13-16 machine: the four pre-existing table
rows re-measure at roughly 1.35-2.2x the Phase 1-12 values (`table/alloc_sum`
20.0 -> 37.4 ms, `table/hash_sum` 20.0 -> 44.4 ms, `table/array_sum` 20.0 ->
28.4 ms, `table/insert_remove` 22.7 -> 27.6 ms), so the appended report is
filtered to `table.lua`. Checksums and trace counts are host-independent and
are what the gate enforces. Medians over three filtered 5-sample reports:
`table/new` 18.666/18.714/18.715 ms, `table/new_var`
27.129/26.766/26.812 ms, `table/reuse` 23.773/23.933/23.947 ms.

### Verification

`./check.sh` passes: **29 regression files / 1239 assertions** (was 29 / 1194;
`test_table.lua` 40 -> 81, `test_bench_suite.lua` 173 -> 177), unit suite 101,
external corpus 505/508 (3 known failures).

## Benchmark results (2026-12-10T23:37:19Z)

LuaJIT: `LuaJIT 2.1.1796945210 -- Copyright (C) 2005-2026 Mike Pall. https://luajit.org/`

Timed runs per benchmark: 5 (median).

| Benchmark | Median (ms) | Checksum |
| --- | ---: | ---: |
| table/alloc_sum | 37.338 | 2000040000000 |
| table/array_sum | 28.417 | 200010000000 |
| table/hash_sum | 44.630 | 800400000 |
| table/insert_remove | 27.435 | 360018000200000 |
| table/new | 18.667 | 200000010000000 |
| table/new_var | 27.066 | 180000300000 |
| table/reuse | 23.752 | 14403600000 |

### JIT trace diagnostics (`-jv`, one run per file)

| File | Traces | Aborts |
| --- | ---: | ---: |
| table.lua | 23 | 0 |

### Abort reasons (`-jv`, one run per file)

No aborted trace recordings.

## Phase 18: Raw Table-Access Coverage (2026-12-10)

### Why the suite had a gap

`rawget`, `rawset` and `rawequal` are the base library's "skip the metamethod"
API, and all three are recorded by `src/lj_ffrecord.c` (`recff_rawget`,
`recff_rawset` through `lj_record_idx`; `recff_rawequal` through
`lj_record_objcmp`). Nothing in the suite called any of them: the table/iter
families only used plain indexing (`__index`/`__newindex` dispatch was timed by
the `oop` family, but not the *bypass*), and comparisons were never the timed
operation. A regression that routed `rawget`/`rawset` back through the
metamethod path, or that made `rawequal` call `__eq`, would have been invisible.

`rawlen` stays out on purpose: the default (Lua 5.1) build registers
`recff_rawlen` only under `LJ_52`, so `rawlen == nil` here. Covering it would
make the benchmark build-dependent, which the suite avoids.

### New workloads in `bench/lib/raw.lua` and `bench/raw.lua`

| Benchmark | Workload | Checksum | Closed form |
| --- | --- | ---: | --- |
| `raw/access` | 40 x 200000: build the array, then `rawget` + `rawset` (`v + 1`) per step | 156000000 | `n * rounds(rounds - 1)/2` |
| `raw/equal` | 20 x 100000: build two mixed-type arrays, then one `rawequal` per step | 1500000 | `rounds * 3n/4` (n divisible by 4) |

`raw/access` reads the value *before* storing it, so cycle `c` adds `c` per
slot: the first cycle reads the freshly zeroed slots, which is why
`access(1, n) == 0` and a broken "store then read" order is caught by the
pinned `access(2, 1) = 1`.

`raw/equal` is the interesting one. The two arrays hold the same kind of value
at each index: a shared table, an interned string `"abc"`, a plain number, or
the pair `(o1, o2)` of two distinct tables whose metatable has
`__eq = function() return true end`. `rawequal` is true for the first three
kinds and **false for the object pair**, while `==` would be true for all four.
That is what makes the checksum able to distinguish a raw comparison from a
metamethod dispatch: rewriting the workload's `rawequal` as `==` changes
`raw.equal(1, 4)` from 3 to 4 (pinned), and a bench run would checksum
`rounds * n` instead of `rounds * 3n/4`.

Both drivers are one flat loop, the shape the numeric/math/conv families use.

### `-jdump=i` evidence

The raw paths really are compiled (colors stripped):

```
raw/access 0020 > fun EQ  rawget          raw/equal 0017 > p64 HREFK "rawequal" @25
           0028 > num ALOAD 0027                    0034 > fun EQ  rawget
           0030 > fun EQ  rawset                    0035 > num EQ  0033 0027
           0033   num ASTORE 0027 0031              0055 > num EQ  0054 0051
```

`ALOAD`/`ASTORE` are the same IR plain indexing emits, guarded by a
`fun EQ rawget`/`rawset` identity check; the `rawequal` walk lowers to a direct
value/identity comparison (`num EQ`, `str EQ`, `tab EQ`, `tab NE`) behind the
`fun EQ rawequal` guard. The mixed-type array is what produces the side traces:
one per value kind, including the `tab NE` path for the `(o1, o2)` pair.

### Trace shape: 13 traces / 4 root loops / zero aborts in 25/25 processes

`bench/raw.lua` records exactly **13 traces, 4 root loop traces and 0 aborts in
25/25** fresh `-jv` processes (and 9 side traces): the builder + main loop of
`access` (2 roots) and the two-array builder + `rawequal` walk of `equal`
(2 roots), plus 9 side traces for the mixed-type loads and the object-pair
comparison. Trace count is identical in every process, so no allowlist entry is
needed.

### New coverage in `test/regression/tests/test_raw.lua` (50 assertions)

* Pinned small values and the zero-round / zero-element edges, including
  `access(1, 10) = 0` (read before store), `access(2, 1) = 1` and every
  `equal(1, n)` up to `n = 10`.
* A `rounds = 0..3` x `n = 0..40` grid for both drivers against models built
  without `rawget`/`rawset`/`rawequal`: a closed form for `access`, and an
  identity-id model for `equal` (a shared table gets the same id, the two
  objects get different ids, numbers compare by value).
* The semantic contract that makes the lowering valid: `rawget` bypasses a
  `__index` function (and a plain read still calls it), `rawset` bypasses a
  `__newindex` function (and a plain write still calls it — using a *different*
  key, because `__newindex` only fires for an absent key), `rawequal` ignores
  `__eq`, `rawequal(1, 1.0)` is true, `not rawequal(1, "1")`, `rawequal(nil,
  nil)`.
* JIT/interpreter parity at 4 x 1000 and `assert_traced` for both drivers.
* Dispatch assertions: wrapping the `rawget`/`rawset`/`rawequal` globals keeps
  both results and observes exactly one call per loop step (10/10 for
  `access(2, 5)`, 8 for `equal(1, 8)`), which catches "raw is just a normal
  read/compare" even though the checksum cannot.

Mutation checks (all reverted):

| Mutation | Caught by |
| --- | --- |
| `rawget(t, i)` -> `t[i]` | "access calls rawget once per loop step" (0 vs 10) |
| `rawequal(a[i], b[i])` -> `a[i] == b[i]` | `equal(1, 4)` returns 4 instead of 3, grid and checksum |
| store-before-read in `access` | `access(1, 10) = 0` / `access(2, 1) = 1` |
| `o1`/`o2` built as the same table | `equal(1, 4)` and the grid |
| gate checksum for `raw/access` changed | "checksum for raw/access" |

### Gate changes

`test/regression/tests/test_bench_suite.lua` pins the two checksums, expects
**two** `raw.lua` benchmarks and seventeen benchmark files, and adds an exact
"4 root loops / 13 traces" assertion (177 -> 187 assertions). The `raw.lua`
trace ceiling is 20.

### Host note

This host is still the slower Phase 13-17 machine, so the appended report is
filtered to `raw.lua`. Three filtered 5-sample reports:
`raw/access` 20.313/20.342/20.376 ms, `raw/equal` 19.431/19.459/19.358 ms.
Checksums and trace counts are host-independent and are what the gate enforces.

## Benchmark results (2026-12-10T23:42:59Z)

LuaJIT: `LuaJIT 2.1.1796945210 -- Copyright (C) 2005-2026 Mike Pall. https://luajit.org/`

Timed runs per benchmark: 5 (median).

| Benchmark | Median (ms) | Checksum |
| --- | ---: | ---: |
| raw/access | 20.402 | 156000000 |
| raw/equal | 19.321 | 1500000 |

### JIT trace diagnostics (`-jv`, one run per file)

| File | Traces | Aborts |
| --- | ---: | ---: |
| raw.lua | 13 | 0 |

### Abort reasons (`-jv`, one run per file)

No aborted trace recordings.

## Phase 19: Base-Library Type & Metatable Coverage (2026-12-10)

### Why the suite had a gap

`type`, `getmetatable` and `setmetatable` are the three base-library functions
every dispatch table, class constructor and generic serializer is built on, and
all three are recorded by `src/lj_ffrecord.c` (`recff_type`, `recff_getmetatable`
and `recff_setmetatable`). Nothing in the suite called any of them inside a
traced loop: the `oop` family timed metamethod *dispatch* (methods, prototype
reads, `__add`), the `raw` family timed the metamethod *bypass*, and `iter`
walked tables through the iterator fast paths. A regression that turned `type()`
into an untraced C call, broke its constant fold, or made `getmetatable`/
`setmetatable` stub-call would have been invisible.

The three lowerings are different in kind, which is why they are timed together:

* `recff_type` replaces the call with a **constant string** chosen from the
  argument's IR type at record time, so a traced `type()` dispatch keeps one
  guard per value kind and the call itself disappears from the trace,
* `recff_getmetatable` lowers to the object's metatable field load plus the
  `__metatable` protection guard,
* `recff_setmetatable` lowers to a metatable field store plus the write barrier,
  so a class-style constructor is compiled rather than stub-called.

`rawlen` remains a documented gap from Phase 18: the default (Lua 5.1) build
does not register `recff_rawlen`, and the reflection functions are the natural
neighbours of the already-covered `rawget`/`rawset`/`rawequal` trio.

### New workloads in `bench/lib/refl.lua` and `bench/refl.lua`

| Benchmark | Workload | Checksum | Closed form |
| --- | --- | ---: | --- |
| `refl/type` | 10 x 400000: `type()` over a five-kind probe, summed through a dispatch table | 12000000 | `3 * rounds * n` |
| `refl/getmetatable` | 10 x 1000000: `getmetatable(v).tag` over two objects sharing one metatable | 70000000 | `7 * rounds * n` |
| `refl/setmetatable` | 12 x 1000000: fresh table + `setmetatable(t, mt)` per step, sum the slot and the tag | 72000042000000 | `S(S+1)/2 + 3S`, `S = rounds * n` |

`refl/type`'s probe holds a number, a string, a table, a function and a boolean,
coded 1..5, so one full cycle adds 15 and every step adds
`((step - 1) % 5) + 1`. The dispatch-table lookup (`CODE[type(v)]`) is part of
the workload on purpose: it is the shape real `type()` dispatch uses, and it
does not change the trace shape (an if-chain variant produced the same traces).

`refl/getmetatable` deliberately builds **two** objects that share one metatable.
The lowering guards the metatable identity, not the object identity, so one root
trace covers both objects instead of fragmenting into a path per object; the
shared metatable is the point of the benchmark (a per-object metatable would
measure a different shape).

`refl/setmetatable` is the class-constructor shape: allocate a table, attach the
class/metatable, then read both the plain slot and the metatable's tag. The
accumulated value is `Σ(step + 3)`; at `S = 12,000,000` it is
72,000,042,000,000, still an exact integer below 2^53.

### `-jdump=i` evidence

The three lowerings really are compiled (colors stripped; one type path and the
two metatable traces shown):

```
type_path 0023 >  fun EQ     0022  type          getmetatable 0022    tab FLOAD  0013  tab.meta
          0027 >  p64 HREFK  0026  "number" @1                 0024    p64 HREF   0022  "__metatable"
                                                              setmetatable 0004 }  tab TNEW   #3    #0
                                                                           0018    p64 FREF   0004  tab.meta
                                                                           0019 }  tab FSTORE 0018  0016
```

`type()` is gone from the loop body: only the `fun EQ type` identity guard and a
constant `HREFK` for the type name remain, and each of the five value kinds
records its own constant (`"number"`, `"string"`, `"table"`, `"function"`,
`"boolean"` all appear as `HREFK` keys). `getmetatable` becomes a direct
`FLOAD tab.meta` guarded by the `HREF "__metatable"` protection check.
`setmetatable` becomes `FREF`/`FSTORE tab.meta` on the freshly allocated table,
with the barrier folded into the `}`-marked `TNEW`/`FSTORE`.

### Trace shape: 12 traces / 3 root loops / zero aborts in 25/25 processes

`bench/refl.lua` records exactly **12 traces, 3 root loop traces and 0 aborts in
25/25** fresh `-jv` processes: one root loop for `refl/type` plus nine side
traces (one path per value kind and per kind transition needed to close the
five-step cycle), and one root loop each for `refl/getmetatable` and
`refl/setmetatable`. The count is identical in every process, so no allowlist
entry is needed.

### New coverage in `test/regression/tests/test_refl.lua` (70 assertions)

* Pinned small values and the zero-round / zero-element edges, including the
  per-kind codes (`type_sum(1, 3) = 6`, `type_sum(1, 5) = 15`,
  `type_sum(1, 6) = 16` for the cycle wrap), `mt_sum(1, 5) = 35`, and
  `setmt_sum(1, 10) = 85` (55 slots + 10 tags).
* A `rounds = 0..3` x `n = 0..40` grid for all three drivers against models
  built without calling `type`/`getmetatable`/`setmetatable` (plain arithmetic
  and a closed form), so a workload that silently stopped calling them cannot
  hide behind its own model.
* The semantic contract the lowerings depend on: all ten `type()` names the VM
  can return (`nil`, `boolean`, `number` for integers and floats, `string`,
  `table`, `function`, `thread`, `userdata`, `cdata`); `getmetatable` of a plain
  table/number is `nil`, of a string is its shared metatable, and the
  `__metatable` protection both hides the table and makes `setmetatable` fail;
  `setmetatable` returns its first argument, clears on `nil`, rejects a
  non-table target/metatable, and an attached metatable still drives `__index`.
* JIT/interpreter parity at 4 x 1000 and `assert_traced` for all three drivers.
* Dispatch assertions per driver: wrapping the globals keeps the results and
  observes `type` once per step (10 for `type_sum(2, 5)`), `getmetatable` once
  per step (8 for `mt_sum(1, 8)`), `setmetatable` once per step (4 for
  `setmt_sum(1, 4)`) plus its two build-time calls, and the matching
  `getmetatable` read-back per constructor step. A no-op `setmetatable` makes
  the read-back fail outright, which the "still runs" assertion catches.

Mutation checks (all reverted):

| Mutation | Caught by |
| --- | --- |
| type code for `"string"` 2 -> 6 | `type_sum(1, 2)` / grid / checksum |
| `{tag = 7}` -> `{tag = 8}` in `mt_sum` | `mt_sum(1, 1)`, grid |
| `{tag = 3}` -> `{tag = 4}` in `setmt_sum` | `setmt_sum(1, 1)`, grid |
| dropped `t[1]` from `setmt_sum` | `setmt_sum(1, 1) = 4`, grid |
| `TYPE_CODE[type(v)]` -> `1` | "type_sum calls type once per loop step" (0 vs 10) |
| `getmetatable(v).tag` -> `7` | "mt_sum calls getmetatable once per loop step" (0 vs 8) |
| `setmetatable(t, mt)` -> no-op | `setmt_sum still runs with a wrapped setmetatable` (read-back errors) |
| gate checksum for `refl/type` changed | "checksum for refl/type" |

### Gate changes

`test/regression/tests/test_bench_suite.lua` pins the three checksums, expects
**three** `refl.lua` benchmarks and eighteen benchmark files, and adds an exact
"3 root loops / 12 traces" assertion (187 -> 198 assertions). The `refl.lua`
trace ceiling is 16. `./check.sh` passes: 31 regression files / 1380 assertions,
unit suite 101, external corpus 505/508.

### Host note

This host is still the slower Phase 13-18 machine, so the appended report is
filtered to `refl.lua`. Three filtered 5-sample reports: `refl/type`
26.760/26.988/26.813 ms, `refl/getmetatable` 17.364/17.188/18.375 ms,
`refl/setmetatable` 16.943/16.963/16.858 ms. Checksums and trace counts are
host-independent and are what the gate enforces.

## Benchmark results (2026-12-10T23:51:56Z)

LuaJIT: `LuaJIT 2.1.1796946241 -- Copyright (C) 2005-2026 Mike Pall. https://luajit.org/`

Timed runs per benchmark: 5 (median).

| Benchmark | Median (ms) | Checksum |
| --- | ---: | ---: |
| refl/getmetatable | 17.438 | 70000000 |
| refl/setmetatable | 16.233 | 72000042000000 |
| refl/type | 25.571 | 12000000 |

### JIT trace diagnostics (`-jv`, one run per file)

| File | Traces | Aborts |
| --- | ---: | ---: |
| refl.lua | 12 | 0 |

### Abort reasons (`-jv`, one run per file)

No aborted trace recordings.

## Phase 20: String Buffer Coverage (2026-12-10)

### Why the suite had a gap

By Phase 19 the benchmark suite timed every recorded fast-function family in
`src/lj_ffrecord.c` except one: the "String buffer methods" section. The suite
never loaded `require("string.buffer")`, LuaJIT 2.1's serialization buffer, so
the whole `recff_buffer_method_*` set was untimed and trace-unchecked even
though it is the module real code uses for building output without allocating a
Lua string per append.

It is also structurally different from every earlier family: the buffer is a
userdata with a protected metatable (`__metatable = "buffer"`), its methods are
recorded as `HREFK`-guarded method lookups plus `BUFHDR`/`BUFPUT` writes into a
growing buffer, and `#buf` is the `__len` fast function rather than a plain
length read. That covers three separate lowerings:

* `recff_buffer_method_put`: `IR_TOSTR` + `IR_BUFPUT` per argument, then
  `IR_USE`;
* `recff_buffer_method___len` (the `#buf` read): `FLOAD sbuf.r`,
  `FLOAD sbuf.w`, `SUB` — no call;
* `recff_buffer_method_get`: `IR_MIN` over the unread length, `IR_XSNEW` for the
  chunk string and the `FSTORE` that advances `sbuf.r`;
* `recff_buffer_method_putf` -> `recff_format` with the sbufx flag, i.e. the
  buffer's own format path (literal `IR_BUFPUT`s plus `lj_strfmt_putfnum`)
  instead of `string.format`'s allocating `IR_BUFSTR` path.

### New workloads in `bench/lib/buffer.lua` and `bench/buffer.lua`

| Benchmark | Shape | Checksum |
| --- | --- | ---: |
| `buffer/put` | 2000 rounds x 2800 `buf:put(i)` + `#buf` per step | 26178776000 |
| `buffer/get` | 4000 rounds of fill 4000 bytes, drain in 4-byte `buf:get(4)` chunks | 412000000 |
| `buffer/putf` | 1000 rounds x 800 `buf:putf("%d,%s,%.1f;", i, "x", i * 0.5)` | 3608759000 |

Sizes are chosen for the usual 18-20 ms band on this host. The buffer object is
created inside each driver, so one benchmark call is one independent run
(warm-up and timed calls both produce the same checksum).

The `get` driver documents a real quirk it depends on: `get(n)` of an empty
buffer returns `""`, never `nil`, so the drain loop stops on `#c == 0`. A
`get(nil)` rewrite would return the whole 4000-byte payload once (a checksum of
4097 per round instead of 103000), which the regression test pins.

Checksums are exact closed forms over the documented record lengths:

* `put`: per round `sum(prefix(i))` with `prefix(i)` = total decimal digits of
  `1..i`;
* `get`: 1000 chunks of `4 + first byte`, alternating `a` (97) and `e` (101) in
  the `"abcdefgh"` payload, i.e. `500 * 101 + 500 * 105 = 103000` per round;
* `putf`: per record `digits(i) + digits(floor(i / 2)) + 6` bytes (`%.1f` of
  `i * 0.5` is always `<floor(i/2)>.<0 or 5>`), summed as running lengths.

### `-jdump=i` evidence

The three lowerings really are compiled (colors stripped, one excerpt per
driver):

```
put  0015    p64 BUFHDR 0014  WRITE         get  0015    int MIN    0014  +4
     0016    str TOSTR  0003  INT                0017    str XSNEW  0011  0015
     0017 >  p64 BUFPUT 0015  0016                0018    p64 FREF   0001  sbuf.r
     0019    p64 FLOAD  0004  sbuf.r              0019    p64 FSTORE 0018  0016
     0020    p64 FLOAD  0004  sbuf.w
     0022    int CONV   0021  int.i64 none

putf 0018    str TOSTR  0003  INT
     0019 >  p64 BUFPUT 0017  0018
     0020 >  p64 BUFPUT 0019  ",x,"
     0023 >  p64 CALLL  lj_strfmt_putfnum  (0020 +33554469 0014)
     0024 >  p64 BUFPUT 0023  ";"
```

`put` shows `TOSTR` + `BUFPUT`; the `#buf` read is inlined as the two `sbuf`
field loads and the `SUB`/`CONV` (a call to `__len` would not appear as IR).
`get` shows `MIN`/`XSNEW`/`FSTORE sbuf.r`, i.e. the chunk is allocated inside
the trace and the read pointer advances without a call. `putf` shows the
buffer-format path: a literal `",x,"` `BUFPUT`, the live `%.1f` number lowered
to `CALLL lj_strfmt_putfnum`, and the `";"` literal.

### Trace shape: 6 traces / 3 root loops / zero aborts in 25/25 processes

`bench/buffer.lua` records exactly **6 traces, 3 root loop traces and 0 aborts
in 25/25** fresh `-jv` processes (identical count in every process, so no
allowlist entry is needed). Each driver is one root loop plus one side trace:
the `put` and `putf` drivers' `buf:reset()` call and the `get` driver's
constant-payload `buf:put(fill)` call run once per round and exit the round
loop. The gate pins both the root count and the exact total.

### New coverage in `test/regression/tests/test_buffer.lua` (80 assertions)

* Pinned small values and the zero-round / zero-element edges for all three
  drivers (`put_sum(1, 10) = 56`, `putf_sum(1, 10) = 441`,
  `get_sum(1) = 103000`, ...), including the record-length change at the
  two-digit boundary (`putf_sum(1, 9) = 360` vs `putf_sum(1, 10) = 441`).
* A `rounds = 0..3` x `n = 0..40` grid for `put`/`putf` and a `rounds = 0..3`
  grid for `get`, against models built with division-based digit counts only
  (no `tostring`, no `string.format`, no buffer calls), so a workload that
  silently stopped calling the buffer cannot hide behind its own model.
* Payload pins: 4000 bytes, starts/ends with the 8-byte cycle, and the first
  bytes of the first two 4-byte chunks are `a` (97) and `e` (101), which is
  what makes the get model's alternating sum valid.
* Buffer protocol semantics the drivers rely on: `#buf`/`tostring` of a fresh
  buffer, `put` appending several arguments (ints and a float) in order,
  `reset` clearing both pointers and leaving the buffer reusable, `get(n)`
  returning and consuming exactly `n` unread bytes, `get(0)` consuming
  nothing, `get(nil)` returning the whole remainder, `get` clamped to the
  remainder, `get` on an empty buffer returning `""`, and `putf` formatting
  before and after a reset.
* JIT/interpreter parity at 3 x 300, 20 rounds and 3 x 200, plus
  `assert_traced` for all three drivers.
* Dispatch assertions: the buffer metatable is protected, so the test reaches
  the real method table with `debug.getmetatable` and wraps `put`, `get`,
  `putf`, `reset` and `__len`. It then observes `put` 10 times, `reset` 2 times
  and `#buf` 10 times for `put_sum(2, 5)`, `put` once and `get` 1001 times for
  `get_sum(1)` (1000 chunks plus the empty read that stops the loop), and
  `putf` 10 times for `putf_sum(2, 5)`, then restores the table. In the get
  driver `len_calls` must stay 0: the chunks are plain strings, so `#c` is the
  primitive string length and never reaches the buffer `__len`.

Mutation checks (all reverted):

| Mutation | Caught by |
| --- | --- |
| dropped `s = s + #buf` from `put_sum` | `put_sum(1, 1) = 1` (got 0), grid |
| `buf:get(4)` -> `buf:get(nil)` | `get_sum(1) = 103000` (got 4097), grid |
| `putf` format `%.1f` -> `%d` | `putf_sum(1, 1) = 8` (got 6), grid |
| `put_sum` rewritten as a digit loop with no buffer | "put_sum calls put once per loop step" (0 vs 10) |
| payload `string.rep("abcdefgh", 500)` -> 499 copies | payload / `get_sum(1)` pins |

### Gate changes

`test/regression/tests/test_bench_suite.lua` pins the three checksums, expects
**three** `buffer.lua` benchmarks and nineteen benchmark files, adds a
`buffer.lua` trace ceiling of 8 and an exact "3 root loops / 6 traces"
assertion (198 -> 209 assertions). `./check.sh` passes: 32 regression files /
1471 assertions, unit suite 101, external corpus 505/508.

### Host note

This host is still the slower Phase 13-19 machine, so the appended report is
filtered to `buffer.lua`. Three filtered 5-sample reports: `buffer/get`
19.798/19.784/19.968 ms, `buffer/put` 18.595/18.428/18.629 ms, `buffer/putf`
18.111/18.065/18.184 ms. Checksums and trace counts are host-independent and
are what the gate enforces.

## Benchmark results (2026-12-10T23:59:04Z)

LuaJIT: `LuaJIT 2.1.1796946738 -- Copyright (C) 2005-2026 Mike Pall. https://luajit.org/`

Timed runs per benchmark: 5 (median).

| Benchmark | Median (ms) | Checksum |
| --- | ---: | ---: |
| buffer/get | 19.308 | 412000000 |
| buffer/put | 18.079 | 26178776000 |
| buffer/putf | 17.734 | 3608759000 |

### JIT trace diagnostics (`-jv`, one run per file)

| File | Traces | Aborts |
| --- | ---: | ---: |
| buffer.lua | 6 | 0 |

### Abort reasons (`-jv`, one run per file)

No aborted trace recordings.

## Phase 21: Format Conversion Coverage (2026-12-11)

### Why the suite had a gap

`recff_format` in `src/lj_ffrecord.c` specializes to the format string at
record time, but it only shortcuts two specifiers:

* plain `%d` lowers to `IR_TOSTR` + `IR_BUFPUT` (no call at all), and
* plain `%s` lowers to a bare `IR_BUFPUT` of the argument.

Every other integer, string and character conversion becomes a runtime call:

* `%08d`, `%x`, `%X` -> `IR_CONV` + `IRCALL_lj_strfmt_putfxint` (`%d` with a
  width/flag other than zero pads the same way),
* `%10s`, `%-12s` -> `IRCALL_lj_strfmt_putfstr`,
* `%q` -> `IRCALL_lj_strfmt_putquoted`,
* `%c` -> the `TOSTR CHAR` shortcut, `%3c` -> `IRCALL_lj_strfmt_putfchar`.

The string family (`bench/string.lua`) times `%d`/`%s`/`%.2f`, i.e. the two
shortcuts plus the float path, and the conversion family times
`tostring`/`tonumber`. Nothing in the suite entered the four calls above, so a
recorder regression in them (or in the `%q`/`%c` handling) was invisible.

### New workloads in `bench/lib/fmt.lua` and `bench/fmt.lua`

| Benchmark | Shape | Checksum |
| --- | --- | ---: |
| `fmt/int` | 12 rounds x 20000 `#string.format("%08d:%x:%X", i, i, i)` | 4215240 |
| `fmt/str` | 25 rounds x 20000 `#string.format("[%10s][%-12s][%q]", ...)` | 18125000 |
| `fmt/char` | 50 rounds x 20000 `%c%3c`, first and last result byte summed | 133997300 |

Sizes are chosen for the usual 18-21 ms band on this host. The rotating
argument tables are exposed (`M.words`, `M.qwords`) so the regression test can
pin and mutate them, but the loops index the locals.

`fmt/str` deliberately mixes words shorter than both field widths, a word
exactly the left-aligned width and a word longer than both, so a right-aligned
field has to pad *and* print a long word in full. `fmt/char` accumulates the
first and last byte of the formatted string, so the checksum depends on the
characters, not only on the 1 + 3 byte layout.

Checksums are exact closed forms:

* `int`: per step `8 + 1 + hex_digits(i) + 1 + hex_digits(i)`, i.e.
  `10 + 2 * hex_digits(i)` (the `%08d` field is always 8 bytes for the sizes
  used here);
* `str`: per step `6` bracket bytes + `max(10, #word)` + `max(12, #word)` + the
  quoted length of the rotating qword (`2` quote bytes + `1` per printable
  byte + `2` per escaped byte);
* `char`: per step `4 + (65 + i % 26) + (48 + i % 10)`.

Two format quirks the workload and its models had to match:

* `%q` of a tab is `\9`, not `\t`, and `%q` of a newline is a backslash
  followed by a *real* newline, so both are two bytes (pinned directly in the
  test);
* `%X` has exactly the same length as `%x`, so uppercase hex is
  checksum-invisible. The test pins `string.format("%X", 171) == "AB"` and the
  workload's format string through a wrapper instead.

`%08d` of a value wider than 8 bytes is not truncated (pinned too), and the
`%3c` field is right-aligned, which is why the last result byte is the
character.

### `-jdump=i` evidence

All four call lowerings really are compiled (colors stripped, one excerpt per
driver):

```
int   0020 >  p64 CALLL  lj_strfmt_putfxint  (0017 +525315 0003)
      0024 >  p64 CALLL  lj_strfmt_putfxint  (0021 +20     0003)
      0028 >  p64 CALLL  lj_strfmt_putfxint  (0025 +8212   0003)

str   0045 >  p64 CALLL  lj_strfmt_putfstr   (0042 +655366 0025)
      0049 >  p64 CALLL  lj_strfmt_putfstr   (0046 +786694 0032)
      0052 >  p64 CALLL  lj_strfmt_putquoted (0050 0039)

char  0023    str TOSTR  0022  CHAR
      0028 >  p64 CALLL  lj_strfmt_putfchar  (0024 +196615 0025)
```

The three `putfxint` constants are the three SFormats (`%08d`, `%x`, `%X`);
the two `putfstr` constants are the right-aligned and left-aligned fields; the
`TOSTR CHAR` is the plain `%c` shortcut and `putfchar` is `%3c`. A plain `%d`
or `%s` would leave no call in the trace at all, so this family is the only one
that pins these four calls.

### Trace shape: 6 traces / 3 root loops / zero aborts in 25/25 processes

`bench/fmt.lua` records **exactly 6 traces, 3 root loop traces and 0 aborts in
25/25** fresh `-jv` processes, identical in every process, so no allowlist
entry is needed. Each driver is one root loop (the inner `1..n` loop) plus one
side trace for the outer `rounds` loop, which is the same shape as
`strfast/byte`'s nested rounds loop.

### New coverage in `test/regression/tests/test_fmt.lua` (91 assertions)

* Argument-table pins: four words and four qwords, including that `words[2]` is
  exactly 12 bytes (the left-aligned width) and `words[4]` is longer than both
  widths, plus the tab / embedded quote / newline / plain qwords.
* Helper pins: `hex_digits` at 1/15/16/255/256 and `quoted_len` on all four
  qwords, cross-checked against the actual `%q` output (`"a\\9b"`,
  `"q\\"x"`, a backslash plus a newline, `"plain"`).
* Direct `string.format` pins for every specifier: `%08d` zero-padding and
  no-truncation, `%x`/`%X` case, `%3c`/`%c` alignment, `%10s`/`%-12s`
  padding and long-word handling.
* Pinned small values and the zero-round/zero-step edges for all three drivers
  (`int_sum(1, 16) = 194`, `str_sum(1, 1) = 36`, `char_sum(1, 26) = 3478`, ...),
  including the point where the hex field grows a digit and the `%3c` padding
  byte.
* A `rounds = 0..3` x `n = 0..40` grid against models built from byte lengths
  and integer division (no `string.format` in a model), plus a word-table
  mutation assertion that changes `str_sum` and restores it.
* JIT/interpreter parity at 5 x 2000 and `assert_traced` for all three drivers.
* Dispatch assertions: a `string.format` wrapper observes exactly one call per
  step, the exact format string (`"%08d:%x:%X"`, `"[%10s][%-12s][%q]"`,
  `"%c%3c"`) and the live arguments (the same integer three times for `int`,
  the rotating words for `str`, `65 + i % 26` / `48 + i % 10` for `char`). The
  wrapper is removed before every assertion so a failure cannot break the TAP
  helper's own `string.format` use; a replacement formatter that returns `"Z"`
  proves `char_sum` reads the produced bytes.

Mutation checks (all reverted):

| Mutation | Caught by |
| --- | --- |
| `%08d` -> `%d` | `int_sum(1, 1) = 12` (got 5), grid |
| `%-12s` -> `%12s` (same length) | "str_sum formats with the documented specifier string" |
| `%q` -> `%s` | `str_sum(1, 1) = 36` (got 33), grid |
| `%3c` -> `%c` | `char_sum(1, 1) = 119` (got 117), grid |
| `byte(out, -1)` -> `byte(out, 2)` | `char_sum(1, 1) = 119` (got 102), grid |

### Gate changes

`test/regression/tests/test_bench_suite.lua` pins the three checksums, expects
**three** `fmt.lua` benchmarks and twenty benchmark files, adds a `fmt.lua`
trace ceiling of 8 and an exact "3 root loops / 6 traces" assertion (209 ->
220 assertions). The checksum pin was mutation-checked (a wrong `fmt/int`
checksum fails "every benchmark checksum passed"). `./check.sh` passes:
33 regression files / 1573 assertions, unit suite 101, external corpus 505/508.

### Host note

This host still reproduces the Phase 13-20 hardware mismatch relative to the
old baseline machine, so the appended report is filtered to `fmt.lua`. Three
filtered 5-sample reports: `fmt/int` 20.854/20.874/20.987 ms, `fmt/str`
18.938/18.865/18.897 ms, `fmt/char` 19.827/20.199/19.834 ms. Checksums and
trace counts are host-independent and are what the gate enforces.

## Benchmark results (2026-12-11T00:06:56Z)

LuaJIT: `LuaJIT 2.1.1796947175 -- Copyright (C) 2005-2026 Mike Pall. https://luajit.org/`

Timed runs per benchmark: 5 (median).

| Benchmark | Median (ms) | Checksum |
| --- | ---: | ---: |
| fmt/char | 19.920 | 133997300 |
| fmt/int | 20.887 | 4215240 |
| fmt/str | 18.892 | 18125000 |

### JIT trace diagnostics (`-jv`, one run per file)

| File | Traces | Aborts |
| --- | ---: | ---: |
| fmt.lua | 6 | 0 |

### Abort reasons (`-jv`, one run per file)

No aborted trace recordings.

## Phase 22: unpack() Multi-Result Coverage (2026-12-11)

### Why the suite had a gap

`unpack` is the recorder's multi-result fast function (`recff_unpack` in
`src/lj_ffrecord.c`): it records one table load per requested index, computes
the result count at record time and hands that many results back to the
caller. No `bench/*.lua` workload called it. The only use in the repository is
`test/regression/lib/harness.lua`, which unpacks a callsite's argument table
with a *variable* `args.n` in subprocesses that never run under `-jv`.

Two distinct bounds paths were untimed:

* default bounds (`unpack(t)`): the recorder computes the end from `#t`,
  emits `IR_ALEN` plus a length guard, and records `#t` results;
* explicit constant bounds (`unpack(t, 6, 8)`): the recorder narrows both
  arguments and records a fixed three-result window without reading the
  length.

A regression in either path (wrong result count, missing length guard, a
fallback to an interpreted C call) was invisible to the suite and to the
trace gate.

### New workloads in `bench/lib/unpack.lua` and `bench/unpack.lua`

| Benchmark | Shape | Checksum |
| --- | --- | ---: |
| `unpack/spread` | 12 x 500000 `f(unpack(t))`, four-element array, `f(a,b,c,d) = a+b+c+d` | 1500057000000 |
| `unpack/window` | 12 x 700000 `local a,b,c = unpack(t, 6, 8)`, eight-element array | 2941096200000 |

Both drivers are flat loops sized for the usual 19-21 ms band on this host.
They mutate one element before unpacking it (`t[1] = i`, `t[8] = i`), so the
loads cannot be folded to constants and the checksum depends on every
iteration. `spread` exercises the default-bounds path *and* the
multi-result-into-a-call shape; `window` exercises the explicit-bound path
*and* result assignment into locals.

Checksums are exact closed forms from plain numeric loops:

* `spread`: per step `i + 2 + 3 + 4 = i + 9`, i.e. `rounds * n * (n + 19) / 2`;
* `window`: per step `60 + 70 + i = i + 130`, i.e. `rounds * n * (n + 261) / 2`.

### `-jdump=i` evidence

Both bounds paths really are recorded through the fast function (colors
stripped, one excerpt per driver):

```
spread  p64 HREFK  "unpack" @36
        fun EQ     unpack
        int ALEN   nil           <- default end = #t
        fun EQ     unpack.lua:30 <- the inlined add4 helper

window  p64 HREFK  "unpack" @36
        fun EQ     unpack
        (no ALEN)                <- constant start/end
```

The `fun EQ unpack` guard is the fast-function identity check; a driver that
was rewritten to index the table directly would lose it, and the regression
test catches the rewrite through a counting `unpack` wrapper even though the
checksum stays the same.

### Trace shape: 4 traces / 2 root loops / zero aborts in 25/25 processes

Each driver records one root loop trace (the inner `1..n` loop) plus one side
trace for the outer `rounds` loop, i.e. exactly four traces per process, in
25/25 fresh `-jv` processes. No aborted recordings in those 25 processes, so
no allowlist entry is needed and the gate can pin the exact shape.

### New coverage in `test/regression/tests/test_unpack.lua` (34 assertions)

* Zero-round and zero-iteration edges for both drivers, and pinned small
  values (`spread(1, 1) = 10`, `window(1, 1) = 131`).
* A `rounds = 0..5` x `n = 0..40` grid against the two closed forms.
* Direct `unpack` semantics the lowering must reproduce: inclusive bounds,
  the three-result count of `unpack(t, 6, 8)`, an inverted window returning no
  values, and default bounds returning `#t` values (including the
  four-element array the workload uses).
* Spread-shape assertions that swap `M.add4`: a `select('#', ...)` helper
  proves exactly four results are passed (40 not 120), a one-argument helper
  proves the first result is `t[1] = i` (30 not 120), and a constant helper
  proves the call's return value is used.
* A global `unpack` wrapper proves both drivers call it once per iteration
  (7 calls for 7 steps) while keeping the result, which catches the
  direct-indexing rewrite the checksum cannot.
* JIT/interpreter parity at 5 x 2000 and `assert_traced` for both drivers.

Mutation checks (all reverted):

| Mutation | Caught by |
| --- | --- |
| `f(unpack(t))` -> `f(t[1], t[2], t[3], t[4])` | "spread calls unpack once per iteration" (0 calls) |
| `unpack(t, 6, 8)` -> `unpack(t, 6, 7)` | arithmetic on the missing third result, grid |
| dropped `t[1] = i` in `spread` | `spread(2, 5) = 120` (got 100), grid |
| `unpack(t, 6, 8)` -> `unpack(t)` in `window` | `window(2, 5) = 1330` (got 600), grid |

### Gate changes

`test/regression/tests/test_bench_suite.lua` pins the two checksums, expects
**two** `unpack.lua` benchmarks and twenty-one benchmark files, adds an
`unpack.lua` trace ceiling of 8 and an exact "2 root loops / 4 traces"
assertion (220 -> 230 assertions). Both gate mutations were checked: a wrong
`unpack/spread` checksum fails "every benchmark checksum passed", and dropping
the `unpack/window` call fails "reports every expected benchmark". `./check.sh`
passes: 34 regression files / 1617 assertions, unit suite 101, external corpus
505/508.

### Host note

This host still reproduces the Phase 13-21 hardware mismatch relative to the
old baseline machine, so the appended report is filtered to `unpack.lua`.
Three filtered 5-sample reports: `unpack/spread` 19.659/19.660/19.628 ms and
`unpack/window` 20.615/20.602/20.616 ms. Checksums and trace counts are
host-independent and are what the gate enforces.

## Benchmark results (2026-12-11T00:11:31Z)

LuaJIT: `LuaJIT 2.1.1796947630 -- Copyright (C) 2005-2026 Mike Pall. https://luajit.org/`

Timed runs per benchmark: 5 (median).

| Benchmark | Median (ms) | Checksum |
| --- | ---: | ---: |
| unpack/spread | 19.635 | 1500057000000 |
| unpack/window | 20.612 | 2941096200000 |

### JIT trace diagnostics (`-jv`, one run per file)

| File | Traces | Aborts |
| --- | ---: | ---: |
| unpack.lua | 4 | 0 |

### Abort reasons (`-jv`, one run per file)

No aborted trace recordings.

## Call-boundary extension: assert pass-through and xpcall (Phase 23)

The call family (Phase 7) already timed vararg forwarding (`recff_select`),
`pcall` (`recff_pcall`) and a tail call (`BC_CALLT`), but two recorded
call-boundary fast functions in `src/lj_ffrecord.c` were still untimed and
trace-unchecked:

* `recff_assert` is the one recorded call whose result is pure argument
  pass-through: it keeps every argument (`rd->nres = J->maxslot`), so a
  compiled loop holds only the upstream value guards and the call itself
  disappears. A lowering that dropped arguments, or a rewrite that stopped
  calling `assert` at all, could not be seen by any existing benchmark.
* `recff_xpcall` is a second protected-call recorder. Unlike `recff_pcall` it
  swaps the function and traceback handler on the stack and records the
  pending call through `lj_vm_cpcall`, so a pcall-only benchmark says nothing
  about it.

### New workloads in `bench/lib/call.lua` and `bench/call.lua`

| Benchmark | Shape | Checksum |
| --- | --- | ---: |
| `call/assert` | 12 x 600000 `local a,b,c = assert(i, i + 1, i + 2)`, all three summed | 6480032400000 |
| `call/xpcall` | 12 x 2000000 `xpcall(bit.band, handler, i, 7)`, result summed | 84000000 |

Both are flat `rounds` x `n` loops like the rest of the family and sit in the
usual 15-21 ms band on this host. Checksums are exact closed forms:

* `assert`: each step adds `i + (i + 1) + (i + 2) = 3i + 3`, so the total is
  `rounds * (3 * n(n + 1) / 2 + 3n) = rounds * 3 * n * (n + 3) / 2`.
* `xpcall`: each step adds `i & 7`. Eight consecutive values sum to 28, so
  with `q, r = n // 8, n % 8` a round is `28q + r(r + 1)/2`. The benchmark's
  `n = 2000000` is a multiple of eight, giving `12 * 250000 * 28 = 84000000`.

Neither driver can be constant-folded: `assert_sum` sums three distinct
values, and `xpcall_sum` accumulates `bit.band` results. The regression test
also swaps the exposed `M.xpcall_work` / `M.xpcall_handler` and the global
`assert`, which proves the calls really happen even where the checksum is
rewrite-invariant.

### `-jdump=i` evidence

`assert` (colors stripped):

```
> p64 HREFK  "assert" @21
> fun EQ     assert
  int ADDOV  ... +1
  int ADDOV  ... +2
  num ADD    ...           <- no CALL: the three arguments pass through
```

`xpcall`:

```
> p64 HREFK  "xpcall" @63
> fun EQ     xpcall
> p64 HREFK  "bit" @40
> tab HLOAD  ...
> p64 HREFK  "band" @12
> fun EQ     bit.band
  int BAND   ... +7        <- callee lowered inside the protected trace
```

So the fast-function identity guards are present exactly as for pcall, and
the assert call leaves no call instruction behind.

### A Lua callee for xpcall aborts; a C callee does not

The first implementation wrapped a Lua callee (`function inc(x) return x + 7
end`), which is the natural analogue of the pcall driver. It is not usable in
the health gate: the recorder occasionally starts a trace at the hot Lua
callee's own return, inside xpcall's `lj_vm_cpcall` frame, and aborts with
`NYI: return to lower frame`:

| Shape | Callee | Fresh `-jv` processes | Aborts |
| --- | --- | ---: | ---: |
| `rounds` x `n` | Lua | 100 | 3 (`NYI: return to lower frame`) |
| flat single loop | Lua | 200 | 5 (`NYI: return to lower frame`) |
| `rounds` x `n` | `bit.band` | 300 | 0 |
| flat single loop | `bit.band` | 200 | 0 |

A C fast-function callee keeps the recorder on the loop trace (the callee is
lowered to `IR_BAND` inside it), so the benchmark uses `bit.band` and keeps
the family's `rounds` x `n` shape. This is a documented property of the
recorder, not a weakened gate: `call.lua` still requires zero aborted
recordings, and the xpcall *error* path (unwind out of the protected call)
remains untraceable, like pcall's, so it is not benchmarked.

### Trace shape: 10 traces / 4 root loops / 1 tail root / zero aborts

Each of the vararg, pcall, assert and xpcall drivers records one root loop
trace (the inner `1..n` loop) and one side trace for the outer `rounds` loop;
the tail-call driver records a tail-recursion root trace and one side trace.
That is exactly 10 traces in 100/100 fresh processes (and a separate
300-process count sample), with no abort lines, so no allowlist entry is
needed and the gate pins the exact shape.

### New coverage in `test/regression/tests/test_call.lua` (29 -> 53 assertions)

* Zero-round and zero-iteration edges for both new drivers.
* The two closed forms on a `rounds = 0..5` x `n = 0..40` grid.
* Direct `assert` semantics: `select('#', assert(7, 8, 9)) == 3` pins the
  pass-through arity the workload depends on.
* A counting global `assert` wrapper observes exactly one call per iteration
  and three arguments per call (30 for 2 x 5 x 3), which catches the
  direct-arithmetic rewrite whose checksum is identical.
* `xpcall` semantics: swapping the callee for a raising function must not
  escape (`pcall(call.xpcall_sum, ...)` stays true and the sum becomes 0), the
  handler must receive the `"kaboom"` message, a fixed-return callee must be
  used (140 for 2 x 10 x 7), and restoring the pair restores the result.
* JIT/interpreter parity at 5 x 3000 for both, and `assert_traced` for all
  five drivers.

Mutation checks (all reverted):

| Mutation | Caught by |
| --- | --- |
| `local a, b, c = assert(...)` -> `local a = assert(...)` | grid and `assert_sum(2, 5) = 120` (the `b`/`c` are nil) |
| `xpcall(f, h, i, 7)` -> direct `f(i, 7)` | "a raising callee does not escape xpcall_sum" |
| `M.xpcall_work = bit.band` -> `bit.bxor` | xpcall grid (195 mismatches over the 0..5 x 0..40 grid) |

### Gate changes

`test/regression/tests/test_bench_suite.lua` pins the two checksums, expects
**five** `call.lua` benchmarks, keeps a trace ceiling of 14, and adds an exact
"4 root loops + 1 tail-recursion root + 10 traces" assertion (230 -> 233
assertions). Both gate mutations were checked: a wrong `call/xpcall` checksum
fails "every benchmark checksum passed", and dropping its `b.run` fails
"reports every expected benchmark". `./check.sh` passes: 34 regression files
/ 1644 assertions, unit suite 101, external corpus 505/508.

### Host note

This host still reproduces the Phase 13-22 hardware mismatch relative to the
old baseline machine, so the appended report is filtered to `call.lua`. Three
filtered 5-sample reports: `call/assert` 17.65/17.68/17.67 ms and
`call/xpcall` 20.18/20.17/20.20 ms. Checksums and trace counts are
host-independent and are what the gate enforces.

## Benchmark results (2026-12-11T00:26:04Z)

LuaJIT: `LuaJIT 2.1.1796947916 -- Copyright (C) 2005-2026 Mike Pall. https://luajit.org/`

Timed runs per benchmark: 5 (median).

| Benchmark | Median (ms) | Checksum |
| --- | ---: | ---: |
| call/assert | 17.669 | 6480032400000 |
| call/pcall | 14.666 | 23520016800000 |
| call/tailcall | 14.925 | 8640007200000 |
| call/vararg | 18.348 | 46080144000000 |
| call/xpcall | 20.178 | 84000000 |

### JIT trace diagnostics (`-jv`, one run per file)

| File | Traces | Aborts |
| --- | ---: | ---: |
| call.lua | 10 | 0 |

### Abort reasons (`-jv`, one run per file)

No aborted trace recordings.

## Phase 24: String Buffer Direct-Access Coverage (2026-12-11)

### Why the suite had a gap

Phase 20 added the `string.buffer` family, but only four of the module's
recorded methods: `put`, `get`, `putf` and `__len` (plus `reset`, which has no
dedicated benchmark). `src/lib_buffer.c` marks five more methods `LJLIB_REC(.)`
and `src/lj_ffrecord.c` lowers each one with very different IR:

* `recff_buffer_method_skip`: `IR_MIN` over the unread length, a pointer
  `IR_ADD` that advances `sbuf.r`, then the pointer `FSTORE`;
* `recff_buffer_method_set` (string branch): a `BUFHDR` plus
  `CALLL lj_bufx_set`, which frees the old contents and aliases the argument
  (copy-on-write);
* `recff_buffer_method___tostring` (reachable as both `tostring(buf)` and
  `buf:tostring()`): `IR_XSNEW` of the whole readable region;
* `recff_buffer_method_reserve`: `CALLL lj_bufx_more` plus the `uint8_t *`
  write pointer returned as cdata;
* `recff_buffer_method_commit`: `IR_ULE` against `sbuf.e - sbuf.w` (the only
  capacity check in this section) plus the `sbuf.w` store.

Without a workload, a skip that forgot to advance `sbuf.r`, a set that copied
instead of aliasing, or a commit that skipped the capacity guard would change
no benchmark and no trace count.

### New workloads in `bench/lib/buffer.lua` and `bench/buffer.lua`

| Benchmark | Shape | Checksum |
| --- | --- | ---: |
| `buffer/skip` | 4000 rounds of the 4000-byte payload, one `buf:skip(1)` + `#buf` per step | 31992000000 |
| `buffer/set` | 10 x 270000 rotating `buf:set(w)` + `buf:tostring()`, summing `#t + byte(t, 1)` | 285525000 |
| `buffer/reserve` | 10 x 600000 `buf:reserve(4)`, four bytes written through the pointer, `buf:commit(4)`, `#buf` summed | 7200012000000 |

The skip driver refills the payload per round and consumes one byte at a time,
so one round adds `n*4000 - n*(n+1)/2` (the unread length after step `i` is
`4000 - i`; `n` stays at 4000, exactly the payload length). The set driver
rotates eight words with distinct lengths and first bytes, so one step adds
`#w + byte(w, 1)` and a full cycle adds 42 length bytes plus the bytes
`97..104` = 846. The reserve driver commits four bytes per step, so one round
adds `4 + 8 + ... + 4n = 2*n*(n+1)`; the written bytes are verified by the
regression test, while the checksum pins the reserve/commit pair (whose
capacity check has no other observable effect).

### `-jdump=i` evidence

The lowerings really are compiled (colors stripped):

```
skip      0018    int MIN    0017  +1
          0019  + p64 ADD    0018  0014
          0021    p64 FSTORE 0020  0019

set       0028    p64 STRREF 0015  +0
          0033    nil CALLS  lj_bufx_set  (0027 0028 0029 0015)
          0041    str XSNEW  0037  0040

reserve   0017 >  int CALLS  lj_bufx_more  (0015 +4)
          0023    u8 XSTORE 0018  0022
          0027    u8 XSTORE 0025  0026
          0032    u8 XSTORE 0030  0031
          0034    u8 XSTORE 0033  +10
          0044    p64 FSTORE 0043  0042
```

`skip` is `MIN` + `ADD` + `FSTORE sbuf.r` with no call; `set` is the
`lj_bufx_set` call and the `XSNEW` of the read-back; `reserve` calls
`lj_bufx_more` and the four byte stores land as `u8 XSTORE`s before the
`FSTORE sbuf.w` that `commit` emits.

### Trace shape: 12 traces / 6 root loops / zero aborts

`bench/buffer.lua` records exactly **12 traces, 6 root loop traces, 6 side
traces and 0 aborts** in every fresh `-jv` process. Each driver is one root loop
plus one side trace: the reset/fill call that runs once per round exits the
round loop. The gate pins both the root count and the exact total, so a method
that fell back to an interpreted C call changes the count even when the
checksum still passes.

An early sample recorded one abort in twelve runs (`error thrown or hook called
during recording` at the skip loop). 460 further fresh processes recorded zero
aborts, so it is treated as a transient environment event rather than a
property of the workload; the gate keeps the family at the zero-abort budget
like the other non-`algorithms` files.

### New coverage in `test/regression/tests/test_buffer.lua` (80 -> 155 assertions)

* Pinned small values and zero-round / zero-element edges for the three new
  drivers (`skip_sum(1, 1) = 3999`, `skip_sum(1, 4) = 15990`,
  `set_sum(1, 8) = 846`, `set_sum(1, 9) = 948`, `reserve_sum(1, 5) = 60`,
  ...).
* A `rounds = 0..3` x `n = 0..40` grid for all five grid-based drivers, against
  models built from the exposed payload length and word table using `#`,
  `string.byte` and integer arithmetic only, so a model never re-runs the
  buffer.
* Direct semantics the drivers rely on: `skip` chaining and consumption,
  skipping past the end and reusing the buffer, `set` replacing/growing the
  contents and its copy-on-write behaviour before an append, `commit(4)` after
  writing through the `reserve` pointer reproducing exactly those bytes,
  `commit(0)` as a no-op, a too-large commit raising, and `reserve(0)`.
* JIT/interpreter parity at 3 x 300 / 3 x 200 and `assert_traced` for all six
  drivers.
* Dispatch assertions through `debug.getmetatable(buf)`: wrapping `skip`, `set`,
  `tostring`, `reserve` and `commit` observes one call per loop step (plus the
  existing put/reset/`__len` counts), which catches the checksum-identical
  rewrites (e.g. a plain arithmetic counter in place of `skip`).

Mutation checks (all reverted):

| Mutation | Caught by |
| --- | --- |
| `buf:skip(1)` -> no-op | `skip_sum(1, 1)` / grid / "calls skip once per loop step" |
| `buf:set(w)` -> `buf:put(w)` | set grid / "calls set once per loop step" |
| `commit(4)` without `reserve` | `reserve_sum(1, 1)` / "calls reserve once per loop step" |
| dropped `s = s + #buf` from `reserve_sum` | `reserve_sum(1, 1) = 4` (got 0) |
| dropped first-byte term from `set_sum` | `set_sum(1, 1) = 102` (got 5) |

### Gate changes

`test/regression/tests/test_bench_suite.lua` pins the three new checksums,
expects **six** `buffer.lua` benchmarks (21 benchmark files / 76 benchmarks),
raises the `buffer.lua` trace ceiling from 8 to 16 and pins the exact
"6 root loops / 12 traces" shape (233 -> 236 assertions). `./check.sh` passes:
34 regression files / 1722 assertions, unit suite 101, external corpus
505/508.

### Host note

This host reproduces the Phase 20 buffer timings, so the new rows are directly
comparable: three filtered 5-sample reports measured `buffer/skip`
16.72/16.71/16.71 ms, `buffer/set` 17.66/17.75/18.79 ms and `buffer/reserve`
18.13/18.20/18.44 ms. The appended report is still filtered to `buffer.lua` so
it does not rewrite the other 70 rows with this host's numbers.

## Benchmark results (2026-12-11T00:33:47Z)

LuaJIT: `LuaJIT 2.1.1796948785 -- Copyright (C) 2005-2026 Mike Pall. https://luajit.org/`

Timed runs per benchmark: 5 (median).

| Benchmark | Median (ms) | Checksum |
| --- | ---: | ---: |
| buffer/get | 19.395 | 412000000 |
| buffer/put | 15.299 | 26178776000 |
| buffer/putf | 15.632 | 3608759000 |
| buffer/reserve | 18.130 | 7200012000000 |
| buffer/set | 17.546 | 285525000 |
| buffer/skip | 16.713 | 31992000000 |

### JIT trace diagnostics (`-jv`, one run per file)

| File | Traces | Aborts |
| --- | ---: | ---: |
| buffer.lua | 12 | 0 |

### Abort reasons (`-jv`, one run per file)

No aborted trace recordings.

## Phase 25: Serialization & Raw Buffer Access Coverage (2026-12-11)

### Why the suite had a gap

Phases 20 and 24 covered `put`, `get`, `putf`, `__len`, `skip`, `set` (string
branch), `__tostring`, `reserve` and `commit`. `src/lib_buffer.c` marks seven
more entries `LJLIB_REC(.)`, and `src/lj_ffrecord.c` lowers each distinctly:

* `recff_buffer_encode` / `recff_buffer_decode` (module level):
  `IRCALL lj_serialize_encode` / `IRCALL lj_serialize_decode` through a
  `tmp` ref. Both may throw, so each call is followed by an `IR_USE` (they
  compile as `IR_CALLA`, not `IR_CALLS`), and `decode` types its result from
  `lj_serialize_peektype` and emits a typed `VLOAD` of the out slot.
* `recff_buffer_method_encode` / `recff_buffer_method_decode`: the same
  serializer on an `SBufExt` (`lj_serialize_put` / `lj_serialize_get`), plus
  the `sbuf.r` pointer store **after** the `VLOAD` type check, so a failed
  decode does not move the read pointer.
* `recff_buffer_method_set` (cdata branch): `IRCALL lj_bufx_set` with the
  cdata pointer and length; the buffer borrows the memory instead of copying
  it.
* `recff_buffer_method_putcdata`: `lj_crecord_topcvoid` for the source,
  `IRCALL lj_buf_putmem` plus an `IR_USE` (the copy can allocate/fail).
* `recff_buffer_method_ref`: two `FLOAD sbuf.r` / `sbuf.w`, the shared
  `recff_sbufx_len` subtraction, and a `uint8_t *` cdata result.

A decode that returned the wrong slot type, an encode/decode pair that did
not advance the read pointer, a `putcdata` that copied in the wrong direction,
or a `ref` length that included the write pointer would change no existing
checksum and no existing trace count.

### New workloads in `bench/lib/buffer.lua` and `bench/buffer.lua`

| Benchmark | Shape | Checksum |
| --- | --- | ---: |
| `buffer/codec` | 20 x 8000 module `buffer.encode({i, i+1, i+2})` / `buffer.decode`, adding `#enc + out[1] + 3*out[3]` | 2565920000 |
| `buffer/encbuf` | 25 x 10000 `buf:encode(v)` / `buf:decode()` on one buffer, adding `out[1] + 3*out[3]` | 5002000000 |
| `buffer/ref` | 40 x 16000 `buf:set(src, 32)` then `n` x `buf:putcdata(src, 32)`, byte-summing the `buf:ref()` region | 337941120 |

The serialization format is fixed by `src/lj_serialize.c`: a table is one tag
byte plus a one-byte array count, and each number is one tag byte plus an
8-byte little-endian double (this build has no dual-number mode). One codec
step therefore adds `29 + i + 3*(i+2) = 4i + 35`, i.e. `rounds * (2n^2 + 37n)`
over all steps. The method-level buffer drops the record length from the sum,
so it adds `i + 3*(i+2) = 4i + 6` and `rounds * (2n^2 + 8n)`. The ref driver
copies a 32-byte cycle (`byte k = k + 1`, sum 528) once with `set` and `n` more
times with `putcdata`, then reads the `(n+1)*32` payload back through `ref`,
so one round adds `(n+1) * 528`.

Both `buf:encode` appends a record to the buffer and `buf:decode` consumes it,
so the read pointer follows the write pointer and the buffer is reset once per
round. The checksum deliberately uses decoded values rather than record
lengths: a codec that silently switched to a formatted representation would
change `buffer/codec`'s `#enc` term but not `buffer/encbuf`'s, and the
`test_buffer.lua` record-length pins catch it anyway.

### Trace and gate changes

`-jv` records **exactly 21 traces / 11 root loop traces / 10 side traces in
60/60** fresh processes. Each new driver is one root loop plus one side trace
for the once-per-round call (`buf:reset()` for `encbuf`, the 32-byte source
fill for `ref`); `ref` needs a third loop for the pointer read-back, and its
outer rounds loop records as an extra root at the end. The trace ceiling rises
8 -> 32 and the exact shape assertion (6 -> 11 roots, 12 -> 21 traces) is
mutation-checked by the existing checksum/add-a-loan reasoning: a lowering
that fell back to an interpreted C call drops the count.

`-jdump=i` confirms every new lowering in a compiled trace:

```
TRACE 13  str CALLA lj_serialize_encode / int CALLA lj_serialize_decode
TRACE 15  p64 CALLS lj_serialize_put / lj_serialize_get
TRACE 20  nil CALLS lj_bufx_set (...) +32 ...)      (set cdata branch)
TRACE 17  p64 CALLS lj_buf_putmem (..., +32)        (putcdata)
TRACE 20  p64 FLOAD sbuf.r / sbuf.w, SUB            (ref length)
```

### A retried GC abort is not a structural abort

The 21 recorded traces are deterministic, but 13 of 60 fresh `-jv` runs also
show:

```
[TRACE --- buffer.lua:106 -- error thrown or hook called during recording at buffer.lua:108]
[TRACE   5 buffer.lua:106 loop]
```

`gc_call_finalizer` in `src/lj_gc.c` calls `lj_trace_abort`, so any GC step
that runs a finalizer while a trace is recording aborts it. The string-buffer
objects are finalized userdata, and the driver before `putf_sum` leaves one
garbage, so the abort is asynchronous and LuaJIT immediately restarts the same
trace at the same origin and records it. With `collectgarbage("stop")` the
abort disappears (40/40 clean), confirming the mechanism; it is not a workload
shape like the quicksort/binary-search aborts.

Previously the health gate treated every abort line as fatal, which made
`buffer.lua` flaky, so `bench/lib/jv.lua` now has `origin()` (the location and
`(parent/idx)` prefix shared by an abort and its retry) and returns separate
`retried` and `unretried` abort lists. `test_bench_suite.lua` fails only on
`unretried` aborts: an abort with a later successful recording at the same
origin is a compiled trace with a restart blip, while a structural abort (NYI
bytecode, an unroll limit, a repeating error) never records and still fails.
`test_jv_parser.lua` pins the classification (39 -> 62 assertions), including
that an earlier recording is not a retry and that a same-line recording in a
different trace is. The report keeps counting raw aborts so the diagnostics
stay honest; a filtered report simply may show `1` where the health gate
reports zero unexplained aborts.

### Test coverage

`test/regression/tests/test_buffer.lua` grows 155 -> 232 assertions:

* pinned record lengths (`nil`/`false`/`true` = 1, integer/float = 9, `"hi"`
  = 3, `{1,2,3}` = 29) and round trips of nil/false/true/integer/float/string
  and a nested table;
* `buf:encode` chaining and per-record `buf:decode` order, and decode of an
  exhausted, non-serialized or truncated buffer raising;
* `buf:ref` length == `#buf`; `putcdata` copies (later source writes are
  invisible) while `set`'s cdata branch borrows (later source writes are
  visible); a fresh buffer's `ref` is empty but returns a pointer;
* a `rounds x n` 0..3 x 0..40 grid for codec/encbuf/ref against arithmetic
  models, plus the existing six;
* JIT/interpreter parity at 3 x 200 and `assert_traced` for all nine drivers;
* wrappers around the module `buffer.encode`/`buffer.decode` and the
  metatable `encode`/`decode`/`ref`/`putcdata`/`set` observing one call per
  step or round, which catches the checksum-identical direct-indexing rewrite.

Mutation checks (all reverted):

| Mutation | Caught by |
| --- | --- |
| codec `decode` returns its argument | `codec_sum` value / record-length pins |
| `buffer.encode` record length off by one | `codec_sum(1,1) = 39` |
| dropped `#enc` term from `codec_sum` | `codec_sum(1,1)` / grid |
| `putcdata` direction swapped | `ref_sum(1,0)` / borrowed-vs-copied assertions |
| dropped `ref` read from `ref_sum` | `ref_sum(1,1) = 1056` |
| `buf:set(src)` not borrowing | `set` cdata mutation assertion |
| `encbuf_sum` not resetting per round | `encbuf` grid / reset count |

### Gate and suite totals

`test/regression/tests/test_bench_suite.lua` now pins the three new checksums,
expects **nine** `buffer.lua` benchmarks (21 benchmark files / 79 benchmarks),
raises the `buffer.lua` trace ceiling to 32 and pins the exact
"11 root loops / 21 traces" shape (236 -> 239 assertions). `./check.sh` passes:
34 regression files / 1825 assertions, unit suite 101, external corpus
505/508.

## Benchmark results (2026-12-11T00:56:00Z)

LuaJIT: `LuaJIT 2.1.1796948785 -- Copyright (C) 2005-2026 Mike Pall. https://luajit.org/`

Timed runs per benchmark: 5 (median).

| Benchmark | Median (ms) | Checksum |
| --- | ---: | ---: |
| buffer/codec | 23.323 | 2565920000 |
| buffer/encbuf | 16.565 | 5002000000 |
| buffer/get | 19.519 | 412000000 |
| buffer/put | 15.391 | 26178776000 |
| buffer/putf | 15.773 | 3608759000 |
| buffer/ref | 16.126 | 337941120 |
| buffer/reserve | 18.371 | 7200012000000 |
| buffer/set | 18.440 | 285525000 |
| buffer/skip | 16.828 | 31992000000 |

### JIT trace diagnostics (`-jv`, one run per file)

| File | Traces | Aborts |
| --- | ---: | ---: |
| buffer.lua | 21 | 0 |

### Abort reasons (`-jv`, one run per file)

No aborted trace recordings.

## Phase 26: String Fast-Function Branch Coverage (2026-12-11)

### Why these three branches

The Phase 10 string fast-function family exercised `string.byte` only in its
one-character form, `string.sub` only with a positive start and explicit end,
and `string.rep` only without a separator. That left three recorder branches in
`src/lj_ffrecord.c` untimed and untrace-checked:

* `recff_string_range`'s multi-result path (`start < end`): one
  `IR_STRREF`/`IR_XLOAD` per byte, an `IR_SUBOV` result-count guard and
  `rd->nres` results. The single-byte driver only takes the one-character fast
  path.
* `recff_string_start`'s negative-index path: `start < 0` emits an
  `IR_LT` guard, folds the index to `len + start` and guards the lower bound.
  `string.byte(s, -i)` also goes through the multi-result code with a one-byte
  length, so a broken bounds guard would only show up as a wrong interpreted
  answer.
* `recff_string_rep`'s separator argument: it builds a two-copy seed
  ("ab-ab") through a second buffer (`IR_BUFPUT` of the separator and the
  string, then `IR_BUFSTR`), replaces the string and repeats the seed
  `rep - 1` more times. The plain `rep_sum` driver never enters that branch.

### Workloads

Three new drivers in `bench/lib/strfast.lua`, each a flat rounds loop around a
nested step loop like the existing ones:

* `bytes_sum(6, 200000)` — a four-byte `string.byte(s, i, i + 3)` window per
  start, summing all four results, stopping at `len - 3` so no window truncates
  (the `sub` driver already covers the tail clamp). Checksum 2375992872.
* `byte_neg_sum(24, 200000)` — every byte read once through `-i`, so the total
  is the same closed form as `byte_sum`: `495 * n * rounds` = 2376000000.
* `rep_sep_sum(5, 100000)` — the same 16-step rep cycle as `rep_sum` but with a
  `"-"` separator. A k-repeat of `"ab"` with `"-"` is `3k - 1` bytes, so a
  cycle is `3 * 136 - 16 = 392` bytes and the checksum is 12250000. The cycle
  includes `k = 1`, so both sides of the recorder branch are compiled in one
  run: one trace repeats `"ab"` directly (the no-seed path) and another builds
  the `"-ab"` seed and repeats it `k - 1` times. Which one becomes the root
  trace depends on the iteration the hot-loop counter starts on; the gate pins
  the per-file totals, not that assignment.

Medians in the appended 5-run report: bytes 23.498 ms, byte_neg 27.338 ms,
rep_sep 19.554 ms; the four pre-existing drivers re-measured at 29.100 /
29.609 / 38.342 / 37.913 ms on this host (same binary and checksums, the
Phase 13-25 hardware mismatch, so the report is filtered to `strfast.lua` to
leave the other 72 rows alone).

### IR evidence

`-jdump=i` confirms all three lowerings run in a trace:

```
TRACE 1 (bytes)     ULE / ADDOV -1 / GE / SUBOV  then four STRREF + u8 XLOAD
TRACE 2 (byte_neg)  LT ... +0  (negative index) / GE / SUBOV / STRREF / XLOAD,
                    plus a side trace when the one-byte window guard fails
TRACE 4 (rep_sep)   CALLL lj_buf_putstr_rep ("ab", k)      (k = 1, no seed)
TRACE 5 (rep_sep)   BUFPUT "ab" then CALLL lj_buf_putstr_rep ("-ab", k-1)
                    then BUFSTR                          (k > 1, seed path)
```

### Trace and gate changes

`-jv` records **exactly 13 traces / 7 root loop traces / 6 side traces and 0
aborts in 15/15** fresh processes. Each new driver is the same shape as its
older sibling: the root loop is the rounds loop, and the step loop inside it
records as one side trace. The `strfast.lua` trace ceiling rises 10 -> 18, its
benchmark count 4 -> 7, and the exact shape assertion becomes "7 root loops /
13 traces" (mutation-checkable: a driver that stopped being compiled, or a new
side trace, changes the count).

### Test coverage

`test/regression/tests/test_strfast.lua` grows 36 -> 72 assertions:

* pinned values and edges for all three drivers (`bytes_sum(1,1) = 792`,
  `byte_neg_sum(1,1) = 495`, `rep_sep_sum(1,1) = 5`, one rep cycle = 392 and
  not the separator-free 272);
* a `rounds x n` 0..3 x 0..20 (or 0..32 for the rep cycles) grid against
  models built from the exposed pattern bytes and `3k - 1` lengths — no
  `string.*` call in a model;
* JIT/interpreter parity and `assert_traced` for all seven drivers;
* wrapper dispatch assertions: `string.byte` must be called once per full
  window with a three-argument window and return four results; `byte_neg_sum`
  must pass a negative index on every call (this is the assertion that catches
  the rewrite below); `string.rep` must receive `"ab"`, the cycle count and the
  `"-"` separator, and each result must be `3k - 1` bytes.

Mutation checks (all reverted):

| Mutation | Caught by |
| --- | --- |
| `bytes_sum` window `i + 3` -> `i + 2` | nil arithmetic / window-argument assertion |
| `byte_neg_sum` index `-i` -> `i` (same checksum!) | "always passes a negative index" |
| `rep_sep_sum` drops the `"-"` separator | `rep_sep_sum(1,1) = 5` vs 4, cycle 392 vs 272 |

The `byte_neg_sum` mutation is the important one: a positive index reads the
same bytes and returns the same 495 * n * rounds checksum, so only the
dispatch assertion distinguishes the two paths.

### Gate and suite totals

`test/regression/tests/test_bench_suite.lua` pins the three new checksums,
expects **seven** `strfast.lua` benchmarks, raises the trace ceiling to 18 and
pins the exact "7 root loops / 13 traces" shape (239 -> 242 assertions).
`./check.sh` passes: 34 regression files / 1864 assertions, unit suite 101,
external corpus 505/508.

## Benchmark results (2026-12-11T01:06:17Z)

LuaJIT: `LuaJIT 2.1.1796950741 -- Copyright (C) 2005-2026 Mike Pall. https://luajit.org/`

Timed runs per benchmark: 5 (median).

| Benchmark | Median (ms) | Checksum |
| --- | ---: | ---: |
| strfast/byte | 29.100 | 2970000000 |
| strfast/byte_neg | 27.338 | 2376000000 |
| strfast/bytes | 23.498 | 2375992872 |
| strfast/char | 29.609 | 253499944 |
| strfast/rep | 38.342 | 20400000 |
| strfast/rep_sep | 19.554 | 12250000 |
| strfast/sub | 37.913 | 311999980 |

### JIT trace diagnostics (`-jv`, one run per file)

| File | Traces | Aborts |
| --- | ---: | ---: |
| strfast.lua | 13 | 0 |

### Abort reasons (`-jv`, one run per file)

No aborted trace recordings.

## Phase 27: table.concat Recorder Coverage (2026-12-11)

### Why the suite had a gap

`table.concat` is recorded by `recff_table_concat` in `src/lj_ffrecord.c`: it
narrows the optional start/end, gets the end from `IR_ALEN` when it is omitted,
formats a numeric separator with `lj_ir_tostr`, and lowers the join to
`IRCALL lj_buf_puttab` plus `IR_BUFSTR`. The only existing workload
(`string/concat`) passed a table of **strings** with **default** bounds and a
string separator, so three recorder branches were never timed or
trace-checked:

| Branch | Existing coverage | New coverage |
| --- | --- | --- |
| explicit `i`/`e` narrowed to int IR (no `IR_ALEN`) | none | `concat_bounds` |
| integer elements (`lj_strfmt_wint`) / double elements (`lj_strfmt_putfnum`) | strings only (copy path) | `concat_bounds` / `concat_num` |
| numeric separator lowered with `IR_TOSTR` | string separator only | `concat_sepnum` |
| empty window (`i > e`) | none | `concat_bounds` for `n <= 2` |

`lj_buf_puttab`'s element conversion is inside the C call, so none of this is
visible in a checksum that only uses strings; a regression to the string copy
path, a missing bounds guard or a dropped separator conversion would have
passed the suite silently.

### New workloads in `bench/lib/table.lua` and `bench/table.lua`

| Benchmark | Workload | Checksum | Closed form |
| --- | --- | ---: | --- |
| `table/concat_bounds` | 80 x 20000: integers joined with `","`, explicit window `2 .. n-1` | 8710800 | `rounds * (sum(digits(i), 2..n-1) + n-3)` |
| `table/concat_num` | 60 x 20000: `i + 0.5` doubles joined with `","`, default bounds | 8933580 | `rounds * (sum(digits(i) + 2, 1..n) + n-1)` |
| `table/concat_sepnum` | 80 x 20000: integers joined with numeric separator `r % 2` | 8711440 | `rounds * (sum(digits(i), 1..n) + n-1)` |

The three checksums are distinct even though two of them share a byte model:
`bounds` leaves out the first and last element (one digit less and two fewer
separators than `sepnum`), which is exactly the 240-byte difference
(`80 * 3`) between 8710800 and 8711440. The `concat_num` total is larger
because every element prints as `digits(i) + 2` bytes (`"1.5"`,
`"19999.5"`), which is pinned at `concat_num(1, 10) = 40` versus the
bare-integer 20. The rounds counts are 80/60/80 because the rounds loop itself
must cross the hot-loop threshold (56): an earlier 45-round `concat_num` was
never compiled and recorded no trace at all.

### `-jdump=i` evidence

The three record-time shapes are visible in the compiled loops:

```
concat_bounds   CONV 0017 int.num          ; n converted to int
                ADD  0020 -1               ; explicit end = n - 1
                CALLL lj_buf_puttab (hdr, tab, ",", +2, 0021)
concat_num      ALEN 0016 nil              ; default end
                CALLL lj_buf_puttab (hdr, tab, ",", +1, <ALEN>)
concat_sepnum   BAND 0003 +1               ; numeric separator r % 2
                TOSTR 0017 INT             ; IR_TOSTR on the separator
                ALEN 0016 nil
                CALLL lj_buf_puttab (hdr, tab, <TOSTR>, +1, <ALEN>)
```

`concat_bounds` contains no `ALEN` at all (both bounds are argument-derived),
while the other two read the array length. All three are followed by
`IR_BUFSTR`, so the allocation is inside the trace.

### Trace shape: 32 traces / 16 root loops / 0 aborts in 15/15 processes

Each driver records its array builder loop and its rounds loop as root loops,
plus one side trace, so the file moves from 23 traces / 10 root loops to
**32 traces / 16 root loops / 0 aborts**. The count was 32 (and 16 root loops)
in 15/15 fresh `-jv` processes, so the gate pins both exactly; a concat driver
that stopped being recorded would come in under, and a driver that started
needing an interpreted fallback would change the total.

### New coverage in `test/regression/tests/test_table.lua` (81 -> 129 assertions)

* Pinned values and edges: `concat_bounds(1, 10) = 15` (the full table would be
  20, which pins that both ends are excluded), an empty window for `n <= 2`,
  `concat_num(1, 1) = 3` for `"1.5"`, `concat_num(1, 10) = 40` rather than the
  bare-integer 20, and `concat_sepnum(1, 10) = 20`.
* A `rounds = 0..5` x `n = 0..40` grid for all three drivers against models
  built from a local `digits()` helper — the models never call `table.concat`.
* JIT/interpreter parity at **60 x 200** (not a small round count): 60 rounds
  is above the hot-loop threshold, so this really compares the compiled
  lowering against the interpreter instead of two interpreted calls. Expected
  41100 / 65460 / 41460.
* `assert_traced` for all three drivers.
* Dispatch assertions with a wrapper around `table.concat`: one call per round;
  `sep = ","` with `i = 2`, `e = n - 1` for `concat_bounds`; `sep = ","` with
  `i = nil`, `e = nil` for `concat_num`; and a **numeric** separator that
  alternates 1, 0, 1 for `concat_sepnum`. The last two catch rewrites whose
  checksum is identical.

Mutation checks (all reverted):

| Mutation | Caught by |
| --- | --- |
| `concat_bounds` end `n - 1` -> `n` | `concat_bounds(1, 2) = 0` (returns 1) and the grid |
| `concat_num` elements `i + 0.5` -> `i` | `concat_num(1, 10) = 40` (returns 20) |
| `concat_sepnum` separator `r % 2` -> `","` (same checksum) | "passes a numeric separator" (`number` -> `string`) |
| `concat_bounds` separator `","` -> `";"` (same checksum) | "passes a comma separator" |
| `concat_num` explicit `1, n` bounds (same checksum) | "uses the default start/end" |

### Gate changes

`test/regression/tests/test_bench_suite.lua` pins the three new checksums,
expects **ten** `table.lua` benchmarks, raises the trace ceiling from 30 to 36,
and moves the exact shape from "10 root loops / 23 traces" to "16 root loops /
32 traces" (242 -> 245 assertions). The trace growth is entirely the three new
build+concat root pairs plus one side trace each.

### Host note

This host's absolute numbers differ from the Phase 17 recording for the
pre-existing rows (`table/alloc_sum` 37.3 -> 20.8 ms, `table/hash_sum`
44.6 -> 36.8 ms, `table/new` 18.7 -> 10.4 ms, `table/new_var`
27.1 -> 19.7 ms), so the appended report is filtered to `table.lua` to avoid
rewriting the other 82 rows. Checksums and trace counts are host-independent
and are what the gate enforces. Medians over three filtered 5-sample reports:
`concat_bounds` 23.355/23.218/23.322 ms, `concat_num`
28.528/28.500/28.670 ms, `concat_sepnum` 23.342/23.275/23.341 ms.

### Verification

`./check.sh` passes: **34 regression files / 1915 assertions** (was 34 / 1864;
`test_table.lua` 81 -> 129, `test_bench_suite.lua` 242 -> 245), unit suite
101, external corpus 505/508 (3 known failures).

## Benchmark results (2026-12-11T01:16:51Z)

LuaJIT: `LuaJIT 2.1.1796951298 -- Copyright (C) 2005-2026 Mike Pall. https://luajit.org/`

Timed runs per benchmark: 5 (median).

| Benchmark | Median (ms) | Checksum |
| --- | ---: | ---: |
| table/alloc_sum | 20.802 | 2000040000000 |
| table/array_sum | 16.989 | 200010000000 |
| table/concat_bounds | 23.341 | 8710800 |
| table/concat_num | 28.455 | 8933580 |
| table/concat_sepnum | 23.356 | 8711440 |
| table/hash_sum | 36.778 | 800400000 |
| table/insert_remove | 26.777 | 360018000200000 |
| table/new | 10.430 | 200000010000000 |
| table/new_var | 19.697 | 180000300000 |
| table/reuse | 22.798 | 14403600000 |

### JIT trace diagnostics (`-jv`, one run per file)

| File | Traces | Aborts |
| --- | ---: | ---: |
| table.lua | 32 | 0 |

### Abort reasons (`-jv`, one run per file)

No aborted trace recordings.

## Phase 28: debug.getmetatable() Recorder Coverage (2026-12-11)

`src/lj_ffrecord.c` has a dedicated recorder for `debug.getmetatable`
(`recff_debug_getmetatable`) that the reflection family never reached: Phase 19
timed `type`/`getmetatable`/`setmetatable`, and even the buffer tests only used
`debug.getmetatable` *outside* a traced loop (to reach a protected buffer
metatable). The recorder is deliberately different from `getmetatable`:

* for a table it emits a raw `FLOAD ... tab.meta` plus a null guard; for a
  userdata a raw `FLOAD ... udata.meta` plus the same guard,
* it does **not** perform the `__metatable` protection lookup that
  `recff_getmetatable` records, so a protected metatable is returned as-is,
* for every other value kind the metatable is resolved from the global base
  metatable table at record time and becomes a GC constant (`basemt_obj`), so a
  string probe contributes the shared string metatable as a constant and a
  number probe contributes `nil` with no IR at all.

A regression there (e.g. routing `debug.getmetatable` through the protecting
`recff_getmetatable`, or dropping the record-time constant fold) changes the
result for a protected table from its real tag to the lock string, and stops
the call from disappearing from the trace — neither was observable anywhere in
the suite.

### Workload

New `M.dbgmt_sum(rounds, n)` in `bench/lib/refl.lua` (benchmark
`refl/debug_getmetatable`, 4 x 1000000 steps, checksum 21000000) walks a
four-kind probe in a flat loop:

| probe | recorder path | per-step add |
| --- | --- | ---: |
| table with `__metatable = "locked"` | `FLOAD tab.meta` (bypasses the lock) | 7 (tag) |
| `newproxy(true)` userdata with a tagged metatable | `FLOAD udata.meta` | 11 (tag) |
| string `"s"` | constant string metatable at record time | 2 (no tag) |
| number `42` | constant `nil` at record time | 1 |

One full cycle therefore adds `7+11+2+1 = 21`, and the checksum is exactly
`21 * rounds * n / 4` for multiples of four. A dispatch that respected
`__metatable` would add 2 instead of 7, and a lost userdata/string/number
branch changes the cycle sum, so the checksum pins all three recorder branches.

### `-jdump=i` evidence

The table and userdata branches keep the call lowered to a metatable field
load behind the fast-function identity guard, while the string/number branches
leave only the `.tag` read:

```
fun  EQ   debug.getmetatable      ; identity guard of the fast function
tab  FLOAD 0025 tab.meta          ; table branch: raw metatable load
int  HREFK ... "tag"
...
tab  FLOAD 0025 udata.meta        ; userdata branch (side trace)
int  HREFK ... "tag"
...
tab  FLOAD {string-mt} tab.meta   ; string branch: constant metatable, no call
p64  HREF  {string-mt} "tag"      ; nil slot guard -> +2
```

### Trace shape: 16 traces / 4 root loops / 0 aborts in 260 processes

The new driver records one root loop plus three side traces (table metatable
load, userdata metatable load, and the nil/tag branch split), exactly the shape
the standalone prototype recorded. `bench/refl.lua` moves from *12 traces / 3
root loops* to **16 traces / 4 root loops / 0 aborts**, stable in 260 fresh
`-jv` processes (60 + 200 in two samples), so the gate pins both counts
exactly; the file's trace ceiling rises 16 -> 20.

### New coverage in `test/regression/tests/test_refl.lua` (70 -> 92 assertions)

* Pinned values and edges: `dbgmt_sum(1,1) = 7` (the protected table adds its
  real tag, not the lock), `(1,2) = 18`, `(1,3) = 20`, `(1,4) = 21`,
  `(1,8) = 42`, `(2,6) = 63` (same total for a different grouping), and the
  zero-round / zero-step edges.
* A `rounds = 0..3` x `n = 0..40` grid against a model built from the
  documented cycle, with no `debug.getmetatable` call in the model (the
  partial-cycle tail `{7, 11, 2, 1}` is added explicitly).
* The protection contract: `getmetatable(prot)` returns the lock while
  `debug.getmetatable(prot)` returns the real metatable; numbers return `nil`;
  a string returns the shared string metatable; a userdata returns its own.
* JIT/interpreter parity at 4 x 1000 (21000) and `assert_traced`.
* A wrapper around the `debug.getmetatable` field that observes exactly one
  call per loop step and keeps the total (12 calls for 3 x 4), which catches the
  checksum-identical "inline the tag arithmetic" rewrite.

Mutation checks (all reverted): `debug.getmetatable` -> `getmetatable`
(caught by the 7-vs-2 pin and the grid), dropping the userdata tag (caught by
the `(1,2) = 18` pin), and replacing the loop body with a literal
`{7, 11, 1, 1}` tag table (same checksum, caught only by the wrapper count).
The gate was mutation-checked against a changed benchmark size (checksum) and a
dropped `b.run` (benchmark inventory).

### Gate hardening: the strfast trace count is 13 or 14, not always 13

While validating this change, `./check.sh` failed once on an unrelated
pre-existing flake: `strfast.lua` recorded 14 traces instead of the 13 pinned
by Phase 26. A 400-process capture found the extra trace: the `rep_sep`
driver's `k = 1` (no-seed) side path is sometimes recorded as one side trace
returning to its parent (`12/2 -> 12`, 13 traces total) and sometimes as a
self-looping side trace plus a nested one (`12/0 loop`, then `13/2 -> 12`, 14
traces). Both are the same compiled code; the split depends on how many
iterations the side trace records before it closes, and occurred in about
1/100-1/400 fresh processes (1/40 of full gate runs). The gate now accepts 13
or 14 traces and still pins the exact seven root loops, so a missing driver or
a new interpreted fallback still fails. Verified 40/40 clean gate runs after
the change (previously 1/40 failed); `refl.lua` stayed at exactly 16 traces in
260 runs.

### Gate changes

`test/regression/tests/test_bench_suite.lua` pins the `refl/debug_getmetatable`
checksum, expects **four** `refl.lua` benchmarks, raises the trace ceiling
16 -> 20, and moves the exact shape from "3 root loops / 12 traces" to "4 root
loops / 16 traces" (245 -> 246 assertions; the trace-count relaxation for
`strfast` keeps its assertion count unchanged).

### Host note

This host measures the pre-existing reflection rows differently from the Phase
19 host (`refl/type` 25.571 -> 31.8 ms, `refl/getmetatable`
17.438 -> 22.9-25.1 ms, `refl/setmetatable` 16.233 -> 19.6 ms), so the appended
report is filtered to `refl.lua` to avoid rewriting the other 90 rows. An
interleaved old/new A/B (5 x 3-sample filtered runs each, same filename) leaves
the existing rows unchanged within noise (`type` 31.901 -> 31.936 ms,
`setmetatable` 19.633 -> 19.649 ms, `getmetatable` 23.524 -> 24.450 ms with a
21.97-25.15 ms spread in both versions). The new row measures 21.317 / 21.336 /
21.637 ms over three 5-sample filtered reports. Checksums and trace counts are
host-independent and are what the gate enforces.

### Verification

`./check.sh` passes: **34 regression files / 1938 assertions** (was 34 / 1915;
`test_refl.lua` 70 -> 92, `test_bench_suite.lua` 245 -> 246), unit suite 101,
external corpus 505/508 (3 known failures).

## Benchmark results (2026-12-11T01:38:45Z)

LuaJIT: `LuaJIT 2.1.1796951919 -- Copyright (C) 2005-2026 Mike Pall. https://luajit.org/`

Timed runs per benchmark: 5 (median).

| Benchmark | Median (ms) | Checksum |
| --- | ---: | ---: |
| refl/debug_getmetatable | 21.396 | 21000000 |
| refl/getmetatable | 24.897 | 70000000 |
| refl/setmetatable | 19.630 | 72000042000000 |
| refl/type | 31.830 | 12000000 |

### JIT trace diagnostics (`-jv`, one run per file)

| File | Traces | Aborts |
| --- | ---: | ---: |
| refl.lua | 16 | 0 |

### Abort reasons (`-jv`, one run per file)

No aborted trace recordings.

## Phase 29: I/O Library Fast-Function Coverage (2026-12-11)

`src/lj_ffrecord.c` has a dedicated recorder for the I/O library, but no
benchmark family had ever called an I/O function inside a traced loop: the
buffer family writes to memory buffers (`string.buffer`), and every other
family either stays in the VM or calls library code the recorder handles
elsewhere. That left the two recorders in the "I/O library fast functions"
section untimed and trace-unchecked:

* `recff_io_write` lowers `fp:write(...)` (and `io.write(...)`) to one `fputc`
  call when the argument is a constant one-byte string and one `fwrite` call
  otherwise, with a result guard (`fputc != -1` / `fwrite == len`) whenever the
  caller uses the result,
* `recff_io_flush` lowers `fp:flush()` (and `io.flush()`) to one `fflush` call
  with an `== 0` result guard.

Both first load the FILE* from the I/O userdata (`IR_FLOAD udata.file`) behind
a udata type guard and a non-NULL pointer guard; any I/O error aborts recording
by design (the recorder does not encode the failure case). A recorder that lost
the one-byte `fputc` special case (the common `fp:write("\n")` shape), or that
silently fell back to an interpreted C call, was invisible in both the report
and the health gate.

### Workload

New `bench/io.lua` + `bench/lib/io.lua` write to one handle opened once per
process (`/dev/null`, with a `tmpfile` fallback): the workload measures the
recorder's call lowering, not the file system, and every write succeeds
deterministically.

| Benchmark | loop | checksum | model |
| --- | --- | ---: | --- |
| `io/write` | 8 x 400000 (one-byte + eight-byte write per step) | 28800000 | `9 * rounds * n` |
| `io/flush` | 12 x 600000 | 7200000 | `rounds * n` |

Every call's result is used (`if fp:write("x") then ...`), so the recorder's
result guards are part of the traces instead of being optimized away.

### `-jdump=i` evidence

The write trace contains both recorder branches plus their guards, and the
metatable method lookup the recorder guards as well:

```
u8   FLOAD  0004 udata.udtype
int  EQ     0006 +1                   ; udata is an I/O file
p64  HREFK  0010 "write" @1           ; metatable method lookup
fun  EQ     0012 io.method.write      ; identity guard
p64  FLOAD  0004 udata.file
p64  NE     0014 NULL                 ; live FILE* guard
int  CALLS  fputc (+120 0014)         ; one-byte branch
int  NE     0017 -1                   ; fputc result guard
int  CALLS  fwrite ([...] +1 +8 0014) ; eight-byte branch
int  EQ     0024 +8                   ; fwrite result guard
```

and the flush trace shows `HREFK "flush"` + `fun EQ io.method.flush` +
`CALLS fflush` + `int EQ +0`.

### Trace shape: 4 traces / 2 root loops / 0 aborts in 30 processes

Each driver records one root loop trace (the inner loop) plus one side trace
for its outer rounds loop, so `bench/io.lua` records **4 traces / 2 root loops
/ 0 aborts** in 30/30 fresh `-jv` processes; a separate 20-process scan
recorded no aborts either. The gate pins both counts exactly.

### New coverage in `test/regression/tests/test_io.lua` (36 assertions)

* Pinned values and the zero-round/zero-element edges for both drivers
  (`write_sum(1,1) = 9`, `(1,5) = 45`, `(2,3) = 54`; `flush_sum(1,1) = 1`,
  `(1,10) = 10`, `(3,2) = 6`).
* A `rounds = 0..3` x `n = 0..40` grid against the two arithmetic models, which
  never call an I/O function.
* The handle contract: `open_sink()` returns an open file (`io.type == "file"`,
  `"closed file"` after `close`), `file:write`/`file:flush` return `true`, and
  a tmpfile round trip proves two writes append exactly their bytes.
* JIT/interpreter parity at 4 x 1000 and `assert_traced` for both drivers.
* Dispatch assertions with a counting `open_sink()` proxy: 8 `write` calls for
  `write_sum(1,4)` with the exact `"x"` / `"abcdefgh"` alternation, and 4
  `flush` calls for `flush_sum(1,4)`; these catch the checksum-identical "drop
  the calls and add the constants" rewrite.

Mutation checks (all reverted): dropping the one-byte write (caught by the
`(1,1) = 9` pin), dropping the eight-byte write (grid), replacing both calls
with `acc = acc + 9` (same checksum, caught only by the proxy count), and
replacing the flush call with `acc = acc + 1` (same checksum, proxy count).
The gate was mutation-checked by disabling the JIT inside the flush driver
(root-loop count 2 -> 1 fails).

### Gate changes

`test/regression/tests/test_bench_suite.lua` expects **22** benchmark files,
pins both new checksums, expects two `io.lua` benchmarks with a trace ceiling of
8, and pins the exact "2 root loops / 4 traces" shape (246 -> 256 assertions).

### Host note

The appended report is filtered to `io.lua` to avoid rewriting the other rows;
this host measures the pre-existing families differently from the Phase 13-28
hosts. Checksums and trace counts are host-independent and are what the gate
enforces. Medians over three filtered 5-sample reports were `io/write`
24.968/25.953/27.056 ms and `io/flush` 23.918/23.680/23.559 ms.

### Verification

`./check.sh` passes: **35 regression files / 1984 assertions** (was 34 / 1938;
`test_io.lua` adds 36, `test_bench_suite.lua` 246 -> 256), unit suite 101,
external corpus 505/508 (3 known failures).

## Benchmark results (2026-12-11T01:49:21Z)

LuaJIT: `LuaJIT 2.1.1796953227 -- Copyright (C) 2005-2026 Mike Pall. https://luajit.org/`

Timed runs per benchmark: 5 (median).

| Benchmark | Median (ms) | Checksum |
| --- | ---: | ---: |
| io/flush | 23.744 | 7200000 |
| io/write | 25.938 | 28800000 |

### JIT trace diagnostics (`-jv`, one run per file)

| File | Traces | Aborts |
| --- | ---: | ---: |
| io.lua | 4 | 0 |

### Abort reasons (`-jv`, one run per file)

No aborted trace recordings.

## Phase 30: tostring() Metamethod and Primitive Branches (2026-12-11)

### Why the suite had a gap

`recff_tostring` has four branches and the conversion family only timed one of
them (`tostring(number)` -> `IR_TOSTR`). The other three were untimed and
trace-unchecked:

* a string argument is **passed through unchanged** (no IR at all, because the
  string base metatable's `__tostring` is deliberately ignored),
* `true`/`false`/`nil` are **folded to constant strings at record time**
  (`lj_strfmt_obj`),
* a table or userdata with a `__tostring` metamethod is **tailcalled** to it
  through `recff_metacall` -> `lj_record_tailcall`, then the metamethod body is
  recorded as its own trace.

The last point matters most: no other benchmark reaches `recff_metacall`. The
`oop` family exercises metamethod *dispatch* through `__index`/`__add` (index
and arithmetic recorders), and the reflection family exercises
`getmetatable`/`setmetatable`, but the "call the metamethod as a function"
path that `tostring(obj)`, `pairs(obj)` (Lua 5.2) and `ipairs(obj)` share was
never timed. A recorder that stopped passing the string through, lost the
primitive constant fold, or fell back to an interpreted C call for `__tostring`
was invisible to both the checksums and the health gate.

### Workload

New `M.tostring_kinds(rounds, n)` in `bench/lib/conv.lua` walks one flat loop
over `i = 1 .. n * rounds` and cycles a four-kind probe on `i % 4`:

| `i % 4 + 1` | value | `#tostring(v)` |
| ---: | --- | ---: |
| 1 | `"abc"` (string pass-through) | 3 |
| 2 | `true` (constant fold) | 4 |
| 3 | `nil` (constant fold) | 3 |
| 4 | probe table, `__tostring = function(self) return "v" .. self.v end` | 1 + digits(i) |

`probe_obj.v = i` is stored unconditionally each step, so the object branch
formats the current `i`. The probe table, metatable and values are exposed as
`M.probe_obj` / `M.probe_mt` / `M.probe_vals` so the regression test can replace
a value or the metamethod and prove the driver reads them. Benchmark
`conv/tostring_kinds` (12 x 40000 = 480000 steps) checksums **2012223**, which
the test also derives with an integer-only model (no `tostring` in the model).

### JIT trace shape

`bench/conv.lua` records **exactly 6 traces / 3 root loops / 3 side traces and
0 aborts**, identical in 20/20 fresh processes (and 30/30 for an isolated copy
of the probe); the new driver is trace 3 (`conv.lua:72 loop`) with side traces
at `conv.lua:75` for the branch paths. `-jdump=i` shows the lowerings: the
existing number drivers' `HREFK "tostring"` + `fun EQ tostring` + `TOSTR INT`,
and for the probe `HREFK "tostring"` + `fun EQ tostring` followed by
`HREFK "__tostring"` + `fun EQ <metamethod>` and the metamethod trace's
`TOSTR NUM` for `"v" .. self.v`. So the string pass-through and the primitive
folds really disappear from the trace while the `__tostring` call is still
recorded (as a tail call) rather than interpreted.

### Regression coverage

`test/regression/tests/test_conv.lua` grows from 35 to **63 assertions**:

* pinned edges and one-step/one-cycle values (`(1,1)=4`, `(1,2)=7`, `(1,3)=9`,
  `(1,4)=12`, `(1,8)=24`, `(2,6)=37`, zero-round/zero-step = 0),
* the direct conversion semantics the branches stand for (`tostring("abc")`
  returns the same string, `tostring(true)=="true"`, `tostring(nil)=="nil"`,
  `tostring(probe_obj)` calls `__tostring`),
* a `rounds = 0..3` x `n = 0..40` grid against `tostring_kinds_model`, built
  from `digit_count` with plain integer arithmetic,
* JIT/interpreter parity at 5 x 2000 and `assert_traced` for all three drivers,
* dispatch assertions: a wrapped global `tostring` observes exactly one call
  per loop step (4 for 4 steps) and keeps the result, a wrapped
  `probe_mt.__tostring` observes exactly one call per four-step cycle, and
  replacing `probe_vals[1]` with a two-byte word changes `(1,4)` from 12 to 11.

Mutation checks (all reverted): `__tostring` returning a constant `"v"` fails
the pinned step-3 value and the grid; the model's `true` term changed from 4 to
5 fails the grid; the gate was mutation-checked against a wrong checksum and a
dropped `b.run`.

### Gate changes

`test/regression/tests/test_bench_suite.lua` now expects three `conv.lua`
benchmarks, the new checksum, a trace ceiling of 10 (was 8), and pins the exact
"3 root loops / 6 traces" shape (256 -> 257 assertions), so a probe branch
that stopped being compiled or started needing an extra trace fails even when
the checksum still passes.

### Host note

The appended report is filtered to `conv.lua` to avoid rewriting the other
rows; this host measures the pre-existing `conv/tostring` and `conv/tonumber`
rows higher than the Phase 12 host (26.06 / 30.06 ms vs 18.7 / 20.4 ms).
Checksums and trace counts are host-independent and are what the gate enforces.
Three filtered 5-sample reports gave `conv/tostring_kinds`
16.478/16.548/16.456 ms.

### Verification

`./check.sh` passes: **35 regression files / 2013 assertions** (was 35 / 1984;
`test_conv.lua` 35 -> 63, `test_bench_suite.lua` 256 -> 257), unit suite 101,
external corpus 505/508 (3 known failures).

## Benchmark results (2026-12-11T01:56:20Z)

LuaJIT: `LuaJIT 2.1.1796953795 -- Copyright (C) 2005-2026 Mike Pall. https://luajit.org/`

Timed runs per benchmark: 5 (median).

| Benchmark | Median (ms) | Checksum |
| --- | ---: | ---: |
| conv/tonumber | 30.058 | 450001500000 |
| conv/tostring | 26.064 | 1688895 |
| conv/tostring_kinds | 16.483 | 2012223 |

### JIT trace diagnostics (`-jv`, one run per file)

| File | Traces | Aborts |
| --- | ---: | ---: |
| conv.lua | 6 | 0 |

### Abort reasons (`-jv`, one run per file)

No aborted trace recordings.

## Phase 31: FFI Library Memory Moves (ffi.copy / ffi.fill) (2026-12-11)

### Why the suite had a gap

The FFI family timed struct field access, `ffi.C.memcpy`, `ffi.cast`, `ffi.new`
and `ffi.string`, but never called the two `src/lj_crecord.c` library fast
functions that bulk memory code actually uses: `recff_ffi_copy` and
`recff_ffi_fill`. Both have two very different recordable shapes:

* a constant length within the recorder's 16-entry unroll limit
  (`CREC_COPY_MAXUNROLL`, `CREC_COPY_MAXLEN = 128`) is expanded into a fixed
  sequence of `IR_XLOAD`/`IR_XSTORE` moves inside the trace — 16 `u64` moves
  for 128 bytes, with no call at all,
* anything longer (or a non-constant length) falls back to one
  `IRCALL_memcpy`/`IRCALL_memset` plus an `IR_XBAR` alias barrier.

A lost fast path (a copy that always calls `memcpy`), a wrong unroll limit or a
missing alias barrier was invisible to both the checksums and the health gate.
`ffi.copy`'s implicit string length (`#s + 1`, so the NUL terminator is copied)
was untested as well, even though it is the documented way to copy a Lua string
into a C buffer.

### Workloads

Five new drivers in `bench/lib/ffi.lua`, each one flat loop (single `n`
argument, no rounds):

| Benchmark | Call per step | Recorded shape | Checksum |
| --- | --- | --- | ---: |
| `ffi/copy` | `ffi.copy(dst, src, 128)` | 16 u64 loads + 16 u64 stores (unroll limit) | 386562440 |
| `ffi/copy_str` | `ffi.copy(dst, "abcdefghij")` | implicit `#s + 1` = 11 bytes, 3 moves + `XBAR` | 461363675 |
| `ffi/copy_big` | `ffi.copy(dst, src, 4096)` | `memcpy` fallback + `XBAR` | 49330201 |
| `ffi/fill` | `ffi.fill(dst, 128, i % 253 + 1)` | 16 u64 stores of a byte-spread value | 571492261 |
| `ffi/fill_big` | `ffi.fill(dst, 4096, i % 253 + 1)` | `memset` fallback + `XBAR` | 50799146 |

Sizes: `copy_unroll` 5,000,000 steps, `copy_str` 5,000,000, `copy_big` 400,000,
`fill_unroll` 4,500,000, `fill_big` 400,000. Every checksum is a plain byte sum
over the copied/filled pattern and is recomputed by an integer-only model in
the regression test (no ffi call in any model).

`ffi/copy_str` poisons its destination with 255 before the loop, so the zero
the copy writes at index 10 (the copied NUL) is observable: a copy that wrote
only `#s` bytes would leave 255 there and raise the checksum by 255 every 11
steps. `ffi/copy_big` and `ffi/fill_big` read their last byte back, so a
memset/memcpy with a wrong length cannot silently pass.

### JIT trace shape

`bench/ffi.lua` records **exactly 21 traces / 16 root loops / 5 side traces and
0 aborts in 25/25** fresh processes. The five new drivers add seven root
traces and no side traces: the two buffer builders (`ffi.lua:128`,
`ffi.lua:158`), the three copy loops (`ffi.lua:130`, `146`, `160`) and the two
fill loops (`ffi.lua:173`, `185`). The pre-existing shape (9 root loops /
14 traces) is unchanged.

`-jdump=i` confirms the lowerings and both branches of each function:

* `ffi.lua:130` — 16 `u64 XLOAD` + 16 `u64 XSTORE` for the 128-byte copy, no
  call,
* `ffi.lua:146` — three loads from the *constant string address*
  (`u64 XLOAD [0x...258]`, `u16 XLOAD [0x...260]`, `u8 XLOAD [0x...262]`, 11
  bytes in all) followed by the matching stores and `nil XBAR`, i.e. the NUL is
  part of the copied range,
* `ffi.lua:160` — `p64 CALLS memcpy (dst src +4096)` + `nil XBAR`,
* `ffi.lua:173` — 16 `u64 XSTORE` of `int CONV ... int.u8` fed through
  `u64 MUL +72340172838076673` (0x0101010101010101), no call,
* `ffi.lua:185` — `p64 CALLS memset (dst fill +4096)` + `nil XBAR`.

### Medians

Three filtered 5-sample reports on this host:

| Benchmark | Report 1 | Report 2 | Report 3 |
| --- | ---: | ---: | ---: |
| `ffi/copy` | 18.693 | 18.844 | 18.676 |
| `ffi/copy_str` | 18.688 | 18.706 | 18.653 |
| `ffi/copy_big` | 16.561 | 16.605 | 16.763 |
| `ffi/fill` | 20.079 | 20.255 | 20.060 |
| `ffi/fill_big` | 16.882 | 17.025 | 16.819 |

The pre-existing rows did not move (`alloc` 22.38-22.54, `cast` 19.10-19.12,
`memcpy` 20.24-20.27, `string` 18.72-19.39, `struct_sum` 16.96-17.08 ms).

### Regression coverage

`test/regression/tests/test_ffi.lua` grows from 62 to **132 assertions**:

* pinned values and edges for all five drivers (`copy_unroll(1,1) = 66`,
  `(26) = 2015`, `(128) = 9896`; `copy_str(10) = 918` — the NUL step adds 0 —
  `(11) = 1015`, `(22) = 2030`; `copy_big(251) = 31375`, `(4096) = 505160`;
  `fill_unroll(252) = 32130`, `(253) = 32131`; `fill_big(4096) = 515320`, and
  `n = 0` = 0 for all five),
* a `n = 0..40` grid against independent arithmetic models, plus direct checks
  past each cycle (128-/4096-byte copies, 253-step fills),
* the byte-level contract: `ffi.copy(buf, "ab")` writes `a`, `b` and the NUL
  and stops there (poisoned destination), an explicit length copies exactly
  that many bytes, a zero length copies nothing, `ffi.fill` writes exactly the
  requested bytes, defaults the fill byte to zero and treats length 0 as a
  no-op, and a 4096-byte fill really reaches its last byte,
* JIT/interpreter parity at 5000/20000/500/5000/500 steps and `assert_traced`
  for all five drivers,
* counting `ffi.copy`/`ffi.fill` wrappers that keep the result and observe one
  call per step, which catches the checksum-identical rewrite that replaces the
  call with plain loads/stores.

Mutation checks (all reverted): shortening the string literal to
`"abcdefghi"` fails the pinned 918 and the grid; `i % 253` instead of
`i % 253 + 1` in `fill_big` fails its pinned step value; the source pattern
`65 + k % 26` -> `66 + k % 26` fails the pinned `copy_unroll` values; the gate
was mutation-checked against a wrong checksum and against a dropped `b.run`.

### Gate changes

`test/regression/tests/test_bench_suite.lua` now expects ten `ffi.lua`
benchmarks, the five new checksums, a trace ceiling of 28 (was 18) and the
exact "16 root loops / 21 traces" shape (257 -> 262 assertions), so a driver
whose `ffi.copy`/`ffi.fill` lowered to an interpreted C call, or that stopped
being compiled, fails even when the checksum still passes. The benchmark file
count is unchanged (22 files; the new benchmarks live in `bench/ffi.lua`).

### Remaining gap

`ffi.fill`'s *memset* fallback is covered (`ffi/fill_big`), as is `ffi.copy`'s
memcpy fallback (`ffi/copy_big`). The other `src/lj_crecord.c` library
recorders (`ffi.sizeof`/`ffi.offsetof`, which fold to constants at record time,
`ffi.istype`/`ffi.abi`, `ffi.typeof`, `ffi.gc`, `ffi.errno`) are still untimed
and are a candidate for a later phase.

### Verification

`./check.sh` passes: **35 regression files / 2088 assertions** (was 35 / 2013;
`test_ffi.lua` 62 -> 132, `test_bench_suite.lua` 257 -> 262), unit suite 101,
external corpus 505/508 (3 known failures).

## Benchmark results (2026-12-11T02:09:01Z)

LuaJIT: `LuaJIT 2.1.1796954237 -- Copyright (C) 2005-2026 Mike Pall. https://luajit.org/`

Timed runs per benchmark: 5 (median).

| Benchmark | Median (ms) | Checksum |
| --- | ---: | ---: |
| ffi/alloc | 22.378 | 2400024000000 |
| ffi/cast | 19.149 | 2000980000000 |
| ffi/copy | 18.713 | 386562440 |
| ffi/copy_big | 16.727 | 49330201 |
| ffi/copy_str | 18.654 | 461363675 |
| ffi/fill | 20.076 | 571492261 |
| ffi/fill_big | 16.836 | 50799146 |
| ffi/memcpy | 20.226 | 120 |
| ffi/string | 18.742 | 335750000 |
| ffi/struct_sum | 16.936 | 1200000000000 |

### JIT trace diagnostics (`-jv`, one run per file)

| File | Traces | Aborts |
| --- | ---: | ---: |
| ffi.lua | 21 | 0 |

### Abort reasons (`-jv`, one run per file)

No aborted trace recordings.

## Phase 32: FFI Reflection & Constant-Fold Recorders (2026-12-11)

The FFI family timed struct access, `ffi.C` calls, `ffi.cast`/`ffi.new`/
`ffi.string` and the `ffi.copy`/`ffi.fill` memory moves, so the remaining
`src/lj_crecord.c` library recorders — `ffi.sizeof`/`ffi.alignof`/
`ffi.offsetof` (`recff_ffi_xof`, `LJ_POST_FIXCONST`), `ffi.istype`/`ffi.abi`
(`LJ_POST_FIXBOOL`) and `ffi.typeof` (`IR_CNEWI` ctype cdata) — were untimed
and trace-unchecked. Those are the calls reflection/serialization code makes
in a loop, and each has a distinct shape: a complete record-time constant fold
with no IR for the arguments, a boolean fold behind an `EQ` guard on the
string argument, and a runtime ctype cdata that another recorder consumes.

**Added** (in `bench/lib/ffi.lua`, used by `bench/ffi.lua`):

* `M.xof_sum(rounds, n)` — `ffi.sizeof("bench_pair") + ffi.alignof("bench_pair")
  + ffi.offsetof("bench_pair", "y") + ffi.sizeof("bench_point")` per step. The
  struct layout is pinned in the test (size 8, alignment 4, offset 4, point 16),
  so one step adds 32; `ffi/xof` is 300 x 20000 and checksums **192000000**.
* `M.kind_sum(rounds, n)` — `ffi.istype("bench_pair", pair)` (true),
  `ffi.istype("bench_pair", {})` (false), `ffi.abi("bogus")` (false) and
  `ffi.sizeof(ffi.typeof(pair))` (8) per step, i.e. 9 per step; `ffi/typeof`
  is 300 x 20000 and checksums **54000000**. The two probes are exposed as
  `M.kind_pair`/`M.kind_tab`, so the test can prove the drivers read them.

`-jdump=i` confirms the recorders rather than an interpreted call:
`HREFK "sizeof"`/`fun EQ ffi.sizeof`, `HREFK "alignof"`/`fun EQ
ffi.alignof` and `HREFK "offsetof"`/`fun EQ ffi.offsetof` for `xof_sum`;
`HREFK "istype"`/`fun EQ ffi.istype` (twice), `HREFK "abi"`/`fun EQ
ffi.abi`, and `HREFK "typeof"`/`fun EQ ffi.typeof` + `fun EQ ffi.sizeof` for
`kind_sum`. The `ffi.typeof` `IR_CNEWI` is consumed by the `ffi.sizeof` fold,
so it is dead-code-eliminated from the final IR — the recorder still ran and
the two function guards prove it.

`-jv` records **exactly 25 traces / 18 root loops / 7 side traces and 0
unretried aborts in 25/25** fresh processes (the two new drivers are one root
inner loop plus one side trace each for their outer rounds loop). The gate now
pins 18 root loops and the exact 25-trace total for `ffi.lua` (was 16 / 21),
so a recorder that fell back to an interpreted C call changes a count even when
the constant checksum still passes.

**Regression coverage** (`test/regression/tests/test_ffi.lua`, 132 -> 174
assertions): pinned struct-layout values and small/zero-edge results
(`xof_sum(1,1) = 32`, `(3,7) = 672`; `kind_sum(1,1) = 9`, `(3,7) = 189`), a
`rounds = 0..3` x `n = 0..40` grid against plain-arithmetic models that never
call the functions, direct semantics (`istype` true/false for matching cdata,
plain table and another cdata type; `ffi.abi("bogus")` false; typeof size 8),
probe-mutation assertions (a point cdata gives 16, a matching cdata in the
second slot gives 10), JIT/interpreter parity at 100 x 400 and `assert_traced`
for both drivers, and counting `ffi.sizeof`/`ffi.alignof`/`ffi.offsetof`/
`ffi.istype`/`ffi.abi`/`ffi.typeof` wrappers that keep the result and observe
the per-step call counts (2/1/1 and 2/1/1), catching the checksum-identical
"replace the call with a literal" rewrite. Mutation-checked: swapping
`offsetof(..., "y")` for `"x"` fails the pinned 32/672 values, and replacing
`ffi.abi("bogus")` with `false` (same checksum) fails the wrapper count 3 -> 0.

**Documented gaps**: `ffi.errno` is not benchmarked — its value is
process-wide state (a deterministic checksum cannot assume 0 after unrelated
libc calls), and the argument form (`ffi.errno(0)`) is an intentional
`NYICALL` abort (`recff_ffi_errno`). `ffi.gc` is not benchmarked either: its
recorder attaches a finalizer through `lj_cdata_setfin` with a snapshot, and
the finalizers themselves run during GC, which aborts an in-progress recording
(by design); a deterministic loop would need a fresh allocation per step for no
additional recorder coverage. `ffi.metatype` (defines a ctype metatable) and
`ffi.typeinfo` (returns a type-info table) are likewise left out because the
former is setup code, not a loop primitive.

Medians over three filtered 5-sample reports (this host): `ffi/xof`
22.394-22.404 ms, `ffi/typeof` 22.377-22.386 ms; the ten pre-existing rows are
unchanged within noise.

### Verification

`./check.sh` passes: **35 regression files / 2132 assertions** (was 35 / 2088;
`test_ffi.lua` 132 -> 174, `test_bench_suite.lua` 262 -> 264), unit suite 101,
external corpus 505/508 (3 known failures).

## Benchmark results (2026-12-11T02:14:59Z)

LuaJIT: `LuaJIT 2.1.1796954237 -- Copyright (C) 2005-2026 Mike Pall. https://luajit.org/`

Timed runs per benchmark: 5 (median).

| Benchmark | Median (ms) | Checksum |
| --- | ---: | ---: |
| ffi/alloc | 22.406 | 2400024000000 |
| ffi/cast | 19.158 | 2000980000000 |
| ffi/copy | 18.675 | 386562440 |
| ffi/copy_big | 16.677 | 49330201 |
| ffi/copy_str | 18.704 | 461363675 |
| ffi/fill | 20.158 | 571492261 |
| ffi/fill_big | 16.257 | 50799146 |
| ffi/memcpy | 20.566 | 120 |
| ffi/string | 19.564 | 335750000 |
| ffi/struct_sum | 16.985 | 1200000000000 |
| ffi/typeof | 22.383 | 54000000 |
| ffi/xof | 22.391 | 192000000 |

### JIT trace diagnostics (`-jv`, one run per file)

| File | Traces | Aborts |
| --- | ---: | ---: |
| ffi.lua | 25 | 0 |

### Abort reasons (`-jv`, one run per file)

No aborted trace recordings.

## Phase 33: 64-bit bit.* Library Coverage (2026-12-11)

The 32-bit `bit` family (`bench/lib/bit.lua`) passes plain numbers to the bit
functions, which take the scalar `IR_BAND`/`IR_BSHL`/... fast functions in
`src/lj_ffrecord.c`. An integer or `uint64` **cdata** argument instead takes the
separate "64 bit bit.* library functions" section of `src/lj_crecord.c`:
`recff_bit64_nary` (band/bor/bxor with a type-rank promotion to uint64),
`recff_bit64_unary` (bnot/bswap), `recff_bit64_shift` (lshift/rshift/arshift/
rol/ror, including a cdata shift amount), `recff_bit64_tobit` and
`recff_bit64_tohex`. Those paths were untimed and trace-unchecked.

The workload (`bench/lib/bit64.lua` + `bench/bit64.lua`) builds every operand
as `bor(lshift(bor(i, 0LL), 32), i)`, so the high word and the low word are
both `i`. That makes each observed value a closed form of `i` while every
sampled digit reads the **high** word: a recorder that silently narrowed to 32
bits would zero those terms and change the checksums.

* `bit64/mix` (5 x 1,000,000) — `band`/`bor`/`bxor`/`bnot`/`bswap`/`tobit` and
  the uint64 promotion. Per step `3i + (i & 0xffff) + 0xff - (i & 0x0f) +
  ((i >> 8) & 0xff)`; checksum 37665272586475.
* `bit64/shift` (5 x 1,000,000) — `rshift`, sign-extending `arshift`,
  `rol`/`ror` across the half-word boundary, a cdata shift amount and a
  non-constant amount masked to six bits. Per step `i + -(i+1) + 16i + i + i +
  (2i >> (i % 64))`; checksum 225781289535667.
* `bit64/tohex` (2 x 40,000) — the default 16-digit width, an explicit width of
  8 (`& 0xffffffff`), a negative width of 4 (uppercase) and a *cdata* width of
  4. Four lengths (32 bytes) plus six sampled hex digits per step; checksum
  31621301.

This lane was left half-wired by the checkpoint commit: the workloads and
`test/regression/tests/test_bit64.lua` were committed, but `bench/bit64.lua`
still pinned two stale draft checksums (`mix` 37664636827360, `tohex`
22156836) and the health gate did not know the file existed, so `./check.sh`
failed at its first assertion (23 `bench/*.lua` files vs an expected 22).
Finishing it meant correcting the two pins to the values the workload really
returns, resizing `bit64/shift` from 4 to 5 rounds (12.5 -> 15.5 ms, into the
suite's 15-30 ms band; checksum 144500031632188 -> 225781289535667), and wiring
`bit64.lua` into `test/regression/tests/test_bench_suite.lua`: file inventory
22 -> 23, `benchmarks = 3`, trace ceiling 8, and the exact "3 root loops /
3 traces" shape.

`test_bit64.lua` (52 assertions) already agreed with the real values and is
unchanged: pinned edges, a `rounds x n` 0..3 x 0..40 grid against models built
from plain integer arithmetic (no `bit` call in a model), sensitivity
assertions (a 32-bit-only lowering loses `3i + (i & 0xffff) + ((i >> 8) &
0xff)`; a five-bit shift mask gives 639 instead of 575 at `i = 32`), direct
cdata semantics, and JIT/interpreter parity plus `assert_traced` for all three
drivers.

`-jdump=i` confirms the 64-bit lowering is inside the traces: `i64 CONV int`,
`i64 BSHL +32`, `i64/u64 BOR/BAND/BNOT/BSWAP`, `i64 BSHR +32`, `+40` and `+48`,
`i64/u64 BAND +4294967295`/`+65535` for the `tohex` widths, `i64 CONV int.i64`
for `bit.tobit`, and `CALLL lj_strfmt_putfxint` + `BUFSTR`/`STRREF` for the four
hex forms.

`-jv` records **exactly 3 traces / 3 root loop traces / 0 aborts in 6/6** fresh
processes: each driver is a single flat loop with no side traces, so a cdata
fast function that fell back to an interpreted call, or a lowering that started
needing a side trace, changes one of the two pinned counts.

Medians over three filtered 5-sample reports (this host): `bit64/mix`
15.592/15.600/15.691 ms, `bit64/shift` 15.571/15.672/15.757 ms, `bit64/tohex`
24.737/24.803/24.952 ms.

### Verification

`./check.sh` passes: **36 regression files / 2215 assertions**, unit suite 101,
external corpus 505/508 (3 known failures). `test_bench_suite.lua` 264 -> 276
assertions; `test_bit64.lua` unchanged at 52.

## Phase 34: getfenv() Thread-Environment Recorder (2026-12-11)

`recff_getfenv` is the last base-library fast function that can be recorded
deterministically but was untimed. It supports exactly one argument form,
`getfenv(0)`, which it lowers to a thread reference plus the environment field
load (`thr LREF` + `tab FLOAD thread.env`), so reading a field through
`getfenv(0)` compiles like a global read: `FLOAD tab.hmask`/`tab.node`, the
guarded `HREFK "refl_env_marker"`, `HLOAD`, and no CALL. `getfenv(1)`,
`getfenv(f)` and a non-constant argument are `recff_nyiu` (NYI) and abort
recording; `setfenv` has no recorder entry at all. Neither is benchmarked.

The new driver `M.getfenv_sum` in `bench/lib/refl.lua` reads one numeric field
of the thread environment (installed in the globals table at module load and
exposed as `M.env_marker = 5`) and adds the step counter, so a full run is
`rounds * (n * 5 + n * (n + 1) / 2)`. Benchmark `refl/getfenv` (20 x 1,000,000)
checksums 10000110000000, an exact integer below 2^53.

The checksum alone cannot tell `getfenv(0).x` from a plain `_G.x` read, so the
regression test pins the call as well:

* `test/regression/tests/test_refl.lua` grew from 92 to 111 assertions. New:
  pinned values and edges (`getfenv_sum(1,1) = 6`, `(1,2) = 13`, `(1,10) =
  105`, `(3,4) = 90`), a `rounds x n` 0..3 x 0..40 grid against a model that
  never calls `getfenv`, the semantic contract (`getfenv(0)` is the caller's
  environment at top level and carries the installed field), JIT/interpreter
  parity at 4 x 1000 plus `assert_traced`, a wrapped-global assertion that
  observes one call per step with the thread argument exactly 0 (catching both
  the direct-global-read rewrite and an accidental `getfenv(1)`), and an
  environment mutation (field 5 -> 9 makes `getfenv_sum(1, 4)` 46 instead of
  30) that is restored afterwards.
* `test/regression/tests/test_bench_suite.lua` now expects five `refl.lua`
  benchmarks, the new checksum, 5 root loop traces and the exact 18-trace
  total (was 4 / 16); the per-file ceiling stays 20.

`-jv` records **exactly 18 traces / 5 root loop traces / 13 side traces /
0 aborts in 10/10** fresh processes. The new driver is one root loop plus one
side trace for its outer rounds loop; the other 12 side traces belong to the
existing `type` and `debug.getmetatable` probes.

The filtered 5-sample medians (this host): `refl/getfenv` 20.681-20.936 ms;
the four pre-existing reflection rows are unchanged within noise (`type`
28.014-28.347, `getmetatable` 17.842-20.182, `setmetatable` 12.433-12.606,
`debug.getmetatable` 20.295-20.557 ms).

### Verification

`./check.sh` passes: **36 regression files / 2215 assertions**, unit suite 101,
external corpus 505/508 (3 known failures).

## Benchmark results (2026-12-11T02:39:57Z)

LuaJIT: `LuaJIT 2.1.1796956120 -- Copyright (C) 2005-2026 Mike Pall. https://luajit.org/`

Timed runs per benchmark: 5 (median).

| Benchmark | Median (ms) | Checksum |
| --- | ---: | ---: |
| bit64/mix | 15.592 | 37665272586475 |
| bit64/shift | 15.672 | 225781289535667 |
| bit64/tohex | 24.803 | 31621301 |
| refl/debug_getmetatable | 20.339 | 21000000 |
| refl/getfenv | 20.681 | 10000110000000 |
| refl/getmetatable | 17.842 | 70000000 |
| refl/setmetatable | 12.433 | 72000042000000 |
| refl/type | 28.014 | 12000000 |

### JIT trace diagnostics (`-jv`, one run per file)

| File | Traces | Aborts |
| --- | ---: | ---: |
| bit64.lua | 3 | 0 |
| refl.lua | 18 | 0 |

### Abort reasons (`-jv`, one run per file)

No aborted trace recordings.

## Phase 35: 64-bit cdata Arithmetic & tonumber(cdata) Coverage (2026-12-11)

The suite timed the 64-bit `bit.*` fast functions on cdata operands
(bench/lib/bit64.lua) and pointer arithmetic through a cast (bench/lib/ffi.lua,
`ffi.string(buf + i % 16, 16)`), but never *numeric* arithmetic on an int64
cdata value and never `tonumber(cdata)`. That leaves two recorders in
`src/lj_crecord.c` untimed: `recff_cdata_arith` -> `crec_arith_int64` (i64
add/sub/mul, div/mod and the comparison guard, each producing an `i64 CNEWI`
cdata result) and `lj_crecord_tonumber` (a num `CONV ... i64` inside the trace
instead of an interpreted C call).

The new `bench/cdata.lua` + `bench/lib/cdata.lua` (24th benchmark file) adds:

* `cdata/arith` (1600 x 20,000): `a = I(r)`, `b = I(i)`, `c = a*b + b - a`,
  accumulate `c` when `c > I(0)` (always true, so the comparison guard never
  side-exits). Step `(r, i)` contributes `r*(i-1) + i`, so with
  `S = n(n+1)/2` and `T = rounds(rounds+1)/2` the total is
  `S*(T + rounds) - n*T` = **256467208000000**;
* `cdata/divmod` (600 x 10,000): `v = I(i*1000003 + r)`, `d = I(1000 + r)`,
  accumulate `v/d + v%d` (C integer division, exact for these positives);
  checksum **23497125644211**, recomputed by a model that uses `math.floor`;
* `cdata/tonumber` (160 x 20,000): `tonumber(a * I(i) + I(r))`, accumulated
  modulo a prime (`M.tonumber_mod = 1000000007`) so the checksum stays an exact
  integer below 2^53 while the loop still runs for ~22 ms; checksum
  **38388128**. Without the modulus the sum would be far past 2^53, and the
  test pins both the reduced value and the unreduced one.

`-jdump=i` shows the real lowerings inside the traces: `i64 CONV int`,
`i64 MUL`/`ADD`/`SUB`, `i64 GT +0`, one `cdt CNEWI +11` per intermediate and
an `i64 PHI` for the loop-carried accumulator (arith); `i64 FLOAD
cdata.int64` plus `i64 DIV`/`MOD` (divmod); and `i64 CONV int` -> `i64 MUL` ->
`i64 ADD` -> `num CONV ... i64` after the `fun EQ tonumber` guard (tonumber).
None of these paths had any coverage before: the bit64 checksums only see bit
operations and the ffi checksums only see memory.

`-jv` records **exactly 6 traces / 3 root loop traces / 3 side traces and
0 aborts in 25/25** fresh processes (one root per driver plus one side trace
for its outer rounds loop), so no allowlist entry was needed.

New coverage in `test/regression/tests/test_cdata.lua` (56 assertions): pinned
values and zero edges for all three drivers, a 0..3 x 0..40 grid against models
built from plain Lua numbers (no cdata and no ffi), the raw-type contract
(`ffi.istype("int64_t", M.arith_raw(...))` and `M.divmod_raw(...)`, which is
what catches the checksum-identical plain-number rewrite of `arith_raw`), the
C division semantics (`7 / -2 == -3`, `7 % -2 == 1`, and the 2^32/2, 2^40%7
pins that a 32-bit narrowing would fail), a wrapped global `tonumber` that
observes one call per step (catching a direct `i * 1000003 + r` rewrite that
keeps the checksum), JIT/interpreter parity at 4 x 2000 / 4 x 500 / 4 x 2000,
and `assert_traced` for all three drivers. Mutation-checked: dropping the
`-a` term (670 -> 770), replacing the `%` with a no-op (50015215 ->
5050015250), `I(r)` -> `I(1)` (670 -> 400), and a plain-number accumulator
that keeps the arith checksum at 670 and is caught only by the
`ffi.istype("int64_t", ...)` assertion.

`test/regression/tests/test_bench_suite.lua` now expects 24 benchmark files
with three `cdata.lua` benchmarks, the three new checksums, a trace ceiling of
8 and the exact "3 root loops / 6 traces" shape.

### Verification

`./check.sh` passes: **37 regression files / 2282 assertions**, unit suite 101,
external corpus 505/508 (3 known failures).

## Benchmark results (2026-12-11T02:48:34Z)

LuaJIT: `LuaJIT 2.1.1796956856 -- Copyright (C) 2005-2026 Mike Pall. https://luajit.org/`

Timed runs per benchmark: 5 (median).

| Benchmark | Median (ms) | Checksum |
| --- | ---: | ---: |
| cdata/arith | 18.466 | 256467208000000 |
| cdata/divmod | 22.953 | 23497125644211 |
| cdata/tonumber | 21.835 | 38388128 |

### JIT trace diagnostics (`-jv`, one run per file)

| File | Traces | Aborts |
| --- | ---: | ---: |
| cdata.lua | 6 | 0 |

### Abort reasons (`-jv`, one run per file)

No aborted trace recordings.

## Upstream comparison (2026-12-11)

Phase 36 asks for a measurement of this tree against upstream LuaJIT. The
honest starting point is that `src/` has **not been modified**: it is
byte-identical to the vendored upstream `LuaJIT/LuaJIT` `b82d612`, which was
still upstream HEAD when this comparison was run. The only difference after a
build is the generated version stamp, which is derived from the checkout:

```sh
git clone --depth 50 https://github.com/LuaJIT/LuaJIT.git /tmp/opencode/upstream-luajit
(cd /tmp/opencode/upstream-luajit && make -j"$(nproc)")
diff -r --exclude='*.o' --exclude='*.a' --exclude='*.so' \
  --exclude=luajit --exclude=minilua --exclude=buildvm --exclude=jit \
  --exclude=host --exclude=buildvm_arch.h \
  /tmp/opencode/upstream-luajit/src src
# only src/luajit.h and src/luajit_relver.txt differ (version stamp)
```

So the expected difference is zero. The point of this section is to measure
that instead of asserting it, and to establish the suite's noise floor so the
`SHOWCASE.md` claim is not read off a single noisy sample.

Binaries: this tree `LuaJIT 2.1.1796958445`, upstream clone
`LuaJIT 2.1.1795877850`; both built on this host with the default
`make -j$(nproc)` (gcc 15.2.0, x86_64 Linux).

### Method

- `bench/run_bench.sh` (the same harness behind every other report here), full
  suite, `RUNS=5` per benchmark, run **interleaved**: ours, upstream, ours,
  upstream, ours, upstream — so host drift hits both builds.
- Per benchmark: median of the 3 reported medians per build (15 timed runs
  each); delta = `(ours - upstream) / upstream`; "spread" is each build's own
  max-min across its 3 medians (the noise estimate for one report set).
- Enabling this needed one harness fix: `-jv` loads `jit/*.lua` from `src/jit`,
  and that `vmdef.lua` is generated per build and *asserts its interpreter's
  version*, so pointing `LUAJIT=` at another build failed with "LuaJIT
  core/library version mismatch". `bench/run_bench.sh` now takes the module
  path from the binary's own directory (falling back to this tree's `src/` for
  a bare command or a binary without a sibling `jit/`), pinned by two new
  assertions in `test_bench_harness.lua`.

### Result

- All **103 benchmarks produced the same checksum** on both builds.
- Geometric mean of ours/upstream: **0.9999 (-0.01%)**.
- Median |delta|: **0.10%**; 97/103 within ±1%, 100/103 within ±2%.
- The only three benchmarks past ±2% — `ffi/fill_big` (-5.5%), `ffi/string`
  (+3.6%), `algorithms/matmul` (+2.5%) — were read as noise, because the
  suite's own run-to-run spread exceeded them. The path-controlled section
  below corrects this: `ffi/fill_big` was an invocation-layout artifact
  (identical binary bytes moved to another path reproduce the whole delta),
  and the other two do not reproduce at equal-length paths.
- `-jv` trace counts are identical for all 24 benchmark files (re-verified,
  see the path-controlled section below). The only event difference is one
  already-documented *retried* `error thrown or hook called during recording`
  abort in `buffer.lua` (asynchronous GC finalizer, Phase 25), which the health
  gate intentionally ignores; there were no structural aborts in either build.

Conclusion: this tree performs identically to upstream `b82d612` within this
suite's noise, exactly as the untouched `src/` implies. Any honest showcase has
to say that: the work in this repository is the benchmark, regression and
harness infrastructure, not a faster VM.

### Per-benchmark medians

Raw data behind the summary above; `Ours`/`Upstream` are medians of three
`RUNS=5` reports, `spread` is that build's own max-min over the three.

| Benchmark | Ours (ms) | Upstream (ms) | Delta | Ours spread | Upstream spread | Checksum |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| algorithms/comparator_sort | 22.388 | 22.329 | +0.3% | 1.7% | 0.1% | 963484782 |
| algorithms/fib | 41.155 | 41.216 | -0.1% | 0.1% | 0.3% | 25000000 |
| algorithms/matmul | 17.687 | 17.250 | +2.5% | 3.2% | 3.0% | 5212 |
| algorithms/quicksort | 19.768 | 20.072 | -1.5% | 0.1% | 1.1% | 106426113807872 |
| algorithms/search | 27.828 | 27.838 | -0.0% | 0.1% | 0.0% | 59994 |
| algorithms/sieve | 35.087 | 35.084 | +0.0% | 8.5% | 4.2% | 216816 |
| bit/hex | 30.236 | 30.204 | +0.1% | 0.5% | 0.1% | 54308910816 |
| bit/mix | 32.984 | 32.963 | +0.1% | 0.4% | 0.4% | 343364547264 |
| bit/shift | 29.531 | 29.540 | -0.0% | 0.1% | 0.0% | 126242226395 |
| bit64/mix | 31.642 | 31.649 | -0.0% | 0.0% | 0.1% | 37665272586475 |
| bit64/shift | 31.637 | 31.650 | -0.0% | 0.1% | 0.1% | 225781289535667 |
| bit64/tohex | 32.703 | 32.662 | +0.1% | 0.3% | 0.4% | 31621301 |
| buffer/codec | 30.830 | 30.895 | -0.2% | 0.6% | 0.7% | 2565920000 |
| buffer/encbuf | 25.067 | 25.003 | +0.3% | 2.1% | 0.9% | 5002000000 |
| buffer/get | 36.596 | 36.541 | +0.2% | 1.9% | 5.1% | 412000000 |
| buffer/put | 26.238 | 26.237 | +0.0% | 0.1% | 0.0% | 26178776000 |
| buffer/putf | 26.611 | 26.546 | +0.2% | 0.5% | 0.2% | 3608759000 |
| buffer/ref | 36.203 | 36.253 | -0.1% | 0.4% | 0.4% | 337941120 |
| buffer/reserve | 37.110 | 37.128 | -0.0% | 5.2% | 5.4% | 7200012000000 |
| buffer/set | 32.296 | 32.236 | +0.2% | 3.6% | 0.9% | 285525000 |
| buffer/skip | 22.728 | 22.733 | -0.0% | 0.1% | 0.1% | 31992000000 |
| call/assert | 22.780 | 22.782 | -0.0% | 0.1% | 0.1% | 6480032400000 |
| call/pcall | 18.456 | 18.458 | -0.0% | 0.1% | 0.1% | 23520016800000 |
| call/tailcall | 19.210 | 19.090 | +0.6% | 0.1% | 1.0% | 8640007200000 |
| call/vararg | 23.638 | 23.650 | -0.1% | 0.2% | 0.2% | 46080144000000 |
| call/xpcall | 25.354 | 25.325 | +0.1% | 0.3% | 0.2% | 84000000 |
| cdata/arith | 23.820 | 23.825 | -0.0% | 0.1% | 0.3% | 256467208000000 |
| cdata/divmod | 29.562 | 29.554 | +0.0% | 0.1% | 0.0% | 23497125644211 |
| cdata/tonumber | 28.144 | 28.145 | -0.0% | 0.1% | 0.0% | 38388128 |
| closure/iterator | 20.438 | 20.445 | -0.0% | 0.2% | 0.1% | 17280014400000 |
| closure/upvalue | 25.353 | 25.349 | +0.0% | 0.0% | 0.0% | 24000000 |
| conv/tonumber | 32.320 | 32.373 | -0.2% | 0.4% | 0.4% | 450001500000 |
| conv/tostring | 28.853 | 28.877 | -0.1% | 0.5% | 0.3% | 1688895 |
| conv/tostring_kinds | 18.262 | 18.316 | -0.3% | 0.6% | 0.3% | 2012223 |
| coroutine/resume | 23.885 | 23.832 | +0.2% | 1.2% | 2.2% | 80000200000 |
| coroutine/wrap | 23.551 | 23.679 | -0.5% | 0.5% | 0.7% | 320000400000 |
| ffi/alloc | 25.305 | 25.315 | -0.0% | 0.1% | 0.0% | 2400024000000 |
| ffi/cast | 21.596 | 21.604 | -0.0% | 0.1% | 0.1% | 2000980000000 |
| ffi/copy | 20.831 | 20.814 | +0.1% | 0.6% | 0.5% | 386562440 |
| ffi/copy_big | 18.764 | 18.691 | +0.4% | 0.5% | 0.7% | 49330201 |
| ffi/copy_str | 21.105 | 21.104 | +0.0% | 0.1% | 0.1% | 461363675 |
| ffi/fill | 21.235 | 21.207 | +0.1% | 0.2% | 0.1% | 571492261 |
| ffi/fill_big | 18.300 | 19.357 | -5.5% | 0.1% | 0.6% | 50799146 |
| ffi/memcpy | 23.509 | 23.479 | +0.1% | 0.2% | 0.2% | 120 |
| ffi/string | 19.248 | 18.582 | +3.6% | 2.1% | 1.5% | 335750000 |
| ffi/struct_sum | 20.238 | 20.208 | +0.1% | 0.2% | 0.1% | 1200000000000 |
| ffi/typeof | 25.314 | 25.312 | +0.0% | 0.0% | 0.1% | 54000000 |
| ffi/xof | 25.317 | 25.305 | +0.0% | 0.1% | 0.0% | 192000000 |
| fmt/char | 25.002 | 24.665 | +1.4% | 0.9% | 0.8% | 133997300 |
| fmt/int | 26.829 | 26.836 | -0.0% | 0.3% | 0.4% | 4215240 |
| fmt/str | 24.471 | 24.479 | -0.0% | 0.4% | 0.2% | 18125000 |
| io/flush | 45.590 | 45.609 | -0.0% | 0.2% | 0.1% | 7200000 |
| io/write | 48.448 | 48.448 | +0.0% | 0.2% | 0.2% | 28800000 |
| iter/ipairs | 26.556 | 26.504 | +0.2% | 0.3% | 0.3% | 12500012500000 |
| iter/next | 21.278 | 21.351 | -0.3% | 0.7% | 0.7% | 64000800000 |
| iter/pairs | 22.647 | 22.677 | -0.1% | 0.1% | 0.0% | 400002000000 |
| math/clamp | 31.635 | 31.649 | -0.0% | 0.1% | 0.1% | 604800000 |
| math/ldexp | 25.324 | 25.318 | +0.0% | 0.1% | 0.1% | 920700000 |
| math/pow | 20.826 | 20.870 | -0.2% | 0.1% | 0.3% | 104857500000 |
| math/random | 20.313 | 20.281 | +0.2% | 0.3% | 0.9% | 2001687077 |
| math/round | 34.203 | 34.152 | +0.1% | 0.4% | 0.3% | 96000008000000 |
| math/sqrt | 38.218 | 38.195 | +0.1% | 0.0% | 0.1% | 5329332000 |
| numeric/bit_mix | 26.364 | 26.369 | -0.0% | 0.1% | 0.2% | 377065184 |
| numeric/float_mix | 24.601 | 24.600 | +0.0% | 0.0% | 0.1% | 125000011250000 |
| numeric/int_sum | 21.954 | 21.876 | +0.4% | 0.6% | 0.2% | 400000020000000 |
| oop/arith | 17.754 | 17.732 | +0.1% | 0.3% | 0.0% | 16800000 |
| oop/chain | 18.983 | 18.995 | -0.1% | 0.1% | 0.0% | 60000000 |
| oop/method | 20.260 | 20.255 | +0.0% | 0.0% | 0.1% | 46080028800000 |
| pattern/gmatch | 19.733 | 19.742 | -0.0% | 0.7% | 0.6% | 1200000 |
| pattern/gsub | 20.223 | 20.191 | +0.2% | 0.6% | 0.8% | 1011850 |
| pattern/match | 19.426 | 19.398 | +0.1% | 0.7% | 0.6% | 432700 |
| raw/access | 22.753 | 22.757 | -0.0% | 0.0% | 0.3% | 156000000 |
| raw/equal | 20.703 | 20.734 | -0.1% | 0.7% | 0.5% | 1500000 |
| refl/debug_getmetatable | 27.660 | 27.823 | -0.6% | 0.7% | 1.2% | 21000000 |
| refl/getfenv | 42.174 | 42.188 | -0.0% | 0.0% | 0.0% | 10000110000000 |
| refl/getmetatable | 29.246 | 29.758 | -1.7% | 13.6% | 10.0% | 70000000 |
| refl/setmetatable | 25.324 | 25.322 | +0.0% | 0.2% | 0.1% | 72000042000000 |
| refl/type | 41.046 | 41.186 | -0.3% | 1.0% | 0.4% | 12000000 |
| strfast/byte | 32.800 | 32.792 | +0.0% | 0.1% | 0.1% | 2970000000 |
| strfast/byte_neg | 30.668 | 30.685 | -0.1% | 0.1% | 0.1% | 2376000000 |
| strfast/bytes | 26.760 | 26.742 | +0.1% | 0.1% | 0.3% | 2375992872 |
| strfast/char | 28.940 | 28.909 | +0.1% | 0.6% | 0.7% | 253499944 |
| strfast/rep | 35.316 | 35.365 | -0.1% | 0.2% | 0.5% | 20400000 |
| strfast/rep_sep | 19.046 | 18.991 | +0.3% | 0.4% | 0.2% | 12250000 |
| strfast/sub | 38.028 | 38.162 | -0.4% | 1.0% | 0.5% | 311999980 |
| string/concat | 24.770 | 24.798 | -0.1% | 0.7% | 1.7% | 4735200 |
| string/find | 22.200 | 22.123 | +0.3% | 2.3% | 1.0% | 12000000 |
| string/format | 26.298 | 26.230 | +0.3% | 0.7% | 0.6% | 3866680 |
| strops/lower | 28.257 | 28.268 | -0.0% | 0.8% | 0.0% | 275400000 |
| strops/reverse | 26.132 | 26.136 | -0.0% | 2.6% | 0.2% | 232800000 |
| strops/upper | 28.162 | 28.137 | +0.1% | 0.1% | 0.1% | 198600000 |
| table/alloc_sum | 42.182 | 42.183 | -0.0% | 0.1% | 0.1% | 2000040000000 |
| table/array_sum | 31.991 | 31.980 | +0.0% | 0.1% | 0.3% | 200010000000 |
| table/concat_bounds | 37.076 | 37.088 | -0.0% | 1.2% | 0.3% | 8710800 |
| table/concat_num | 44.336 | 44.323 | +0.0% | 0.1% | 0.5% | 8933580 |
| table/concat_sepnum | 37.154 | 37.180 | -0.1% | 0.5% | 0.2% | 8711440 |
| table/hash_sum | 42.544 | 42.423 | +0.3% | 0.9% | 1.3% | 800400000 |
| table/insert_remove | 31.762 | 31.600 | +0.5% | 0.7% | 0.2% | 360018000200000 |
| table/new | 21.083 | 21.091 | -0.0% | 0.0% | 0.1% | 200000010000000 |
| table/new_var | 26.033 | 25.915 | +0.5% | 0.7% | 1.6% | 180000300000 |
| table/reuse | 27.102 | 27.120 | -0.1% | 0.6% | 0.3% | 14403600000 |
| unpack/spread | 25.321 | 25.318 | +0.0% | 0.1% | 0.1% | 1500057000000 |
| unpack/window | 26.573 | 26.584 | -0.0% | 0.0% | 0.1% | 2941096200000 |

## Upstream comparison, path-controlled (2026-12-11)

The comparison above reported `ffi/fill_big` as 5.5% faster in this tree even
though `src/` is byte-identical to upstream. Re-checking that while writing
`SHOWCASE.md` showed it is an invocation-layout artifact, not a property of
the code. The **same binary bytes**, moved to a different path, swing by ~5%:

| Interpreter (identical bytes) | `ffi/fill_big` median (ms), 3 reports |
| --- | --- |
| `src/luajit` in this repository (68-byte path) | 18.309 / 18.320 / 18.303 |
| the same file copied to `/tmp/opencode/build-ours-26/src/luajit` (38-byte path) | 19.306 / 19.253 / 19.310 |

That is the whole "5.5% difference": nothing in the VM changed, only how the
process was laid out. A per-benchmark comparison is therefore only meaningful
if both builds are installed at equal-length paths, which is what this
section does.

### Method

- Both binaries copied to equal-length paths, each with its own
  version-matched `jit/` directory, both invoked from this tree's working
  directory:
  `/tmp/opencode/build-ours-26/src/luajit` and
  `/tmp/opencode/build-upst-26/src/luajit` (38 bytes each).
- `bench/run_bench.sh`, full suite, `RUNS=5`, interleaved ours/upstream x 3.
- Per benchmark: median of the 3 report medians per build; delta =
  `(ours - upstream) / upstream`; spread = that build's own max-min over its
  3 medians.

### Result

- All **103 benchmarks produced the same checksum** on both builds.
- Geometric mean of ours/upstream: **1.0015 (+0.15%)**.
- Median |delta|: **0.08%**; 99/103 within ±1%, 100/103 within ±2%.
- Largest deltas: `refl/getmetatable` +10.1% (the upstream build's own three
  medians span 12.1%), `buffer/reserve` +5.0% (ours span 5.5%), and
  `algorithms/comparator_sort` -2.7%. Everything else is within ±1.5%.
- `ffi/fill_big`, the 5.5% outlier of the earlier comparison, is -0.1% here.
- `-jv` trace counts are identical for all 24 benchmark files (3 runs per
  file and build): e.g. `algorithms.lua` 71 traces, `table.lua` 32,
  `ffi.lua` 25, `buffer.lua` 21 in every run of both builds. The only event
  difference is the already-documented *retried* GC abort in `buffer.lua`
  (2/3 upstream runs, 0/3 ours); there are no unretried aborts in either
  build.

Conclusion unchanged, and now measured with the artifact removed: this tree
performs identically to upstream `b82d612` within this host's noise.

### Correction to the section above

- The earlier summary said the `-jv` counts were identical for 21 files; the
  suite has 24. Re-verified 3x per file and build, all 24 match (see above),
  and the stale count is fixed in place.
- The earlier "5.5%" one-benchmark difference is the path-length artifact
  demonstrated above; do not read per-benchmark comparisons across unequal
  install paths.

### Per-benchmark medians (path-controlled)

`Ours`/`Upstream` are medians of three `RUNS=5` reports at equal-length paths;
`spread` is that build's own max-min over the three. Raw reports were produced
by `bench/run_bench.sh` in this tree.

| Benchmark | Ours (ms) | Upstream (ms) | Delta | Ours spread | Upstream spread | Checksum |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| algorithms/comparator_sort | 22.089 | 22.709 | -2.7% | 0.3% | 0.4% | 963484782 |
| algorithms/fib | 41.167 | 41.138 | +0.1% | 0.2% | 0.1% | 25000000 |
| algorithms/matmul | 17.029 | 16.987 | +0.2% | 5.3% | 1.7% | 5212 |
| algorithms/quicksort | 19.816 | 19.798 | +0.1% | 1.4% | 1.5% | 106426113807872 |
| algorithms/search | 27.833 | 27.816 | +0.1% | 0.1% | 0.2% | 59994 |
| algorithms/sieve | 35.521 | 35.272 | +0.7% | 2.1% | 2.4% | 216816 |
| bit/hex | 30.126 | 30.146 | -0.1% | 0.9% | 0.5% | 54308910816 |
| bit/mix | 32.952 | 32.962 | -0.0% | 0.0% | 0.1% | 343364547264 |
| bit/shift | 29.545 | 29.527 | +0.1% | 0.1% | 0.0% | 126242226395 |
| bit64/mix | 31.643 | 31.640 | +0.0% | 0.1% | 0.0% | 37665272586475 |
| bit64/shift | 31.630 | 31.640 | -0.0% | 0.1% | 0.1% | 225781289535667 |
| bit64/tohex | 32.660 | 32.677 | -0.1% | 0.2% | 0.6% | 31621301 |
| buffer/codec | 30.794 | 30.827 | -0.1% | 0.2% | 1.4% | 2565920000 |
| buffer/encbuf | 24.937 | 24.910 | +0.1% | 0.5% | 0.9% | 5002000000 |
| buffer/get | 36.899 | 36.371 | +1.5% | 3.0% | 1.1% | 412000000 |
| buffer/put | 26.286 | 26.258 | +0.1% | 0.2% | 0.1% | 26178776000 |
| buffer/putf | 26.560 | 26.597 | -0.1% | 0.1% | 0.2% | 3608759000 |
| buffer/ref | 36.200 | 36.065 | +0.4% | 0.4% | 0.9% | 337941120 |
| buffer/reserve | 38.915 | 37.075 | +5.0% | 5.5% | 0.1% | 7200012000000 |
| buffer/set | 32.557 | 32.525 | +0.1% | 2.3% | 1.1% | 285525000 |
| buffer/skip | 22.720 | 22.724 | -0.0% | 0.0% | 0.1% | 31992000000 |
| call/assert | 22.781 | 22.777 | +0.0% | 0.1% | 0.1% | 6480032400000 |
| call/pcall | 18.451 | 18.448 | +0.0% | 0.2% | 0.1% | 23520016800000 |
| call/tailcall | 19.180 | 19.182 | -0.0% | 0.3% | 1.1% | 8640007200000 |
| call/vararg | 23.672 | 23.654 | +0.1% | 0.5% | 0.3% | 46080144000000 |
| call/xpcall | 25.319 | 25.308 | +0.0% | 0.1% | 0.1% | 84000000 |
| cdata/arith | 23.807 | 23.827 | -0.1% | 0.1% | 0.2% | 256467208000000 |
| cdata/divmod | 29.564 | 29.553 | +0.0% | 0.1% | 0.1% | 23497125644211 |
| cdata/tonumber | 28.138 | 28.142 | -0.0% | 0.1% | 0.1% | 38388128 |
| closure/iterator | 20.434 | 20.410 | +0.1% | 0.6% | 0.1% | 17280014400000 |
| closure/upvalue | 25.357 | 25.345 | +0.0% | 0.1% | 0.0% | 24000000 |
| conv/tonumber | 32.417 | 32.405 | +0.0% | 0.5% | 0.3% | 450001500000 |
| conv/tostring | 28.870 | 28.910 | -0.1% | 1.1% | 0.4% | 1688895 |
| conv/tostring_kinds | 18.353 | 18.384 | -0.2% | 0.1% | 0.4% | 2012223 |
| coroutine/resume | 23.922 | 24.113 | -0.8% | 1.1% | 2.8% | 80000200000 |
| coroutine/wrap | 23.588 | 23.597 | -0.0% | 1.0% | 0.7% | 320000400000 |
| ffi/alloc | 25.318 | 25.302 | +0.1% | 0.1% | 0.1% | 2400024000000 |
| ffi/cast | 21.599 | 21.613 | -0.1% | 0.2% | 0.1% | 2000980000000 |
| ffi/copy | 20.797 | 20.784 | +0.1% | 0.1% | 0.7% | 386562440 |
| ffi/copy_big | 18.738 | 18.841 | -0.5% | 0.5% | 0.9% | 49330201 |
| ffi/copy_str | 21.102 | 21.108 | -0.0% | 0.1% | 0.0% | 461363675 |
| ffi/fill | 21.225 | 21.235 | -0.0% | 0.1% | 0.3% | 571492261 |
| ffi/fill_big | 19.289 | 19.304 | -0.1% | 0.4% | 5.3% | 50799146 |
| ffi/memcpy | 22.888 | 22.891 | -0.0% | 0.4% | 0.1% | 120 |
| ffi/string | 18.701 | 18.636 | +0.3% | 0.9% | 1.2% | 335750000 |
| ffi/struct_sum | 20.244 | 20.242 | +0.0% | 0.2% | 0.4% | 1200000000000 |
| ffi/typeof | 25.304 | 25.317 | -0.1% | 0.0% | 0.1% | 54000000 |
| ffi/xof | 25.306 | 25.302 | +0.0% | 0.1% | 0.1% | 192000000 |
| fmt/char | 24.637 | 24.725 | -0.4% | 0.6% | 0.4% | 133997300 |
| fmt/int | 26.910 | 26.920 | -0.0% | 0.5% | 1.5% | 4215240 |
| fmt/str | 24.329 | 24.344 | -0.1% | 0.2% | 0.6% | 18125000 |
| io/flush | 45.658 | 45.577 | +0.2% | 0.2% | 0.2% | 7200000 |
| io/write | 48.523 | 48.521 | +0.0% | 0.1% | 0.1% | 28800000 |
| iter/ipairs | 26.501 | 26.505 | -0.0% | 0.2% | 0.3% | 12500012500000 |
| iter/next | 21.309 | 21.201 | +0.5% | 2.3% | 3.1% | 64000800000 |
| iter/pairs | 22.740 | 22.704 | +0.2% | 0.1% | 0.3% | 400002000000 |
| math/clamp | 31.639 | 31.643 | -0.0% | 0.1% | 0.0% | 604800000 |
| math/ldexp | 25.311 | 25.326 | -0.1% | 0.1% | 0.1% | 920700000 |
| math/pow | 20.851 | 20.830 | +0.1% | 0.2% | 0.4% | 104857500000 |
| math/random | 20.348 | 20.322 | +0.1% | 0.3% | 1.0% | 2001687077 |
| math/round | 34.144 | 34.183 | -0.1% | 0.1% | 0.1% | 96000008000000 |
| math/sqrt | 38.199 | 38.191 | +0.0% | 0.0% | 0.1% | 5329332000 |
| numeric/bit_mix | 26.366 | 26.351 | +0.1% | 0.2% | 0.0% | 377065184 |
| numeric/float_mix | 24.600 | 24.602 | -0.0% | 0.0% | 0.0% | 125000011250000 |
| numeric/int_sum | 21.855 | 21.957 | -0.5% | 0.5% | 0.2% | 400000020000000 |
| oop/arith | 17.776 | 17.728 | +0.3% | 0.1% | 0.2% | 16800000 |
| oop/chain | 18.987 | 18.981 | +0.0% | 0.1% | 0.1% | 60000000 |
| oop/method | 20.254 | 20.248 | +0.0% | 0.0% | 0.1% | 46080028800000 |
| pattern/gmatch | 19.662 | 19.796 | -0.7% | 1.3% | 1.7% | 1200000 |
| pattern/gsub | 20.249 | 20.385 | -0.7% | 0.9% | 0.3% | 1011850 |
| pattern/match | 19.391 | 19.412 | -0.1% | 0.5% | 0.4% | 432700 |
| raw/access | 22.796 | 22.705 | +0.4% | 0.1% | 0.5% | 156000000 |
| raw/equal | 20.734 | 20.792 | -0.3% | 0.5% | 0.3% | 1500000 |
| refl/debug_getmetatable | 27.653 | 27.666 | -0.0% | 0.5% | 1.4% | 21000000 |
| refl/getfenv | 42.179 | 42.180 | -0.0% | 0.1% | 0.0% | 10000110000000 |
| refl/getmetatable | 32.345 | 29.377 | +10.1% | 0.2% | 12.1% | 70000000 |
| refl/setmetatable | 25.330 | 25.307 | +0.1% | 0.1% | 0.1% | 72000042000000 |
| refl/type | 41.254 | 41.154 | +0.2% | 0.3% | 0.3% | 12000000 |
| strfast/byte | 32.796 | 32.778 | +0.1% | 0.0% | 0.1% | 2970000000 |
| strfast/byte_neg | 30.676 | 30.695 | -0.1% | 0.1% | 0.2% | 2376000000 |
| strfast/bytes | 26.777 | 26.752 | +0.1% | 0.2% | 0.2% | 2375992872 |
| strfast/char | 28.996 | 28.839 | +0.5% | 0.8% | 0.3% | 253499944 |
| strfast/rep | 35.348 | 35.379 | -0.1% | 0.7% | 0.1% | 20400000 |
| strfast/rep_sep | 19.023 | 19.024 | -0.0% | 0.2% | 0.2% | 12250000 |
| strfast/sub | 38.177 | 37.929 | +0.7% | 0.4% | 0.2% | 311999980 |
| string/concat | 24.733 | 24.668 | +0.3% | 0.4% | 1.1% | 4735200 |
| string/find | 22.107 | 22.132 | -0.1% | 0.7% | 0.8% | 12000000 |
| string/format | 26.287 | 26.175 | +0.4% | 0.1% | 1.2% | 3866680 |
| strops/lower | 28.391 | 28.284 | +0.4% | 0.7% | 0.3% | 275400000 |
| strops/reverse | 26.213 | 26.204 | +0.0% | 0.1% | 0.2% | 232800000 |
| strops/upper | 28.191 | 28.147 | +0.2% | 0.3% | 0.2% | 198600000 |
| table/alloc_sum | 42.174 | 42.188 | -0.0% | 0.0% | 0.0% | 2000040000000 |
| table/array_sum | 31.962 | 31.967 | -0.0% | 0.0% | 0.2% | 200010000000 |
| table/concat_bounds | 36.733 | 37.093 | -1.0% | 0.5% | 1.2% | 8710800 |
| table/concat_num | 44.318 | 44.372 | -0.1% | 0.6% | 0.5% | 8933580 |
| table/concat_sepnum | 37.250 | 37.230 | +0.1% | 1.6% | 0.5% | 8711440 |
| table/hash_sum | 42.192 | 42.180 | +0.0% | 1.1% | 0.6% | 800400000 |
| table/insert_remove | 31.744 | 31.593 | +0.5% | 0.8% | 0.3% | 360018000200000 |
| table/new | 21.084 | 21.086 | -0.0% | 0.0% | 0.1% | 200000010000000 |
| table/new_var | 26.047 | 25.988 | +0.2% | 2.0% | 1.4% | 180000300000 |
| table/reuse | 27.152 | 27.094 | +0.2% | 0.1% | 0.1% | 14403600000 |
| unpack/spread | 25.313 | 25.318 | -0.0% | 0.1% | 0.1% | 1500057000000 |
| unpack/window | 26.581 | 26.573 | +0.0% | 0.1% | 0.1% | 2941096200000 |

## Phase 36: Chunked string.rep Buffer Fill (2026-12-11)

`src/lj_buf.c:lj_buf_putstr_rep` copied the source pattern once per repetition
with a byte-at-a-time loop. `string.rep("abcde", 200000)`, which the
`strfast.lua` byte/bytes/byte_neg/sub drivers run to build their 1 MB input
string, therefore executed a million five-byte copies. The fast path now
writes the first pattern with `memcpy` and then doubles the already-written
data (`len`, `2*len`, `4*len`, ...) until the requested length is reached,
i.e. O(log rep) copies instead of O(rep). The `len == 1` fill and the
empty/zero/negative-repetition behavior are unchanged.

### Verification

`test/regression/tests/test_strfast.lua` grows from 73 to 74 assertions: a
focused grid compares plain and `'-'`-separated `string.rep` against a
`table.concat` model for empty, one-byte, every prefix length through 26
bytes and a 257-byte pattern, with reps 0..40 plus 64, 127, 128, 129 and 500
(the power-of-two boundaries of the doubling copy), 1,131 cases total.

`./check.sh` passes: **38 regression files / 2323 assertions**, unit suite
101, external corpus 505/508 (3 known failures).

Same-runner A/B, baseline HEAD vs this build, both installed at equal-length
paths and run interleaved (3 full-suite reports each, `RUNS=5`; medians of
the three report medians):

| Benchmark | HEAD (ms) | Modified (ms) | Delta |
| --- | ---: | ---: | ---: |
| strfast/byte | 24.210 | 22.508 | -7.0% |
| strfast/bytes | 17.959 | 16.245 | -9.5% |
| strfast/byte_neg | 28.259 | 25.220 | -10.8% |
| strfast/sub | 31.606 | 29.607 | -6.3% |
| strfast/rep | 47.165 | 43.003 | -8.8% |
| strfast/rep_sep | 25.892 | 15.994 | -38.2% |

The byte/bytes/byte_neg/sub drivers benefit because their timed call builds
the input with `string.rep`; `rep`/`rep_sep` time the helper directly. All
103 checksums are identical, the suite geometric mean is 0.993 (-0.7%), and
`-jv` still reports exactly 13 traces / 0 aborts for `strfast.lua`, and
`-jdump=i` emits the same 699 IR instruction lines before and after (only
hash-slot annotations and the timing lines differ). The change is inside a C
helper, so the IR and trace shape are unchanged.

## Phase 37: Inline Short-String Interning Compare (2026-12-11)

`src/lj_str.c:lj_str_new` probes the intern table, and on a hash+length match
it called `memcmp()` to confirm the bytes. That is the dominant path for the
`table/hash_sum` keys (`"k"..i`), `string/concat` items (`"item"..i`),
`string.lower/upper/reverse` results, `tostring()` numbers and
`string.char`/`fmt.char` strings: all are 1-12 bytes, so nearly every intern
lookup was a libc call for at most three words. For `len <= 12` the compare
is now fully inline: two (or, for 9..12 bytes, three) overlapping 32-bit
loads, a 16-bit pair for 2-3 bytes and a byte compare for 0-1 bytes. The loads
stay inside `[0, len)`, so this is also safe for non-interned input buffers;
longer strings keep `memcmp`.

### Verification

New `test/regression/tests/test_strintern.lua` (2,647 assertions) builds
fresh strings for every length 0..40, checks equal content built through a
different buffer interns to one table key, flips every single byte of every
length and asserts it stays a distinct key, covers embedded/trailing NUL
bytes, and stops the GC to prove 20,000 repeated internships of an equal
1/2/3/4/8/9/12/13-byte string allocate nothing (a compare that returned false
would grow the heap). It also checks a hot interning loop against a model and
JIT/interpreter parity. An offline ASan/UBSan harness compared the inline
compare against `memcmp` on 3.25M random and single-byte-difference cases plus
exhaustive 1- and 2-byte values; no mismatch and no out-of-bounds read.
Mutation check: making the `len >= 4` path always return 0 breaks keyword
interning immediately (the parser can no longer recognize `local`).

`./check.sh` passes: **39 regression files / 4970 assertions**, unit suite
101, external corpus 505/508 (3 known failures).

Same-runner A/B, baseline HEAD vs this build, both installed at equal-length
paths and run interleaved (5 rounds of `run_bench.sh` with `RUNS=9`; medians
of the five report medians):

| Benchmark | HEAD (ms) | Modified (ms) | Delta |
| --- | ---: | ---: | ---: |
| string/concat | 25.255 | 23.030 | -8.8% |
| table/hash_sum | 47.901 | 45.435 | -5.2% |
| strops/reverse | 26.884 | 25.115 | -6.6% |
| strops/lower | 27.882 | 26.846 | -3.7% |
| strops/upper | 27.931 | 26.896 | -3.7% |
| fmt/char | 27.769 | 26.850 | -3.3% |

A 3-round full-suite run (`RUNS=5`) also measured `strfast/char` -3.3%,
`strfast/rep` -2.1%, `strfast/rep_sep` -1.5%, `pattern/gsub` -4.5% and
`buffer/set` -5.2%; all 103 checksums are identical, and no benchmark was
slower than the ±2% run-to-run spread measured between two copies of the
unmodified binary (largest: `table/new_var` +1.9%). `-jv` still reports
32/0 traces/aborts for `table.lua`, 8/0 for `string.lua` and 3/0 for
`strops.lua`, and `-jdump=i` emits the same 278 IR lines for `string.lua`
before and after: the change is a C-helper fast path, so trace shape is
unchanged.

## Phase 38: Fold `#` of Buffer Constructors (2026-12-11)

`src/lj_opt_fold.c` had folds for `FLOAD str.len` of `KGC`, `SNEW` and
`TOSTR CHAR`, but none for `IR_BUFSTR`. So `#string.rep(...)`,
`#string.char(...)` and `#"a"..x` still built the complete string (buffer
header, `lj_buf_putstr_rep`/`memcpy`, intern) in the interpreter/helper and in
the trace, even when the only observation was its length. The new
`FLOAD BUFSTR IRFL_STR_LEN` rule walks the construction chain backwards and,
when every part has a known length, replaces the load with arithmetic:
constant strings and single-`char` puts contribute a constant, `SNEW`
contributes its length operand, nested `BUFSTR` recurses, and
`lj_buf_putstr_rep` with a constant pattern contributes
`max(rep, 0) * #pat`. A `rep <= LJ_MAX_STR / #pat` guard preserves the
out-of-memory error for oversized repetitions. Anything with a
runtime-dependent length (numeric formatting, `tostring`, non-constant
patterns, user buffers) bails out via `NEXTFOLD`. Because the buffer ops are
weak-mode IR, DCE then removes the whole allocation chain when the string is
not otherwise used.

### Verification

New `test/regression/tests/test_buflen.lua` (40 assertions) checks content and
length of `string.rep`/`string.char`/concat results against independent
`table.concat` models over an exhaustive pattern/separator/repeat grid
(including embedded NUL/0xff, empty patterns, zero/negative counts), pinned
edge lengths, buffer reuse through the APPEND header, a content-observed loop
that must keep the buffer, `tostring` chains that must not fold, JIT/
interpreter parity, and that oversized repeats still raise from a compiled
trace.

`./check.sh` passes: **40 regression files / 5,010 assertions**, unit suite
101, external corpus 505/508 (3 known failures).

Same-runner A/B, baseline HEAD vs this build, interleaved three rounds of
`bench/run_bench.sh strfast.lua` with `RUNS=5` (medians of the three report
medians):

| Benchmark | HEAD (ms) | Modified (ms) | Delta |
| --- | ---: | ---: | ---: |
| strfast/rep | 41.17 | 1.12 | -97.3% |
| strfast/rep_sep | 16.79 | 0.77 | -95.4% |
| strfast/char | 29.45 | 28.56 | -3.0% |
| strfast/sub | 32.80 | 32.23 | -1.7% (noise) |

A full-suite `RUNS=9` run with `--baseline` reports `strfast/char` -4.6%,
`strfast/rep` -97.3%, `strfast/rep_sep` -95.3% and `strfast/sub` +1.2%
(inside the ±2% run-to-run spread); every other benchmark is within ±2.4% and
all 103 checksums are identical. `-jv` still reports 13 traces / 0 aborts for
`strfast.lua`. `-jdump=i` drops the `BUFHDR`/`CALLL`/`BUFSTR`/`FLOAD` chain
from the `rep` and `rep_sep` loop traces (replaced by `MAX`/`MUL`/`ADD`
arithmetic plus the overflow guard), shrinking trace 11 from 40 to 38 IR
lines and trace 12 from 44 to 42; the `char` trace shrinks from 121 to 109
lines because the now-constant length also constant-folds four `string.byte`
bounds guards.

## Phase 39: Sinkable Variable-Size `table.new()` (2026-12-11)

### Problem

`recff_table_new` only emitted a sinkable `IR_TNEW` when both sizes were
compile-time constants. A computed size such as `table.new(step % 8 + 1, 0)`
fell back to `CALLA lj_tab_new_ah`, an opaque C call that the sink pass cannot
eliminate, even though every iteration allocates a small short-lived table.
`bench/table.lua`'s `new_var` driver exists specifically to time that fallback:
one allocation plus one store per step, with no closed form to hide behind.

### Change

`src/lj_ffrecord.c` adds `recff_tnew_bound`, a small range analysis for the
`x & mask` / `(x & mask) + ofs` idiom (a power-of-two modulo narrows to
`IR_BAND`; the adds are range-checked in 64 bits). When the second argument is
the constant 0 and the first is an integer IR with a non-negative upper bound
<= 8, `recff_table_new` emits `ULE size, bound` followed by
`IR_TNEW(bound + 1, 0)` instead of the call. `IR_TNEW` needs a constant size,
so it allocates the bound rather than the exact size; `table.new()` is
documented as a pre-sizing hint ("just like the C API equivalent
`lua_createtable()`"), so over-allocation is allowed. The guard exits to the
interpreter for anything larger or negative, which keeps the fallback exact.
Anything else (unbounded, non-integer, string, or `nhash ~= 0`) still uses
`lj_tab_new_ah` exactly as before.

### Verification

New `test/regression/tests/test_table_new_bound.lua` (22 assertions):

* pinned slot/length/field digests for 16 escaped tables, plus parity with a
  plain-table reference over 200 escaped tables (the tables escape, so the
  over-allocated `TNEW` template is actually materialized);
* JIT/interpreter parity at trace-worthy sizes, including a zero size;
* JIT/interpreter parity of results *and errors* for size shapes the analysis
  must reject (bound > 8, unbounded loop counter, fractional, string and
  negative sizes);
* `jit.util.traceir` pins an `IR_TNEW` with the bound size + 1 in the compiled
  bounded loop and pins that a too-large bound still goes through
  `lj_tab_new_ah`. Against the baseline binary the structural assertion fails
  (no `TNEW`), while every correctness assertion passes.

Same-runner A/B, baseline HEAD vs this build, `bench/run_bench.sh table.lua`
with `RUNS=7`, baseline report then modified report in the same session:

| Benchmark | HEAD (ms) | Modified (ms) | Delta |
| --- | ---: | ---: | ---: |
| table/new_var | 17.675 | 0.509 | -97.1% |
| table/new | 16.362 | 16.368 | +0.0% |
| table/hash_sum | 32.608 | 32.381 | -0.7% |

`table/new_var`'s checksum is unchanged (`180000300000`). A full-suite
`RUNS=5` run with `--baseline` passes: 103 benchmarks, all checksums
identical, all deltas inside the tolerance (largest positive +2.4% on
`algorithms/sieve`, noise), `table/new_var` -97.1%, `table/new` -0.1%.
`-jv` reports 32 traces / 0 aborts for `table.lua` before and after
(`buffer.lua`'s intermittent "error thrown ... during recording" abort
reproduces on the baseline as well). `-jdump=i` shows the `new_var` loop trace
shrinking from 44 to 38 IR instructions: `CALLA lj_tab_new_ah` plus its
`asize` bounds check and metatable guard become one sinkable `TNEW #9`
allocation and one `ULE` range guard, so the whole table disappears when it
does not escape.

`./check.sh` passes: **42 regression files / 5,102 assertions**, unit suite
101, external corpus 505/508 (3 known failures).

## Phase 40: Fold `#` of `ffi.string()` / `buffer:get()` Strings (2026-12-13)

`src/lj_opt_fold.c`: new `FLOAD XSNEW str.len` fold. `IR_XSNEW` is the string
built from an external pointer range (`ffi.string(ptr, len)` and the buffer
read path `buffer:get()` / `buffer:tostring()`), and `lj_str_new()` always
stores exactly the requested length, so the length load is the length operand.
`ffi.string(ptr)` without a length passes the `strlen()` result, which is
pointer-typed and deliberately does not match the fold.

`ffi/string` observes the window with `t:byte(1)`/`byte(-1)`, so the
allocation stays and only the load and its length-derived index guards fold
away. When the string is otherwise dead and the length is an in-range
constant (`0 <= len < LJ_MAX_STR`) `lj_str_new()` cannot raise, so DCE drops
the whole allocation; the length-only loop below then allocates nothing.

Correctness detail: an out-of-range *runtime* length must still raise
`"string length overflow"`. Folding the length without keeping the allocation
would silently return it, so the fold emits `IR_USE` of the XSNEW for every
non-provably-safe length. The probe below is a compiled trace warmed with
`len = 4` and then called with `0x7fffffff`; HEAD raises, and this build still
raises.

### Verification

New `test/regression/tests/test_xsnew_len.lua` (35 assertions):

* byte models for `ffi.string(buf + off, len)` over a grid of offsets and
  lengths crossing the 12/16/32-byte intern compare thresholds, plus the
  first/last byte;
* `ffi.string(ptr)` (strlen) with the NUL position moving each iteration: the
  runtime length is preserved, JIT and interpreter agree;
* length-only and content-observed hot loops, `buffer:get(n)` clamping and
  zero-size reads, and a full buffer-drain loop, all JIT/interpreter parity;
* `pcall` of an already-compiled loop with `len = 0x7fffffff` and
  `len = LJ_MAX_STR`; both must still raise;
* `jit.util.traceir` pins zero `FLOAD str.len` in the ffi and buffer traces,
  the XSNEW staying alive for a runtime length, and the dead allocation being
  elided for the constant length. Against the baseline binary the baseline
  keeps two `str.len` loads, so the structural assertion fails there.

`./check.sh` passes: **43 regression files / 5,238 assertions**, unit suite
OK, external corpus 505/508 (3 known failures).

### Same-runner A/B

Three interleaved `bench/run_bench.sh ffi.lua buffer.lua` rounds, `RUNS=7`,
baseline HEAD vs this build, medians:

| Benchmark | HEAD (ms) | Modified (ms) | Delta |
| --- | ---: | ---: | ---: |
| ffi/string | 18.579 | 18.386 | -1.0% |
| buffer/get | 30.252 | 30.236 | -0.1% |

The shipped `ffi/string` workload keeps the window alive with `byte()`, so its
runtime is allocation-bound and the fold is neutral there. The allocation
elision shows up in a length-only loop (20M iterations,
`#ffi.string(buf + i % 16, 16)`): 203.1 ms -> 187.1 ms median, **-7.9%**.

A full-suite `RUNS=5` baseline/modified pair in the same session has identical
checksums for all 127 benchmark rows and no slowdown above +3%; the touched
rows move within noise (`ffi/string` 17.892 -> 18.170, `buffer/get` 30.513 ->
30.153, `buffer/set` -3.1%, `buffer/reserve` -3.3%).

Deterministic metrics for the `bench/ffi.lua` `string_rounds` loop trace
(trace 13): **76 -> 62 IR instructions** (`FLOAD str.len` 2 -> 0) and
**749 -> 669 bytes of mcode** (medians of three dumps). `-jv` reports 25
traces / 0 aborts for `ffi.lua` before and after. One full-suite run reported
`buffer.lua`'s known intermittent "error thrown or hook called during
recording" abort at `buffer.lua:107` (the `putf` workload, untouched by this
fold); it did not reproduce in 12 re-runs on either binary.

## Phase 41: SSE2 `math.ldexp()` for Integer Exponents (2026-12-13)

### Problem

`math.ldexp(m, e)` is recorded as `IR_LDEXP`, and the x86 assembler lowered it
with the x87 sequence `FILD` (exponent) + `FLD` (mantissa) + `FSCALE` +
`FSTP st1` + `FSTP [stack]` + `MOVSD`, because `FSCALE` handles the whole
int32 exponent range. That is short, but it is a long-latency x87 chain (and
round-trips the result through a stack slot) for the overwhelmingly common
case of an exponent that is already a narrowed integer, like the
`math.ldexp(1.5, i % 10)` loop in `bench/lib/math.lua`. `math/ldexp` was the
slowest functional row of the suite (42.5 ms).

### Change

`src/lj_asm_x86.h:asm_ldexp` now pattern-matches the fused
`IR_CONV(num.int)` exponent (the same predicate `asm_x87load` already uses,
`LJ_64` only) and emits a fast path that builds the scaling factor in an FPR
instead of the x87 stack:

* `mov t, [exp]` / `add t, 1022` / `cmp t, 2045` / `ja slow` / `add t, 1`
  (wrap-safe unsigned range check for `-1022 <= e <= 1023`);
* `shl t, 52` / `movq xf, t` (the bit pattern of `2^e`) / `mulsd dest, xf`.

The existing x87 sequence is kept verbatim as the out-of-line slow path, so
exponents outside `[-1022, 1023]` (subnormal results, overflow to infinity)
still get `FSCALE`'s exact full-range behaviour. Multiplying by an exact power
of two is the same operation as `ldexp()` inside the normal double range, and
both paths round once, so results are bit-identical. No IR, recorder or other
architecture changes: targets without the pattern keep the portable path.

### Verification

New `test/regression/tests/test_ldexp.lua` (155 assertions):

* interpreter (`jit.off`) vs compiled-trace parity, compared bit for bit
  (explicit `-0` and NaN handling), for exponent shapes that stay in range
  (`i % 2000 - 1000`), cross both limits (`i % 4000 - 2000`), alternate in and
  out of range, cover the int32 extremes (`bit.band(...) - 0x40000000`), stay
  far out of range and use a table-loaded integer exponent;
* mantissas on every edge: normals, subnormals, `0`, `-0`, `±inf`, NaN,
  `DBL_MAX`, `2^-1074`, `2^1023`;
* fractional exponents keep the x87 truncation path and still agree;
* `jit.util.tracemc` pins the `66 REX.W 0F 6E … F2 0F 59` (MOVQ+MULSD) fast
  path in every `IR_LDEXP` trace and pins that the `FSCALE` fallback bytes are
  still emitted.

Mutation checks confirmed the test bites: an off-by-one in the exponent bias
fails the in-range parity assertion (155 -> failure), and disabling the fast
path fails the mcode assertion. A separate scratch harness compared 286,203
`(mantissa, exponent)` pairs across `[-4000, 4000]`, the int32 limits and
subnormal/overflow boundaries: 0 mismatches, and NaN payloads are preserved.
`./check.sh` passes: **44 regression files / 5,393 assertions**, unit suite
101, external corpus 505/508 (3 known failures).

### Same-runner A/B

Three interleaved `bench/run_bench.sh math.lua` rounds, `RUNS=7`, baseline
HEAD vs this build, medians of the three round medians:

| Benchmark | HEAD (ms) | Modified (ms) | Delta |
| --- | ---: | ---: | ---: |
| math/ldexp | 42.48 | 12.48 | **-70.6%** |
| math/sqrt | 21.49 | 21.51 | +0.1% |
| math/round | 16.71 | 16.65 | -0.4% |
| math/pow | 16.34 | 16.39 | +0.3% |
| math/clamp | 15.65 | 15.66 | +0.1% |
| math/random | 13.48 | 13.46 | +0.1% |

`math/ldexp`'s checksum is unchanged (`920700000`): 6M iterations go from
7.08 ns to 2.08 ns each, which is exactly the cost of the remaining
`i % 10` + add, i.e. the `ldexp` itself is now free. A full-suite `RUNS=5`
baseline/modified pair in the same session has identical checksums for all
103 rows (total 1722.1 -> 1690.3 ms, -1.8%), no row above +1.8% (noise), and
the two apparent non-ldexp deltas did not reproduce in the focused rerun
(`refl/getmetatable` -0.3%, `pattern/gsub` -1.3%).

### Deterministic metrics

The `bench/lib/math.lua` `ldexp_sum` loop trace is unchanged in IR (32
instructions) and grows in total mcode (366 -> 465 bytes) because the rarely
taken x87 sequence is now out of line; the common path drops from 16 executed
instructions (with `FSCALE` plus a store-forwarded reload) to 21 shorter-latency
ones with no x87 traffic. `-jv` reports 6 traces / 0 aborts for `math.lua`
before and after. One full-suite run reported `buffer.lua`'s documented
intermittent "error thrown or hook called during recording" abort at
`buffer.lua:108` (the `putf` workload, untouched by this change); it did not
reproduce in 80 isolated `-jv bench/buffer.lua` runs on either binary.

## Phase 42: Recycle Swept Short-String Blocks (2026-12-13)

### Problem

Interning makes short strings very short-lived: every `tostring()` result, every
`..` and every `string.format` output is a fresh interned block that the next
GC sweep hands straight back to the allocator. gprof over the whole suite
already showed this traffic as the two largest self-time items (`lj_str_new`
18.8% of 3.0M calls, `gc_sweepstr` 3.6% of 4.16M calls), plus 2.9% in
`lj_alloc_malloc`. Counting allocator calls in an instrumented tree gives the
size of the round-trip per bench run: `conv.lua` 1.44M, `fmt.lua` 481K,
`string.lua` 418K, `pattern.lua` 329K, `buffer.lua` 1.14M.

### Change

`src/lj_str.c` now keeps a bounded short-string arena per global state:

* `lj_str_alloc` takes its block from a per-size-class free list, else bump
  allocates it from an arena chunk (`LJ_STRCHUNK_SIZE` 8KB, at most
  `LJ_STRPOOL_MAXBYTES / LJ_STRCHUNK_SIZE` = 32 chunks, 256KB per state). Only
  blocks below 128 bytes (32 four-byte classes, i.e. payloads up to 103 bytes)
  are pooled; longer strings keep the plain allocator path.
* `lj_str_free` pushes the swept block onto its class free list when the block
  belongs to one of the arena chunks, using the block header itself as the
  link. Blocks outside the arena (`cls >= LJ_STRPOOL_N`, or short strings
  allocated after the arena cap was reached) still go to `lj_mem_free`.
* Both paths keep `gc.total` in step with the allocator path: the block is
  added when it is handed out and subtracted when it is recycled, so gc
  pacing, `collectgarbage("count")` and the `gc.total == sizeof(GG_State)`
  close assertion are unchanged.
* `src/lj_obj.h` holds the pool in new fields at the tail of `global_State`,
  so no existing field offset moves. `src/lj_gc.c` releases the arena chunks
  in `lj_gc_freeall`, after the last string chain has been swept.

### Verification

New `test/regression/tests/test_strpool.lua` (1530 assertions): exact contents,
length, `sub` boundaries and empty tail for rebuilt strings of every length
0..100 plus 127/128/129/255/256/1000/4096 across four collect cycles,
interning identity for equal bytes and distinctness for different bytes, table
key lookups after recycling, `concat`/`format`/`rep` results, churn memory
accounting, and interpreter vs JIT parity. `./check.sh` passes: **45 regression
files**, unit suite 101, external corpus 505/508 (3 known failures).

### Deterministic metrics

IR and recorded code are untouched (this is an allocation change, not a JIT
one): `-jdump=i` IR bodies are identical for `pattern`, `fmt`, `buffer`,
`table`, `iter`, `string` and `conv`, and `-jv` reports the same 14/6/21 traces
with 0 aborts for `pattern.lua`/`fmt.lua`/`buffer.lua` as HEAD.

Allocator calls per bench run (same tree, `lj_alloc_malloc` counter, HEAD
behaviour vs this build):

| Bench | malloc calls HEAD | this build | Delta |
| --- | ---: | ---: | ---: |
| conv.lua | 1,440,977 | 421 | -99.97% |
| fmt.lua | 480,839 | 405 | -99.9% |
| pattern.lua | 328,670 | 10,462 | -96.8% |
| string.lua | 418,240 | 49,355 | -88.2% |
| table.lua | 3,547 | 1,225 | -65.5% |
| buffer.lua | 1,142,271 | 821,823 | -28.0% |

### Same-runner A/B

Three interleaved full-suite rounds, `RUNS=5`, baseline HEAD vs this build,
both binaries built from the same directory (medians of the three round
medians), notable rows:

| Benchmark | HEAD (ms) | Modified (ms) | Delta |
| --- | ---: | ---: | ---: |
| ffi/memcpy | 24.89 | 18.17 | -27.0% |
| bit64/tohex | 21.00 | 17.57 | -16.3% |
| buffer/codec | 18.98 | 16.21 | -14.6% |
| fmt/int | 20.00 | 17.08 | -14.6% |
| bit/hex | 18.53 | 15.97 | -13.8% |
| pattern/match | 12.90 | 11.19 | -13.3% |
| buffer/reserve | 28.74 | 25.49 | -11.3% |
| conv/tostring | 17.38 | 15.45 | -11.1% |
| conv/tonumber | 20.11 | 18.05 | -10.2% |
| conv/tostring_kinds | 12.43 | 11.58 | -6.8% |
| string/concat | 17.48 | 16.52 | -5.5% |
| string/format | 16.64 | 16.08 | -3.4% |
| iter/next | 16.39 | 16.94 | +3.3% |
| numeric/int_sum | 17.09 | 17.46 | +2.2% |
| **total (103 rows)** | **2078.9** | **2046.0** | **-1.58%** |

Every checksum is unchanged. The win is concentrated on the string-interning
rows; the remaining rows move by less than 3%, which is the suite's heap-layout
sensitivity: identical builds of the same source in a different directory move
`math/random` by 12%, and a control build with the pool code compiled but the
old `lj_mem_*` calls shows the same `math/random` shift, so those sub-3% rows
are not attributable to the pooling mechanism. The trace-clean gate in
`test/regression/tests/test_bench_suite.lua` also pins the recording state: the
first arena chunk size tried (32KB) made `oop.lua`'s `__add` entry trace start
before its call-site loop and abort with `NYI: return to lower frame`; 8KB
chunks (the shipped size) pass 16/16 isolated runs and the full gate.

## Phase 43: Integral Fast Path for Number Formatting (2026-12-13)

### Problem

`luajit -jv` over the whole suite reports no `NYI` trace aborts left: the only
callees that cannot be recorded are the C-implemented `table_sort`, the pattern
matchers and the coroutine resume/yield pair, and the matchers already stitch
their results back into the caller. An inline array fast path for `next()` was
implemented in `recff_next` (increment + `tab.asize` bound + typed `ALOAD`
instead of the `lj_tab_keyindex` + `lj_vm_next` pair) and measured, then
rejected: it only covers pure array traversals, the hash half of `iter/next`
then pays a trace exit per element (`iter/next` also needs a `tref_isnumber`
guard, so no win was measurable).

The real remaining cost was number-to-string. In this build `LJ_DUALNUM == 0`,
so `tvisint()` is never true and *every* number is stored as a double. All the
conversion paths -- `tostring()` (`lj_strfmt_num` / `lj_strfmt_putnum`),
number concatenation (`lj_meta_cat`), `string.format("%s")` and `"%.14g"`
(`lj_strfmt_putfnum`), `table.concat` (`lj_buf_puttab`) and `buffer:put` -- end
up in `lj_strfmt_wfnum(STRFMT_G14, n)`, which always runs the full 14
significant digit dtoa pipeline. A `table.concat` microbenchmark priced that at
16.1 ns per integral element vs 3.9 ns for a 5-byte string element, i.e. the
generic conversion was ~4x the copy it was joined with.

### Change

`src/lj_strfmt_num.c` fast-paths the top of `lj_strfmt_wfnum`:

* only for `sf == STRFMT_G14`, the encoding shared by `tostring()`, `%s`,
  `%.14g`, number concat and `lj_buf_puttab`;
* `int32_t k = lj_num2int(n)` followed by the exact round-trip test
  `(lua_Number)k == n`. That accepts exactly the doubles that are integral and
  representable in `int32_t`, whose `%g`-14 rendering is the plain integer
  digits, and rejects fractional values, NaN, `+-inf` and everything at 2^31
  or above (which needs the exponent form);
* the accepted values are written with `lj_strfmt_wint`, the existing
  reciprocal-multiply integer writer, into either the passed buffer or
  `lj_buf_more(sb, STRFMT_MAXBUF_INT)`;
* `-0.0` stays on the generic path (it prints `-0`, where the integer form
  would print `0`).

All five call sites benefit without touching them, and the recorder, IR and
mcode are unchanged.

### Verification

New `test/regression/tests/test_tostr_num.lua` (167 assertions): pinned output
literals for 40 boundary values (0, `0.0` vs `-0.0`, `+-1`, INT32_MIN/MAX, the
first values above 2^31, `+-2^53`, fractional values that must not be
truncated, `0.9999999999999999` rounding to `1`, `1e13`/`1e14`/`1e15`,
`1e-300`/`1e300`, NaN and `+-inf`) through `tostring`, `%.14g`, `%s`, `..` and
`table.concat` (full array and a windowed slice); the whole `-2000..2000` range
and a deterministic 5000-value int32 spread compared against
`string.format("%d")` by content (length plus first/last byte); and
interpreter vs JIT parity for the spread and for a hot `tostring`/concat length
loop.

`./check.sh` passes: 46 regression files, unit suite, external corpus 505/508
(3 known failures). A separate 18,099-line corpus (the same values through
`tostring`, `%s`, `%.14g`, `%g`, `..`, a 50-round hot loop and `table.concat`)
is byte-identical to HEAD.

### Deterministic metrics

IR and recorded code are untouched: after masking heap addresses, `-jdump=i`
IR bodies are identical to HEAD for `table`, `conv`, `string` and `fmt`, and
`-jv` reports the same trace counts with 0 aborts (`conv` 6, `table` 32,
`string` 8, `fmt` 6).

Marginal cost of `table.concat` (minimum of 7 runs, 200 rounds x 20000
elements), same binary pair:

| Element kind | HEAD | this build | Delta |
| --- | ---: | ---: | ---: |
| integral numbers (`i`) | 69.6 ms | 36.4 ms | -48% |
| fractional numbers (`i + 0.5`) | 114.2 ms | 114.0 ms | 0% |

### Same-runner A/B

Three interleaved full-suite rounds, `RUNS=5`, HEAD vs this build:

| Benchmark | HEAD (ms) | Modified (ms) | Delta |
| --- | ---: | ---: | ---: |
| table/concat_bounds | 28.77 | 13.93 | -51.6% |
| table/concat_sepnum | 28.39 | 14.30 | -49.6% |
| conv/tostring_kinds | 11.54 | 10.61 | -8.1% |
| table/concat_num | 34.51 | 34.83 | +0.9% |
| **total (103 rows)** | **2050.2** | **2022.0** | **-1.37%** |

Every checksum is unchanged. `table/concat_num` formats `i + 0.5`, so it pays
the reject branch of the fast-path test; the +0.9% is at the edge of the
suite's row-to-row noise (the same binary moves `refl/getmetatable` between
22.7 and 24.0 ms across sessions), and a four-round re-measure of the rows that
looked slower in the full run (`call/pcall`, `algorithms/comparator_sort`,
`bit/hex`, `string/format`, `algorithms/sieve`) settled them all within
+-1.6%, i.e. noise. The win is concentrated on the two integer
`table.concat` rows and on `conv/tostring_kinds`, which mixes integral and
non-integral values through `tostring`.

## Phase 44: Fast Path for Multiples of 1/8 in Number Formatting (2026-12-13)

### Problem

Phase 43 gave integral doubles a direct `lj_strfmt_wint()` path in
`lj_strfmt_wfnum()`, but every non-integral value still ran the generic
pipeline: `nd_mul2k()` / `nd_div2k()` build up to 64 base-1e9 digits, `%g` then
decides between the `%f` and `%e` layouts, rounds with `nd_round()` and strips
trailing zeroes. `table/concat_num` (60 rounds x 20000 elements of `i + 0.5`)
is exactly that case, at ~35.8 ns per number the slowest `table.concat` row of
the suite (43.0 ms).

### Change

`src/lj_strfmt_num.c`: after the integral fast-path test in
`lj_strfmt_wfnum()`, a second round-trip test scales by 8 and proves
`n == k / 8`: multiplying by a power of two is exact, so `(lua_Number)k8 ==
n * 8` holds iff `n` really is that multiple, and fractional values, NaN,
infinities, -0.0 and values outside int32_t after scaling all fail it (the
sign test keeps -0.0 on the generic path, which prints "-0").

The out-of-line `strfmt_wfrac8()` then writes the result directly: sign, the
integer digits through `lj_strfmt_wint()`, and the fraction from
`(k & 7) * 125` as three decimal digits with the trailing zeroes stripped, as
`%g` does. The identity `k/8 == k*125/1000` is exact (1/8 is 0.125 in binary),
so the digits need neither generation nor rounding. In int32_t range the value
has at most 9 integer plus 3 fraction digits, comfortably inside the 14
significant digits of `STRFMT_G14`, so the `%g` form never rounds and never
switches to exponential notation. Everything else is untouched: the fast path
only fires for the exact `tostring()` format (`sf == STRFMT_G14`), and
`strfmt_wfrac8()` is `LJ_NOINLINE` so the integral fast path stays compact.

### Verification

`test/regression/tests/test_numfrac.lua` (126 assertions) checks all eight
residues of `k` on both sides of zero, the boundaries `k = +-2147483647/8`
(268435455.875) and just outside them, a dense `k = -4000..4000` sweep
against a model built from integer arithmetic only, `%.14g`/`%s`/`..`/
`table.concat` parity, and interpreter-vs-JIT parity of a hot loop.

A 5,386,240-line corpus (each line: `tostring`, `%.14g`, `%s`, and the length
of `"x" .. v`) is byte-identical to HEAD. It covers every multiple of 1/8 in
+-40000, every 977th multiple of 1/8 across the whole int32 range, the
fast-path boundaries, non-multiples (`k/3`, `k/7`, `k/1024`), `0.1`, `1/3`,
`1e-300`, `1e300`, `2^53`, +-inf, NaN, -0.0 and 900,000 random magnitudes.

### Deterministic metrics

`-jdump=i` IR bodies are identical to HEAD after masking heap addresses and
hash slots (32/8/6/6 traces and 1543 IR instructions for `table`, `string`,
`fmt`, `conv`), and `-jv` reports the same trace counts with 0 aborts. The win
is entirely inside the C conversion, as expected for a C-call lowering.

Marginal cost of `table.concat` (minimum of 7 runs, 60 rounds x 20000
elements), same binary pair:

| Element kind | HEAD | this build | Delta |
| --- | ---: | ---: | ---: |
| integral numbers (`i`) | 43.05 ms | 43.05 ms | 0% |
| half-integers (`i + 0.5`) | 35.8 ns/number | 14.5 ns/number | -59.5% |

### Same-runner A/B

Five interleaved full-suite rounds (`RUNS=5`, three HEAD-first and two
HEAD-last to cancel ordering effects), HEAD vs this build:

| Benchmark | HEAD (ms) | Modified (ms) | Delta |
| --- | ---: | ---: | ---: |
| table/concat_num | 42.97 | 17.40 | -59.5% |
| table/concat_bounds | 18.09 | 18.08 | -0.3% |
| table/concat_sepnum | 18.65 | 18.59 | -0.0% |
| conv/tostring | 17.87 | 17.87 | +0.0% |
| **total (103 rows)** | **2382.9** | **2364.4** | **-0.8%** |

Every checksum is unchanged. The two rows that looked ~2% slower in an
earlier HEAD-first-only series (`table/concat_bounds`,
`table/concat_sepnum`) are ordering artifacts: a focused ABBA re-measure
(6 runs each way) puts them at +0.07% and -0.3%, and they take the integer
fast path, which does not execute any of the new code. `string/format`
(`"%d:%s:%.2f"`) is the one reproducible layout side effect: +1.2%
(19.50 -> 19.75 ms) with a byte-identical instruction stream, since `%.2f`
does not enter the new path at all; row-to-row noise of this suite is
documented at +-1.6% for the same binary. An inline (non-`LJ_NOINLINE`)
variant of the same code was measured and rejected: it shifted the integral
fast path and cost the integer `table.concat` rows ~3%.

`./check.sh` passes: 47 regression files, the unit suite and the external
corpus at 505/508 (3 known failures).

## Upstream comparison, path-controlled (2026-12-14)

First full comparison since the `src/` work of phases 36-44. The previous
path-controlled section measured a byte-identical VM, so it reported parity;
this one measures the accumulated changes against pristine upstream.

### Method

- Upstream `b82d612` cloned to `/tmp/opencode/upstream-luajit` and built with
  plain `make`; this tree built in place with the same `make`.
- Both interpreters copied with their sibling `jit/` directories to
  **equal-length** install paths, both 39 bytes:
  `/tmp/opencode/build-ours-27/src/luajit` and
  `/tmp/opencode/build-upst-27/src/luajit`.
- `bench/run_bench.sh`, full suite (103 benchmarks, 24 files), `RUNS=5`,
  interleaved ours/upstream x 3, always ours first.
- Per benchmark: median of the three report medians per build; delta =
  `(ours - upstream) / upstream`; spread = that build's own max-min over its
  three medians.
- Control: a third build (`/tmp/opencode/ctrl`) with the vendored tree's
  Makefile and pristine `b82d612` sources reproduces the upstream column on
  every row spot-checked (`bit/hex` 27.44 vs 27.26 ms, `table/new_var` 26.47
  vs 26.65, `conv/tostring` 26.63 vs 26.20, `cdata/divmod` 26.18 vs 26.17),
  so the deltas are source effects, not build-tree or path effects. Copies of
  one binary at equal-length paths agree within 0.4% (`bit/hex`
  27.39/27.50).
- `-jv`: one run per file inside each of the six reports (144 runs). Trace
  counts are identical for all 24 files in every run and no run records an
  abort; e.g. `algorithms.lua` 71, `table.lua` 32, `ffi.lua` 25,
  `buffer.lua` 21, `pattern.lua` 14, `strfast.lua` 13.
- `-jdump=i`: the same trace counts as upstream for `table`, `string`,
  `conv`, `pattern`, `fmt`, `buffer`, `strfast`, `iter`, `numeric` and
  `call`; IR totals differ only where the new folds apply (`table` 826 vs
  832, `strfast` 685 vs 699, `conv` 207 vs 205), everything else is
  instruction-identical.

### Result

- All **103 benchmarks produced the same checksum** on both builds.
- Geometric mean of ours/upstream: **0.8466 (-15.34%)**.
- Median |delta|: **0.23%**; 62/103 within ±1%, 66/103 within ±2%.
- `-jv` trace counts are identical for all 24 benchmark files, with zero
  aborts in all 144 runs.
- The gain is concentrated in string creation and formatting:
  `table/concat_num` -59.2%, `strfast/rep` -96.9% (dead-length fold),
  `table/new_var` -97.9% (sunk `TNEW`), `table/concat_sepnum` -51.7%,
  `table/concat_bounds` -51.5%, `cdata/divmod` -42.6% (div/`%` reuse),
  `conv/tostring` -31.8%, `bit/hex` -31.6%, `bit64/tohex` -31.4%,
  `buffer/codec` -30.7%, `conv/tonumber` -28.4%, `pattern/match` -27.7%,
  `conv/tostring_kinds` -22.6%, `fmt/int` -18.4%, `string/format` -18.3%.
  Every allocation-only row (short-string pool) moves together, which is the
  signature of one mechanism (`lj_str_new`/`lj_str_free`), not of a
  benchmark change.
- Six rows are 1-5% slower and sit inside or next to their own spreads:
  `refl/debug_getmetatable` +5.0% (spread 1.1%), `iter/next` +2.9%
  (1.8%), `algorithms/sieve` +2.2% (4.3%/3.6%), `ffi/memcpy` +1.5%,
  `buffer/ref` +1.3%, `refl/type` +1.2%. This host moves identical binaries
  by several percent depending on process layout, so these are not
  attributable to a source change; `math/random`, the canary for this, is
  +0.0% here.

### The one real regression: `buffer/putf` (+45.9%)

`buffer/putf` is the only row that reproduces a large slowdown:
39.433 ms vs 27.029 ms, and twelve fresh processes each put ours in one of
three modes (31.3-32.6, 39.4-39.8, 49.4 ms) while upstream stays at
26.3-27.8 ms. Nine fresh processes per build localise it to the phase-44
`k/8` block inside `lj_strfmt_wfnum`:

- pristine upstream: median 27.2 ms (26.9-27.8, one 33.5 ms outlier),
- upstream + the phase-43 file (integral path only): median 27.1
  (26.9-27.5), no regression,
- upstream + the phase-43+44 file (adds the `k/8` path): median 28.0
  (27.7-29.3), +3%,
- all HEAD changes *except* the phase-44 block: median 27.0 (26.5-27.1),
- HEAD: 29.6-42.4 ms, bimodal.

So the block on its own costs ~3%; only in combination with the other HEAD
changes does it push `%.Nf` formatting into a 30-42 ms mode. `%.1f` never takes
either fast path, so the cost is the extra call/frame the
`strfmt_wfrac8()` call site imposes on `lj_strfmt_wfnum`, amplified by code
layout in an already shifted binary. Dispatching the G14 fast path
out-of-line, so `lj_strfmt_wfnum` keeps its upstream shape, is task 1 in
`TASKS.md`; the fix must be validated on the whole tree, not just on paper.

### Two rows do not mean what the percentage suggests

`table/new_var` (-97.9%) and `strfast/rep`/`rep_sep` (-96.9%/-95.7%) are
allocation-elimination wins on deliberately minimal workloads: `new_var`
stores one value into a fresh table and reads it back, so the `TNEW` sinks
and the loop becomes scalar code; `strfast/rep` only observes `#string.rep`,
so the buffer length folds to arithmetic and the allocation is dropped. Both
are real optimizer improvements (they also show up as 6-14 fewer recorded IR
instructions in `table`/`strfast`), but they say nothing about the cost of
building a table or a string whose bytes are actually used. The string-pool
and formatting rows above are the ones with realistic work behind them.

### Realistic macro workloads

A mixed pure-Lua macro workload (rxi `json.lua` encode/decode of 3,000
nested records, `inspect.lua`, `dkjson`, Lua-source tokenizing, comparator
sort, 20k `string.format` rows, 60k string-keyed inserts, small N-body) was
profiled with a 1 kHz SIGPROF sampler (`sampler.so`, PCs symbolised against
an unstripped HEAD build) and with `-pg`/gprof:

- sampler over the macro run: `lj_str_new` 15.6%, JIT mcode 14.3%, pattern
  matcher 14.3% (`match` 6.7%, `matchbracketclass` 2.6%, `str_find_aux`
  2.2%, `classend` 2.0%, `match_class` 1.0%), GC 10.0% (`gc_sweepstr` 4.4%,
  `propagatemark` 3.0%, `gc_sweep` 2.4%), allocator 7.1% (`lj_alloc_free`
  5.3%, `lj_alloc_malloc` 1.8%), string hashing 3.4%.
- sampler over the whole benchmark suite: 59.8% JIT mcode, 9.0% libc, then
  `lj_str_new` 6.9%, `hash_sparse` 3.8% and a long tail below 1.7%
  (`lj_strfmt_wint` and `lj_strfmt_wfnum` 1.6% each, `lj_vm_modi` 1.2%).
- gprof (call counts only, `-pg` inflates hot small functions): 10.8M
  `lj_str_new`, 11.3M `release_unused_segments`/`lj_alloc_free` pairs,
  54M `push_onecapture`, 47M `hash_sparse`, 36M `newtab`.
- Same-runner A/B of this macro workload, seven interleaved fresh processes
  per build: ours 633 ms median vs upstream 630 ms (+0.5%, inside the
  ±1.5% spread). Realistic code spends most of its time in JIT mcode, so the
  C wins above are diluted by design; the string/pattern/GC tasks in
  `TASKS.md` target exactly the C share that is left.

### Per-benchmark medians (path-controlled)

`Ours`/`Upstream` are medians of three `RUNS=5` reports at equal-length
paths; `spread` is that build's own max-min over the three. Raw reports were
produced by `bench/run_bench.sh` in this tree.

| Benchmark | Ours (ms) | Upstream (ms) | Delta | Ours spread | Upstream spread | Checksum |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| algorithms/comparator_sort | 21.720 | 21.633 | +0.4% | 2.0% | 0.4% | 963484782 |
| algorithms/fib | 40.203 | 40.178 | +0.1% | 0.3% | 0.2% | 25000000 |
| algorithms/matmul | 16.335 | 16.418 | -0.5% | 0.6% | 4.5% | 5212 |
| algorithms/quicksort | 17.348 | 17.353 | -0.0% | 0.9% | 0.1% | 106426113807872 |
| algorithms/search | 25.608 | 25.590 | +0.1% | 0.3% | 0.0% | 59994 |
| algorithms/sieve | 34.646 | 33.892 | +2.2% | 4.3% | 3.6% | 216816 |
| bit/hex | 18.655 | 27.263 | -31.6% | 1.6% | 0.7% | 54308910816 |
| bit/mix | 28.274 | 28.235 | +0.1% | 0.4% | 0.1% | 343364547264 |
| bit/shift | 26.130 | 26.135 | -0.0% | 0.1% | 0.1% | 126242226395 |
| bit64/mix | 28.002 | 28.000 | +0.0% | 0.0% | 0.1% | 37665272586475 |
| bit64/shift | 27.996 | 27.992 | +0.0% | 0.1% | 0.1% | 225781289535667 |
| bit64/tohex | 20.187 | 29.444 | -31.4% | 0.4% | 0.9% | 31621301 |
| buffer/codec | 19.670 | 28.376 | -30.7% | 1.5% | 0.4% | 2565920000 |
| buffer/encbuf | 22.746 | 22.795 | -0.2% | 0.5% | 0.3% | 5002000000 |
| buffer/get | 30.275 | 35.954 | -15.8% | 0.5% | 1.6% | 412000000 |
| buffer/put | 24.965 | 25.015 | -0.2% | 0.4% | 0.2% | 26178776000 |
| buffer/putf | 39.433 | 27.029 | +45.9% | 0.3% | 0.3% | 3608759000 |
| buffer/ref | 32.639 | 32.222 | +1.3% | 0.9% | 0.8% | 337941120 |
| buffer/reserve | 29.632 | 33.075 | -10.4% | 6.1% | 5.1% | 7200012000000 |
| buffer/set | 28.181 | 31.284 | -9.9% | 0.4% | 0.9% | 285525000 |
| buffer/skip | 20.115 | 20.096 | +0.1% | 0.9% | 0.1% | 31992000000 |
| call/assert | 20.156 | 20.155 | +0.0% | 0.1% | 0.1% | 6480032400000 |
| call/pcall | 16.020 | 15.988 | +0.2% | 0.1% | 0.3% | 23520016800000 |
| call/tailcall | 15.795 | 15.789 | +0.0% | 0.1% | 0.1% | 8640007200000 |
| call/vararg | 20.928 | 20.909 | +0.1% | 0.2% | 0.3% | 46080144000000 |
| call/xpcall | 22.677 | 22.759 | -0.4% | 0.1% | 0.4% | 84000000 |
| cdata/arith | 20.835 | 20.804 | +0.1% | 0.3% | 0.2% | 256467208000000 |
| cdata/divmod | 15.023 | 26.167 | -42.6% | 0.8% | 0.2% | 23497125644211 |
| cdata/tonumber | 24.877 | 24.880 | -0.0% | 0.3% | 0.1% | 38388128 |
| closure/iterator | 18.646 | 18.809 | -0.9% | 4.9% | 0.3% | 17280014400000 |
| closure/upvalue | 22.433 | 22.437 | -0.0% | 0.9% | 0.0% | 24000000 |
| conv/tonumber | 21.581 | 30.138 | -28.4% | 0.1% | 0.5% | 450001500000 |
| conv/tostring | 17.858 | 26.196 | -31.8% | 0.5% | 0.5% | 1688895 |
| conv/tostring_kinds | 12.799 | 16.544 | -22.6% | 0.3% | 0.9% | 2012223 |
| coroutine/resume | 21.053 | 22.087 | -4.7% | 1.2% | 0.7% | 80000200000 |
| coroutine/wrap | 22.688 | 22.649 | +0.2% | 1.2% | 0.4% | 320000400000 |
| ffi/alloc | 22.382 | 22.390 | -0.0% | 0.1% | 0.0% | 2400024000000 |
| ffi/cast | 19.164 | 19.147 | +0.1% | 0.8% | 0.1% | 2000980000000 |
| ffi/copy | 18.691 | 18.671 | +0.1% | 0.3% | 0.5% | 386562440 |
| ffi/copy_big | 16.616 | 16.658 | -0.3% | 0.7% | 1.7% | 49330201 |
| ffi/copy_str | 18.687 | 18.688 | -0.0% | 0.9% | 0.1% | 461363675 |
| ffi/fill | 20.120 | 20.102 | +0.1% | 1.2% | 0.4% | 571492261 |
| ffi/fill_big | 16.837 | 16.837 | +0.0% | 0.8% | 0.2% | 50799146 |
| ffi/memcpy | 20.582 | 20.283 | +1.5% | 0.2% | 0.4% | 120 |
| ffi/string | 16.832 | 19.735 | -14.7% | 2.2% | 3.5% | 335750000 |
| ffi/struct_sum | 17.027 | 16.998 | +0.2% | 0.5% | 0.5% | 1200000000000 |
| ffi/typeof | 22.390 | 22.387 | +0.0% | 0.0% | 0.0% | 54000000 |
| ffi/xof | 22.394 | 22.390 | +0.0% | 0.1% | 0.1% | 192000000 |
| fmt/char | 25.430 | 25.736 | -1.2% | 0.1% | 1.0% | 133997300 |
| fmt/int | 20.603 | 25.260 | -18.4% | 0.2% | 1.0% | 4215240 |
| fmt/str | 22.405 | 23.410 | -4.3% | 0.7% | 0.3% | 18125000 |
| io/flush | 47.061 | 47.147 | -0.2% | 0.1% | 0.3% | 7200000 |
| io/write | 48.001 | 48.063 | -0.1% | 0.2% | 0.4% | 28800000 |
| iter/ipairs | 23.505 | 23.579 | -0.3% | 0.7% | 0.4% | 12500012500000 |
| iter/next | 19.960 | 19.394 | +2.9% | 1.8% | 0.7% | 64000800000 |
| iter/pairs | 21.009 | 20.960 | +0.2% | 0.5% | 0.7% | 400002000000 |
| math/clamp | 28.008 | 28.001 | +0.0% | 0.1% | 0.0% | 604800000 |
| math/ldexp | 22.395 | 22.397 | -0.0% | 0.1% | 0.2% | 920700000 |
| math/pow | 22.540 | 22.461 | +0.4% | 0.4% | 0.1% | 104857500000 |
| math/random | 18.697 | 18.696 | +0.0% | 0.0% | 0.2% | 2001687077 |
| math/round | 29.868 | 29.860 | +0.0% | 0.1% | 0.1% | 96000008000000 |
| math/sqrt | 33.912 | 33.943 | -0.1% | 0.1% | 0.1% | 5329332000 |
| numeric/bit_mix | 23.321 | 23.319 | +0.0% | 0.1% | 0.1% | 377065184 |
| numeric/float_mix | 20.674 | 20.676 | -0.0% | 0.1% | 0.1% | 125000011250000 |
| numeric/int_sum | 18.674 | 18.685 | -0.1% | 0.1% | 0.2% | 400000020000000 |
| oop/arith | 15.713 | 15.702 | +0.1% | 0.3% | 0.5% | 16800000 |
| oop/chain | 16.783 | 16.790 | -0.0% | 0.1% | 0.1% | 60000000 |
| oop/method | 19.434 | 19.435 | -0.0% | 0.1% | 0.1% | 46080028800000 |
| pattern/gmatch | 20.882 | 22.409 | -6.8% | 1.9% | 2.4% | 1200000 |
| pattern/gsub | 19.100 | 21.755 | -12.2% | 1.5% | 1.4% | 1011850 |
| pattern/match | 13.285 | 18.368 | -27.7% | 1.1% | 0.8% | 432700 |
| raw/access | 20.353 | 20.332 | +0.1% | 0.2% | 0.3% | 156000000 |
| raw/equal | 19.507 | 19.470 | +0.2% | 0.3% | 0.6% | 1500000 |
| refl/debug_getmetatable | 26.028 | 24.787 | +5.0% | 1.1% | 0.4% | 21000000 |
| refl/getfenv | 37.328 | 37.302 | +0.1% | 0.0% | 0.1% | 10000110000000 |
| refl/getmetatable | 28.731 | 28.692 | +0.1% | 7.8% | 0.6% | 70000000 |
| refl/setmetatable | 22.391 | 22.382 | +0.0% | 0.0% | 0.0% | 72000042000000 |
| refl/type | 37.353 | 36.924 | +1.2% | 0.4% | 0.7% | 12000000 |
| strfast/byte | 28.187 | 29.140 | -3.3% | 0.0% | 0.1% | 2970000000 |
| strfast/byte_neg | 26.380 | 27.261 | -3.2% | 0.2% | 0.3% | 2376000000 |
| strfast/bytes | 22.563 | 23.496 | -4.0% | 0.1% | 0.1% | 2375992872 |
| strfast/char | 28.355 | 29.397 | -3.5% | 1.5% | 0.1% | 253499944 |
| strfast/rep | 1.120 | 35.694 | -96.9% | 0.1% | 0.4% | 20400000 |
| strfast/rep_sep | 0.835 | 19.437 | -95.7% | 1.4% | 0.6% | 12250000 |
| strfast/sub | 32.439 | 37.892 | -14.4% | 3.5% | 2.6% | 311999980 |
| string/concat | 22.866 | 26.255 | -12.9% | 1.3% | 0.6% | 4735200 |
| string/find | 21.000 | 21.732 | -3.4% | 0.5% | 0.6% | 12000000 |
| string/format | 19.814 | 24.254 | -18.3% | 0.8% | 0.6% | 3866680 |
| strops/lower | 25.677 | 28.192 | -8.9% | 0.0% | 7.6% | 275400000 |
| strops/reverse | 24.815 | 24.685 | +0.5% | 0.4% | 0.2% | 232800000 |
| strops/upper | 25.618 | 25.774 | -0.6% | 0.1% | 0.6% | 198600000 |
| table/alloc_sum | 37.332 | 37.345 | -0.0% | 0.1% | 0.1% | 2000040000000 |
| table/array_sum | 28.364 | 28.370 | -0.0% | 0.3% | 0.3% | 200010000000 |
| table/concat_bounds | 18.170 | 37.475 | -51.5% | 0.6% | 0.2% | 8710800 |
| table/concat_num | 17.445 | 42.760 | -59.2% | 3.8% | 0.4% | 8933580 |
| table/concat_sepnum | 18.210 | 37.663 | -51.7% | 3.0% | 2.3% | 8711440 |
| table/hash_sum | 41.349 | 43.421 | -4.8% | 1.0% | 2.0% | 800400000 |
| table/insert_remove | 27.548 | 27.578 | -0.1% | 0.5% | 0.5% | 360018000200000 |
| table/new | 18.666 | 18.676 | -0.1% | 0.1% | 0.1% | 200000010000000 |
| table/new_var | 0.565 | 26.650 | -97.9% | 1.4% | 1.4% | 180000300000 |
| table/reuse | 23.717 | 23.807 | -0.4% | 0.3% | 0.7% | 14403600000 |
| unpack/spread | 22.398 | 22.404 | -0.0% | 0.2% | 0.1% | 1500057000000 |
| unpack/window | 23.512 | 23.507 | +0.0% | 0.1% | 0.1% | 2941096200000 |

## Phase 45: two-digit decimal writers (2026-12-14)

`lj_strfmt_wint()` is the main int32_t-to-decimal writer: `tostring()` of an
integer, `buffer:put(number)`, `table.concat()` of a numeric array and the
integer part of the phase-44 `k/8` fast path all end up there. Its
fixed-width sibling `lj_strfmt_wuint9()` writes the base-1e9 chunks of the
generic `%e`/`%f`/`%g` pipeline, so it backs every `%.Nf` conversion. Both
extracted one digit per constant-multiply step; `lj_strfmt_wuint9()` did it
eight times per 9-digit chunk.

Both now index a 200-byte `"00"`..`"99"` table (`lj_strfmt_digits2`) and store
two digits per step (`memcpy` of the pair, which the compiler folds into one
16-bit load and store). `lj_strfmt_wint()` additionally splits the value at
1e4 and writes the low four digits with a zero-padded pair writer, so the two
halves have independent dependency chains instead of one serial division by
100 per digit pair. The digit count is no longer computed at all: the 1e4
split decides the width, and the 1-2, 3-4 and 5-10 digit cases are pure
branches.

### A rejected variant

The first version computed the digit count up front (`lj_fls` plus a
threshold table) and wrote pairs backwards. It was faster for 5-10 digit
values but `tostring(0..99)` regressed 15.0 -> 18.0 ns; the 1e4 split with a
direct 2-digit store brings that back to 15.0 ns while keeping the
larger-value win. The micro-A/B (`tostring` over a 20k-value array,
`table.concat` of that array, a `buffer:put(i)` loop and a `%.1f` loop) then
reads: `buf:put` 5.82 -> 4.89 ns, `buf:putf` 35.6 -> 30.9 ns, `tostring`
40.8 -> 39.9 ns, `concat` 217 -> 211 us.

### Deterministic checks

- A 540,554-line formatting corpus is byte-identical to the pre-change build:
  every int32 digit-count boundary, all values in +-10000, 50k random int32
  values, `%d`/`%i`/`%010d`/`%15d`/`%-15d`, and for `lj_strfmt_wuint9()`
  `%.1f`/`%.3f`/`%.9f`/`%.17f`/`%.14g`/`%.6e`/`%.9e`/`%a` plus `tostring()` on
  exact and random magnitudes and a stride sweep over all 9-digit fractions.
- `-jdump=i` over `tostring`, `table.concat` of half-integers and
  `buffer:putf("%d,%s,%.1f;")` produces the same 12 traces and identical IR
  (only the timing line differs). `-jv` trace counts for all 24 benchmark
  files are identical to the pre-change build in all three full-suite rounds,
  with no unretried abort (one finalizer-induced, immediately retried abort in
  `buffer.lua` in one report of each build; the gate's accepted shape).
- `test/regression/tests/test_intwriter.lua` (22 assertions) models
  `lj_strfmt_wint()` with repeated div/mod over every digit boundary, all
  values in +-10000 and 30k xorshift int32 values, through `tostring`,
  `%s`/`%d`, concatenation, `table.concat` and `buffer:put`. It models
  `lj_strfmt_wuint9()` with exact finite binary-fraction expansions
  (`m/2^k == m*5^k/10^k`) for `%.3f`/`%.6f`/`%.9f`, checks `%.1f`
  half-integers, `-0.0`, and JIT/interpreter parity.

### Same-runner A/B

Three interleaved full-suite rounds of the pre-change build and this build at
equal-length install paths (all 103 checksums identical). Every row that
actually formats integers moved; rows >=1%:

| Benchmark | base (ms) | this build (ms) | delta |
| --- | ---: | ---: | ---: |
| buffer/put | 24.994 | 23.803 | -4.8% |
| buffer/putf | 26.021 | 23.931 | -8.0% |
| conv/tonumber | 21.541 | 20.948 | -2.8% |
| conv/tostring | 17.920 | 17.213 | -3.9% |
| conv/tostring_kinds | 12.640 | 12.129 | -4.0% |
| pattern/gsub | 19.433 | 19.087 | -1.8% |
| string/concat | 22.741 | 21.983 | -3.3% |
| string/format | 19.512 | 18.139 | -7.0% |
| table/concat_bounds | 17.586 | 17.122 | -2.6% |
| table/concat_sepnum | 17.667 | 17.252 | -2.3% |
| table/hash_sum | 41.079 | 40.331 | -1.8% |
| **geometric mean (103 rows)** | | | **-0.18%** |

`table/concat_num` (+0.2%) and `fmt/int` (+0.2%) are flat: the first is
dominated by the `k/8` fraction writer, the second formats through
`lj_strfmt_putfxint()`, which has its own reverse base-conversion writer and
never calls `lj_strfmt_wint()`. Three unrelated rows move with process
layout, not with this change: `algorithms/matmul` +7.1% (base spread 10.2%,
this build 4.1%; against upstream it is +5.0%), `refl/getmetatable` +10.4%
(10.1%/9.4%; against upstream -0.1%) and `pattern/gmatch` +1.4%
(1.9%/1.4%; against upstream -7.5%). None of them formats a number.

`./check.sh` passes: 49 regression files, the unit suite and the external
corpus at 505/508 (3 known failures).

## Upstream comparison, phase 45 (2026-12-14)

Re-measured after phases 44b fixing the `buffer/putf` regression and 45
changing the decimal writers. Pristine upstream `b82d612` was cloned and
built with plain `make`; the pre-change build (`339f81c`) and this build were
installed at equal-length paths (28 bytes) with their sibling `jit/`
directories, and `bench/run_bench.sh` (`RUNS=5`, all 24 files, 103
benchmarks) ran three times per build in rotated order (u/b/m, b/m/u, m/u/b).
The table reports the median of the three report medians per build at
3-decimal resolution; `spread` is that build's own max-min over its three
medians. 9 reports total, no benchmark rerun individually.

### Result

- All **103 benchmarks produced the same checksum** on all three builds.
- Geometric mean of ours/upstream: **0.8386 (-16.14%)**.
- Median |delta|: **0.365%**; 61/103 within ±1%, 64/103 within ±2%.
- Total of the 103 medians: 2347.7 ms vs upstream 2612.6 ms (-10.14%); the
  pre-change build totals 2350.7 ms (-10.02%), so the delta from phase 45 is
  concentrated in the formatting rows above.
- `-jv`: between the pre-change build and this build, trace counts are identical for all 24 benchmark files in all 6 reports, and no abort is
  unretried. Against upstream, 23/24 files agree; `algorithms.lua` records 70
  traces vs upstream's 71 (with the same checksums), a pre-existing shape
  difference from the phase-42b table-shrink hysteresis, not from this phase.
  `buffer.lua` showed one finalizer-induced abort that was immediately retried
  in 1 of 3 pre-change and 1 of 3 this-build reports, none upstream.
- `-jdump=i`: the same 12 traces and instruction-identical IR for the
  `tostring`, `table.concat` half-integer and `buffer:putf` probes.

### The `buffer/putf` regression is fixed (phase 44b, `339f81c`)

The previous comparison found `buffer/putf` at 39.433 ms against upstream's
27.029 ms (+45.9%), because the G14 fast paths had been inlined into
`lj_strfmt_wfnum()` and perturbed the generic `%.Nf` path that `putf` uses.
`strfmt_g14()` now carries both fast paths out of line and is entered only
when `sf == STRFMT_G14`, leaving `lj_strfmt_wfnum()` with its upstream shape;
`test_putf_g14.lua` pins the output parity and the `%.Nf` IR count. Measured
with the current pair of binaries: the pre-change build is 26.021 ms, this
build 23.931 ms, upstream 26.889 ms, i.e. the regression is gone (and phase
45's two-digit fraction writer adds another -8%). The retained phase-43/44
wins are unchanged: `table/concat_num` -60.9%, `table/concat_bounds` -54.3%,
`table/concat_sepnum` -54.0%, `conv/tostring` -34.1% against upstream.

### Per-benchmark medians

| Benchmark | Ours (ms) | Upstream (ms) | Delta | Ours spread | Upstream spread | Checksum |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| algorithms/comparator_sort | 21.360 | 21.577 | -1.0% | 0.6% | 0.4% | 963484782 |
| algorithms/fib | 40.229 | 40.252 | -0.1% | 0.5% | 0.6% | 25000000 |
| algorithms/matmul | 17.528 | 16.695 | +5.0% | 4.1% | 3.1% | 5212 |
| algorithms/quicksort | 17.339 | 17.359 | -0.1% | 0.5% | 0.2% | 106426113807872 |
| algorithms/search | 25.584 | 25.610 | -0.1% | 0.1% | 0.3% | 59994 |
| algorithms/sieve | 31.629 | 32.359 | -2.3% | 22.3% | 6.8% | 216816 |
| bit/hex | 18.542 | 27.278 | -32.0% | 0.4% | 0.2% | 54308910816 |
| bit/mix | 28.256 | 28.283 | -0.1% | 0.4% | 0.2% | 343364547264 |
| bit/shift | 26.129 | 26.160 | -0.1% | 0.3% | 0.5% | 126242226395 |
| bit64/mix | 28.012 | 28.004 | +0.0% | 0.0% | 0.1% | 37665272586475 |
| bit64/shift | 28.007 | 28.004 | +0.0% | 0.2% | 0.2% | 225781289535667 |
| bit64/tohex | 20.144 | 29.657 | -32.1% | 0.5% | 0.8% | 31621301 |
| buffer/codec | 19.671 | 26.834 | -26.7% | 0.6% | 0.8% | 2565920000 |
| buffer/encbuf | 22.857 | 22.822 | +0.2% | 1.7% | 0.7% | 5002000000 |
| buffer/get | 30.322 | 36.321 | -16.5% | 0.7% | 0.3% | 412000000 |
| buffer/put | 23.803 | 24.935 | -4.5% | 0.4% | 0.4% | 26178776000 |
| buffer/putf | 23.931 | 26.889 | -11.0% | 4.5% | 0.9% | 3608759000 |
| buffer/ref | 32.461 | 32.343 | +0.4% | 0.3% | 0.3% | 337941120 |
| buffer/reserve | 29.274 | 32.900 | -11.0% | 6.6% | 0.3% | 7200012000000 |
| buffer/set | 28.288 | 31.419 | -10.0% | 2.0% | 1.5% | 285525000 |
| buffer/skip | 20.129 | 20.108 | +0.1% | 0.4% | 0.2% | 31992000000 |
| call/assert | 20.168 | 20.152 | +0.1% | 0.3% | 0.2% | 6480032400000 |
| call/pcall | 16.004 | 15.988 | +0.1% | 0.3% | 0.0% | 23520016800000 |
| call/tailcall | 15.788 | 15.781 | +0.0% | 0.5% | 0.1% | 8640007200000 |
| call/vararg | 20.952 | 20.930 | +0.1% | 0.2% | 0.3% | 46080144000000 |
| call/xpcall | 22.696 | 22.679 | +0.1% | 0.4% | 0.1% | 84000000 |
| cdata/arith | 20.811 | 20.830 | -0.1% | 0.3% | 0.5% | 256467208000000 |
| cdata/divmod | 14.984 | 26.187 | -42.8% | 0.4% | 0.4% | 23497125644211 |
| cdata/tonumber | 24.890 | 24.882 | +0.0% | 0.2% | 0.4% | 38388128 |
| closure/iterator | 18.330 | 18.205 | +0.7% | 2.5% | 1.0% | 17280014400000 |
| closure/upvalue | 22.431 | 22.430 | +0.0% | 0.2% | 0.2% | 24000000 |
| conv/tonumber | 20.948 | 30.073 | -30.3% | 0.3% | 0.1% | 450001500000 |
| conv/tostring | 17.213 | 26.110 | -34.1% | 0.2% | 0.3% | 1688895 |
| conv/tostring_kinds | 12.129 | 16.596 | -26.9% | 0.3% | 0.2% | 2012223 |
| coroutine/resume | 21.058 | 21.757 | -3.2% | 2.3% | 5.9% | 80000200000 |
| coroutine/wrap | 22.665 | 22.664 | +0.0% | 0.9% | 1.3% | 320000400000 |
| ffi/alloc | 22.392 | 22.398 | -0.0% | 0.2% | 0.3% | 2400024000000 |
| ffi/cast | 19.146 | 19.128 | +0.1% | 0.2% | 0.4% | 2000980000000 |
| ffi/copy | 18.746 | 18.676 | +0.4% | 0.6% | 0.7% | 386562440 |
| ffi/copy_big | 16.608 | 16.682 | -0.4% | 0.6% | 0.4% | 49330201 |
| ffi/copy_str | 18.689 | 18.685 | +0.0% | 0.2% | 0.2% | 461363675 |
| ffi/fill | 20.123 | 20.177 | -0.3% | 0.3% | 0.5% | 571492261 |
| ffi/fill_big | 16.187 | 16.819 | -3.8% | 0.2% | 0.2% | 50799146 |
| ffi/memcpy | 20.267 | 20.278 | -0.1% | 0.1% | 0.4% | 120 |
| ffi/string | 16.913 | 18.786 | -10.0% | 0.6% | 4.5% | 335750000 |
| ffi/struct_sum | 16.985 | 16.997 | -0.1% | 0.5% | 0.9% | 1200000000000 |
| ffi/typeof | 22.383 | 22.407 | -0.1% | 0.2% | 0.3% | 54000000 |
| ffi/xof | 22.399 | 22.401 | -0.0% | 0.4% | 0.1% | 192000000 |
| fmt/char | 25.454 | 25.888 | -1.7% | 0.8% | 0.3% | 133997300 |
| fmt/int | 20.584 | 25.302 | -18.6% | 0.1% | 0.3% | 4215240 |
| fmt/str | 22.426 | 23.394 | -4.1% | 0.3% | 0.5% | 18125000 |
| io/flush | 47.227 | 47.127 | +0.2% | 0.1% | 0.3% | 7200000 |
| io/write | 48.418 | 47.974 | +0.9% | 0.8% | 0.5% | 28800000 |
| iter/ipairs | 23.534 | 23.495 | +0.2% | 0.6% | 0.3% | 12500012500000 |
| iter/next | 19.922 | 19.205 | +3.7% | 1.1% | 1.1% | 64000800000 |
| iter/pairs | 20.980 | 20.899 | +0.4% | 0.5% | 0.1% | 400002000000 |
| math/clamp | 27.998 | 27.992 | +0.0% | 0.5% | 0.0% | 604800000 |
| math/ldexp | 22.457 | 22.405 | +0.2% | 0.4% | 0.1% | 920700000 |
| math/pow | 22.484 | 22.483 | +0.0% | 0.3% | 0.4% | 104857500000 |
| math/random | 18.723 | 18.704 | +0.1% | 0.4% | 0.1% | 2001687077 |
| math/round | 29.895 | 29.865 | +0.1% | 0.3% | 0.3% | 96000008000000 |
| math/sqrt | 33.973 | 33.936 | +0.1% | 0.3% | 0.0% | 5329332000 |
| numeric/bit_mix | 23.339 | 23.327 | +0.1% | 0.3% | 0.1% | 377065184 |
| numeric/float_mix | 20.707 | 20.731 | -0.1% | 0.3% | 0.3% | 125000011250000 |
| numeric/int_sum | 18.687 | 18.696 | -0.0% | 0.1% | 0.2% | 400000020000000 |
| oop/arith | 15.721 | 15.695 | +0.2% | 0.4% | 0.1% | 16800000 |
| oop/chain | 16.797 | 16.792 | +0.0% | 0.1% | 0.1% | 60000000 |
| oop/method | 19.460 | 19.466 | -0.0% | 0.3% | 0.3% | 46080028800000 |
| pattern/gmatch | 20.671 | 22.352 | -7.5% | 1.4% | 0.7% | 1200000 |
| pattern/gsub | 19.087 | 21.664 | -11.9% | 1.8% | 0.3% | 1011850 |
| pattern/match | 13.062 | 18.544 | -29.6% | 0.1% | 1.1% | 432700 |
| raw/access | 20.392 | 20.304 | +0.4% | 0.4% | 0.7% | 156000000 |
| raw/equal | 19.840 | 19.476 | +1.9% | 0.5% | 1.1% | 1500000 |
| refl/debug_getmetatable | 24.805 | 24.862 | -0.2% | 0.7% | 0.9% | 21000000 |
| refl/getfenv | 37.335 | 37.370 | -0.1% | 0.2% | 0.2% | 10000110000000 |
| refl/getmetatable | 28.807 | 28.834 | -0.1% | 9.4% | 9.0% | 70000000 |
| refl/setmetatable | 22.405 | 22.409 | -0.0% | 0.3% | 0.1% | 72000042000000 |
| refl/type | 36.800 | 36.972 | -0.5% | 1.4% | 0.8% | 12000000 |
| strfast/byte | 28.215 | 29.123 | -3.1% | 0.2% | 0.2% | 2970000000 |
| strfast/byte_neg | 26.341 | 27.272 | -3.4% | 0.4% | 0.6% | 2376000000 |
| strfast/bytes | 22.575 | 23.508 | -4.0% | 0.3% | 0.2% | 2375992872 |
| strfast/char | 28.272 | 29.409 | -3.9% | 0.6% | 0.3% | 253499944 |
| strfast/rep | 1.121 | 35.983 | -96.9% | 0.4% | 6.4% | 20400000 |
| strfast/rep_sep | 0.828 | 19.499 | -95.8% | 1.3% | 0.6% | 12250000 |
| strfast/sub | 32.318 | 38.039 | -15.0% | 2.6% | 2.2% | 311999980 |
| string/concat | 21.983 | 26.268 | -16.3% | 0.9% | 0.6% | 4735200 |
| string/find | 20.857 | 22.084 | -5.6% | 0.7% | 0.3% | 12000000 |
| string/format | 18.139 | 24.206 | -25.1% | 0.9% | 0.7% | 3866680 |
| strops/lower | 25.637 | 26.286 | -2.5% | 0.2% | 0.4% | 275400000 |
| strops/reverse | 24.786 | 24.821 | -0.1% | 0.2% | 0.8% | 232800000 |
| strops/upper | 25.659 | 25.855 | -0.8% | 0.1% | 0.2% | 198600000 |
| table/alloc_sum | 37.386 | 37.406 | -0.1% | 0.2% | 0.3% | 2000040000000 |
| table/array_sum | 28.391 | 28.358 | +0.1% | 0.4% | 0.2% | 200010000000 |
| table/concat_bounds | 17.122 | 37.449 | -54.3% | 0.4% | 0.5% | 8710800 |
| table/concat_num | 16.686 | 42.706 | -60.9% | 2.5% | 0.7% | 8933580 |
| table/concat_sepnum | 17.252 | 37.502 | -54.0% | 2.9% | 0.5% | 8711440 |
| table/hash_sum | 40.331 | 43.457 | -7.2% | 1.8% | 0.6% | 800400000 |
| table/insert_remove | 27.440 | 27.471 | -0.1% | 0.7% | 0.5% | 360018000200000 |
| table/new | 18.681 | 18.743 | -0.3% | 0.1% | 0.5% | 200000010000000 |
| table/new_var | 0.566 | 26.619 | -97.9% | 0.2% | 1.1% | 180000300000 |
| table/reuse | 23.732 | 23.858 | -0.5% | 0.4% | 1.0% | 14403600000 |
| unpack/spread | 22.441 | 22.408 | +0.1% | 0.4% | 0.3% | 1500057000000 |
| unpack/window | 23.581 | 23.559 | +0.1% | 0.4% | 0.4% | 2941096200000 |

## Phase 46: Pattern matcher prefix scans (2026-12-14)

The pattern entry points retried `match()` at every input byte, so a pattern
like `x(%d+)` paid a full `classend()` + `singlematch()` + recursion setup even
where the first literal could not match. `string.gmatch("(%a+)=(%d+)")` paid
two recursive `match()` calls per non-alpha byte, and `max_expand()` called
`match_class()` for every digit of every number.

`str_find_aux()`, `string_gmatch_aux()` and `string_gsub()` now compute a
`PatternPrefix` once per call. It skips zero-width leading captures, finds the
first item that consumes input with `classend()`, and accepts it only when it
is mandatory: an item followed by `?`, `*` or `-` may match empty, and `%b`,
`%f`, `$`, `)` and backreferences `%1`-`%9` are left to the original matcher.
A literal prefix is located with `memchr()`; a `%` class or `[...]` prefix is
located with `singlematch()`. `gsub()` copies each skipped run with one
`luaL_addlstring()` instead of one `luaL_addchar()` per byte.

`max_expand()` has direct loops for `.` (the whole rest of the source) and for
the frequent lowercase classes `%a %c %d %g %l %p %s %u %w %x`, which test the
`lj_char_bits` table instead of entering `match_class()`. Literal items skip
`classend()`/`singlematch()` in `match()` itself. In the replacement string,
`%N` now copies the captured bytes straight into the buffer instead of
interning the substring with `push_onecapture()` and copying it back with
`luaL_addvalue()`; position captures still take the stack/value path because
their replacement is a number.

### Same-runner A/B

Three interleaved full-suite rounds of the pre-change build and this build at
equal-length install paths (all 103 checksums identical, all 24 `-jv` trace
counts identical in every round). Rows that moved by >=1%:

| Benchmark | base (ms) | this build (ms) | delta |
| --- | ---: | ---: | ---: |
| pattern/gsub | 18.850 | 14.182 | -24.8% |
| pattern/gmatch | 20.723 | 16.118 | -22.2% |
| pattern/match | 13.144 | 12.193 | -7.2% |
| table/concat_num | 16.643 | 16.379 | -1.6% |
| coroutine/resume | 21.353 | 21.036 | -1.5% |
| algorithms/matmul | 17.190 | 17.382 | +1.1% |
| buffer/codec | 19.685 | 21.148 | +7.4% |
| buffer/putf | 23.620 | 25.209 | +6.7% (bimodal) |
| **geometric mean (103 rows)** | | | **-0.51%** |

Totals are 2346.3 ms -> 2338.1 ms (-0.35%). `buffer/codec` is the one persistent
non-pattern shift: it never calls the string library (it encodes/decodes a
number table through `lj_serialize.c`), and five focused rounds read
19.54-19.68 ms for the base build against 21.06-21.24 ms here, i.e. the new
1.2 KB in `lib_string.o` moves the serializer code to a different offset. Five
focused `buffer.lua` rounds put `buffer/putf` at 23.6-28.4 ms on *both* builds
(the known process-level bimodality), so its suite median is noise.
`buffer/reserve` is 29.1-30.2 ms on both builds.

### Deterministic checks

- All 103 benchmark checksums are identical; the benchmark gate passes and
  every `-jv` file has the same trace count as the pre-change build in all
  three rounds. One finalizer-induced `buffer.lua` abort appears in one opt
  round (and not the base round); like earlier phases it is immediately
  retried, and trace counts still match.
- `-jdump=i` over a probe that runs `gsub`, `find` and `gmatch` produces the
  same seven traces and instruction-identical IR (modulo addresses and string
  hash slots, which are seeded per process).
- `test/regression/tests/test_pattern_scan.lua` (33 assertions) pins literal
  and class prefix scans, start indices, `*`/`?`/`-` empty-capable items,
  backreferences, frontier/balanced matches, bracket ranges and escapes,
  `%0`/`%%`/`%1` replacements, position captures, anchors, empty inputs and
  JIT/interpreter parity.
- A 30,000-case differential corpus of random patterns over
  `abcx01%[]^$().*+-?=z_` (including malformed patterns) and random sources
  produces byte-identical `find`/`gsub`/`gmatch` results and errors on the
  pre-change and current builds.
- `./check.sh` passes: 50 regression files, the unit suite and the external
  corpus at 505/508 (3 known failures).

## Upstream comparison, phase 46 (2026-12-14)

Pristine upstream `b82d612` (the current upstream `HEAD`) was cloned and built
with plain `make`; the current build was installed at an equal-length path
(`/tmp/opencode/upstrm` and `/tmp/opencode/current`) with its sibling `jit/`
directory. `bench/run_bench.sh` (`RUNS=5`, all 24 files, 103 benchmarks) ran
three interleaved rounds per build. Each cell is the median of that build's
three report medians at 3-decimal resolution; `spread` is the build's own
max-min over the three medians.

### Result

- All **103 benchmarks produced the same checksum** on both builds.
- Geometric mean of ours/upstream: **0.8319 (-16.81%)**.
- Median |delta|: **0.258%**; 60/103 within ±1%, 65/103 within ±2%.
- Total of the 103 medians: 2333.968 ms vs upstream 2613.643 ms (-10.70%).
- `-jv`: between the pre-change build and this build, trace counts are identical for all 24 benchmark files
  in all rounds, with no unretried abort. Against upstream, 23/24 files agree in all three rounds (`algorithms.lua`
  records 70 traces vs upstream's 71, the pre-existing phase-42b table-shrink
  shape difference); `raw.lua` differed by one transient trace in one upstream
  round only. Checksums are identical everywhere.
- `./check.sh` passes as listed above.

### Per-benchmark medians

| Benchmark | Ours (ms) | Upstream (ms) | Delta | Ours spread | Upstream spread | Checksum |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| algorithms/comparator_sort | 21.459 | 21.621 | -0.7% | 0.1% | 0.2% | 963484782 |
| algorithms/fib | 40.231 | 40.220 | +0.0% | 0.1% | 0.2% | 25000000 |
| algorithms/matmul | 16.393 | 16.633 | -1.4% | 0.1% | 0.9% | 5212 |
| algorithms/quicksort | 17.338 | 17.322 | +0.1% | 0.1% | 0.0% | 106426113807872 |
| algorithms/search | 25.555 | 25.547 | +0.0% | 0.0% | 0.0% | 59994 |
| algorithms/sieve | 31.873 | 31.528 | +1.1% | 1.1% | 1.7% | 216816 |
| bit/hex | 18.528 | 27.295 | -32.1% | 0.0% | 0.2% | 54308910816 |
| bit/mix | 28.244 | 28.313 | -0.2% | 0.0% | 0.1% | 343364547264 |
| bit/shift | 26.121 | 26.131 | -0.0% | 0.0% | 0.0% | 126242226395 |
| bit64/mix | 27.991 | 28.000 | -0.0% | 0.0% | 0.1% | 37665272586475 |
| bit64/shift | 27.998 | 28.009 | -0.0% | 0.0% | 0.0% | 225781289535667 |
| bit64/tohex | 20.198 | 29.553 | -31.7% | 0.1% | 0.1% | 31621301 |
| buffer/codec | 21.148 | 27.170 | -22.2% | 0.4% | 1.7% | 2565920000 |
| buffer/encbuf | 23.175 | 23.012 | +0.7% | 0.2% | 0.3% | 5002000000 |
| buffer/get | 30.359 | 36.417 | -16.6% | 0.2% | 0.4% | 412000000 |
| buffer/put | 23.775 | 24.969 | -4.8% | 0.1% | 0.2% | 26178776000 |
| buffer/putf | 25.097 | 26.996 | -7.0% | 4.3% | 0.3% | 3608759000 |
| buffer/ref | 32.286 | 32.296 | -0.0% | 0.2% | 0.1% | 337941120 |
| buffer/reserve | 29.162 | 32.940 | -11.5% | 0.1% | 1.9% | 7200012000000 |
| buffer/set | 28.219 | 31.403 | -10.1% | 0.6% | 0.2% | 285525000 |
| buffer/skip | 20.108 | 20.111 | -0.0% | 0.0% | 0.0% | 31992000000 |
| call/assert | 20.151 | 20.165 | -0.1% | 0.0% | 0.0% | 6480032400000 |
| call/pcall | 15.985 | 15.996 | -0.1% | 0.0% | 0.0% | 23520016800000 |
| call/tailcall | 15.783 | 15.790 | -0.0% | 0.0% | 0.0% | 8640007200000 |
| call/vararg | 20.918 | 20.931 | -0.1% | 0.0% | 0.0% | 46080144000000 |
| call/xpcall | 22.663 | 22.711 | -0.2% | 0.0% | 0.1% | 84000000 |
| cdata/arith | 20.800 | 20.800 | +0.0% | 0.0% | 0.0% | 256467208000000 |
| cdata/divmod | 14.947 | 26.178 | -42.9% | 0.0% | 0.0% | 23497125644211 |
| cdata/tonumber | 24.895 | 24.885 | +0.0% | 0.0% | 0.0% | 38388128 |
| closure/iterator | 18.188 | 18.235 | -0.3% | 0.2% | 0.1% | 17280014400000 |
| closure/upvalue | 22.423 | 22.420 | +0.0% | 0.0% | 0.0% | 24000000 |
| conv/tonumber | 20.983 | 30.118 | -30.3% | 0.1% | 0.7% | 450001500000 |
| conv/tostring | 17.166 | 26.065 | -34.1% | 0.1% | 0.7% | 1688895 |
| conv/tostring_kinds | 12.049 | 16.678 | -27.8% | 0.0% | 0.3% | 2012223 |
| coroutine/resume | 21.270 | 22.401 | -5.0% | 0.6% | 0.4% | 80000200000 |
| coroutine/wrap | 22.641 | 22.745 | -0.5% | 0.3% | 0.4% | 320000400000 |
| ffi/alloc | 22.390 | 22.382 | +0.0% | 0.0% | 0.0% | 2400024000000 |
| ffi/cast | 19.141 | 19.132 | +0.0% | 0.1% | 0.1% | 2000980000000 |
| ffi/copy | 18.678 | 18.685 | -0.0% | 0.0% | 0.0% | 386562440 |
| ffi/copy_big | 16.630 | 16.612 | +0.1% | 0.0% | 0.2% | 49330201 |
| ffi/copy_str | 18.659 | 18.653 | +0.0% | 0.0% | 0.0% | 461363675 |
| ffi/fill | 20.085 | 20.078 | +0.0% | 0.0% | 0.0% | 571492261 |
| ffi/fill_big | 16.173 | 16.839 | -4.0% | 0.0% | 0.0% | 50799146 |
| ffi/memcpy | 20.255 | 20.577 | -1.6% | 0.0% | 0.1% | 120 |
| ffi/string | 16.829 | 19.349 | -13.0% | 0.0% | 0.5% | 335750000 |
| ffi/struct_sum | 16.962 | 16.965 | -0.0% | 0.0% | 0.1% | 1200000000000 |
| ffi/typeof | 22.387 | 22.383 | +0.0% | 0.0% | 0.0% | 54000000 |
| ffi/xof | 22.389 | 22.386 | +0.0% | 0.0% | 0.0% | 192000000 |
| fmt/char | 25.336 | 25.692 | -1.4% | 0.0% | 0.3% | 133997300 |
| fmt/int | 20.625 | 25.286 | -18.4% | 0.0% | 0.1% | 4215240 |
| fmt/str | 22.372 | 23.381 | -4.3% | 0.0% | 0.0% | 18125000 |
| io/flush | 47.064 | 47.107 | -0.1% | 0.1% | 0.7% | 7200000 |
| io/write | 47.961 | 47.964 | -0.0% | 0.1% | 0.2% | 28800000 |
| iter/ipairs | 23.484 | 23.458 | +0.1% | 0.1% | 0.1% | 12500012500000 |
| iter/next | 19.798 | 19.193 | +3.2% | 0.1% | 0.0% | 64000800000 |
| iter/pairs | 20.875 | 20.843 | +0.2% | 0.0% | 0.1% | 400002000000 |
| math/clamp | 27.984 | 27.993 | -0.0% | 0.0% | 0.0% | 604800000 |
| math/ldexp | 22.390 | 22.398 | -0.0% | 0.0% | 0.0% | 920700000 |
| math/pow | 22.490 | 22.444 | +0.2% | 0.1% | 0.0% | 104857500000 |
| math/random | 18.694 | 18.710 | -0.1% | 0.0% | 0.0% | 2001687077 |
| math/round | 29.855 | 29.861 | -0.0% | 0.0% | 0.0% | 96000008000000 |
| math/sqrt | 33.913 | 33.908 | +0.0% | 0.0% | 0.0% | 5329332000 |
| numeric/bit_mix | 23.304 | 23.307 | -0.0% | 0.0% | 0.0% | 377065184 |
| numeric/float_mix | 20.672 | 20.677 | -0.0% | 0.0% | 0.0% | 125000011250000 |
| numeric/int_sum | 18.677 | 18.674 | +0.0% | 0.0% | 0.0% | 400000020000000 |
| oop/arith | 15.682 | 15.694 | -0.1% | 0.0% | 0.0% | 16800000 |
| oop/chain | 16.784 | 16.784 | +0.0% | 0.0% | 0.0% | 60000000 |
| oop/method | 19.424 | 19.424 | +0.0% | 0.0% | 0.0% | 46080028800000 |
| pattern/gmatch | 16.514 | 22.280 | -25.9% | 0.7% | 0.5% | 1200000 |
| pattern/gsub | 14.187 | 22.278 | -36.3% | 0.1% | 0.3% | 1011850 |
| pattern/match | 12.149 | 18.701 | -35.0% | 0.1% | 0.0% | 432700 |
| raw/access | 20.295 | 20.290 | +0.0% | 0.0% | 0.0% | 156000000 |
| raw/equal | 19.762 | 19.386 | +1.9% | 0.2% | 0.1% | 1500000 |
| refl/debug_getmetatable | 24.831 | 24.851 | -0.1% | 0.1% | 0.1% | 21000000 |
| refl/getfenv | 37.313 | 37.307 | +0.0% | 0.0% | 0.0% | 10000110000000 |
| refl/getmetatable | 25.827 | 28.698 | -10.0% | 0.6% | 2.3% | 70000000 |
| refl/setmetatable | 22.387 | 22.386 | +0.0% | 0.0% | 0.0% | 72000042000000 |
| refl/type | 36.976 | 36.865 | +0.3% | 0.3% | 0.2% | 12000000 |
| strfast/byte | 28.138 | 29.100 | -3.3% | 0.0% | 0.0% | 2970000000 |
| strfast/byte_neg | 26.278 | 27.248 | -3.6% | 0.0% | 0.1% | 2376000000 |
| strfast/bytes | 22.511 | 23.478 | -4.1% | 0.0% | 0.0% | 2375992872 |
| strfast/char | 28.420 | 29.517 | -3.7% | 0.5% | 0.3% | 253499944 |
| strfast/rep | 1.121 | 35.654 | -96.9% | 0.0% | 0.1% | 20400000 |
| strfast/rep_sep | 0.832 | 19.567 | -95.7% | 0.0% | 0.1% | 12250000 |
| strfast/sub | 32.232 | 37.531 | -14.1% | 0.2% | 1.5% | 311999980 |
| string/concat | 22.031 | 26.019 | -15.3% | 0.3% | 0.4% | 4735200 |
| string/find | 20.838 | 22.199 | -6.1% | 0.0% | 0.2% | 12000000 |
| string/format | 18.233 | 24.177 | -24.6% | 0.2% | 0.2% | 3866680 |
| strops/lower | 25.660 | 28.207 | -9.0% | 0.2% | 0.1% | 275400000 |
| strops/reverse | 24.796 | 24.732 | +0.3% | 0.1% | 0.1% | 232800000 |
| strops/upper | 25.669 | 25.824 | -0.6% | 0.0% | 0.1% | 198600000 |
| table/alloc_sum | 37.328 | 37.330 | -0.0% | 0.0% | 0.0% | 2000040000000 |
| table/array_sum | 28.372 | 28.283 | +0.3% | 0.1% | 0.1% | 200010000000 |
| table/concat_bounds | 17.069 | 37.410 | -54.4% | 0.0% | 0.1% | 8710800 |
| table/concat_num | 16.317 | 42.583 | -61.7% | 0.4% | 0.2% | 8933580 |
| table/concat_sepnum | 17.234 | 37.499 | -54.0% | 0.4% | 0.1% | 8711440 |
| table/hash_sum | 40.299 | 43.417 | -7.2% | 0.5% | 0.4% | 800400000 |
| table/insert_remove | 27.406 | 27.483 | -0.3% | 0.2% | 0.1% | 360018000200000 |
| table/new | 18.672 | 18.676 | -0.0% | 0.0% | 0.0% | 200000010000000 |
| table/new_var | 0.564 | 26.590 | -97.9% | 0.0% | 0.2% | 180000300000 |
| table/reuse | 23.715 | 23.734 | -0.1% | 0.0% | 0.0% | 14403600000 |
| unpack/spread | 22.408 | 22.395 | +0.1% | 0.0% | 0.0% | 1500057000000 |
| unpack/window | 23.502 | 23.505 | -0.0% | 0.0% | 0.0% | 2941096200000 |

## Phase 47: Inline short-string payload copy (2026-12-14)

`lj_str_alloc()` finished every new interned string with a 4-byte
terminator/padding clear followed by `memcpy(strdatawr(s), str, len)`. The
clear is one instruction, but `memcpy()` with a variable length is a libc call
in every supported compiler, so every new string paid a call, a PLT hop and a
size dispatch. That is the allocation part of `lj_str_new`, which phase 46's
profile put at 15.6% of the macro workload and 6.9% of the suite, and it is
paid exactly by the workloads that intern a lot: number formatting
(`tostring`, `string.format("%d")`, `"k" .. i`), `string.sub`, `string.char`,
`table.concat` and the buffer writers.

`str_copy()` now copies payloads up to 32 bytes with overlapping unaligned
limbs instead of calling out:

- 8..16 bytes: one 64-bit limb at `0`, one at `len-8` (the block holds at
  least `(len+4) & ~3` payload bytes, so the trailing limb is inside it),
- 17..32 bytes: four limbs at `0`, `8`, `len-16`, `len-8`, which cover the
  payload with two full head limbs and two overlapping tail limbs,
- 4..7 bytes: two 32-bit limbs at `0` and `len-4`,
- 2..3 bytes: two 16-bit limbs at `0` and `len-2`,
- 1 byte: a single byte,
- longer strings keep the `memcpy()` call.

Every load stays inside the caller's `[str, str+len)` range - the source is
often an `ffi` buffer, an SBuf or a stack buffer, not a NUL-terminated Lua
string - and every store stays inside the freshly allocated block. The
terminator/padding clear still runs first, so the copy only overwrites payload
bytes it also writes; the last payload byte can never eat the terminator.
`lj_getu64()` is the unaligned 64-bit load (built from two 32-bit loads where
`LUAJIT_NO_UNALIGNED` forbids it, in which case `str_copy()` is a plain
`memcpy()` for the whole range).

The payload of a new string is not observable through the intern table: any
lookup compares `len` bytes, and the terminator and padding are written by the
same clear as before, so `lj_str_new` results, identity, hashes, `sid`s and
`g->gc.total` accounting are unchanged. The change is one C function called
from one place; the JIT/recorder is untouched.

### Same-runner A/B

Six interleaved full-suite rounds of the phase-46 build (`22c020a`) and this
build at equal-length install paths, same bench files, same `LUA_PATH`. Each
cell is the **minimum of the six rounds**: single rows on this shared runner
are bimodal (phase 46's `buffer/putf`), and min-of-rounds does not lock onto a
slow mode the way a median of three rounds can. All 103 checksums are
identical (the harness fails the run on a checksum change) and `-jv` trace
counts match in all 24 files.

| Benchmark | base (ms) | this build (ms) | delta |
| --- | ---: | ---: | ---: |
| buffer/put | 15.456 | 14.584 | -5.6% |
| table/concat_bounds | 12.388 | 11.838 | -4.4% |
| fmt/int | 16.908 | 16.388 | -3.1% |
| string/format | 11.813 | 11.452 | -3.1% |
| table/concat_sepnum | 12.212 | 11.871 | -2.8% |
| conv/tostring | 13.530 | 13.212 | -2.4% |
| strfast/char | 24.695 | 24.139 | -2.3% |
| string/concat | 18.038 | 17.637 | -2.2% |
| buffer/encbuf | 18.061 | 17.675 | -2.1% |
| pattern/match | 9.218 | 9.027 | -2.1% |
| bit/hex | 14.408 | 14.118 | -2.0% |
| table/concat_num | 11.496 | 11.276 | -1.9% |
| bit64/tohex | 15.756 | 15.478 | -1.8% |
| buffer/codec | 16.507 | 16.269 | -1.4% |
| algorithms/sieve | 37.339 | 36.871 | -1.3% |
| table/hash_sum | 37.599 | 37.134 | -1.2% |
| fmt/str | 17.630 | 17.864 | +1.3% |
| ffi/copy_big | 12.618 | 12.823 | +1.6% |
| strfast/rep_sep | 0.660 | 0.674 | +2.1% |
| ffi/string | 11.222 | 11.493 | +2.4% |
| fmt/char | 21.442 | 22.299 | +4.0% |
| **geometric mean (103 rows)** | | | **-0.32%** |

Totals are 1708.5 ms -> 1703.4 ms (-0.30%). Rows that never intern a string
still move by a few percent in both directions (`algorithms/sieve`,
`ffi/copy_big`, `pattern/match`, `buffer/codec`, `fmt/char`): that is the
per-process JIT mcode layout noise phase 46 documented, not a code effect, and
it is why the per-row threshold in `SHOWCASE.md` is ~5%. The wins below that
threshold repeat with the same sign in every focused run, which is the
evidence that they are real:

| Benchmark | min-of-7 run 1 | run 2 | full run (5 rounds) | full run (6 rounds) |
| --- | ---: | ---: | ---: | ---: |
| bit/hex | -2.1% | -1.9% | -1.5% | -2.0% |
| conv/tostring | -2.0% | -2.2% | -1.7% | -2.4% |
| conv/tonumber | -1.6% | -1.7% | -1.1% | -0.7% |
| fmt/int | +0.8% | -1.8% | -2.0% | -3.1% |
| string/format | +1.5% | -1.5% | -2.4% | -3.1% |
| string/concat | -0.7% | -1.5% | -2.9% | -2.2% |
| fmt/char | -1.5% | -0.4% | +2.2% | +4.0% |

`fmt/char` and `strfast/char` build the same 1-byte strings and disagree in
sign between runs, so the single-character path is at the noise floor; the
number-formatting and `table.concat` rows, which build 8..16 byte strings, are
the ones with a consistent gain. The macro workload (`jsonish`, `keyed`,
`tostr`, `tokenize`) is 2.046-2.056 s for the base build and 2.055-2.081 s
here (+0.5%, inside its own spread): the JIT executes most of that loop, the
same result phase 46 measured for the profile-driven work.

### Deterministic checks

- All 103 benchmark checksums are identical between the two builds; the
  benchmark gate (`bench/run_bench.sh`) fails on any change, and it passes.
- `-jv` trace counts are identical for all 24 benchmark files (`algorithms`
  71, `ffi` 25, `table` 32, `buffer` 21, `refl` 18, ...). `unpack.lua`
  alternates between 4 and 5 traces with a *different* trace layout (trace 1
  at `unpack.lua:30` in the 5-trace runs); twelve runs of the base build show
  the same 4/5 alternation (4 4 4 4 4 4 5 4 4 4 5 4), so that is the
  pre-existing recorder race, not this change.
- The payload copy is exercised for every length 0..40 by the new regression
  test (`test/regression/tests/test_strcopy.lua`, 837 assertions): strings
  built from an `ffi` char array (a copy source that is not a Lua string and
  not readable past `len`), from `concat`/`rep`/`sub`/`format`, across GC
  sweeps that recycle longer blocks into shorter strings, as table keys, and
  with the JIT on and off (`h.jit_consistent`). A mutation build whose
  `str_copy()` keeps only the 4-byte head/tail limbs crashes the same test,
  so it is sensitive to a truncated copy.
- `./check.sh` passes: 51 regression files, the 101-assertion unit suite and
  the vendored corpus at 505/508 (3 allowlisted 2016-era expectations).

## Phase 48: Adaptive string-pool budget and peak-aware table shrink (2026-12-14)

The phase-46 profile of the realistic macro workload (`jsonish`, `keyed`,
`tostr`, `tokenize`) put `lj_str_new` at 11.9%, `lj_str_resize` at 9.9%,
`gc_sweepstr` at 5.3% and the general allocator (`lj_alloc_malloc/free`) at
5.4% of the run. The short-string pool and the intern table were each doing
work that another part of the same cycle immediately undid:

- The pool had a fixed 256 KB retention budget. The macro workload builds
  roughly 450 KB of dead short strings per GC cycle, so ~16% of the swept
  blocks missed the free lists and went back to `lj_alloc_free`, only to be
  allocated again on the next cycle.
- Intern-table shrink looked at the *live* string count only. A workload that
  interns thousands of unique keys, drops them and collects has a tiny live
  set but a large churn peak, so every cycle halved the table and the next
  cycle re-grew it: instrumentation on the phase-47 build counted **384
  resizes and 1,889,209 rehashed strings per macro run** -- the same strings
  hashed twice per cycle.

Two changes in the string/GC code:

1. **Adaptive retention budget.** `LJ_STRPOOL_MINBYTES` (256 KB) is the
   initial budget, `LJ_STRPOOL_MAXBYTES` (4 MB) the hard cap,
   `LJ_STRPOOL_GROW_SWEEPS` (8) the number of consecutive overflowing sweeps
   required before the budget doubles, and `global_State.strpoolcap` holds the
   current value. `lj_str_poolput()` still turns a block away past the
   budget, but records the demand in `StrInternState.poolfull`; at the end of a
   complete string sweep the collector doubles the budget when the last eight
   sweeps all overflowed and clears the streak when one fits. A one-shot spike
   (the load phase of a program) never accumulates enough pressure to keep the
   memory; steady churn (JSON/inspect-style temporaries) reaches a budget
   that holds a cycle's dead blocks after one or two doublings. The two empty
   `StrInternState` padding bytes became `poolfull` and `poolpressure`, so the
   structure size is unchanged. Growth allocates nothing: it only decides how
   many already-freed blocks stay in the free lists instead of being returned
   to the allocator.
2. **Peak-aware shrink.** `atomic()` records `g->str.num` in the new
   `StrInternState.peak` before the sweep. The 1/8-load shrink gate now also
   requires the cycle's peak occupancy to fit the halved table at 1/4 load
   (`peak <= mask>>2`). The live set may be tiny, but if this cycle filled the
   table with short-lived keys, halving it guarantees another re-grow; the
   table is kept until a whole cycle's peak fits the smaller table with room
   to spare.

Neither change alters string contents, interning identity, hashes, `sid`s or
`g->gc.total` accounting: recycled blocks are only handed to a request of the
same `lj_str_size()` class, and a pooled block is accounted as freed exactly
as before. The JIT/recorder is untouched.

### Same-runner A/B

Macro workload: 30 interleaved pairs over two campaigns on the same host,
`taskset -c 2`, one `luajit macro.lua` process per sample (wall clock, us).
Phase 48 is the clean phase-47 build (`68b04a7`) as base against this build.

| Metric | base (us) | phase 48 (us) | delta |
| --- | ---: | ---: | ---: |
| minimum | 535351 | 495139 | -7.5% |
| median | 605318 | 525594 | -13.6% |
| mean | 607402 | 526737 | -13.0% |

The per-pair delta (gated/base for the same interleaved slot) has median
-13.6% and mean -13.0%, so the gain is not an artifact of one build getting a
quiet minute. In the 13-run campaign that also carried the intermediate
variant, the medians were: base 626936 us, adaptive pool without the peak gate
614600 us (-2.0%), with the gate 535693 us (-14.6%) -- the shrink gate carries
most of the win, the pool budget removes the remaining allocator round trips.

Full suite, 7 interleaved rounds of `RUNS=5` per build (each cell is the
minimum, or the median, of the seven reports):

| Metric | base | phase 48 | delta |
| --- | ---: | ---: | ---: |
| geometric mean, min-of-7 | | | +0.285% |
| total time, min-of-7 | 1365.3 ms | 1368.3 ms | +0.22% |
| geometric mean, median-of-7 | | | +0.214% |
| total time, median-of-7 | 1425.8 ms | 1429.1 ms | +0.24% |
| rows faster (min-of-7) | | 45/103 | |

That is inside this runner's same-build noise: splitting the seven base
reports in half gives -0.916%, splitting the seven phase-48 reports gives
+1.343%. The suite does not exercise the churn pattern this phase targets, so
a neutral result is the expected one; the per-process JIT mcode layout noise
phase 46 documented dominates individual rows (worst `ffi/string` +6.1%,
best `strops/reverse` -3.2%, both signs on both builds).

### Internals, not just wall clock

Counter builds (same source plus temporary counters, removed before the
commit) on one macro run:

| Counter | base (68b04a7) | phase 48 |
| --- | ---: | ---: |
| pool gets | 2,356,408 | 2,209,659 |
| pool hits | 1,990,178 (84.5%) | 2,185,810 (98.9%) |
| allocator misses | 366,726 (15.6%) | 24,156 (1.1%) |
| blocks turned away / freed | not counted | 14,940 / 15,247 |
| `lj_str_resize()` calls | 384 | 7 |
| strings rehashed | 1,889,209 | 16,134 |

The absolute request count moves a little between runs because GC timing
changes which strings are still alive when a cycle starts; the ratios do not.
The phase-48 run ends with a 524,288-byte budget and 455,164 bytes retained
(one doubling), which is exactly the churn reservoir the fixed 256 KB budget
was missing.

Memory does not grow: maximum RSS over three macro runs is 4.18-4.44 MB for
the base build and 4.14-4.54 MB here (`/usr/bin/time -v`). The budget only
counts blocks that were already allocated and already accounted as freed; a
program that never builds short strings never leaves the 256 KB initial
budget (`bench/string.lua`, `bench/pattern.lua` and the rest of the suite stay
at 262144 in the counter build).

### Rejected variants

- Static 1 MB / 4 MB caps make the suite neutral and recover only part of the
  macro gain (4-5%), while a program with no string churn keeps the whole
  budget resident. The phased doubling keeps that memory for the workloads
  that reuse it.
- Growing the budget inside `lj_str_poolput()` (eagerly, on the first miss)
  was faster in isolation but produced a reproducible `iter/next` regression
  (15.4 ms -> 22.6 ms in four consecutive runs) from the extra call/branch in
  the sweep hot path. Moving the decision to the end of the sweep, where it
  costs one predictable test per complete table sweep, removed it: `iter/next`
  is 14.847 -> 14.401 ms (min-of-7, -3.0%).

### Deterministic checks

- All 103 benchmark checksums are identical between the two builds in all 14
  full-suite reports (7 rounds each); the gate fails on any change and passes.
- `-jv`/`-jdump`: a deterministic string-building script (loops that create,
  concatenate and format strings, then collect) produces the same 7-trace
  list and the same `-jdump=ir` listing under both builds (only the printed
  buffer-header addresses differ, which is ASLR). On the 24 benchmark files
  the known recorder race is visible *within* the base build too (`raw.lua`
  12/13, `strfast.lua` 13/14, `algorithms.lua` 69/71), so a single-run diff is
  not a signal; no file acquires a new trace shape that is not in the base
  build's own distribution, and there are zero unretried aborts.
- New regression file `test/regression/tests/test_strbudget.lua` (357,576
  assertions, ~0.15 s): ten cycles of 6000 strings over lengths 0..40 plus the
  pooled class boundaries up to 2 KB (~0.9 MB of dead strings per cycle, so the
  budget doubles), every payload checked byte-for-byte against its generator,
  fresh equal constructions required to intern to the same object after
  recycling, retained strings kept as table keys across the resizes,
  `collectgarbage("count")` required to stay flat after the churn, and a
  150,000-entry one-shot live set required to let the table shrink back
  afterwards. The same test passes on the phase-47 build, so it pins the
  invariants rather than the policy.
- `./check.sh` passes: 52 regression files, the unit suite and the vendored
  corpus at 505/508 (3 allowlisted 2016-era expectations).

### What the profile looks like now

The same macro workload, SIGPROF-sampled with an unstripped build and
symbolized: JIT mcode 13.3%, `lj_str_new` 13.1%, `lj_tab_len` 7.1%,
`hash_sparse` 4.5%, `str_find_aux` 4.4%, `gc_sweepstr` 4.3%, `match_class`
3.8%, `gc_onestep` 2.5%, `lj_tab_newkey` 2.2%, `lj_alloc_free` 2.0%,
`lj_alloc_malloc` 1.2%. `lj_str_resize` has left the profile entirely and the
allocator share halved; the short-string hash/interning path is now the single
largest C-side cost (17.6% together with `hash_sparse`), which is the next
`src/` target.

## Phase 49: Inline the short-key string hash (2026-12-14)

The phase-48 profile ended with `lj_str_new` at 13.1% and `hash_sparse` at
4.5% of the realistic macro workload, and named the short-string hash/interning
path as the next `src/` target. The tree already carried a length-specialized
hash for 1..8 byte keys (`hash_short()`, committed with the interrupted quota
iteration `7ca75d0`), but every call still entered the out-of-line
`hash_sparse()`: each intern paid a call, re-tested the length range inside the
callee, and only then reached the short-key code. For an intern hit -- the
common case for concatenation pieces, formatted numbers and table keys -- that
call is a large fraction of the C work in `lj_str_new()`.

Phase 49 splits the function without changing a single hash value:

1. `hash_sparse_slow()` is `LJ_NOINLINE` and contains only the sparse ARX body.
   Its old `< 4` byte branch is gone: the wrapper routes 1..8 byte keys to
   `hash_short()`, so the slow body is only reachable with `len > 8`.
2. `hash_sparse()` is now a small `LJ_AINLINE` dispatcher. It inlines
   `hash_short()` into `lj_str_new()`, `lj_str_resize()` and
   `lj_str_rehash_chain()`, and only makes a call for keys longer than 8 bytes.

The dispatcher takes exactly the branch the old function took, and
`hash_short()` is byte-for-byte unchanged, so hashes, `sid`s, intern identity,
chain placement and the `LUAJIT_SECURITY_STRHASH` secondary-hash behaviour are
identical to phase 48. Only the call structure changed.

### Same-runner A/B

**C interning microbenchmark.** A small C harness links the static library,
interns 4,096 pre-built keys with `lua_pushlstring()` in a tight loop and stops
the GC, so the measurement is the hit path of `lj_str_new()` itself (hash,
table probe, chain compare, return). Minimum of five interleaved runs,
12,000,000 pushes per sample, `taskset -c 2`:

| Key lengths | base `7ca75d0`/HEAD (ns/key) | phase 49 (ns/key) | delta |
| --- | ---: | ---: | ---: |
| 1..3  | 12.381 | 11.011 | -11.07% |
| 1..8  | 9.091 | 7.719 | -15.09% |
| 1..12 | 8.566 | 7.652 | -10.67% |
| 1..16 | 8.716 | 7.842 | -10.03% |
| 1..32 | 10.376 | 10.424 | +0.46% (noise) |

The medians agree (1..8: 9.449 -> 7.844 ns/key), and lengths above the fast
path are neutral: they still make the one long-key call, they only stop paying
a short-key call on the way there.

**Macro workload.** The phase-48 mixed workload (`jsonish`, `keyed`, `tostr`,
`tokenize`; one process per sample, `taskset -c 2`, wall clock) with one clean
31-pair interleaved campaign:

| Metric | base (us) | phase 49 (us) | delta |
| --- | ---: | ---: | ---: |
| minimum | 716337 | 702175 | -1.98% |
| median  | 727249 | 713469 | -1.89% |
| per-pair median | | | -1.89% |
| per-pair mean   | | | -2.10% |

Three independent campaigns on the same runner gave per-session medians of
-2.20%, -0.85% and -1.89% (minima -2.15%, -1.95%, -1.98%), so the effect is a
real 1-2% on intern-heavy code, not a single quiet minute.

**Full suite.** Seven interleaved rounds of `RUNS=5` per build, 103 benchmarks
each, 14 reports:

| Metric | result |
| --- | ---: |
| Checksums identical | 103/103 in all 14 reports |
| Per-round geomean range | -2.927% .. +2.472% |
| Per-round geomean, median | +0.074% |
| Per-round total, median | -0.129% |
| Geomean of round medians | +0.570% |
| Total of round medians | +0.361% |

That is neutral within this runner's noise: splitting the seven base reports
in half gives +3.915%, splitting the seven phase-49 reports gives +3.125%.
The whole suite is dominated by JIT mcode and non-string work, so a neutral
result is expected.

**String-heavy subset.** The seven string/format/buffer files (`conv`,
`strfast`, `string`, `fmt`, `strops`, `table`, `buffer`; 38 benchmarks),
nine interleaved rounds of `RUNS=9`:

| Metric | result |
| --- | ---: |
| Per-round geomean range | -2.732% .. +0.566% |
| Per-round geomean, median | -1.247% |
| Geomean of round medians | -1.326% |
| Total of round medians | -1.449% |

Eight of the nine rounds are negative. The rows that move most are the
interning-heavy ones: `strfast/sub` -4.83%, `strops/lower` -4.24%,
`strops/reverse` -4.03%, `strops/upper` -3.88%, `fmt/int` -3.63%,
`table/hash_sum` -3.54%, `fmt/str` -3.54%, `fmt/char` -3.43%,
`conv/tonumber` -2.95%, `conv/tostring` -2.12%. The other signs are at the
sub-2% level; the +4.7% `conv/tostring` row in the full-suite table does not
reproduce here (it is -2.12% over nine focused rounds and was a JIT-layout
artifact).

### Deterministic checks

- All 103 benchmark checksums are identical between the two builds in all 14
  reports; `bench/run_bench.sh` fails on any changed workload and passed.
- `-jv` on a deterministic short/long-key interning script produces the same
  12-trace list under both builds. Traces 6 and 7 (both `hashdiag.lua:9`)
  alternate order in *both* builds (base 6/10 one order, 4/10 the other;
  phase 49 4/10 and 6/10), and the `-jdump=ir` listings are identical after
  normalizing hex addresses and immediates.
- `unpack.lua` has the same two known `-jv` layouts: the 4-trace layout, and
  the 5-trace layout whose first trace is `unpack.lua:30 return`. The 5-trace
  layout is a recorder race in both builds (base 1/50 runs, phase 49 6/50);
  no trace line or side-trace target appears in one build only. The suite
  reports show the same pre-existing races in `algorithms` (70/71) and
  `strfast` (13/14), both visible *within* the base build.
- New regression file `test/regression/tests/test_strhash.lua` (60,954
  assertions, ~0.04 s): all lengths 0..24 built both from Lua and from a
  non-string `ffi` buffer, every byte position of lengths 1..16 flipped,
  two rounds of 30,000 unique 4..8 byte keys to grow the intern table and then
  drop it for a sweep/shrink, JIT/interpreter parity, and identity of
  `tostring`/`format`/`concat`/`rep` results with literals. It passes on the
  phase-48 build as well, so it pins the invariants rather than the call
  structure.
- `./check.sh` passes: 53 regression files, the unit suite and the vendored
  corpus at 505/508 (3 allowlisted 2016-era expectations).

### What this changes in the profile

`hash_sparse` no longer appears as a call in the intern-hit profile: the
1..8 byte path is inlined into `lj_str_new`, and the long-key call remains.
The C interning hit path is 15% faster for the common short keys and 11%
faster for mixed 1..3 byte temporaries; the macro workload follows by about
2%, and the string-heavy quarter of the benchmark suite by about 1.3%. The
next `src/` target is the remaining `lj_str_new` body (chain compare and
allocation/miss path), since the hash itself is no longer the dominant part
of that function.

## Upstream comparison, phase 49 (2026-12-14)

Discovery/refresh run at `07b20d0` (phase 49). Pristine upstream `b82d612`
(the vendored commit, still upstream `HEAD`) was cloned and built with plain
`make`; both builds were installed at equal-length paths
(`/tmp/opencode/upstrm` and `/tmp/opencode/curren`) with their own `jit/`
directories. `bench/run_bench.sh` (`RUNS=5`, all 24 files, 103 benchmarks)
ran five interleaved rounds per build under `taskset -c 2`; each cell is the
median of that build's five report medians at 3-decimal resolution, and
`spread` is the build's own max-min over the five medians.

### Result

- All **103 benchmarks produced the same checksum** on both builds in all 10 reports.
- Geometric mean of ours/upstream: **0.8243 (-17.57%)**.
- Median |delta|: **0.200%**; 63/103 within ±1%, 69/103 within ±2%.
- Total of the 103 medians: 2318.500 ms vs upstream 2608.879 ms (-11.13%).
- `-jv`: 303 traces and 0 aborts on both builds in every round; the trace counts are identical for all 24 benchmark files, except one transient
  `raw.lua` 13 -> 12 in one current round, the known recorder race that also
  appears within base builds; no unretried abort.
- Macro workload A/B (15 interleaved fresh processes per build): ours
  506.0 ms median vs upstream 535.0 ms, **-5.6% median** (-5.5% mean of the
  per-pair deltas), identical checksum.
- `./check.sh` passes: 53 regression files, the 101-assertion unit suite and
  the vendored corpus at 505/508 (3 allowlisted 2016-era expectations).

### Two rows that are not what they look like

`iter/next` is **+15.4%** (22.189 vs 19.232 ms) with a 0.5% spread, and it is
a real data-locality regression, not JIT placement. Bisecting the source:
phase 45 (`4b015da`) 19.9 ms, phase 46 (`7dd7ba6`) 19.7 ms, phase 47
(`2d24ef3`) 22.2 ms, today 22.2 ms. Phase 47 replaced the contiguous
short-string arena with per-size-class free lists, so every `"k"..i` key
header is now an individual malloc. `next(t, k)` hashes the string key
(`lj_tab_keyindex()` reads `str->hash`), so an explicit-next loop dereferences
80k scattered headers per pass; `pairs`/`ipairs` do not hash the key and stay
at +0.0%/+0.2%. The same build difference appears with `jit.off()` on both
sides, which rules out mcode placement. Restoring bump-chunk allocation on top
of the pool is the last task in `TASKS.md`.

`refl/getmetatable` (+8.7%) has an 8.5-9.4% spread in both builds with both
signs across rounds; `ffi/memcpy` (+1.5%) and `ffi/string` (+0.7%) are the
same bimodal layout class as the old `buffer/putf` row (44-52% within-build
spread). They are reported, not averaged away. `ffi/fill_big` (-3.7%) and
`coroutine/resume` (-3.4%) are outside their own spreads and reproduce.

### Per-benchmark medians

| Benchmark | Ours (ms) | Upstream (ms) | Delta | Ours spread | Upstream spread | Checksum |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| algorithms/comparator_sort | 21.272 | 21.519 | -1.1% | 0.7% | 0.9% | 963484782 |
| algorithms/fib | 40.167 | 40.203 | -0.1% | 0.3% | 0.3% | 25000000 |
| algorithms/matmul | 16.710 | 17.070 | -2.1% | 2.9% | 3.1% | 5212 |
| algorithms/quicksort | 17.323 | 17.329 | -0.0% | 0.2% | 0.7% | 106426113807872 |
| algorithms/search | 25.561 | 25.556 | +0.0% | 0.2% | 0.1% | 59994 |
| algorithms/sieve | 31.918 | 32.106 | -0.6% | 8.3% | 3.8% | 216816 |
| bit/hex | 15.710 | 27.279 | -42.4% | 1.4% | 1.0% | 54308910816 |
| bit/mix | 28.231 | 28.236 | -0.0% | 0.3% | 0.4% | 343364547264 |
| bit/shift | 26.137 | 26.150 | -0.0% | 0.1% | 0.2% | 126242226395 |
| bit64/mix | 27.993 | 28.007 | -0.0% | 0.1% | 0.1% | 37665272586475 |
| bit64/shift | 27.998 | 28.005 | -0.0% | 0.1% | 0.1% | 225781289535667 |
| bit64/tohex | 17.301 | 29.534 | -41.4% | 1.0% | 0.5% | 31621301 |
| buffer/codec | 18.051 | 26.862 | -32.8% | 0.5% | 6.7% | 2565920000 |
| buffer/encbuf | 23.144 | 23.103 | +0.2% | 0.8% | 1.6% | 5002000000 |
| buffer/get | 27.725 | 36.182 | -23.4% | 2.8% | 1.1% | 412000000 |
| buffer/put | 23.853 | 24.939 | -4.4% | 0.6% | 0.6% | 26178776000 |
| buffer/putf | 25.593 | 26.937 | -5.0% | 0.6% | 1.8% | 3608759000 |
| buffer/ref | 32.380 | 32.151 | +0.7% | 1.2% | 1.0% | 337941120 |
| buffer/reserve | 29.182 | 32.912 | -11.3% | 0.4% | 0.5% | 7200012000000 |
| buffer/set | 27.079 | 31.457 | -13.9% | 2.5% | 2.2% | 285525000 |
| buffer/skip | 20.107 | 20.107 | +0.0% | 0.1% | 0.2% | 31992000000 |
| call/assert | 20.153 | 20.161 | -0.0% | 0.1% | 0.1% | 6480032400000 |
| call/pcall | 16.020 | 15.988 | +0.2% | 0.4% | 0.1% | 23520016800000 |
| call/tailcall | 15.779 | 15.786 | -0.0% | 0.1% | 0.1% | 8640007200000 |
| call/vararg | 20.946 | 20.921 | +0.1% | 0.4% | 0.1% | 46080144000000 |
| call/xpcall | 22.680 | 22.727 | -0.2% | 0.3% | 0.3% | 84000000 |
| cdata/arith | 20.809 | 20.764 | +0.2% | 0.4% | 0.3% | 256467208000000 |
| cdata/divmod | 14.947 | 26.147 | -42.8% | 0.4% | 0.3% | 23497125644211 |
| cdata/tonumber | 24.873 | 24.889 | -0.1% | 0.2% | 0.1% | 38388128 |
| closure/iterator | 18.178 | 18.159 | +0.1% | 0.6% | 0.1% | 17280014400000 |
| closure/upvalue | 22.430 | 22.419 | +0.0% | 0.2% | 0.2% | 24000000 |
| conv/tonumber | 17.847 | 30.114 | -40.7% | 0.5% | 0.6% | 450001500000 |
| conv/tostring | 14.168 | 26.144 | -45.8% | 0.8% | 1.1% | 1688895 |
| conv/tostring_kinds | 10.773 | 16.562 | -35.0% | 0.6% | 0.3% | 2012223 |
| coroutine/resume | 21.129 | 21.863 | -3.4% | 1.2% | 2.5% | 80000200000 |
| coroutine/wrap | 22.659 | 22.645 | +0.1% | 1.3% | 6.2% | 320000400000 |
| ffi/alloc | 22.398 | 22.390 | +0.0% | 1.0% | 0.1% | 2400024000000 |
| ffi/cast | 19.162 | 19.162 | +0.0% | 14.6% | 0.2% | 2000980000000 |
| ffi/copy | 18.682 | 18.684 | -0.0% | 2.2% | 0.3% | 386562440 |
| ffi/copy_big | 16.645 | 16.661 | -0.1% | 2.0% | 0.9% | 49330201 |
| ffi/copy_str | 18.662 | 18.663 | -0.0% | 0.1% | 0.2% | 461363675 |
| ffi/fill | 20.115 | 20.072 | +0.2% | 0.4% | 0.3% | 571492261 |
| ffi/fill_big | 16.187 | 16.812 | -3.7% | 0.2% | 0.2% | 50799146 |
| ffi/memcpy | 20.561 | 20.258 | +1.5% | 52.0% | 0.2% | 120 |
| ffi/string | 19.324 | 19.187 | +0.7% | 44.8% | 2.8% | 335750000 |
| ffi/struct_sum | 17.015 | 17.005 | +0.1% | 16.2% | 0.4% | 1200000000000 |
| ffi/typeof | 22.388 | 22.376 | +0.1% | 0.3% | 0.1% | 54000000 |
| ffi/xof | 22.389 | 22.385 | +0.0% | 0.4% | 0.1% | 192000000 |
| fmt/char | 25.252 | 25.754 | -1.9% | 11.3% | 1.8% | 133997300 |
| fmt/int | 18.055 | 25.265 | -28.5% | 0.5% | 0.4% | 4215240 |
| fmt/str | 23.128 | 23.410 | -1.2% | 1.4% | 0.2% | 18125000 |
| io/flush | 47.098 | 47.042 | +0.1% | 0.5% | 0.3% | 7200000 |
| io/write | 48.013 | 47.975 | +0.1% | 0.2% | 0.2% | 28800000 |
| iter/ipairs | 23.571 | 23.530 | +0.2% | 0.3% | 0.4% | 12500012500000 |
| iter/next | 22.189 | 19.232 | +15.4% | 0.5% | 0.4% | 64000800000 |
| iter/pairs | 20.956 | 20.947 | +0.0% | 0.4% | 0.4% | 400002000000 |
| math/clamp | 28.000 | 27.992 | +0.0% | 0.1% | 0.1% | 604800000 |
| math/ldexp | 22.405 | 22.443 | -0.2% | 0.1% | 0.3% | 920700000 |
| math/pow | 22.479 | 22.523 | -0.2% | 0.4% | 1.2% | 104857500000 |
| math/random | 18.705 | 18.702 | +0.0% | 0.1% | 0.1% | 2001687077 |
| math/round | 29.881 | 29.867 | +0.0% | 0.1% | 0.1% | 96000008000000 |
| math/sqrt | 33.934 | 33.910 | +0.1% | 0.1% | 0.1% | 5329332000 |
| numeric/bit_mix | 23.310 | 23.314 | -0.0% | 0.2% | 0.1% | 377065184 |
| numeric/float_mix | 20.686 | 20.672 | +0.1% | 0.2% | 0.1% | 125000011250000 |
| numeric/int_sum | 18.673 | 18.677 | -0.0% | 0.1% | 0.1% | 400000020000000 |
| oop/arith | 15.700 | 15.718 | -0.1% | 0.6% | 0.3% | 16800000 |
| oop/chain | 16.803 | 16.790 | +0.1% | 0.2% | 0.1% | 60000000 |
| oop/method | 19.439 | 19.429 | +0.1% | 0.1% | 0.1% | 46080028800000 |
| pattern/gmatch | 16.095 | 22.644 | -28.9% | 3.8% | 3.4% | 1200000 |
| pattern/gsub | 14.395 | 21.694 | -33.6% | 0.8% | 1.4% | 1011850 |
| pattern/match | 10.481 | 18.504 | -43.4% | 1.5% | 0.7% | 432700 |
| raw/access | 20.282 | 20.302 | -0.1% | 0.3% | 0.3% | 156000000 |
| raw/equal | 19.319 | 19.337 | -0.1% | 0.9% | 0.8% | 1500000 |
| refl/debug_getmetatable | 24.753 | 24.787 | -0.1% | 5.5% | 0.9% | 21000000 |
| refl/getfenv | 37.312 | 37.317 | -0.0% | 0.2% | 0.0% | 10000110000000 |
| refl/getmetatable | 28.787 | 26.488 | +8.7% | 8.5% | 9.4% | 70000000 |
| refl/setmetatable | 22.391 | 22.390 | +0.0% | 0.1% | 0.1% | 72000042000000 |
| refl/type | 36.909 | 36.941 | -0.1% | 1.1% | 0.7% | 12000000 |
| strfast/byte | 28.131 | 29.106 | -3.3% | 0.1% | 0.1% | 2970000000 |
| strfast/byte_neg | 26.307 | 27.228 | -3.4% | 0.3% | 0.1% | 2376000000 |
| strfast/bytes | 22.491 | 23.463 | -4.1% | 0.1% | 0.2% | 2375992872 |
| strfast/char | 29.635 | 29.551 | +0.3% | 1.8% | 1.3% | 253499944 |
| strfast/rep | 1.121 | 35.760 | -96.9% | 0.3% | 7.8% | 20400000 |
| strfast/rep_sep | 0.773 | 19.431 | -96.0% | 1.7% | 1.0% | 12250000 |
| strfast/sub | 29.750 | 37.593 | -20.9% | 1.2% | 4.1% | 311999980 |
| string/concat | 23.034 | 26.177 | -12.0% | 1.1% | 0.7% | 4735200 |
| string/find | 21.727 | 22.040 | -1.4% | 0.6% | 0.5% | 12000000 |
| string/format | 14.132 | 24.181 | -41.6% | 0.8% | 0.8% | 3866680 |
| strops/lower | 25.538 | 26.240 | -2.7% | 0.4% | 0.1% | 275400000 |
| strops/reverse | 24.973 | 24.734 | +1.0% | 0.9% | 0.2% | 232800000 |
| strops/upper | 25.590 | 25.797 | -0.8% | 0.2% | 0.4% | 198600000 |
| table/alloc_sum | 37.333 | 37.325 | +0.0% | 0.1% | 0.0% | 2000040000000 |
| table/array_sum | 28.398 | 28.307 | +0.3% | 0.7% | 0.5% | 200010000000 |
| table/concat_bounds | 17.116 | 37.423 | -54.3% | 0.6% | 0.3% | 8710800 |
| table/concat_num | 16.615 | 42.592 | -61.0% | 2.4% | 0.3% | 8933580 |
| table/concat_sepnum | 17.260 | 37.465 | -53.9% | 2.5% | 2.5% | 8711440 |
| table/hash_sum | 42.808 | 43.636 | -1.9% | 0.9% | 2.1% | 800400000 |
| table/insert_remove | 27.588 | 27.610 | -0.1% | 0.7% | 1.1% | 360018000200000 |
| table/new | 18.665 | 18.657 | +0.0% | 0.1% | 0.2% | 200000010000000 |
| table/new_var | 0.560 | 26.671 | -97.9% | 1.4% | 1.0% | 180000300000 |
| table/reuse | 23.686 | 23.795 | -0.5% | 0.4% | 0.6% | 14403600000 |
| unpack/spread | 22.412 | 22.410 | +0.0% | 0.2% | 0.2% | 1500057000000 |
| unpack/window | 23.502 | 23.503 | -0.0% | 0.1% | 0.1% | 2941096200000 |

### Profiles that set the next queue

Two SIGPROF profiles (1 kHz `sampler.so`, PCs symbolized against an unstripped
non-PIE HEAD build; JIT mcode is the executable memory that is already
unmapped by the time the sampler destructor reads `/proc/self/maps`):

- Suite (five passes of all 24 files, 24,095 samples): JIT mcode 62.0%,
  libc/ld 9.7%, `lj_str_new` 9.1% + `hash_sparse_slow` 1.5%,
  `strfmt_g14` 1.2%, `lj_vm_modi` 1.1%, `gc_sweepstr` 1.0%,
  `lj_strfmt_wint` 1.0%, `lj_tab_len` 0.8%, `gc_onestep` 0.7%,
  `lj_alloc_malloc` 0.6%, `lj_tab_newkey` 0.6%, `lj_buf_puttab` 0.6%,
  `lj_strfmt_wfnum` 0.5%, `lj_vm_next` 0.5%, `match` 0.4%.
- Macro workload (the phase-46 mix of JSON encode/decode, inspect-style
  printing, Lua-source tokenizing, comparator sort, 120k `string.format`
  rows, 360k string-keyed inserts and a small N-body; 30 runs, 15,446
  samples): JIT mcode 16.8%, pattern matcher 25.7% total
  (`matchbracketclass` 5.8, `str_find_aux` 4.7, `match` 4.1,
  `match_class` 4.0, `classend` 2.9, `max_expand` 1.3, `pattern_prefix` 1.0,
  `singlematch` 0.7, `lj_str_haspattern` 0.8, `gsub` 0.4),
  `lj_str_new` 15.0% + `hash_sparse_slow` 1.3%, `lj_cont_dispatch` 3.4%,
  allocator 6.3% (`lj_alloc_free` 3.2, `lj_alloc_malloc` 3.2),
  GC 5.3% (`gc_sweepstr` 2.5, `propagatemark` 1.0, `gc_onestep` 1.0,
  `gc_sweep` 0.9), `lj_tab_len` 2.3%, `lj_lib_checkstr` 1.3%,
  `luaL_checkstack` 0.8%, `lj_tab_newkey` 0.8%, `lj_str_resize` 0.7%,
  `lj_meta_cat` 0.7%.

Integer modulo is the clearest VM-level gap. `i % 4` folds to `BAND`, but
`i % 3` stays `IR_MOD` and `asm_mod` always calls the out-of-line
`lj_vm_modi` helper; the same 20M-iteration loop measures 18.8 ms for `% 4`
and 74.7 ms for `% 3` in both builds. `algorithms/matmul` (`% 7`),
`algorithms/fib` (`% 1000000007`), `buffer/codec` (`% 26`, `% 10`) and
`bit/shift` (`% 31`) all hit this path; the suite profile also shows
`lj_vm_modi` at 1.1%.

Trace aborts are the other macro-scale gap. The benchmark suite records
303 traces and zero aborts, but the macro workload records 64 aborted
recordings: 21 `NYI: bytecode UCLO`, 17 `NYI: bytecode FNEW`, 14
`inner/leaving loop in root trace`, 3 `blacklisted`. The `FNEW` aborts come
from the per-record `gsub(..., function(c) ... end)` callback and end with
`enc` blacklisted at its first line (`macro:8`), so the whole record encoder
runs interpreted: hoisting that one callback out of the loop (same output)
measures 0.497 s vs 0.551 s upstream (-10%) and 0.491 s vs 0.505 s here.

The remaining queue entries follow the profile: a bracket-class accept map
for the 25.7% pattern share, and contiguous short-string allocation for the
`iter/next` regression above. Already-finished or rejected ideas are listed
under `TASKS.md` "Avoid" so the next iterations do not re-measure them.

### Deterministic checks

- All 103 checksums are identical between the two builds in all 10 reports;
  `bench/run_bench.sh` fails on any changed workload and passed.
- `-jv` totals are 303 traces / 0 aborts on both builds; the only per-file
  difference is the transient `raw.lua` 13 -> 12 noted above. `-jdump=ir`
  for `i % 3` / `i % 4` is the deterministic evidence for the first queue
  item (`BAND` vs out-of-line `MOD`); `-jv` on the macro workload is the
  evidence for the FNEW/UCLO item (64 aborted recordings, `enc` blacklisted).
- The macro workload is a /tmp script, not a repository file: it is the same
  mix and sizes described in the phase-46/48 sections, extended to keep the
  run near 0.5 s on this host.
- `./check.sh` passes (the discovery run changes only docs, `TASKS.md` and
  the archive; `src/` is untouched).

## Phase 50: constant integer modulo strength reduction (2026-12-14)

The phase-49 profile named integer `%` as the clearest remaining VM-level gap:
`i % 4` folds to `BAND`, but every other constant divisor still reached
`asm_mod`/`lj_vm_modi` out of line (74.7 ms vs 18.8 ms for the same
20M-iteration loop). The interrupted quota commit `ac98c26` had already added
the recorder fold to `src/lj_opt_fold.c` (`simplify_intmod_k`,
`fold_intmod_magic`), but it shipped with no test, no measurement and no log
entry. Phase 50 adopts that fold and shortens its positive-divisor fixup:

1. `i % (2^k)` still becomes `BAND` and `i % -1` becomes the constant `0`
   (also for `INT_MIN`), so those cases keep their old code.
2. Any other int32 constant divisor becomes a ceil-magic reciprocal in the
   IR: `q = ((int64_t)i * m) >> (32+s)`, `r = i - q*|k|`, no `IR_MOD`, no
   helper call. `r` lands in `[0, |k|]`; the `|k|` value occurs only for a
   negative exact multiple (`-4 % 3`), so one sign fixup recovers Lua's floor
   modulo (the result follows the divisor, not the dividend).
3. The positive-divisor fixup is now three ops, `r & ((r - k) >> 31)`:
   `(r - k) >> 31` is -1 for `r < k` and 0 for `r == k`, so the `BAND`
   selects `r` or `0`. The previous form built the mask with a `BXOR` and a
   second `SUB` (five ops). Negative divisors keep their five-op form.

The magic is exact, not approximate: with `mm = ceil(2^(32+s)/ud)`,
`e = mm*ud - 2^(32+s) < ud`, the quotient error is at most
`|q|*e/2^(32+s) + r*e/(ud*2^(32+s))`, and the search's
`(2^31-1)*(ud-1) < 2^(32+s)` keeps that below `r/ud` for every `r >= 1`. The
only wrong quotient is therefore a negative exact multiple, which is exactly
the `r == ud` value the fixup maps to zero. The fold is restricted to
`IRT_INT` operands on 64-bit builds; 32-bit keeps `lj_vm_modi`, and 64-bit
cdata `%` keeps the phase-42c quotient reuse.

### Same-runner A/B

**Full suite, against the pre-fold parent.** Five interleaved rounds of
`RUNS=5` per build, 103 benchmarks, baseline `b08edbb` (the parent of
`ac98c26`), both installed at equal-length paths
(`/tmp/opencode/inc50/pre/src/luajit` and `/tmp/opencode/inc50/cur/src/luajit`):

| Metric | result |
| --- | ---: |
| Checksums identical | 103/103 in all 10 reports |
| Per-round geomean | -3.575% .. -3.808% (all five negative) |
| Geomean of round medians | -3.659% |
| Total of round medians | 1911.195 ms vs 1963.779 ms (-2.678%) |
| Median \|delta\| | 0.169%; 87/103 within ±1%, 91/103 within ±2% |

Every large row contains a constant `%`; the rows that do not are at the
sub-1% level. The spread columns are each build's own max-min over its five
medians. Rows from the phase-50 comparison table (`pre` -> `cur`):

| Benchmark | pre (ms) | phase 50 (ms) | Delta | pre spread | phase 50 spread |
| --- | ---: | ---: | ---: | ---: | ---: |
| ffi/copy_str (`i % 11`) | 16.369 | 5.748 | -64.9% | 0.3% | 0.1% |
| math/ldexp (`i % 10`) | 19.726 | 7.118 | -63.9% | 0.3% | 0.7% |
| bit/shift (`i % 31`) | 22.930 | 11.135 | -51.4% | 1.0% | 0.8% |
| math/clamp (`i % 100`) | 24.568 | 12.180 | -50.4% | 0.5% | 0.5% |
| ffi/fill (`i % 253`) | 16.475 | 12.846 | -22.0% | 0.7% | 0.2% |
| buffer/reserve (`i % 26`, `i % 10`) | 25.649 | 20.591 | -19.7% | 2.1% | 0.3% |
| strfast/rep_sep | 0.729 | 0.665 | -8.8% | 1.1% | 0.8% |
| fmt/char (`i % 26`, `i % 10`) | 20.602 | 20.046 | -2.7% | 1.4% | 0.6% |
| refl/type (`% 5`) | 31.975 | 31.282 | -2.2% | 0.5% | 0.4% |
| math/pow (`i % 20`) | 16.807 | 16.525 | -1.7% | 0.4% | 0.3% |

**The three-op fixup, against `ac98c26`.** Two independent measurements:

- 39 benchmarks in `bit`, `math`, `ffi`, `buffer`, `conv` and `algorithms`,
  seven interleaved rounds of `RUNS=5`, equal-length paths: geomean -1.62%.
  `ffi/copy_str` 7.711 -> 5.744 ms (-25.5%), `math/ldexp` 8.520 -> 7.078 ms
  (-16.9%), `math/clamp` 14.495 -> 12.135 ms (-16.3%), `bit/shift`
  12.377 -> 11.067 ms (-10.6%), `ffi/fill` -4.1%.
- A pure `s = s + i % k` loop over 30,000,000 int32 iterations, 31
  interleaved pairs: `k = 3` median 34,598 -> 30,929 us (-10.60%, minima
  -10.81%), `k = 1000000007` median 34,647 -> 30,909 us (-10.79%).

The fixup is a serial dependency (`r` -> `SUB` -> `BSAR` -> `BAND` -> `CONV`),
which is why removing two of its five ops is worth more than 2/11 of the
modulo chain in the loops where the modulo is the whole body.

### Deterministic checks

- `-jdump=ir` for `p[i] % 3` (the dividend is an int32 FFI load, so the trace
  really records `int MOD` first): `CONV i64`, `MUL m=1431655766`, `BSAR 32`,
  `CONV int`, `MUL 3`, `SUB`, then `ADD -3`, `BSAR 31`, `BAND` -- nine ops,
  no `MOD`. The `ac98c26` listing has the same six magic ops followed by
  `ADD -3`, `BSAR 31`, `BNOT`, `BAND 3`, `SUB` (eleven ops).
- `% -3` keeps the five-op form (`ADD -1`, `BSAR 31`, `BNOT`, `BAND 3`,
  `SUB`), and `% 4` is a single `BAND 3`, so the special cases did not change.
- All 103 checksums are identical between the two builds in all 10 reports.
  `-jv` totals are 303 traces / 0 aborts on both builds in rounds 2, 3 and 5;
  the other rounds show only the pre-existing recorder races
  (`algorithms` 69/71, `strfast` 13/14), both visible within one build.
- New regression `test/regression/tests/test_intmod_fold.lua` (160
  assertions): 49 divisor classes (1, -1, powers of two up to `INT_MIN`,
  small non-powers of two, `INT_MAX`, `1000000007`, magic edges) against 308
  dividends (both int32 boundaries, exact multiples and near multiples of
  several divisors, and 200 random int32 values). It checks JIT/interpreter
  parity, an independent double-arithmetic floor-modulo model, pinned C-vs-
  Lua sign cases, that no constant-divisor trace contains `IR_MOD`, and that
  a variable divisor still records one. The same file fails on `b08edbb` at
  `no IR_MOD is left for any constant-divisor loop`, so it pins this change
  rather than the interpreter's results.
- `./check.sh` passes: 54 regression files, the unit suite and the vendored
  corpus at 505/508 (3 allowlisted 2016-era expectations).

## Upstream comparison, phase 50 (2026-12-14)

Refresh run at `HEAD` (phase 50). Pristine upstream `b82d612` (the vendored
commit, still upstream `HEAD`) was cloned and built with plain `make`; both
builds were installed at equal-length paths (`/tmp/opencode/ab50/up` and
`/tmp/opencode/ab50/me`) with their own `jit/` directories.
`bench/run_bench.sh` (`RUNS=5`, all 24 files, 103 benchmarks) ran five
interleaved rounds per build under `taskset -c 2`; each cell is the median of
that build's five report medians at 3-decimal resolution, and `spread` is the
build's own max-min over the five medians.

### Result

- All **103 benchmarks produced the same checksum** on both builds in all 10 reports.
- Geometric mean of ours/upstream: **0.7985 (-20.15%)**.
- Median |delta|: **0.460%**; 60/103 within ±1%, 65/103 within ±2%.
- Total of the 103 medians: 1903.986 ms vs upstream 2185.595 ms (-12.88%).
- `-jv`: 303 traces and 0 aborts on both builds in the canonical round, and
  the trace counts are identical for all 24 benchmark files there. The other
  rounds show only the pre-existing recorder races (`raw.lua` 13 -> 12,
  `strfast.lua` 13 -> 14, `algorithms.lua` 71 -> 70, `unpack.lua` 4 -> 5),
  each visible within one build or the other; no unretried abort.
- `./check.sh` passes: 54 regression files, the 101-assertion unit suite and
  the vendored corpus at 505/508 (3 allowlisted 2016-era expectations).

The phase-50 fold is the largest single step in this comparison: it is
-3.66% of the suite by itself (see the phase-50 section and its pre-fold A/B)
and moves 60-65% of the modulo-dominated rows. The remaining shape is the
same as phase 49: string creation/formatting, pattern matching, buffer
lengths, `cdata` division and allocation elimination carry the rest.

`iter/next` is still the one large regression (**+15.9%**, 19.007 vs
16.401 ms, 0.5%/0.4% spreads). It is the phase-47 short-string locality cost,
not this fold: the same row measured +15.4% in the phase-49 comparison, the
incremental pre-fold A/B puts it at -0.26% (inside its spread), and it is the
last item in `TASKS.md`. `ffi/string` (+4.7%) and `algorithms/comparator_sort`
(+3.6%, with 4.0%/5.3% spreads in the two builds) are the layout-sensitive
rows this run; `strops/reverse`, `buffer/ref`, `fmt/str`, `strfast/char` and
`buffer/encbuf` are all within +2.5% with sub-2% spreads except where noted.
`math/random`, the layout canary, is -0.3%.

### Per-benchmark medians

| Benchmark | Ours (ms) | Upstream (ms) | Delta | Ours spread | Upstream spread | Checksum |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| algorithms/comparator_sort | 18.112 | 17.489 | +3.6% | 4.0% | 5.3% | 963484782 |
| algorithms/fib | 31.922 | 31.918 | +0.0% | 0.1% | 0.2% | 25000000 |
| algorithms/matmul | 13.278 | 13.392 | -0.9% | 2.8% | 2.9% | 5212 |
| algorithms/quicksort | 15.360 | 15.409 | -0.3% | 1.6% | 1.0% | 106426113807872 |
| algorithms/search | 21.606 | 21.573 | +0.2% | 0.2% | 0.1% | 59994 |
| algorithms/sieve | 26.453 | 26.374 | +0.3% | 2.6% | 3.7% | 216816 |
| bit/hex | 13.385 | 23.398 | -42.8% | 0.6% | 0.8% | 54308910816 |
| bit/mix | 25.773 | 25.758 | +0.1% | 0.3% | 0.1% | 343364547264 |
| bit/shift | 11.095 | 22.909 | -51.6% | 1.4% | 0.1% | 126242226395 |
| bit64/mix | 24.553 | 24.557 | -0.0% | 0.1% | 0.1% | 37665272586475 |
| bit64/shift | 24.807 | 24.791 | +0.1% | 0.3% | 0.5% | 225781289535667 |
| bit64/tohex | 14.767 | 25.341 | -41.7% | 0.7% | 0.4% | 31621301 |
| buffer/codec | 14.691 | 22.456 | -34.6% | 1.3% | 7.4% | 2565920000 |
| buffer/encbuf | 19.827 | 19.609 | +1.1% | 4.3% | 4.1% | 5002000000 |
| buffer/get | 22.658 | 26.690 | -15.1% | 1.4% | 3.8% | 412000000 |
| buffer/put | 18.404 | 20.371 | -9.7% | 0.2% | 0.3% | 26178776000 |
| buffer/putf | 17.862 | 20.714 | -13.8% | 1.6% | 0.5% | 3608759000 |
| buffer/ref | 28.263 | 27.993 | +1.0% | 2.8% | 2.2% | 337941120 |
| buffer/reserve | 20.598 | 28.800 | -28.5% | 0.4% | 0.2% | 7200012000000 |
| buffer/set | 22.897 | 24.595 | -6.9% | 1.5% | 0.5% | 285525000 |
| buffer/skip | 17.644 | 17.641 | +0.0% | 0.1% | 0.2% | 31992000000 |
| call/assert | 17.674 | 17.681 | -0.0% | 0.1% | 0.2% | 6480032400000 |
| call/pcall | 14.289 | 14.279 | +0.1% | 1.0% | 0.5% | 23520016800000 |
| call/tailcall | 14.907 | 14.834 | +0.5% | 0.5% | 1.2% | 8640007200000 |
| call/vararg | 18.348 | 18.350 | -0.0% | 0.3% | 0.2% | 46080144000000 |
| call/xpcall | 20.195 | 20.181 | +0.1% | 0.1% | 0.1% | 84000000 |
| cdata/arith | 18.490 | 18.467 | +0.1% | 0.2% | 0.2% | 256467208000000 |
| cdata/divmod | 11.471 | 22.954 | -50.0% | 0.4% | 0.2% | 23497125644211 |
| cdata/tonumber | 21.827 | 21.830 | -0.0% | 0.1% | 0.1% | 38388128 |
| closure/iterator | 15.779 | 15.788 | -0.1% | 0.2% | 0.8% | 17280014400000 |
| closure/upvalue | 19.668 | 19.674 | -0.0% | 0.1% | 0.2% | 24000000 |
| conv/tonumber | 14.626 | 25.176 | -41.9% | 0.5% | 3.9% | 450001500000 |
| conv/tostring | 12.287 | 22.364 | -45.1% | 0.2% | 0.2% | 1688895 |
| conv/tostring_kinds | 8.981 | 14.255 | -37.0% | 0.2% | 0.8% | 2012223 |
| coroutine/resume | 18.533 | 18.558 | -0.1% | 2.3% | 4.9% | 80000200000 |
| coroutine/wrap | 18.177 | 18.261 | -0.5% | 1.4% | 1.9% | 320000400000 |
| ffi/alloc | 19.643 | 19.632 | +0.1% | 0.0% | 0.2% | 2400024000000 |
| ffi/cast | 16.767 | 16.768 | -0.0% | 0.2% | 0.3% | 2000980000000 |
| ffi/copy | 16.163 | 16.158 | +0.0% | 0.5% | 0.8% | 386562440 |
| ffi/copy_big | 15.769 | 15.627 | +0.9% | 4.7% | 0.7% | 49330201 |
| ffi/copy_str | 5.752 | 16.375 | -64.9% | 0.2% | 0.2% | 461363675 |
| ffi/fill | 12.832 | 16.472 | -22.1% | 0.2% | 0.2% | 571492261 |
| ffi/fill_big | 14.196 | 15.305 | -7.2% | 1.0% | 1.6% | 50799146 |
| ffi/memcpy | 18.173 | 17.898 | +1.5% | 0.1% | 0.2% | 120 |
| ffi/string | 14.327 | 13.683 | +4.7% | 0.9% | 1.6% | 335750000 |
| ffi/struct_sum | 15.742 | 15.746 | -0.0% | 0.6% | 0.4% | 1200000000000 |
| ffi/typeof | 19.646 | 19.636 | +0.1% | 0.1% | 0.1% | 54000000 |
| ffi/xof | 19.642 | 19.640 | +0.0% | 0.1% | 0.1% | 192000000 |
| fmt/char | 20.079 | 19.895 | +0.9% | 0.8% | 1.8% | 133997300 |
| fmt/int | 14.825 | 20.927 | -29.2% | 0.8% | 1.3% | 4215240 |
| fmt/str | 18.995 | 18.862 | +0.7% | 1.0% | 0.7% | 18125000 |
| io/flush | 35.391 | 35.364 | +0.1% | 0.2% | 0.1% | 7200000 |
| io/write | 38.491 | 38.496 | -0.0% | 0.4% | 0.2% | 28800000 |
| iter/ipairs | 20.527 | 20.531 | -0.0% | 0.1% | 0.3% | 12500012500000 |
| iter/next | 19.007 | 16.401 | +15.9% | 0.5% | 0.4% | 64000800000 |
| iter/pairs | 17.578 | 17.584 | -0.0% | 0.6% | 0.2% | 400002000000 |
| math/clamp | 12.153 | 24.549 | -50.5% | 0.7% | 0.1% | 604800000 |
| math/ldexp | 7.078 | 19.639 | -64.0% | 0.7% | 0.2% | 920700000 |
| math/pow | 16.495 | 16.802 | -1.8% | 0.3% | 0.2% | 104857500000 |
| math/random | 15.742 | 15.784 | -0.3% | 1.2% | 0.6% | 2001687077 |
| math/round | 26.463 | 26.454 | +0.0% | 0.1% | 0.0% | 96000008000000 |
| math/sqrt | 29.657 | 29.659 | -0.0% | 0.0% | 0.0% | 5329332000 |
| numeric/bit_mix | 20.457 | 20.454 | +0.0% | 0.1% | 0.0% | 377065184 |
| numeric/float_mix | 19.091 | 19.097 | -0.0% | 0.1% | 0.1% | 125000011250000 |
| numeric/int_sum | 16.939 | 16.964 | -0.1% | 0.6% | 1.3% | 400000020000000 |
| oop/arith | 13.764 | 13.754 | +0.1% | 0.1% | 0.2% | 16800000 |
| oop/chain | 14.725 | 14.733 | -0.1% | 0.1% | 0.1% | 60000000 |
| oop/method | 15.727 | 15.726 | +0.0% | 0.1% | 0.1% | 46080028800000 |
| pattern/gmatch | 12.151 | 14.925 | -18.6% | 1.6% | 0.9% | 1200000 |
| pattern/gsub | 11.454 | 15.541 | -26.3% | 1.4% | 1.1% | 1011850 |
| pattern/match | 8.654 | 15.110 | -42.7% | 0.8% | 0.2% | 432700 |
| raw/access | 17.610 | 17.612 | -0.0% | 0.4% | 0.4% | 156000000 |
| raw/equal | 16.015 | 16.020 | -0.0% | 0.3% | 0.4% | 1500000 |
| refl/debug_getmetatable | 21.563 | 21.392 | +0.8% | 0.9% | 1.1% | 21000000 |
| refl/getfenv | 32.901 | 32.899 | +0.0% | 0.0% | 0.1% | 10000110000000 |
| refl/getmetatable | 24.662 | 24.712 | -0.2% | 8.9% | 2.0% | 70000000 |
| refl/setmetatable | 19.649 | 19.638 | +0.1% | 0.2% | 0.0% | 72000042000000 |
| refl/type | 31.226 | 31.858 | -2.0% | 0.2% | 0.4% | 12000000 |
| strfast/byte | 24.646 | 25.426 | -3.1% | 0.0% | 0.1% | 2970000000 |
| strfast/byte_neg | 23.023 | 23.813 | -3.3% | 0.3% | 0.4% | 2376000000 |
| strfast/bytes | 19.906 | 20.711 | -3.9% | 0.5% | 0.3% | 2375992872 |
| strfast/char | 22.742 | 22.187 | +2.5% | 0.4% | 0.8% | 253499944 |
| strfast/rep | 1.038 | 27.057 | -96.2% | 0.3% | 0.8% | 20400000 |
| strfast/rep_sep | 0.668 | 14.675 | -95.4% | 13.2% | 0.7% | 12250000 |
| strfast/sub | 24.514 | 27.959 | -12.3% | 0.4% | 0.9% | 311999980 |
| string/concat | 17.282 | 19.473 | -11.3% | 1.6% | 0.6% | 4735200 |
| string/find | 15.423 | 15.412 | +0.1% | 0.9% | 3.9% | 12000000 |
| string/format | 11.175 | 20.385 | -45.2% | 1.1% | 0.7% | 3866680 |
| strops/lower | 22.028 | 22.096 | -0.3% | 0.1% | 0.2% | 275400000 |
| strops/reverse | 20.944 | 21.104 | -0.8% | 0.9% | 0.4% | 232800000 |
| strops/upper | 22.068 | 22.130 | -0.3% | 0.1% | 0.8% | 198600000 |
| table/alloc_sum | 32.730 | 32.732 | -0.0% | 0.0% | 0.1% | 2000040000000 |
| table/array_sum | 24.781 | 24.775 | +0.0% | 0.1% | 0.2% | 200010000000 |
| table/concat_bounds | 13.471 | 28.630 | -52.9% | 6.4% | 1.4% | 8710800 |
| table/concat_num | 12.224 | 34.446 | -64.5% | 3.6% | 0.4% | 8933580 |
| table/concat_sepnum | 13.288 | 28.806 | -53.9% | 3.2% | 1.6% | 8711440 |
| table/hash_sum | 32.884 | 32.857 | +0.1% | 1.1% | 1.1% | 800400000 |
| table/insert_remove | 23.977 | 24.461 | -2.0% | 2.6% | 0.8% | 360018000200000 |
| table/new | 16.368 | 16.366 | +0.0% | 0.2% | 0.1% | 200000010000000 |
| table/new_var | 0.508 | 19.990 | -97.5% | 1.4% | 2.2% | 180000300000 |
| table/reuse | 21.085 | 21.078 | +0.0% | 0.1% | 0.3% | 14403600000 |
| unpack/spread | 19.659 | 19.645 | +0.1% | 0.2% | 0.1% | 1500057000000 |
| unpack/window | 20.626 | 20.629 | -0.0% | 0.1% | 0.1% | 2941096200000 |

### What the phase-50 run adds to the picture

The 103-row table above and the phase-50 pre-fold A/B are the two halves of
the same measurement: the fold alone is -3.66% geomean / -2.68% totals against
`b08edbb`, and its per-row wins (copy_str -64.9%, ldexp -63.9%, bit/shift
-51.4%, clamp -50.4%) survive in the upstream comparison at nearly the same
size (copy_str -64.9%, ldexp -64.0%, bit/shift -51.6%, clamp -50.5%), because
upstream has no fold either. The three-op fixup adds -1.62% on a 39-benchmark
modulo-heavy subset and -10.7% on a pure `i % k` loop over `ac98c26`.

## Phase 51: compiled bracket classes (2026-12-14)

`matchbracketclass()` re-parsed the class source for every input byte: for
`[%a_][%w_]*` over a 156 KB source that is up to eight comparisons plus a
`match_class()` call per byte. The discovery profile put the pattern matcher
at 25.7% of the macro C profile (`matchbracketclass` 5.8%, `match_class`
4.0%, `classend` 2.9%, `singlematch` 0.7%).

This phase compiles a bracket class once into a 256-bit accept set
(`bclass_compile()` in `src/lib_string.c`) and keeps it in `global_State`
(`PClassSlot pclass[8]` in `src/lj_obj.h`). A byte test becomes
`map[c>>5] >> (c&31) & 1`. The two run-length loops consume the map:

* the prefix scan (`bclass_find_start`, which `find`/`gmatch`/`gsub` use to
  skip to the next possible start), and
* greedy expansion (`bclass_max_expand`, i.e. `[...]*` / `[...]+`).

Every other bracket use — `match()`, `min_expand()`, `%f` frontiers, all
single-byte tests — keeps the original per-byte scan, so those paths are
unchanged. `%d`/`%a`/`.`-style items never touch the cache at all.

Design constraints that came out of the measurements:

* Compilation calls `match_class()`, so there is exactly one definition of
  what `%a..%z` / `%A..%Z` / `%z` match: no duplicated class tables to drift.
* A slot is validated by the class source bytes themselves, not only by the
  pattern pointer. A freed pattern string and a new one allocated at the same
  address therefore cannot return a stale map.
* Slots are searched linearly and evicted round-robin. A direct-mapped slot
  was tried first and was catastrophic: `[%a_]` and `[%w_]` sit four bytes
  apart in `[%a_][%w_]*`, hashed to the same slot, and both recompiled at
  *every* subject position — **+838%** on `gsub [%a_][%w_]*`.
* Runs shorter than 16 bytes keep the plain scan (`LJ_PCLASS_MINSCAN`), so a
  one-off tiny `find`/`match` pays no lookup and no compile.
* `singlematch()` is pinned `LJ_NOINLINE`. With the new functions in the
  file, GCC began inlining it into `match()`, growing `match.part.0` from
  0x562 to 0x647 bytes and costing ~7% on the tiny-pattern microbenchmarks.
  Pinned out of line, `match()` has exactly the same size as at `2806d44`.

### Same-runner A/B

Base is `2806d44` (phase 50). Interleaved pairs, medians. The first table is
a lexer-like pass over a 156 KB Lua-source-like string (gsub/gmatch/find with
bracket classes); the second is the same workload separated into one shape
per line; the third is the cache-neutrality guard.

| workload (156 KB subject) | base | phase 51 | delta |
| --- | ---: | ---: | ---: |
| gsub `[%a_][%w_]*` | 57.255 | 38.014 | -33.6% |
| gsub `[%d]+` | 36.089 | 14.729 | -59.2% |
| gsub `[0-9a-f]+` | 55.377 | 44.777 | -19.1% |
| gmatch `[%a_][%w_]*` | 66.097 | 43.710 | -33.9% |
| gmatch `[%d]+` | 39.093 | 17.040 | -56.4% |
| gmatch `[0-9a-f]+` | 72.428 | 59.688 | -17.6% |
| find `[0-9a-f]+` (loop) | 78.634 | 74.266 | -5.6% |
| identifier scan (`ident`) | 66.114 | 43.711 | -33.9% |
| digit scan (`num`) | 42.805 | 22.496 | -47.4% |
| line split (`line`) | 4.791 | 3.074 | -35.8% |
| hex scan (`hex`) | 72.540 | 62.411 | -14.0% |

`find` gains least because a failed position still falls through to
`match()`/`singlematch()`, which keep the per-byte scan; the win is in the
run-length loops themselves.

Neutrality guard — 2M calls of one-off tiny patterns, where no run is long
enough to justify a lookup:

| workload (2M calls) | base | phase 51 | delta |
| --- | ---: | ---: | ---: |
| `find("q", 1, true)` | 1.865 | 1.866 | +0.1% |
| `find("^q")` | 71.579 | 72.172 | +0.8% |
| `find("^[0-9a-f]")` | 90.612 | 90.492 | -0.1% |
| `find("^[%a_]")` | 93.534 | 93.374 | -0.2% |
| `find("^[a-z]")` | 88.437 | 88.395 | -0.0% |

### Deterministic checks

* **Byte-exact equivalence against upstream.** A matrix of 39 class forms
  (`[abc]`, `[^abc]`, ranges, `%a`/`%A`/`%w_`/`%W`/`%z`/`%Z`/`%k`,
  `[]]`, `[%]]`, `[a-]`, `[-a]`, `[%a-z]`, `[0-9-]`, …) is tested over all
  256 byte values through four paths: anchored single-item match, greedy
  expansion length, unanchored `gmatch` count, and `gsub` output length.
  The resulting 10,553-byte digest is identical on this build and on
  pristine `b82d612`.
* **New regression test.** `test/regression/tests/test_pattern_class.lua`
  (268 assertions) checks every class against an explicit hand-written byte
  predicate, expansion/scan counts, cache pressure (40 classes through 8
  slots), `%f` frontiers, JIT-on vs JIT-off parity, long classes that take
  the uncompiled scan, and freshly built patterns. It passes on this build
  **and** on pristine upstream, so it pins Lua 5.1 semantics, not this
  implementation.
* Two real bugs were caught by the digest before any benchmark was recorded:
  an inverted lower/upper-case convention for `%`-classes, and the
  direct-mapped cache collision described above.

### Full suite

`bench/run_bench.sh` against the `2806d44` baseline report: **103/103
checksums identical**, no benchmark beyond the 20%/0.5 ms slowdown tolerance
("Baseline comparison passed"), geometric mean **0.9968 (-0.32%)**, totals
**-0.42%** — i.e. neutral, as expected since `bench/pattern.lua` uses `%d+`
and `%a+` and contains no bracket classes. Rows: `pattern/gmatch` -1.2%,
`pattern/gsub` -0.0%, `pattern/match` +0.4%, `string/find` -3.8%.

`-jv` on `bench/pattern.lua` records 14 traces / 0 aborts on both builds.
The only per-file difference in the report (`strfast.lua` 13 vs 14 traces)
reproduces on either build across repeated runs (base: 14, 13, 13, 14, 13;
phase 51: 13, 13, 13, 14, 13), so it is trace-hotcount nondeterminism, not
this change.

## Phase 52: contiguous bump chunks under the short-string free lists (2026-12-14)

Phase 47 replaced the phase-42 short-string arena with per-size-class free
lists: dead blocks recycle cheaply, but a *fresh* short string is an
individual malloc, so a table built by `"k"..i` scatters its equal-length key
headers across the heap. `iter/next` is the visible cost: an explicit
`next(t, k)` re-hashes the key (`lj_tab_keyindex()` reads `str->hash`), so the
loop dereferences 80k dispersed headers per pass and measured **+15.9% versus
upstream** in the phase-50 comparison, while `pairs`/`ipairs` (which never
re-hash) stayed neutral.

This phase puts an arena back *under* the free lists rather than replacing
them:

* each `lj_str_size()` class owns one 8 KB bump chunk (`LJ_STRCHUNK_SIZE`);
  `lj_str_poolget()` still pops the class free list first and only carves a
  fresh block when that list is empty;
* the chunk header links every chunk into `g->strchunks`, so state close frees
  them wholesale;
* `GCstr.hashalg` bit 7 (`STR_ARENA`) records arena ownership while the
  dense-hash flag stays in bit 0: `STR_HASHALG()` masks every hash test and
  `lj_str_alloc()` ORs the arena bit back when it writes the algorithm, so a
  recycled arena block never reaches `lj_mem_free()`;
* `strpoolbytes + strchunkbytes <= strpoolcap` keeps the phase-48 budget
  exact. An arena block that is swept is pooled without a second charge (its
  chunk already carries it), non-arena blocks over budget still go back to the
  allocator, and `gc.total` keeps the phase-47 convention (each handed-out
  block adds its size, each pooled block subtracts it).

### A/B against the pre-change build (`c8ab398`)

Targeted run: `iter.lua`, `fmt.lua`, `conv.lua`, `string.lua`, `buffer.lua`
and `table.lua` (31 benchmarks), five interleaved rounds of `RUNS=7`, both
builds pinned to one CPU at equal-length paths. Geomean of ours/base is
**-0.13%**, and each build's own split-half range is -0.79..+0.60% (base) and
-0.42..+0.40% (new), so the suite-level result is neutral. The intended row
moves decisively:

| Benchmark | Base (ms) | Phase 52 (ms) | Delta | Base spread | Phase 52 spread |
| --- | ---: | ---: | ---: | ---: | ---: |
| iter/next | 15.251 | 13.427 | -11.96% | 1.0% | 3.1% |
| table/hash_sum | 26.881 | 26.631 | -0.93% | 4.1% | 0.8% |
| conv/tostring | 10.476 | 10.384 | -0.88% | 0.6% | 1.1% |
| iter/pairs | 12.978 | 12.941 | -0.29% | 1.7% | 2.2% |
| iter/ipairs | 11.822 | 11.810 | -0.10% | 1.8% | 2.9% |
| string/format | 8.942 | 9.010 | +0.76% | 0.6% | 2.0% |
| table/concat_num | 7.789 | 7.876 | +1.12% | 4.0% | 1.7% |
| buffer/putf | 12.987 | 13.229 | +1.86% | 4.1% | 3.6% |
| table/concat_bounds | 8.048 | 8.352 | +3.78% | 3.5% | 3.5% |
| fmt/int | 11.500 | 11.953 | +3.94% | 0.3% | 0.6% |

`fmt/int` and the two `table/concat_*` rows create one fresh short string per
iteration; their combined effect is 0.04% of the 103-row geometric mean and
they keep their pre-existing spread. `iter/next` is the row this phase exists
for: an explicit-next loop reads the same 80k key headers every pass, and
putting equal-length keys in one chunk brings it back to upstream's range
(13.906 vs 13.851 ms, +0.4%, in the phase-52 upstream comparison below).

Full suite: five interleaved pinned rounds of `RUNS=5` give a 5-round median
geomean of **+0.71%** (new/base, totals +0.58%). The six earlier unpinned
rounds give +0.21% (totals +0.08%, 55/103 rows faster). A same-bytes control
-- the identical `base` binary copied to an equal-length path, five
interleaved pinned rounds -- lands at **-0.30%**, with paired rounds from
-1.36% to +0.90%, so both suite-level numbers sit inside the
invocation/build noise band. Two rows carry most of the positive residue and
both are known layout artifacts: `ffi/fill_big` (+35.3% in that set; see
below) and `fmt/int` (+5.3%); excluding them the 5-round median geomean is
+0.37%. The change is therefore neutral at suite level, not a broad slowdown.

### `ffi/fill_big` is the invocation-layout canary again

This row does 4096-byte `ffi.fill` calls and never touches the string pool, so
it cannot be a phase-52 behavior change. The phase-52 upstream comparison
lists it at 8.773 vs 6.721 ms (+30.5%) and the pinned A/B at 8.809 vs
6.511 ms (+35.3%); re-running `bench/ffi.lua` in 20 fresh processes per build
reproduces the documented bimodality:

| Build | `ffi/fill_big` over 20 fresh processes (ms) |
| --- | --- |
| base | 6.560, 6.604, 6.647, then 8.530-8.673 (17 slow) |
| phase 52 | 6.495-6.670 in 14 runs; 6.902, 7.162, 8.244, 8.540, 9.405, 12.421 |
| upstream `b82d612` | 6.214-6.744 (12/12 fast) |

The fast mode is 6.2-6.7 ms and the slow mode 8.2-12.4 ms; which mode a
process picks moves with JIT mcode placement and is not stable across builds
or report rounds. Phase 52 stays under 8 ms in 16 of 20 isolated processes,
the base build in only 3 of 20, and the same-bytes control put both copies
at 6.58/6.62 ms. The two report-level +30% readings are the slow mode landing
in the "ours" reports, not an arena cost.

### Deterministic checks and the regression file

* All 103 checksums are identical in every full-suite report (22 A/B, 20
  upstream-comparison and 10 same-bytes-control reports) and all 31 in every
  focused report; no workload changed.
* `-jv` on a probe that builds 20k string keys and formats 2k rows records
  the identical trace list on base and phase 52. `-jdump=i` shows the same IR
  op sequence and op counts with only two global-table `HREFK` slot indices
  different (hash-table insertion order, not hash values).
* A `-DLUAJIT_USE_ASSERT` build passes 20 stress iterations of table-key
  churn, intern-table resize, `string.rep` and `string.format`, plus
  `test_strpool`, `test_strbudget`, `test_strops`, `test_strintern` and the
  new file.
* New regression `test/regression/tests/test_strarena.lua` (37,614
  assertions): carves multi-class bursts with every string live, sweeps and
  rebuilds the same payloads through the recycled path, grows/rehashes a 40k
  string-keyed table, checks reserved words and `loadstring`, compares
  library-built lengths, checks that churn keeps `collectgarbage("count")`
  flat, and checks JIT/interpreter parity. It passes on pristine `b82d612`
  as well.
* Two of the four full `./check.sh` runs made during this phase hit the
  documented `unpack.lua` 4-vs-5 recorder race in `test_bench_suite.lua`
  (predating this change; see the phase-50 section). Six direct reruns of that
  file and the final full run pass. Final `./check.sh`: **56 regression
  files**, the 101-assertion unit suite, and the vendored corpus at 505/508
  (3 allowlisted 2016-era expectations).

## Upstream comparison, phase 52 (2026-12-14)

Refresh run at `0b67a4b` (phase 52). Pristine upstream `b82d612` (the vendored
commit, still upstream `HEAD`) was cloned and built with plain `make`; both
builds were installed at equal-length paths (`/tmp/opencode/upst` and
`/tmp/opencode/curx`) with their own `jit/` directories.
`bench/run_bench.sh` (`RUNS=5`, all 24 files, 103 benchmarks) ran five
interleaved rounds per build under `taskset -c 2`; each cell is the median of
that build's five report medians at 3-decimal resolution, and `spread` is the
build's own max-min over the five medians.

### Result

- All **103 benchmarks produced the same checksum** on both builds in all 10 reports.
- Geometric mean of ours/upstream: **0.7913 (-20.87%)**.
- Median |delta|: **1.250%**; 45/103 within ±1%, 62/103 within ±2%.
- Total of the 103 medians: 1421.884 ms vs upstream 1657.679 ms (-14.2%).
- `-jv`: 303 traces and 0 aborts on both builds in the canonical round, and
  the trace counts are identical for all 24 benchmark files there. Rounds 2,
  4 and 5 are also 303/0 on both; upstream round 3 shows one transient
  `buffer.lua` abort (21 traces) that never reappears and cannot be caused by
  this tree. No `unpack.lua`/`strfast.lua` hotcount drift appears in this
  five-round set; no unretried abort.
- `./check.sh` passes: 56 regression files, the 101-assertion unit suite and
  the vendored corpus at 505/508 (3 allowlisted 2016-era expectations).

Phase 52 leaves the headline shape intact: string creation/formatting, pattern
matching, buffer lengths, `cdata` division and allocation elimination carry
the gain, and `iter/next` is no longer the outlier it was in the phase-50
comparison (+0.4% here, inside its 4.5%/3.9% spreads, versus +15.9% there).
The one large row in this run is `ffi/fill_big` (+30.5%), the known
invocation-layout canary discussed above; excluding it the geometric mean is
0.7875 (-21.3%). The other positive rows are small and spread-dominated:
`table/new` +1.8%, `algorithms/comparator_sort` +1.5%, `strops/reverse` +1.3%
(11.7% spread), `table/alloc_sum` +1.3%, `table/array_sum` +1.2% and
`unpack/window` +1.2%. `math/random`, the layout canary, is -0.2%.

### Per-benchmark medians

| Benchmark | Ours (ms) | Upstream (ms) | Delta | Ours spread | Upstream spread | Checksum |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| algorithms/comparator_sort | 13.464 | 13.264 | +1.5% | 4.0% | 3.4% | 963484782 |
| algorithms/fib | 17.485 | 17.448 | +0.2% | 3.8% | 2.4% | 25000000 |
| algorithms/matmul | 7.750 | 8.173 | -5.2% | 3.5% | 6.4% | 5212 |
| algorithms/quicksort | 12.830 | 12.866 | -0.3% | 5.6% | 2.4% | 106426113807872 |
| algorithms/search | 20.325 | 20.347 | -0.1% | 4.7% | 2.4% | 59994 |
| algorithms/sieve | 23.118 | 23.696 | -2.4% | 6.1% | 15.9% | 216816 |
| bit/hex | 11.598 | 20.458 | -43.3% | 1.4% | 3.1% | 54308910816 |
| bit/mix | 16.906 | 17.115 | -1.2% | 2.3% | 2.5% | 343364547264 |
| bit/shift | 7.746 | 18.732 | -58.6% | 2.0% | 3.7% | 126242226395 |
| bit64/mix | 19.027 | 18.938 | +0.5% | 3.3% | 3.5% | 37665272586475 |
| bit64/shift | 19.248 | 19.213 | +0.2% | 3.8% | 3.4% | 225781289535667 |
| bit64/tohex | 12.564 | 21.921 | -42.7% | 5.6% | 4.1% | 31621301 |
| buffer/codec | 11.659 | 18.609 | -37.3% | 2.2% | 10.1% | 2565920000 |
| buffer/encbuf | 15.605 | 15.763 | -1.0% | 2.5% | 5.0% | 5002000000 |
| buffer/get | 15.336 | 17.871 | -14.2% | 2.6% | 7.8% | 412000000 |
| buffer/put | 16.065 | 16.175 | -0.7% | 1.7% | 2.2% | 26178776000 |
| buffer/putf | 13.321 | 15.713 | -15.2% | 2.2% | 3.1% | 3608759000 |
| buffer/ref | 23.190 | 23.034 | +0.7% | 1.0% | 4.6% | 337941120 |
| buffer/reserve | 18.137 | 19.883 | -8.8% | 1.8% | 8.4% | 7200012000000 |
| buffer/set | 16.141 | 17.692 | -8.8% | 4.6% | 2.8% | 285525000 |
| buffer/skip | 19.024 | 19.130 | -0.6% | 2.8% | 3.4% | 31992000000 |
| call/assert | 14.044 | 14.042 | +0.0% | 1.8% | 6.2% | 6480032400000 |
| call/pcall | 10.841 | 11.008 | -1.5% | 0.9% | 4.1% | 23520016800000 |
| call/tailcall | 9.143 | 9.190 | -0.5% | 1.3% | 7.6% | 8640007200000 |
| call/vararg | 12.545 | 12.639 | -0.7% | 1.8% | 5.2% | 46080144000000 |
| call/xpcall | 15.489 | 15.685 | -1.2% | 1.5% | 5.8% | 84000000 |
| cdata/arith | 13.611 | 13.617 | -0.0% | 1.8% | 3.4% | 256467208000000 |
| cdata/divmod | 10.008 | 19.886 | -49.7% | 1.9% | 2.5% | 23497125644211 |
| cdata/tonumber | 18.146 | 18.252 | -0.6% | 1.7% | 2.5% | 38388128 |
| closure/iterator | 13.897 | 14.013 | -0.8% | 3.0% | 2.4% | 17280014400000 |
| closure/upvalue | 11.437 | 11.443 | -0.1% | 2.4% | 0.9% | 24000000 |
| conv/tonumber | 12.382 | 21.578 | -42.6% | 1.9% | 2.5% | 450001500000 |
| conv/tostring | 10.503 | 19.828 | -47.0% | 1.4% | 1.5% | 1688895 |
| conv/tostring_kinds | 7.253 | 11.604 | -37.5% | 2.1% | 2.2% | 2012223 |
| coroutine/resume | 12.114 | 12.860 | -5.8% | 4.6% | 6.3% | 80000200000 |
| coroutine/wrap | 13.280 | 13.391 | -0.8% | 2.0% | 6.8% | 320000400000 |
| ffi/alloc | 13.677 | 13.719 | -0.3% | 2.5% | 2.0% | 2400024000000 |
| ffi/cast | 13.105 | 13.265 | -1.2% | 2.6% | 1.8% | 2000980000000 |
| ffi/copy | 10.198 | 10.109 | +0.9% | 4.0% | 2.4% | 386562440 |
| ffi/copy_big | 8.391 | 8.386 | +0.1% | 6.8% | 3.7% | 49330201 |
| ffi/copy_str | 4.734 | 14.515 | -67.4% | 12.0% | 2.4% | 461363675 |
| ffi/fill | 11.146 | 12.898 | -13.6% | 2.1% | 2.1% | 571492261 |
| ffi/fill_big | 8.773 | 6.721 | +30.5% | 2.5% | 2.6% | 50799146 |
| ffi/memcpy | 10.508 | 10.568 | -0.6% | 1.4% | 1.8% | 120 |
| ffi/string | 9.521 | 9.794 | -2.8% | 9.2% | 14.7% | 335750000 |
| ffi/struct_sum | 10.011 | 10.088 | -0.8% | 1.8% | 3.5% | 1200000000000 |
| ffi/typeof | 11.307 | 11.443 | -1.2% | 3.2% | 2.4% | 54000000 |
| ffi/xof | 11.332 | 11.376 | -0.4% | 3.1% | 2.9% | 192000000 |
| fmt/char | 15.643 | 16.231 | -3.6% | 3.5% | 1.6% | 133997300 |
| fmt/int | 12.152 | 16.995 | -28.5% | 2.9% | 1.8% | 4215240 |
| fmt/str | 12.149 | 12.217 | -0.6% | 3.7% | 3.0% | 18125000 |
| io/flush | 23.595 | 23.819 | -0.9% | 2.9% | 2.1% | 7200000 |
| io/write | 26.573 | 26.405 | +0.6% | 5.2% | 10.0% | 28800000 |
| iter/ipairs | 12.085 | 12.306 | -1.8% | 4.0% | 3.4% | 12500012500000 |
| iter/next | 13.906 | 13.851 | +0.4% | 4.5% | 3.9% | 64000800000 |
| iter/pairs | 13.370 | 13.397 | -0.2% | 2.9% | 2.9% | 400002000000 |
| math/clamp | 10.332 | 19.979 | -48.3% | 3.6% | 2.2% | 604800000 |
| math/ldexp | 5.629 | 17.100 | -67.1% | 4.0% | 2.7% | 920700000 |
| math/pow | 12.937 | 13.115 | -1.4% | 3.9% | 2.4% | 104857500000 |
| math/random | 16.568 | 16.596 | -0.2% | 3.0% | 3.1% | 2001687077 |
| math/round | 20.041 | 20.104 | -0.3% | 3.2% | 2.2% | 96000008000000 |
| math/sqrt | 22.232 | 22.396 | -0.7% | 4.7% | 2.4% | 5329332000 |
| numeric/bit_mix | 17.791 | 17.855 | -0.4% | 2.4% | 1.3% | 377065184 |
| numeric/float_mix | 10.697 | 10.765 | -0.6% | 5.6% | 1.6% | 125000011250000 |
| numeric/int_sum | 13.326 | 13.459 | -1.0% | 6.8% | 4.2% | 400000020000000 |
| oop/arith | 16.065 | 16.063 | +0.0% | 2.4% | 3.3% | 16800000 |
| oop/chain | 8.560 | 8.627 | -0.8% | 3.0% | 2.8% | 60000000 |
| oop/method | 10.848 | 10.944 | -0.9% | 3.0% | 3.0% | 46080028800000 |
| pattern/gmatch | 9.523 | 11.361 | -16.2% | 4.3% | 7.2% | 1200000 |
| pattern/gsub | 7.883 | 11.582 | -31.9% | 2.1% | 3.6% | 1011850 |
| pattern/match | 7.018 | 12.831 | -45.3% | 3.6% | 3.6% | 432700 |
| raw/access | 12.128 | 12.191 | -0.5% | 5.7% | 5.4% | 156000000 |
| raw/equal | 12.203 | 12.221 | -0.1% | 3.6% | 5.6% | 1500000 |
| refl/debug_getmetatable | 15.157 | 15.246 | -0.6% | 2.2% | 2.8% | 21000000 |
| refl/getfenv | 23.960 | 23.946 | +0.1% | 2.3% | 2.6% | 10000110000000 |
| refl/getmetatable | 14.578 | 15.019 | -2.9% | 2.9% | 8.3% | 70000000 |
| refl/setmetatable | 14.480 | 14.482 | -0.0% | 2.7% | 2.1% | 72000042000000 |
| refl/type | 22.650 | 22.943 | -1.3% | 1.7% | 3.9% | 12000000 |
| strfast/byte | 19.449 | 20.148 | -3.5% | 2.6% | 1.8% | 2970000000 |
| strfast/byte_neg | 15.385 | 16.046 | -4.1% | 4.0% | 2.6% | 2376000000 |
| strfast/bytes | 15.717 | 16.258 | -3.3% | 1.8% | 3.6% | 2375992872 |
| strfast/char | 16.599 | 18.218 | -8.9% | 7.4% | 6.1% | 253499944 |
| strfast/rep | 0.779 | 22.017 | -96.5% | 2.8% | 2.8% | 20400000 |
| strfast/rep_sep | 0.548 | 11.959 | -95.4% | 3.3% | 2.0% | 12250000 |
| strfast/sub | 17.001 | 19.709 | -13.7% | 3.4% | 4.6% | 311999980 |
| string/concat | 13.322 | 15.307 | -13.0% | 4.8% | 4.9% | 4735200 |
| string/find | 10.856 | 10.923 | -0.6% | 3.1% | 4.7% | 12000000 |
| string/format | 9.156 | 17.097 | -46.4% | 1.0% | 3.6% | 3866680 |
| strops/lower | 18.157 | 18.423 | -1.4% | 10.2% | 3.3% | 275400000 |
| strops/reverse | 17.096 | 16.870 | +1.3% | 11.7% | 2.5% | 232800000 |
| strops/upper | 18.192 | 18.473 | -1.5% | 9.4% | 1.7% | 198600000 |
| table/alloc_sum | 26.015 | 25.675 | +1.3% | 5.0% | 3.6% | 2000040000000 |
| table/array_sum | 14.656 | 14.483 | +1.2% | 6.9% | 2.7% | 200010000000 |
| table/concat_bounds | 8.697 | 20.533 | -57.6% | 5.7% | 2.7% | 8710800 |
| table/concat_num | 8.366 | 25.826 | -67.6% | 6.0% | 4.0% | 8933580 |
| table/concat_sepnum | 8.708 | 20.542 | -57.6% | 3.5% | 3.6% | 8711440 |
| table/hash_sum | 27.511 | 29.336 | -6.2% | 6.9% | 1.6% | 800400000 |
| table/insert_remove | 24.135 | 24.102 | +0.1% | 3.8% | 3.2% | 360018000200000 |
| table/new | 12.883 | 12.660 | +1.8% | 4.7% | 2.0% | 200000010000000 |
| table/new_var | 0.393 | 15.276 | -97.4% | 4.8% | 3.1% | 180000300000 |
| table/reuse | 14.728 | 14.593 | +0.9% | 5.6% | 2.5% | 14403600000 |
| unpack/spread | 17.180 | 17.032 | +0.9% | 6.4% | 5.8% | 1500057000000 |
| unpack/window | 14.341 | 14.168 | +1.2% | 7.0% | 5.2% | 2941096200000 |

## Phase 53: record upvalue-free closures and safe UCLO (2026-12-16)

The macro profile left one queue item: a closure created inside a hot loop
aborted recording with `NYI: bytecode FNEW`, and a function with a child
prototype also hit the trailing `UCLO 0,0` on returns, so LuaJIT blacklisted
the enclosing prototype and left the loop interpreted. Hoisting the
per-value `gsub` callback out of the macro encoder was -10%, which put an
upper bound on what recording the closure could recover.

The recorder now handles both bytecodes conservatively:

* `BC_FNEW` materializes only upvalue-free closures (`pt->sizeuv == 0`).
  `lj_func_newL_jit()` reuses `func_newL()` with the executing function's
  environment and is called through a new `IRCALL_lj_func_newL_jit` IR call
  with `CCI_L|CCI_T` (GC check at the trace's next safe point). Prototypes
  that capture a local keep the old `NYI: bytecode FNEW` fallback.
* `BC_UCLO` becomes a no-op when no open upvalue in the current frame reaches
  the close level and no direct child prototype can capture a local at or
  above it. That second check scans `J->pt`'s child constants (`PROTO_CHILD`,
  `sizekgc`, `proto_uv()`, `PROTO_UV_LOCAL`) and keeps `UCLO` aborting when
  any nested closure could own an open upvalue in another invocation of a
  shared trace. It is deliberately coarser than the current invocation's
  open-upvalue list, and a regression covers the shared-trace case.

### A/B against the pre-change build (`1ac8fc7`)

Targeted run: 20 pinned interleaved fresh-process pairs on the reconstructed
macro workload (JSON-ish encode/decode, inspect-style printing, Lua-source
tokenizing, comparator sort, format rows, string-keyed inserts, small N-body),
checksum `14547970508` identical throughout. Base median 0.501 s, phase 53
median 0.458 s; paired median delta **-7.47%**, mean -5.90%, 15/20 pairs
faster, range -11.56%..+1.32%.

`-jv` on the same workload across five fresh processes per build: base
recorded 142-152 traces and 31-57 aborted recordings, 23-32 of them
`NYI: bytecode FNEW`, and blacklisted the encoder prototype (18 blacklist
aborts) in one of the five runs; phase 53 recorded 151-156 traces and 9-11
aborts, with exactly 3 `NYI: bytecode FNEW` each time (the remaining
upvalue-capturing callback) and zero blacklist aborts in all five runs. A
minimal per-iteration upvalue-free callback probe is deterministic: base
emits 9 `NYI: bytecode FNEW` aborts and only a return trace, phase 53 records
one loop trace and 0 aborts, with identical results. All macro and probe
checksums match.

Full suite A/B against base (`1ac8fc7`): three interleaved pinned rounds of
`RUNS=5` over all 103 benchmarks. All 103 checksums are identical, geometric
mean ours/base is 1.001503 (**+0.150%**), totals +0.071%, and median |delta|
is 0.123%. The win is on the closure-heavy macro workload; the benchmark
suite does not exercise a per-iteration closure hot loop, and its existing
303 traces / 0 aborts are unchanged.

### Deterministic checks and the regression file

* `test/regression/tests/test_fnew.lua` (added with the initial `b960cf1`
  implementation and extended here) covers per-iteration closure results and
  JIT parity, a helper returning a closure before `UCLO 0,0`, parent
  environment inheritance, distinct closure identity, escaping closures
  across GC, the upvalue-capturing fallback, an early-return `UCLO` side
  trace, and the shared-trace case where the recording invocation has no open
  upvalue but an earlier invocation created one. The last case fails on the
  intermediate `b960cf1` implementation: the old `UCLO` check returned the
  wrong value and failed to close the captured upvalue.
* Stabilized the pre-existing bounded-`TNEW` trace probe in
  `test/regression/tests/test_table_new_bound.lua` by polling in 100-call
  batches (up to 20 times) instead of assuming the first 100 calls always
  record the root trace. Hot counters are indexed by bytecode address, so the
  one-shot check intermittently missed the trace in different process
  layouts. It passed 40/40 repeated runs on this build and 20/20 on the
  pre-phase-53 build before the final check.
* Final `./check.sh`: **57 regression files**, the 101-assertion unit suite,
  and the vendored corpus at 505/508 (3 allowlisted 2016-era expectations).

## Upstream comparison, phase 53 (2026-12-16)

Refresh run at `0f52948` (phase 53). Pristine upstream `b82d612` (the vendored
commit, still upstream `HEAD`) was cloned and built with plain `make`; both
builds were installed at equal-length paths (`/tmp/opencode/upst` and
`/tmp/opencode/curx`) with their own `jit/` directories.
`bench/run_bench.sh` (`RUNS=5`, all 24 files, 103 benchmarks) ran five
interleaved rounds per build under `taskset -c 2`; each cell is the median of
that build's five report medians at 3-decimal resolution, and `spread` is the
build's own max-min over the five medians.

### Result

- All **103 benchmarks produced the same checksum** on both builds in all 10 reports.
- Geometric mean of ours/upstream: **0.7993 (-20.07%)**.
- Median |delta|: **0.790%**; 52/103 within ±1%, 64/103 within ±2%.
- Total of the 103 medians: 1906.049 ms vs upstream 2185.047 ms (-12.8%).
- `-jv`: 303 traces and 0 aborts on both builds in every round, and the
  trace counts are identical for all 24 benchmark files in all five rounds. No
  `unpack.lua`/`strfast.lua` hotcount drift appears in this five-round set;
  no unretried abort.
- `./check.sh` passes: 57 regression files, the 101-assertion unit suite and
  the vendored corpus at 505/508 (3 allowlisted 2016-era expectations).

Phase 53 leaves the headline shape intact: string creation/formatting,
pattern matching, buffer lengths, `cdata` division and allocation elimination
still carry the gain. The refresh reads slightly above phase 52 (0.7993 vs
0.7913) with all checksums and trace counts identical; the phase-53 full-suite
A/B is neutral, so that difference is run-to-run spread, not a phase-53
regression. Positive rows this round are mostly small or spread-dominated:
`ffi/string` +8.0% (6.3%/1.3% spreads), `refl/getmetatable` +5.1%
(8.8%/10.3%), `algorithms/comparator_sort` +3.0% (4.1%/4.3%), `strops/upper`
+2.3%, `strfast/char` +1.9%, `strops/lower` +1.9%, `algorithms/matmul` +1.5%
(7.7%/0.7%), and 12 more rows between +1.2% and +1.3%. `ffi/fill_big`, the
invocation-layout canary, is -2.2% (0.3%/0.9%) after +30.5% in phase 52.
`iter/next` is +1.2% (16.592 vs 16.399 ms, 0.4%/0.7% spreads), far from the
+15.9% regression fixed by phase 52, and `math/random` is +0.4%.

### Per-benchmark medians

| Benchmark | Ours (ms) | Upstream (ms) | Delta | Ours spread | Upstream spread | Checksum |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| algorithms/comparator_sort | 17.843 | 17.329 | +3.0% | 4.1% | 4.3% | 963484782 |
| algorithms/fib | 31.914 | 31.928 | -0.0% | 0.3% | 0.2% | 25000000 |
| algorithms/matmul | 13.472 | 13.269 | +1.5% | 7.7% | 0.7% | 5212 |
| algorithms/quicksort | 15.374 | 15.442 | -0.4% | 0.4% | 2.4% | 106426113807872 |
| algorithms/search | 21.566 | 21.555 | +0.1% | 0.6% | 0.2% | 59994 |
| algorithms/sieve | 27.691 | 27.474 | +0.8% | 4.4% | 3.7% | 216816 |
| bit/hex | 13.346 | 23.376 | -42.9% | 0.9% | 0.2% | 54308910816 |
| bit/mix | 25.747 | 25.750 | -0.0% | 0.2% | 0.3% | 343364547264 |
| bit/shift | 11.062 | 22.902 | -51.7% | 1.0% | 0.0% | 126242226395 |
| bit64/mix | 24.542 | 24.537 | +0.0% | 0.1% | 0.1% | 37665272586475 |
| bit64/shift | 24.804 | 24.836 | -0.1% | 0.3% | 0.5% | 225781289535667 |
| bit64/tohex | 14.776 | 25.316 | -41.6% | 1.5% | 0.5% | 31621301 |
| buffer/codec | 14.817 | 22.579 | -34.4% | 1.8% | 2.1% | 2565920000 |
| buffer/encbuf | 20.391 | 20.320 | +0.3% | 1.3% | 1.5% | 5002000000 |
| buffer/get | 22.550 | 26.563 | -15.1% | 1.7% | 3.3% | 412000000 |
| buffer/put | 19.354 | 20.347 | -4.9% | 0.4% | 0.4% | 26178776000 |
| buffer/putf | 18.338 | 20.684 | -11.3% | 0.9% | 0.4% | 3608759000 |
| buffer/ref | 28.412 | 28.036 | +1.3% | 1.1% | 1.9% | 337941120 |
| buffer/reserve | 20.647 | 28.841 | -28.4% | 0.2% | 0.2% | 7200012000000 |
| buffer/set | 22.929 | 24.662 | -7.0% | 2.4% | 1.1% | 285525000 |
| buffer/skip | 17.633 | 17.627 | +0.0% | 0.1% | 0.1% | 31992000000 |
| call/assert | 17.664 | 17.663 | +0.0% | 0.1% | 0.1% | 6480032400000 |
| call/pcall | 14.267 | 14.299 | -0.2% | 0.7% | 1.3% | 23520016800000 |
| call/tailcall | 14.874 | 14.849 | +0.2% | 0.3% | 0.6% | 8640007200000 |
| call/vararg | 18.360 | 18.354 | +0.0% | 0.2% | 0.2% | 46080144000000 |
| call/xpcall | 20.178 | 20.176 | +0.0% | 0.3% | 0.1% | 84000000 |
| cdata/arith | 18.491 | 18.464 | +0.1% | 0.4% | 0.1% | 256467208000000 |
| cdata/divmod | 11.481 | 22.920 | -49.9% | 0.1% | 0.3% | 23497125644211 |
| cdata/tonumber | 21.811 | 21.826 | -0.1% | 0.1% | 0.1% | 38388128 |
| closure/iterator | 15.792 | 15.786 | +0.0% | 0.4% | 0.2% | 17280014400000 |
| closure/upvalue | 19.659 | 19.661 | -0.0% | 0.1% | 0.1% | 24000000 |
| conv/tonumber | 14.544 | 25.115 | -42.1% | 0.5% | 0.8% | 450001500000 |
| conv/tostring | 12.150 | 22.382 | -45.7% | 0.7% | 0.6% | 1688895 |
| conv/tostring_kinds | 9.111 | 14.245 | -36.0% | 0.6% | 0.6% | 2012223 |
| coroutine/resume | 18.429 | 18.331 | +0.5% | 6.6% | 1.3% | 80000200000 |
| coroutine/wrap | 18.057 | 18.137 | -0.4% | 0.5% | 0.8% | 320000400000 |
| ffi/alloc | 19.624 | 19.628 | -0.0% | 0.1% | 0.1% | 2400024000000 |
| ffi/cast | 16.786 | 16.774 | +0.1% | 0.2% | 0.2% | 2000980000000 |
| ffi/copy | 16.205 | 16.174 | +0.2% | 1.1% | 1.0% | 386562440 |
| ffi/copy_big | 15.412 | 15.627 | -1.4% | 1.4% | 1.4% | 49330201 |
| ffi/copy_str | 5.740 | 16.369 | -64.9% | 0.4% | 0.2% | 461363675 |
| ffi/fill | 12.814 | 16.458 | -22.1% | 0.2% | 0.1% | 571492261 |
| ffi/fill_big | 14.984 | 15.321 | -2.2% | 0.3% | 0.9% | 50799146 |
| ffi/memcpy | 18.151 | 17.913 | +1.3% | 0.3% | 0.3% | 120 |
| ffi/string | 14.727 | 13.638 | +8.0% | 6.3% | 1.3% | 335750000 |
| ffi/struct_sum | 15.845 | 15.824 | +0.1% | 0.7% | 0.2% | 1200000000000 |
| ffi/typeof | 19.626 | 19.636 | -0.1% | 0.1% | 0.1% | 54000000 |
| ffi/xof | 19.638 | 19.621 | +0.1% | 0.2% | 0.1% | 192000000 |
| fmt/char | 20.079 | 19.841 | +1.2% | 0.7% | 1.3% | 133997300 |
| fmt/int | 15.064 | 20.921 | -28.0% | 1.5% | 0.7% | 4215240 |
| fmt/str | 19.087 | 18.836 | +1.3% | 0.7% | 0.6% | 18125000 |
| io/flush | 35.401 | 35.385 | +0.0% | 0.4% | 0.2% | 7200000 |
| io/write | 38.502 | 38.480 | +0.1% | 11.4% | 0.5% | 28800000 |
| iter/ipairs | 20.512 | 20.518 | -0.0% | 0.4% | 0.2% | 12500012500000 |
| iter/next | 16.592 | 16.399 | +1.2% | 0.4% | 0.7% | 64000800000 |
| iter/pairs | 17.570 | 17.582 | -0.1% | 0.3% | 0.7% | 400002000000 |
| math/clamp | 12.172 | 24.537 | -50.4% | 0.9% | 0.1% | 604800000 |
| math/ldexp | 7.073 | 19.630 | -64.0% | 0.3% | 0.3% | 920700000 |
| math/pow | 16.522 | 16.781 | -1.5% | 0.5% | 0.4% | 104857500000 |
| math/random | 15.729 | 15.665 | +0.4% | 1.2% | 0.6% | 2001687077 |
| math/round | 26.443 | 26.442 | +0.0% | 0.1% | 0.1% | 96000008000000 |
| math/sqrt | 29.649 | 29.643 | +0.0% | 0.1% | 0.1% | 5329332000 |
| numeric/bit_mix | 20.453 | 20.439 | +0.1% | 0.1% | 0.1% | 377065184 |
| numeric/float_mix | 19.078 | 19.080 | -0.0% | 0.1% | 0.1% | 125000011250000 |
| numeric/int_sum | 16.961 | 16.964 | -0.0% | 1.0% | 1.0% | 400000020000000 |
| oop/arith | 13.741 | 13.748 | -0.1% | 0.1% | 0.5% | 16800000 |
| oop/chain | 14.714 | 14.718 | -0.0% | 0.1% | 0.1% | 60000000 |
| oop/method | 15.728 | 15.720 | +0.1% | 0.2% | 0.2% | 46080028800000 |
| pattern/gmatch | 12.198 | 14.951 | -18.4% | 0.6% | 0.5% | 1200000 |
| pattern/gsub | 11.102 | 15.549 | -28.6% | 0.5% | 1.7% | 1011850 |
| pattern/match | 8.348 | 15.099 | -44.7% | 0.6% | 0.2% | 432700 |
| raw/access | 17.632 | 17.631 | +0.0% | 0.3% | 0.6% | 156000000 |
| raw/equal | 15.999 | 16.020 | -0.1% | 0.7% | 0.3% | 1500000 |
| refl/debug_getmetatable | 21.445 | 21.523 | -0.4% | 1.4% | 0.8% | 21000000 |
| refl/getfenv | 32.876 | 32.878 | -0.0% | 0.1% | 0.1% | 10000110000000 |
| refl/getmetatable | 24.148 | 22.973 | +5.1% | 8.8% | 10.3% | 70000000 |
| refl/setmetatable | 19.631 | 19.628 | +0.0% | 0.1% | 0.2% | 72000042000000 |
| refl/type | 31.219 | 31.850 | -2.0% | 0.2% | 0.3% | 12000000 |
| strfast/byte | 24.627 | 25.415 | -3.1% | 0.1% | 0.1% | 2970000000 |
| strfast/byte_neg | 23.003 | 23.801 | -3.4% | 0.1% | 0.2% | 2376000000 |
| strfast/bytes | 19.928 | 20.716 | -3.8% | 0.3% | 0.2% | 2375992872 |
| strfast/char | 22.550 | 22.120 | +1.9% | 0.5% | 0.5% | 253499944 |
| strfast/rep | 1.037 | 27.021 | -96.2% | 0.2% | 0.7% | 20400000 |
| strfast/rep_sep | 0.665 | 14.674 | -95.5% | 0.9% | 0.3% | 12250000 |
| strfast/sub | 24.473 | 27.991 | -12.6% | 1.1% | 0.3% | 311999980 |
| string/concat | 17.044 | 19.357 | -11.9% | 1.4% | 0.5% | 4735200 |
| string/find | 14.834 | 15.506 | -4.3% | 0.4% | 3.5% | 12000000 |
| string/format | 11.181 | 20.462 | -45.4% | 2.0% | 0.7% | 3866680 |
| strops/lower | 22.508 | 22.093 | +1.9% | 1.0% | 0.4% | 275400000 |
| strops/reverse | 21.360 | 21.085 | +1.3% | 0.9% | 1.4% | 232800000 |
| strops/upper | 22.604 | 22.091 | +2.3% | 0.8% | 0.1% | 198600000 |
| table/alloc_sum | 32.712 | 32.708 | +0.0% | 0.0% | 0.1% | 2000040000000 |
| table/array_sum | 24.727 | 24.760 | -0.1% | 0.2% | 0.1% | 200010000000 |
| table/concat_bounds | 13.803 | 28.722 | -51.9% | 3.8% | 2.1% | 8710800 |
| table/concat_num | 12.596 | 34.460 | -63.4% | 4.8% | 0.5% | 8933580 |
| table/concat_sepnum | 13.764 | 28.740 | -52.1% | 3.2% | 2.4% | 8711440 |
| table/hash_sum | 32.727 | 32.912 | -0.6% | 2.2% | 0.7% | 800400000 |
| table/insert_remove | 24.413 | 24.606 | -0.8% | 1.4% | 0.7% | 360018000200000 |
| table/new | 16.354 | 16.359 | -0.0% | 0.1% | 0.1% | 200000010000000 |
| table/new_var | 0.502 | 20.146 | -97.5% | 1.6% | 1.0% | 180000300000 |
| table/reuse | 21.089 | 21.066 | +0.1% | 0.3% | 0.3% | 14403600000 |
| unpack/spread | 19.635 | 19.635 | +0.0% | 0.1% | 0.1% | 1500057000000 |
| unpack/window | 20.617 | 20.606 | +0.1% | 0.0% | 0.1% | 2941096200000 |

## Upstream comparison, phase 53 refresh (2026-12-16)

Refresh run at `e1d0c49` (phase 53). Pristine upstream `b82d612` (the vendored
commit, still upstream `HEAD`) was cloned and built with plain `make`; both
builds were installed at equal-length paths (`/tmp/opencode/upst` and
`/tmp/opencode/curx`) with their own `jit/` directories.
`bench/run_bench.sh` (`RUNS=5`, all 24 files, 103 benchmarks) ran five
interleaved rounds per build under `taskset -c 2`, alternating the build order
each round; each cell is the median of that build's five report medians at
3-decimal resolution, and `spread` is the build's own max-min over the five
medians as a percentage of its median.

### Result

- All **103 benchmarks produced the same checksum** on both builds in all 10 reports.
- Geometric mean of ours/upstream: **0.7988 (-20.12%)**.
- Median |delta|: **1.103%**; 51/103 within ±1%, 66/103 within ±2%.
- Total of the 103 medians: 1904.888 ms vs upstream 2184.999 ms (-12.8%).
- `-jv`: 303 traces and 0 aborts on both builds in every round.
  trace counts are identical for all 24 benchmark files in all five rounds.
- `./check.sh` passes: 57 regression files, the unit suite and the vendored
  corpus at 505/508 (3 allowlisted 2016-era expectations).

Phase 53 leaves the headline shape intact: string creation/formatting, pattern
matching, buffer lengths, `cdata` division and allocation elimination still
carry the gain. Against the previous phase-53 refresh (0.7993 / -20.07%,
median 0.790%, 52/103 and 64/103 within ±1%/±2%), the geometric mean is
unchanged within noise (0.7988 / -20.12%) with all checksums and trace counts
identical; the median moved to 1.103% as the mid-pack rows shifted while the
large string/pattern/formatting winners stayed put. Positive rows this round
are `ffi/string` +11.7% (3.6%/0.6% spreads), `algorithms/comparator_sort` +2.9%
(1.6%/2.8%), `strops/reverse` +2.2%, `strops/upper` +1.9%, `strops/lower`
+1.7%, `strfast/char` +1.7%, `coroutine/resume` +1.6% (6.6%/4.0%),
`algorithms/sieve` +1.5% (6.8%/6.2%), `ffi/memcpy` +1.5%, `fmt/str` +1.5%,
`fmt/char` +1.3%, and `iter/next` +1.1% (16.587 vs 16.406 ms, 1.9%/0.4%
spreads), still far from the old +15.9% regression. `ffi/fill_big`, the
invocation-layout canary, is -2.0% (0.1%/1.6%); `refl/getmetatable` is -1.6%
(12.1%/9.3% spreads) after +5.1% last round; `table/new` is -0.0%,
`table/array_sum` -0.1%, `unpack/window` +0.1%, and `math/random` +0.1%.
`ffi/string` remains the largest positive row; the 16-byte `ffi.string` copies
also dominate the suite's >8-byte string interning calls in the discovery
profile, which is why the medium-length intern fast path is now queued in
`TASKS.md`.

### Per-benchmark medians

| Benchmark | Ours (ms) | Upstream (ms) | Delta | Ours spread | Upstream spread | Checksum |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| algorithms/comparator_sort | 17.843 | 17.348 | +2.9% | 1.6% | 2.8% | 963484782 |
| algorithms/fib | 31.886 | 31.883 | +0.0% | 0.1% | 0.2% | 25000000 |
| algorithms/matmul | 13.091 | 13.329 | -1.8% | 7.8% | 2.1% | 5212 |
| algorithms/quicksort | 15.368 | 15.430 | -0.4% | 0.4% | 1.0% | 106426113807872 |
| algorithms/search | 21.573 | 21.575 | -0.0% | 0.1% | 0.1% | 59994 |
| algorithms/sieve | 28.386 | 27.961 | +1.5% | 6.8% | 6.2% | 216816 |
| bit/hex | 13.357 | 23.420 | -43.0% | 0.2% | 1.1% | 54308910816 |
| bit/mix | 25.734 | 25.768 | -0.1% | 0.1% | 0.2% | 343364547264 |
| bit/shift | 11.113 | 22.906 | -51.5% | 0.6% | 0.1% | 126242226395 |
| bit64/mix | 24.540 | 24.542 | -0.0% | 0.1% | 0.1% | 37665272586475 |
| bit64/shift | 24.794 | 24.792 | +0.0% | 0.4% | 0.4% | 225781289535667 |
| bit64/tohex | 14.691 | 25.317 | -42.0% | 1.0% | 0.3% | 31621301 |
| buffer/codec | 14.811 | 22.391 | -33.9% | 1.2% | 7.1% | 2565920000 |
| buffer/encbuf | 19.768 | 19.718 | +0.3% | 0.8% | 0.4% | 5002000000 |
| buffer/get | 22.635 | 26.570 | -14.8% | 0.2% | 1.4% | 412000000 |
| buffer/put | 19.332 | 20.360 | -5.0% | 0.3% | 0.4% | 26178776000 |
| buffer/putf | 18.270 | 20.694 | -11.7% | 1.3% | 0.2% | 3608759000 |
| buffer/ref | 28.290 | 28.112 | +0.6% | 1.5% | 0.5% | 337941120 |
| buffer/reserve | 20.608 | 28.759 | -28.3% | 0.2% | 5.7% | 7200012000000 |
| buffer/set | 22.884 | 24.882 | -8.0% | 2.6% | 3.0% | 285525000 |
| buffer/skip | 17.650 | 17.632 | +0.1% | 0.2% | 0.3% | 31992000000 |
| call/assert | 17.662 | 17.666 | -0.0% | 0.0% | 0.1% | 6480032400000 |
| call/pcall | 14.296 | 14.275 | +0.1% | 0.9% | 1.4% | 23520016800000 |
| call/tailcall | 14.821 | 14.827 | -0.0% | 0.4% | 0.8% | 8640007200000 |
| call/vararg | 18.328 | 18.362 | -0.2% | 0.4% | 0.3% | 46080144000000 |
| call/xpcall | 20.168 | 20.177 | -0.0% | 0.2% | 0.2% | 84000000 |
| cdata/arith | 18.481 | 18.467 | +0.1% | 0.3% | 0.2% | 256467208000000 |
| cdata/divmod | 11.478 | 22.933 | -49.9% | 0.1% | 0.1% | 23497125644211 |
| cdata/tonumber | 21.829 | 21.821 | +0.0% | 0.1% | 0.2% | 38388128 |
| closure/iterator | 15.812 | 15.802 | +0.1% | 0.3% | 0.3% | 17280014400000 |
| closure/upvalue | 19.657 | 19.659 | -0.0% | 0.1% | 0.1% | 24000000 |
| conv/tonumber | 14.563 | 25.138 | -42.1% | 0.5% | 0.4% | 450001500000 |
| conv/tostring | 12.122 | 22.335 | -45.7% | 0.5% | 0.4% | 1688895 |
| conv/tostring_kinds | 9.138 | 14.245 | -35.9% | 1.2% | 0.7% | 2012223 |
| coroutine/resume | 18.792 | 18.501 | +1.6% | 6.6% | 4.0% | 80000200000 |
| coroutine/wrap | 18.083 | 18.227 | -0.8% | 0.9% | 1.6% | 320000400000 |
| ffi/alloc | 19.626 | 19.625 | +0.0% | 0.1% | 0.2% | 2400024000000 |
| ffi/cast | 16.777 | 16.769 | +0.0% | 0.1% | 0.4% | 2000980000000 |
| ffi/copy | 16.140 | 16.155 | -0.1% | 1.8% | 0.6% | 386562440 |
| ffi/copy_big | 15.449 | 15.674 | -1.4% | 0.8% | 0.9% | 49330201 |
| ffi/copy_str | 5.744 | 16.364 | -64.9% | 0.4% | 0.2% | 461363675 |
| ffi/fill | 12.825 | 16.462 | -22.1% | 0.2% | 0.4% | 571492261 |
| ffi/fill_big | 14.990 | 15.291 | -2.0% | 0.1% | 1.6% | 50799146 |
| ffi/memcpy | 18.156 | 17.889 | +1.5% | 0.3% | 0.5% | 120 |
| ffi/string | 15.266 | 13.669 | +11.7% | 3.6% | 0.6% | 335750000 |
| ffi/struct_sum | 15.771 | 15.755 | +0.1% | 0.3% | 0.3% | 1200000000000 |
| ffi/typeof | 19.631 | 19.627 | +0.0% | 0.1% | 0.0% | 54000000 |
| ffi/xof | 19.629 | 19.628 | +0.0% | 0.1% | 0.0% | 192000000 |
| fmt/char | 20.106 | 19.850 | +1.3% | 1.3% | 1.6% | 133997300 |
| fmt/int | 15.088 | 20.882 | -27.7% | 1.5% | 0.8% | 4215240 |
| fmt/str | 19.136 | 18.859 | +1.5% | 1.1% | 0.2% | 18125000 |
| io/flush | 35.388 | 35.355 | +0.1% | 0.3% | 0.2% | 7200000 |
| io/write | 38.510 | 38.486 | +0.1% | 0.3% | 0.2% | 28800000 |
| iter/ipairs | 20.537 | 20.531 | +0.0% | 0.2% | 0.2% | 12500012500000 |
| iter/next | 16.587 | 16.406 | +1.1% | 1.9% | 0.4% | 64000800000 |
| iter/pairs | 17.579 | 17.571 | +0.0% | 0.7% | 0.1% | 400002000000 |
| math/clamp | 12.179 | 24.538 | -50.4% | 0.5% | 0.1% | 604800000 |
| math/ldexp | 7.073 | 19.625 | -64.0% | 0.1% | 0.1% | 920700000 |
| math/pow | 16.520 | 16.787 | -1.6% | 0.3% | 0.4% | 104857500000 |
| math/random | 15.734 | 15.723 | +0.1% | 0.6% | 0.4% | 2001687077 |
| math/round | 26.447 | 26.446 | +0.0% | 0.0% | 0.1% | 96000008000000 |
| math/sqrt | 29.647 | 29.646 | +0.0% | 0.1% | 0.1% | 5329332000 |
| numeric/bit_mix | 20.442 | 20.449 | -0.0% | 0.1% | 0.1% | 377065184 |
| numeric/float_mix | 19.081 | 19.080 | +0.0% | 0.1% | 0.1% | 125000011250000 |
| numeric/int_sum | 16.947 | 16.946 | +0.0% | 1.4% | 1.6% | 400000020000000 |
| oop/arith | 13.745 | 13.748 | -0.0% | 0.2% | 0.3% | 16800000 |
| oop/chain | 14.723 | 14.719 | +0.0% | 0.1% | 0.1% | 60000000 |
| oop/method | 15.714 | 15.721 | -0.0% | 0.1% | 0.2% | 46080028800000 |
| pattern/gmatch | 12.209 | 14.926 | -18.2% | 0.7% | 1.0% | 1200000 |
| pattern/gsub | 11.059 | 15.529 | -28.8% | 2.3% | 1.2% | 1011850 |
| pattern/match | 8.361 | 15.057 | -44.5% | 1.3% | 0.7% | 432700 |
| raw/access | 17.654 | 17.657 | -0.0% | 0.5% | 0.5% | 156000000 |
| raw/equal | 16.179 | 16.149 | +0.2% | 0.7% | 1.3% | 1500000 |
| refl/debug_getmetatable | 21.554 | 21.487 | +0.3% | 2.0% | 0.9% | 21000000 |
| refl/getfenv | 32.888 | 32.882 | +0.0% | 0.1% | 0.1% | 10000110000000 |
| refl/getmetatable | 22.635 | 22.992 | -1.6% | 12.1% | 9.3% | 70000000 |
| refl/setmetatable | 19.621 | 19.631 | -0.1% | 0.2% | 0.1% | 72000042000000 |
| refl/type | 31.228 | 31.822 | -1.9% | 0.4% | 0.5% | 12000000 |
| strfast/byte | 24.651 | 25.425 | -3.0% | 0.2% | 0.1% | 2970000000 |
| strfast/byte_neg | 23.011 | 23.792 | -3.3% | 0.3% | 1.5% | 2376000000 |
| strfast/bytes | 19.957 | 20.706 | -3.6% | 0.2% | 0.3% | 2375992872 |
| strfast/char | 22.534 | 22.164 | +1.7% | 0.3% | 0.7% | 253499944 |
| strfast/rep | 1.037 | 27.038 | -96.2% | 0.1% | 0.4% | 20400000 |
| strfast/rep_sep | 0.663 | 14.691 | -95.5% | 5.7% | 0.4% | 12250000 |
| strfast/sub | 24.530 | 27.970 | -12.3% | 0.7% | 0.6% | 311999980 |
| string/concat | 16.935 | 19.411 | -12.8% | 1.4% | 1.2% | 4735200 |
| string/find | 14.823 | 15.412 | -3.8% | 0.3% | 3.4% | 12000000 |
| string/format | 11.168 | 20.463 | -45.4% | 1.0% | 0.9% | 3866680 |
| strops/lower | 22.499 | 22.115 | +1.7% | 0.1% | 0.4% | 275400000 |
| strops/reverse | 21.535 | 21.079 | +2.2% | 1.3% | 0.2% | 232800000 |
| strops/upper | 22.554 | 22.136 | +1.9% | 0.2% | 0.8% | 198600000 |
| table/alloc_sum | 32.724 | 32.717 | +0.0% | 0.1% | 0.0% | 2000040000000 |
| table/array_sum | 24.754 | 24.769 | -0.1% | 0.4% | 0.4% | 200010000000 |
| table/concat_bounds | 13.613 | 28.369 | -52.0% | 4.0% | 1.5% | 8710800 |
| table/concat_num | 12.400 | 34.462 | -64.0% | 5.3% | 0.2% | 8933580 |
| table/concat_sepnum | 13.691 | 28.726 | -52.3% | 3.4% | 1.6% | 8711440 |
| table/hash_sum | 32.864 | 32.918 | -0.2% | 1.6% | 1.1% | 800400000 |
| table/insert_remove | 24.274 | 24.501 | -0.9% | 1.4% | 0.5% | 360018000200000 |
| table/new | 16.362 | 16.365 | -0.0% | 0.0% | 0.1% | 200000010000000 |
| table/new_var | 0.503 | 20.209 | -97.5% | 1.6% | 2.2% | 180000300000 |
| table/reuse | 21.110 | 21.076 | +0.2% | 0.4% | 0.1% | 14403600000 |
| unpack/spread | 19.641 | 19.641 | +0.0% | 0.2% | 0.1% | 1500057000000 |
| unpack/window | 20.626 | 20.612 | +0.1% | 0.0% | 0.1% | 2941096200000 |

## Phase 54: internalized `table.sort` (2026-12-16)

`table.sort` drove the public Lua C API for every array access and every
comparator call. `auxsort` pushed both operands with `lua_rawgeti`, swapped
with two `lua_rawseti` calls (each popping a stack slot), and `sort_comp`
pushed the comparator plus two arguments, called `lua_call`, converted the
result with `lua_toboolean` and popped it. On the mixed macro workload that
API layer was about 17% of the sampler profile and 23% of the gprof profile
(`sort_comp`, `lua_rawgeti`, `index2adr`, `lua_pushvalue`, `lua_settop`,
`lua_call`).

The implementation now uses the internal table primitives directly:

* element loads go through `lj_tab_getint` and element stores through
  `lj_tab_setint` followed by `lj_gc_barriert`; the two values of a swap live
  in `TValue` scratch roots on the Lua stack instead of being pushed/popped
  through the public API;
* the scratch roots occupy `L->base+2..4`, `L->top` rests at `base+5`, and a
  comparator or metamethod call frame is laid out above them (`base+5..`
  including the `LJ_FR2` slot), so the GC keeps both the pivot and the
  in-flight operands alive across allocating callbacks; after each call
  `L->top` is restored to `base+5` (and then `base+2` before returning);
* explicit comparators call the function directly with `lj_vm_call`, then
  read truthiness with the same `tvistruecond` used by `lua_toboolean`;
* the default comparator has fast paths for nil, integer pairs, number pairs
  and string pairs (`lj_str_cmp`); everything else still goes through
  `lj_meta_comp` and `lj_vm_call` with the same error and metamethod
  semantics as `lua_lessthan`.

The partition algorithm, comparison order, swap order and `LJ_ERR_TABSORT`
checks are unchanged. A `jit.off()` probe over a 3000-element explicit
comparator sort makes the identical 36,208 comparator calls on the old and
new builds with the same argument-log digest (`77960820`).

### A/B against the pre-change build (`3cdfc32`)

Targeted probes: five pinned interleaved fresh-process pairs per probe, each
process running 50 sorts of 3000-element arrays. The explicit probe uses a
Lua `function(a,b) return a < b end`, and the metamethod probe sorts 3000
tables with `__lt`.

| Sort probe | Base (ms) | Phase 54 (ms) | Delta | Paired median |
| --- | ---: | ---: | ---: | ---: |
| default numeric (int/float mix) | 36.9 | 16.2 | -56.0% | -56.1% |
| default strings (`"k"..n`) | 49.7 | 26.3 | -47.0% | -47.1% |
| explicit Lua comparator | 76.8 | 32.5 | -57.7% | -57.2% |
| `__lt` metamethod tables | 80.4 | 61.2 | -23.9% | -24.4% |

On the mixed macro workload (15 pinned interleaved fresh-process pairs,
JSON-ish encode/decode, inspect-style printing, tokenizer, comparator sort,
format rows, string-keyed inserts and small N-body) base median is 0.1858 s
vs phase 54 0.1363 s: **-26.65%** by median ratio, paired median -26.67%,
mean -26.84%, 15/15 pairs faster, range -32.80%..-24.17%, checksum `8622917`
identical in every run.

Full suite A/B against base (`3cdfc32`): three interleaved pinned rounds of
`RUNS=5` over all 103 benchmarks. Every checksum matched in every round, and
the geometric mean of ours/base is **0.989585 (-1.041%)**, totals 1907.087 ->
1893.724 ms (-0.701%):

| Round | Geomean ours/base | Delta | Totals delta |
| --- | ---: | ---: | ---: |
| 1 | 0.989087 | -1.091% | -0.786% |
| 2 | 0.989819 | -1.018% | -0.507% |
| 3 | 0.991175 | -0.882% | -0.573% |

The intended row is `algorithms/comparator_sort`: 17.504 -> 7.035 ms
(**-59.8%**, spreads 3.4% / 2.9%). No other row regresses beyond the
invocation-layout noise band (largest positive `buffer/encbuf` +1.1%); the
next-largest improvements are layout-noise rows (`algorithms/matmul` -5.1%,
`coroutine/resume` -4.9%, `algorithms/sieve` -2.9%) with 3-6% spreads.

### Deterministic checks and the regression file

* New regression `test/regression/tests/test_table_sort.lua` (21 assertions,
  passes on both `0c31345` and its parent `3cdfc32`) covers partition shapes,
  mixed int/float edges, default string ordering, reversed explicit
  comparator, truthy non-boolean comparator results, preservation of
  non-array keys, `__lt` metamethods and explicit comparators that allocate
  and run `collectgarbage("step")`, comparison/comparator error propagation,
  `invalid order function for sorting`, and JIT/interpreted parity.
* A `-DLUAJIT_USE_ASSERT` build passes the regression file, the vendored
  `lib/table/sort.lua` corpus test, and 20 GC-stress iterations over both
  explicit comparators and `__lt` metamethods with 2000-element tables.
* `bench/algorithms.lua` emits the same 71 `-jv` trace/stitch events and
  0 aborts on both builds, including `TRACE 67 ... stitch table.sort`; all
  checksums match.
* Final `./check.sh` passes: **58 regression files**, the 101-assertion unit
  suite and the vendored corpus at 505/508 (3 allowlisted 2016-era
  expectations).

## Upstream comparison, phase 54 refresh (2026-12-16)

Refresh run at `0c31345` (phase 54). Pristine upstream `b82d612` (the vendored
commit, still upstream `HEAD`) was cloned and built with plain `make`; both
builds were installed at equal-length paths (`/tmp/opencode/upst` and
`/tmp/opencode/curx`) with their own `jit/` directories.
`bench/run_bench.sh` (`RUNS=5`, all 24 files, 103 benchmarks) ran five
interleaved rounds per build under `taskset -c 2`, alternating the build order
each round; each cell is the median of that build's five report medians at
3-decimal resolution, and `spread` is the build's own max-min over the five
medians as a percentage of its median.

### Result

- All **103 benchmarks produced the same checksum** on both builds in all 10 reports.
- Geometric mean of ours/upstream: **0.7912 (-20.88%)**.
- Median |delta|: **0.924%**; 52/103 within ±1%, 65/103 within ±2%.
- Total of the 103 medians: 1893.704 ms vs upstream 2186.325 ms (-13.4%).
- `-jv`: 303 traces and 0 aborts on this build in all five rounds, and on
  upstream in four. In round 5 upstream's `buffer.lua` hit one intermittent
  `error thrown or hook called during recording` abort (21 traces/1 abort vs
  21/0 here); isolated reruns reproduce that on upstream (1/5) and not on this
  build (0/5); trace counts are identical for all 24 benchmark files in four
  of the five rounds, and all 103 checksums match in every report.
- `./check.sh` passes: 58 regression files, the unit suite and the vendored
  corpus at 505/508 (3 allowlisted 2016-era expectations).

Phase 54 internalizes `table.sort`, and its row moves from +2.9% (17.843 vs
17.348 ms) in the phase-53 refresh to **-60.2% (7.018 vs 17.652 ms, spreads
1.7%/3.7%)**. The headline shape otherwise is unchanged: string
creation/formatting, pattern matching, buffer lengths, `cdata` division and
allocation elimination still carry the gain. Against the phase-53 refresh
(0.7988 / -20.12%, median 1.103%, 51/103 and 66/103 within ±1%/±2%), this
run reads 0.7912 / -20.88%, median 0.924%, 52/103 and 65/103 within ±1%/±2%,
with all checksums identical. Positive rows this round are `ffi/string` +7.5%
(2.7%/1.3% spreads), `strops/upper` +2.2%, `strops/lower` +1.9%,
`strfast/char` +1.8%, `buffer/encbuf` +1.7%, `strops/reverse` +1.6%,
`ffi/memcpy` +1.5%, `fmt/char` +1.1%, and `iter/next` +1.1% (16.579 vs
16.397 ms, 0.4%/0.7% spreads). `ffi/fill_big`, the invocation-layout canary,
is -2.5% (0.2%/1.2%); `refl/getmetatable` is -0.3% (1.0%/12.9% spreads);
`table/new` is -0.0%, `table/array_sum` -0.0%, `unpack/window` +0.1%, and
`math/random` +0.1%.

### Per-benchmark medians

| Benchmark | Ours (ms) | Upstream (ms) | Delta | Ours spread | Upstream spread | Checksum |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| algorithms/comparator_sort | 7.018 | 17.652 | -60.2% | 1.7% | 3.7% | 963484782 |
| algorithms/fib | 31.890 | 31.919 | -0.1% | 0.2% | 0.2% | 25000000 |
| algorithms/matmul | 13.186 | 13.260 | -0.6% | 7.0% | 3.6% | 5212 |
| algorithms/quicksort | 15.361 | 15.357 | +0.0% | 1.1% | 1.6% | 106426113807872 |
| algorithms/search | 21.585 | 21.553 | +0.1% | 0.4% | 0.2% | 59994 |
| algorithms/sieve | 27.878 | 28.359 | -1.7% | 2.2% | 5.2% | 216816 |
| bit/hex | 13.366 | 23.377 | -42.8% | 0.5% | 0.7% | 54308910816 |
| bit/mix | 25.752 | 25.747 | +0.0% | 0.2% | 0.2% | 343364547264 |
| bit/shift | 11.081 | 22.900 | -51.6% | 0.3% | 0.1% | 126242226395 |
| bit64/mix | 24.540 | 24.543 | -0.0% | 0.1% | 0.3% | 37665272586475 |
| bit64/shift | 24.798 | 24.788 | +0.0% | 0.3% | 0.2% | 225781289535667 |
| bit64/tohex | 14.747 | 25.354 | -41.8% | 1.6% | 0.4% | 31621301 |
| buffer/codec | 14.875 | 22.251 | -33.1% | 0.8% | 7.4% | 2565920000 |
| buffer/encbuf | 20.109 | 19.777 | +1.7% | 0.9% | 1.5% | 5002000000 |
| buffer/get | 22.510 | 26.625 | -15.5% | 1.4% | 4.0% | 412000000 |
| buffer/put | 19.367 | 20.364 | -4.9% | 0.3% | 0.3% | 26178776000 |
| buffer/putf | 18.353 | 20.666 | -11.2% | 1.5% | 0.3% | 3608759000 |
| buffer/ref | 28.259 | 28.047 | +0.8% | 0.8% | 1.2% | 337941120 |
| buffer/reserve | 20.595 | 28.814 | -28.5% | 0.1% | 5.6% | 7200012000000 |
| buffer/set | 22.819 | 24.724 | -7.7% | 1.6% | 2.4% | 285525000 |
| buffer/skip | 17.635 | 17.630 | +0.0% | 0.1% | 0.2% | 31992000000 |
| call/assert | 17.674 | 17.674 | +0.0% | 0.1% | 0.1% | 6480032400000 |
| call/pcall | 14.290 | 14.304 | -0.1% | 0.7% | 0.6% | 23520016800000 |
| call/tailcall | 14.840 | 14.846 | -0.0% | 0.8% | 0.6% | 8640007200000 |
| call/vararg | 18.327 | 18.365 | -0.2% | 0.2% | 0.4% | 46080144000000 |
| call/xpcall | 20.180 | 20.186 | -0.0% | 0.1% | 0.1% | 84000000 |
| cdata/arith | 18.493 | 18.474 | +0.1% | 0.3% | 0.2% | 256467208000000 |
| cdata/divmod | 11.484 | 22.937 | -49.9% | 0.4% | 0.1% | 23497125644211 |
| cdata/tonumber | 21.814 | 21.827 | -0.1% | 0.0% | 0.1% | 38388128 |
| closure/iterator | 15.809 | 15.814 | -0.0% | 0.3% | 0.4% | 17280014400000 |
| closure/upvalue | 19.667 | 19.658 | +0.0% | 0.1% | 0.0% | 24000000 |
| conv/tonumber | 14.528 | 25.166 | -42.3% | 0.4% | 0.3% | 450001500000 |
| conv/tostring | 12.118 | 22.390 | -45.9% | 0.4% | 0.3% | 1688895 |
| conv/tostring_kinds | 9.124 | 14.268 | -36.1% | 0.7% | 0.6% | 2012223 |
| coroutine/resume | 18.601 | 18.592 | +0.0% | 4.7% | 8.5% | 80000200000 |
| coroutine/wrap | 18.082 | 18.347 | -1.4% | 1.8% | 0.8% | 320000400000 |
| ffi/alloc | 19.626 | 19.635 | -0.0% | 0.0% | 0.1% | 2400024000000 |
| ffi/cast | 16.772 | 16.783 | -0.1% | 0.2% | 0.1% | 2000980000000 |
| ffi/copy | 16.163 | 16.196 | -0.2% | 1.1% | 1.0% | 386562440 |
| ffi/copy_big | 15.476 | 15.642 | -1.1% | 1.2% | 1.1% | 49330201 |
| ffi/copy_str | 5.744 | 16.366 | -64.9% | 0.3% | 0.6% | 461363675 |
| ffi/fill | 12.837 | 16.458 | -22.0% | 0.5% | 0.1% | 571492261 |
| ffi/fill_big | 14.982 | 15.359 | -2.5% | 0.2% | 1.2% | 50799146 |
| ffi/memcpy | 18.156 | 17.885 | +1.5% | 0.1% | 0.1% | 120 |
| ffi/string | 14.731 | 13.709 | +7.5% | 2.7% | 1.3% | 335750000 |
| ffi/struct_sum | 15.772 | 15.769 | +0.0% | 0.5% | 0.5% | 1200000000000 |
| ffi/typeof | 19.624 | 19.629 | -0.0% | 0.1% | 0.2% | 54000000 |
| ffi/xof | 19.625 | 19.626 | -0.0% | 0.1% | 0.1% | 192000000 |
| fmt/char | 20.116 | 19.894 | +1.1% | 0.6% | 1.5% | 133997300 |
| fmt/int | 15.058 | 20.887 | -27.9% | 0.9% | 0.5% | 4215240 |
| fmt/str | 19.098 | 18.942 | +0.8% | 0.9% | 0.7% | 18125000 |
| io/flush | 35.380 | 35.378 | +0.0% | 0.3% | 0.3% | 7200000 |
| io/write | 38.497 | 38.517 | -0.1% | 0.2% | 0.2% | 28800000 |
| iter/ipairs | 20.546 | 20.526 | +0.1% | 0.1% | 0.2% | 12500012500000 |
| iter/next | 16.579 | 16.397 | +1.1% | 0.4% | 0.7% | 64000800000 |
| iter/pairs | 17.602 | 17.598 | +0.0% | 1.2% | 0.4% | 400002000000 |
| math/clamp | 12.167 | 24.536 | -50.4% | 0.5% | 0.1% | 604800000 |
| math/ldexp | 7.074 | 19.628 | -64.0% | 0.1% | 0.0% | 920700000 |
| math/pow | 16.488 | 16.803 | -1.9% | 0.5% | 0.3% | 104857500000 |
| math/random | 15.748 | 15.740 | +0.1% | 1.0% | 0.6% | 2001687077 |
| math/round | 26.455 | 26.449 | +0.0% | 0.1% | 0.0% | 96000008000000 |
| math/sqrt | 29.646 | 29.644 | +0.0% | 0.1% | 0.1% | 5329332000 |
| numeric/bit_mix | 20.452 | 20.443 | +0.0% | 0.1% | 0.1% | 377065184 |
| numeric/float_mix | 19.081 | 19.083 | -0.0% | 0.1% | 0.1% | 125000011250000 |
| numeric/int_sum | 16.952 | 16.955 | -0.0% | 1.2% | 1.0% | 400000020000000 |
| oop/arith | 13.742 | 13.791 | -0.4% | 0.2% | 0.5% | 16800000 |
| oop/chain | 14.730 | 14.722 | +0.1% | 0.1% | 0.1% | 60000000 |
| oop/method | 15.711 | 15.716 | -0.0% | 0.2% | 0.2% | 46080028800000 |
| pattern/gmatch | 12.140 | 14.950 | -18.8% | 1.1% | 0.9% | 1200000 |
| pattern/gsub | 11.130 | 15.498 | -28.2% | 1.4% | 0.3% | 1011850 |
| pattern/match | 8.372 | 15.084 | -44.5% | 0.9% | 0.5% | 432700 |
| raw/access | 17.666 | 17.681 | -0.1% | 0.8% | 0.5% | 156000000 |
| raw/equal | 16.144 | 16.181 | -0.2% | 0.9% | 1.2% | 1500000 |
| refl/debug_getmetatable | 21.614 | 21.536 | +0.4% | 0.5% | 1.4% | 21000000 |
| refl/getfenv | 32.882 | 32.876 | +0.0% | 0.1% | 0.1% | 10000110000000 |
| refl/getmetatable | 22.736 | 22.801 | -0.3% | 1.0% | 12.9% | 70000000 |
| refl/setmetatable | 19.627 | 19.638 | -0.1% | 0.1% | 0.1% | 72000042000000 |
| refl/type | 31.279 | 31.865 | -1.8% | 0.3% | 0.2% | 12000000 |
| strfast/byte | 24.658 | 25.428 | -3.0% | 0.3% | 0.2% | 2970000000 |
| strfast/byte_neg | 23.022 | 23.824 | -3.4% | 0.1% | 0.3% | 2376000000 |
| strfast/bytes | 19.932 | 20.713 | -3.8% | 0.3% | 0.4% | 2375992872 |
| strfast/char | 22.530 | 22.130 | +1.8% | 0.3% | 0.4% | 253499944 |
| strfast/rep | 1.037 | 27.038 | -96.2% | 0.2% | 0.9% | 20400000 |
| strfast/rep_sep | 0.662 | 14.675 | -95.5% | 2.0% | 0.6% | 12250000 |
| strfast/sub | 24.445 | 28.066 | -12.9% | 1.2% | 1.0% | 311999980 |
| string/concat | 17.051 | 19.430 | -12.2% | 1.7% | 0.4% | 4735200 |
| string/find | 14.814 | 15.491 | -4.4% | 0.7% | 3.6% | 12000000 |
| string/format | 11.175 | 20.406 | -45.2% | 0.9% | 0.9% | 3866680 |
| strops/lower | 22.507 | 22.097 | +1.9% | 1.4% | 0.2% | 275400000 |
| strops/reverse | 21.412 | 21.075 | +1.6% | 1.1% | 0.2% | 232800000 |
| strops/upper | 22.578 | 22.100 | +2.2% | 1.6% | 0.7% | 198600000 |
| table/alloc_sum | 32.717 | 32.712 | +0.0% | 0.1% | 0.0% | 2000040000000 |
| table/array_sum | 24.780 | 24.784 | -0.0% | 0.5% | 0.3% | 200010000000 |
| table/concat_bounds | 13.840 | 28.392 | -51.3% | 4.9% | 1.5% | 8710800 |
| table/concat_num | 12.597 | 34.479 | -63.5% | 2.7% | 0.1% | 8933580 |
| table/concat_sepnum | 13.731 | 28.769 | -52.3% | 3.7% | 1.8% | 8711440 |
| table/hash_sum | 32.692 | 32.997 | -0.9% | 1.5% | 1.2% | 800400000 |
| table/insert_remove | 24.330 | 24.597 | -1.1% | 1.0% | 0.9% | 360018000200000 |
| table/new | 16.358 | 16.359 | -0.0% | 0.1% | 0.1% | 200000010000000 |
| table/new_var | 0.509 | 20.069 | -97.5% | 1.4% | 1.5% | 180000300000 |
| table/reuse | 21.081 | 21.070 | +0.1% | 0.3% | 0.3% | 14403600000 |
| unpack/spread | 19.649 | 19.642 | +0.0% | 0.1% | 0.1% | 1500057000000 |
| unpack/window | 20.622 | 20.611 | +0.1% | 0.1% | 0.1% | 2941096200000 |

## Phase 55: inlined sparse string hash and a 32-byte inline compare (2026-12-16)

`lj_str_new()` sits on every path that materialises a fresh string:
concatenation results, `string.format`/`tostring` temporaries, `ffi.string`,
`string.sub`/`upper`/`lower` results and table-key construction. Phase 49 had
already inlined the length-specialised hash for 1..8 byte keys; everything
longer still called the out-of-line sparse ARX hash and compared bucket hits
with libc `memcmp()`. In the suite profile 14.5M of 46.4M interning calls were
longer than 8 bytes and 5.0M of them paid a `memcmp()` after a bucket hit
(`fmt.lua` 1.48M out-of-line hashes / 1.0M `memcmp`, `ffi.lua` 4.0M / 4.0M),
and 24-32% of the mixed macro workload's sampler profile was inside
`lj_str_new()` with 2.15M out-of-line sparse-hash calls.

The hash side removes the call without changing a single hash value.
`hash_sparse()` keeps `hash_short()` for 1..8 byte keys and now inlines the
sparse ARX body (`hash_sparse_body()`) for *every* longer key. The body is the
same four unaligned 32-bit reads over `str`, `str+len-4`, `str+(len>>1)-2` and
`str+(len>>2)-1` with the same lookup3 constants as upstream's `len >= 4`
branch (at HEAD they lived behind the out-of-line `hash_sparse_slow()`
wrapper), so it is constant time for a 9-byte and a 10 KB key and returns
bit-identical values. Bucket placement, the `lj_str_resize()`
reinsertion histogram, the secondary-hash (`hashalg`) decision, `sid` and the
arena bit are therefore untouched; only the call disappears. The body is
reached from `lj_str_new()`, `lj_str_resize()` and `lj_str_rehash_chain()`.

The compare side extends the inline byte compare from 16 to 32 bytes.
`str_streq_short()` keeps its two overlapping 32-bit (or 16-bit, or single
byte) loads for 1..8 bytes, uses two overlapping 64-bit loads for 8..16
(`0` and `len-8`), a third for 17..24 and a fourth for 25..32; because the last
load starts at `len-8`, the four loads cover `0..24` and `17..32` and thus the
whole key. `lj_str_new()` dispatches
`len <= 32 ? str_streq_short : memcmp`, so 9..32 byte bucket hits no longer pay
a `memcmp()` call. Loads never read outside the candidate buffer or the
resident string, exactly like the existing short-key cases.

### A/B against HEAD (`7219fc9`)

`/tmp/opencode/base` is a worktree of the pre-change commit. HEAD already
carried an earlier partial version of this work (the ARX body inlined for
13..32 bytes only, compare up to 16 bytes), so every number below isolates
"inline the body for all >8 byte keys, compare up to 32 bytes" on top of it.

A direct-call harness (`lj_str_new()` in a loop over a pre-built key, GC
stopped, JIT irrelevant, `CLOCK_PROCESS_CPUTIME_ID`, ten interleaved pairs of
8M calls, median of the ten) measures the intern-hit path alone:

| Keys | Base (ns) | Phase 55 (ns) | Delta |
| --- | ---: | ---: | ---: |
| 1..8 bytes (unchanged path) | 6.201 | 5.327 | -14.1% |
| 9..12 bytes | 6.083 | 5.259 | -13.6% |
| 13..16 bytes | 6.174 | 5.858 | -5.1% |
| 17..24 bytes | 7.184 | 6.690 | -6.9% |
| 25..32 bytes | 6.076 | 5.212 | -14.2% |
| 33..48 bytes | 6.211 | 5.352 | -13.8% |
| 64..96 bytes | 6.373 | 5.836 | -8.4% |
| 128..256 bytes | 7.315 | 6.568 | -10.2% |

The 1..8 byte row runs code this phase does not touch, so the harness itself
moves by ~10-14% when `lj_str_new()` is relaid out. Two copies of the same
binary measured the same way differ by -2.5%..+4.7% on individual bands, which
makes the per-band numbers a coarse signal: they show that a call is being
removed, not how much a single intern gains.

The interpreter-level probe (JIT off: `string.sub` allocates a candidate
buffer, copies and interns it, so a hit pays hash + probe + compare; 1M calls,
best of five, three interleaved pairs per length) moves 12 bytes 13.78 ->
13.37 ns (-2.4%), 16 bytes 13.42 -> 13.35 (-0.5%), 20 bytes 14.10 -> 13.77
(-2.2%) and is within +-1% at 24, 28 and 40 bytes. Interning is only ~5 ns of
that path, so allocation dominates.

To measure realistic code, five interleaved `RUNS=5` rounds of the
string/allocation-heavy subset (`conv`, `strfast`, `string`, `fmt`, `strops`,
`table`, `buffer`: 38 benchmarks) against the same baseline. Every checksum
matched in every round; the geometric mean of ours/base over the round
medians is **-0.529%**:

| Round | Geomean ours/base | Delta | Totals delta |
| --- | ---: | ---: | ---: |
| 1 | 1.004788 | +0.479% | +0.865% |
| 2 | 0.993037 | -0.696% | -0.469% |
| 3 | 0.993021 | -0.698% | -0.385% |
| 4 | 0.998087 | -0.191% | -0.045% |
| 5 | 0.993862 | -0.614% | -0.313% |

Five-round medians for the rows this phase targets (full subset table in the
round reports): `table/concat_bounds` 13.439 -> 12.196 ms (**-9.2%**),
`table/concat_sepnum` 12.679 -> 11.742 (**-7.4%**), `table/concat_num` 12.281
-> 11.793 (**-4.0%**), `fmt/str` 19.496 -> 18.816 (**-3.5%**),
`strops/upper` -1.5%, `strops/lower` -1.4%, `buffer/put` -1.4%,
`string/format` -0.5%. The concat rows build their result through
`lj_buf_puttab()` and intern the finished (long) string, which is exactly the
out-of-line hash this phase removes. The largest positive rows are
`strfast/byte_neg` +3.5% (+2.0%, +7.8%, -0.1%, +6.8%, +3.0% across the five
rounds) and `buffer/set` +3.1% (+24.9%, +0.1%, +4.4%, +3.0%, +3.2%), i.e. rows
that swing by up to 25% with no code change between rounds.

The full suite says the same at 103-row resolution. Five interleaved
`RUNS=5` rounds of `bench/run_bench.sh` over all 103 benchmarks against the
same baseline, every checksum identical in every round, give a geometric mean
of **-0.150%** averaged over the five round geomeans, and all five rounds are
negative:

| Round | Geomean ours/base | Delta | Totals delta |
| --- | ---: | ---: | ---: |
| 1 | 0.997247 | -0.275% | -0.206% |
| 2 | 0.998739 | -0.126% | -0.064% |
| 3 | 0.998824 | -0.118% | -0.037% |
| 4 | 0.998413 | -0.159% | -0.087% |
| 5 | 0.999270 | -0.073% | +0.035% |

Medians over the five round medians for the rows this phase targets:
`table/concat_bounds` 13.446 -> 12.346 ms (**-8.2%**, faster in 5/5 rounds),
`table/concat_sepnum` 12.915 -> 11.864 (**-8.1%**, 5/5), `buffer/put` 15.223 ->
14.633 (**-3.9%**, 5/5), `fmt/str` 19.530 -> 18.795 (**-3.8%**, 5/5),
`table/concat_num` 12.017 -> 11.774 (**-2.0%**, 5/5), `strops/lower` -1.4%
(5/5), `strops/upper` -1.3% (5/5), `ffi/string` 10.273 -> 10.157 (-1.1%, 5/5).
47 of the 103 rows are faster and 85/103 are within +-1%. The rows that read
slower are ones interning does not reach: `pattern/gmatch` +3.1%,
`algorithms/matmul` +3.0%, `buffer/set` +2.5%, `table/hash_sum` +1.6%,
`refl/getmetatable` +8.8% (11.0%/10.5% spreads). `algorithms/matmul` performs
no string work at all, so those are invocation-layout effects of the relaid
out binary, the same effect SHOWCASE.md's `ffi/fill_big` path experiment
isolates.

The mixed macro workload (medium-key churn, JSON-ish encode/decode, tokenizer,
format rows, `string.upper`/`lower` in a loop) is neutral on this pair:
0.10961 -> 0.10995 s median over 24 interleaved pinned pairs, paired median
ratio 1.0008, 12/24 pairs faster, identical checksum. Interning is a few
percent of that workload, so the change cannot move it.

### Deterministic checks and the regression file

* `test/regression/tests/test_strmid.lua` (61,768 assertions) now pins the new
  bands: every length from 0 to 40 built from a caller buffer, full-table
  equality after each intern, every byte position flipped so a hash or compare
  that ignores a byte is caught, formatted-number keys (the common 13..18 byte
  temporary), churn of 9..40 byte keys across several intern-table doublings
  and sweeps (so `lj_str_resize()` reinserts by the inlined hash), repeated
  interning of equal keys after `collectgarbage("collect")`, and JIT versus
  interpreter parity for the retained keys.
* `-DLUAJIT_USE_ASSERT` build: `test_strmid`, `test_strintern` and
  `test_strhash` pass (61,768 / 2,647 / 60,954 assertions). A GC-stress run
  that builds and drops 80,000 keys of 9..64 bytes with
  `collectgarbage("step")` between inserts prints `162952800` on both builds
  (`base` and phase 55), so table growth, sweep and resurrection behave
  identically under the inlined hash.
* All 103 benchmark checksums are identical to HEAD in every A/B round, and
  every checksum equals the value the benchmark itself pins (the comparison
  section below tabulates them).
* `-jv` over all 24 files: 0 aborts on both builds in all five rounds. Trace
  counts agree in three rounds; round 1 is the known `closure.lua` 6/7 jitter
  (304 here vs 303 upstream; the same jitter reproduces on the pre-change
  build) and round 4 has one upstream-side `algorithms.lua` 69-vs-71 (eight
  isolated reruns of that file give 71/0 on both builds). This change touches
  no bytecode recording path.
* `-jdump=i` on a probe that interns 9, 17, 24, 32, 40 byte FFI strings and
  medium `sub`/`upper` results emits the same six traces and identical IR
  apart from the seeded-hash `HREFK` annotations (`@23` vs `@16`, `@55` vs
  `@62`, `@0` vs `@1`), which are addresses of interned slot names, not IR
  shape.
* Final `./check.sh` passes: **59 regression files**, the 101-assertion unit
  suite and the vendored corpus at 505/508 (3 allowlisted 2016-era
  expectations).

## Upstream comparison, phase 55 refresh (2026-12-16)

Refresh run at `86887bb` (phase 55; its baseline for A/B was `7219fc9`).
Pristine
upstream `b82d612` (the vendored commit) was cloned and built with plain
`make`; both builds were installed at equal-length paths (`/tmp/opencode/upst`
and `/tmp/opencode/curx`) with their own `jit/` directories.
`bench/run_bench.sh` (`RUNS=5`, all 24 files, 103 benchmarks) ran five
interleaved rounds per build under `taskset -c 2`, alternating the build order
each round; each cell is the median of that build's five report medians at
3-decimal resolution, and `spread` is the build's own max-min over the five
medians as a percentage of its median.

### Result

- All **103 benchmarks produced the same checksum** on both builds in all 10 reports.
- Geometric mean of ours/upstream: **0.7772 (-22.28%)**.
- Median |delta|: **0.832%**; 53/103 within ±1%, 61/103 within ±2%.
- Total of the 103 medians: 1706.668 ms vs upstream 2045.465 ms (-16.56%).
- `-jv`: 0 aborts on both builds in all five rounds. In rounds 2, 3 and 5 the
  per-file trace counts are identical for all 24 benchmark files (303 traces
  each). Round 1 records 304 traces here vs 303 upstream (the known
  `closure.lua` 6/7 jitter, which also reproduces on the pre-change build) and
  round 4 records 303 vs 301 because upstream's `algorithms.lua` recorded 69
  traces that run where eight isolated reruns give 71/0 on both builds. Phase
  55 touches no recording path.

### Read the deltas against the same-runner A/B, not between refreshes

The phase-54 refresh measured 0.7912 (-20.88%); this one measures 0.7772
(-22.28%). Most of that move is not phase 55. Comparing the two tables row by
row, the *upstream* cells alone moved by a median of -7.4% (p10 -31%, p90
+17%) while this tree moved by a median of -7.0%, and the largest shifts are
almost perfectly correlated between the two builds (`call/tailcall` -45.5% on
both, `numeric/float_mix` -41.2%/-41.1%, `ffi/fill_big` -36.4%/-38.4%,
`cdata/divmod` +46.9%/+47.0%). Those rows are sensitive to invocation layout,
and the two refreshes are separate five-round campaigns on a shared machine.
A handful of rows then diverge *between* the builds and dominate the geomean:
upstream
`math/ldexp` reads 19.628 ms in the phase-54 refresh and 45.308 ms here with a
0.3% spread (our build stays at 7.155 vs 7.074), upstream `strfast/rep`
27.038 -> 39.341 ms and `strfast/rep_sep` 14.675 -> 21.658 ms. Those are the
rows whose upstream side moved. The phase-55 change itself is the same-runner
A/B in the section above: -0.150% on the full suite, all five rounds negative,
not the -1.4 points of headline movement.

Two rows also moved on our side because of the pre-existing partial work at
`7219fc9` (already in the baseline of the phase-55 A/B, not part of this
change): `ffi/string` 14.731 -> 10.146 ms and `math/clamp` 12.167 -> 13.172 ms.

| Benchmark | Ours (ms) | Upstream (ms) | Delta | Ours spread | Upstream spread | Checksum |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Benchmark | Ours (ms) | Upstream (ms) | Delta | Ours spread | Upstream spread | Checksum |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| algorithms/comparator_sort | 6.882 | 18.410 | -62.6% | 1.7% | 0.8% | 963484782 |
| algorithms/fib | 29.241 | 29.204 | +0.1% | 0.5% | 0.7% | 25000000 |
| algorithms/matmul | 10.699 | 10.681 | +0.2% | 2.9% | 3.3% | 5212 |
| algorithms/quicksort | 13.361 | 13.404 | -0.3% | 0.8% | 0.3% | 106426113807872 |
| algorithms/search | 17.163 | 17.139 | +0.1% | 0.6% | 0.4% | 59994 |
| algorithms/sieve | 37.710 | 37.665 | +0.1% | 1.7% | 2.0% | 216816 |
| bit/hex | 14.693 | 25.483 | -42.3% | 1.1% | 0.4% | 54308910816 |
| bit/mix | 24.762 | 24.742 | +0.1% | 0.4% | 0.2% | 343364547264 |
| bit/shift | 11.511 | 15.755 | -26.9% | 3.1% | 0.4% | 126242226395 |
| bit64/mix | 16.853 | 16.866 | -0.1% | 1.1% | 0.3% | 37665272586475 |
| bit64/shift | 16.852 | 16.848 | +0.0% | 0.3% | 0.3% | 225781289535667 |
| bit64/tohex | 16.056 | 27.594 | -41.8% | 2.0% | 1.5% | 31621301 |
| buffer/codec | 16.577 | 24.720 | -32.9% | 0.7% | 8.3% | 2565920000 |
| buffer/encbuf | 17.958 | 18.098 | -0.8% | 2.6% | 3.2% | 5002000000 |
| buffer/get | 20.684 | 23.296 | -11.2% | 4.1% | 1.5% | 412000000 |
| buffer/put | 14.705 | 18.482 | -20.4% | 2.0% | 1.0% | 26178776000 |
| buffer/putf | 17.415 | 18.433 | -5.5% | 3.0% | 0.6% | 3608759000 |
| buffer/ref | 19.135 | 19.170 | -0.2% | 1.6% | 1.3% | 337941120 |
| buffer/reserve | 15.299 | 27.496 | -44.4% | 0.9% | 3.3% | 7200012000000 |
| buffer/set | 18.412 | 20.935 | -12.1% | 5.1% | 5.3% | 285525000 |
| buffer/skip | 19.542 | 19.536 | +0.0% | 0.1% | 0.3% | 31992000000 |
| call/assert | 12.141 | 12.134 | +0.1% | 0.2% | 0.4% | 6480032400000 |
| call/pcall | 9.438 | 9.438 | +0.0% | 0.5% | 0.7% | 23520016800000 |
| call/tailcall | 8.084 | 8.094 | -0.1% | 0.1% | 0.2% | 8640007200000 |
| call/vararg | 16.789 | 16.681 | +0.6% | 6.6% | 1.5% | 46080144000000 |
| call/xpcall | 13.483 | 13.501 | -0.1% | 0.2% | 1.8% | 84000000 |
| cdata/arith | 20.133 | 20.116 | +0.1% | 0.8% | 0.6% | 256467208000000 |
| cdata/divmod | 16.870 | 33.706 | -49.9% | 0.2% | 0.1% | 23497125644211 |
| cdata/tonumber | 27.840 | 27.856 | -0.1% | 0.1% | 0.1% | 38388128 |
| closure/iterator | 16.353 | 16.361 | -0.0% | 0.4% | 0.8% | 17280014400000 |
| closure/upvalue | 13.502 | 13.519 | -0.1% | 0.9% | 0.4% | 24000000 |
| conv/tonumber | 15.864 | 27.150 | -41.6% | 0.2% | 0.1% | 450001500000 |
| conv/tostring | 13.253 | 24.481 | -45.9% | 0.5% | 0.4% | 1688895 |
| conv/tostring_kinds | 9.396 | 14.591 | -35.6% | 0.8% | 0.4% | 2012223 |
| coroutine/resume | 15.333 | 15.490 | -1.0% | 0.7% | 0.9% | 80000200000 |
| coroutine/wrap | 16.931 | 17.073 | -0.8% | 1.2% | 2.4% | 320000400000 |
| ffi/alloc | 13.476 | 13.492 | -0.1% | 0.4% | 0.3% | 2400024000000 |
| ffi/cast | 11.635 | 11.624 | +0.1% | 0.6% | 2.9% | 2000980000000 |
| ffi/copy | 11.283 | 11.291 | -0.1% | 1.9% | 2.3% | 386562440 |
| ffi/copy_big | 12.830 | 12.634 | +1.6% | 0.3% | 0.4% | 49330201 |
| ffi/copy_str | 5.416 | 11.228 | -51.8% | 0.6% | 0.4% | 461363675 |
| ffi/fill | 11.944 | 16.588 | -28.0% | 4.4% | 1.2% | 571492261 |
| ffi/fill_big | 9.523 | 9.468 | +0.6% | 0.3% | 1.0% | 50799146 |
| ffi/memcpy | 16.082 | 16.295 | -1.3% | 0.7% | 1.4% | 120 |
| ffi/string | 10.146 | 13.680 | -25.8% | 2.4% | 11.5% | 335750000 |
| ffi/struct_sum | 12.412 | 12.423 | -0.1% | 0.4% | 0.7% | 1200000000000 |
| ffi/typeof | 13.474 | 13.475 | -0.0% | 0.3% | 0.1% | 54000000 |
| ffi/xof | 13.472 | 13.473 | -0.0% | 0.2% | 0.3% | 192000000 |
| fmt/char | 22.963 | 23.253 | -1.2% | 1.3% | 1.1% | 133997300 |
| fmt/int | 16.937 | 23.301 | -27.3% | 0.2% | 0.7% | 4215240 |
| fmt/str | 18.709 | 18.389 | +1.7% | 2.3% | 2.1% | 18125000 |
| io/flush | 35.728 | 35.995 | -0.7% | 1.0% | 0.6% | 7200000 |
| io/write | 36.425 | 36.528 | -0.3% | 0.4% | 0.9% | 28800000 |
| iter/ipairs | 16.506 | 16.564 | -0.4% | 0.2% | 1.1% | 12500012500000 |
| iter/next | 16.593 | 16.321 | +1.7% | 1.3% | 0.4% | 64000800000 |
| iter/pairs | 17.869 | 18.029 | -0.9% | 1.3% | 0.8% | 400002000000 |
| math/clamp | 13.172 | 16.884 | -22.0% | 1.4% | 0.1% | 604800000 |
| math/ldexp | 7.155 | 45.308 | -84.2% | 1.2% | 0.3% | 920700000 |
| math/pow | 18.150 | 17.777 | +2.1% | 0.6% | 0.3% | 104857500000 |
| math/random | 14.594 | 14.582 | +0.1% | 0.5% | 0.3% | 2001687077 |
| math/round | 17.966 | 17.973 | -0.0% | 1.4% | 0.3% | 96000008000000 |
| math/sqrt | 23.246 | 23.226 | +0.1% | 1.3% | 0.2% | 5329332000 |
| numeric/bit_mix | 21.055 | 21.059 | -0.0% | 0.2% | 0.4% | 377065184 |
| numeric/float_mix | 11.229 | 11.237 | -0.1% | 0.1% | 0.4% | 125000011250000 |
| numeric/int_sum | 11.250 | 11.256 | -0.1% | 0.4% | 0.4% | 400000020000000 |
| oop/arith | 16.521 | 16.521 | +0.0% | 1.0% | 0.2% | 16800000 |
| oop/chain | 10.114 | 10.106 | +0.1% | 0.7% | 0.1% | 60000000 |
| oop/method | 10.811 | 10.806 | +0.0% | 0.6% | 0.2% | 46080028800000 |
| pattern/gmatch | 13.097 | 15.808 | -17.1% | 2.4% | 2.2% | 1200000 |
| pattern/gsub | 12.257 | 16.807 | -27.1% | 1.8% | 0.6% | 1011850 |
| pattern/match | 9.157 | 16.497 | -44.5% | 1.0% | 0.9% | 432700 |
| raw/access | 21.751 | 21.756 | -0.0% | 0.6% | 0.6% | 156000000 |
| raw/equal | 17.601 | 17.570 | +0.2% | 0.4% | 0.7% | 1500000 |
| refl/debug_getmetatable | 22.249 | 21.986 | +1.2% | 1.8% | 0.7% | 21000000 |
| refl/getfenv | 22.466 | 22.452 | +0.1% | 0.3% | 0.1% | 10000110000000 |
| refl/getmetatable | 21.652 | 19.681 | +10.0% | 11.0% | 10.5% | 70000000 |
| refl/setmetatable | 13.485 | 13.480 | +0.0% | 0.6% | 0.5% | 72000042000000 |
| refl/type | 28.574 | 30.265 | -5.6% | 0.7% | 1.1% | 12000000 |
| strfast/byte | 18.792 | 20.224 | -7.1% | 0.3% | 0.2% | 2970000000 |
| strfast/byte_neg | 21.777 | 22.331 | -2.5% | 4.5% | 3.3% | 2376000000 |
| strfast/bytes | 13.581 | 14.994 | -9.4% | 1.0% | 0.2% | 2375992872 |
| strfast/char | 24.371 | 25.803 | -5.5% | 3.7% | 2.3% | 253499944 |
| strfast/rep | 0.925 | 39.341 | -97.6% | 0.9% | 1.5% | 20400000 |
| strfast/rep_sep | 0.719 | 21.658 | -96.7% | 5.1% | 0.4% | 12250000 |
| strfast/sub | 23.082 | 26.650 | -13.4% | 3.2% | 2.1% | 311999980 |
| string/concat | 18.561 | 21.108 | -12.1% | 0.8% | 1.6% | 4735200 |
| string/find | 15.100 | 14.897 | +1.4% | 0.9% | 0.4% | 12000000 |
| string/format | 11.700 | 21.337 | -45.2% | 0.8% | 0.5% | 3866680 |
| strops/lower | 22.667 | 23.296 | -2.7% | 0.7% | 2.2% | 275400000 |
| strops/reverse | 21.600 | 21.463 | +0.6% | 0.1% | 0.3% | 232800000 |
| strops/upper | 22.625 | 23.326 | -3.0% | 0.3% | 0.1% | 198600000 |
| table/alloc_sum | 22.466 | 22.444 | +0.1% | 0.2% | 0.2% | 2000040000000 |
| table/array_sum | 18.399 | 18.442 | -0.2% | 0.3% | 0.4% | 200010000000 |
| table/concat_bounds | 12.242 | 25.957 | -52.8% | 3.2% | 1.1% | 8710800 |
| table/concat_num | 11.764 | 30.921 | -62.0% | 5.0% | 0.8% | 8933580 |
| table/concat_sepnum | 11.703 | 25.994 | -55.0% | 2.7% | 1.5% | 8711440 |
| table/hash_sum | 38.419 | 39.976 | -3.9% | 2.0% | 0.8% | 800400000 |
| table/insert_remove | 31.269 | 31.028 | +0.8% | 0.8% | 2.0% | 360018000200000 |
| table/new | 11.232 | 11.229 | +0.0% | 0.3% | 0.3% | 200000010000000 |
| table/new_var | 0.340 | 20.393 | -98.3% | 6.2% | 2.1% | 180000300000 |
| table/reuse | 23.763 | 23.748 | +0.1% | 0.1% | 0.2% | 14403600000 |
| unpack/spread | 13.529 | 13.526 | +0.0% | 0.7% | 1.1% | 1500057000000 |
| unpack/window | 14.147 | 14.143 | +0.0% | 0.5% | 0.4% | 2941096200000 |

## Phase 56: two-digit decimal and byte-pair hex integer formatting (2026-12-16)

`lj_strfmt_putfxint()` converted integers into a fixed stack buffer from the
end, one digit at a time: decimal used a `%10`/`/=10` loop (64-bit for values
above 2^32, 32-bit below it), hex shifted one nibble per iteration, and the
field padding/copy loops were compiled by GCC into `memset`/`memcpy` calls
even for a three-to-eight byte zero pad and a five-digit field. The common
`%08d`/`%x`/`%X` conversions therefore paid several dependency-chained
divisions, a byte-at-a-time copy and two libc calls per conversion.

The decimal writer now emits digit pairs from `lj_strfmt_digits2` (uint32
division by 100 for values that fit in 32 bits, a 64-bit pair loop above that)
and the hex writer emits two nibbles per byte shift, with a single leading
digit when the top byte has one nibble. The padding and reversed-buffer copy
use inline short helpers (`strfmt_fill`/`strfmt_copy`): exact 8/4/2/1-byte
stores for fields up to 16 bytes, with the libc fallback kept for the rare
wider field. Sign/plus/space prefixes, `#` alternate forms, zero/left flags,
precision, zero suppression and the `k == 0` special cases are unchanged.

### A/B against HEAD (`7ed4d05`)

Five interleaved `RUNS=5` rounds of `bench/run_bench.sh` (all 24 files, 103
benchmarks), alternating build order and pinned to CPU 2. Every checksum was
identical in every round. Rows that actually call `putfxint`:

| Benchmark | Base (ms) | Phase 56 (ms) | Delta |
| --- | ---: | ---: | ---: |
| `fmt/int` | 19.210 | 18.389 | -4.27% |
| `string/format` | 14.440 | 14.366 | -0.51% |
| `buffer/putf` | 23.294 | 22.847 | -1.92% |

`fmt/int` is faster in all five rounds (-4.40%, -3.68%, -4.10%, -4.27%,
-4.63%). `string/format` and `buffer/putf` take plain `%d`/`%.2f` shortcuts
that do not enter `putfxint`; their small shifts, like the suite-level layout
rows (`refl/getmetatable` +7.3%, `coroutine/wrap` +3.7%), are the usual
relaid-binary invocation effects. The full-suite geometric mean rounds were
mixed: -0.256%, -0.149%, +0.183%, +0.215% and -0.040% (mean -0.01%, median
of the five round medians +0.08%, totals +0.11%), so the suite is neutral
apart from the targeted row.

The format-row macro loop uses `string.format("%06d:%s:%.2f:%x", ...)`
(trace 64's two `putfxint` calls plus one `putfnum` call per row). Nine
interleaved fresh processes per build, each taking the best of five 500k-row
timed calls under `taskset -c 2`, move it from 50.583 to 48.087 ms
(**-4.93%**), with base 50.478-50.761 ms and phase 56 47.833-48.236 ms and
identical checksum `40494457`. A broader five-`putfxint` row
(`%08d|%x|%X|%#06x|%-8d|%.5d`, small large-width hex values, 500k rows) moves
70.857 to 60.934 ms (**-14.00%**, base 70.595-71.080, phase 56
60.851-61.111, checksum `46333340`).

### Deterministic checks and the regression file

* `test/regression/tests/test_fmt_int.lua` adds 54 assertions: a reference
  integer-format model over more than 1,000 signed/unsigned flag, width and
  precision combinations (decimal pair boundaries, hex byte boundaries,
  zero-suppression edges), pinned 64-bit cdata values including INT64_MIN,
  UINT64_MAX and values across the 32-bit split, plus JIT/interpreter parity
  and a traced format loop. It passes on both `7ed4d05` and phase 56.
* A differential harness over 1,819 format/value pairs (Lua ints, doubles,
  int64/uint64 cdata, all flags/widths/precisions and JIT on/off) produces
  byte-identical output on the pre-change and phase-56 builds.
* `-jdump=i bench/fmt.lua`: both builds emit the same 287 dump lines and the
  same six `CALLL lj_strfmt_putfxint` calls; filtering out hashed-slot
  annotations, buffer addresses and `BENCH` timing lines leaves zero diff.
* `-jv` over all 24 benchmark files in the five A/B rounds: 0 aborts on both
  builds; per-file trace counts match in rounds 2, 4 and 5. Rounds 1 and 3
  differ only in the known `closure.lua` 6-vs-7 jitter (isolated reruns reach
  both 6 and 7 on each build).
* A `LUA_USE_ASSERT` build compiles cleanly; its interpreter-only format
  matrix is byte-identical between base and phase 56. JIT tracing under that
  flag hits the pre-existing `GG_State` field-offset assertion identically on
  both builds, so it is unrelated to this change.
* Final `./check.sh` passes: **60 regression files**, the unit suite and the
  vendored corpus at 505/508 (3 allowlisted 2016-era expectations).

## Upstream comparison, phase 56 refresh (2026-12-16)

Refresh run at phase 56. Pristine upstream `b82d612` (the vendored commit) was
cloned and built with plain `make`; both builds were installed at equal-length
paths (`/tmp/opencode/upst` and `/tmp/opencode/curx`) with their own `jit/`
directories. `bench/run_bench.sh` (`RUNS=5`, all 24 files, 103 benchmarks) ran
five interleaved rounds per build under `taskset -c 2`, alternating the build
order each round; each cell is the median of that build's five report medians
at 3-decimal resolution, and `spread` is the build's own max-min over the five
medians as a percentage of its median.

### Result

- All **103 benchmarks produced the same checksum** on both builds in all 10 reports.
- Geometric mean of ours/upstream: **0.7845 (-21.55%)**.
- Median |delta|: **0.727%**; 53/103 within ±1%, 61/103 within ±2%.
- Total of the 103 medians: 2423.688 ms vs upstream 2820.821 ms (-14.08%).
- `-jv`: 0 aborts on both builds in all five rounds; per-file trace counts are identical for all 24 benchmark files in 3 of 5 rounds (rounds 1, 2 and 4); round 3 has upstream `algorithms.lua` 69-vs-71 and round 5 has our `strfast.lua` 14-vs-13 (303-304 traces here, 301-303 upstream). Phase 56 touches no recording path.

The phase-55 refresh measured 0.7772 (-22.28%) at the same upstream commit, so
the headline moved by 0.73 points between separate campaigns (totals -16.56%
then vs -14.08% now). Compare the same-runner A/B above for the change itself:
`fmt/int` moved from 26.819 ms upstream to 18.456 ms here (-31.18%) and the
phase-56 incremental delta is -4.27%.

| Benchmark | Ours (ms) | Upstream (ms) | Delta | Ours spread | Upstream spread | Checksum |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| algorithms/comparator_sort | 8.937 | 22.240 | -59.8% | 0.9% | 4.9% | 963484782 |
| algorithms/fib | 41.128 | 41.156 | -0.1% | 0.2% | 0.2% | 25000000 |
| algorithms/matmul | 17.085 | 16.910 | +1.0% | 1.1% | 3.1% | 5212 |
| algorithms/quicksort | 19.722 | 19.763 | -0.2% | 1.2% | 0.5% | 106426113807872 |
| algorithms/search | 27.791 | 27.794 | -0.0% | 0.1% | 0.2% | 59994 |
| algorithms/sieve | 32.764 | 33.355 | -1.8% | 4.1% | 2.7% | 216816 |
| bit/hex | 17.089 | 30.167 | -43.4% | 0.3% | 0.7% | 54308910816 |
| bit/mix | 32.979 | 32.972 | +0.0% | 0.4% | 0.2% | 343364547264 |
| bit/shift | 14.261 | 29.526 | -51.7% | 1.0% | 0.1% | 126242226395 |
| bit64/mix | 31.639 | 31.638 | +0.0% | 0.1% | 0.1% | 37665272586475 |
| bit64/shift | 31.639 | 31.652 | -0.0% | 0.0% | 0.1% | 225781289535667 |
| bit64/tohex | 19.012 | 32.669 | -41.8% | 0.7% | 0.3% | 31621301 |
| buffer/codec | 19.040 | 28.941 | -34.2% | 0.8% | 2.6% | 2565920000 |
| buffer/encbuf | 24.741 | 25.066 | -1.3% | 3.8% | 3.6% | 5002000000 |
| buffer/get | 28.965 | 37.110 | -21.9% | 0.5% | 2.6% | 412000000 |
| buffer/put | 23.678 | 26.232 | -9.7% | 0.3% | 0.3% | 26178776000 |
| buffer/putf | 22.812 | 26.606 | -14.3% | 1.6% | 0.4% | 3608759000 |
| buffer/ref | 36.369 | 36.081 | +0.8% | 2.3% | 1.9% | 337941120 |
| buffer/reserve | 26.496 | 37.028 | -28.4% | 0.1% | 5.6% | 7200012000000 |
| buffer/set | 29.521 | 32.589 | -9.4% | 1.2% | 1.2% | 285525000 |
| buffer/skip | 22.703 | 22.708 | -0.0% | 0.1% | 0.1% | 31992000000 |
| call/assert | 22.767 | 22.780 | -0.1% | 0.1% | 0.1% | 6480032400000 |
| call/pcall | 18.457 | 18.452 | +0.0% | 0.1% | 0.4% | 23520016800000 |
| call/tailcall | 19.176 | 19.206 | -0.2% | 0.5% | 0.9% | 8640007200000 |
| call/vararg | 23.624 | 23.638 | -0.1% | 0.2% | 0.3% | 46080144000000 |
| call/xpcall | 25.332 | 25.309 | +0.1% | 0.2% | 0.1% | 84000000 |
| cdata/arith | 23.808 | 23.799 | +0.0% | 0.1% | 0.1% | 256467208000000 |
| cdata/divmod | 14.806 | 29.564 | -49.9% | 0.6% | 0.1% | 23497125644211 |
| cdata/tonumber | 28.112 | 28.123 | -0.0% | 0.1% | 0.0% | 38388128 |
| closure/iterator | 20.335 | 20.346 | -0.1% | 0.3% | 0.3% | 17280014400000 |
| closure/upvalue | 25.327 | 25.339 | -0.1% | 0.1% | 0.2% | 24000000 |
| conv/tonumber | 18.781 | 32.424 | -42.1% | 0.7% | 0.6% | 450001500000 |
| conv/tostring | 15.669 | 28.901 | -45.8% | 0.3% | 0.8% | 1688895 |
| conv/tostring_kinds | 11.759 | 18.349 | -35.9% | 0.4% | 0.3% | 2012223 |
| coroutine/resume | 23.837 | 24.098 | -1.1% | 3.2% | 7.8% | 80000200000 |
| coroutine/wrap | 23.340 | 23.511 | -0.7% | 0.9% | 3.0% | 320000400000 |
| ffi/alloc | 25.304 | 25.310 | -0.0% | 0.1% | 0.1% | 2400024000000 |
| ffi/cast | 21.569 | 21.585 | -0.1% | 0.1% | 0.2% | 2000980000000 |
| ffi/copy | 20.853 | 20.806 | +0.2% | 0.8% | 0.5% | 386562440 |
| ffi/copy_big | 18.692 | 18.793 | -0.5% | 1.1% | 1.0% | 49330201 |
| ffi/copy_str | 7.403 | 21.101 | -64.9% | 0.1% | 0.2% | 461363675 |
| ffi/fill | 16.567 | 21.201 | -21.9% | 0.6% | 0.4% | 571492261 |
| ffi/fill_big | 18.300 | 18.295 | +0.0% | 0.2% | 0.0% | 50799146 |
| ffi/memcpy | 23.466 | 23.461 | +0.0% | 0.3% | 0.8% | 120 |
| ffi/string | 14.826 | 18.840 | -21.3% | 1.0% | 4.0% | 335750000 |
| ffi/struct_sum | 20.196 | 20.192 | +0.0% | 0.1% | 0.0% | 1200000000000 |
| ffi/typeof | 25.301 | 25.310 | -0.0% | 0.1% | 0.1% | 54000000 |
| ffi/xof | 25.299 | 25.306 | -0.0% | 0.1% | 0.0% | 192000000 |
| fmt/char | 25.570 | 24.740 | +3.4% | 0.8% | 1.4% | 133997300 |
| fmt/int | 18.456 | 26.819 | -31.2% | 0.9% | 0.5% | 4215240 |
| fmt/str | 24.031 | 24.477 | -1.8% | 1.4% | 0.4% | 18125000 |
| io/flush | 45.592 | 45.588 | +0.0% | 0.6% | 0.3% | 7200000 |
| io/write | 48.504 | 48.489 | +0.0% | 0.4% | 0.4% | 28800000 |
| iter/ipairs | 26.458 | 26.464 | -0.0% | 0.2% | 0.1% | 12500012500000 |
| iter/next | 21.362 | 21.142 | +1.0% | 0.1% | 0.6% | 64000800000 |
| iter/pairs | 22.645 | 22.606 | +0.2% | 0.5% | 0.2% | 400002000000 |
| math/clamp | 15.681 | 31.643 | -50.4% | 1.0% | 0.1% | 604800000 |
| math/ldexp | 9.121 | 25.306 | -64.0% | 0.1% | 0.2% | 920700000 |
| math/pow | 20.838 | 20.864 | -0.1% | 0.3% | 0.5% | 104857500000 |
| math/random | 20.365 | 22.865 | -10.9% | 0.4% | 0.2% | 2001687077 |
| math/round | 34.170 | 34.150 | +0.1% | 0.5% | 0.4% | 96000008000000 |
| math/sqrt | 38.189 | 38.192 | -0.0% | 0.1% | 0.1% | 5329332000 |
| numeric/bit_mix | 26.358 | 26.366 | -0.0% | 0.1% | 0.1% | 377065184 |
| numeric/float_mix | 24.593 | 24.587 | +0.0% | 0.1% | 0.1% | 125000011250000 |
| numeric/int_sum | 21.820 | 21.889 | -0.3% | 0.5% | 0.7% | 400000020000000 |
| oop/arith | 17.720 | 17.724 | -0.0% | 0.3% | 0.4% | 16800000 |
| oop/chain | 18.991 | 18.979 | +0.1% | 0.2% | 0.1% | 60000000 |
| oop/method | 20.250 | 20.256 | -0.0% | 0.1% | 0.2% | 46080028800000 |
| pattern/gmatch | 15.884 | 19.807 | -19.8% | 1.5% | 2.0% | 1200000 |
| pattern/gsub | 14.267 | 20.260 | -29.6% | 0.8% | 7.2% | 1011850 |
| pattern/match | 10.763 | 19.372 | -44.4% | 0.8% | 0.7% | 432700 |
| raw/access | 22.665 | 22.706 | -0.2% | 0.4% | 0.3% | 156000000 |
| raw/equal | 20.645 | 20.646 | -0.0% | 0.7% | 0.6% | 1500000 |
| refl/debug_getmetatable | 27.584 | 28.074 | -1.8% | 1.0% | 0.8% | 21000000 |
| refl/getfenv | 42.165 | 42.184 | -0.1% | 0.0% | 0.0% | 10000110000000 |
| refl/getmetatable | 31.786 | 31.956 | -0.5% | 12.1% | 12.8% | 70000000 |
| refl/setmetatable | 25.315 | 25.307 | +0.0% | 0.2% | 0.1% | 72000042000000 |
| refl/type | 40.259 | 41.084 | -2.0% | 0.4% | 0.2% | 12000000 |
| strfast/byte | 31.747 | 32.764 | -3.1% | 0.1% | 0.1% | 2970000000 |
| strfast/byte_neg | 29.649 | 30.652 | -3.3% | 0.1% | 0.2% | 2376000000 |
| strfast/bytes | 25.737 | 26.751 | -3.8% | 0.4% | 0.3% | 2375992872 |
| strfast/char | 28.924 | 28.870 | +0.2% | 0.3% | 0.3% | 253499944 |
| strfast/rep | 1.340 | 35.301 | -96.2% | 0.4% | 0.5% | 20400000 |
| strfast/rep_sep | 0.854 | 18.996 | -95.5% | 1.1% | 0.3% | 12250000 |
| strfast/sub | 31.328 | 37.943 | -17.4% | 0.5% | 1.2% | 311999980 |
| string/concat | 21.491 | 24.988 | -14.0% | 0.9% | 1.7% | 4735200 |
| string/find | 20.929 | 22.161 | -5.6% | 0.4% | 2.1% | 12000000 |
| string/format | 14.405 | 26.249 | -45.1% | 1.3% | 2.8% | 3866680 |
| strops/lower | 29.214 | 28.293 | +3.3% | 0.3% | 0.3% | 275400000 |
| strops/reverse | 27.260 | 26.100 | +4.4% | 0.2% | 0.9% | 232800000 |
| strops/upper | 29.283 | 28.135 | +4.1% | 0.2% | 0.9% | 198600000 |
| table/alloc_sum | 42.174 | 42.174 | +0.0% | 0.1% | 0.1% | 2000040000000 |
| table/array_sum | 31.864 | 31.967 | -0.3% | 0.3% | 0.2% | 200010000000 |
| table/concat_bounds | 17.191 | 37.041 | -53.6% | 3.8% | 1.4% | 8710800 |
| table/concat_num | 15.954 | 44.305 | -64.0% | 4.6% | 0.6% | 8933580 |
| table/concat_sepnum | 17.205 | 37.146 | -53.7% | 3.7% | 0.4% | 8711440 |
| table/hash_sum | 41.729 | 42.487 | -1.8% | 0.7% | 1.2% | 800400000 |
| table/insert_remove | 31.362 | 31.550 | -0.6% | 2.1% | 0.2% | 360018000200000 |
| table/new | 21.078 | 21.089 | -0.1% | 0.1% | 0.1% | 200000010000000 |
| table/new_var | 0.654 | 26.084 | -97.5% | 1.2% | 0.8% | 180000300000 |
| table/reuse | 27.109 | 27.096 | +0.1% | 0.3% | 0.3% | 14403600000 |
| unpack/spread | 25.305 | 25.317 | -0.1% | 0.1% | 0.1% | 1500057000000 |
| unpack/window | 26.578 | 26.578 | +0.0% | 0.1% | 0.1% | 2941096200000 |


## Phase 57: inline dead-string recycling in the string sweep (2026-12-16)

The string sweep was the largest single GC routine left in the profile. On a
short-string churn microbenchmark (120 fresh keys per iteration, 35k
iterations per timed call, so every cycle sweeps a full intern table)
`gc_sweepstr` is **15.05% of gprof self time**, with 11.18M chain sweeps for
2.32M interned strings: at the 100% load factor the chains average ~1 dead
string, so the per-chain call and the per-dead-string call both cost a full
call boundary for a single block. The same routine is 5.0% of the mixed macro
workload's gprof profile.

Every dead string used to take two call boundaries and re-read the pool state
from `global_State`: `gc_sweepstr()` was an out-of-line call per chain from
the `GCSsweepstring` step, and it called `lj_str_free()` per dead block, which
recomputed `lj_str_size(s->len)`, decremented `g->str.num`, and entered the
(already static-inline) pool push.

Three changes, none of which alter the pool policy:

1. The recycling body moved to `lj_str_recycle()` in `src/lj_str.h` as a
   `static LJ_AINLINE` function. `lj_str_free()` is now its out-of-line
   wrapper for the rehash/close paths, and `STR_ARENA` moved next to it.
2. `gc_sweepstr()` is `LJ_AINLINE`, so the batch loop in `gc_onestep()` walks
   each non-empty chain in place and the whole per-block recycle is inlined
   too. No `gc_sweepstr` or `lj_str_free` call is left in `gc_onestep()`.
3. The step keeps `g->str.tab` in a local for the whole batch. The sweep can
   neither resize nor rehash the intern table, but GCC cannot prove that past
   the allocator call in the recycling fallback, so it reloaded the table
   pointer for every chain.

Arena ownership bit, per-class chunk charge, retention budget, growth streak
and `poolfull` bookkeeping keep their order and values: a pooled block still
counts as freed, an arena block still never reaches `lj_malloc`, and a block
over budget still takes `lj_mem_free()`.

### Same-runner A/B

Short-string churn, 15 interleaved fresh processes per build under
`taskset -c 2` (each process reports the best of three timed calls),
checksum `943159` on both builds:

| Metric | base (`6400e80`) | phase 57 | delta |
| --- | ---: | ---: | ---: |
| churn median (s) | 0.330085 | 0.316645 | -4.07% |
| mean of the 15 paired deltas | | | -4.18% |
| paired delta range | | | -3.45% .. -4.97% |

Mixed macro workload (`jsonish`, `keyed`, `tostr`, `tokenize`, N-body), same
15-pair layout, checksum `21584679600` on both builds: 0.247017 s -> 0.244123 s,
**median -1.48%**, mean -1.33%, paired deltas +0.51% .. -2.63%.

Full suite, five interleaved rounds of `RUNS=5` per build (103 benchmarks, 24
files), alternating build order, all checksums identical in all 10 reports:

| Metric | base (`6400e80`) | phase 57 | delta |
| --- | ---: | ---: | ---: |
| geometric mean | | | **-0.300%** |
| total of the 103 medians | 2424.557 ms | 2421.143 ms | -0.141% |
| rows faster | | 56/103 | |

The suite rows that move are the allocation-heavy ones: `raw/equal` -5.2%,
`conv/tostring` -4.8%, `fmt/int` -4.4%, `bit/hex` -4.3%, `conv/tonumber`
-4.2% (the last one has a 6.4% base spread). The outlier in the other
direction is `refl/getmetatable` +10.0% with 11.9%/11.1% spreads, the known
layout-sensitive row; `coroutine/wrap` is +3.3% (0.7%/1.3% spreads). The rest
of the table is inside the same-binary noise documented for earlier phases.

Rejected variants on the churn row (same 15-pair layout): inlining only
`lj_str_recycle()` while `gc_sweepstr()` stays out of line is -0.17% (the call
is the cost, not the body); keeping the counters in a batch context struct
was -2.09%, worse than the simple inline's -3.12%, because the context
pointer made GCC store and reload the counters through memory again, so it
was reverted. Caching `g->str.tab` in the step, kept in the final change,
moved -3.12% to -4.07%.

### Deterministic checks and the regression file

* `test/regression/tests/test_deadstr.lua` adds 5,653 assertions and passes on
  both `6400e80` and phase 57: 30,000 strings dropped at once (many
  single-object chains), blocks recycled by exact class with byte checks and
  fresh-construction interning, strings above the 1 KB pool classes through
  the allocator branch, three cycles of ~20k dead strings per cycle beyond the
  retention budget, 300 live keys checked across six further sweeps, a flat
  `collectgarbage("count")` after the churn, and JIT/interpreter parity.
* Object-file evidence: the base `lj_gc.o` has a `gc_sweepstr` symbol and
  `gc_onestep` contains one direct call to it (and `gc_sweepstr` calls
  `lj_str_free`); the phase-57 `lj_gc.o` has no `gc_sweepstr` symbol at all,
  and its only `lj_str_free` reference is the `gc_freefunc` table entry.
* `-jdump=i` on the churn script: 225 identical dump lines after masking
  addresses (same trace shapes, same IR), only the final timing line differs;
  both builds print checksum `943159`.
* `-jv` in the five phase-57 suite reports: 0 aborts, and every per-file trace
  count is identical across all 10 reports (5 base + 5 phase 57, 24/24 files).
* Maximum RSS over three churn runs: 2684-2788 KB base, 2672-2788 KB here.
* A `LUA_USE_ASSERT` build passes the regression file under the JIT and with
  `-joff`; the churn checksum is `943159` in both modes.
* Final `./check.sh` exits 0: **61 regression files**, the unit suite and the
  vendored corpus at 505/508 (3 allowlisted 2016-era expectations).

## Upstream comparison, phase 57 refresh (2026-12-16)

Refresh run at phase 57. Pristine upstream `b82d612` (the vendored commit) was
cloned and built with plain `make`; both builds were installed at equal-length
paths (`/tmp/opencode/upst` and `/tmp/opencode/curx`) with their own `jit/`
directories. `bench/run_bench.sh` (`RUNS=5`, all 24 files, 103 benchmarks) ran
five interleaved rounds per build under `taskset -c 2`, alternating the build
order each round; each cell is the median of that build's five report medians
at 3-decimal resolution, and `spread` is the build's own max-min over the five
medians as a percentage of its median.

### Result

- All **103 benchmarks produced the same checksum** on both builds in all 10 reports.
- Geometric mean of ours/upstream: **0.7830 (-21.70%)**.
- Median |delta|: **0.340%**; 54/103 within ±1%, 61/103 within ±2%.
- Total of the 103 medians: 2416.768 ms vs upstream 2816.961 ms (-14.21%).
- `-jv` trace counts are identical for all 24 benchmark files in 4 of 5
  rounds; only round 3 differs, with our `closure.lua` 7 vs upstream 6 (the
  known 6-vs-7 recorder jitter). Our build aborted no recording in any round;
  upstream aborted one `buffer.lua` recording in rounds 1 and 3 (`error thrown
  or hook called during recording` at `buffer.lua:107`/`:108`).

The phase-56 refresh measured 0.7845 (-21.55%) at the same upstream commit, so
the headline moved by 0.15 points between separate campaigns (totals -14.08%
then vs -14.21% now). Compare the same-runner A/B above for the change itself:
it is a GC-sweep change, so the suite is close to neutral (-0.30% geometric
mean) while the short-string churn row it targets moves -4.07%.

| Benchmark | Ours (ms) | Upstream (ms) | Delta | Ours spread | Upstream spread | Checksum |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| algorithms/comparator_sort | 8.919 | 22.550 | -60.4% | 2.7% | 1.8% | 963484782 |
| algorithms/fib | 41.172 | 41.131 | +0.1% | 0.3% | 0.2% | 25000000 |
| algorithms/matmul | 16.981 | 17.024 | -0.3% | 3.6% | 2.3% | 5212 |
| algorithms/quicksort | 19.722 | 19.712 | +0.1% | 0.5% | 0.5% | 106426113807872 |
| algorithms/search | 27.789 | 27.805 | -0.1% | 0.2% | 0.1% | 59994 |
| algorithms/sieve | 32.875 | 32.737 | +0.4% | 4.6% | 2.0% | 216816 |
| bit/hex | 16.356 | 30.148 | -45.7% | 0.5% | 0.5% | 54308910816 |
| bit/mix | 32.978 | 32.981 | -0.0% | 0.4% | 0.1% | 343364547264 |
| bit/shift | 14.279 | 29.523 | -51.6% | 0.3% | 0.9% | 126242226395 |
| bit64/mix | 31.648 | 31.657 | -0.0% | 0.3% | 0.2% | 37665272586475 |
| bit64/shift | 31.653 | 31.643 | +0.0% | 0.1% | 0.1% | 225781289535667 |
| bit64/tohex | 18.275 | 32.582 | -43.9% | 0.6% | 0.8% | 31621301 |
| buffer/codec | 18.518 | 28.794 | -35.7% | 7.2% | 1.2% | 2565920000 |
| buffer/encbuf | 24.508 | 24.874 | -1.5% | 1.0% | 3.9% | 5002000000 |
| buffer/get | 28.973 | 36.439 | -20.5% | 1.1% | 1.2% | 412000000 |
| buffer/put | 23.676 | 26.244 | -9.8% | 0.3% | 0.4% | 26178776000 |
| buffer/putf | 22.872 | 26.558 | -13.9% | 0.6% | 0.2% | 3608759000 |
| buffer/ref | 36.402 | 36.030 | +1.0% | 1.1% | 2.9% | 337941120 |
| buffer/reserve | 26.485 | 37.028 | -28.5% | 0.6% | 0.3% | 7200012000000 |
| buffer/set | 29.472 | 32.626 | -9.7% | 1.8% | 1.4% | 285525000 |
| buffer/skip | 22.707 | 22.712 | -0.0% | 0.3% | 0.1% | 31992000000 |
| call/assert | 22.779 | 22.782 | -0.0% | 0.1% | 0.1% | 6480032400000 |
| call/pcall | 18.453 | 18.471 | -0.1% | 0.5% | 0.2% | 23520016800000 |
| call/tailcall | 19.160 | 19.207 | -0.2% | 0.4% | 0.2% | 8640007200000 |
| call/vararg | 23.646 | 23.675 | -0.1% | 1.1% | 0.3% | 46080144000000 |
| call/xpcall | 25.325 | 25.337 | -0.0% | 0.5% | 0.2% | 84000000 |
| cdata/arith | 23.819 | 23.831 | -0.1% | 0.3% | 0.4% | 256467208000000 |
| cdata/divmod | 14.835 | 29.566 | -49.8% | 0.2% | 0.4% | 23497125644211 |
| cdata/tonumber | 28.127 | 28.126 | +0.0% | 0.3% | 0.2% | 38388128 |
| closure/iterator | 20.360 | 20.383 | -0.1% | 2.1% | 0.3% | 17280014400000 |
| closure/upvalue | 25.335 | 25.360 | -0.1% | 0.3% | 0.1% | 24000000 |
| conv/tonumber | 18.096 | 32.354 | -44.1% | 0.7% | 0.3% | 450001500000 |
| conv/tostring | 14.891 | 28.799 | -48.3% | 1.2% | 0.3% | 1688895 |
| conv/tostring_kinds | 11.481 | 18.340 | -37.4% | 1.8% | 0.8% | 2012223 |
| coroutine/resume | 23.669 | 23.703 | -0.1% | 8.1% | 1.5% | 80000200000 |
| coroutine/wrap | 23.426 | 23.386 | +0.2% | 1.2% | 1.5% | 320000400000 |
| ffi/alloc | 25.296 | 25.303 | -0.0% | 0.1% | 0.1% | 2400024000000 |
| ffi/cast | 21.576 | 21.579 | -0.0% | 0.1% | 0.3% | 2000980000000 |
| ffi/copy | 20.881 | 20.920 | -0.2% | 0.6% | 0.6% | 386562440 |
| ffi/copy_big | 18.772 | 18.796 | -0.1% | 0.9% | 0.5% | 49330201 |
| ffi/copy_str | 7.402 | 21.097 | -64.9% | 0.1% | 0.2% | 461363675 |
| ffi/fill | 16.530 | 21.138 | -21.8% | 2.0% | 0.6% | 571492261 |
| ffi/fill_big | 18.311 | 18.303 | +0.0% | 0.5% | 0.7% | 50799146 |
| ffi/memcpy | 23.480 | 23.479 | +0.0% | 0.4% | 0.5% | 120 |
| ffi/string | 14.822 | 18.981 | -21.9% | 2.1% | 0.1% | 335750000 |
| ffi/struct_sum | 20.200 | 20.203 | -0.0% | 0.2% | 0.2% | 1200000000000 |
| ffi/typeof | 25.303 | 25.297 | +0.0% | 0.1% | 0.1% | 54000000 |
| ffi/xof | 25.300 | 25.309 | -0.0% | 0.1% | 0.1% | 192000000 |
| fmt/char | 25.584 | 24.811 | +3.1% | 2.2% | 1.3% | 133997300 |
| fmt/int | 17.736 | 26.811 | -33.8% | 0.8% | 0.6% | 4215240 |
| fmt/str | 24.086 | 24.461 | -1.5% | 1.5% | 0.8% | 18125000 |
| io/flush | 45.561 | 45.610 | -0.1% | 0.7% | 0.3% | 7200000 |
| io/write | 48.480 | 48.513 | -0.1% | 0.3% | 0.4% | 28800000 |
| iter/ipairs | 26.516 | 26.483 | +0.1% | 0.8% | 0.4% | 12500012500000 |
| iter/next | 21.323 | 21.050 | +1.3% | 0.5% | 0.8% | 64000800000 |
| iter/pairs | 22.671 | 22.623 | +0.2% | 0.7% | 0.2% | 400002000000 |
| math/clamp | 15.682 | 31.655 | -50.5% | 0.1% | 0.3% | 604800000 |
| math/ldexp | 9.122 | 25.340 | -64.0% | 0.2% | 0.2% | 920700000 |
| math/pow | 20.846 | 20.820 | +0.1% | 0.5% | 0.3% | 104857500000 |
| math/random | 20.248 | 22.856 | -11.4% | 0.3% | 0.6% | 2001687077 |
| math/round | 34.164 | 34.245 | -0.2% | 0.3% | 0.1% | 96000008000000 |
| math/sqrt | 38.187 | 38.201 | -0.0% | 0.2% | 0.1% | 5329332000 |
| numeric/bit_mix | 26.367 | 26.364 | +0.0% | 0.1% | 0.1% | 377065184 |
| numeric/float_mix | 24.597 | 24.589 | +0.0% | 0.1% | 0.1% | 125000011250000 |
| numeric/int_sum | 21.869 | 21.792 | +0.4% | 0.4% | 0.7% | 400000020000000 |
| oop/arith | 17.721 | 17.750 | -0.2% | 0.3% | 0.2% | 16800000 |
| oop/chain | 18.984 | 18.981 | +0.0% | 0.1% | 0.0% | 60000000 |
| oop/method | 20.255 | 20.262 | -0.0% | 0.2% | 0.1% | 46080028800000 |
| pattern/gmatch | 15.804 | 19.676 | -19.7% | 1.3% | 1.1% | 1200000 |
| pattern/gsub | 14.154 | 20.410 | -30.7% | 1.1% | 1.2% | 1011850 |
| pattern/match | 10.352 | 19.382 | -46.6% | 0.4% | 0.7% | 432700 |
| raw/access | 22.713 | 22.767 | -0.2% | 4.5% | 0.1% | 156000000 |
| raw/equal | 20.660 | 20.590 | +0.3% | 0.9% | 0.7% | 1500000 |
| refl/debug_getmetatable | 27.646 | 28.100 | -1.6% | 1.1% | 0.9% | 21000000 |
| refl/getfenv | 42.177 | 42.187 | -0.0% | 0.1% | 0.1% | 10000110000000 |
| refl/getmetatable | 29.113 | 29.427 | -1.1% | 10.7% | 13.6% | 70000000 |
| refl/setmetatable | 25.322 | 25.313 | +0.0% | 0.2% | 0.2% | 72000042000000 |
| refl/type | 40.223 | 41.207 | -2.4% | 0.4% | 0.2% | 12000000 |
| strfast/byte | 31.765 | 32.789 | -3.1% | 1.2% | 0.1% | 2970000000 |
| strfast/byte_neg | 29.664 | 30.700 | -3.4% | 10.1% | 0.3% | 2376000000 |
| strfast/bytes | 25.723 | 26.731 | -3.8% | 4.1% | 0.5% | 2375992872 |
| strfast/char | 28.914 | 28.919 | -0.0% | 10.3% | 0.3% | 253499944 |
| strfast/rep | 1.335 | 35.243 | -96.2% | 14.1% | 0.6% | 20400000 |
| strfast/rep_sep | 0.913 | 19.006 | -95.2% | 19.4% | 9.7% | 12250000 |
| strfast/sub | 31.418 | 38.017 | -17.4% | 22.1% | 0.6% | 311999980 |
| string/concat | 21.385 | 24.928 | -14.2% | 15.8% | 2.0% | 4735200 |
| string/find | 20.914 | 22.324 | -6.3% | 15.3% | 0.4% | 12000000 |
| string/format | 13.933 | 26.288 | -47.0% | 10.0% | 0.7% | 3866680 |
| strops/lower | 29.229 | 28.327 | +3.2% | 1.1% | 0.1% | 275400000 |
| strops/reverse | 27.299 | 26.126 | +4.5% | 3.5% | 1.4% | 232800000 |
| strops/upper | 29.282 | 28.160 | +4.0% | 0.6% | 0.2% | 198600000 |
| table/alloc_sum | 42.170 | 42.174 | -0.0% | 0.1% | 0.1% | 2000040000000 |
| table/array_sum | 31.905 | 31.910 | -0.0% | 0.1% | 0.1% | 200010000000 |
| table/concat_bounds | 17.420 | 37.108 | -53.1% | 1.5% | 5.1% | 8710800 |
| table/concat_num | 16.116 | 44.300 | -63.6% | 0.9% | 6.0% | 8933580 |
| table/concat_sepnum | 17.625 | 37.191 | -52.6% | 0.2% | 6.6% | 8711440 |
| table/hash_sum | 41.858 | 42.409 | -1.3% | 1.1% | 2.9% | 800400000 |
| table/insert_remove | 31.441 | 31.459 | -0.1% | 0.3% | 1.1% | 360018000200000 |
| table/new | 21.090 | 21.080 | +0.0% | 0.1% | 0.2% | 200000010000000 |
| table/new_var | 0.654 | 25.970 | -97.5% | 2.0% | 0.3% | 180000300000 |
| table/reuse | 27.124 | 27.119 | +0.0% | 0.2% | 0.6% | 14403600000 |
| unpack/spread | 25.312 | 25.310 | +0.0% | 0.2% | 0.1% | 1500057000000 |
| unpack/window | 26.581 | 26.574 | +0.0% | 0.1% | 0.1% | 2941096200000 |

## Upstream comparison, post-phase-57 refresh (2026-12-16)

Discovery refresh run after phase 57. Pristine upstream `b82d612` (the vendored
commit) was cloned and built with plain `make`; both builds were installed at
equal-length paths (`/tmp/opencode/upst` and `/tmp/opencode/curx`) with their
own `jit/` directories. `bench/run_bench.sh` (`RUNS=5`, all 24 files, 103
benchmarks) ran five interleaved rounds per build under `taskset -c 2`,
alternating the build order each round; each cell is the median of that build's
five report medians at 3-decimal resolution, and `spread` is the build's own
max-min over the five medians as a percentage of its median.

### Result

- All **103 benchmarks produced the same checksum** on both builds in all 10 reports.
- Geometric mean of ours/upstream: **0.7838 (-21.62%)**.
- Median |delta|: **0.893%**; 53/103 within ±1%, 62/103 within ±2%.
- Total of the 103 medians: 1881.639 ms vs upstream 2187.874 ms (-14.00%).
- `-jv` trace counts are identical for all 24 benchmark files in 4 of 5
  rounds and every per-file checksum agrees; only round 4 differs, with our
  `closure.lua` 7 vs upstream 6 (304 vs 303 traces, the known recorder jitter).
  Our build aborted no recording in any round; upstream aborted one
  `buffer.lua` recording in round 3 (`error thrown or hook called during
  recording` at `buffer.lua:107`).

The phase-57 refresh measured 0.7830 (-21.70%) at the same upstream commit, so
the headline moved by 0.08 points between separate campaigns (totals -14.21%
then vs -14.00% now). The same-runner A/B for the latest phase remains the
attribution signal: phase 57 is a GC-sweep change, so the suite is close to
neutral (-0.30% geometric mean) while the short-string churn row it targets
moves -4.07%. The positive outlier set is now limited to `strops/lower` +2.7%,
`strops/upper` +2.4%, `fmt/char` +2.2%, `buffer/ref` +1.2%, `strfast/char`
+1.1%, `algorithms/matmul` +1.0% and `iter/next` +1.0%; the large negative rows
are `table/new_var` -97.5%, `strfast/rep` -96.2%, `strfast/rep_sep` -95.5%,
`ffi/copy_str` -64.9%, `table/concat_num` -64.4%, `math/ldexp` -64.0% and
`algorithms/comparator_sort` -59.6%.

| Benchmark | Ours (ms) | Upstream (ms) | Delta | Ours spread | Upstream spread | Checksum |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| algorithms/comparator_sort | 6.970 | 17.234 | -59.6% | 1.0% | 5.6% | 963484782 |
| algorithms/fib | 31.935 | 31.914 | +0.1% | 0.7% | 0.2% | 25000000 |
| algorithms/matmul | 13.303 | 13.171 | +1.0% | 3.9% | 2.7% | 5212 |
| algorithms/quicksort | 15.302 | 15.325 | -0.2% | 0.7% | 0.4% | 106426113807872 |
| algorithms/search | 21.552 | 21.561 | -0.0% | 0.1% | 0.3% | 59994 |
| algorithms/sieve | 26.764 | 26.823 | -0.2% | 7.4% | 4.0% | 216816 |
| bit/hex | 12.660 | 23.402 | -45.9% | 0.3% | 0.7% | 54308910816 |
| bit/mix | 25.749 | 25.756 | -0.0% | 0.2% | 0.1% | 343364547264 |
| bit/shift | 11.072 | 22.903 | -51.7% | 0.5% | 0.1% | 126242226395 |
| bit64/mix | 24.541 | 24.545 | -0.0% | 0.1% | 0.1% | 37665272586475 |
| bit64/shift | 24.792 | 24.804 | -0.0% | 0.2% | 0.4% | 225781289535667 |
| bit64/tohex | 14.216 | 25.343 | -43.9% | 0.7% | 0.3% | 31621301 |
| buffer/codec | 14.343 | 22.322 | -35.7% | 0.7% | 6.7% | 2565920000 |
| buffer/encbuf | 19.573 | 19.836 | -1.3% | 0.6% | 0.3% | 5002000000 |
| buffer/get | 22.538 | 26.490 | -14.9% | 1.1% | 0.7% | 412000000 |
| buffer/put | 18.394 | 20.378 | -9.7% | 0.2% | 0.2% | 26178776000 |
| buffer/putf | 17.687 | 20.687 | -14.5% | 0.8% | 0.3% | 3608759000 |
| buffer/ref | 28.392 | 28.053 | +1.2% | 0.5% | 1.0% | 337941120 |
| buffer/reserve | 20.597 | 28.882 | -28.7% | 0.3% | 5.1% | 7200012000000 |
| buffer/set | 22.907 | 24.676 | -7.2% | 1.0% | 1.4% | 285525000 |
| buffer/skip | 17.647 | 17.656 | -0.1% | 0.1% | 0.1% | 31992000000 |
| call/assert | 17.672 | 17.673 | -0.0% | 0.1% | 0.1% | 6480032400000 |
| call/pcall | 14.291 | 14.278 | +0.1% | 1.1% | 0.8% | 23520016800000 |
| call/tailcall | 14.833 | 14.874 | -0.3% | 1.1% | 0.7% | 8640007200000 |
| call/vararg | 18.356 | 18.355 | +0.0% | 0.2% | 0.2% | 46080144000000 |
| call/xpcall | 20.179 | 20.179 | +0.0% | 0.1% | 0.3% | 84000000 |
| cdata/arith | 18.502 | 18.474 | +0.2% | 0.4% | 0.1% | 256467208000000 |
| cdata/divmod | 11.507 | 22.936 | -49.8% | 0.8% | 0.1% | 23497125644211 |
| cdata/tonumber | 21.825 | 21.835 | -0.0% | 0.1% | 0.1% | 38388128 |
| closure/iterator | 15.798 | 15.791 | +0.0% | 0.8% | 0.5% | 17280014400000 |
| closure/upvalue | 19.662 | 19.668 | -0.0% | 0.1% | 0.1% | 24000000 |
| conv/tonumber | 13.970 | 25.128 | -44.4% | 0.3% | 0.3% | 450001500000 |
| conv/tostring | 11.579 | 22.384 | -48.3% | 0.5% | 0.4% | 1688895 |
| conv/tostring_kinds | 8.900 | 14.232 | -37.5% | 0.5% | 0.4% | 2012223 |
| coroutine/resume | 18.234 | 18.398 | -0.9% | 2.2% | 3.9% | 80000200000 |
| coroutine/wrap | 18.100 | 18.320 | -1.2% | 1.4% | 1.8% | 320000400000 |
| ffi/alloc | 19.632 | 19.633 | -0.0% | 0.1% | 0.1% | 2400024000000 |
| ffi/cast | 16.763 | 16.769 | -0.0% | 0.1% | 0.1% | 2000980000000 |
| ffi/copy | 16.178 | 16.184 | -0.0% | 0.8% | 0.3% | 386562440 |
| ffi/copy_big | 15.590 | 15.756 | -1.1% | 3.2% | 2.7% | 49330201 |
| ffi/copy_str | 5.744 | 16.368 | -64.9% | 0.2% | 0.2% | 461363675 |
| ffi/fill | 12.836 | 16.415 | -21.8% | 0.2% | 0.6% | 571492261 |
| ffi/fill_big | 14.988 | 15.076 | -0.6% | 0.9% | 0.1% | 50799146 |
| ffi/memcpy | 18.169 | 18.175 | -0.0% | 0.1% | 0.2% | 120 |
| ffi/string | 11.488 | 13.723 | -16.3% | 5.2% | 2.9% | 335750000 |
| ffi/struct_sum | 15.762 | 15.760 | +0.0% | 0.3% | 0.2% | 1200000000000 |
| ffi/typeof | 19.628 | 19.633 | -0.0% | 0.1% | 0.1% | 54000000 |
| ffi/xof | 19.632 | 19.629 | +0.0% | 0.0% | 0.0% | 192000000 |
| fmt/char | 20.261 | 19.827 | +2.2% | 0.9% | 1.7% | 133997300 |
| fmt/int | 13.759 | 20.853 | -34.0% | 0.4% | 0.5% | 4215240 |
| fmt/str | 18.751 | 18.858 | -0.6% | 0.8% | 0.4% | 18125000 |
| io/flush | 35.382 | 35.393 | -0.0% | 0.5% | 0.1% | 7200000 |
| io/write | 38.495 | 38.484 | +0.0% | 0.2% | 0.2% | 28800000 |
| iter/ipairs | 20.535 | 20.542 | -0.0% | 0.2% | 0.2% | 12500012500000 |
| iter/next | 16.558 | 16.400 | +1.0% | 0.7% | 1.1% | 64000800000 |
| iter/pairs | 17.566 | 17.560 | +0.0% | 0.2% | 0.3% | 400002000000 |
| math/clamp | 12.144 | 24.544 | -50.5% | 0.4% | 0.1% | 604800000 |
| math/ldexp | 7.079 | 19.644 | -64.0% | 0.5% | 0.1% | 920700000 |
| math/pow | 16.511 | 16.811 | -1.8% | 0.2% | 0.4% | 104857500000 |
| math/random | 15.788 | 17.730 | -11.0% | 0.5% | 0.3% | 2001687077 |
| math/round | 26.456 | 26.462 | -0.0% | 0.0% | 0.1% | 96000008000000 |
| math/sqrt | 29.655 | 29.645 | +0.0% | 0.1% | 0.1% | 5329332000 |
| numeric/bit_mix | 20.455 | 20.452 | +0.0% | 0.0% | 0.1% | 377065184 |
| numeric/float_mix | 19.086 | 19.085 | +0.0% | 0.1% | 0.1% | 125000011250000 |
| numeric/int_sum | 17.123 | 17.017 | +0.6% | 1.6% | 1.1% | 400000020000000 |
| oop/arith | 13.758 | 13.762 | -0.0% | 0.1% | 0.1% | 16800000 |
| oop/chain | 14.722 | 14.722 | +0.0% | 0.1% | 0.1% | 60000000 |
| oop/method | 15.717 | 15.722 | -0.0% | 0.2% | 0.1% | 46080028800000 |
| pattern/gmatch | 12.187 | 14.970 | -18.6% | 1.0% | 0.6% | 1200000 |
| pattern/gsub | 11.042 | 15.493 | -28.7% | 0.8% | 1.1% | 1011850 |
| pattern/match | 8.019 | 15.063 | -46.8% | 1.2% | 0.7% | 432700 |
| raw/access | 17.695 | 17.676 | +0.1% | 0.6% | 1.0% | 156000000 |
| raw/equal | 16.039 | 16.044 | -0.0% | 2.2% | 1.5% | 1500000 |
| refl/debug_getmetatable | 21.417 | 21.812 | -1.8% | 1.3% | 0.7% | 21000000 |
| refl/getfenv | 32.878 | 32.888 | -0.0% | 0.1% | 0.0% | 10000110000000 |
| refl/getmetatable | 24.619 | 24.824 | -0.8% | 8.6% | 8.8% | 70000000 |
| refl/setmetatable | 19.634 | 19.633 | +0.0% | 0.1% | 0.1% | 72000042000000 |
| refl/type | 31.204 | 31.877 | -2.1% | 0.3% | 0.7% | 12000000 |
| strfast/byte | 24.639 | 25.420 | -3.1% | 0.1% | 0.1% | 2970000000 |
| strfast/byte_neg | 23.004 | 23.817 | -3.4% | 0.2% | 0.2% | 2376000000 |
| strfast/bytes | 19.896 | 20.710 | -3.9% | 0.3% | 0.2% | 2375992872 |
| strfast/char | 22.442 | 22.187 | +1.1% | 0.1% | 0.5% | 253499944 |
| strfast/rep | 1.037 | 27.093 | -96.2% | 0.1% | 0.4% | 20400000 |
| strfast/rep_sep | 0.661 | 14.689 | -95.5% | 7.9% | 0.6% | 12250000 |
| strfast/sub | 24.359 | 28.012 | -13.0% | 1.6% | 0.4% | 311999980 |
| string/concat | 16.827 | 19.392 | -13.2% | 2.3% | 1.4% | 4735200 |
| string/find | 14.813 | 15.406 | -3.8% | 0.5% | 3.6% | 12000000 |
| string/format | 10.742 | 20.420 | -47.4% | 0.7% | 1.1% | 3866680 |
| strops/lower | 22.686 | 22.088 | +2.7% | 0.2% | 0.2% | 275400000 |
| strops/reverse | 21.162 | 20.982 | +0.9% | 0.2% | 0.7% | 232800000 |
| strops/upper | 22.703 | 22.169 | +2.4% | 0.4% | 1.2% | 198600000 |
| table/alloc_sum | 32.711 | 32.726 | -0.0% | 0.1% | 0.1% | 2000040000000 |
| table/array_sum | 24.741 | 24.763 | -0.1% | 0.2% | 0.2% | 200010000000 |
| table/concat_bounds | 13.435 | 28.414 | -52.7% | 2.8% | 0.7% | 8710800 |
| table/concat_num | 12.269 | 34.433 | -64.4% | 3.2% | 0.2% | 8933580 |
| table/concat_sepnum | 13.248 | 28.775 | -54.0% | 5.8% | 0.3% | 8711440 |
| table/hash_sum | 32.465 | 32.861 | -1.2% | 1.0% | 1.5% | 800400000 |
| table/insert_remove | 24.301 | 24.520 | -0.9% | 1.6% | 2.1% | 360018000200000 |
| table/new | 16.368 | 16.366 | +0.0% | 0.1% | 0.2% | 200000010000000 |
| table/new_var | 0.508 | 20.105 | -97.5% | 1.6% | 1.1% | 180000300000 |
| table/reuse | 21.070 | 21.067 | +0.0% | 0.1% | 0.1% | 14403600000 |
| unpack/spread | 19.639 | 19.642 | -0.0% | 0.1% | 0.1% | 1500057000000 |
| unpack/window | 20.626 | 20.617 | +0.0% | 0.1% | 0.1% | 2941096200000 |

### Discovery profile notes (post-phase-57)

`perf record` is unavailable on this host (`perf_event_paranoid=4`), so the
next iteration's candidates were ranked from the existing gprof builds of the
realistic `/tmp/opencode/macro.lua` workload and the full suite plus source
inspection. Suite flat self-time still shows `lj_str_new` 34.06%, `lj_strfmt_wint`
5.57% (92.08M calls), `gc_onestep` 5.57% (2.96M calls), `lj_bufx_set` 4.95%,
`lj_tab_len` 4.02%, `lj_tab_newkey` 1.86% (1.25M calls), `bclass_find_start`
1.24% (6.24M calls) and allocator `release_unused_segments` 0.93% (3.47M calls).
On the macro workload the remaining C targets are `gc_sweepstr` lines (~6%),
`gmatch_aux` 4.00% (9.36M calls), `bclass_find_start` 3.67% (25.99M calls),
`classend` 1.67% (26.08M), `matchbracketclass` 1.67% (19.80M),
`bclass_max_expand` 1.67% (7.2M), `match_class` 1.33% (61.0M) and
`singlematch` 0.67% (58.2M). Direct bracket-cache instrumentation on the macro
run shows only 2 misses, so the gprof `bclass_compile` call count is a
call/cycle attribution artifact rather than cache thrash.

Five concrete tasks were added to `TASKS.md` from that profile:

- compiled bracket-class bitmaps currently only serve `bclass_find_start` and
  `bclass_max_expand`; `singlematch`, `min_expand`, default `match` tests and
  the `%f` frontier still re-parse bytes per position;
- `gmatch_aux` rebuilds `MatchState`/`PatternPrefix` on every call and reaches
  `push_captures` -> `luaL_checkstack` even for the zero-capture path;
- `GCSweepstring` still visits empty intern-table chains one chain per
  `gc_onestep` slice, where wider zero-chain scanning preserves the same
  per-chain `GCSWEEPCOST` accounting and retention limits;
- `buffer:set` still goes through the generic COW/self-set sequence in
  `lj_bufx_set` and the recorder;
- table hash-part initialization/clearing and `lj_tab_newkey`/`rehashtab` remain
  hot in both profiles, mainly from per-node clearing and rehash scans.

Previously rejected or completed areas (number-formatting fast paths, string
pool/shrink budgets, pattern-prefix scans, existing ph51 bracket classes, bump
chunks, FNEW/UCLO recording, internalized `table.sort`, and sort/buffer micro
tweaks already listed in the `Avoid` line) were excluded from the queue.

## Phase 58: cached pattern prefixes and inlined capture stack checks (2026-12-16)

The `gmatch_aux` setup item was the next queued pattern hotspot: every yielded
match rebuilt a `MatchState`/`PatternPrefix` and called `pattern_prefix()`,
which re-scanned leading captures and re-ran `classend()` for the same pattern
string, while `push_captures()` always called the out-of-line
`luaL_checkstack()` even when the current C frame already had room for its
captures. The macro profile attributed 4.00% self time / 9.36M calls to
`gmatch_aux`; the suite profile showed 1.39M `pattern_prefix` calls.

Three changes in `src/lib_string.c` and `src/lj_obj.h`, all behavior-preserving:

1. `global_State` keeps four parsed-prefix slots (`PPfxSlot`, round-robin
   eviction). Each slot stores the pattern pointer, the decisive source-byte
   span (up to 24 bytes, including the byte after the first item or the
   trailing NUL), the parsed `PatternPrefix` kind/byte and relative `p`/`ep`
   offsets. A lookup requires the same pointer **and** compares the source
   bytes against the current pattern within the caller-supplied readable
   length (`str->len + 1`, including the NUL), so an interned string address
   recycled by GC cannot return a stale prefix. `gmatch_aux`, `str_find_aux`
   and `gsub` supply the pattern length after any leading anchor; malformed
   patterns still reach the parser and raise the same errors.
2. `pattern_find_start()` handles the `PAT_SINGLE` `%class` prefix by calling
   `match_class(c, p[1])` directly in its scan loop, without the per-byte
   out-of-line `singlematch()` dispatch (literal, `[class]`, `%b`/`%f`/
   backreference and empty-capable quantifier paths are unchanged).
3. `push_captures()` is now `LJ_AINLINE` and checks the same conditions as
   `lua_checkstack()` (capture count, `top - base + nlevels` against
   `LUAI_MAXCSTACK`, and remaining `maxstack - top` space) before pushing.
   Only the error/grow case falls back to `luaL_checkstack()`, which keeps the
   exact stack growth and "too many captures" behavior. `str_find_aux`,
   `gsub` and `gmatch_aux` no longer make the C call on the common path.

### Same-runner A/B

Targeted `bench/run_bench.sh pattern.lua`, five interleaved `RUNS=5` reports
per build under `taskset -c 2` (alternating build order), base `f60dd07` vs
phase 58; each cell is the median of that build's five report medians and the
paired columns are the five matched report pairs. All checksums are identical
(1200000 / 1011850 / 432700):

| Benchmark | base (`f60dd07`) | phase 58 | median delta | paired mean | paired range |
| --- | ---: | ---: | ---: | ---: | ---: |
| pattern/gmatch | 9.378 ms | 9.054 ms | **-3.45%** | -3.79% | -5.69% .. -0.45% |
| pattern/gsub | 7.708 ms | 7.709 ms | +0.01% | -0.31% | -3.02% .. +3.40% |
| pattern/match | 6.686 ms | 6.545 ms | **-2.11%** | -1.98% | -4.87% .. +0.90% |

Full suite, five interleaved `RUNS=5` reports per build (103 benchmarks, 24
files), all 103 checksums identical in all 10 reports and all 24 per-file
`-jv` trace counts identical in all five rounds (0 aborts on both builds):

| Metric | base (`f60dd07`) | phase 58 | delta |
| --- | ---: | ---: | ---: |
| geometric mean | | | **+0.416%** (phase 58 / base) |
| total of the 103 medians | 1384.622 ms | 1391.192 ms | +0.474% |
| rows faster | | 45/103 | |
| within ±1% / ±2% | | 49/103, 78/103 | |

The suite is neutral within the known layout-sensitive spread of these small
rows: the three pattern rows all move the right way (`pattern/gmatch`
9.439 -> 9.177 ms **-2.78%**, `pattern/match` 6.733 -> 6.589 ms **-2.14%**,
`pattern/gsub` 7.782 -> 7.673 ms **-1.40%**), while unrelated rows drift both
ways (`math/random` +8.5%, `algorithms/sieve` +5.6% against `strops/upper`
-2.9%, `table/concat_sepnum` -2.6%); no non-pattern code path was changed.
The per-round geomeans were +0.40%, +0.56%, +1.33%, +0.56% and -1.14%.

### Deterministic checks and the regression file

* `test/regression/tests/test_pattern_prefix_cache.lua` adds 498 assertions
  and passes on both `f60dd07` and phase 58: repeated cached/evicted prefixes
  across 12 pattern forms (leading captures, position captures, literal and
  `%class` and bracket prefixes, `%b`/`%f`/backreference, empty-capable
  quantifiers), 16 live patterns against 4 slots, 200 fresh patterns with GC
  stress to exercise address recycling, malformed-pattern errors
  (`[abc`, trailing `%`, unfinished capture), 16-capture `find`/`match`/`gmatch`
  values, and JIT/interpreter parity on a traced scan loop with an independent
  byte-count model.
* `-jv` on a 20-round pattern script is byte-identical in stdout/stderr on both
  builds; `-jdump=i` is identical over 167 lines after masking addresses and
  the per-process hash-table node slots (`@N`, which also vary between two
  base runs because of the string-hash seed).
* A 3,000-case differential pattern fuzz (find/match/gsub/gmatch plus
  malformed patterns) produces the identical output/checksum hash `98909854`
  on both builds in default JIT mode and under `-joff`.
* Memory stays flat: a 2,000-round pattern-creation/gmatch churn script reports
  the same 3.8 KB `collectgarbage("count")` delta on both builds (44.7 ->
  48.5 KB vs 44.9 -> 48.6 KB); max RSS over three runs overlaps
  (2540-2660 KB base, 2536-2676 KB phase 58).
* A `LUA_USE_ASSERT` build passes the new 498-assertion regression file under
  the JIT; under `-joff`, `bench/pattern.lua` and the differential fuzz report
  identical checksums.
* Final `./check.sh` exits 0: **62 regression files** (including the new file),
  the unit suite, and the vendored external corpus at 505/508 (3 allowlisted
  2016-era expectations).

## Phase 59: `buffer:set` COW/self-set fast paths (2026-12-16)

The `buffer:set` hot path in `bench/buffer.lua` repeatedly sets an interned
short string on a buffer that is already in copy-on-write mode, and its
recorded loop still emitted `STRREF`/`FLOAD` for the string bytes/length before
a four-argument `lj_bufx_set` call. The generic helper always ran
`lj_bufx_free()` + `lj_bufx_set_cow()` + reference store + GC barrier, even
though replacing a COW reference only needs new range pointers and the barrier;
setting the same anchored string after `skip`/`get` only needs to restore the
read pointer. Suite profiling had attributed 4.95% self time to `lj_bufx_set`.

Three changes in `src/lj_buf.c`, `src/lj_buf.h`, `src/lib_buffer.c`,
`src/lj_ffrecord.c` and `src/lj_ircall.h`:

1. `lj_bufx_set()` now branches on `sbufiscow()`, updating `r/b/w/e` directly
   for an existing COW borrow instead of freeing and reinitializing; the owned
   path keeps `lj_bufx_free()` + `lj_bufx_set_cow()`. New `lj_bufx_setstr()`
   derives `strdata(s)`/`s->len` from the anchored string, takes the same COW
   range update, and short-circuits a self-set (`cowref == s`) by restoring
   `r = b` with no barrier. Both helpers are available under `LJ_HASBUFFER` so
   `lib_buffer.c` also covers builds without the JIT; `lj_bufx_more()` remains
   JIT+FFI-only.
2. `buffer_method_set()` uses `buffer_tobufw()` once and routes string sets
   through `lj_bufx_setstr()` and cdata sets through `lj_bufx_set()`, removing
   the duplicate free/COW/barrier sequence.
3. The trace recorder emits a single two-argument `IRCALL_lj_bufx_setstr` for
   string sets (the helper derives the pointer and length), dropping the
   `STRREF`/`FLOAD` pair and argument from the trace; the cdata branch keeps
   `IRCALL_lj_bufx_set`.

### Same-runner A/B

Targeted `bench/run_bench.sh buffer.lua`, five interleaved `RUNS=5` reports
per build under `taskset -c 2` (alternating build order), base `1744206` vs
phase 59; each cell is the median of that build's five report medians and the
paired columns are the five matched report pairs. All checksums are identical:

| Benchmark | base (`1744206`) | phase 59 | median delta | paired mean | paired range |
| --- | ---: | ---: | ---: | ---: | ---: |
| buffer/set | 15.455 ms | 13.584 ms | **-12.11%** | -13.39% | -16.47% .. -10.95% |
| buffer/codec | 10.718 ms | 10.728 ms | +0.09% | +0.44% | -2.56% .. +4.12% |
| buffer/encbuf | 14.965 ms | 15.194 ms | +1.53% | +1.96% | -0.70% .. +4.20% |
| buffer/get | 14.328 ms | 14.487 ms | +1.11% | +0.33% | -4.41% .. +2.21% |
| buffer/put | 15.496 ms | 15.501 ms | +0.03% | +0.55% | -3.22% .. +4.52% |
| buffer/putf | 12.782 ms | 13.061 ms | +2.18% | +0.08% | -6.15% .. +3.93% |
| buffer/ref | 22.047 ms | 22.226 ms | +0.81% | +0.29% | -4.09% .. +3.64% |
| buffer/reserve | 17.270 ms | 17.367 ms | +0.56% | +0.26% | -2.10% .. +3.50% |
| buffer/skip | 18.338 ms | 18.676 ms | +1.84% | +1.22% | -1.15% .. +4.16% |

The eight non-target buffer rows are within the layout-sensitive noise band
(no shared code changed in their hot paths); `buffer/set` is faster in 5/5
matched pairs. Full suite, five interleaved `RUNS=5` reports per build (103
benchmarks, 24 files), all 103 checksums identical in all 10 reports:

| Metric | base (`1744206`) | phase 59 | delta |
| --- | ---: | ---: | ---: |
| geometric mean | | | **-0.238%** (phase 59 / base) |
| total of the 103 medians | 1389.470 ms | 1385.629 ms | -0.276% |
| rows faster | | 58/103 | |
| within ±1% / ±2% | | 56/103, 90/103 | |

The full-suite `buffer/set` row is 16.055 -> 13.677 ms (**-14.81%**, paired
mean -12.66%, range -16.10% .. -5.50%); unrelated rows drift both ways
(`table/concat_num` +5.1%, `algorithms/sieve` +3.3% against `ffi/copy_big`
-5.5%, `ffi/string` -4.3%). Per-round suite geomeans were -0.64%, +1.99%,
+1.06%, -0.47% and -1.84%.

### Deterministic checks and the regression file

* `test/regression/tests/test_buffer_set.lua` adds 41 assertions and passes on
  both `1744206` and phase 59: owned -> COW -> self-set after `skip`/`get` ->
  different COW string -> owned append -> COW transitions, empty strings, the
  cdata pointer/length branch, full-GC string anchoring, fresh-long-string COW
  churn parity, and recorded `set`/self-set loops checked against arithmetic
  models and traced under `-jv`.
* `-jv` on `bench/buffer.lua` produces identical normalized stderr on both
  builds (21 traces, 0 aborts). `-jdump=i` over a probe looping string and cdata
  `set`s has identical stdout/checksum (`986001 hotel CDEF`); string traces
  replace `STRREF`+`FLOAD`+four-argument `CALLS lj_bufx_set` with the
  two-argument `CALLS lj_bufx_setstr`, while cdata traces keep the old call.
* A 20,000-iteration fresh-long-string `set`/`skip`/self-set churn script with
  GC steps gives identical output (`2918840 69`) and a flat
  `collectgarbage("count")` delta (9.230 KB base vs 7.125 KB phase 59); max RSS
  over three runs stays around 2.5-2.6 MB (2524-2572 KB base, 2592-2604 KB
  phase 59).
* A `LUA_USE_ASSERT` build passes the new 41-assertion regression file, and a
  `LUAJIT_DISABLE_JIT` build compiles and passes a string/cdata `buffer:set`
  smoke test (verifying the helper guards).
* Final `./check.sh` exits 0: **63 regression files** (including the new file),
  the unit suite, and the vendored external corpus at 505/508 (3 allowlisted
  2016-era expectations).

## Phase 60: per-table border hint for `lj_tab_len` (2026-12-16)

`table.insert`/`table.remove` call `lj_tab_len()` on entry, and every call
re-ran the array binary search (or the hash-part probe) from scratch. The suite
profile attributed 4.02% of self time to `lj_tab_len`; `table/insert_remove`
(ten rounds of 60,000 appends followed by 60,000 removes) spent essentially all
of its 24.5 ms there, and the same loop with a manually maintained counter took
3.4 ms. The search is O(log n) per call and the sequence length only changes by
one, so the previous answer is almost always the next answer or its neighbour.

`lj_tab_len()` has no `lua_State *` argument, so a global or caller-side cache
is not possible; the border is now cached per table:

1. `GCtab.lenhint` (`MSize`, `src/lj_obj.h`) holds the last border returned for
   that table. The struct grows 64 -> 72 bytes (one 8-byte slot after
   `hmask`), still inside the existing 16-byte colocation limit, and
   `sizetabcolo()`/the `lj_gc.c` size accounting/both `newtab()` branches all
   derive from `sizeof(GCtab)`, so colocated arrays move with it.
2. `tab_isborder()` validates any candidate before use: the slot is non-nil and
   its successor is nil, or it is the last array slot with `hmask == 0`. A stale
   hint (store, `table.clear`, resize, GC) therefore never returns a non-border;
   it just falls through to the old search.
3. `lj_tab_len()` tries `lenhint`, then `lenhint - 1` and `lenhint + 1`, keeps
   the first validated border and stores it. The neighbour probes keep
   push/pop across a grow/shrink boundary O(1) even though the exact border
   alternates by one. `newtab()` initializes `lenhint = 0`; `arrayslot(t, 0)`
   is always nil, so 0 can never validate.

Three other `lj_tab.c` experiments were measured and reverted as neutral or
wrong: splitting `lj_tab_newkey` into fast/slow paths with hash-chain reuse
from the setter, range-clearing `clearhpart`, and clearing only non-nil hash
keys (fast, but incorrect: main-position hash slots live below `freetop`).

### Same-runner A/B

Full suite, five interleaved `RUNS=5` reports per build under `taskset -c 2`
(alternating build order), base `9acbfe3` vs phase 60; all 103 checksums are
identical in all 10 reports and all 24 per-file `-jv` trace counts are
identical (32 traces, 0 aborts on `bench/table.lua` for both builds):

| Metric | base (`9acbfe3`) | phase 60 | delta |
| --- | ---: | ---: | ---: |
| geometric mean | | | **-1.364%** (phase 60 / base) |
| total of the 103 medians | 1884.764 ms | 1868.274 ms | -0.875% |
| rows faster | | 61/103 | |
| within ±1% / ±2% | | 89/103, 96/103 | |

Per-round suite geomeans were -1.336%, -1.397%, -1.357%, -1.486% and -1.364%,
so every round is negative. The table rows:

| Benchmark | base (`9acbfe3`) | phase 60 | delta | base spread | phase 60 spread |
| --- | ---: | ---: | ---: | ---: | ---: |
| table/insert_remove | 24.561 ms | 5.748 ms | **-76.60%** | 0.7% | 2.2% |
| table/alloc_sum | 32.716 ms | 32.710 ms | -0.02% | 0.1% | 0.1% |
| table/array_sum | 24.759 ms | 24.756 ms | -0.01% | 0.1% | 0.1% |
| table/concat_bounds | 13.695 ms | 13.854 ms | +1.16% | 1.2% | 6.4% |
| table/concat_num | 12.469 ms | 12.445 ms | -0.19% | 3.7% | 5.5% |
| table/concat_sepnum | 13.725 ms | 13.518 ms | -1.51% | 4.1% | 3.9% |
| table/hash_sum | 32.428 ms | 32.419 ms | -0.03% | 0.7% | 1.3% |
| table/new | 16.364 ms | 16.360 ms | -0.02% | 0.1% | 0.1% |
| table/new_var | 0.508 ms | 0.509 ms | +0.20% | 1.4% | 1.6% |
| table/reuse | 21.098 ms | 21.071 ms | -0.13% | 0.4% | 0.3% |

`table/insert_remove` is faster in 5/5 matched pairs (paired mean -76.59%,
range -76.86% .. -76.41%), and the other nine table rows do not use `#t` in
their hot path, so they only move with layout. The consistent positive
outliers are `refl/getmetatable` +6.39% (spreads 11.6% / 9.6%, i.e. noise),
`ffi/fill_big` +3.33%, `numeric/int_sum` +2.42%, `call/pcall` +2.40% and
`buffer/encbuf` +2.39%; the negative side beyond the target is
`strfast/rep_sep` -8.15%, `ffi/memcpy` -1.56%, `algorithms/sieve` -1.39% and
`iter/next` -0.81%. The 8-byte larger `GCtab` does not show up in the
allocation rows (`table/new`, `table/new_var`, `table/alloc_sum` are all
within 0.2%), and no FFI/5.1 semantics change: the hint only decides which
already-valid border is returned first.

### Deterministic checks and the regression file

* `test/regression/tests/test_tab_len.lua` adds 11,387 assertions and passes on
  both `9acbfe3` and phase 60: exact lengths for dense sequences, borders after
  append/remove at both ends, `table.insert`/`table.remove` sequences, holey
  arrays (asserting only that `#t` is a real border and stays stable until the
  next store), mixed array+hash tables, `table.clear` and refill, interleaved
  tables under GC pressure, and a JIT-versus-`-joff` length cycle.
* `-jv` on `bench/table.lua` is byte-identical on both builds (32 traces, 0
  aborts, 0 retries). `-jdump=i` over a `table.insert`/`table.remove` probe is
  identical over 159 IR lines after masking addresses and the per-process
  hash-node slots (`@N`, which also differ between two runs of the same
  binary because of the string-hash seed).
* A 4,000-table create/fill/drain/GC churn script reports the same live-byte
  delta on both builds (63.7 -> 60.4 KB base, 63.8 -> 60.2 KB phase 60).
* Final `./check.sh` exits 0: **64 regression files** (including the new file),
  the unit suite, and the vendored external corpus at 505/508 (3 allowlisted
  2016-era expectations).

## Upstream comparison, phase 60 refresh (2026-12-16)

Refresh run at phase 60. Pristine upstream `b82d612` (the vendored commit) was
cloned and built with plain `make`; both builds were installed at equal-length
paths (`/tmp/opencode/upst60` and `/tmp/opencode/curx60`) with their own `jit/`
directories. `bench/run_bench.sh` (`RUNS=5`, all 24 files, 103 benchmarks) ran
five interleaved rounds per build under `taskset -c 2`, alternating the build
order each round; each cell is the median of that build's five report medians
at 3-decimal resolution, and `spread` is the build's own max-min over the five
medians as a percentage of its median.

### Result

- All **103 benchmarks produced the same checksum** on both builds in all 10 reports.
- Geometric mean of ours/upstream: **0.7758 (-22.42%)**.
- Median |delta|: **0.639%**; 53/103 within ±1%, 63/103 within ±2%.
- Total of the 103 medians: 1868.045 ms vs upstream 2187.524 ms (-14.60%).
- `-jv` trace counts are identical for all 24 benchmark files in 2 of 5
  rounds and every per-file checksum agrees; the only per-file difference is
  `raw.lua`, which toggles 12/13 traces on both builds (ours 12, 12, 13, 12,
  12; upstream 13, 13, 12, 13, 13; 302 vs 303 traces, the known recorder
  jitter). Our build aborted no recording in any round; upstream aborted one
  `buffer.lua` recording in round 1 (`error thrown or hook called during
  recording` at `buffer.lua:107`).

The post-phase-57 refresh read 0.7838 (-21.62%) at the same upstream commit, so
this refresh moves the headline by 0.8 points, but that gap is phases 58-60
plus refresh-to-refresh drift, not a single phase: the same-runner A/B for
phase 60 is -1.364% geometric mean, and phases 58/59 measured +0.42% and
-0.238%. The largest changed row is `table/insert_remove` 24.615 ->
5.768 ms (**-76.6%**); `math/random` reads +12.4% here after -11.0% in the
previous refresh against the same upstream commit with no PRNG change, which is
an unstable layout effect of that row rather than a regression. The other
positive outliers are `buffer/encbuf` +4.7%, `refl/debug_getmetatable` +1.9%,
`fmt/str` +1.8%, `fmt/char` +1.5%, `strfast/char` +1.4% and `iter/next` +1.0%;
the large negative rows are `table/new_var` -97.5%, `strfast/rep` -96.2%,
`strfast/rep_sep` -95.5%, `table/insert_remove` -76.6%, `ffi/copy_str` -64.9%,
`math/ldexp` -64.0%, `table/concat_num` -63.5% and
`algorithms/comparator_sort` -60.8%.

| Benchmark | Ours (ms) | Upstream (ms) | Delta | Ours spread | Upstream spread | Checksum |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| algorithms/comparator_sort | 6.997 | 17.834 | -60.8% | 2.4% | 3.2% | 963484782 |
| algorithms/fib | 31.933 | 31.929 | +0.0% | 0.3% | 0.2% | 25000000 |
| algorithms/matmul | 13.553 | 13.467 | +0.6% | 1.2% | 3.2% | 5212 |
| algorithms/quicksort | 15.341 | 15.322 | +0.1% | 0.6% | 0.5% | 106426113807872 |
| algorithms/search | 21.566 | 21.553 | +0.1% | 0.3% | 0.3% | 59994 |
| algorithms/sieve | 27.042 | 26.942 | +0.4% | 1.9% | 7.1% | 216816 |
| bit/hex | 12.732 | 23.450 | -45.7% | 0.4% | 0.3% | 54308910816 |
| bit/mix | 25.768 | 25.764 | +0.0% | 0.3% | 0.1% | 343364547264 |
| bit/shift | 11.110 | 22.910 | -51.5% | 0.9% | 0.0% | 126242226395 |
| bit64/mix | 24.543 | 24.549 | -0.0% | 0.1% | 0.2% | 37665272586475 |
| bit64/shift | 24.779 | 24.784 | -0.0% | 0.4% | 0.3% | 225781289535667 |
| bit64/tohex | 14.308 | 25.353 | -43.6% | 1.0% | 0.5% | 31621301 |
| buffer/codec | 14.717 | 22.297 | -34.0% | 1.0% | 3.0% | 2565920000 |
| buffer/encbuf | 21.316 | 20.358 | +4.7% | 3.3% | 5.1% | 5002000000 |
| buffer/get | 22.643 | 26.500 | -14.6% | 0.7% | 0.2% | 412000000 |
| buffer/put | 18.409 | 20.367 | -9.6% | 0.4% | 0.3% | 26178776000 |
| buffer/putf | 18.095 | 20.691 | -12.5% | 1.5% | 0.4% | 3608759000 |
| buffer/ref | 28.116 | 28.096 | +0.1% | 0.4% | 0.9% | 337941120 |
| buffer/reserve | 20.587 | 28.995 | -29.0% | 0.4% | 5.6% | 7200012000000 |
| buffer/set | 21.127 | 24.814 | -14.9% | 1.7% | 2.2% | 285525000 |
| buffer/skip | 17.614 | 17.650 | -0.2% | 0.1% | 0.2% | 31992000000 |
| call/assert | 17.670 | 17.671 | -0.0% | 0.1% | 0.1% | 6480032400000 |
| call/pcall | 14.270 | 14.271 | -0.0% | 1.6% | 0.8% | 23520016800000 |
| call/tailcall | 14.872 | 14.837 | +0.2% | 0.7% | 0.2% | 8640007200000 |
| call/vararg | 18.338 | 18.339 | -0.0% | 0.0% | 0.3% | 46080144000000 |
| call/xpcall | 20.184 | 20.189 | -0.0% | 0.1% | 0.2% | 84000000 |
| cdata/arith | 18.480 | 18.467 | +0.1% | 0.5% | 0.3% | 256467208000000 |
| cdata/divmod | 11.494 | 22.921 | -49.9% | 0.3% | 0.1% | 23497125644211 |
| cdata/tonumber | 21.826 | 21.820 | +0.0% | 0.1% | 0.1% | 38388128 |
| closure/iterator | 15.790 | 15.794 | -0.0% | 0.5% | 0.5% | 17280014400000 |
| closure/upvalue | 19.660 | 19.659 | +0.0% | 0.1% | 0.1% | 24000000 |
| conv/tonumber | 14.194 | 25.127 | -43.5% | 0.4% | 0.3% | 450001500000 |
| conv/tostring | 11.769 | 22.361 | -47.4% | 0.6% | 0.3% | 1688895 |
| conv/tostring_kinds | 8.958 | 14.252 | -37.1% | 0.7% | 0.8% | 2012223 |
| coroutine/resume | 18.178 | 18.432 | -1.4% | 1.2% | 12.4% | 80000200000 |
| coroutine/wrap | 18.324 | 18.225 | +0.5% | 2.0% | 1.7% | 320000400000 |
| ffi/alloc | 19.630 | 19.638 | -0.0% | 0.1% | 0.2% | 2400024000000 |
| ffi/cast | 16.774 | 16.769 | +0.0% | 0.1% | 0.2% | 2000980000000 |
| ffi/copy | 16.153 | 16.188 | -0.2% | 0.6% | 1.0% | 386562440 |
| ffi/copy_big | 15.097 | 15.390 | -1.9% | 15.9% | 0.9% | 49330201 |
| ffi/copy_str | 5.749 | 16.370 | -64.9% | 0.2% | 0.1% | 461363675 |
| ffi/fill | 12.889 | 16.487 | -21.8% | 0.5% | 0.2% | 571492261 |
| ffi/fill_big | 15.197 | 15.313 | -0.8% | 1.6% | 1.4% | 50799146 |
| ffi/memcpy | 18.160 | 18.175 | -0.1% | 0.1% | 0.2% | 120 |
| ffi/string | 11.480 | 13.681 | -16.1% | 0.5% | 1.2% | 335750000 |
| ffi/struct_sum | 15.782 | 15.742 | +0.3% | 0.5% | 0.2% | 1200000000000 |
| ffi/typeof | 19.630 | 19.631 | -0.0% | 0.2% | 0.1% | 54000000 |
| ffi/xof | 19.629 | 19.636 | -0.0% | 0.0% | 0.2% | 192000000 |
| fmt/char | 20.155 | 19.863 | +1.5% | 1.3% | 1.0% | 133997300 |
| fmt/int | 13.826 | 20.884 | -33.8% | 0.9% | 0.6% | 4215240 |
| fmt/str | 19.257 | 18.908 | +1.8% | 2.6% | 0.7% | 18125000 |
| io/flush | 35.367 | 35.386 | -0.1% | 0.2% | 0.4% | 7200000 |
| io/write | 38.529 | 38.471 | +0.2% | 0.4% | 0.5% | 28800000 |
| iter/ipairs | 20.540 | 20.544 | -0.0% | 0.3% | 0.2% | 12500012500000 |
| iter/next | 16.572 | 16.400 | +1.0% | 0.4% | 0.9% | 64000800000 |
| iter/pairs | 17.568 | 17.571 | -0.0% | 0.3% | 0.3% | 400002000000 |
| math/clamp | 12.147 | 24.551 | -50.5% | 0.7% | 0.1% | 604800000 |
| math/ldexp | 7.078 | 19.650 | -64.0% | 0.1% | 0.2% | 920700000 |
| math/pow | 16.505 | 16.782 | -1.7% | 0.3% | 0.7% | 104857500000 |
| math/random | 17.717 | 15.765 | +12.4% | 0.2% | 0.5% | 2001687077 |
| math/round | 26.458 | 26.456 | +0.0% | 0.0% | 0.1% | 96000008000000 |
| math/sqrt | 29.644 | 29.647 | -0.0% | 0.1% | 0.0% | 5329332000 |
| numeric/bit_mix | 20.453 | 20.449 | +0.0% | 0.1% | 0.1% | 377065184 |
| numeric/float_mix | 19.083 | 19.083 | +0.0% | 0.0% | 0.0% | 125000011250000 |
| numeric/int_sum | 16.979 | 17.009 | -0.2% | 1.5% | 0.8% | 400000020000000 |
| oop/arith | 13.750 | 13.758 | -0.1% | 0.1% | 0.3% | 16800000 |
| oop/chain | 14.722 | 14.721 | +0.0% | 0.0% | 0.1% | 60000000 |
| oop/method | 15.724 | 15.715 | +0.1% | 0.0% | 0.1% | 46080028800000 |
| pattern/gmatch | 11.734 | 14.999 | -21.8% | 0.8% | 1.0% | 1200000 |
| pattern/gsub | 11.193 | 15.556 | -28.0% | 0.8% | 1.1% | 1011850 |
| pattern/match | 8.180 | 15.101 | -45.8% | 0.8% | 0.4% | 432700 |
| raw/access | 17.609 | 17.623 | -0.1% | 0.5% | 1.0% | 156000000 |
| raw/equal | 16.059 | 16.032 | +0.2% | 0.7% | 1.1% | 1500000 |
| refl/debug_getmetatable | 21.838 | 21.432 | +1.9% | 0.3% | 0.8% | 21000000 |
| refl/getfenv | 32.895 | 32.888 | +0.0% | 0.1% | 0.1% | 10000110000000 |
| refl/getmetatable | 24.629 | 24.743 | -0.5% | 8.4% | 11.6% | 70000000 |
| refl/setmetatable | 19.626 | 19.631 | -0.0% | 0.1% | 0.1% | 72000042000000 |
| refl/type | 31.243 | 31.938 | -2.2% | 0.2% | 0.7% | 12000000 |
| strfast/byte | 24.632 | 25.422 | -3.1% | 0.1% | 0.1% | 2970000000 |
| strfast/byte_neg | 23.026 | 23.802 | -3.3% | 0.3% | 0.3% | 2376000000 |
| strfast/bytes | 19.926 | 20.722 | -3.8% | 0.3% | 0.1% | 2375992872 |
| strfast/char | 22.487 | 22.184 | +1.4% | 0.3% | 0.8% | 253499944 |
| strfast/rep | 1.036 | 27.083 | -96.2% | 0.5% | 0.6% | 20400000 |
| strfast/rep_sep | 0.668 | 14.694 | -95.5% | 1.8% | 1.3% | 12250000 |
| strfast/sub | 24.395 | 27.991 | -12.8% | 1.2% | 0.9% | 311999980 |
| string/concat | 17.568 | 19.459 | -9.7% | 1.8% | 1.1% | 4735200 |
| string/find | 14.816 | 15.395 | -3.8% | 0.4% | 3.4% | 12000000 |
| string/format | 10.942 | 20.464 | -46.5% | 1.2% | 0.9% | 3866680 |
| strops/lower | 22.236 | 22.110 | +0.6% | 0.2% | 0.9% | 275400000 |
| strops/reverse | 20.727 | 21.113 | -1.8% | 0.2% | 1.3% | 232800000 |
| strops/upper | 22.230 | 22.091 | +0.6% | 2.3% | 1.0% | 198600000 |
| table/alloc_sum | 32.716 | 32.714 | +0.0% | 0.1% | 0.1% | 2000040000000 |
| table/array_sum | 24.751 | 24.789 | -0.2% | 0.4% | 0.1% | 200010000000 |
| table/concat_bounds | 13.754 | 28.421 | -51.6% | 3.4% | 0.6% | 8710800 |
| table/concat_num | 12.560 | 34.457 | -63.5% | 4.6% | 0.2% | 8933580 |
| table/concat_sepnum | 13.684 | 28.789 | -52.5% | 2.8% | 1.5% | 8711440 |
| table/hash_sum | 32.369 | 32.953 | -1.8% | 1.0% | 1.2% | 800400000 |
| table/insert_remove | 5.768 | 24.615 | -76.6% | 1.5% | 1.5% | 360018000200000 |
| table/new | 16.357 | 16.356 | +0.0% | 0.0% | 0.1% | 200000010000000 |
| table/new_var | 0.502 | 20.005 | -97.5% | 1.4% | 2.0% | 180000300000 |
| table/reuse | 21.076 | 21.073 | +0.0% | 0.2% | 0.1% | 14403600000 |
| unpack/spread | 19.655 | 19.643 | +0.1% | 0.5% | 0.1% | 1500057000000 |
| unpack/window | 20.611 | 20.613 | -0.0% | 0.1% | 0.1% | 2941096200000 |

## Phase 61: batched intern-table chain sweep without per-chain budget tests (2026-12-16)

Phase 57 inlined `gc_sweepstr()` into the `GCSweepstring` step, so the step walks
a batch of chains without a call per chain. HEAD then also carried an
all-empty four-chain group test (`9acbfe3`, unrecorded). Instrumented chain
counts show that test starts from a false premise: a churning intern table sits
at `mask=131071, num=100255` entries with 50-76% of chains non-empty, and a
short-string churn table at `mask=4095, num=2629`, so an all-empty four-slot
group is rare and the test mostly pays three extra 64-bit loads and a branch.

This phase keeps the batch and the accounting untouched -- 16 chains per step,
`GCSWEEPCOST` per chain after the batch, the same pool-pressure/shrink
decisions -- and changes only how the batch is walked:

  * the cost budget becomes an exclusive end index once per step, so the inner
    loop compares against one bound instead of re-testing `cost` per chain;
  * the main loop loads four chain heads and sweeps the non-empty ones from
    those registers, so a non-empty chain needs no reload, and a one-chain tail
    handles the last (up to three) slots of the table;
  * `gc_sweepstr()` takes the already-loaded head and the per-batch
    `otherwhite()` mask; `lj_gc_freeall()` passes the same two values.

Nothing in the sweep can resize or rehash the intern table (`lj_str_resize()`
defers while `GCSweepstring`), so pre-loading the four heads is safe, and the
head value still carries the secondary-hash bit that `gc_sweepstr()` preserves.

### Targeted A/B (same runner, `taskset -c 2`, 9 interleaved rounds)

Times are medians of the per-round best-of-3 seconds; `pre-4-wide` is HEAD with
`src/lj_gc.c` taken from `8c9414b`, i.e. the phase-57 sweep without `9acbfe3`'s
group test.

| Workload | HEAD (`74bacad`) | pre-4-wide | this change | speedup vs HEAD | speedup vs pre-4-wide |
| --- | ---: | ---: | ---: | ---: | ---: |
| `gcchurn.lua`: 100k interned strings, 100 full collections | 0.3515 s | 0.3404 s | 0.3221 s | **8.36%** | **5.37%** |
| `gcsweep.lua`: 100k live keys, 2k churn strings per cycle | 0.2948 s | 0.2837 s | 0.2639 s | **10.46%** | **6.98%** |
| `churn57.lua`: 500k `"key"..i` interning | 0.0202 s | 0.0200 s | 0.0195 s | **3.73%** | **2.65%** |

### Full suite (5 interleaved rounds x `RUNS=5`, all 103 rows)

- Against HEAD (`74bacad`): geometric mean +0.03% (0.03% slower), totals
  -0.038%; i.e. neutral inside the +-0.05% same-build band.
- Against HEAD with the pre-4-wide `lj_gc.c`: geometric mean -0.036%, totals
  -0.116% (also neutral).
- Every report produced the same checksum for all 103 benchmarks.

### Deterministic checks

- `-jv`: trace and abort counts identical between HEAD and this build for all
  24 benchmark files, and all checksums agree.
- `-jdump`: the IR and machine-code listing for a 20k-key interning script are
  byte-identical between the two builds after masking ASLR addresses and code
  targets; a same-binary control differs in exactly the same way, so nothing
  from the sweep change reaches recorded traces.
- Pacing: an instrumented build pair prints the same sweep accounting per
  completed intern-table pass (`64`, `256`, `512`, `1024` steps of 16 chains
  for the four full passes of `gcprobe.lua`), so batch size, per-chain cost and
  retention/shrink decisions are unchanged.
- `test/regression/tests/test_gc_sweepstr.lua` pins live-key survival and
  identity across repeated sweeps, dead-string churn, incremental steps that
  cross batch boundaries, reclamation, and JIT/interpreter parity.

## Upstream comparison, phase 61 refresh (2026-12-16)

Refresh run at phase 61 (same method as the phase-60 refresh). Pristine
upstream `b82d612` (the vendored commit) was cloned and built with plain
`make`; both builds were installed at equal-length paths
(`/tmp/opencode/u61/luajit` and `/tmp/opencode/c61/luajit`) with their own
`jit/` directories. `bench/run_bench.sh` (`RUNS=5`, all 24 files, 103
benchmarks) ran five interleaved rounds per build under `taskset -c 2`,
alternating the build order each round; each cell is the median of that build's
five report medians at 3-decimal resolution, and `spread` is the build's own
max-min over the five medians as a percentage of its median. The run was made
with no other work on the host, and no row has a build spread above 10%.

### Result

- All **103 benchmarks produced the same checksum** on both builds in all 10 reports.
- Geometric mean of ours/upstream: **0.7743 (-22.57%)**.
- Median |delta|: **0.679%**; 54/103 within ±1%, 62/103 within ±2%.
- Total of the 103 medians: 1870.156 ms vs upstream 2192.501 ms (-14.70%).
- Neither build recorded an abort in any round. `-jv` trace counts are identical for all 24 benchmark files
  in 4 of our 5 rounds (and in 5 of 5 upstream rounds): `closure.lua` always
  records 7 traces on our build versus 6 upstream (the phase-53 FNEW/UCLO
  recording change), and our `strfast.lua` toggles 13/14 traces in round 5, for
  1521 vs 1515 traces over the five rounds. Every per-file checksum agrees.

The phase-60 refresh read 0.7758 (-22.42%) at the same upstream commit, so this
refresh moves the headline by 0.15 points, which is refresh-to-refresh drift,
not phase 61: the same-runner A/B for phase 61 is +0.03% geometric mean and
-0.04% totals against HEAD (neutral). `table/insert_remove` is still the
largest changed row at 24.510 -> 5.666 ms (**-76.9%**, phase 60), and
`math/random` reads +0.1% here after +12.4% in the previous refresh against the
same upstream commit with no PRNG change, again an unstable layout effect of
that row. The other positive outliers are `buffer/encbuf` +5.5%, `fmt/char`
+2.1%, `fmt/str` +1.6%, `strfast/char` +1.4%, `ffi/fill_big` +0.7%,
`iter/next` +0.7%, `strops/lower` +0.7% and `strops/upper` +0.6%; the large
negative rows are `table/new_var` -97.5%, `strfast/rep` -96.2%,
`strfast/rep_sep` -95.5%, `table/insert_remove` -76.9%, `ffi/copy_str` -64.9%,
`math/ldexp` -64.0%, `table/concat_num` -62.4%,
`algorithms/comparator_sort` -60.3%, `bit/shift` -51.4% and `math/clamp` -50.5%.

| Benchmark | Ours (ms) | Upstream (ms) | Delta | Ours spread | Upstream spread | Checksum |
| --- | ---: | ---: | ---: | ---: | ---: | --- |
| algorithms/comparator_sort | 6.976 | 17.561 | -60.3% | 1.5% | 3.5% | 963484782 |
| algorithms/fib | 31.904 | 31.935 | -0.1% | 0.2% | 0.5% | 25000000 |
| algorithms/matmul | 13.052 | 13.286 | -1.8% | 2.4% | 4.8% | 5212 |
| algorithms/quicksort | 15.344 | 15.409 | -0.4% | 1.8% | 1.1% | 106426113807872 |
| algorithms/search | 21.582 | 21.588 | -0.0% | 0.2% | 0.2% | 59994 |
| algorithms/sieve | 28.817 | 29.456 | -2.2% | 8.6% | 9.9% | 216816 |
| bit/hex | 12.346 | 23.473 | -47.4% | 1.0% | 0.7% | 54308910816 |
| bit/mix | 25.757 | 25.755 | +0.0% | 0.4% | 0.2% | 343364547264 |
| bit/shift | 11.134 | 22.915 | -51.4% | 0.6% | 0.1% | 126242226395 |
| bit64/mix | 24.558 | 24.559 | -0.0% | 0.2% | 0.1% | 37665272586475 |
| bit64/shift | 24.811 | 24.804 | +0.0% | 0.3% | 0.3% | 225781289535667 |
| bit64/tohex | 13.926 | 25.355 | -45.1% | 1.1% | 0.7% | 31621301 |
| buffer/codec | 14.351 | 22.344 | -35.8% | 1.7% | 0.5% | 2565920000 |
| buffer/encbuf | 20.946 | 19.858 | +5.5% | 0.8% | 0.7% | 5002000000 |
| buffer/get | 22.818 | 26.560 | -14.1% | 1.3% | 0.9% | 412000000 |
| buffer/put | 18.399 | 20.379 | -9.7% | 0.2% | 0.3% | 26178776000 |
| buffer/putf | 18.079 | 20.683 | -12.6% | 1.2% | 0.3% | 3608759000 |
| buffer/ref | 28.202 | 28.063 | +0.5% | 1.8% | 0.6% | 337941120 |
| buffer/reserve | 20.652 | 28.854 | -28.4% | 0.4% | 5.6% | 7200012000000 |
| buffer/set | 21.105 | 24.701 | -14.6% | 1.6% | 4.3% | 285525000 |
| buffer/skip | 17.621 | 17.661 | -0.2% | 0.3% | 0.1% | 31992000000 |
| call/assert | 17.676 | 17.678 | -0.0% | 0.1% | 0.1% | 6480032400000 |
| call/pcall | 14.284 | 14.297 | -0.1% | 1.1% | 0.6% | 23520016800000 |
| call/tailcall | 14.839 | 14.900 | -0.4% | 0.7% | 0.2% | 8640007200000 |
| call/vararg | 18.364 | 18.359 | +0.0% | 0.2% | 0.9% | 46080144000000 |
| call/xpcall | 20.204 | 20.193 | +0.1% | 0.2% | 0.2% | 84000000 |
| cdata/arith | 18.493 | 18.478 | +0.1% | 0.2% | 0.3% | 256467208000000 |
| cdata/divmod | 11.518 | 22.939 | -49.8% | 0.5% | 0.1% | 23497125644211 |
| cdata/tonumber | 21.824 | 21.839 | -0.1% | 0.1% | 0.2% | 38388128 |
| closure/iterator | 15.854 | 15.886 | -0.2% | 1.4% | 0.3% | 17280014400000 |
| closure/upvalue | 19.686 | 19.684 | +0.0% | 0.2% | 0.2% | 24000000 |
| conv/tonumber | 13.803 | 25.228 | -45.3% | 0.7% | 0.5% | 450001500000 |
| conv/tostring | 11.348 | 22.423 | -49.4% | 0.7% | 0.3% | 1688895 |
| conv/tostring_kinds | 8.798 | 14.239 | -38.2% | 0.5% | 0.6% | 2012223 |
| coroutine/resume | 18.339 | 18.538 | -1.1% | 2.6% | 30.2% | 80000200000 |
| coroutine/wrap | 18.261 | 18.316 | -0.3% | 2.1% | 22.0% | 320000400000 |
| ffi/alloc | 19.637 | 19.633 | +0.0% | 0.1% | 0.1% | 2400024000000 |
| ffi/cast | 16.823 | 16.809 | +0.1% | 0.3% | 0.3% | 2000980000000 |
| ffi/copy | 16.199 | 16.187 | +0.1% | 0.9% | 0.7% | 386562440 |
| ffi/copy_big | 15.582 | 15.603 | -0.1% | 5.6% | 0.4% | 49330201 |
| ffi/copy_str | 5.744 | 16.368 | -64.9% | 0.2% | 0.1% | 461363675 |
| ffi/fill | 12.846 | 16.460 | -22.0% | 0.5% | 0.4% | 571492261 |
| ffi/fill_big | 15.186 | 15.074 | +0.7% | 0.3% | 11.2% | 50799146 |
| ffi/memcpy | 18.187 | 18.166 | +0.1% | 0.4% | 0.1% | 120 |
| ffi/string | 11.484 | 13.707 | -16.2% | 3.0% | 7.2% | 335750000 |
| ffi/struct_sum | 15.777 | 15.798 | -0.1% | 0.4% | 0.5% | 1200000000000 |
| ffi/typeof | 19.647 | 19.640 | +0.0% | 0.1% | 0.1% | 54000000 |
| ffi/xof | 19.634 | 19.637 | -0.0% | 0.2% | 0.2% | 192000000 |
| fmt/char | 20.241 | 19.828 | +2.1% | 1.9% | 1.0% | 133997300 |
| fmt/int | 13.529 | 20.907 | -35.3% | 0.5% | 0.4% | 4215240 |
| fmt/str | 19.215 | 18.908 | +1.6% | 2.4% | 0.4% | 18125000 |
| io/flush | 35.416 | 35.379 | +0.1% | 0.6% | 0.3% | 7200000 |
| io/write | 38.546 | 38.500 | +0.1% | 0.4% | 0.3% | 28800000 |
| iter/ipairs | 20.591 | 20.538 | +0.3% | 0.5% | 0.5% | 12500012500000 |
| iter/next | 16.606 | 16.492 | +0.7% | 2.8% | 4.2% | 64000800000 |
| iter/pairs | 17.553 | 17.596 | -0.2% | 0.5% | 0.4% | 400002000000 |
| math/clamp | 12.152 | 24.553 | -50.5% | 0.7% | 0.1% | 604800000 |
| math/ldexp | 7.077 | 19.650 | -64.0% | 0.8% | 0.2% | 920700000 |
| math/pow | 16.515 | 16.784 | -1.6% | 0.2% | 0.3% | 104857500000 |
| math/random | 17.754 | 17.729 | +0.1% | 0.2% | 0.9% | 2001687077 |
| math/round | 26.463 | 26.459 | +0.0% | 0.1% | 0.1% | 96000008000000 |
| math/sqrt | 29.652 | 29.660 | -0.0% | 0.1% | 0.0% | 5329332000 |
| numeric/bit_mix | 20.467 | 20.459 | +0.0% | 0.1% | 0.2% | 377065184 |
| numeric/float_mix | 19.094 | 19.090 | +0.0% | 0.2% | 0.1% | 125000011250000 |
| numeric/int_sum | 16.992 | 16.991 | +0.0% | 0.6% | 0.3% | 400000020000000 |
| oop/arith | 13.766 | 13.762 | +0.0% | 0.3% | 0.3% | 16800000 |
| oop/chain | 14.729 | 14.727 | +0.0% | 0.1% | 0.1% | 60000000 |
| oop/method | 15.720 | 15.722 | -0.0% | 0.2% | 0.0% | 46080028800000 |
| pattern/gmatch | 12.485 | 14.917 | -16.3% | 0.6% | 0.3% | 1200000 |
| pattern/gsub | 11.111 | 15.429 | -28.0% | 1.5% | 1.1% | 1011850 |
| pattern/match | 8.079 | 15.088 | -46.5% | 1.4% | 0.7% | 432700 |
| raw/access | 17.680 | 17.698 | -0.1% | 0.8% | 0.4% | 156000000 |
| raw/equal | 16.239 | 16.226 | +0.1% | 1.1% | 0.6% | 1500000 |
| refl/debug_getmetatable | 21.485 | 21.805 | -1.5% | 1.3% | 1.0% | 21000000 |
| refl/getfenv | 32.900 | 32.896 | +0.0% | 0.1% | 0.1% | 10000110000000 |
| refl/getmetatable | 24.817 | 24.803 | +0.1% | 5.8% | 9.7% | 70000000 |
| refl/setmetatable | 19.630 | 19.641 | -0.1% | 0.1% | 0.1% | 72000042000000 |
| refl/type | 31.209 | 31.879 | -2.1% | 0.2% | 0.4% | 12000000 |
| strfast/byte | 24.658 | 25.451 | -3.1% | 0.2% | 0.2% | 2970000000 |
| strfast/byte_neg | 23.069 | 23.806 | -3.1% | 0.4% | 0.4% | 2376000000 |
| strfast/bytes | 19.956 | 20.750 | -3.8% | 0.6% | 0.3% | 2375992872 |
| strfast/char | 22.467 | 22.146 | +1.4% | 0.3% | 0.2% | 253499944 |
| strfast/rep | 1.037 | 27.054 | -96.2% | 0.3% | 0.5% | 20400000 |
| strfast/rep_sep | 0.665 | 14.695 | -95.5% | 6.2% | 0.4% | 12250000 |
| strfast/sub | 24.446 | 28.042 | -12.8% | 0.4% | 0.5% | 311999980 |
| string/concat | 17.743 | 19.393 | -8.5% | 1.0% | 1.6% | 4735200 |
| string/find | 14.812 | 15.682 | -5.5% | 0.5% | 3.3% | 12000000 |
| string/format | 10.626 | 20.435 | -48.0% | 1.3% | 0.5% | 3866680 |
| strops/lower | 22.250 | 22.100 | +0.7% | 0.3% | 0.3% | 275400000 |
| strops/reverse | 20.726 | 20.990 | -1.3% | 0.4% | 0.6% | 232800000 |
| strops/upper | 22.259 | 22.121 | +0.6% | 0.2% | 0.2% | 198600000 |
| table/alloc_sum | 32.743 | 32.732 | +0.0% | 0.1% | 0.1% | 2000040000000 |
| table/array_sum | 24.824 | 24.826 | -0.0% | 0.4% | 0.3% | 200010000000 |
| table/concat_bounds | 14.215 | 28.429 | -50.0% | 3.8% | 0.5% | 8710800 |
| table/concat_num | 12.971 | 34.520 | -62.4% | 3.4% | 0.6% | 8933580 |
| table/concat_sepnum | 14.165 | 28.600 | -50.5% | 3.2% | 1.5% | 8711440 |
| table/hash_sum | 32.465 | 32.981 | -1.6% | 0.4% | 1.7% | 800400000 |
| table/insert_remove | 5.666 | 24.510 | -76.9% | 1.2% | 1.0% | 360018000200000 |
| table/new | 16.374 | 16.371 | +0.0% | 0.1% | 0.1% | 200000010000000 |
| table/new_var | 0.509 | 20.117 | -97.5% | 1.6% | 0.9% | 180000300000 |
| table/reuse | 21.087 | 21.086 | +0.0% | 0.1% | 0.3% | 14403600000 |
| unpack/spread | 19.663 | 19.657 | +0.0% | 0.2% | 0.2% | 1500057000000 |
| unpack/window | 20.630 | 20.613 | +0.1% | 0.1% | 0.1% | 2941096200000 |


## Phase 62: compiled class descriptors for single tests, min-expand, default items and `%f` frontiers (2026-12-16)

The phase-51 compiled bracket-class bitmap only served `bclass_find_start()`
and `bclass_max_expand()`. `singlematch()`, minimum expansions, default
class-item tests, single `%class` items (`%a`, `%d`, negated classes) and `%f`
frontiers still re-parsed the class source or called `classend()` /
`matchbracketclass()` per position; the macro profile attributed roughly 4.0%
to `matchbracketclass` / `classend` / `singlematch` with 19.8M / 26.1M / 58.2M
calls. This phase extends the descriptor to the remaining matcher paths while
keeping the short-subject and long-class fallbacks.

Changes in `src/lib_string.c` and `src/lj_obj.h`:

  * the class cache grows to 16 slots (`LJ_PCLASS_BITS = 4`), placed by a hash
    of the pattern pointer with linear probing and round-robin eviction once
    full; `MatchState.pc_memo` remembers the last resolved slot for the
    current match state. Slot identity is still validated against both the
    pattern pointer and the saved source bytes, so recycled pattern strings
    cannot hit a stale descriptor. `PClassSlot` stores an `ep`, a `len`, and a
    `cbits` byte; slots now cover both bracket classes and two-byte single
    `%class` items.
  * frequent single-character `%class` items compile to the one-byte
    `lj_char_isa` bit mask in `cbits` (high bit set for negation), so `%a` /
    `%d` / `%w` and their negations stay as cheap as the old direct
    `match_class` test; other classes compile their 256-bit accept map via
    `bclass_compile()` or out-of-line `escclass_compile()`. Long bracket
    classes (`len > LJ_PCLASS_MAXSRC`) still return `NULL` and take the plain
    `matchbracketclass()` scan.
  * `PatternPrefix` gains `PAT_FRONTIER`; the prefix cache records a leading
    `%f[...]` item and `bclass_frontier_find()` scans directly to the next
    position where the previous byte is outside and the current byte is
    inside the cached class. Short remainders (`e - s < LJ_PCLASS_MINSCAN`)
    and long classes return the start unchanged, so `match()` evaluates the
    frontier with the original byte loop.
  * `bclass_find_start()` now serves both bracket classes and single `%class`
    prefixes, with a separate tight loop over `cbits` and the map. It falls
    back to `match_class` for a `%class` item and to `matchbracketclass` for a
    bracket class when a descriptor cannot be used.
  * `singlematch()` takes the `MatchState` and subject pointer. Bracket
    classes call out-of-line `singlematch_bclass()`, which uses the compiled
    descriptor when the remaining subject is at least `LJ_PCLASS_MINSCAN` and
    the class source is at most `LJ_PCLASS_MAXSRC`, otherwise the original
    `matchbracketclass()`. This is used by `max_expand()`, `min_expand()`,
    the prefix scan and the plain `match()` fallback.
  * `match()` now has a compiled branch for bracket classes in `case '['`
    (including `?`, `*`, `+`, `-` and unquantified default items) and for
    single `%class` items in the `L_ESC` default case (all quantifiers and the
    default single test), each guarded by the same subject-length/class-length
    fallback. `min_expand()` falls back through `singlematch()`;
    `bclass_min_expand()` revalidates `pc->p` after the recursive `match()`
    because that recursion can compile other classes and evict this slot from
    the 16-slot cache. The old phase-51 code held `const uint32_t *map =
    pc->map` across the recursive call, which could test a recycled descriptor
    map; that is fixed here and pinned by the new regression test (a 31-class bracket min-expand case
    returns `nil` on the baseline and the correct `"ab"` on this build and
    pristine upstream `b82d612`).

### Targeted microbenchmark (same runner, `taskset -c 2`, median of 3 interleaved rounds)

`class_micro.lua` compares phase-61 baseline (`/tmp/opencode/ab_base/luajit`,
`4cf427...`) against this build at equal-length install paths. Positive
percentages are slower:

| Workload | phase 61 (ms) | phase 62 (ms) | delta |
| --- | ---: | ---: | ---: |
| `bracket+` anchored | 2.5438 | 2.5482 | +0.17% |
| `escape+` anchored `%w` | 0.0154 | 0.0152 | -1.30% |
| `escape+` anchored `%W` | 0.0132 | 0.0118 | -10.61% |
| `escape+` anchored `%D` | 5.7252 | 0.9840 | **-82.81%** |
| `bracket-` anchored | 0.4884 | 0.4952 | +1.39% |
| `bracket-` anchored fixed | 8.4300 | 8.5882 | +1.88% |
| `escape-` anchored `%w-` | 8.7446 | 8.9084 | +1.87% |
| `escape-` anchored `%A-` | 0.0042 | 0.0038 | -9.52% |
| `bracket frontier` anchored | 1.6820 | 1.6828 | +0.05% |
| `escape frontier` anchored | 0.0092 | 0.0096 | +4.35% |
| `bracket` gsub single | 43.6950 | 25.9306 | **-40.66%** |
| `escape` gsub single `%a` | 33.8100 | 24.1420 | **-28.60%** |
| `escape` gsub single `%A` | 0.0716 | 0.0162 | **-77.37%** |
| `bracket` gsub `+` | 13.3260 | 9.0890 | **-31.79%** |
| `escape` gsub `+` `%W` | 8.0110 | 4.4038 | **-45.03%** |
| `bracket frontier` gsub | 1.6672 | 1.6692 | +0.12% |
| `escape frontier` gsub `%f[%a]` | 32.1254 | 15.8334 | **-50.71%** |
| short anchored match | 24.8798 | 25.2570 | +1.52% |

The large wins are single-character class tests that now avoid per-byte class
source dispatch (`bracket gsub single`, `%a`, `%A`, `%D`, `%W`), greedy
bracket runs, and `%f[%a]` start-position scans. The fixed/min-expand rows and
the short anchored loop move by up to ~2% in the small-absolute-time noise
band; the 16-byte minimum scan still keeps those paths from paying a cache
lookup on tiny subjects.

### Full-suite A/B (5 interleaved `RUNS=5` rounds per build, all 103 rows)

Same method as phase 60/61: baseline is the phase-61 tree's binary
(`4cf427...`, `2a1ab95` `lib_string.c`/`lj_obj.h` plus phase-61 `lj_gc.c`),
phase 62 is the final tree, run under `taskset -c 2` alternating build order;
each cell is the median of a build's five report medians and spread is its own
max-min percentage. All **103 checksums are identical** in all 10 reports.

| Metric | phase 61 baseline | phase 62 | delta |
| --- | ---: | ---: | ---: |
| geometric mean (phase 62 / baseline) | | | **-0.047%** |
| total of the 103 medians | 1525.637 ms | 1525.200 ms | -0.029% |
| median \|delta\| | | 0.100% | |
| rows faster | | 49/103 | |
| within ±1% / ±2% | | 96/103, 97/103 | |

| Benchmark | baseline (ms) | phase 62 (ms) | delta | baseline spread | phase 62 spread |
| --- | ---: | ---: | ---: | ---: | ---: |
| `pattern/gmatch` | 10.865 | 10.361 | **-4.6%** | 1.7% | 1.4% |
| `pattern/gsub` | 9.647 | 9.156 | **-5.1%** | 0.8% | 0.8% |
| `pattern/match` | 7.782 | 7.798 | +0.2% | 0.5% | 1.2% |
| `ffi/copy` | 10.780 | 11.686 | +8.4% | 1.0% | 0.3% |
| `refl/getmetatable` | 20.106 | 20.238 | +0.7% | 10.4% | 11.5% |
| `strfast/rep_sep` | 0.643 | 0.661 | +2.8% | 4.4% | 1.2% |

The full-suite aggregate is neutral as expected for a change that targets
pattern-class paths: `pattern/gsub` and `pattern/gmatch` fall by 5.1% and
4.6%, while 96/103 rows remain within ±1%. `pattern/match` is flat (+0.2%):
its workload uses `%d+`/`%a` runs that already went through the phase-51/58
expanded paths, and the new minimum/single-item dispatch adds only a small
overhead there. The `ffi/copy` row is an installation-layout mode flip, not a
`lib_string.c` code effect: control runs of the same final binary at a
15-byte path (`/tmp/opencode/y`, `10.957` / `11.102` ms) and its 21-byte
install path (`/tmp/opencode/ab_curr`, `11.834` / `11.783` ms) reproduce the
same ~11.0 vs ~11.8 ms modes, while the baseline binary shows the reverse
pairing at the two path lengths (`/tmp/opencode/x`: `11.761` / `11.775` ms;
`/tmp/opencode/ab_base`: `10.940` / `11.054` ms). Averaged over the two path
lengths, both binaries are ~11.36-11.38 ms; the phase-62 source change does
not touch FFI. The other outliers (`comparator_sort` -2.6%, `ffi/memcpy` -2.2%,
`buffer/encbuf` -1.7%) are unrelated layout rows.

### Deterministic checks and the regression file

* `test/regression/tests/test_pattern_class_ext.lua` adds **590 assertions**
  under the JIT (589 under `-joff` because the trace assertion is guarded): it
  exercises every `%class` form (including `%z`/`%Z` and NUL in the subject),
  bracket-class ranges/escapes/negation, unquantified/`?`/`*`/`+`/`-` paths,
  `%f` frontiers at subject start and after captures, short-subject and
  long-class fallbacks, 20+ classes across the 16-slot cache and cross-call
  pressure, recycled pattern strings under GC stress, malformed patterns, and
  the recursive-eviction min-expand case described above. It passes on this
  build with JIT on/off and on pristine upstream `b82d612` (590/589); on the
  phase-61 baseline it fails at the min-expand eviction assertion, confirming
  the stale descriptor fix.
* `-jv` on `bench/pattern.lua` produces identical normalized stderr on
  baseline and final (14 traces, 0 aborts), and a targeted 200-round
  gsub/gmatch/match/frontier probe has `-jdump=im` output identical over 395
  lines / 20 traces after masking ASLR addresses and the per-process
  hash-node slots (`@N`).
* Two differential pattern fuzzers (random classes, captures, frontiers,
  quantifiers, malformed patterns) produce the same result hashes on baseline
  and final in both JIT and `-joff` modes: `413704518` and `236428100`.
* Full-suite `-jv`: only `closure.lua` differs between baseline and final in
  the five A/B reports (baseline `7, 7, 6, 7, 7`, final `6, 6, 6, 6, 6`;
  totals 1519 vs 1515 traces, 0 aborts both); direct reruns show the known
  6/7 return-trace jitter toggles on either binary. All other 23 benchmark
  files have identical trace/abort counts, and all 103 checksums agree.
* Final `./check.sh` exits 0: **66 regression files** (including the new
  file), the unit suite, and the vendored external corpus at 505/508 (3
  allowlisted 2016-era expectations).

## Upstream comparison, phase 62 refresh (2026-12-16)

Refresh run at phase 62 (same method as the phase-61 refresh). Pristine
upstream `b82d612` (the vendored commit) was cloned and built with plain
`make`; both builds were installed at equal-length paths
(`/tmp/opencode/up_now/luajit` and `/tmp/opencode/cu_now/luajit`) with their
own `jit/` directories. `bench/run_bench.sh` (`RUNS=5`, all 24 files, 103
benchmarks) ran five interleaved rounds per build under `taskset -c 2`,
alternating the build order each round; each cell is the median of that
build's five report medians at 3-decimal resolution, and `spread` is the
build's own max-min over the five medians as a percentage of its median.

### Result

- All **103 benchmarks produced the same checksum** on both builds in all 10 reports.
- Geometric mean of ours/upstream: **0.7603 (-23.98%)**.
- Median |delta|: **0.845%**; 55/103 within ±1%, 57/103 within ±2%.
- Total of the 103 medians: 1528.361 ms vs upstream 1867.912 ms (-18.18%).
- `-jv` trace counts are identical for all 24 benchmark files in four of five
  rounds; in round 5 upstream `algorithms.lua` records 69 traces vs our 71,
  while every other per-file count agrees. Over five rounds ours records 1515
  traces vs upstream 1513, all checksums agree, and neither build aborts a
  recording in any round.

The post-phase-61 refresh read 0.7743 (-22.57%) at the same upstream commit.
This refresh reads 0.7603 (-23.98%); the phase-62 same-runner A/B above is
-0.047% geometric mean, so nearly all of the headline shift is
refresh-to-refresh drift plus the fact that the pattern rows remain on the
compiled-descriptor path (pattern/gmatch -21.1%, pattern/gsub -34.4%,
pattern/match -46.8% vs upstream). The positive outliers are
`buffer/encbuf` +3.8%, `fmt/str` +2.3%, `iter/next` +1.9%,
`algorithms/sieve` +1.0%, `string/find` +0.9%, `coroutine/wrap` +0.8%,
`ffi/fill_big` +0.8%, `ffi/copy_big` +0.8%, `iter/pairs` +0.7% and
`refl/getmetatable` +0.6% (spreads 13.1% / 11.0%); the negative rows are
`table/new_var` -98.1%, `strfast/rep` -97.6%, `strfast/rep_sep` -96.7%,
`math/ldexp` -84.6%, `table/insert_remove` -82.5%, `table/concat_num` -63.3%,
`algorithms/comparator_sort` -59.7%, `table/concat_sepnum` -53.7%,
`ffi/copy_str` -53.3%, `table/concat_bounds` -52.3%, `cdata/divmod` -49.9%,
`conv/tostring` -49.0%, `string/format` -47.3%, `pattern/match` -46.8% and
`bit/hex` -46.8%.

| Benchmark | Ours (ms) | Upstream (ms) | Delta | Ours spread | Upstream spread | Checksum |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| algorithms/comparator_sort | 6.214 | 15.429 | -59.7% | 1.5% | 1.2% | 963484782 |
| algorithms/fib | 29.432 | 29.365 | +0.2% | 1.0% | 0.7% | 25000000 |
| algorithms/matmul | 9.464 | 9.722 | -2.7% | 2.1% | 3.4% | 5212 |
| algorithms/quicksort | 12.159 | 12.179 | -0.2% | 1.1% | 1.2% | 106426113807872 |
| algorithms/search | 15.817 | 15.802 | +0.1% | 1.2% | 1.7% | 59994 |
| algorithms/sieve | 37.310 | 36.952 | +1.0% | 3.0% | 2.4% | 216816 |
| bit/hex | 12.157 | 22.847 | -46.8% | 2.0% | 0.8% | 54308910816 |
| bit/mix | 23.883 | 23.913 | -0.1% | 1.1% | 0.8% | 343364547264 |
| bit/shift | 10.770 | 14.565 | -26.1% | 0.8% | 1.4% | 126242226395 |
| bit64/mix | 15.572 | 15.588 | -0.1% | 0.8% | 1.1% | 37665272586475 |
| bit64/shift | 15.557 | 15.573 | -0.1% | 0.8% | 1.0% | 225781289535667 |
| bit64/tohex | 13.343 | 24.822 | -46.2% | 1.4% | 1.4% | 31621301 |
| buffer/codec | 15.103 | 22.826 | -33.8% | 1.4% | 7.3% | 2565920000 |
| buffer/encbuf | 16.343 | 15.745 | +3.8% | 2.3% | 1.9% | 5002000000 |
| buffer/get | 17.922 | 20.999 | -14.7% | 1.1% | 1.2% | 412000000 |
| buffer/put | 13.154 | 16.521 | -20.4% | 1.1% | 0.9% | 26178776000 |
| buffer/putf | 14.866 | 16.895 | -12.0% | 1.1% | 1.1% | 3608759000 |
| buffer/ref | 17.009 | 17.050 | -0.2% | 1.2% | 1.2% | 337941120 |
| buffer/reserve | 13.436 | 19.586 | -31.4% | 7.2% | 1.1% | 7200012000000 |
| buffer/set | 17.778 | 18.895 | -5.9% | 3.4% | 3.6% | 285525000 |
| buffer/skip | 18.064 | 18.048 | +0.1% | 1.1% | 1.3% | 31992000000 |
| call/assert | 11.199 | 11.221 | -0.2% | 1.4% | 1.2% | 6480032400000 |
| call/pcall | 8.720 | 8.717 | +0.0% | 0.8% | 1.3% | 23520016800000 |
| call/tailcall | 7.489 | 7.487 | +0.0% | 1.2% | 1.0% | 8640007200000 |
| call/vararg | 17.421 | 17.375 | +0.3% | 0.9% | 1.4% | 46080144000000 |
| call/xpcall | 12.451 | 12.499 | -0.4% | 1.3% | 1.3% | 84000000 |
| cdata/arith | 18.667 | 18.681 | -0.1% | 0.6% | 0.6% | 256467208000000 |
| cdata/divmod | 15.626 | 31.202 | -49.9% | 1.1% | 0.9% | 23497125644211 |
| cdata/tonumber | 24.946 | 24.971 | -0.1% | 1.1% | 1.0% | 38388128 |
| closure/iterator | 16.174 | 16.177 | -0.0% | 1.1% | 1.2% | 17280014400000 |
| closure/upvalue | 12.482 | 12.559 | -0.6% | 1.0% | 1.4% | 24000000 |
| conv/tonumber | 13.841 | 24.439 | -43.4% | 1.4% | 0.9% | 450001500000 |
| conv/tostring | 11.165 | 21.902 | -49.0% | 1.1% | 0.7% | 1688895 |
| conv/tostring_kinds | 8.026 | 13.230 | -39.3% | 1.7% | 0.9% | 2012223 |
| coroutine/resume | 13.747 | 13.796 | -0.4% | 1.7% | 1.4% | 80000200000 |
| coroutine/wrap | 15.873 | 15.740 | +0.8% | 3.4% | 3.8% | 320000400000 |
| ffi/alloc | 12.471 | 12.476 | -0.0% | 0.8% | 1.1% | 2400024000000 |
| ffi/cast | 10.779 | 10.793 | -0.1% | 1.0% | 1.0% | 2000980000000 |
| ffi/copy | 11.742 | 11.838 | -0.8% | 1.0% | 1.8% | 386562440 |
| ffi/copy_big | 9.497 | 9.422 | +0.8% | 2.3% | 2.0% | 49330201 |
| ffi/copy_str | 4.875 | 10.444 | -53.3% | 1.1% | 0.8% | 461363675 |
| ffi/fill | 11.092 | 15.130 | -26.7% | 1.4% | 1.2% | 571492261 |
| ffi/fill_big | 8.923 | 8.850 | +0.8% | 1.9% | 0.9% | 50799146 |
| ffi/memcpy | 11.184 | 11.194 | -0.1% | 2.7% | 2.5% | 120 |
| ffi/string | 9.486 | 11.361 | -16.5% | 7.1% | 3.6% | 335750000 |
| ffi/struct_sum | 11.323 | 11.356 | -0.3% | 1.6% | 1.0% | 1200000000000 |
| ffi/typeof | 12.499 | 12.494 | +0.0% | 1.0% | 1.0% | 54000000 |
| ffi/xof | 12.451 | 12.516 | -0.5% | 1.0% | 1.1% | 192000000 |
| fmt/char | 20.736 | 21.415 | -3.2% | 2.5% | 1.0% | 133997300 |
| fmt/int | 13.458 | 20.553 | -34.5% | 1.6% | 1.4% | 4215240 |
| fmt/str | 15.167 | 14.833 | +2.3% | 1.7% | 3.6% | 18125000 |
| io/flush | 32.909 | 32.936 | -0.1% | 2.5% | 1.4% | 7200000 |
| io/write | 29.758 | 29.988 | -0.8% | 1.3% | 1.2% | 28800000 |
| iter/ipairs | 14.424 | 14.458 | -0.2% | 0.8% | 1.2% | 12500012500000 |
| iter/next | 15.801 | 15.513 | +1.9% | 1.5% | 1.5% | 64000800000 |
| iter/pairs | 13.068 | 12.972 | +0.7% | 1.0% | 1.3% | 400002000000 |
| math/clamp | 12.056 | 15.694 | -23.2% | 0.9% | 1.1% | 604800000 |
| math/ldexp | 6.574 | 42.657 | -84.6% | 1.5% | 1.1% | 920700000 |
| math/pow | 16.399 | 16.362 | +0.2% | 1.2% | 0.7% | 104857500000 |
| math/random | 13.441 | 13.414 | +0.2% | 1.0% | 1.3% | 2001687077 |
| math/round | 16.604 | 16.705 | -0.6% | 1.4% | 1.1% | 96000008000000 |
| math/sqrt | 21.391 | 21.547 | -0.7% | 1.1% | 1.4% | 5329332000 |
| numeric/bit_mix | 19.438 | 19.589 | -0.8% | 1.1% | 1.0% | 377065184 |
| numeric/float_mix | 11.454 | 11.558 | -0.9% | 1.2% | 1.2% | 125000011250000 |
| numeric/int_sum | 10.394 | 10.431 | -0.4% | 1.1% | 1.3% | 400000020000000 |
| oop/arith | 15.299 | 15.405 | -0.7% | 1.0% | 1.1% | 16800000 |
| oop/chain | 9.338 | 9.416 | -0.8% | 0.8% | 1.6% | 60000000 |
| oop/method | 9.970 | 10.012 | -0.4% | 1.4% | 1.0% | 46080028800000 |
| pattern/gmatch | 10.518 | 13.326 | -21.1% | 0.3% | 1.2% | 1200000 |
| pattern/gsub | 9.174 | 13.975 | -34.4% | 0.9% | 1.2% | 1011850 |
| pattern/match | 7.790 | 14.647 | -46.8% | 0.8% | 1.7% | 432700 |
| raw/access | 19.954 | 20.022 | -0.3% | 2.2% | 1.3% | 156000000 |
| raw/equal | 16.356 | 16.440 | -0.5% | 1.4% | 1.5% | 1500000 |
| refl/debug_getmetatable | 19.987 | 20.369 | -1.9% | 0.7% | 1.6% | 21000000 |
| refl/getfenv | 20.732 | 20.886 | -0.7% | 1.2% | 1.0% | 10000110000000 |
| refl/getmetatable | 20.274 | 20.148 | +0.6% | 13.1% | 11.0% | 70000000 |
| refl/setmetatable | 12.439 | 12.512 | -0.6% | 1.0% | 1.1% | 72000042000000 |
| refl/type | 26.909 | 28.207 | -4.6% | 1.5% | 1.0% | 12000000 |
| strfast/byte | 17.418 | 18.864 | -7.7% | 1.3% | 0.9% | 2970000000 |
| strfast/byte_neg | 20.886 | 22.383 | -6.7% | 1.5% | 0.8% | 2376000000 |
| strfast/bytes | 12.542 | 13.979 | -10.3% | 1.6% | 1.3% | 2375992872 |
| strfast/char | 22.456 | 24.193 | -7.2% | 1.7% | 5.0% | 253499944 |
| strfast/rep | 0.888 | 36.485 | -97.6% | 1.2% | 0.4% | 20400000 |
| strfast/rep_sep | 0.666 | 20.056 | -96.7% | 2.6% | 1.0% | 12250000 |
| strfast/sub | 20.973 | 24.709 | -15.1% | 2.2% | 1.7% | 311999980 |
| string/concat | 16.537 | 18.632 | -11.2% | 1.1% | 1.3% | 4735200 |
| string/find | 13.745 | 13.619 | +0.9% | 1.0% | 0.9% | 12000000 |
| string/format | 10.088 | 19.142 | -47.3% | 1.5% | 2.1% | 3866680 |
| strops/lower | 20.782 | 21.541 | -3.5% | 0.8% | 1.2% | 275400000 |
| strops/reverse | 19.835 | 20.778 | -4.5% | 0.5% | 0.9% | 232800000 |
| strops/upper | 20.784 | 21.438 | -3.1% | 0.8% | 1.4% | 198600000 |
| table/alloc_sum | 20.733 | 20.862 | -0.6% | 0.9% | 0.9% | 2000040000000 |
| table/array_sum | 16.951 | 17.087 | -0.8% | 1.3% | 1.3% | 200010000000 |
| table/concat_bounds | 11.125 | 23.301 | -52.3% | 3.1% | 0.5% | 8710800 |
| table/concat_num | 10.458 | 28.482 | -63.3% | 2.1% | 0.7% | 8933580 |
| table/concat_sepnum | 10.784 | 23.290 | -53.7% | 1.8% | 1.0% | 8711440 |
| table/hash_sum | 35.609 | 36.974 | -3.7% | 2.8% | 0.8% | 800400000 |
| table/insert_remove | 4.669 | 26.673 | -82.5% | 1.8% | 1.0% | 360018000200000 |
| table/new | 10.441 | 10.431 | +0.1% | 1.1% | 1.3% | 200000010000000 |
| table/new_var | 0.367 | 19.519 | -98.1% | 3.0% | 0.7% | 180000300000 |
| table/reuse | 22.606 | 22.683 | -0.3% | 1.2% | 1.0% | 14403600000 |
| unpack/spread | 12.561 | 12.545 | +0.1% | 1.1% | 1.0% | 1500057000000 |
| unpack/window | 13.143 | 13.064 | +0.6% | 0.8% | 1.0% | 2941096200000 |

## Upstream comparison, post-phase-62 discovery refresh (2026-12-16)

Discovery refresh at current `HEAD` (`76a069e`; `src/` is unchanged since
phase 62 `de80b9c`). Pristine upstream `b82d612` (the vendored commit) was
cloned and built with plain `make`; both builds were installed at equal-length
paths (`/tmp/opencode/up_now/luajit` and `/tmp/opencode/cu_now/luajit`) with
their own `jit/` directories. `bench/run_bench.sh` (`RUNS=5`, all 24 files, 103
benchmarks) ran five interleaved rounds per build under `taskset -c 2`,
alternating the build order each round; each cell is the median of that
build's five report medians at 3-decimal resolution, and `spread` is the
build's own max-min over the five medians as a percentage of its median.

### Result

- All **103 benchmarks produced the same checksum** on both builds in all 10 reports.
- Geometric mean of ours/upstream: **0.7707 (-22.93%)**.
- Median |delta|: **1.144%**; 51/103 within ±1%, 55/103 within ±2%.
- Total of the 103 medians: 2213.887 ms vs upstream 2614.282 ms (-15.32%).
- `-jv` trace counts are identical for all 24 benchmark files in four of five
  rounds. In round 2 upstream `buffer.lua` records 1 abort (21 traces) and our
  `strfast.lua` records 14 traces vs 13, while every other file's counts agree.
  Over five rounds ours records 1516 traces vs upstream 1515; ours never
  aborts a recording and upstream's single round-2 abort is the only one.

This refresh reads 0.7707 (-22.93%) versus the phase-62 refresh's 0.7603
(-23.98%) with the same `src/`. There was no source change between the two
runs, so the 0.01 shift is refresh-to-refresh host/layout drift, visible in
the wider spreads of a few rows this time: `algorithms/comparator_sort`
upstream spread 39.4%, `buffer/codec` ours 50.9%, `buffer/reserve` ours 56.2%
and `ffi/copy_str` ours 28.4%, while the median row spread is small. The
largest positive rows are `refl/getmetatable` +8.5% (spreads 8.5%/8.8%),
`ffi/copy` +8.1% (7.9%/0.4%), `strops/reverse` +8.0% (1.0%/0.3%),
`math/random` +7.6% (0.1%/0.1%), `buffer/encbuf` +3.4% (2.0%/4.6%),
`strops/upper` +2.7% (0.5%/0.3%), `algorithms/matmul` +1.4% (2.9%/2.9%) and
`iter/next` +1.0% (0.5%/1.0%). The largest negative rows are
`table/new_var` -97.9%, `strfast/rep` -96.9%, `strfast/rep_sep` -96.0%,
`table/insert_remove` -74.9%, `ffi/copy_str` -62.9%, `math/ldexp` -62.6%,
`algorithms/comparator_sort` -60.0%, `table/concat_num` -59.3%, `bit/shift`
-52.1%, `table/concat_sepnum` -51.6%, `table/concat_bounds` -50.3% and
`conv/tostring` -50.3%.

| Benchmark | Ours (ms) | Upstream (ms) | Delta | Ours spread | Upstream spread | Checksum |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| algorithms/comparator_sort | 8.622 | 21.535 | -60.0% | 1.9% | 39.4% | 963484782 |
| algorithms/fib | 40.209 | 40.212 | -0.0% | 0.3% | 1.2% | 25000000 |
| algorithms/matmul | 17.202 | 16.972 | +1.4% | 2.9% | 2.9% | 5212 |
| algorithms/quicksort | 17.347 | 17.354 | -0.0% | 0.2% | 0.1% | 106426113807872 |
| algorithms/search | 25.579 | 25.573 | +0.0% | 0.1% | 1.5% | 59994 |
| algorithms/sieve | 34.041 | 34.315 | -0.8% | 5.2% | 5.8% | 216816 |
| bit/hex | 14.619 | 27.273 | -46.4% | 3.4% | 0.4% | 54308910816 |
| bit/mix | 28.230 | 28.269 | -0.1% | 0.3% | 0.2% | 343364547264 |
| bit/shift | 12.520 | 26.138 | -52.1% | 0.5% | 0.1% | 126242226395 |
| bit64/mix | 28.002 | 28.009 | -0.0% | 0.1% | 0.1% | 37665272586475 |
| bit64/shift | 28.009 | 28.003 | +0.0% | 0.1% | 0.2% | 225781289535667 |
| bit64/tohex | 16.149 | 29.576 | -45.4% | 0.4% | 0.8% | 31621301 |
| buffer/codec | 17.646 | 28.291 | -37.6% | 50.9% | 6.6% | 2565920000 |
| buffer/encbuf | 24.037 | 23.236 | +3.4% | 2.0% | 4.6% | 5002000000 |
| buffer/get | 27.753 | 36.149 | -23.2% | 2.3% | 1.7% | 412000000 |
| buffer/put | 23.808 | 24.930 | -4.5% | 0.5% | 0.3% | 26178776000 |
| buffer/putf | 23.814 | 27.003 | -11.8% | 1.9% | 0.5% | 3608759000 |
| buffer/ref | 32.378 | 32.222 | +0.5% | 0.8% | 2.3% | 337941120 |
| buffer/reserve | 23.602 | 32.961 | -28.4% | 56.2% | 0.5% | 7200012000000 |
| buffer/set | 25.798 | 31.549 | -18.2% | 1.9% | 7.3% | 285525000 |
| buffer/skip | 20.109 | 20.121 | -0.1% | 0.3% | 0.2% | 31992000000 |
| call/assert | 20.158 | 20.162 | -0.0% | 0.2% | 0.1% | 6480032400000 |
| call/pcall | 15.985 | 15.989 | -0.0% | 0.4% | 0.5% | 23520016800000 |
| call/tailcall | 15.788 | 15.791 | -0.0% | 0.1% | 0.3% | 8640007200000 |
| call/vararg | 20.933 | 20.912 | +0.1% | 0.5% | 0.2% | 46080144000000 |
| call/xpcall | 22.697 | 22.678 | +0.1% | 0.1% | 0.4% | 84000000 |
| cdata/arith | 20.858 | 20.809 | +0.2% | 0.4% | 0.4% | 256467208000000 |
| cdata/divmod | 14.993 | 26.171 | -42.7% | 0.5% | 0.2% | 23497125644211 |
| cdata/tonumber | 24.880 | 24.887 | -0.0% | 0.1% | 0.3% | 38388128 |
| closure/iterator | 18.328 | 18.392 | -0.3% | 3.4% | 4.0% | 17280014400000 |
| closure/upvalue | 22.445 | 22.440 | +0.0% | 0.2% | 0.3% | 24000000 |
| conv/tonumber | 16.714 | 30.104 | -44.5% | 0.3% | 0.2% | 450001500000 |
| conv/tostring | 12.980 | 26.105 | -50.3% | 0.9% | 0.7% | 1688895 |
| conv/tostring_kinds | 10.573 | 16.574 | -36.2% | 0.3% | 0.5% | 2012223 |
| coroutine/resume | 20.888 | 21.943 | -4.8% | 0.5% | 5.2% | 80000200000 |
| coroutine/wrap | 22.537 | 22.688 | -0.7% | 1.3% | 11.6% | 320000400000 |
| ffi/alloc | 22.388 | 22.390 | -0.0% | 0.1% | 0.2% | 2400024000000 |
| ffi/cast | 19.182 | 19.188 | -0.0% | 0.2% | 0.3% | 2000980000000 |
| ffi/copy | 20.185 | 18.681 | +8.1% | 7.9% | 0.4% | 386562440 |
| ffi/copy_big | 16.687 | 16.721 | -0.2% | 0.8% | 0.4% | 49330201 |
| ffi/copy_str | 6.930 | 18.672 | -62.9% | 28.4% | 0.1% | 461363675 |
| ffi/fill | 15.599 | 20.132 | -22.5% | 0.6% | 0.4% | 571492261 |
| ffi/fill_big | 16.192 | 16.832 | -3.8% | 0.7% | 0.4% | 50799146 |
| ffi/memcpy | 20.314 | 20.276 | +0.2% | 1.6% | 0.3% | 120 |
| ffi/string | 14.934 | 18.977 | -21.3% | 0.3% | 2.8% | 335750000 |
| ffi/struct_sum | 17.008 | 17.006 | +0.0% | 0.4% | 0.4% | 1200000000000 |
| ffi/typeof | 22.379 | 22.389 | -0.0% | 0.1% | 0.1% | 54000000 |
| ffi/xof | 22.386 | 22.393 | -0.0% | 0.1% | 0.1% | 192000000 |
| fmt/char | 24.447 | 25.861 | -5.5% | 1.3% | 4.3% | 133997300 |
| fmt/int | 15.896 | 25.335 | -37.3% | 0.4% | 0.3% | 4215240 |
| fmt/str | 23.222 | 23.441 | -0.9% | 3.0% | 7.3% | 18125000 |
| io/flush | 47.099 | 47.110 | -0.0% | 0.3% | 5.6% | 7200000 |
| io/write | 48.042 | 48.062 | -0.0% | 0.9% | 4.1% | 28800000 |
| iter/ipairs | 23.512 | 23.518 | -0.0% | 0.3% | 0.3% | 12500012500000 |
| iter/next | 19.396 | 19.213 | +1.0% | 0.5% | 1.0% | 64000800000 |
| iter/pairs | 20.905 | 20.942 | -0.2% | 0.2% | 0.4% | 400002000000 |
| math/clamp | 14.305 | 28.014 | -48.9% | 0.3% | 0.1% | 604800000 |
| math/ldexp | 8.397 | 22.469 | -62.6% | 0.4% | 0.4% | 920700000 |
| math/pow | 21.653 | 22.490 | -3.7% | 0.6% | 0.9% | 104857500000 |
| math/random | 20.125 | 18.711 | +7.6% | 0.1% | 0.1% | 2001687077 |
| math/round | 29.865 | 29.872 | -0.0% | 0.1% | 0.3% | 96000008000000 |
| math/sqrt | 33.926 | 33.920 | +0.0% | 0.1% | 0.1% | 5329332000 |
| numeric/bit_mix | 23.307 | 23.305 | +0.0% | 0.1% | 0.3% | 377065184 |
| numeric/float_mix | 20.702 | 20.693 | +0.0% | 0.1% | 0.1% | 125000011250000 |
| numeric/int_sum | 18.682 | 18.678 | +0.0% | 0.1% | 0.2% | 400000020000000 |
| oop/arith | 15.693 | 15.714 | -0.1% | 0.4% | 0.6% | 16800000 |
| oop/chain | 16.794 | 16.792 | +0.0% | 0.1% | 0.3% | 60000000 |
| oop/method | 19.457 | 19.445 | +0.1% | 0.3% | 0.3% | 46080028800000 |
| pattern/gmatch | 15.655 | 22.228 | -29.6% | 5.3% | 1.1% | 1200000 |
| pattern/gsub | 13.539 | 21.636 | -37.4% | 0.7% | 1.2% | 1011850 |
| pattern/match | 10.002 | 18.542 | -46.1% | 1.2% | 0.9% | 432700 |
| raw/access | 20.365 | 20.292 | +0.4% | 0.5% | 0.6% | 156000000 |
| raw/equal | 19.502 | 19.455 | +0.2% | 1.2% | 2.7% | 1500000 |
| refl/debug_getmetatable | 25.143 | 24.823 | +1.3% | 0.8% | 0.9% | 21000000 |
| refl/getfenv | 37.332 | 37.311 | +0.1% | 0.1% | 0.1% | 10000110000000 |
| refl/getmetatable | 28.794 | 26.542 | +8.5% | 8.5% | 8.8% | 70000000 |
| refl/setmetatable | 22.399 | 22.394 | +0.0% | 0.2% | 0.1% | 72000042000000 |
| refl/type | 35.964 | 36.961 | -2.7% | 0.3% | 0.9% | 12000000 |
| strfast/byte | 28.166 | 29.115 | -3.3% | 0.3% | 0.2% | 2970000000 |
| strfast/byte_neg | 26.325 | 27.229 | -3.3% | 0.4% | 0.1% | 2376000000 |
| strfast/bytes | 22.544 | 23.484 | -4.0% | 0.4% | 0.1% | 2375992872 |
| strfast/char | 29.245 | 29.637 | -1.3% | 1.6% | 0.5% | 253499944 |
| strfast/rep | 1.121 | 36.252 | -96.9% | 0.5% | 7.1% | 20400000 |
| strfast/rep_sep | 0.772 | 19.493 | -96.0% | 1.9% | 1.0% | 12250000 |
| strfast/sub | 30.751 | 37.380 | -17.7% | 1.1% | 2.0% | 311999980 |
| string/concat | 23.667 | 26.204 | -9.7% | 1.2% | 2.0% | 4735200 |
| string/find | 21.871 | 22.124 | -1.1% | 0.4% | 0.3% | 12000000 |
| string/format | 13.109 | 24.171 | -45.8% | 1.7% | 0.9% | 3866680 |
| strops/lower | 26.448 | 26.219 | +0.9% | 5.5% | 0.5% | 275400000 |
| strops/reverse | 26.712 | 24.731 | +8.0% | 1.0% | 0.3% | 232800000 |
| strops/upper | 26.467 | 25.767 | +2.7% | 0.5% | 0.3% | 198600000 |
| table/alloc_sum | 37.331 | 37.336 | -0.0% | 0.1% | 0.1% | 2000040000000 |
| table/array_sum | 28.323 | 28.405 | -0.3% | 1.6% | 0.4% | 200010000000 |
| table/concat_bounds | 18.641 | 37.515 | -50.3% | 0.8% | 0.4% | 8710800 |
| table/concat_num | 17.347 | 42.653 | -59.3% | 2.0% | 0.7% | 8933580 |
| table/concat_sepnum | 18.182 | 37.575 | -51.6% | 2.8% | 2.4% | 8711440 |
| table/hash_sum | 42.467 | 43.505 | -2.4% | 1.5% | 1.7% | 800400000 |
| table/insert_remove | 6.964 | 27.711 | -74.9% | 1.3% | 1.4% | 360018000200000 |
| table/new | 18.665 | 18.663 | +0.0% | 0.1% | 0.1% | 200000010000000 |
| table/new_var | 0.557 | 26.666 | -97.9% | 1.4% | 1.9% | 180000300000 |
| table/reuse | 23.744 | 23.779 | -0.1% | 0.2% | 0.9% | 14403600000 |
| unpack/spread | 22.429 | 22.406 | +0.1% | 0.3% | 0.1% | 1500057000000 |
| unpack/window | 23.504 | 23.500 | +0.0% | 0.2% | 0.1% | 2941096200000 |

### Discovery profiling notes

Perf hardware events are blocked on this host (`perf_event_paranoid=4`), so
`sudo perf record -e cpu-clock` was used on an unstripped `CFLAGS="-g"` build:
the remaining C time is concentrated in `lj_str_new` (17.5% of the macro
workload, 11.5% of the full suite; the hot instructions are the random
intern-bucket load and `sx->hash` chain compare), the pattern call path
(`str_find_aux` 5.0% + `bclass_find_start` 4.0% + `match` 1.8% on the macro;
`ppfx_load`/`bclass_slot` still rescan/validate cache slots on every call),
GC sweep/propagation (`gc_onestep` + `gc_sweep` +
`propagatemark`/inlined table traversal ~13% macro, ~4% suite),
`lj_alloc_free` 4.6% macro, and `lj_buf_puttab` 1.5% macro / 2.3% suite.
The macro `-jv` run also still shows repeated `NYI: bytecode FNEW` aborts
from the closure with captured upvalues in `esc()` (phase 53 covered only
upvalue-free closures). Those five spots are the new queued tasks in
`TASKS.md`.

## Phase 63: dense-array `table.concat` fast path in `lj_buf_puttab()` (2026-12-16)

`lj_buf_puttab()` used to call `lj_tab_getint()` and `lj_buf_more()` for every
element, storing `sb->w` back on every iteration and copying the separator
through a generic `lj_buf_wmem()` even when it is one byte. The new loop keeps
the write cursor `w` and end cursor `send = sb->e` in locals for the whole
window, walks contiguous array slots directly (`arrayslot(t, i)` up to
`t->asize`) and falls back to `lj_tab_getint()` at the array/hash boundary or
for out-of-range and sparse indices. String, integer and number writes each
check the exact maximum reservation (`len + seplen`,
`STRFMT_MAXBUF_INT + seplen`, `STRFMT_MAXBUF_NUM + seplen`) and only call
`lj_buf_more()` on overflow; the number path syncs `sb->w` around
`lj_strfmt_putfnum()` and refreshes `send` after a resize. The separator pointer
and length are hoisted, with a direct `*w++ = *sepp` copy for one-byte
separators. A missing or bad element still stores the failing index in
`sb->w` and returns NULL, preserving `table.concat` error indices.

### A/B results (3 interleaved `RUNS=5` rounds, all 103 rows)

Baseline is the pre-change HEAD binary and phase 63 is the final tree, run
under `taskset -c 2` alternating build order. Each cell is the median of that
build's three report medians; spread is its own max-min percentage. All **103
checksums are identical** in all 6 reports.

| Metric | baseline | phase 63 | delta |
| --- | ---: | ---: | ---: |
| geometric mean (phase 63 / baseline) | | | **-1.288%** |
| total of the 103 medians | 2392.950 ms | 2371.680 ms | -0.889% |
| rows faster | | 44/103 | |
| median \|delta\| | | 0.118% | |

| Benchmark | baseline (ms) | phase 63 (ms) | delta | baseline spread | phase 63 spread |
| --- | ---: | ---: | ---: | ---: | ---: |
| `string/concat` | 22.389 | 19.092 | **-14.73%** | 0.7% | 0.5% |
| `table/concat_bounds` | 18.534 | 12.181 | **-34.28%** | 2.1% | 0.6% |
| `table/concat_num` | 16.648 | 12.120 | **-27.20%** | 4.7% | 0.3% |
| `table/concat_sepnum` | 18.205 | 11.800 | **-35.18%** | 4.9% | 0.4% |

Excluding the four concat rows, the remaining 99-row geometric mean is
-0.005% (neutral), so the full-suite gain comes from the targeted path. The
noisy outliers on unrelated code are `pattern/gsub` -9.01%,
`table/insert_remove` +4.63% and `algorithms/comparator_sort` +1.10%. All four
concat rows are faster in every round; their current-vs-baseline spreads are
reported above.

### Determinism and tests

* Directed `-jv` runs of `bench/table.lua` and `bench/string.lua` both record
  32 and 8 traces with 0 aborts on baseline and final. Across the full-suite
  A/B reports, the only diagnostic differences are the known retried
  `buffer.lua` finalizer abort (baseline round 3; final rounds 1 and 3) and the
  known `strfast.lua` 13/14 side-trace jitter, which toggles on both builds;
  all 103 checksums agree in all 6 reports.
* `-jdump=i` of a dense concat loop (20,000 ints, window 2..n-1) is identical
  between baseline and final after masking ASLR addresses, including the
  `lj_buf_puttab` helper call.
* A differential script over 44 concat cases (dense/sparse, int/string/number,
  empty/long separators, negative/zero windows, holes and errors) produced
  byte-identical rows on both builds.
* New regression `test/regression/tests/test_concat_puttab.lua` (38 assertions)
  covers dense int/string/double/mixed tables, nil/empty/numeric/long
  separators, explicit and negative/zero ranges, sparse hash tables, crossing
  the array/hash boundary, hole/bad-type error indices, buffer growth, G14
  numbers, retained-buffer resets and JIT consistency; it passes under
  `./check.sh` (67 regression files).

## Upstream comparison, phase 63 refresh (2026-12-16)

Refresh run at phase 63 (`HEAD` plus dense-array `table.concat` fast path).
Pristine upstream `b82d612` (the vendored commit) was cloned and built with
plain `make`; both builds were installed at equal-length paths
(`/tmp/opencode/cxxx/luajit` and `/tmp/opencode/uxxx/luajit`, four-character
directory names) with their own `jit/` directories. `bench/run_bench.sh`
(`RUNS=5`, all 24 files, 103 benchmarks) ran five interleaved rounds per build
under `taskset -c 2`, alternating the build order each round; each cell is the
median of that build's five report medians at 3-decimal resolution, and
`spread` is the build's own max-min over the five report medians as a
percentage of its median.

The equal-length 4-character path matters on this host: an initial run at the
six-character paths `/tmp/opencode/cu_now/luajit` and
`/tmp/opencode/up_now/luajit` put `ffi/memcpy` in the known JIT-layout flip
mode (ours 32.559 vs upstream 22.890 ms, +42.2%, spreads 0.4%/0.2%). Copying
the identical final binary to `/tmp/opencode/cxxx/luajit` or `/tmp/opencode/dj1/luajit`
gives 23.465 or 23.5 ms, while upstream at `/tmp/opencode/uxxx/luajit` gives
23.445 ms (+0.1%, spreads 0.2%/0.3%); a directory-name length sweep reproduced
the 32.5 vs 23.4 ms modes on the same binary bytes. The final comparison
therefore uses the path-controlled run, and the outlier is not a code change.

### Result

- All **103 benchmarks produced the same checksum** on both builds in all 10 reports.
- Geometric mean of ours/upstream: **0.7600 (-24.00%)**.
- Median |delta|: **1.147%**; 51/103 within ±1%, 60/103 within ±2%.
- Total of the 103 medians: 2370.925 ms vs upstream 2820.406 ms (-15.94%).
- The trace counts are identical for all 24 benchmark files except `strfast.lua`,
  where our build records 14 traces vs upstream's 13 in all five rounds (the
  known side-trace mode also present on the pre-change baseline: 13/15 direct
  runs at 14 traces, versus upstream 0/15). `buffer.lua` records the same 21
  traces on both builds, with the retried finalizer-timing abort
  (`error thrown or hook called during recording`) appearing in 3 of 5 rounds
  on ours and 0 on upstream; direct 15-run reruns produce that abort on the
  pre-change baseline (7/15), the final build (11/15) and upstream (7/15), so
  it is the documented async finalizer race, not a phase-63 regression. Over
  five rounds ours records 1520 traces vs upstream 1515 (the +5 difference is
  `strfast.lua`).

The `strfast.lua` 14-vs-13 diagnosis is the known phase-53 side-trace jitter
seen on the pre-change build; every other file's trace/abort counts agree
within the run. The headline moves from the post-phase-62 discovery refresh's
0.7707 (-22.93%) to 0.7600 (-24.00%), with the four concat rows now reading
`string/concat` -22.0%, `table/concat_bounds` -67.1%, `table/concat_num` -72.7%
and `table/concat_sepnum` -68.2% versus upstream. The other large rows remain
phase 36-62 effects (`table/new_var` -97.5%, `strfast/rep` -96.2%,
`table/insert_remove` -76.4%, `ffi/copy_str` -64.9%, `math/ldexp` -64.0%,
`algorithms/comparator_sort` -60.5%, `bit/shift` -51.6%). The largest positive
rows in this refresh are `buffer/encbuf` +5.8% (26.625 vs 25.174 ms,
1.1%/1.9% spreads), `fmt/char` +3.2%, `strops/reverse` +2.1%, `strops/upper`
+1.8%, `fmt/str` +1.7%, `algorithms/matmul` +1.4% (15.2% spread on ours),
`iter/next` +1.2% (21.449 vs 21.204 ms, 0.7%/0.4%) and `strops/lower` +1.1%;
the layout canary `ffi/fill_big` is -0.5% (18.205 vs 18.297 ms, 0.9%/0.1%).
`refl/getmetatable` is -7.7% (29.554 vs 32.008 ms) with 9.8%/9.8% spreads on
both builds, and `math/random` is -11.6% (20.197 vs 22.857 ms, 1.3%/0.1%).

| Benchmark | Ours (ms) | Upstream (ms) | Delta | Ours spread | Upstream spread | Checksum |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| algorithms/comparator_sort | 8.885 | 22.508 | -60.5% | 1.1% | 2.0% | 963484782 |
| algorithms/fib | 41.169 | 41.156 | +0.0% | 0.3% | 0.2% | 25000000 |
| algorithms/matmul | 17.393 | 17.154 | +1.4% | 15.2% | 2.0% | 5212 |
| algorithms/quicksort | 19.768 | 19.780 | -0.1% | 2.3% | 0.7% | 106426113807872 |
| algorithms/search | 27.805 | 27.791 | +0.1% | 0.2% | 0.3% | 59994 |
| algorithms/sieve | 33.266 | 33.682 | -1.2% | 4.9% | 9.2% | 216816 |
| bit/hex | 15.848 | 30.173 | -47.5% | 0.7% | 0.3% | 54308910816 |
| bit/mix | 32.977 | 32.949 | +0.1% | 0.2% | 0.4% | 343364547264 |
| bit/shift | 14.278 | 29.524 | -51.6% | 1.0% | 0.1% | 126242226395 |
| bit64/mix | 31.632 | 31.631 | +0.0% | 0.1% | 0.1% | 37665272586475 |
| bit64/shift | 31.624 | 31.631 | -0.0% | 0.1% | 0.1% | 225781289535667 |
| bit64/tohex | 17.962 | 32.613 | -44.9% | 0.8% | 0.6% | 31621301 |
| buffer/codec | 18.449 | 28.845 | -36.0% | 0.7% | 7.2% | 2565920000 |
| buffer/encbuf | 26.625 | 25.174 | +5.8% | 1.1% | 1.9% | 5002000000 |
| buffer/get | 29.067 | 36.653 | -20.7% | 1.7% | 3.6% | 412000000 |
| buffer/put | 23.717 | 26.249 | -9.6% | 0.3% | 0.5% | 26178776000 |
| buffer/putf | 23.488 | 26.564 | -11.6% | 1.4% | 0.2% | 3608759000 |
| buffer/ref | 36.204 | 36.238 | -0.1% | 2.8% | 0.6% | 337941120 |
| buffer/reserve | 26.489 | 37.012 | -28.4% | 0.4% | 5.6% | 7200012000000 |
| buffer/set | 27.228 | 32.314 | -15.7% | 1.3% | 2.1% | 285525000 |
| buffer/skip | 22.704 | 22.735 | -0.1% | 0.1% | 0.7% | 31992000000 |
| call/assert | 22.767 | 22.765 | +0.0% | 0.1% | 0.1% | 6480032400000 |
| call/pcall | 18.444 | 18.452 | -0.0% | 0.1% | 0.2% | 23520016800000 |
| call/tailcall | 19.155 | 19.182 | -0.1% | 0.8% | 0.7% | 8640007200000 |
| call/vararg | 23.621 | 23.650 | -0.1% | 0.2% | 0.2% | 46080144000000 |
| call/xpcall | 25.313 | 25.300 | +0.1% | 0.1% | 0.1% | 84000000 |
| cdata/arith | 23.825 | 23.807 | +0.1% | 0.2% | 0.3% | 256467208000000 |
| cdata/divmod | 14.821 | 29.566 | -49.9% | 0.5% | 0.1% | 23497125644211 |
| cdata/tonumber | 28.120 | 28.132 | -0.0% | 0.2% | 0.1% | 38388128 |
| closure/iterator | 20.356 | 20.350 | +0.0% | 0.3% | 0.5% | 17280014400000 |
| closure/upvalue | 25.335 | 25.331 | +0.0% | 0.0% | 0.1% | 24000000 |
| conv/tonumber | 17.758 | 32.368 | -45.1% | 1.3% | 0.5% | 450001500000 |
| conv/tostring | 14.584 | 28.841 | -49.4% | 0.5% | 0.5% | 1688895 |
| conv/tostring_kinds | 11.170 | 18.352 | -39.1% | 0.2% | 0.4% | 2012223 |
| coroutine/resume | 23.940 | 24.026 | -0.4% | 3.4% | 5.1% | 80000200000 |
| coroutine/wrap | 23.526 | 23.350 | +0.8% | 1.5% | 1.2% | 320000400000 |
| ffi/alloc | 25.302 | 25.306 | -0.0% | 0.1% | 0.1% | 2400024000000 |
| ffi/cast | 21.585 | 21.597 | -0.1% | 0.1% | 0.2% | 2000980000000 |
| ffi/copy | 20.858 | 20.823 | +0.2% | 0.4% | 0.8% | 386562440 |
| ffi/copy_big | 18.534 | 18.810 | -1.5% | 0.4% | 5.7% | 49330201 |
| ffi/copy_str | 7.412 | 21.089 | -64.9% | 0.3% | 0.1% | 461363675 |
| ffi/fill | 16.588 | 21.183 | -21.7% | 0.5% | 0.3% | 571492261 |
| ffi/fill_big | 18.205 | 18.297 | -0.5% | 0.9% | 0.1% | 50799146 |
| ffi/memcpy | 23.465 | 23.445 | +0.1% | 0.2% | 0.3% | 120 |
| ffi/string | 14.796 | 19.008 | -22.2% | 0.4% | 1.3% | 335750000 |
| ffi/struct_sum | 20.207 | 20.217 | -0.0% | 0.1% | 0.1% | 1200000000000 |
| ffi/typeof | 25.314 | 25.302 | +0.0% | 0.2% | 0.1% | 54000000 |
| ffi/xof | 25.298 | 25.298 | +0.0% | 0.1% | 0.1% | 192000000 |
| fmt/char | 25.529 | 24.735 | +3.2% | 0.5% | 2.2% | 133997300 |
| fmt/int | 17.351 | 26.834 | -35.3% | 0.2% | 0.5% | 4215240 |
| fmt/str | 24.863 | 24.443 | +1.7% | 0.6% | 1.1% | 18125000 |
| io/flush | 45.605 | 45.627 | -0.0% | 0.2% | 0.2% | 7200000 |
| io/write | 48.492 | 48.480 | +0.0% | 0.4% | 1.1% | 28800000 |
| iter/ipairs | 26.522 | 26.465 | +0.2% | 0.3% | 0.1% | 12500012500000 |
| iter/next | 21.449 | 21.204 | +1.2% | 0.7% | 0.4% | 64000800000 |
| iter/pairs | 22.621 | 22.623 | -0.0% | 0.3% | 0.3% | 400002000000 |
| math/clamp | 15.689 | 31.630 | -50.4% | 0.6% | 0.1% | 604800000 |
| math/ldexp | 9.120 | 25.318 | -64.0% | 0.1% | 0.2% | 920700000 |
| math/pow | 20.831 | 20.834 | -0.0% | 0.3% | 0.4% | 104857500000 |
| math/random | 20.197 | 22.857 | -11.6% | 1.3% | 0.1% | 2001687077 |
| math/round | 34.176 | 34.170 | +0.0% | 0.3% | 0.2% | 96000008000000 |
| math/sqrt | 38.198 | 38.204 | -0.0% | 0.1% | 0.1% | 5329332000 |
| numeric/bit_mix | 26.355 | 26.369 | -0.1% | 0.1% | 0.1% | 377065184 |
| numeric/float_mix | 24.601 | 24.592 | +0.0% | 0.1% | 0.1% | 125000011250000 |
| numeric/int_sum | 21.837 | 21.817 | +0.1% | 0.5% | 0.6% | 400000020000000 |
| oop/arith | 17.756 | 17.729 | +0.2% | 0.4% | 0.2% | 16800000 |
| oop/chain | 18.980 | 18.977 | +0.0% | 0.1% | 0.1% | 60000000 |
| oop/method | 20.245 | 20.252 | -0.0% | 0.1% | 0.1% | 46080028800000 |
| pattern/gmatch | 14.693 | 19.648 | -25.2% | 0.7% | 1.6% | 1200000 |
| pattern/gsub | 12.898 | 20.210 | -36.2% | 0.8% | 0.6% | 1011850 |
| pattern/match | 10.421 | 19.424 | -46.3% | 1.1% | 0.8% | 432700 |
| raw/access | 22.758 | 22.708 | +0.2% | 0.7% | 23.7% | 156000000 |
| raw/equal | 20.659 | 20.624 | +0.2% | 0.2% | 32.4% | 1500000 |
| refl/debug_getmetatable | 27.645 | 28.127 | -1.7% | 0.7% | 1.0% | 21000000 |
| refl/getfenv | 42.166 | 42.163 | +0.0% | 0.2% | 0.0% | 10000110000000 |
| refl/getmetatable | 29.554 | 32.008 | -7.7% | 9.8% | 9.8% | 70000000 |
| refl/setmetatable | 25.300 | 25.315 | -0.1% | 0.1% | 0.2% | 72000042000000 |
| refl/type | 40.217 | 41.053 | -2.0% | 0.1% | 0.6% | 12000000 |
| strfast/byte | 31.752 | 32.795 | -3.2% | 0.3% | 0.1% | 2970000000 |
| strfast/byte_neg | 29.651 | 30.659 | -3.3% | 0.1% | 0.3% | 2376000000 |
| strfast/bytes | 25.695 | 26.755 | -4.0% | 0.5% | 0.3% | 2375992872 |
| strfast/char | 28.927 | 28.857 | +0.2% | 0.5% | 0.3% | 253499944 |
| strfast/rep | 1.335 | 35.367 | -96.2% | 0.5% | 0.7% | 20400000 |
| strfast/rep_sep | 0.857 | 19.002 | -95.5% | 9.0% | 0.3% | 12250000 |
| strfast/sub | 31.421 | 37.782 | -16.8% | 0.2% | 1.2% | 311999980 |
| string/concat | 19.320 | 24.756 | -22.0% | 2.3% | 1.2% | 4735200 |
| string/find | 20.517 | 22.485 | -8.8% | 0.2% | 2.0% | 12000000 |
| string/format | 13.777 | 26.294 | -47.6% | 2.6% | 0.9% | 3866680 |
| strops/lower | 28.667 | 28.342 | +1.1% | 0.1% | 1.4% | 275400000 |
| strops/reverse | 26.669 | 26.130 | +2.1% | 0.4% | 0.5% | 232800000 |
| strops/upper | 28.685 | 28.170 | +1.8% | 0.1% | 1.0% | 198600000 |
| table/alloc_sum | 42.160 | 42.172 | -0.0% | 0.1% | 0.0% | 2000040000000 |
| table/array_sum | 31.889 | 31.939 | -0.2% | 0.2% | 0.2% | 200010000000 |
| table/concat_bounds | 12.198 | 37.075 | -67.1% | 2.6% | 1.4% | 8710800 |
| table/concat_num | 12.083 | 44.260 | -72.7% | 1.4% | 0.6% | 8933580 |
| table/concat_sepnum | 11.780 | 37.063 | -68.2% | 0.9% | 0.4% | 8711440 |
| table/hash_sum | 41.718 | 42.459 | -1.7% | 0.7% | 1.3% | 800400000 |
| table/insert_remove | 7.426 | 31.468 | -76.4% | 1.7% | 0.8% | 360018000200000 |
| table/new | 21.088 | 21.085 | +0.0% | 0.1% | 0.1% | 200000010000000 |
| table/new_var | 0.654 | 25.826 | -97.5% | 1.2% | 2.0% | 180000300000 |
| table/reuse | 27.152 | 27.104 | +0.2% | 0.2% | 0.1% | 14403600000 |
| unpack/spread | 25.331 | 25.317 | +0.1% | 0.3% | 0.1% | 1500057000000 |
| unpack/window | 26.568 | 26.581 | -0.0% | 0.1% | 0.1% | 2941096200000 |

## Phase 64: prefetched GC sweep linked lists (2026-12-16)

The queued GC sweep/traverse item had already landed its first part in
`eee917f` (inline table/string marking in `gc_mark_fast()`, the hoisted
strong-table branch in `gc_traverse_tab()`, preloaded next links in
`gc_sweep()`/`gc_sweepstr()`, and `test_gc_traverse_sweep.lua`). This
iteration adds a portable software prefetch for the next `GCobj` in both sweep
loops: after handling the current object or recycling its string, `gc_sweep()`
and `gc_sweepstr()` issue `GC_PREFETCH(next)` (`__builtin_prefetch(next, 0, 1)`
on GCC/Clang, a no-op elsewhere). The prefetch sits at the end of the loop body
so the current object's checks/free/recycle work overlaps the fetch; an earlier
placement at the top of the loop was slower, and locality 1 (`prefetcht2`) beat
locality 0/2/3 across the GC workload set. Prefetching child objects in
`gc_traverse_tab()`'s array/hash loops was also tried and rejected: it
regressed large-hash traversal by 12-15%, large-array by 4-11% and weak-table
sweeps by ~22% in isolated GC-only runs, so the existing strong-table split is
kept without child-object prefetches.

A new `test/regression/tests/test_gc_sweep_prefetch.lua` (63 assertions) pairs
with the change. It builds alternating live/dead tables, closures and unique
strings, runs full and incremental sweeps over five churn rounds, checks weak
values, dropped coroutine open-upvalue chains, userdata finalizers, memory
boundedness and interpreter/JIT parity. It passes on both the pre-change
baseline and the final build.

### A/B results (GC-focused workloads and full suite)

Baseline is pre-change HEAD `e15f1cc`; final is the tree with the sweep
prefetch. Both binaries were installed at equal-length 27-byte paths
(`/tmp/opencode/base00/luajit` and `/tmp/opencode/cand00/luajit`) with their
own `jit/` directories. For the focused GC set, nine fresh-process pairs per
workload were run interleaved under `taskset -c 2` with alternating build
order; each cell is the median of 9 runs. All rows produced their deterministic
outputs.

| GC workload | baseline (s) | phase 64 (s) | delta |
| --- | ---: | ---: | ---: |
| small live/dead tables (`gc_iso small`) | 0.613067 | 0.566514 | **-7.59%** |
| large-array traversal (`gc_iso large_arr`) | 0.144973 | 0.141589 | **-2.33%** |
| large-hash traversal (`gc_iso large_hash`) | 0.018187 | 0.018256 | +0.38% |
| garbage sweep (`gc_iso sweep`) | 0.061942 | 0.058251 | **-5.96%** |
| live graph collect (`gc_bench2 live`) | 1.452496 | 1.370511 | **-5.64%** |
| dropped graph collect (`gc_bench2 drop`) | 0.083023 | 0.078258 | **-5.74%** |
| weak-value collect (`gc_bench2 weak`) | 1.492631 | 1.383953 | **-7.28%** |
| interned-string churn (`gc_str str`) | 0.171091 | 0.157251 | **-8.09%** |
| mixed string/table churn (`gc_str tab`) | 0.365306 | 0.334712 | **-8.37%** |
| **geometric mean of the 9 rows** | | | **-5.67%** (8/9 faster) |

For the full 103-benchmark suite, three interleaved `RUNS=5` rounds per build
under `taskset -c 2` move the geometric mean by **-0.068%** and totals
1845.189 -> 1842.713 ms (**-0.134%**), with 53/103 rows faster, 93/103 within
±1%, 101/103 within ±2%, and all 103 checksums identical in all six reports.
The two >2% outliers are unrelated to the GC path (`refl/getmetatable` -8.76%
and the 0.66 ms `strfast/rep_sep` +6.93%); the suite is neutral as expected
for a sweep-only change. Per-file `-jv` trace counts match in rounds 2 and 3
and in round 1 differ only by the known `strfast.lua` side-trace jitter (13 vs
14, also seen on the baseline); neither build aborts a recording in any round.

### Determinism and regression checks

* Allocator/memory check (`gc_alloc_check.lua`: 8 churn rounds, weak table,
  full collects) prints identical output on baseline and final:
  `6232629 101.921 118.913 true` (checksum, GC KB after churn, GC KB after
  temporary weak-table churn, weak entry cleared).
* Directed `-jv` runs of `bench/table.lua` and `bench/string.lua` record the
  same 32 and 8 traces with 0 aborts on both builds; the GC allocator script
  records 7 traces and 0 aborts on both.
* Normalized `-jdump=i` output on the GC allocator script is byte-identical
  (395 lines) after masking addresses.
* `test_gc_sweep_prefetch.lua` passes with 63 assertions on baseline and final.

## Upstream comparison, phase 64 refresh (2026-12-16)

Refresh run at current HEAD (`e15f1cc` plus the phase-64 sweep prefetch).
Pristine upstream `b82d612` was cloned fresh and built with plain `make`; both
builds were installed with their own `jit/` directories at equal-length
27-byte paths (`/tmp/opencode/cu_now/luajit` and `/tmp/opencode/up_now/luajit`).
`bench/run_bench.sh` (`RUNS=5`, all 24 files, 103 benchmarks) ran five
interleaved rounds per build under `taskset -c 2`, alternating build order
each round; each cell is the median of that build's five report medians at
3-decimal resolution, and `spread` is the build's own max-min over the five
medians as a percentage of its median.

A companion five-round run at equal four-character paths
(`/tmp/opencode/cxxx/luajit` and `/tmp/opencode/uxxx/luajit`, 25 bytes) put the
layout canary `ffi/memcpy` in the known JIT-layout flip mode on our build
(25.297 vs 18.185 ms, +39.1%, spreads 1.4%/0.2%); the six-character-path run
below is in fast mode on both builds (`ffi/memcpy` +1.5%, 18.171 vs 17.899 ms,
spreads 0.3%/0.3%), so it is the path-controlled comparison reported here.

### Result

- All **103 benchmarks produced the same checksum** on both builds in all 10 reports.
- Geometric mean of ours/upstream: **0.7603 (-23.97%)**.
- Median |delta|: **0.782%**; 53/103 within ±1%, 62/103 within ±2%.
- Total of the 103 medians: 1844.333 ms vs upstream 2189.652 ms (-15.77%).
- `-jv` trace counts are identical for all 24 benchmark files except `strfast.lua`,
  which records 14 traces on our build vs upstream's 13 in all five rounds (the
  known side-trace jitter also present on the pre-change baseline). Neither
  build recorded an abort in any round. Over five rounds ours records 1520
  traces vs upstream 1515 (the +5 difference is `strfast.lua`).

The headline is essentially unchanged from the phase-63 refresh's 0.7600
(-24.00%) and phase-64's own full-suite A/B is neutral (-0.068% geometric
mean, -0.134% totals), so the 0.0003 shift is refresh-to-refresh layout drift.
The large cumulative gaps remain phase 36-63 effects: `table/new_var` -97.5%,
`strfast/rep` -96.2%, `strfast/rep_sep` -95.1%, `table/insert_remove` -75.7%,
`table/concat_num` -72.7%, `table/concat_sepnum` -68.3%,
`table/concat_bounds` -66.8%, `ffi/copy_str` -64.9%, `math/ldexp` -63.9%,
`pattern/match` -63.6%, `algorithms/comparator_sort` -60.3% and `bit/shift`
-51.5%. `iter/next` now reads +0.7% (16.658 vs 16.540 ms, 0.6%/0.9% spreads)
rather than the old 15.9% regression, and `buffer/putf` reads -13.0% (18.003
vs 20.693 ms, 0.7%/0.2% spreads). The largest positive rows this refresh are
`strfast/char` +3.3%, `buffer/encbuf` +2.9%, `fmt/char` +1.7%, `ffi/fill_big`
+1.7%, `algorithms/sieve` +1.6%, `table/hash_sum` +1.5% and `ffi/memcpy`
+1.5%; `table/new` is +0.0%, `table/array_sum` -0.1% and `unpack/window`
-0.0%. Some rows have wide spreads (`strfast/rep_sep` ours 8.2%,
`buffer/encbuf` 3.9%/5.1%, `algorithms/sieve` 3.3%/7.1%), so treat individual
deltas as noisy.

| Benchmark | Ours (ms) | Upstream (ms) | Delta | Ours spread | Upstream spread | Checksum |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| algorithms/comparator_sort | 6.975 | 17.590 | -60.3% | 1.8% | 3.9% | 963484782 |
| algorithms/fib | 31.901 | 31.932 | -0.1% | 0.4% | 0.4% | 25000000 |
| algorithms/matmul | 13.317 | 13.360 | -0.3% | 0.9% | 5.0% | 5212 |
| algorithms/quicksort | 15.392 | 15.374 | +0.1% | 0.6% | 1.2% | 106426113807872 |
| algorithms/search | 21.558 | 21.575 | -0.1% | 0.3% | 0.2% | 59994 |
| algorithms/sieve | 29.256 | 28.799 | +1.6% | 3.3% | 7.1% | 216816 |
| bit/hex | 12.275 | 23.439 | -47.6% | 0.2% | 0.7% | 54308910816 |
| bit/mix | 25.779 | 25.763 | +0.1% | 0.3% | 0.2% | 343364547264 |
| bit/shift | 11.109 | 22.903 | -51.5% | 0.7% | 0.0% | 126242226395 |
| bit64/mix | 24.533 | 24.536 | -0.0% | 0.1% | 0.1% | 37665272586475 |
| bit64/shift | 24.754 | 24.785 | -0.1% | 0.6% | 0.7% | 225781289535667 |
| bit64/tohex | 14.024 | 25.341 | -44.7% | 1.5% | 0.6% | 31621301 |
| buffer/codec | 13.660 | 22.288 | -38.7% | 1.7% | 0.7% | 2565920000 |
| buffer/encbuf | 20.853 | 20.260 | +2.9% | 3.9% | 5.1% | 5002000000 |
| buffer/get | 21.521 | 26.540 | -18.9% | 0.4% | 0.6% | 412000000 |
| buffer/put | 18.379 | 20.351 | -9.7% | 0.3% | 0.2% | 26178776000 |
| buffer/putf | 18.003 | 20.693 | -13.0% | 0.7% | 0.2% | 3608759000 |
| buffer/ref | 28.266 | 28.196 | +0.2% | 1.2% | 1.7% | 337941120 |
| buffer/reserve | 20.643 | 28.825 | -28.4% | 0.3% | 5.5% | 7200012000000 |
| buffer/set | 20.130 | 24.608 | -18.2% | 0.4% | 2.1% | 285525000 |
| buffer/skip | 17.613 | 17.657 | -0.2% | 0.2% | 0.5% | 31992000000 |
| call/assert | 17.660 | 17.661 | -0.0% | 0.2% | 0.1% | 6480032400000 |
| call/pcall | 14.280 | 14.265 | +0.1% | 1.2% | 0.6% | 23520016800000 |
| call/tailcall | 14.875 | 14.868 | +0.0% | 1.0% | 0.5% | 8640007200000 |
| call/vararg | 18.332 | 18.348 | -0.1% | 0.5% | 0.3% | 46080144000000 |
| call/xpcall | 20.174 | 20.173 | +0.0% | 0.0% | 0.2% | 84000000 |
| cdata/arith | 18.402 | 18.486 | -0.5% | 0.1% | 0.3% | 256467208000000 |
| cdata/divmod | 11.474 | 22.933 | -50.0% | 0.3% | 0.1% | 23497125644211 |
| cdata/tonumber | 21.821 | 21.822 | -0.0% | 0.1% | 0.1% | 38388128 |
| closure/iterator | 15.867 | 15.857 | +0.1% | 0.4% | 0.8% | 17280014400000 |
| closure/upvalue | 19.675 | 19.668 | +0.0% | 0.2% | 0.1% | 24000000 |
| conv/tonumber | 13.603 | 25.169 | -46.0% | 0.5% | 0.8% | 450001500000 |
| conv/tostring | 11.166 | 22.457 | -50.3% | 0.3% | 2.1% | 1688895 |
| conv/tostring_kinds | 8.725 | 14.239 | -38.7% | 0.6% | 0.4% | 2012223 |
| coroutine/resume | 18.411 | 18.404 | +0.0% | 5.6% | 65.2% | 80000200000 |
| coroutine/wrap | 18.151 | 18.294 | -0.8% | 1.7% | 6.3% | 320000400000 |
| ffi/alloc | 19.629 | 19.630 | -0.0% | 0.1% | 0.0% | 2400024000000 |
| ffi/cast | 16.796 | 16.797 | -0.0% | 0.3% | 0.2% | 2000980000000 |
| ffi/copy | 16.121 | 16.149 | -0.2% | 0.5% | 0.7% | 386562440 |
| ffi/copy_big | 15.478 | 15.599 | -0.8% | 1.2% | 0.5% | 49330201 |
| ffi/copy_str | 5.747 | 16.367 | -64.9% | 0.6% | 0.1% | 461363675 |
| ffi/fill | 12.811 | 16.460 | -22.2% | 0.1% | 0.3% | 571492261 |
| ffi/fill_big | 15.554 | 15.300 | +1.7% | 2.6% | 1.9% | 50799146 |
| ffi/memcpy | 18.171 | 17.899 | +1.5% | 0.3% | 0.3% | 120 |
| ffi/string | 10.968 | 13.767 | -20.3% | 0.5% | 1.2% | 335750000 |
| ffi/struct_sum | 15.794 | 15.833 | -0.2% | 0.5% | 0.4% | 1200000000000 |
| ffi/typeof | 19.627 | 19.634 | -0.0% | 0.0% | 0.2% | 54000000 |
| ffi/xof | 19.626 | 19.624 | +0.0% | 0.1% | 0.1% | 192000000 |
| fmt/char | 20.212 | 19.869 | +1.7% | 0.6% | 1.4% | 133997300 |
| fmt/int | 13.373 | 20.854 | -35.9% | 1.1% | 0.2% | 4215240 |
| fmt/str | 18.503 | 18.860 | -1.9% | 2.9% | 0.5% | 18125000 |
| io/flush | 35.380 | 35.389 | -0.0% | 0.4% | 0.3% | 7200000 |
| io/write | 38.545 | 38.537 | +0.0% | 1.1% | 0.3% | 28800000 |
| iter/ipairs | 20.524 | 20.535 | -0.1% | 3.0% | 0.2% | 12500012500000 |
| iter/next | 16.658 | 16.540 | +0.7% | 0.6% | 0.9% | 64000800000 |
| iter/pairs | 17.555 | 17.612 | -0.3% | 0.2% | 0.2% | 400002000000 |
| math/clamp | 12.143 | 24.534 | -50.5% | 0.2% | 0.1% | 604800000 |
| math/ldexp | 7.076 | 19.628 | -63.9% | 0.1% | 0.1% | 920700000 |
| math/pow | 16.509 | 16.835 | -1.9% | 0.6% | 0.5% | 104857500000 |
| math/random | 15.724 | 15.805 | -0.5% | 1.5% | 0.4% | 2001687077 |
| math/round | 26.442 | 26.454 | -0.0% | 0.1% | 0.1% | 96000008000000 |
| math/sqrt | 29.640 | 29.646 | -0.0% | 0.1% | 0.1% | 5329332000 |
| numeric/bit_mix | 20.442 | 20.453 | -0.1% | 0.1% | 0.1% | 377065184 |
| numeric/float_mix | 19.085 | 19.083 | +0.0% | 0.0% | 0.0% | 125000011250000 |
| numeric/int_sum | 16.954 | 16.925 | +0.2% | 1.8% | 1.0% | 400000020000000 |
| oop/arith | 13.746 | 13.752 | -0.0% | 0.2% | 0.1% | 16800000 |
| oop/chain | 14.721 | 14.722 | -0.0% | 0.1% | 0.1% | 60000000 |
| oop/method | 15.731 | 15.717 | +0.1% | 0.1% | 0.1% | 46080028800000 |
| pattern/gmatch | 12.330 | 14.941 | -17.5% | 0.6% | 1.9% | 1200000 |
| pattern/gsub | 10.535 | 15.471 | -31.9% | 1.6% | 1.8% | 1011850 |
| pattern/match | 5.519 | 15.142 | -63.6% | 3.5% | 0.6% | 432700 |
| raw/access | 17.702 | 17.698 | +0.0% | 0.3% | 0.5% | 156000000 |
| raw/equal | 16.219 | 16.224 | -0.0% | 1.3% | 0.9% | 1500000 |
| refl/debug_getmetatable | 21.480 | 21.486 | -0.0% | 0.8% | 0.4% | 21000000 |
| refl/getfenv | 32.886 | 32.885 | +0.0% | 0.1% | 0.1% | 10000110000000 |
| refl/getmetatable | 22.608 | 24.760 | -8.7% | 10.9% | 8.7% | 70000000 |
| refl/setmetatable | 19.626 | 19.633 | -0.0% | 0.2% | 0.1% | 72000042000000 |
| refl/type | 31.196 | 31.881 | -2.1% | 0.5% | 0.2% | 12000000 |
| strfast/byte | 24.679 | 25.425 | -2.9% | 0.2% | 0.1% | 2970000000 |
| strfast/byte_neg | 23.029 | 23.797 | -3.2% | 0.3% | 0.1% | 2376000000 |
| strfast/bytes | 19.944 | 20.740 | -3.8% | 0.2% | 0.4% | 2375992872 |
| strfast/char | 22.889 | 22.153 | +3.3% | 0.7% | 0.4% | 253499944 |
| strfast/rep | 1.037 | 27.112 | -96.2% | 1.2% | 0.4% | 20400000 |
| strfast/rep_sep | 0.723 | 14.671 | -95.1% | 8.2% | 0.5% | 12250000 |
| strfast/sub | 23.739 | 28.001 | -15.2% | 1.9% | 1.0% | 311999980 |
| string/concat | 15.843 | 19.389 | -18.3% | 1.0% | 0.8% | 4735200 |
| string/find | 14.802 | 15.366 | -3.7% | 1.1% | 3.5% | 12000000 |
| string/format | 10.770 | 20.384 | -47.2% | 2.6% | 1.3% | 3866680 |
| strops/lower | 21.897 | 22.087 | -0.9% | 0.2% | 0.3% | 275400000 |
| strops/reverse | 21.339 | 21.124 | +1.0% | 0.6% | 1.1% | 232800000 |
| strops/upper | 22.398 | 22.100 | +1.3% | 2.8% | 0.7% | 198600000 |
| table/alloc_sum | 32.718 | 32.721 | -0.0% | 0.1% | 0.1% | 2000040000000 |
| table/array_sum | 24.792 | 24.814 | -0.1% | 0.3% | 0.2% | 200010000000 |
| table/concat_bounds | 9.552 | 28.736 | -66.8% | 3.5% | 3.0% | 8710800 |
| table/concat_num | 9.405 | 34.492 | -72.7% | 1.8% | 0.5% | 8933580 |
| table/concat_sepnum | 9.142 | 28.804 | -68.3% | 1.1% | 0.8% | 8711440 |
| table/hash_sum | 33.521 | 33.014 | +1.5% | 0.8% | 1.2% | 800400000 |
| table/insert_remove | 5.944 | 24.497 | -75.7% | 1.6% | 0.9% | 360018000200000 |
| table/new | 16.365 | 16.357 | +0.0% | 0.1% | 0.1% | 200000010000000 |
| table/new_var | 0.508 | 20.149 | -97.5% | 2.0% | 3.2% | 180000300000 |
| table/reuse | 21.095 | 21.068 | +0.1% | 0.3% | 0.2% | 14403600000 |
| unpack/spread | 19.648 | 19.647 | +0.0% | 0.2% | 0.6% | 1500057000000 |
| unpack/window | 20.611 | 20.615 | -0.0% | 0.2% | 0.1% | 2941096200000 |

## Phase 65: pattern call-setup caching and gsub replacement setup hoist (2026-12-16)

The first part of this phase (pattern call-setup/slot caching) was already
present at HEAD in the unlogged checkpoint commit `818f6a5`: `PPfxSlot` is now
hash-indexed by the pattern `GCstr` object, the string sweep clears the prefix
cache before recycling pattern strings, and each slot carries the resolved
`PClassSlot *` plus its install tag so `pattern_find_start()` can seed
`MatchState.pc_memo` without re-probing `bclass_slot()` and comparing pattern
bytes on every `find`/`match`/`gmatch`/`gsub` call. The pattern benchmark
already records 14 traces and 0 aborts on this tree.

This iteration adds the remaining hot-path cost in `string.gsub`: the
replacement value at stack slot 3 is invariant across the match loop for
string/number replacements, yet `add_value()` called `lua_type(L, 3)` per
match and `add_s()` called `lua_tolstring(L, 3, &l)` per match. A
`GSubRepl { const char *s; size_t l; }` is now resolved once in
`lj_cf_string_gsub()` before `luaL_buffinit()` and passed by value through
`add_value()`/`add_s()`; table/function replacements still switch on
`lua_type(L, 3)` per match. In the pre-change `pattern/gsub` profile,
`lua_tolstring` (3.03%) and `lua_type` (2.95%) were visible callees; both
disappear from the post-change profile.

Measurements, same-runner pinned (`taskset -c 2`) interleaved A/B against
clean HEAD (`4fcb462`) built at equal-length paths
(`/tmp/opencode/base00/src/luajit` vs `/tmp/opencode/cand00/src/luajit`):

| Workload | Base (ms) | Candidate (ms) | Delta |
| --- | ---: | ---: | ---: |
| `pattern/gsub` (5 rounds, `pattern.lua`, RUNS=9) | 13.168 | 12.005 | -8.83% |
| `pattern/gmatch` (same) | 14.299 | 14.395 | +0.67% |
| `pattern/match` (same) | 7.791 | 7.951 | +2.05% |

The `pattern/gsub` win is consistent across all five rounds (paired median
-8.98%, range -9.24% to -6.51%), and all checksums are identical. The
`pattern/match` and `pattern/gmatch` shifts are code-layout side effects: the
matcher source was not touched, `lib_string.o` shrinks 32 bytes, and the two
rows move in both directions across rounds. Three interleaved `RUNS=5`
full-suite rounds against the same baseline give -0.114% geometric mean
(0.99886), -0.138% totals (2191.191 -> 2188.160 ms), 48/103 rows faster,
93/103 within ±1% and 99/103 within ±2%; the full-suite medians show
`pattern/gsub` 13.147 -> 12.090 ms (-8.04%), `pattern/gmatch` +0.74% and
`pattern/match` +2.20%. Individual full-suite round geomeans were +0.007%,
-0.280% and +0.739% (round 3 had unrelated `algorithms/sieve`/`fib`/`quicksort`
outliers), so the suite contribution is within host noise while the targeted
gsub row is faster in every paired round. Alternative shapes were rejected:
adding a `%`-presence check in `GSubRepl` to call `luaL_addlstring()` for plain
templates cost ~2.5% on `pattern/gsub` and ~4% on `pattern/gmatch`, and an
inline `bclass_max_expand()` experiment pushed `pattern/gmatch` to ~+7%.

Deterministic checks: `-jv bench/pattern.lua` prints identical 14 traces and
0 aborts on both builds; `-jdump=i` of a gsub probe is identical after masking
ASLR addresses (123 lines); a 6123-line differential matrix of
subjects/patterns/replacements (captures, `%0`, `%%`, trailing `%`, NULs,
numbers, tables/functions, limits and errors) is byte-identical on both
builds. The new regression test `test_pattern_gsub_setup.lua` (46 assertions)
covers all of these paths plus JIT/interpreter consistency and tracing, and
passes on both the candidate and the pre-change HEAD build.

## Upstream comparison, phase 65 refresh (2026-12-16)

Refresh run at current HEAD (`4fcb462` plus the phase-65 gsub replacement
hoist). Pristine upstream `b82d612` was cloned fresh and built with plain
`make`; both builds were installed with their own `jit/` directories at
equal-length 27-byte paths (`/tmp/opencode/cu_now/luajit` and
`/tmp/opencode/up_now/luajit`). `bench/run_bench.sh` (`RUNS=5`, all 24 files,
103 benchmarks) ran five interleaved rounds per build under `taskset -c 2`,
alternating build order each round; each cell is the median of that build's
five report medians at 3-decimal resolution, and `spread` is the build's own
max-min over the five medians as a percentage of its median.

This refresh ran about 19% slower in absolute wall time than the phase-64
refresh on both builds (totals 2190 vs 2614 ms here, versus 1844 vs 2190 ms
then), so absolute milliseconds should not be compared across the two
refreshes; the relative columns are what matter. The layout canary
`ffi/memcpy` remains in fast mode on both builds (+1.6%, 20.568 vs 20.248 ms,
spreads 0.4%/0.2%).

### Result

- All **103 benchmarks produced the same checksum** on both builds in all 10 reports.
- Geometric mean of ours/upstream: **0.7574 (-24.26%)**.
- Median |delta|: **1.184%**; 50/103 within ±1%, 56/103 within ±2%.
- Total of the 103 medians: 2190.012 ms vs upstream 2614.426 ms (-16.23%).
- `-jv` trace counts are identical for all 24 benchmark files in round 3; in
  the other rounds the only differences are `strfast.lua` (ours 14 vs upstream
  13 in 4/5 rounds) and `algorithms.lua` (round 1: 70 vs 71). Ours recorded no
  abort in any round; upstream recorded one `buffer.lua` abort in each of
  rounds 2 and 3 (`error thrown or hook called during recording`). Over five
  rounds ours records 1519 traces vs upstream 1514.

The headline shifted from the phase-64 refresh's 0.7603 (-23.97%) to 0.7574
(-24.26%), but the phase-65 incremental full-suite A/B is only -0.114%
geometric mean / -0.138% totals, so the rest is refresh-to-refresh and
host-throughput drift (individual rows move much more between refreshes than
the headline does). The large cumulative gaps are the same phase 36-65
effects: `table/new_var` -97.9%, `strfast/rep` -96.9%, `strfast/rep_sep`
-96.0%, `table/insert_remove` -73.6%, `table/concat_num` -72.1%,
`table/concat_sepnum` -68.5%, `table/concat_bounds` -67.5%,
`ffi/copy_str` -62.9%, `math/ldexp` -62.6%, `algorithms/comparator_sort`
-60.0%, `pattern/match` -57.9%, `bit/shift` -52.1% and `bit/hex` -45.9%.
`pattern/gsub` reads -44.4% (12.061 vs 21.710 ms) and `pattern/gmatch` -35.3%
(14.428 vs 22.298 ms). `iter/next` reads +1.0% (19.471 vs 19.276 ms) and
`buffer/putf` -11.0% (23.973 vs 26.925 ms). The largest positive rows this
refresh are `table/hash_sum` +8.7%, `strops/reverse` +8.6%, `buffer/encbuf`
+4.6%, `strops/upper` +4.5%, `coroutine/resume` +3.7% and `algorithms/matmul`
+3.4%. Several rows have very wide spreads (`iter/ipairs` ours 56.2%,
`iter/pairs` 54.6%/0.8%, `iter/next` 26.1%, `refl/getmetatable` 10.3%/8.2%,
`coroutine/resume` 5.7%/0.2%, `algorithms/sieve` 5.4%/7.8%), so treat
individual deltas as noisy.

| Benchmark | Ours (ms) | Upstream (ms) | Delta | Ours spread | Upstream spread | Checksum |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| algorithms/comparator_sort | 8.619 | 21.569 | -60.0% | 1.8% | 0.5% | 963484782 |
| algorithms/fib | 40.256 | 40.231 | +0.1% | 0.3% | 0.1% | 25000000 |
| algorithms/matmul | 17.486 | 16.904 | +3.4% | 2.1% | 2.7% | 5212 |
| algorithms/quicksort | 17.344 | 17.340 | +0.0% | 0.4% | 0.5% | 106426113807872 |
| algorithms/search | 25.554 | 25.555 | -0.0% | 0.1% | 0.3% | 59994 |
| algorithms/sieve | 33.896 | 34.489 | -1.7% | 5.4% | 7.8% | 216816 |
| bit/hex | 14.750 | 27.267 | -45.9% | 5.0% | 1.2% | 54308910816 |
| bit/mix | 28.236 | 28.254 | -0.1% | 0.3% | 0.3% | 343364547264 |
| bit/shift | 12.530 | 26.135 | -52.1% | 2.3% | 0.2% | 126242226395 |
| bit64/mix | 28.003 | 28.009 | -0.0% | 0.4% | 0.1% | 37665272586475 |
| bit64/shift | 27.995 | 27.999 | -0.0% | 0.1% | 0.2% | 225781289535667 |
| bit64/tohex | 16.806 | 29.523 | -43.1% | 1.4% | 0.5% | 31621301 |
| buffer/codec | 16.875 | 26.836 | -37.1% | 0.6% | 1.6% | 2565920000 |
| buffer/encbuf | 24.214 | 23.139 | +4.6% | 0.8% | 0.7% | 5002000000 |
| buffer/get | 27.770 | 36.303 | -23.5% | 0.5% | 1.2% | 412000000 |
| buffer/put | 23.763 | 24.920 | -4.6% | 0.1% | 0.8% | 26178776000 |
| buffer/putf | 23.973 | 26.925 | -11.0% | 0.9% | 1.2% | 3608759000 |
| buffer/ref | 32.425 | 32.397 | +0.1% | 1.1% | 0.4% | 337941120 |
| buffer/reserve | 23.613 | 32.926 | -28.3% | 0.5% | 0.4% | 7200012000000 |
| buffer/set | 25.263 | 31.394 | -19.5% | 0.2% | 1.8% | 285525000 |
| buffer/skip | 20.103 | 20.130 | -0.1% | 0.1% | 0.4% | 31992000000 |
| call/assert | 20.160 | 20.153 | +0.0% | 0.1% | 0.1% | 6480032400000 |
| call/pcall | 15.990 | 15.989 | +0.0% | 0.2% | 0.3% | 23520016800000 |
| call/tailcall | 15.795 | 15.781 | +0.1% | 0.4% | 0.1% | 8640007200000 |
| call/vararg | 20.930 | 20.926 | +0.0% | 0.3% | 0.3% | 46080144000000 |
| call/xpcall | 22.704 | 22.700 | +0.0% | 0.3% | 0.4% | 84000000 |
| cdata/arith | 20.713 | 20.794 | -0.4% | 0.3% | 0.3% | 256467208000000 |
| cdata/divmod | 14.990 | 26.175 | -42.7% | 0.3% | 0.1% | 23497125644211 |
| cdata/tonumber | 24.883 | 24.881 | +0.0% | 0.1% | 0.1% | 38388128 |
| closure/iterator | 18.313 | 18.377 | -0.3% | 1.6% | 3.1% | 17280014400000 |
| closure/upvalue | 22.427 | 22.439 | -0.1% | 0.1% | 0.3% | 24000000 |
| conv/tonumber | 16.902 | 30.138 | -43.9% | 3.1% | 0.2% | 450001500000 |
| conv/tostring | 13.006 | 26.108 | -50.2% | 3.0% | 0.4% | 1688895 |
| conv/tostring_kinds | 10.632 | 16.604 | -36.0% | 2.3% | 0.4% | 2012223 |
| coroutine/resume | 22.531 | 21.734 | +3.7% | 5.7% | 1.3% | 80000200000 |
| coroutine/wrap | 22.687 | 22.679 | +0.0% | 1.9% | 0.8% | 320000400000 |
| ffi/alloc | 22.400 | 22.385 | +0.1% | 0.1% | 0.0% | 2400024000000 |
| ffi/cast | 19.161 | 19.147 | +0.1% | 0.2% | 0.2% | 2000980000000 |
| ffi/copy | 18.698 | 18.674 | +0.1% | 0.4% | 0.2% | 386562440 |
| ffi/copy_big | 16.525 | 16.723 | -1.2% | 0.7% | 0.8% | 49330201 |
| ffi/copy_str | 6.929 | 18.670 | -62.9% | 0.6% | 0.2% | 461363675 |
| ffi/fill | 15.636 | 20.072 | -22.1% | 0.3% | 0.2% | 571492261 |
| ffi/fill_big | 16.804 | 16.822 | -0.1% | 0.8% | 0.1% | 50799146 |
| ffi/memcpy | 20.568 | 20.248 | +1.6% | 0.4% | 0.2% | 120 |
| ffi/string | 13.693 | 18.991 | -27.9% | 1.0% | 3.5% | 335750000 |
| ffi/struct_sum | 17.020 | 17.015 | +0.0% | 0.5% | 0.1% | 1200000000000 |
| ffi/typeof | 22.388 | 22.394 | -0.0% | 0.1% | 0.1% | 54000000 |
| ffi/xof | 22.399 | 22.398 | +0.0% | 0.1% | 0.1% | 192000000 |
| fmt/char | 25.886 | 25.747 | +0.5% | 3.2% | 1.9% | 133997300 |
| fmt/int | 15.730 | 25.273 | -37.8% | 0.5% | 0.6% | 4215240 |
| fmt/str | 22.549 | 23.425 | -3.7% | 2.5% | 0.4% | 18125000 |
| io/flush | 47.111 | 47.097 | +0.0% | 0.3% | 0.2% | 7200000 |
| io/write | 48.019 | 48.053 | -0.1% | 0.3% | 0.4% | 28800000 |
| iter/ipairs | 23.571 | 23.503 | +0.3% | 56.2% | 0.2% | 12500012500000 |
| iter/next | 19.471 | 19.276 | +1.0% | 26.1% | 0.6% | 64000800000 |
| iter/pairs | 20.961 | 20.956 | +0.0% | 54.6% | 0.8% | 400002000000 |
| math/clamp | 14.316 | 27.998 | -48.9% | 0.3% | 2.0% | 604800000 |
| math/ldexp | 8.397 | 22.446 | -62.6% | 0.9% | 35.4% | 920700000 |
| math/pow | 21.637 | 22.511 | -3.9% | 0.3% | 54.7% | 104857500000 |
| math/random | 18.698 | 18.710 | -0.1% | 0.0% | 5.3% | 2001687077 |
| math/round | 29.868 | 29.878 | -0.0% | 0.1% | 1.0% | 96000008000000 |
| math/sqrt | 33.932 | 33.918 | +0.0% | 0.1% | 3.1% | 5329332000 |
| numeric/bit_mix | 23.315 | 23.301 | +0.1% | 0.1% | 0.1% | 377065184 |
| numeric/float_mix | 20.687 | 20.677 | +0.0% | 0.1% | 0.1% | 125000011250000 |
| numeric/int_sum | 18.678 | 18.671 | +0.0% | 0.2% | 0.1% | 400000020000000 |
| oop/arith | 15.690 | 15.699 | -0.1% | 0.1% | 0.4% | 16800000 |
| oop/chain | 16.789 | 16.791 | -0.0% | 0.1% | 0.1% | 60000000 |
| oop/method | 19.449 | 19.435 | +0.1% | 0.1% | 0.0% | 46080028800000 |
| pattern/gmatch | 14.428 | 22.298 | -35.3% | 1.8% | 3.6% | 1200000 |
| pattern/gsub | 12.061 | 21.710 | -44.4% | 2.6% | 1.0% | 1011850 |
| pattern/match | 7.804 | 18.526 | -57.9% | 2.0% | 0.5% | 432700 |
| raw/access | 20.321 | 20.401 | -0.4% | 1.1% | 68.0% | 156000000 |
| raw/equal | 19.449 | 19.601 | -0.8% | 1.6% | 61.8% | 1500000 |
| refl/debug_getmetatable | 24.880 | 24.809 | +0.3% | 0.5% | 1.3% | 21000000 |
| refl/getfenv | 37.320 | 37.316 | +0.0% | 0.1% | 0.0% | 10000110000000 |
| refl/getmetatable | 26.505 | 28.686 | -7.6% | 10.3% | 8.2% | 70000000 |
| refl/setmetatable | 22.384 | 22.395 | -0.0% | 0.1% | 0.1% | 72000042000000 |
| refl/type | 35.917 | 37.021 | -3.0% | 0.3% | 0.7% | 12000000 |
| strfast/byte | 28.162 | 29.112 | -3.3% | 0.3% | 0.2% | 2970000000 |
| strfast/byte_neg | 26.332 | 27.291 | -3.5% | 0.4% | 0.3% | 2376000000 |
| strfast/bytes | 22.525 | 23.469 | -4.0% | 0.2% | 0.3% | 2375992872 |
| strfast/char | 29.065 | 29.654 | -2.0% | 1.0% | 2.5% | 253499944 |
| strfast/rep | 1.120 | 35.704 | -96.9% | 0.2% | 7.2% | 20400000 |
| strfast/rep_sep | 0.773 | 19.531 | -96.0% | 1.4% | 0.8% | 12250000 |
| strfast/sub | 30.609 | 38.052 | -19.6% | 1.3% | 3.6% | 311999980 |
| string/concat | 21.917 | 25.990 | -15.7% | 1.2% | 2.0% | 4735200 |
| string/find | 20.701 | 22.063 | -6.2% | 0.2% | 0.7% | 12000000 |
| string/format | 13.088 | 24.238 | -46.0% | 1.9% | 1.8% | 3866680 |
| strops/lower | 26.775 | 26.269 | +1.9% | 0.2% | 0.3% | 275400000 |
| strops/reverse | 26.908 | 24.767 | +8.6% | 0.7% | 0.6% | 232800000 |
| strops/upper | 26.946 | 25.788 | +4.5% | 0.1% | 0.5% | 198600000 |
| table/alloc_sum | 37.343 | 37.335 | +0.0% | 0.1% | 0.1% | 2000040000000 |
| table/array_sum | 28.290 | 28.275 | +0.1% | 0.5% | 0.2% | 200010000000 |
| table/concat_bounds | 12.160 | 37.470 | -67.5% | 3.0% | 0.1% | 8710800 |
| table/concat_num | 11.902 | 42.589 | -72.1% | 1.3% | 0.7% | 8933580 |
| table/concat_sepnum | 11.797 | 37.510 | -68.5% | 0.5% | 2.8% | 8711440 |
| table/hash_sum | 47.337 | 43.539 | +8.7% | 1.6% | 0.4% | 800400000 |
| table/insert_remove | 7.237 | 27.450 | -73.6% | 1.4% | 1.6% | 360018000200000 |
| table/new | 18.666 | 18.669 | -0.0% | 0.1% | 0.1% | 200000010000000 |
| table/new_var | 0.565 | 26.567 | -97.9% | 1.4% | 1.3% | 180000300000 |
| table/reuse | 23.695 | 23.789 | -0.4% | 0.3% | 0.7% | 14403600000 |
| unpack/spread | 22.413 | 22.411 | +0.0% | 0.3% | 0.2% | 1500057000000 |
| unpack/window | 23.505 | 23.504 | +0.0% | 0.1% | 0.1% | 2941096200000 |

## Phase 66: direct-mapped intern hit cache with content-signature indexing (2026-12-16)

The first part of this phase (a direct-mapped intern hit cache) was already
present at HEAD in the unlogged checkpoint commit `52b3e0f`: a per-`global_State`
11-bit (`2048`-slot) cache of `StrHitSlot { uint64_t key; GCstr *s; }` entries
keyed by `((len+1) << 32) | hash`, checked before the intern-table walk,
populated on successful primary-hash chain hits (`STR_CACHED` in bit 1 of
`GCstr.hashalg`), cleared on resize/rehash, and invalidated by `lj_str_recycle()`
for the matching string; it adds `test_strhit.lua` (31,020 assertions). That
version still called `hash_sparse()` on every `lj_str_new()` before consulting
the cache, so cache hits paid the full ARX hash to compute the slot index.

This iteration replaces the hash-keyed slots with a 4096-slot (`LJ_STRHIT_BITS`
12) pointer-only cache indexed by a cheap content signature:
`(uint32_t)len ^ lo ^ lj_rol(hi, 16)`, where `lo`/`hi` are the first/last
four bytes for `len >= 4` (byte-packed for 1..3 bytes, zero for 0), multiplied
by `2654435761u` and shifted to the 12-bit index. A hit validates
`sx->len == len` and the full payload (`str_streq_short` up to 32 bytes,
`memcmp` above) and returns the cached `GCstr` before hashing or touching the
intern table. On a miss the same `lo`/`hi` loads feed refactored
`hash_short_words()`/`hash_sparse_words()` helpers, preserving the existing
hash algorithm, bucket placement, secondary hashing, `sid` and intern identity
exactly. The cache is still populated only on primary-hash chain hits
(`!hashalg`), cleared on init/resize/rehash, and `lj_str_recycle()` recomputes
the signature from the dead string's bytes and clears only a matching cached
pointer (`*hs == s`), so a recycled block can never alias stale data even when
another string overwrote the same cache slot.

Measurements, same-runner pinned (`taskset -c 2`) 11 interleaved full-suite
rounds against clean HEAD (`6e4ed95`, built at equal-length paths
`/tmp/opencode/base66/luajit` and `/tmp/opencode/cand66/luajit`, 27 bytes):

| Workload | Base (ms) | Candidate (ms) | Delta |
| --- | ---: | ---: | ---: |
| `buffer/get` | 22.645 | 17.722 | -21.74% |
| `buffer/set` | 20.061 | 17.201 | -14.26% |
| `strfast/sub` | 23.608 | 20.476 | -13.27% |
| `cdata/divmod` | 13.140 | 11.482 | -12.62% |
| `strfast/char` | 22.919 | 20.376 | -11.10% |
| `ffi/string` | 10.924 | 9.835 | -9.97% |
| `strops/upper` | 22.310 | 20.289 | -9.06% |
| `fmt/char` | 20.114 | 18.341 | -8.81% |
| `strops/reverse` | 20.957 | 19.295 | -7.93% |
| `strops/lower` | 21.892 | 20.388 | -6.87% |
| `table/hash_sum` | 33.660 | 31.419 | -6.66% |
| `string/concat` | 15.927 | 15.002 | -5.81% |
| `fmt/str` | 18.473 | 17.915 | -3.02% |
| `string/format` | 10.740 | 10.613 | -1.18% |
| `conv/tostring` | 11.240 | 11.287 | +0.42% |
| `conv/tonumber` | 13.654 | 13.607 | -0.34% |
| `conv/tostring_kinds` | 8.647 | 8.581 | -0.76% |
| `fmt/int` | 13.277 | 13.200 | -0.58% |

Across all 103 rows the geometric mean moves **-1.506%** (0.98494), the total
of medians 1860.773 -> 1831.045 ms (**-1.598%**), 65/103 rows are faster,
80/103 within ±1% and 85/103 within ±2%; every checksum matches. The largest
improvements are concentrated in workloads that intern short strings or build
string keys, while unrelated tiny rows drift with layout (`pattern/match`
5.486 -> 5.768 ms, +5.14%; `bit64/tohex` +1.37%; `table/new_var` +1.20% on a
0.5 ms row). Rejected alternatives, all measured against clean HEAD: populating
the cache on every fresh allocation (+1.40% full-suite geometric mean
regression), keyed signature slots instead of pointer-only slots (slower on the
hit-heavy rows), a 4-way set-associative keyed cache (worse than 1-way), an
11-bit pointer-only cache (more collisions: `table/hash_sum` +1.7% plus slower
conversion/format rows), a 13-bit/64 KB pointer-only cache (mixed; `fmt/char`
+6.57%, `conv/tostring_kinds` +2.35%, suite geometric mean -0.14% / totals
+0.17% on 38 rows), and keeping cache entries across resize/rehash (+0.30%
geometric mean on a 50-row A/B).

Deterministic checks: direct `-jv` runs of all 24 benchmark files produce
identical per-file trace and abort counts on both builds (304 traces, 0 aborts
in the one-run check); `-jdump=i` of a signature-collision interning probe is
identical after masking ASLR addresses and randomized hash-table slot indices
(308 lines, 27 traces). The new regression test `test_strhit_sig.lua` (532
assertions) constructs two 24-byte strings with identical length/first-four/
last-four-byte signatures and different middle bytes, alternating lookups,
table-key identity, slot overwrite plus forced GC and same-class churn,
recycle invalidation, intern-table growth/shrink, and JIT/interpreter
consistency. `test_strhit.lua` (31,020), `test_strhash.lua` (60,954) and
`test_strintern.lua` (2,647) also pass, and `./check.sh` exits 0 with 74
regression files.

## Upstream comparison, phase 66 refresh (2026-12-16)

Refresh run at the phase-66 tree (HEAD `6e4ed95` plus the signature-indexed
pointer cache). Pristine upstream `b82d612` was cloned fresh and built with
plain `make`; both builds were installed with their own `jit/` directories at
equal-length 27-byte paths (`/tmp/opencode/cu_now/luajit` and
`/tmp/opencode/up_now/luajit`). `bench/run_bench.sh` (`RUNS=5`, all 24 files,
103 benchmarks) ran five interleaved rounds per build under `taskset -c 2`,
alternating build order each round; each cell is the median of that build's
five report medians at 3-decimal resolution, and `spread` is the build's own
max-min over the five medians as a percentage of its median.

This refresh ran about 17% faster in absolute wall time than the phase-65
refresh on both builds (totals 1819 vs 2191 ms here, versus 2190 vs 2614 ms
then), so absolute milliseconds should not be compared across refreshes; the
relative columns are what matter. The layout canary `ffi/memcpy` remains in
fast mode on both builds (+1.6%, 18.186 vs 17.902 ms, spreads 0.2%/0.2%).

### Result

- All **103 benchmarks produced the same checksum** on both builds in all 10 reports.
- Geometric mean of ours/upstream: **0.7493 (-25.07%)**.
- Median |delta|: **1.466%**; 49/103 within ±1%, 54/103 within ±2%.
- Total of the 103 medians: 1818.885 ms vs upstream 2191.088 ms (-16.99%).
- `-jv` trace counts are identical for all 24 benchmark files except
  `strfast.lua` (ours 14 vs upstream 13 in all five rounds). Ours recorded no
  abort in any round; upstream recorded one `buffer.lua` abort in round 4
  (`error thrown or hook called during recording at buffer.lua:107`). Over
  five rounds ours records 1520 traces vs upstream 1515.

The headline shifted from the phase-65 refresh's 0.7574 (-24.26%) to 0.7493
(-25.07%), while the phase-66 incremental full-suite A/B is -1.506% geometric
mean / -1.598% totals, so the rest is refresh-to-refresh and host-throughput
drift (individual rows move much more between refreshes than the headline
does). The large cumulative gaps in this refresh are `table/new_var` -97.5%,
`strfast/rep` -96.2%, `strfast/rep_sep` -95.4%, `table/insert_remove` -75.5%,
`table/concat_num` -72.8%, `table/concat_sepnum` -67.9%,
`table/concat_bounds` -66.3%, `ffi/copy_str` -64.9%, `math/ldexp` -64.0%,
`pattern/match` -62.1%, `algorithms/comparator_sort` -60.1%,
`bit/shift` -51.6%, `math/clamp` -50.4%, `cdata/divmod` -49.9%,
`conv/tostring` -49.9%, `string/format` -47.9%, `bit/hex` -47.8%,
`conv/tonumber` -45.8%, `bit64/tohex` -43.7% and `pattern/gsub` -39.5%
(9.372 vs 15.495 ms); `pattern/gmatch` reads -28.6% (10.676 vs 14.951 ms).
`iter/next` reads +1.1% (16.623 vs 16.441 ms) and `buffer/putf` -12.1%
(18.215 vs 20.715 ms). The largest positive rows this refresh are
`buffer/encbuf` +5.3%, `algorithms/sieve` +3.3%, `ffi/memcpy` +1.6%,
`iter/next` +1.1% and `coroutine/wrap` +0.6%; `ffi/memcpy` is the known
layout canary and `algorithms/sieve` has 6.0%/6.6% spreads. Other wide-spread
rows include `refl/getmetatable` (-7.8%, 9.8%/8.2%), `buffer/codec`
(0.9%/8.3%), `buffer/get` (0.7%/5.2%), `buffer/set` (1.0%/5.1%),
`buffer/reserve` (0.4%/4.9%), `fmt/int` (5.4%/0.9%), `strfast/rep_sep`
(6.0%/0.3%) and `table/insert_remove` (3.6%/0.9%), so treat those individual
deltas as noisy.

| Benchmark | Ours (ms) | Upstream (ms) | Delta | Ours spread | Upstream spread | Checksum |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| algorithms/comparator_sort | 7.001 | 17.547 | -60.1% | 1.3% | 2.3% | 963484782 |
| algorithms/fib | 31.888 | 31.983 | -0.3% | 0.3% | 0.4% | 25000000 |
| algorithms/matmul | 13.332 | 13.476 | -1.1% | 2.5% | 3.8% | 5212 |
| algorithms/quicksort | 15.358 | 15.386 | -0.2% | 0.8% | 0.8% | 106426113807872 |
| algorithms/search | 21.575 | 21.578 | -0.0% | 0.2% | 0.2% | 59994 |
| algorithms/sieve | 29.647 | 28.695 | +3.3% | 6.0% | 6.6% | 216816 |
| bit/hex | 12.242 | 23.431 | -47.8% | 0.6% | 0.2% | 54308910816 |
| bit/mix | 25.736 | 25.743 | -0.0% | 0.2% | 0.3% | 343364547264 |
| bit/shift | 11.099 | 22.912 | -51.6% | 1.1% | 0.2% | 126242226395 |
| bit64/mix | 24.551 | 24.560 | -0.0% | 0.1% | 0.1% | 37665272586475 |
| bit64/shift | 24.797 | 24.796 | +0.0% | 0.3% | 0.7% | 225781289535667 |
| bit64/tohex | 14.281 | 25.350 | -43.7% | 0.4% | 0.3% | 31621301 |
| buffer/codec | 13.806 | 22.558 | -38.8% | 0.9% | 8.3% | 2565920000 |
| buffer/encbuf | 21.801 | 20.711 | +5.3% | 1.9% | 2.7% | 5002000000 |
| buffer/get | 17.743 | 26.505 | -33.1% | 0.7% | 5.2% | 412000000 |
| buffer/put | 18.402 | 20.369 | -9.7% | 1.8% | 0.2% | 26178776000 |
| buffer/putf | 18.215 | 20.715 | -12.1% | 0.5% | 0.4% | 3608759000 |
| buffer/ref | 28.461 | 28.501 | -0.1% | 1.5% | 0.9% | 337941120 |
| buffer/reserve | 20.647 | 28.895 | -28.5% | 0.4% | 4.9% | 7200012000000 |
| buffer/set | 17.243 | 24.611 | -29.9% | 1.0% | 5.1% | 285525000 |
| buffer/skip | 17.613 | 17.637 | -0.1% | 0.1% | 0.4% | 31992000000 |
| call/assert | 17.675 | 17.674 | +0.0% | 0.0% | 0.1% | 6480032400000 |
| call/pcall | 14.308 | 14.280 | +0.2% | 0.1% | 0.9% | 23520016800000 |
| call/tailcall | 14.852 | 14.853 | -0.0% | 0.7% | 0.5% | 8640007200000 |
| call/vararg | 18.336 | 18.328 | +0.0% | 0.3% | 0.1% | 46080144000000 |
| call/xpcall | 20.192 | 20.193 | -0.0% | 0.1% | 0.1% | 84000000 |
| cdata/arith | 18.401 | 18.482 | -0.4% | 0.2% | 0.2% | 256467208000000 |
| cdata/divmod | 11.476 | 22.929 | -49.9% | 0.2% | 0.1% | 23497125644211 |
| cdata/tonumber | 21.826 | 21.824 | +0.0% | 0.1% | 0.1% | 38388128 |
| closure/iterator | 15.858 | 15.833 | +0.2% | 0.5% | 0.5% | 17280014400000 |
| closure/upvalue | 19.673 | 19.677 | -0.0% | 0.2% | 0.1% | 24000000 |
| conv/tonumber | 13.620 | 25.124 | -45.8% | 0.7% | 0.4% | 450001500000 |
| conv/tostring | 11.224 | 22.383 | -49.9% | 0.5% | 0.3% | 1688895 |
| conv/tostring_kinds | 8.733 | 14.239 | -38.7% | 0.5% | 0.3% | 2012223 |
| coroutine/resume | 17.626 | 18.368 | -4.0% | 3.3% | 4.0% | 80000200000 |
| coroutine/wrap | 18.261 | 18.145 | +0.6% | 2.5% | 2.6% | 320000400000 |
| ffi/alloc | 19.638 | 19.638 | +0.0% | 0.0% | 0.1% | 2400024000000 |
| ffi/cast | 16.807 | 16.802 | +0.0% | 0.1% | 0.1% | 2000980000000 |
| ffi/copy | 16.158 | 16.167 | -0.1% | 0.5% | 0.4% | 386562440 |
| ffi/copy_big | 15.532 | 15.662 | -0.8% | 1.6% | 0.7% | 49330201 |
| ffi/copy_str | 5.747 | 16.375 | -64.9% | 0.3% | 0.2% | 461363675 |
| ffi/fill | 12.822 | 16.477 | -22.2% | 0.2% | 0.5% | 571492261 |
| ffi/fill_big | 15.189 | 15.415 | -1.5% | 3.5% | 2.2% | 50799146 |
| ffi/memcpy | 18.186 | 17.902 | +1.6% | 0.2% | 0.2% | 120 |
| ffi/string | 9.851 | 13.721 | -28.2% | 0.3% | 1.1% | 335750000 |
| ffi/struct_sum | 15.814 | 15.846 | -0.2% | 0.8% | 1.1% | 1200000000000 |
| ffi/typeof | 19.636 | 19.636 | +0.0% | 0.1% | 0.1% | 54000000 |
| ffi/xof | 19.636 | 19.631 | +0.0% | 0.1% | 0.2% | 192000000 |
| fmt/char | 18.164 | 19.847 | -8.5% | 0.8% | 1.4% | 133997300 |
| fmt/int | 13.281 | 20.871 | -36.4% | 5.4% | 0.9% | 4215240 |
| fmt/str | 17.900 | 18.928 | -5.4% | 1.9% | 1.9% | 18125000 |
| io/flush | 35.425 | 35.421 | +0.0% | 0.4% | 0.4% | 7200000 |
| io/write | 38.494 | 38.466 | +0.1% | 0.4% | 0.4% | 28800000 |
| iter/ipairs | 20.550 | 20.561 | -0.1% | 0.3% | 0.3% | 12500012500000 |
| iter/next | 16.623 | 16.441 | +1.1% | 0.4% | 0.6% | 64000800000 |
| iter/pairs | 17.587 | 17.609 | -0.1% | 0.5% | 0.3% | 400002000000 |
| math/clamp | 12.174 | 24.549 | -50.4% | 0.5% | 0.1% | 604800000 |
| math/ldexp | 7.075 | 19.646 | -64.0% | 0.5% | 0.2% | 920700000 |
| math/pow | 16.520 | 16.831 | -1.8% | 0.4% | 0.4% | 104857500000 |
| math/random | 15.752 | 15.753 | -0.0% | 0.4% | 0.7% | 2001687077 |
| math/round | 26.459 | 26.458 | +0.0% | 0.0% | 0.0% | 96000008000000 |
| math/sqrt | 29.663 | 29.645 | +0.1% | 0.2% | 0.1% | 5329332000 |
| numeric/bit_mix | 20.458 | 20.446 | +0.1% | 0.1% | 0.1% | 377065184 |
| numeric/float_mix | 19.085 | 19.086 | -0.0% | 0.1% | 0.0% | 125000011250000 |
| numeric/int_sum | 17.072 | 17.021 | +0.3% | 1.4% | 0.6% | 400000020000000 |
| oop/arith | 13.752 | 13.754 | -0.0% | 0.3% | 0.1% | 16800000 |
| oop/chain | 14.728 | 14.726 | +0.0% | 0.1% | 0.1% | 60000000 |
| oop/method | 15.724 | 15.721 | +0.0% | 0.1% | 0.2% | 46080028800000 |
| pattern/gmatch | 10.676 | 14.951 | -28.6% | 0.5% | 1.1% | 1200000 |
| pattern/gsub | 9.372 | 15.495 | -39.5% | 1.1% | 1.0% | 1011850 |
| pattern/match | 5.736 | 15.126 | -62.1% | 2.8% | 0.7% | 432700 |
| raw/access | 17.707 | 17.737 | -0.2% | 0.4% | 0.8% | 156000000 |
| raw/equal | 16.293 | 16.260 | +0.2% | 0.7% | 1.0% | 1500000 |
| refl/debug_getmetatable | 21.536 | 21.552 | -0.1% | 0.7% | 1.2% | 21000000 |
| refl/getfenv | 32.893 | 32.893 | +0.0% | 0.1% | 0.1% | 10000110000000 |
| refl/getmetatable | 22.732 | 24.653 | -7.8% | 9.8% | 8.2% | 70000000 |
| refl/setmetatable | 19.636 | 19.631 | +0.0% | 0.1% | 0.1% | 72000042000000 |
| refl/type | 31.221 | 31.947 | -2.3% | 0.4% | 0.7% | 12000000 |
| strfast/byte | 24.687 | 25.452 | -3.0% | 0.1% | 0.2% | 2970000000 |
| strfast/byte_neg | 23.067 | 23.822 | -3.2% | 0.6% | 0.2% | 2376000000 |
| strfast/bytes | 19.986 | 20.747 | -3.7% | 0.4% | 0.3% | 2375992872 |
| strfast/char | 20.418 | 22.122 | -7.7% | 0.7% | 0.7% | 253499944 |
| strfast/rep | 1.038 | 27.027 | -96.2% | 0.3% | 0.3% | 20400000 |
| strfast/rep_sep | 0.682 | 14.684 | -95.4% | 6.0% | 0.3% | 12250000 |
| strfast/sub | 20.356 | 28.090 | -27.5% | 1.1% | 2.2% | 311999980 |
| string/concat | 14.981 | 19.481 | -23.1% | 1.0% | 1.9% | 4735200 |
| string/find | 14.804 | 15.390 | -3.8% | 0.9% | 3.3% | 12000000 |
| string/format | 10.691 | 20.531 | -47.9% | 2.1% | 0.7% | 3866680 |
| strops/lower | 20.377 | 22.092 | -7.8% | 0.1% | 0.2% | 275400000 |
| strops/reverse | 19.282 | 21.329 | -9.6% | 0.1% | 1.6% | 232800000 |
| strops/upper | 20.304 | 22.112 | -8.2% | 0.2% | 0.8% | 198600000 |
| table/alloc_sum | 32.736 | 32.725 | +0.0% | 0.1% | 0.0% | 2000040000000 |
| table/array_sum | 24.789 | 24.816 | -0.1% | 0.2% | 0.2% | 200010000000 |
| table/concat_bounds | 9.583 | 28.448 | -66.3% | 1.1% | 1.5% | 8710800 |
| table/concat_num | 9.384 | 34.462 | -72.8% | 0.9% | 0.1% | 8933580 |
| table/concat_sepnum | 9.241 | 28.790 | -67.9% | 1.4% | 2.3% | 8711440 |
| table/hash_sum | 31.424 | 32.832 | -4.3% | 0.7% | 0.6% | 800400000 |
| table/insert_remove | 6.044 | 24.685 | -75.5% | 3.6% | 0.9% | 360018000200000 |
| table/new | 16.361 | 16.363 | -0.0% | 0.0% | 0.1% | 200000010000000 |
| table/new_var | 0.503 | 20.128 | -97.5% | 1.4% | 0.6% | 180000300000 |
| table/reuse | 21.073 | 21.102 | -0.1% | 0.3% | 0.3% | 14403600000 |
| unpack/spread | 19.656 | 19.648 | +0.0% | 0.4% | 0.0% | 1500057000000 |
| unpack/window | 20.615 | 20.622 | -0.0% | 0.1% | 0.1% | 2941096200000 |


## Phase 67: upvalue-capturing `BC_FNEW` recording and direct local-upvalue resolution (2026-12-16)

The core of the queued phase-53 follow-up was already present at HEAD in the
checkpoint commits `4fcb462` and `6e4ed95`: `lj_func_newL_jit()` links
`PROTO_UV_LOCAL` captures through `func_finduv()` using the trace frame base,
`BC_FNEW` records all closures with the four-argument helper, `BC_UCLO` syncs
captured SSA slots with `IR_USTORE` before calling `lj_func_closeuv()`, and the
FNEW cache avoids closure-specialization guards. That removed the remaining
`NYI: bytecode FNEW` aborts for local-capturing closures; `test_fnew_local.lua`
and `test_fnew_inherited.lua` cover open/closed upvalue sharing and mutation.

This iteration adds the trace-side fast path. `rec_upvalue()` now recognizes a
local upvalue of a closure freshly created by a recorded FNEW and resolves it
directly to the creating frame's SSA slot (`fnewbase + proto local slot`)
instead of emitting a `UREFO` open-upvalue guard and upvalue load/store. A
non-escaping callback can then be completely dead-allocation eliminated, as
`-jdump=i` shows `CALLA lj_func_newL_jit` and `UREFO` gone from the loop trace.
A conservative `rec_fnew_close()` invalidates cached entries whose local
upvalues are closed by a recorded `BC_UCLO`; without that, a post-UCLO local
that reuses the captured slot aliases the closed upvalue. The first version of
the fast path failed the post-UCLO slot-reuse case in the new regression test
(`got -1`); the fix makes it match the interpreter. Closures returned from
inlined helpers and closed-upvalue mutation are covered by the same test file.

Targeted A/B, same-runner pinned (`taskset -c 2`) interleaved fresh processes
(10 pairs, median of `os.clock()` milliseconds), against clean HEAD `3e8203b`
built at an equal-length 31-byte path (`/tmp/opencode/base67/src/luajit` vs
`/tmp/opencode/cand67/src/luajit`):

| Workload | Base (ms) | Candidate (ms) | Delta | Paired median | Faster |
| --- | ---: | ---: | ---: | ---: | ---: |
| `localcap` (local capture + mutation + UCLO, 20M) | 855.413 | 68.118 | -92.04% | -92.04% | 10/10 |
| `inherit` (captured local read, 20M) | 444.441 | 17.318 | -96.10% | -96.14% | 10/10 |
| `escape` (table-stored callbacks, 20M) | 890.657 | 879.629 | -1.24% | -0.78% | 7/10 |
| `escaped_tbl` (fresh callbacks in table, 300k) | 32.709 | 32.207 | -1.53% | -0.46% | 8/10 |

The escaping loops remain dominated by allocation plus `lj_func_closeuv()`, so
their movement is small; the non-escaping local-capture loops lose the closure
allocation and the `UREFO` guard and become 12-26x faster. A five-round
interleaved `RUNS=5` full-suite A/B against the same base gives +0.056%
geometric mean (1.000561), +0.029% totals (1826.273 -> 1826.806 ms), 92/103 rows
within ±1% and 98/103 within ±2%, all 103 checksums matching. The two existing
closure rows are flat (`closure/upvalue` +0.05%, `closure/iterator` +0.26%)
because that benchmark is an upvalue counter and generic-for loop, not a
per-iteration closure creator. Large full-suite movers are layout-sensitive
`ffi/memcpy` +14.74% (20.125 -> 23.092 ms, the known canary), `algorithms/search`
-13.17% and `algorithms/matmul` -8.55%; the suite contribution is neutral.

Deterministic checks: a fresh `-jv` probe with `localcap`/`inherit`/`post_uclo`/
`escape` loops records 4 traces and 0 aborts on both builds, with 0 `NYI:
bytecode FNEW` and 0 `NYI: bytecode UCLO` messages (the phase-53 macro aborts
are gone). `-jdump=i` of a 2000-iteration `localcap` probe shrinks from 36 to
27 normalized lines: base has two `CALLA lj_func_newL_jit` and two `UREFO`
plus `ADD`/`EQ` guards, candidate has neither call nor `UREFO` guard while
keeping the two `USTORE` + `CALLS lj_func_closeuv` pairs and identical loop
arithmetic. The new regression file `test_fnew_inline_local.lua` (17 assertions)
pins inline mutation/sharing, escaping closures, post-UCLO slot reuse, closures
returned from an inlined helper, JIT/interpreter consistency and the dropped
FNEW call in the trace; `./check.sh` exits 0 with 75 regression files and the
504/508 external corpus result.

## Upstream comparison, phase 67 refresh (2026-12-16)

Refresh run at the phase-67 tree (HEAD `3e8203b` plus the direct local-upvalue
resolution and UCLO invalidation). Pristine upstream `b82d612` was cloned fresh
and built with plain `make`; both builds were installed with their own `jit/`
directories at equal-length 27-byte paths (`/tmp/opencode/cu_now/luajit` and
`/tmp/opencode/up_now/luajit`). `bench/run_bench.sh` (`RUNS=5`, all 24 files,
103 benchmarks) ran five interleaved rounds per build under `taskset -c 2`,
alternating build order each round; each cell is the median of that build's
five report medians at 3-decimal resolution, and `spread` is the build's own
max-min over the five medians as a percentage of its median.

Absolute wall time was essentially the same as the phase-66 refresh on both
builds (totals 1821 vs 2193 ms here, versus 1819 vs 2191 ms then), so
milliseconds are directly comparable across those two refreshes. The layout
canary `ffi/memcpy` remains in fast mode on both builds (+1.6%, 18.199 vs
17.912 ms, spreads 0.3%/0.2%).

### Result

- All **103 benchmarks produced the same checksum** on both builds in all 10 reports.
- Geometric mean of ours/upstream: **0.7495 (-25.05%)**.
- Median |delta|: **0.725%**; 53/103 within ±1%, 55/103 within ±2%.
- Total of the 103 medians: 1820.901 ms vs upstream 2192.985 ms (-16.97%).
- `-jv` trace counts are identical for all 24 benchmark files except
  `strfast.lua` (ours 14 vs upstream 13 in all five rounds); round 1 also
  differs on `algorithms.lua` (ours 69 vs upstream 71) and `raw.lua` (ours 13
  vs upstream 12). Ours recorded no abort in any round; upstream recorded one
  `buffer.lua` abort in rounds 2 and 5 (`error thrown or hook called during
  recording at buffer.lua:107`). Over five rounds ours records 1518 traces vs
  upstream 1514.

The headline is unchanged from the phase-66 refresh's 0.7493 (-25.07%) to
0.7495 (-25.05%), consistent with the phase-67 incremental suite A/B (+0.056%
geometric mean, within noise) and the targeted closure speedups not appearing
in this benchmark suite. The large cumulative gaps in this refresh are
`table/new_var` -97.5%, `strfast/rep` -96.2%, `strfast/rep_sep` -95.5%,
`table/insert_remove` -75.6%, `table/concat_num` -72.8%,
`table/concat_sepnum` -68.1%, `table/concat_bounds` -66.4%,
`ffi/copy_str` -64.9%, `math/ldexp` -64.0%, `pattern/match` -61.8%,
`algorithms/comparator_sort` -59.9%, `bit/shift` -51.8%, `math/clamp` -50.5%,
`cdata/divmod` -50.0%, `conv/tostring` -49.9%, `string/format` -48.0%,
`bit/hex` -47.4%, `conv/tonumber` -45.9%, `bit64/tohex` -43.6%,
`pattern/gsub` -39.2% (9.410 vs 15.483 ms) and `pattern/gmatch` -28.4%
(10.724 vs 14.974 ms). `iter/next` reads +0.7% (16.603 vs 16.486 ms, spreads
1.4%/1.9%) and `buffer/putf` -12.2% (18.206 vs 20.738 ms, spreads 1.1%/0.4%).
The largest positive rows are `buffer/encbuf` +5.1% (21.856 vs 20.789 ms,
spreads 1.4%/2.1%), `ffi/memcpy` +1.6%, `ffi/fill_big` +0.8%, `buffer/ref`
+0.7%, `iter/next` +0.7% and `refl/debug_getmetatable` +0.6%; the rest are
within +0.5%. Wide-spread rows this refresh include
`refl/getmetatable` (-5.4%, 13.1%/8.6%), `strfast/rep_sep` (-95.5%, 18.5%/1.5%),
`pattern/match` (-61.8%, 7.2%/0.7%), `algorithms/sieve` (0.0%, 6.7%/4.8%),
`table/concat_bounds` (-66.4%, 5.2%/0.5%), `algorithms/comparator_sort`
(5.7%/1.3%), `buffer/reserve` (0.7%/5.0%), `coroutine/wrap` (5.0%/1.4%) and
`string/find` (0.5%/5.8%), so treat those individual deltas as noisy.

| Benchmark | Ours (ms) | Upstream (ms) | Delta | Ours spread | Upstream spread | Checksum |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| algorithms/comparator_sort | 7.063 | 17.617 | -59.9% | 5.7% | 1.3% | 963484782 |
| algorithms/fib | 31.973 | 31.922 | +0.2% | 0.3% | 0.2% | 25000000 |
| algorithms/matmul | 13.463 | 13.394 | +0.5% | 1.6% | 2.0% | 5212 |
| algorithms/quicksort | 15.382 | 15.402 | -0.1% | 2.5% | 0.6% | 106426113807872 |
| algorithms/search | 21.566 | 21.588 | -0.1% | 0.3% | 0.2% | 59994 |
| algorithms/sieve | 29.704 | 29.744 | -0.1% | 6.7% | 4.8% | 216816 |
| bit/hex | 12.293 | 23.376 | -47.4% | 0.7% | 0.8% | 54308910816 |
| bit/mix | 25.740 | 25.795 | -0.2% | 0.4% | 0.2% | 343364547264 |
| bit/shift | 11.050 | 22.928 | -51.8% | 0.9% | 0.1% | 126242226395 |
| bit64/mix | 24.541 | 24.558 | -0.1% | 0.1% | 0.2% | 37665272586475 |
| bit64/shift | 24.776 | 24.811 | -0.1% | 0.6% | 0.3% | 225781289535667 |
| bit64/tohex | 14.281 | 25.323 | -43.6% | 1.2% | 0.6% | 31621301 |
| buffer/codec | 13.816 | 22.397 | -38.3% | 1.0% | 1.8% | 2565920000 |
| buffer/encbuf | 21.856 | 20.789 | +5.1% | 1.4% | 2.1% | 5002000000 |
| buffer/get | 17.739 | 26.524 | -33.1% | 0.3% | 4.2% | 412000000 |
| buffer/put | 18.383 | 20.372 | -9.8% | 0.2% | 0.3% | 26178776000 |
| buffer/putf | 18.206 | 20.738 | -12.2% | 1.1% | 0.4% | 3608759000 |
| buffer/ref | 28.635 | 28.429 | +0.7% | 1.4% | 0.5% | 337941120 |
| buffer/reserve | 20.674 | 29.619 | -30.2% | 0.7% | 5.0% | 7200012000000 |
| buffer/set | 17.298 | 24.845 | -30.4% | 1.5% | 3.9% | 285525000 |
| buffer/skip | 17.616 | 17.650 | -0.2% | 0.1% | 0.3% | 31992000000 |
| call/assert | 17.671 | 17.672 | -0.0% | 0.0% | 0.1% | 6480032400000 |
| call/pcall | 14.264 | 14.258 | +0.0% | 0.5% | 1.2% | 23520016800000 |
| call/tailcall | 14.835 | 14.842 | -0.0% | 0.9% | 0.5% | 8640007200000 |
| call/vararg | 18.354 | 18.335 | +0.1% | 0.3% | 0.3% | 46080144000000 |
| call/xpcall | 20.192 | 20.180 | +0.1% | 0.2% | 0.1% | 84000000 |
| cdata/arith | 18.403 | 18.478 | -0.4% | 0.3% | 0.3% | 256467208000000 |
| cdata/divmod | 11.479 | 22.952 | -50.0% | 0.4% | 0.1% | 23497125644211 |
| cdata/tonumber | 21.822 | 21.832 | -0.0% | 0.2% | 0.1% | 38388128 |
| closure/iterator | 15.843 | 15.856 | -0.1% | 0.3% | 0.4% | 17280014400000 |
| closure/upvalue | 19.671 | 19.669 | +0.0% | 0.1% | 0.2% | 24000000 |
| conv/tonumber | 13.625 | 25.169 | -45.9% | 1.0% | 0.4% | 450001500000 |
| conv/tostring | 11.240 | 22.445 | -49.9% | 0.5% | 0.8% | 1688895 |
| conv/tostring_kinds | 8.748 | 14.261 | -38.7% | 0.5% | 0.7% | 2012223 |
| coroutine/resume | 17.868 | 18.314 | -2.4% | 2.2% | 1.3% | 80000200000 |
| coroutine/wrap | 18.255 | 18.294 | -0.2% | 5.0% | 1.4% | 320000400000 |
| ffi/alloc | 19.634 | 19.640 | -0.0% | 0.1% | 0.2% | 2400024000000 |
| ffi/cast | 16.802 | 16.833 | -0.2% | 0.1% | 0.5% | 2000980000000 |
| ffi/copy | 16.140 | 16.186 | -0.3% | 0.7% | 0.3% | 386562440 |
| ffi/copy_big | 15.640 | 15.641 | -0.0% | 1.7% | 1.5% | 49330201 |
| ffi/copy_str | 5.745 | 16.372 | -64.9% | 0.1% | 0.1% | 461363675 |
| ffi/fill | 12.824 | 16.502 | -22.3% | 0.6% | 0.7% | 571492261 |
| ffi/fill_big | 15.497 | 15.371 | +0.8% | 2.8% | 1.8% | 50799146 |
| ffi/memcpy | 18.199 | 17.912 | +1.6% | 0.3% | 0.2% | 120 |
| ffi/string | 9.852 | 13.642 | -27.8% | 0.2% | 0.3% | 335750000 |
| ffi/struct_sum | 15.842 | 15.827 | +0.1% | 0.8% | 0.5% | 1200000000000 |
| ffi/typeof | 19.636 | 19.630 | +0.0% | 0.1% | 0.1% | 54000000 |
| ffi/xof | 19.637 | 19.650 | -0.1% | 0.1% | 0.2% | 192000000 |
| fmt/char | 18.178 | 19.866 | -8.5% | 1.0% | 1.7% | 133997300 |
| fmt/int | 13.276 | 20.878 | -36.4% | 0.3% | 0.9% | 4215240 |
| fmt/str | 17.902 | 18.848 | -5.0% | 0.9% | 0.2% | 18125000 |
| io/flush | 35.409 | 35.388 | +0.1% | 1.3% | 0.2% | 7200000 |
| io/write | 38.517 | 38.552 | -0.1% | 0.9% | 0.3% | 28800000 |
| iter/ipairs | 20.561 | 20.584 | -0.1% | 0.6% | 0.5% | 12500012500000 |
| iter/next | 16.603 | 16.486 | +0.7% | 1.4% | 1.9% | 64000800000 |
| iter/pairs | 17.613 | 17.604 | +0.1% | 2.2% | 0.4% | 400002000000 |
| math/clamp | 12.163 | 24.550 | -50.5% | 0.4% | 0.1% | 604800000 |
| math/ldexp | 7.075 | 19.640 | -64.0% | 0.1% | 0.1% | 920700000 |
| math/pow | 16.531 | 16.818 | -1.7% | 0.5% | 0.2% | 104857500000 |
| math/random | 15.700 | 15.758 | -0.4% | 0.5% | 0.6% | 2001687077 |
| math/round | 26.450 | 26.455 | -0.0% | 0.1% | 0.0% | 96000008000000 |
| math/sqrt | 29.663 | 29.644 | +0.1% | 0.1% | 0.0% | 5329332000 |
| numeric/bit_mix | 20.456 | 20.453 | +0.0% | 0.1% | 0.1% | 377065184 |
| numeric/float_mix | 19.087 | 19.085 | +0.0% | 0.0% | 0.1% | 125000011250000 |
| numeric/int_sum | 17.022 | 16.964 | +0.3% | 1.1% | 0.6% | 400000020000000 |
| oop/arith | 13.773 | 13.767 | +0.0% | 0.5% | 0.3% | 16800000 |
| oop/chain | 14.725 | 14.724 | +0.0% | 0.1% | 0.1% | 60000000 |
| oop/method | 15.729 | 15.715 | +0.1% | 0.2% | 0.2% | 46080028800000 |
| pattern/gmatch | 10.724 | 14.974 | -28.4% | 1.2% | 0.9% | 1200000 |
| pattern/gsub | 9.410 | 15.483 | -39.2% | 1.6% | 1.7% | 1011850 |
| pattern/match | 5.749 | 15.060 | -61.8% | 7.2% | 0.7% | 432700 |
| raw/access | 17.773 | 17.741 | +0.2% | 0.4% | 0.5% | 156000000 |
| raw/equal | 16.333 | 16.292 | +0.3% | 0.8% | 0.7% | 1500000 |
| refl/debug_getmetatable | 21.542 | 21.403 | +0.6% | 1.0% | 0.8% | 21000000 |
| refl/getfenv | 32.888 | 32.893 | -0.0% | 0.1% | 0.1% | 10000110000000 |
| refl/getmetatable | 23.330 | 24.654 | -5.4% | 13.1% | 8.6% | 70000000 |
| refl/setmetatable | 19.641 | 19.647 | -0.0% | 0.1% | 0.2% | 72000042000000 |
| refl/type | 31.203 | 31.896 | -2.2% | 0.2% | 0.3% | 12000000 |
| strfast/byte | 24.699 | 25.464 | -3.0% | 0.1% | 0.2% | 2970000000 |
| strfast/byte_neg | 23.072 | 23.808 | -3.1% | 0.3% | 0.3% | 2376000000 |
| strfast/bytes | 19.989 | 20.749 | -3.7% | 0.3% | 0.3% | 2375992872 |
| strfast/char | 20.336 | 22.168 | -8.3% | 0.6% | 0.4% | 253499944 |
| strfast/rep | 1.037 | 27.125 | -96.2% | 1.3% | 1.0% | 20400000 |
| strfast/rep_sep | 0.660 | 14.796 | -95.5% | 18.5% | 1.5% | 12250000 |
| strfast/sub | 20.419 | 28.031 | -27.2% | 3.3% | 0.7% | 311999980 |
| string/concat | 15.040 | 19.423 | -22.6% | 0.8% | 1.7% | 4735200 |
| string/find | 14.829 | 15.385 | -3.6% | 0.5% | 5.8% | 12000000 |
| string/format | 10.624 | 20.432 | -48.0% | 1.7% | 0.6% | 3866680 |
| strops/lower | 20.328 | 22.115 | -8.1% | 0.2% | 0.3% | 275400000 |
| strops/reverse | 19.308 | 21.115 | -8.6% | 0.1% | 1.5% | 232800000 |
| strops/upper | 20.382 | 22.228 | -8.3% | 0.7% | 1.0% | 198600000 |
| table/alloc_sum | 32.724 | 32.741 | -0.1% | 0.1% | 0.1% | 2000040000000 |
| table/array_sum | 24.795 | 24.824 | -0.1% | 0.1% | 0.2% | 200010000000 |
| table/concat_bounds | 9.565 | 28.428 | -66.4% | 5.2% | 0.5% | 8710800 |
| table/concat_num | 9.405 | 34.519 | -72.8% | 1.5% | 0.4% | 8933580 |
| table/concat_sepnum | 9.191 | 28.848 | -68.1% | 2.3% | 1.6% | 8711440 |
| table/hash_sum | 31.414 | 32.881 | -4.5% | 2.8% | 1.0% | 800400000 |
| table/insert_remove | 6.021 | 24.700 | -75.6% | 3.1% | 0.7% | 360018000200000 |
| table/new | 16.363 | 16.372 | -0.1% | 0.1% | 0.1% | 200000010000000 |
| table/new_var | 0.510 | 20.070 | -97.5% | 1.8% | 0.9% | 180000300000 |
| table/reuse | 21.105 | 21.081 | +0.1% | 0.2% | 0.1% | 14403600000 |
| unpack/spread | 19.659 | 19.657 | +0.0% | 0.3% | 0.1% | 1500057000000 |
| unpack/window | 20.627 | 20.619 | +0.0% | 0.1% | 0.1% | 2941096200000 |


## Upstream comparison, post-phase-67 discovery refresh (2026-12-16)

Discovery refresh at current `HEAD` (`78acef7`; `src/` is unchanged since
phase 67 `140b4a6`). Pristine upstream `b82d612` (the vendored commit) was
cloned and built with plain `make`; both builds were installed with their own
`jit/` directories at equal-length 27-byte paths (`/tmp/opencode/cu_now/luajit`
and `/tmp/opencode/up_now/luajit`). `bench/run_bench.sh` (`RUNS=5`, all 24
files, 103 benchmarks) ran five interleaved rounds per build under
`taskset -c 2`, alternating the build order each round; each cell is the median
of that build's five report medians at 3-decimal resolution, and `spread` is
the build's own max-min over the five medians as a percentage of its median.

### Result

- All **103 benchmarks produced the same checksum** on both builds in all 10 reports.
- Geometric mean of ours/upstream: **0.7351 (-26.49%)**.
- Median |delta|: **1.040%**; 51/103 within ±1%, 54/103 within ±2%.
- Total of the 103 medians: 1942.493 ms vs upstream 2449.378 ms (-20.69%).
- The `-jv` trace counts are identical for all 24 benchmark files in round 5;
  in rounds 1-4 ours records `strfast.lua` 14 traces vs upstream 13, and rounds
  2-3 also differ on `raw.lua` (ours 12 vs upstream 13). Both builds recorded
  no abort in any of the 10 reports. Over five rounds ours records 1517 traces
  vs upstream 1515.

This refresh reads 0.7351 (-26.49%) versus the phase-67 refresh's 0.7495
(-25.05%) with the same `src/`; the shift is refresh-to-refresh host/layout
drift, not a source change. Absolute wall time was higher on both builds this
time (totals 1942 vs 2449 ms here, versus 1821 vs 2193 ms in phase 67), and
round 3 on our build was a slow episode for `pattern/*` (`pattern/match` 12.622
vs about 8.1-8.3 ms in the other rounds, `pattern/gsub` 17.293, `pattern/gmatch`
21.865) and `raw/access` (28.928 ms); the medians are unaffected, but those
rows have very wide spreads (`pattern/match` 55.7%, `pattern/gsub` 51.7%,
`pattern/gmatch` 63.8%, `raw/access` 11.2%, plus upstream `unpack/spread` 14.3%,
`ffi/string` 13.6%, `buffer/reserve` 13.3%). The large cumulative gaps remain
`table/new_var` -98.3%, `strfast/rep` -97.7%, `strfast/rep_sep` -96.8%,
`math/ldexp` -84.2%, `table/insert_remove` -80.5%, `table/concat_num` -72.9%,
`table/concat_sepnum` -69.0%, `table/concat_bounds` -68.2%,
`algorithms/comparator_sort` -63.0%, `pattern/match` -58.6%,
`ffi/copy_str` -51.7%, `cdata/divmod` -50.0%, `conv/tostring` -48.8% and
`string/format` -48.0%. The largest positive rows are `buffer/encbuf` +4.9%
(21.986 vs 20.956 ms, spreads 1.3%/2.1%), `iter/next` +2.9% (19.809 vs 19.244
ms, 3.2%/1.3%), `coroutine/wrap` +2.3% (20.603 vs 20.130 ms, 2.0%/1.8%),
`math/pow` +2.3% (21.784 vs 21.284 ms, 1.1%/0.3%), `iter/pairs` +1.0% and
`raw/equal` +0.8%; `buffer/putf` reads -4.2% (21.016 vs 21.928 ms, 1.6%/1.4%)
and the layout canary `ffi/memcpy` is -1.7% (18.927 vs 19.245 ms, 1.2%/1.6%).

| Benchmark | Ours (ms) | Upstream (ms) | Delta | Ours spread | Upstream spread | Checksum |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| algorithms/comparator_sort | 8.266 | 22.334 | -63.0% | 2.1% | 0.4% | 963484782 |
| algorithms/fib | 34.583 | 34.724 | -0.4% | 2.5% | 1.5% | 25000000 |
| algorithms/matmul | 12.723 | 12.630 | +0.7% | 1.2% | 2.3% | 5212 |
| algorithms/quicksort | 15.884 | 16.033 | -0.9% | 1.1% | 1.1% | 106426113807872 |
| algorithms/search | 20.525 | 20.580 | -0.3% | 0.9% | 0.9% | 59994 |
| algorithms/sieve | 44.721 | 44.383 | +0.8% | 5.4% | 3.6% | 216816 |
| bit/hex | 16.245 | 30.433 | -46.6% | 0.8% | 0.6% | 54308910816 |
| bit/mix | 29.519 | 29.646 | -0.4% | 0.8% | 0.9% | 343364547264 |
| bit/shift | 13.872 | 18.820 | -26.3% | 8.0% | 1.3% | 126242226395 |
| bit64/mix | 20.258 | 20.159 | +0.5% | 1.3% | 0.7% | 37665272586475 |
| bit64/shift | 20.198 | 20.164 | +0.2% | 1.1% | 1.1% | 225781289535667 |
| bit64/tohex | 18.663 | 32.914 | -43.3% | 0.9% | 1.5% | 31621301 |
| buffer/codec | 18.982 | 29.944 | -36.6% | 1.9% | 8.6% | 2565920000 |
| buffer/encbuf | 21.986 | 20.956 | +4.9% | 1.3% | 2.1% | 5002000000 |
| buffer/get | 20.223 | 27.741 | -27.1% | 3.3% | 2.2% | 412000000 |
| buffer/put | 17.905 | 22.104 | -19.0% | 3.3% | 0.5% | 26178776000 |
| buffer/putf | 21.016 | 21.928 | -4.2% | 1.6% | 1.4% | 3608759000 |
| buffer/ref | 22.400 | 22.748 | -1.5% | 1.4% | 1.7% | 337941120 |
| buffer/reserve | 18.353 | 31.582 | -41.9% | 3.3% | 13.3% | 7200012000000 |
| buffer/set | 19.140 | 25.989 | -26.4% | 3.3% | 9.7% | 285525000 |
| buffer/skip | 23.435 | 23.424 | +0.0% | 1.6% | 0.9% | 31992000000 |
| call/assert | 14.517 | 14.530 | -0.1% | 0.5% | 0.9% | 6480032400000 |
| call/pcall | 11.321 | 11.287 | +0.3% | 2.1% | 2.1% | 23520016800000 |
| call/tailcall | 9.686 | 9.688 | -0.0% | 1.5% | 2.0% | 8640007200000 |
| call/vararg | 20.311 | 20.165 | +0.7% | 4.2% | 2.0% | 46080144000000 |
| call/xpcall | 16.134 | 16.163 | -0.2% | 1.4% | 1.0% | 84000000 |
| cdata/arith | 24.046 | 24.158 | -0.5% | 0.8% | 1.9% | 256467208000000 |
| cdata/divmod | 20.148 | 40.297 | -50.0% | 1.0% | 1.0% | 23497125644211 |
| cdata/tonumber | 33.300 | 33.262 | +0.1% | 0.6% | 1.4% | 38388128 |
| closure/iterator | 19.912 | 19.915 | -0.0% | 4.7% | 3.6% | 17280014400000 |
| closure/upvalue | 16.172 | 16.121 | +0.3% | 0.4% | 1.4% | 24000000 |
| conv/tonumber | 18.342 | 32.378 | -43.4% | 1.9% | 0.5% | 450001500000 |
| conv/tostring | 15.028 | 29.360 | -48.8% | 0.8% | 1.4% | 1688895 |
| conv/tostring_kinds | 10.838 | 17.417 | -37.8% | 1.4% | 0.9% | 2012223 |
| coroutine/resume | 17.843 | 18.633 | -4.2% | 1.4% | 3.5% | 80000200000 |
| coroutine/wrap | 20.603 | 20.130 | +2.3% | 2.0% | 1.8% | 320000400000 |
| ffi/alloc | 16.107 | 16.052 | +0.3% | 1.4% | 0.5% | 2400024000000 |
| ffi/cast | 13.970 | 13.892 | +0.6% | 1.1% | 1.0% | 2000980000000 |
| ffi/copy | 15.094 | 15.168 | -0.5% | 1.3% | 1.0% | 386562440 |
| ffi/copy_big | 15.013 | 15.083 | -0.5% | 1.2% | 1.0% | 49330201 |
| ffi/copy_str | 6.510 | 13.476 | -51.7% | 1.5% | 1.6% | 461363675 |
| ffi/fill | 14.707 | 19.802 | -25.7% | 4.5% | 0.9% | 571492261 |
| ffi/fill_big | 11.371 | 11.301 | +0.6% | 1.9% | 2.6% | 50799146 |
| ffi/memcpy | 18.927 | 19.245 | -1.7% | 1.2% | 1.6% | 120 |
| ffi/string | 10.062 | 17.532 | -42.6% | 4.6% | 13.6% | 335750000 |
| ffi/struct_sum | 14.822 | 14.754 | +0.5% | 1.3% | 1.5% | 1200000000000 |
| ffi/typeof | 16.148 | 16.059 | +0.6% | 0.4% | 0.7% | 54000000 |
| ffi/xof | 16.156 | 16.058 | +0.6% | 2.6% | 1.4% | 192000000 |
| fmt/char | 21.249 | 26.983 | -21.3% | 1.9% | 2.3% | 133997300 |
| fmt/int | 17.715 | 27.734 | -36.1% | 1.2% | 1.8% | 4215240 |
| fmt/str | 21.316 | 21.896 | -2.6% | 1.2% | 1.5% | 18125000 |
| io/flush | 42.561 | 42.666 | -0.2% | 1.7% | 1.2% | 7200000 |
| io/write | 42.171 | 42.338 | -0.4% | 1.3% | 0.8% | 28800000 |
| iter/ipairs | 19.914 | 19.899 | +0.1% | 1.4% | 1.9% | 12500012500000 |
| iter/next | 19.809 | 19.244 | +2.9% | 3.2% | 1.3% | 64000800000 |
| iter/pairs | 21.659 | 21.436 | +1.0% | 4.9% | 2.6% | 400002000000 |
| math/clamp | 15.760 | 20.185 | -21.9% | 1.4% | 0.9% | 604800000 |
| math/ldexp | 8.583 | 54.331 | -84.2% | 3.5% | 1.0% | 920700000 |
| math/pow | 21.784 | 21.284 | +2.3% | 1.1% | 0.3% | 104857500000 |
| math/random | 17.458 | 17.398 | +0.3% | 0.6% | 1.0% | 2001687077 |
| math/round | 21.525 | 21.530 | -0.0% | 0.7% | 0.6% | 96000008000000 |
| math/sqrt | 27.798 | 27.809 | -0.0% | 2.0% | 1.1% | 5329332000 |
| numeric/bit_mix | 25.218 | 25.199 | +0.1% | 0.6% | 0.3% | 377065184 |
| numeric/float_mix | 13.426 | 13.467 | -0.3% | 1.0% | 0.5% | 125000011250000 |
| numeric/int_sum | 13.412 | 13.519 | -0.8% | 0.9% | 1.2% | 400000020000000 |
| oop/arith | 19.795 | 19.671 | +0.6% | 2.9% | 1.2% | 16800000 |
| oop/chain | 12.023 | 12.090 | -0.6% | 1.3% | 0.6% | 60000000 |
| oop/method | 12.912 | 12.942 | -0.2% | 1.2% | 0.6% | 46080028800000 |
| pattern/gmatch | 13.423 | 19.075 | -29.6% | 63.8% | 2.7% | 1200000 |
| pattern/gsub | 11.446 | 20.117 | -43.1% | 51.7% | 2.0% | 1011850 |
| pattern/match | 8.176 | 19.756 | -58.6% | 55.7% | 1.0% | 432700 |
| raw/access | 26.206 | 26.227 | -0.1% | 11.2% | 1.4% | 156000000 |
| raw/equal | 21.431 | 21.251 | +0.8% | 9.5% | 2.2% | 1500000 |
| refl/debug_getmetatable | 26.521 | 26.574 | -0.2% | 1.5% | 0.6% | 21000000 |
| refl/getfenv | 26.785 | 26.856 | -0.3% | 0.9% | 0.7% | 10000110000000 |
| refl/getmetatable | 25.624 | 25.803 | -0.7% | 8.8% | 1.3% | 70000000 |
| refl/setmetatable | 16.099 | 16.070 | +0.2% | 0.6% | 0.8% | 72000042000000 |
| refl/type | 34.110 | 36.320 | -6.1% | 1.4% | 1.0% | 12000000 |
| strfast/byte | 22.522 | 24.037 | -6.3% | 1.3% | 1.1% | 2970000000 |
| strfast/byte_neg | 25.780 | 27.325 | -5.7% | 2.2% | 2.9% | 2376000000 |
| strfast/bytes | 16.253 | 18.098 | -10.2% | 1.0% | 1.2% | 2375992872 |
| strfast/char | 22.712 | 30.705 | -26.0% | 1.2% | 4.1% | 253499944 |
| strfast/rep | 1.109 | 47.344 | -97.7% | 2.8% | 1.0% | 20400000 |
| strfast/rep_sep | 0.823 | 25.765 | -96.8% | 5.5% | 2.0% | 12250000 |
| strfast/sub | 23.987 | 31.871 | -24.7% | 1.1% | 1.6% | 311999980 |
| string/concat | 19.191 | 24.659 | -22.2% | 0.9% | 1.5% | 4735200 |
| string/find | 17.847 | 17.753 | +0.5% | 1.0% | 1.4% | 12000000 |
| string/format | 13.240 | 25.452 | -48.0% | 0.9% | 1.0% | 3866680 |
| strops/lower | 24.467 | 27.916 | -12.4% | 0.6% | 1.3% | 275400000 |
| strops/reverse | 23.517 | 26.885 | -12.5% | 0.7% | 0.7% | 232800000 |
| strops/upper | 24.436 | 27.958 | -12.6% | 0.9% | 1.1% | 198600000 |
| table/alloc_sum | 26.844 | 26.792 | +0.2% | 0.7% | 1.0% | 2000040000000 |
| table/array_sum | 22.005 | 22.017 | -0.1% | 0.9% | 1.6% | 200010000000 |
| table/concat_bounds | 9.947 | 31.316 | -68.2% | 5.9% | 1.5% | 8710800 |
| table/concat_num | 9.983 | 36.820 | -72.9% | 5.3% | 1.4% | 8933580 |
| table/concat_sepnum | 9.672 | 31.169 | -69.0% | 2.3% | 3.7% | 8711440 |
| table/hash_sum | 43.496 | 48.205 | -9.8% | 1.4% | 1.1% | 800400000 |
| table/insert_remove | 7.246 | 37.162 | -80.5% | 1.5% | 2.7% | 360018000200000 |
| table/new | 13.416 | 13.458 | -0.3% | 0.6% | 0.9% | 200000010000000 |
| table/new_var | 0.411 | 24.216 | -98.3% | 3.4% | 2.0% | 180000300000 |
| table/reuse | 28.437 | 28.489 | -0.2% | 1.0% | 1.0% | 14403600000 |
| unpack/spread | 16.322 | 16.191 | +0.8% | 1.3% | 14.3% | 1500057000000 |
| unpack/window | 16.936 | 16.943 | -0.0% | 1.8% | 0.9% | 2941096200000 |

## Phase 68: reuse the probed main hash node in table insertion (2026-12-16)

Table setters (`lj_tab_setinth()`, `lj_tab_setstr()` and the generic
`lj_tab_set()`) already locate the main hash node with `hashnum()`/`hashstr()`/
`hashkey()` and probe its chain for an existing key. On a miss they discarded
that node and called the public `lj_tab_newkey()`, which hashed the same key a
second time before checking for a free slot or Brent rechain. The miss path now
passes the original main node into a static `lj_tab_newkey_node()` helper; the
setters keep the main node in a separate probe pointer while walking
`nextnode()`. The public `lj_tab_newkey()` entry point, used by the JIT IR call,
`lj_meta.c` and `lj_serialize.c`, hashes once and forwards to the same helper.
Brent rechain, collision movement, the `rehashtab()` retry through `lj_tab_set()`
and the key write barrier are unchanged; no hash value or table layout changes.

### Targeted A/B (clean HEAD vs candidate)

Baseline is clean HEAD `85d45e1` built at `/tmp/opencode/base01/src/luajit`
(32-byte path) and candidate at `/tmp/opencode/cand01/src/luajit` (same length),
each with its own sibling `jit/` directory. Interleaved fresh processes under
`taskset -c 2`, alternating build order; each cell is the median wall time.

| Workload | Baseline | Phase 68 | Delta | Paired median | Faster |
| --- | ---: | ---: | ---: | ---: | ---: |
| `keys.lua` scale 30 (string-keyed insert + pairs, 9 pairs) | 1.664753 s | 1.635512 s | **-1.756%** | -1.735% | 8/9 |
| `macro_timed.lua` scale 4 (15 pairs) | 0.981 s | 0.987 s | +0.612% | neutral | - |

The `keys.lua` result and printed checksum `294993392400` are identical on
both builds. The mixed macro workload's long-key insertion phase is a small
fraction of its total and the result is neutral within run-to-run noise.

### Full-suite A/B

Three interleaved `RUNS=5` full-suite reports per build under `taskset -c 2`
(`/tmp/opencode/phase68/{1,2,3}_{base,cand}.md`). All 103 checksums match in
all six reports. Per-round geometric means are -0.128%, +0.121% and +0.302%;
the median-of-three geometric mean is **-0.102%** (totals of medians 1941.530
-> 1938.591 ms, -0.151%), 89/103 rows within ±1% and 100/103 within ±2%, with
median absolute delta 0.198%. The suite contains no isolated new-key setter
loop, so the full-suite geometric mean is neutral; the targeted string-key
insertion workload shows the intended win. `-jv` over the three rounds records
0 aborts on both builds (910 baseline traces vs 912 candidate; the only
difference is `algorithms.lua` in round 1, 69 vs 71).

### Deterministic checks and regression test

* `-jv` on `keys.lua` scale 10: 4 traces and 0 aborts on both builds;
  `-jv` on `bench/table.lua`: 32 traces and 0 aborts on both builds.
* `-jdump=i bench/table.lua`: 954 normalized IR/assembly lines on both builds
  (byte-identical after masking addresses and randomized `HREFK` slot indices;
  two runs of the baseline binary differ only in those same randomized slots).
* New `test/regression/tests/test_table_newkey.lua` (10 assertions) mirrors
  `hashnum()` to build 24 integer keys colliding in a 16-slot table so the
  free-node list and rehash fallback are exercised, then checks overwrites,
  dead-slot reuse, reinsertion, mixed string/integer/float/table/function/
  boolean keys, delete/reinsert gaps and JIT/interpreter parity. It passes on
  both baseline and candidate.
* `./check.sh` exits 0: 76 regression files, unit suite, and external corpus
  504/508 (4 known failures).

## Upstream comparison, phase 68 refresh (2026-12-16)

Refresh run at current HEAD (`85d45e1` plus the phase-68 table-insertion
node reuse). Pristine upstream `b82d612` was built with plain `make` from the
fresh clone; both builds were installed with their own `jit/` directories at
equal-length 27-byte paths (`/tmp/opencode/cu_p68/luajit` and
`/tmp/opencode/up_p68/luajit`). `bench/run_bench.sh` (`RUNS=5`, all 24 files,
103 benchmarks) ran five interleaved rounds per build under `taskset -c 2`,
alternating build order each round; each cell is the median of that build's
five report medians at 3-decimal resolution, and `spread` is the build's own
max-min over the five medians as a percentage of its median.

### Result

- All **103 benchmarks produced the same checksum** on both builds in all 10 reports.
- Geometric mean of ours/upstream: **0.7343 (-26.57%)**.
- Median |delta|: **1.231%**; 50/103 within ±1%, 56/103 within ±2%.
- Total of the 103 medians: 1940.167 ms vs upstream 2447.342 ms (-20.72%).
- The `-jv` trace counts are identical for all 24 benchmark files except
  `strfast.lua`, which records 14 traces on our build vs upstream's 13 in
  rounds 1, 3, 4 and 5 (rounds 2 differs in reverse, ours 13 vs upstream 14);
  round 2 also differs on `algorithms.lua` (ours 69 vs upstream 71). Neither
  build recorded an abort in any of the 10 reports. Over five rounds ours
  records 1518 traces vs upstream 1515.

The headline moves from the post-phase-67 discovery refresh's 0.7351
(-26.49%) to 0.7343 (-26.57%) with the targeted -1.76% table-key insertion
win and refresh-to-refresh host/layout drift (same absolute wall time as
the recent refreshes: totals 1940 vs 2447 ms). The large cumulative gaps
remain the earlier phases' wins; `ffi/memcpy` is in fast mode on both builds
(-1.4%, 19.012 vs 19.286 ms, 0.5%/0.4% spreads), `buffer/putf` reads -4.1%
(21.042 vs 21.943 ms), `iter/next` +1.4% (19.749 vs 19.485 ms, 1.2%/1.2%
spreads), and every row has spreads of 11% or less.

| Benchmark | Ours (ms) | Upstream (ms) | Delta | Ours spread | Upstream spread | Checksum |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| algorithms/comparator_sort | 8.222 | 22.342 | -63.2% | 1.9% | 0.4% | 963484782 |
| algorithms/fib | 34.828 | 34.326 | +1.5% | 1.9% | 2.5% | 25000000 |
| algorithms/matmul | 12.799 | 12.861 | -0.5% | 1.2% | 2.5% | 5212 |
| algorithms/quicksort | 15.874 | 15.970 | -0.6% | 0.7% | 0.9% | 106426113807872 |
| algorithms/search | 20.475 | 20.531 | -0.3% | 0.4% | 1.0% | 59994 |
| algorithms/sieve | 45.242 | 45.517 | -0.6% | 4.1% | 4.6% | 216816 |
| bit/hex | 16.332 | 30.578 | -46.6% | 1.7% | 1.0% | 54308910816 |
| bit/mix | 29.646 | 29.612 | +0.1% | 0.6% | 1.0% | 343364547264 |
| bit/shift | 13.846 | 18.832 | -26.5% | 1.6% | 0.5% | 126242226395 |
| bit64/mix | 20.208 | 20.207 | +0.0% | 0.4% | 0.6% | 37665272586475 |
| bit64/shift | 20.197 | 20.180 | +0.1% | 0.8% | 0.4% | 225781289535667 |
| bit64/tohex | 18.631 | 32.943 | -43.4% | 1.9% | 0.3% | 31621301 |
| buffer/codec | 18.972 | 29.696 | -36.1% | 1.1% | 2.8% | 2565920000 |
| buffer/encbuf | 21.883 | 20.969 | +4.4% | 1.7% | 0.8% | 5002000000 |
| buffer/get | 19.854 | 27.814 | -28.6% | 5.6% | 1.3% | 412000000 |
| buffer/put | 17.639 | 22.039 | -20.0% | 4.2% | 1.2% | 26178776000 |
| buffer/putf | 21.042 | 21.943 | -4.1% | 1.3% | 1.0% | 3608759000 |
| buffer/ref | 22.372 | 22.604 | -1.0% | 2.4% | 1.5% | 337941120 |
| buffer/reserve | 18.190 | 31.868 | -42.9% | 0.7% | 11.7% | 7200012000000 |
| buffer/set | 19.007 | 24.886 | -23.6% | 2.0% | 11.4% | 285525000 |
| buffer/skip | 23.430 | 23.404 | +0.1% | 0.6% | 0.6% | 31992000000 |
| call/assert | 14.563 | 14.518 | +0.3% | 1.1% | 1.0% | 6480032400000 |
| call/pcall | 11.294 | 11.314 | -0.2% | 1.1% | 0.5% | 23520016800000 |
| call/tailcall | 9.711 | 9.690 | +0.2% | 0.4% | 0.3% | 8640007200000 |
| call/vararg | 20.209 | 20.200 | +0.0% | 1.7% | 2.5% | 46080144000000 |
| call/xpcall | 16.144 | 16.137 | +0.0% | 1.1% | 0.9% | 84000000 |
| cdata/arith | 23.999 | 24.022 | -0.1% | 0.3% | 0.8% | 256467208000000 |
| cdata/divmod | 20.096 | 40.407 | -50.3% | 0.9% | 0.5% | 23497125644211 |
| cdata/tonumber | 33.375 | 33.335 | +0.1% | 0.3% | 0.5% | 38388128 |
| closure/iterator | 20.234 | 19.988 | +1.2% | 3.0% | 1.4% | 17280014400000 |
| closure/upvalue | 16.205 | 16.183 | +0.1% | 0.4% | 0.5% | 24000000 |
| conv/tonumber | 18.227 | 32.331 | -43.6% | 0.2% | 1.2% | 450001500000 |
| conv/tostring | 14.969 | 29.214 | -48.8% | 0.4% | 1.0% | 1688895 |
| conv/tostring_kinds | 10.766 | 17.492 | -38.5% | 0.4% | 1.5% | 2012223 |
| coroutine/resume | 17.821 | 18.411 | -3.2% | 0.9% | 1.8% | 80000200000 |
| coroutine/wrap | 20.350 | 20.391 | -0.2% | 3.9% | 3.5% | 320000400000 |
| ffi/alloc | 16.148 | 16.140 | +0.0% | 0.4% | 0.5% | 2400024000000 |
| ffi/cast | 13.953 | 13.917 | +0.3% | 0.6% | 1.2% | 2000980000000 |
| ffi/copy | 15.159 | 15.180 | -0.1% | 0.5% | 1.3% | 386562440 |
| ffi/copy_big | 15.056 | 15.181 | -0.8% | 1.1% | 1.1% | 49330201 |
| ffi/copy_str | 6.476 | 13.466 | -51.9% | 0.8% | 0.9% | 461363675 |
| ffi/fill | 14.269 | 19.841 | -28.1% | 1.2% | 1.1% | 571492261 |
| ffi/fill_big | 11.385 | 11.352 | +0.3% | 0.7% | 1.8% | 50799146 |
| ffi/memcpy | 19.012 | 19.286 | -1.4% | 0.5% | 0.4% | 120 |
| ffi/string | 10.033 | 16.165 | -37.9% | 10.6% | 8.9% | 335750000 |
| ffi/struct_sum | 14.878 | 14.820 | +0.4% | 0.8% | 0.4% | 1200000000000 |
| ffi/typeof | 16.143 | 16.080 | +0.4% | 0.3% | 0.4% | 54000000 |
| ffi/xof | 16.145 | 16.126 | +0.1% | 0.5% | 0.7% | 192000000 |
| fmt/char | 21.214 | 27.130 | -21.8% | 0.8% | 1.2% | 133997300 |
| fmt/int | 17.624 | 27.750 | -36.5% | 0.4% | 2.3% | 4215240 |
| fmt/str | 21.500 | 21.976 | -2.2% | 1.0% | 6.9% | 18125000 |
| io/flush | 42.612 | 42.571 | +0.1% | 1.1% | 1.0% | 7200000 |
| io/write | 42.157 | 42.503 | -0.8% | 2.1% | 1.1% | 28800000 |
| iter/ipairs | 19.777 | 19.951 | -0.9% | 0.5% | 1.3% | 12500012500000 |
| iter/next | 19.749 | 19.485 | +1.4% | 1.2% | 1.2% | 64000800000 |
| iter/pairs | 21.471 | 21.512 | -0.2% | 2.1% | 1.9% | 400002000000 |
| math/clamp | 15.734 | 20.131 | -21.8% | 0.6% | 0.6% | 604800000 |
| math/ldexp | 8.517 | 54.218 | -84.3% | 1.6% | 0.6% | 920700000 |
| math/pow | 21.623 | 21.264 | +1.7% | 0.9% | 0.6% | 104857500000 |
| math/random | 17.410 | 17.424 | -0.1% | 0.7% | 0.6% | 2001687077 |
| math/round | 21.547 | 21.536 | +0.1% | 0.4% | 0.4% | 96000008000000 |
| math/sqrt | 27.819 | 27.828 | -0.0% | 0.5% | 0.3% | 5329332000 |
| numeric/bit_mix | 25.172 | 25.184 | -0.0% | 0.5% | 0.2% | 377065184 |
| numeric/float_mix | 13.499 | 13.479 | +0.1% | 0.9% | 0.4% | 125000011250000 |
| numeric/int_sum | 13.476 | 13.452 | +0.2% | 0.6% | 0.4% | 400000020000000 |
| oop/arith | 19.759 | 19.770 | -0.1% | 0.6% | 1.0% | 16800000 |
| oop/chain | 12.107 | 12.106 | +0.0% | 0.8% | 0.6% | 60000000 |
| oop/method | 12.936 | 12.942 | -0.0% | 0.3% | 0.7% | 46080028800000 |
| pattern/gmatch | 13.225 | 19.105 | -30.8% | 1.8% | 2.1% | 1200000 |
| pattern/gsub | 11.504 | 20.103 | -42.8% | 1.2% | 1.1% | 1011850 |
| pattern/match | 8.262 | 19.692 | -58.0% | 4.5% | 1.1% | 432700 |
| raw/access | 26.158 | 26.102 | +0.2% | 0.8% | 0.4% | 156000000 |
| raw/equal | 21.367 | 21.246 | +0.6% | 0.9% | 1.3% | 1500000 |
| refl/debug_getmetatable | 26.617 | 26.564 | +0.2% | 0.6% | 1.6% | 21000000 |
| refl/getfenv | 26.916 | 26.876 | +0.1% | 0.5% | 0.7% | 10000110000000 |
| refl/getmetatable | 24.801 | 24.006 | +3.3% | 8.3% | 8.9% | 70000000 |
| refl/setmetatable | 16.129 | 16.156 | -0.2% | 0.5% | 0.2% | 72000042000000 |
| refl/type | 34.191 | 36.148 | -5.4% | 0.2% | 0.9% | 12000000 |
| strfast/byte | 22.507 | 24.245 | -7.2% | 1.0% | 1.6% | 2970000000 |
| strfast/byte_neg | 25.427 | 27.379 | -7.1% | 4.7% | 5.3% | 2376000000 |
| strfast/bytes | 16.298 | 18.028 | -9.6% | 0.6% | 0.6% | 2375992872 |
| strfast/char | 22.753 | 31.010 | -26.6% | 1.2% | 2.8% | 253499944 |
| strfast/rep | 1.114 | 47.036 | -97.6% | 1.5% | 0.3% | 20400000 |
| strfast/rep_sep | 0.836 | 25.863 | -96.8% | 5.5% | 0.6% | 12250000 |
| strfast/sub | 24.120 | 31.807 | -24.2% | 7.3% | 4.6% | 311999980 |
| string/concat | 19.124 | 24.512 | -22.0% | 0.7% | 1.8% | 4735200 |
| string/find | 17.939 | 17.927 | +0.1% | 1.8% | 1.1% | 12000000 |
| string/format | 13.182 | 25.653 | -48.6% | 3.3% | 1.5% | 3866680 |
| strops/lower | 24.420 | 27.762 | -12.0% | 0.7% | 1.5% | 275400000 |
| strops/reverse | 23.456 | 26.869 | -12.7% | 0.9% | 0.5% | 232800000 |
| strops/upper | 24.490 | 27.993 | -12.5% | 0.8% | 0.8% | 198600000 |
| table/alloc_sum | 26.931 | 26.843 | +0.3% | 0.4% | 0.5% | 2000040000000 |
| table/array_sum | 22.053 | 22.018 | +0.2% | 0.5% | 1.2% | 200010000000 |
| table/concat_bounds | 10.044 | 31.247 | -67.9% | 2.0% | 1.0% | 8710800 |
| table/concat_num | 10.022 | 36.904 | -72.8% | 5.5% | 0.8% | 8933580 |
| table/concat_sepnum | 9.620 | 31.231 | -69.2% | 1.8% | 1.7% | 8711440 |
| table/hash_sum | 43.669 | 48.143 | -9.3% | 1.1% | 1.0% | 800400000 |
| table/insert_remove | 6.494 | 37.093 | -82.5% | 1.5% | 2.9% | 360018000200000 |
| table/new | 13.468 | 13.456 | +0.1% | 0.7% | 1.1% | 200000010000000 |
| table/new_var | 0.411 | 24.251 | -98.3% | 1.7% | 1.7% | 180000300000 |
| table/reuse | 28.400 | 28.383 | +0.1% | 0.6% | 0.4% | 14403600000 |
| unpack/spread | 16.237 | 16.198 | +0.2% | 0.8% | 1.1% | 1500057000000 |
| unpack/window | 16.970 | 16.972 | -0.0% | 0.8% | 0.3% | 2941096200000 |

## Phase 69: digit-group reverse writers for fixed-width decimal formatting (2026-12-16)

`lj_strfmt_putfxint()` converted decimal integers into its stack buffer two
digits at a time through serial `/100` dependencies. The 32-bit reverse writer
now keeps values below 1e6 on the compact pair loop and hands larger values to
a `LJ_NOINLINE` `strfmt_wdec32revbig()` helper that computes the pair
quotients (`q2`/`q4`/`q6`/`q8`) from `u` independently and emits the 4-, 6- or
8-digit suffix groups from `lj_strfmt_digits2`. The 64-bit writer emits
8-digit groups with a new `strfmt_wdec8zrev()` helper from a 64-bit `/1e8`
loop, then finishes the remaining 32-bit value through `strfmt_wdec32rev()`.
Keeping the >6-digit 32-bit helper out of line was chosen after an all-inline
variant grew `lj_strfmt_putfxint` by 704 bytes and was neutral-to-slower on
mixed 32-bit rows; the out-of-line split preserves the common-path code
footprint while keeping the large 32-bit and 64-bit wins. Zero, signed
prefixes, flags, width/precision, zero suppression, hex/octal conversions and
the 32/64-bit split are unchanged.

### Targeted A/B (clean HEAD vs candidate)

Baseline is clean HEAD `4e94da0` built at `/tmp/opencode/base01/src/luajit`
and candidate at `/tmp/opencode/cand01/src/luajit`, both 31-byte paths with
sibling `jit/` directories. Interleaved fresh processes under `taskset -c 2`,
alternating build order; each cell is the median of 15 pairs.

| Workload | Baseline | Phase 69 | Delta | Paired median | Faster |
| --- | ---: | ---: | ---: | ---: | ---: |
| 64-bit decimal row (`%020u`+`%d`, 64-bit cdata, 50k x 8) | 0.030351 s | 0.027085 s | **-10.76%** | -10.64% | 14/15 |
| 32-bit 9-10 digit row (`%010u`, 1e8..4e9, 200k x 8) | 0.101646 s | 0.098943 s | **-2.66%** | -2.84% | 15/15 |
| 32-bit 7-8 digit row (`%010u`, 1e6..1e8, 300k x 8) | 0.141822 s | 0.137923 s | **-2.75%** | -2.64% | 15/15 |
| mixed six-`putfxint` row (`%08d|%x|%X|%#06x|%-8d|%.5d`) | 0.034342 s | 0.034154 s | **-0.55%** | -0.78% | 14/15 |
| macro format row (`%06d:%s:%.2f:%x`, 20k x 40) | 0.099966 s | 0.100108 s | +0.14% | +0.11% | 7/15 |

All five probes print identical checksums on both builds (`15800000`,
`16000000`, `24000000`, `13538550`, `21114720`). The macro format row is
neutral: `%s`, `%.2f` and hex dominate it and its decimal arguments are mostly
six digits or fewer, while the win is concentrated in longer decimal fields.
Eleven interleaved `bench/fmt.lua` pairs read `fmt/int` 16.973 -> 16.991 ms
(+0.11%, paired +0.08%, 5/11), `fmt/char` +0.41% (paired -0.08%) and
`fmt/str` +1.18% (paired +0.91%, 4/11); `fmt/str` does not call `putfxint` and
the full-suite medians below stay within +0.15% for all three rows.

### Full-suite A/B

Three interleaved `RUNS=5` full-suite reports per build under `taskset -c 2`
(`/tmp/opencode/phase69/{1,2,3}_{base,cand}.md`). All 103 checksums match in
all six reports. Per-round geometric means are -0.085%, +0.088% and -0.077%;
the median-of-three geometric mean is **-0.058%** (totals of medians 2342.065
-> 2339.971 ms, -0.089%), 97/103 rows within ±1% and 100/103 within ±2%, with
median absolute delta 0.110%. `fmt/int` is +0.14%, `fmt/str` +0.15%,
`fmt/char` -0.22%, `string/format` +0.47% and `buffer/putf` -0.35%; the only
large row shift is layout noise (`refl/getmetatable` -9.4%). The suite has no
isolated long-decimal format row, so the full-suite geometric mean is neutral;
the targeted 32-bit/64-bit decimal probes show the intended win. `-jv` over
the three rounds records 0 aborts on both builds; both record 304 traces in
rounds 1 and 3, and in round 2 the candidate records 303 vs baseline 304
only because `strfast.lua` reports 13 vs 14 traces (known jitter).

### Deterministic checks and regression test

* `-jv bench/fmt.lua`: 6 traces and 0 aborts on both builds.
* `-jdump=i bench/fmt.lua`: 287 lines on both builds; masking addresses,
  randomized `HREFK` slot indices and `BENCH` timing lines leaves a
  byte-identical zero-line diff.
* New `test/regression/tests/test_fmt_dec_groups.lua` (4 assertions over a
  981-case format/value grid) checks the 1e4/1e6/1e8 boundaries, signed and
  unsigned 32-bit edges, 64-bit cdata up to `UINT64_MAX` and `INT64_MIN`,
  zero precision/sign suppression, flags/width/precision, and JIT/interpreter
  parity with a traced loop. It passes on both baseline and candidate, as
  does the existing `test_fmt_int.lua` (54 assertions).
* `./check.sh` exits 0: 77 regression files, unit suite, external corpus
  504/508 (4 known failures).

## Upstream comparison, phase 69 refresh (2026-12-16)

Refresh run at current HEAD (`4e94da0` plus the phase-69 decimal writer).
Pristine upstream `b82d612` was built with plain `make` from the fresh clone;
both builds were installed with their own `jit/` directories at equal-length
27-byte paths (`/tmp/opencode/cu_p69/luajit` and
`/tmp/opencode/up_p69/luajit`). `bench/run_bench.sh` (`RUNS=5`, all 24 files,
103 benchmarks) ran five interleaved rounds per build under `taskset -c 2`,
alternating build order each round; each cell is the median of that build's
five report medians at 3-decimal resolution, and `spread` is the build's own
max-min over the five medians as a percentage of its median.

### Result

- All **103 benchmarks produced the same checksum** on both builds in all 10 reports.
- Geometric mean of ours/upstream: **0.7483 (-25.17%)**.
- Median |delta|: **0.445%**; 55/103 within ±1%, 55/103 within ±2%.
- Total of the 103 medians: 2338.000 ms vs upstream 2820.952 ms (-17.12%).
- The `-jv` trace counts are identical for all 24 benchmark files except
  `strfast.lua`, which records 14 traces on our build vs upstream's 13 in
  rounds 1, 3 and 5 (equal in rounds 2 and 4). Our build records **0 aborts
  in all 10 reports** (1518 traces over five rounds); upstream records one
  abort in round 4: `buffer.lua` 1 abort, `error thrown or hook called
  during recording at buffer.lua:108` (both builds still record 21 traces
  for that file), with 1515 traces over five rounds.

The headline moves from the phase-68 refresh's 0.7343 (-26.57%) to 0.7483
(-25.17%) with the phase-69 format win and refresh-to-refresh host/layout
drift; absolute wall time is ~20% higher than the prior refresh on both
builds (totals 2338 vs 2821 ms, compared with 1940 vs 2447 ms at phase 68),
so the host was slower during this run. `buffer/putf` is now -11.5% (23.504
vs 26.566 ms, 1.2%/0.2% spreads), `iter/next` +0.9% (21.323 vs 21.136 ms,
0.4%/0.5% spreads), `fmt/int` -36.2% (17.112 vs 26.804 ms, 0.5%/1.1%
spreads), and the invocation-layout canary `ffi/memcpy` reads +2.5% (23.462
vs 22.894 ms, 3.2%/0.2% spreads). Every row has spreads of 14.4% or less.

| Benchmark | Ours (ms) | Upstream (ms) | Delta | Ours spread | Upstream spread | Checksum |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| algorithms/comparator_sort | 9.008 | 22.118 | -59.3% | 6.1% | 3.8% | 963484782 |
| algorithms/fib | 41.138 | 41.154 | -0.0% | 0.3% | 0.3% | 25000000 |
| algorithms/matmul | 17.195 | 17.055 | +0.8% | 7.3% | 1.4% | 5212 |
| algorithms/quicksort | 19.829 | 19.765 | +0.3% | 1.1% | 2.8% | 106426113807872 |
| algorithms/search | 27.804 | 27.822 | -0.1% | 0.1% | 0.3% | 59994 |
| algorithms/sieve | 33.465 | 34.283 | -2.4% | 5.5% | 7.8% | 216816 |
| bit/hex | 15.799 | 30.056 | -47.4% | 0.7% | 0.7% | 54308910816 |
| bit/mix | 33.002 | 32.983 | +0.1% | 0.4% | 0.1% | 343364547264 |
| bit/shift | 14.261 | 29.520 | -51.7% | 0.6% | 0.1% | 126242226395 |
| bit64/mix | 31.642 | 31.646 | -0.0% | 0.1% | 0.3% | 37665272586475 |
| bit64/shift | 31.640 | 31.642 | -0.0% | 0.1% | 0.0% | 225781289535667 |
| bit64/tohex | 18.415 | 32.636 | -43.6% | 0.8% | 0.9% | 31621301 |
| buffer/codec | 17.729 | 28.731 | -38.3% | 1.0% | 8.4% | 2565920000 |
| buffer/encbuf | 26.144 | 24.881 | +5.1% | 4.6% | 1.2% | 5002000000 |
| buffer/get | 22.869 | 36.889 | -38.0% | 5.9% | 1.2% | 412000000 |
| buffer/put | 23.685 | 26.264 | -9.8% | 0.3% | 0.3% | 26178776000 |
| buffer/putf | 23.504 | 26.566 | -11.5% | 1.2% | 0.2% | 3608759000 |
| buffer/ref | 36.053 | 35.964 | +0.2% | 2.3% | 1.2% | 337941120 |
| buffer/reserve | 26.478 | 37.088 | -28.6% | 0.2% | 5.6% | 7200012000000 |
| buffer/set | 22.264 | 32.772 | -32.1% | 1.5% | 2.5% | 285525000 |
| buffer/skip | 22.680 | 22.724 | -0.2% | 0.1% | 0.2% | 31992000000 |
| call/assert | 22.780 | 22.780 | +0.0% | 0.1% | 0.1% | 6480032400000 |
| call/pcall | 18.464 | 18.445 | +0.1% | 0.2% | 0.3% | 23520016800000 |
| call/tailcall | 19.163 | 19.163 | +0.0% | 0.5% | 0.5% | 8640007200000 |
| call/vararg | 23.645 | 23.625 | +0.1% | 0.3% | 0.1% | 46080144000000 |
| call/xpcall | 25.304 | 25.296 | +0.0% | 0.1% | 0.4% | 84000000 |
| cdata/arith | 23.713 | 23.805 | -0.4% | 0.2% | 0.3% | 256467208000000 |
| cdata/divmod | 14.799 | 29.568 | -49.9% | 0.6% | 0.2% | 23497125644211 |
| cdata/tonumber | 28.116 | 28.129 | -0.0% | 0.4% | 0.1% | 38388128 |
| closure/iterator | 20.362 | 20.367 | -0.0% | 0.2% | 0.2% | 17280014400000 |
| closure/upvalue | 25.342 | 25.342 | +0.0% | 0.1% | 0.1% | 24000000 |
| conv/tonumber | 17.544 | 32.372 | -45.8% | 0.4% | 0.2% | 450001500000 |
| conv/tostring | 14.485 | 28.800 | -49.7% | 0.6% | 0.3% | 1688895 |
| conv/tostring_kinds | 11.306 | 18.368 | -38.4% | 0.4% | 0.4% | 2012223 |
| coroutine/resume | 24.002 | 23.990 | +0.1% | 14.4% | 3.8% | 80000200000 |
| coroutine/wrap | 23.504 | 23.459 | +0.2% | 2.8% | 2.9% | 320000400000 |
| ffi/alloc | 25.318 | 25.303 | +0.1% | 0.1% | 0.1% | 2400024000000 |
| ffi/cast | 21.589 | 21.583 | +0.0% | 0.2% | 0.3% | 2000980000000 |
| ffi/copy | 20.763 | 20.853 | -0.4% | 0.6% | 0.3% | 386562440 |
| ffi/copy_big | 18.677 | 18.821 | -0.8% | 0.7% | 1.0% | 49330201 |
| ffi/copy_str | 7.404 | 21.087 | -64.9% | 0.1% | 0.1% | 461363675 |
| ffi/fill | 16.525 | 21.221 | -22.1% | 0.1% | 0.2% | 571492261 |
| ffi/fill_big | 19.266 | 19.274 | -0.0% | 0.9% | 0.4% | 50799146 |
| ffi/memcpy | 23.462 | 22.894 | +2.5% | 3.2% | 0.2% | 120 |
| ffi/string | 12.715 | 18.900 | -32.7% | 0.5% | 2.1% | 335750000 |
| ffi/struct_sum | 20.211 | 20.215 | -0.0% | 0.2% | 0.3% | 1200000000000 |
| ffi/typeof | 25.304 | 25.323 | -0.1% | 0.1% | 0.2% | 54000000 |
| ffi/xof | 25.306 | 25.299 | +0.0% | 0.1% | 0.2% | 192000000 |
| fmt/char | 23.383 | 24.761 | -5.6% | 1.2% | 1.2% | 133997300 |
| fmt/int | 17.112 | 26.804 | -36.2% | 0.5% | 1.1% | 4215240 |
| fmt/str | 23.849 | 24.447 | -2.4% | 1.9% | 0.3% | 18125000 |
| io/flush | 50.694 | 50.707 | -0.0% | 0.2% | 0.3% | 7200000 |
| io/write | 48.530 | 48.591 | -0.1% | 0.2% | 0.3% | 28800000 |
| iter/ipairs | 26.475 | 26.503 | -0.1% | 0.2% | 0.3% | 12500012500000 |
| iter/next | 21.323 | 21.136 | +0.9% | 0.4% | 0.5% | 64000800000 |
| iter/pairs | 22.690 | 22.715 | -0.1% | 0.6% | 0.3% | 400002000000 |
| math/clamp | 15.667 | 31.645 | -50.5% | 0.6% | 0.1% | 604800000 |
| math/ldexp | 9.123 | 25.317 | -64.0% | 0.2% | 0.1% | 920700000 |
| math/pow | 20.826 | 20.819 | +0.0% | 0.3% | 0.8% | 104857500000 |
| math/random | 20.216 | 20.273 | -0.3% | 1.0% | 0.5% | 2001687077 |
| math/round | 34.200 | 34.171 | +0.1% | 0.5% | 0.3% | 96000008000000 |
| math/sqrt | 38.194 | 38.198 | -0.0% | 0.0% | 0.1% | 5329332000 |
| numeric/bit_mix | 26.367 | 26.372 | -0.0% | 0.0% | 0.1% | 377065184 |
| numeric/float_mix | 24.600 | 24.596 | +0.0% | 0.0% | 0.1% | 125000011250000 |
| numeric/int_sum | 21.920 | 21.831 | +0.4% | 0.2% | 0.7% | 400000020000000 |
| oop/arith | 17.727 | 17.759 | -0.2% | 0.1% | 0.2% | 16800000 |
| oop/chain | 18.986 | 18.986 | +0.0% | 0.1% | 0.1% | 60000000 |
| oop/method | 20.263 | 20.265 | -0.0% | 0.1% | 0.1% | 46080028800000 |
| pattern/gmatch | 13.748 | 19.774 | -30.5% | 1.7% | 1.8% | 1200000 |
| pattern/gsub | 12.117 | 20.304 | -40.3% | 0.8% | 0.6% | 1011850 |
| pattern/match | 7.327 | 19.394 | -62.2% | 6.2% | 0.7% | 432700 |
| raw/access | 22.787 | 22.705 | +0.4% | 0.4% | 0.9% | 156000000 |
| raw/equal | 20.713 | 20.706 | +0.0% | 0.3% | 0.8% | 1500000 |
| refl/debug_getmetatable | 27.774 | 27.651 | +0.4% | 1.0% | 1.0% | 21000000 |
| refl/getfenv | 42.178 | 42.173 | +0.0% | 0.1% | 0.0% | 10000110000000 |
| refl/getmetatable | 29.258 | 29.244 | +0.0% | 9.5% | 12.1% | 70000000 |
| refl/setmetatable | 25.325 | 25.316 | +0.0% | 0.3% | 0.1% | 72000042000000 |
| refl/type | 40.204 | 41.081 | -2.1% | 0.1% | 0.0% | 12000000 |
| strfast/byte | 31.757 | 32.796 | -3.2% | 0.1% | 0.2% | 2970000000 |
| strfast/byte_neg | 29.669 | 30.655 | -3.2% | 0.2% | 0.2% | 2376000000 |
| strfast/bytes | 25.724 | 26.728 | -3.8% | 0.3% | 0.3% | 2375992872 |
| strfast/char | 26.289 | 28.956 | -9.2% | 0.7% | 0.3% | 253499944 |
| strfast/rep | 1.335 | 35.313 | -96.2% | 0.5% | 0.8% | 20400000 |
| strfast/rep_sep | 0.886 | 19.022 | -95.3% | 9.9% | 0.3% | 12250000 |
| strfast/sub | 25.986 | 37.910 | -31.5% | 1.2% | 0.9% | 311999980 |
| string/concat | 18.764 | 24.885 | -24.6% | 0.5% | 0.8% | 4735200 |
| string/find | 20.557 | 22.189 | -7.4% | 0.4% | 2.0% | 12000000 |
| string/format | 13.498 | 26.304 | -48.7% | 1.9% | 1.0% | 3866680 |
| strops/lower | 26.202 | 28.404 | -7.8% | 0.1% | 0.2% | 275400000 |
| strops/reverse | 24.888 | 26.142 | -4.8% | 0.6% | 1.4% | 232800000 |
| strops/upper | 26.189 | 28.226 | -7.2% | 0.5% | 0.4% | 198600000 |
| table/alloc_sum | 42.182 | 42.178 | +0.0% | 0.0% | 0.1% | 2000040000000 |
| table/array_sum | 31.904 | 31.919 | -0.0% | 0.3% | 0.2% | 200010000000 |
| table/concat_bounds | 12.243 | 37.063 | -67.0% | 0.7% | 1.5% | 8710800 |
| table/concat_num | 12.158 | 44.397 | -72.6% | 2.5% | 0.7% | 8933580 |
| table/concat_sepnum | 12.023 | 37.144 | -67.6% | 1.9% | 0.3% | 8711440 |
| table/hash_sum | 40.608 | 42.238 | -3.9% | 2.1% | 1.0% | 800400000 |
| table/insert_remove | 7.116 | 31.459 | -77.4% | 0.4% | 1.1% | 360018000200000 |
| table/new | 21.094 | 21.090 | +0.0% | 0.1% | 0.1% | 200000010000000 |
| table/new_var | 0.655 | 25.849 | -97.5% | 0.2% | 1.4% | 180000300000 |
| table/reuse | 27.103 | 27.102 | +0.0% | 0.1% | 0.6% | 14403600000 |
| unpack/spread | 25.334 | 25.321 | +0.1% | 0.1% | 0.2% | 1500057000000 |
| unpack/window | 26.587 | 26.577 | +0.0% | 0.1% | 0.0% | 2941096200000 |

## Phase 70: prefetched next-group string-sweep chain heads and unchanged-head store skip (2026-12-16)

The string sweep in `gc_onestep()` already loaded four chain heads per loop
iteration and kept the phase-64 within-chain `GC_PREFETCH(next)`, but the
first node of each chain is still a random access that misses when four
chains are swept one after another. This iteration prefetches the first
node of each four-chain group before the group is swept: the first group's
four heads are prefetched before the loop, and while sweeping a group the
next group's four heads are prefetched from their buckets. A new
`GC_PREFETCH_HOT(p)` wrapper uses `__builtin_prefetch((const void *)(p), 0, 3)`
for these heads, since they are consumed within a few hundred cycles, while
phase 64's within-chain `GC_PREFETCH(next)` keeps its locality-1 hint. Empty
buckets prefetch address zero, which the prefetch instruction treats as a
no-op; avoiding a conditional around each prefetch keeps the hot loop small.

In `gc_sweepstr()`, the chain head is now written back only when at least one
node in the chain died (`gcrefu(q) != (u & ~(uintptr_t)1)`), since otherwise
the relinked list is the same value the bucket already holds. The hashalg
low-bit marker, `LJ_STR_MAXCOLL`, rehash-chain marking and resize `newsecond`
handling are unchanged, as are phase 64's within-chain prefetch and phase 61's
`GCSWEEPSTRMAX` batching and `GCSWEEPCOST` accounting.

Variants measured on the focused GC probe below: a locality-1 prefetch of the
current four heads alone moved the probe -3.2% to -4.3%, adding the next-group
prefetches moved it -4.8% to -5.8%, prefetching a second group ahead regressed
+0.7%, and switching the heads to the locality-3 hint took the probe to
-12% to -13%. Skipping the unchanged head store contributes about another
-0.5% to -1.1% on the probe and macro.

### Targeted A/B (clean HEAD vs candidate)

Baseline is clean HEAD (`c84061e`) built at `/tmp/opencode/base01/src/luajit`
and candidate at `/tmp/opencode/cand01/src/luajit`, both 31-byte paths with
sibling `jit/` directories. Fresh processes ran interleaved under
`setarch x86_64 -R`, alternating build order; each cell is the median of the
listed pairs. The macro workload encodes/decodes JSON-ish data with keyed
tables and string churn; `gcprobe` interns 120,000 live keys and runs 200 full
`collectgarbage("collect")` cycles, printing an identical checksum on both
builds.

| Workload | Baseline | Phase 70 | Delta | Paired median | Faster |
| --- | ---: | ---: | ---: | ---: | ---: |
| gcprobe (120k live intern keys, 200 full collects) | 0.5778 s | 0.5037 s | **-12.82%** | -12.30% | 12/12 |
| macro JSON/keyed/string workload | 1.7228 s | 1.7065 s | **-0.95%** | -1.17% | 7/10 |

### Full-suite A/B

Three interleaved `RUNS=5` full-suite reports per build (`/tmp/opencode/fs_final2`
`{1,2,3}_{base,cand}.md`; baseline and candidate at 31-byte paths). All 103
checksums match in all six reports. Per-round geometric means are +0.051%,
+0.025% and -0.030%; the median-of-three geometric mean is **+0.019%**
(totals of medians 1818.152 -> 1817.489 ms, -0.036%), 96/103 rows within ±1%
and 97/103 within ±2%, median absolute delta 0.109%. The suite is JIT-dominated
and mostly allocation-free, so the sweep win is neutral overall; layout-noise
rows are `pattern/match` +5.5% and `table/insert_remove` +3.7%. A separate
rebuild at a 32-byte path (`/tmp/opencode/final01`, three rounds) read +0.297%
geometric mean with the documented `ffi/memcpy` invocation-layout flip (+27.3%),
confirming that run was path-layout drift rather than the sweep change.

### Deterministic checks and regression test

* `-jv bench/table.lua`: 32 traces and 0 aborts on both builds.
* `-jv` on the focused GC probe: 4 traces and 0 aborts on both builds.
* `-jdump=i` on the focused GC probe: 170 lines on both builds; masking
  addresses and numbers leaves a byte-identical diff.
* New `test/regression/tests/test_gc_sweep_prefetch_heads.lua` (51 assertions)
  exercises dense partially dead chains across four-chain group boundaries,
  sparse tables with all-empty groups (zero-address prefetches), weak-key and
  weak-value clearing in the same cycle, incremental 16-chain batches, dead
  string reclamation and JIT/interpreter parity. It passes on both baseline and
  candidate, as do `test_gc_sweepstr.lua`, `test_gcweak.lua` and
  `test_strintern.lua`.
* `./check.sh` exits 0: 78 regression files, unit suite, external corpus
  504/508 (4 known failures).

## Upstream comparison, phase 70 refresh (2026-12-16)

Refresh run at current HEAD (`c84061e` plus the phase-70 sweep changes).
Pristine upstream `b82d612` was built with plain `make` from the fresh clone;
both builds were installed with their own `jit/` directories at equal-length
27-byte paths (`/tmp/opencode/cu_p70/luajit` and
`/tmp/opencode/up_p70/luajit`). `bench/run_bench.sh` (`RUNS=5`, all 24 files,
103 benchmarks) ran five interleaved rounds per build under `taskset -c 2`,
alternating build order each round; each cell is the median of that build's
five report medians at 3-decimal resolution, and `spread` is the build's own
max-min over the five medians as a percentage of its median.

### Result

- All **103 benchmarks produced the same checksum** on both builds in all 10 reports.
- Geometric mean of ours/upstream: **0.7501 (-24.99%)**.
- Median |delta|: **1.540%**; 49/103 within ±1%, 55/103 within ±2%.
- Total of the 103 medians: 1815.035 ms vs upstream 2183.798 ms (-16.89%).
- The `-jv` trace counts are identical for all 24 benchmark files except
  `strfast.lua`, which records 14 traces on our build vs upstream's 13 in all
  five rounds; upstream also records 69 vs our 71 traces for `algorithms.lua`
  in round 2 and 12 vs our 13 for `raw.lua` in round 3 (known jitter). Our
  build records **304 traces and 0 aborts in all five rounds** (1520 traces
  total); upstream records 301-303 traces per round (1512 total) with **0
  aborts in all 10 reports**.

The headline moves only from the phase-69 refresh's 0.7483 (-25.17%) to
0.7501 (-24.99%), with absolute wall time lower on both builds (totals 1815
vs 2184 ms, compared with 2338 vs 2821 ms at phase 69), so this refresh saw a
faster host. The median absolute delta is wider (1.540% vs 0.445%) because six
near-zero rows drifted into the 1-2% band (`buffer/ref` +1.6%, `ffi/copy_big`
-1.5%, `ffi/fill_big` +1.3%, `ffi/memcpy` +1.6%, `iter/next` +1.2%,
`math/pow` -1.8%); the large wins and the overall geometric mean are stable.
`buffer/putf` is -14.5% (17.675 vs 20.677 ms, 0.6%/0.3% spreads),
`iter/next` +1.2% (16.626 vs 16.425 ms, 0.2%/0.9% spreads), `fmt/int` -36.4%
(13.271 vs 20.867 ms, 0.4%/1.8% spreads), and the invocation-layout canary
`ffi/memcpy` reads +1.6% (18.173 vs 17.894 ms, 0.2%/0.3% spreads). The
largest regression is `buffer/encbuf` +9.9% (21.031 vs 19.143 ms, 3.4%/5.5%
spreads), followed by `refl/getmetatable` +8.8% (24.778 vs 22.773 ms,
9.6%/10.3% spreads). Every row has spread at most 23.1% on our build
(`ffi/fill_big` with one outlier round; all others <=9.6%) and at most 10.3%
upstream.

| Benchmark | Ours (ms) | Upstream (ms) | Delta | Ours spread | Upstream spread | Checksum |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| algorithms/comparator_sort | 7.028 | 17.720 | -60.3% | 3.3% | 1.9% | 963484782 |
| algorithms/fib | 31.950 | 31.945 | +0.0% | 0.4% | 0.2% | 25000000 |
| algorithms/matmul | 13.396 | 13.302 | +0.7% | 2.0% | 4.5% | 5212 |
| algorithms/quicksort | 15.303 | 15.325 | -0.1% | 2.4% | 0.6% | 106426113807872 |
| algorithms/search | 21.561 | 21.551 | +0.0% | 0.1% | 0.1% | 59994 |
| algorithms/sieve | 27.068 | 27.135 | -0.2% | 2.3% | 0.7% | 216816 |
| bit/hex | 12.212 | 23.409 | -47.8% | 0.5% | 0.8% | 54308910816 |
| bit/mix | 25.744 | 25.757 | -0.1% | 0.2% | 0.1% | 343364547264 |
| bit/shift | 11.162 | 22.904 | -51.3% | 0.6% | 0.0% | 126242226395 |
| bit64/mix | 24.552 | 24.549 | +0.0% | 0.1% | 0.1% | 37665272586475 |
| bit64/shift | 24.835 | 24.828 | +0.0% | 0.4% | 0.2% | 225781289535667 |
| bit64/tohex | 14.151 | 25.358 | -44.2% | 1.5% | 0.3% | 31621301 |
| buffer/codec | 13.765 | 22.578 | -39.0% | 0.9% | 7.6% | 2565920000 |
| buffer/encbuf | 21.031 | 19.143 | +9.9% | 3.4% | 5.5% | 5002000000 |
| buffer/get | 17.733 | 26.513 | -33.1% | 0.4% | 1.1% | 412000000 |
| buffer/put | 18.401 | 20.379 | -9.7% | 0.2% | 0.3% | 26178776000 |
| buffer/putf | 17.675 | 20.677 | -14.5% | 0.6% | 0.3% | 3608759000 |
| buffer/ref | 28.336 | 27.896 | +1.6% | 1.6% | 1.1% | 337941120 |
| buffer/reserve | 20.577 | 28.818 | -28.6% | 0.3% | 2.4% | 7200012000000 |
| buffer/set | 17.206 | 24.748 | -30.5% | 2.0% | 2.1% | 285525000 |
| buffer/skip | 17.627 | 17.644 | -0.1% | 0.2% | 0.1% | 31992000000 |
| call/assert | 17.671 | 17.668 | +0.0% | 0.1% | 0.1% | 6480032400000 |
| call/pcall | 14.263 | 14.280 | -0.1% | 0.7% | 0.5% | 23520016800000 |
| call/tailcall | 14.877 | 14.862 | +0.1% | 0.7% | 0.3% | 8640007200000 |
| call/vararg | 18.358 | 18.348 | +0.1% | 0.1% | 0.0% | 46080144000000 |
| call/xpcall | 20.188 | 20.191 | -0.0% | 0.2% | 0.1% | 84000000 |
| cdata/arith | 18.360 | 18.462 | -0.6% | 0.2% | 0.1% | 256467208000000 |
| cdata/divmod | 11.483 | 22.945 | -50.0% | 0.1% | 0.1% | 23497125644211 |
| cdata/tonumber | 21.822 | 21.828 | -0.0% | 0.1% | 0.3% | 38388128 |
| closure/iterator | 15.811 | 15.791 | +0.1% | 0.2% | 0.2% | 17280014400000 |
| closure/upvalue | 19.662 | 19.662 | +0.0% | 0.0% | 0.1% | 24000000 |
| conv/tonumber | 13.615 | 25.185 | -45.9% | 0.6% | 0.4% | 450001500000 |
| conv/tostring | 11.212 | 22.392 | -49.9% | 0.4% | 0.4% | 1688895 |
| conv/tostring_kinds | 8.734 | 14.220 | -38.6% | 0.9% | 0.3% | 2012223 |
| coroutine/resume | 17.802 | 18.507 | -3.8% | 1.6% | 6.3% | 80000200000 |
| coroutine/wrap | 18.221 | 18.292 | -0.4% | 1.4% | 2.9% | 320000400000 |
| ffi/alloc | 19.629 | 19.631 | -0.0% | 0.1% | 0.1% | 2400024000000 |
| ffi/cast | 16.773 | 16.764 | +0.1% | 0.2% | 0.2% | 2000980000000 |
| ffi/copy | 16.143 | 16.161 | -0.1% | 2.3% | 1.0% | 386562440 |
| ffi/copy_big | 15.471 | 15.713 | -1.5% | 2.2% | 2.0% | 49330201 |
| ffi/copy_str | 5.743 | 16.364 | -64.9% | 0.6% | 0.1% | 461363675 |
| ffi/fill | 12.829 | 16.486 | -22.2% | 0.1% | 0.2% | 571492261 |
| ffi/fill_big | 15.510 | 15.316 | +1.3% | 23.1% | 1.2% | 50799146 |
| ffi/memcpy | 18.173 | 17.894 | +1.6% | 0.2% | 0.3% | 120 |
| ffi/string | 9.846 | 13.657 | -27.9% | 0.2% | 1.3% | 335750000 |
| ffi/struct_sum | 15.795 | 15.755 | +0.3% | 0.4% | 0.2% | 1200000000000 |
| ffi/typeof | 19.632 | 19.634 | -0.0% | 0.1% | 0.1% | 54000000 |
| ffi/xof | 19.637 | 19.630 | +0.0% | 0.1% | 0.0% | 192000000 |
| fmt/char | 18.156 | 19.789 | -8.3% | 0.6% | 2.0% | 133997300 |
| fmt/int | 13.271 | 20.867 | -36.4% | 0.4% | 1.8% | 4215240 |
| fmt/str | 17.543 | 18.873 | -7.0% | 0.6% | 0.4% | 18125000 |
| io/flush | 35.407 | 35.395 | +0.0% | 0.2% | 2.0% | 7200000 |
| io/write | 38.484 | 38.418 | +0.2% | 0.3% | 1.8% | 28800000 |
| iter/ipairs | 20.545 | 20.537 | +0.0% | 0.3% | 0.1% | 12500012500000 |
| iter/next | 16.626 | 16.425 | +1.2% | 0.2% | 0.9% | 64000800000 |
| iter/pairs | 17.560 | 17.610 | -0.3% | 0.2% | 0.3% | 400002000000 |
| math/clamp | 12.158 | 24.545 | -50.5% | 0.8% | 0.0% | 604800000 |
| math/ldexp | 7.078 | 19.639 | -64.0% | 0.2% | 0.1% | 920700000 |
| math/pow | 16.506 | 16.800 | -1.8% | 0.2% | 0.2% | 104857500000 |
| math/random | 15.739 | 15.687 | +0.3% | 0.6% | 1.1% | 2001687077 |
| math/round | 26.460 | 26.453 | +0.0% | 0.0% | 0.0% | 96000008000000 |
| math/sqrt | 29.649 | 29.653 | -0.0% | 0.0% | 0.0% | 5329332000 |
| numeric/bit_mix | 20.457 | 20.452 | +0.0% | 0.1% | 0.0% | 377065184 |
| numeric/float_mix | 19.085 | 19.085 | +0.0% | 0.0% | 0.2% | 125000011250000 |
| numeric/int_sum | 16.981 | 16.971 | +0.1% | 1.6% | 1.6% | 400000020000000 |
| oop/arith | 13.752 | 13.760 | -0.1% | 0.1% | 0.2% | 16800000 |
| oop/chain | 14.723 | 14.725 | -0.0% | 0.0% | 0.1% | 60000000 |
| oop/method | 15.727 | 15.718 | +0.1% | 0.1% | 0.1% | 46080028800000 |
| pattern/gmatch | 10.690 | 14.916 | -28.3% | 1.1% | 0.7% | 1200000 |
| pattern/gsub | 9.353 | 15.502 | -39.7% | 1.1% | 1.2% | 1011850 |
| pattern/match | 5.702 | 15.116 | -62.3% | 5.9% | 0.4% | 432700 |
| raw/access | 17.634 | 17.631 | +0.0% | 0.3% | 0.4% | 156000000 |
| raw/equal | 15.998 | 16.015 | -0.1% | 0.3% | 0.6% | 1500000 |
| refl/debug_getmetatable | 21.420 | 21.538 | -0.5% | 1.3% | 0.6% | 21000000 |
| refl/getfenv | 32.886 | 32.902 | -0.0% | 0.1% | 0.1% | 10000110000000 |
| refl/getmetatable | 24.778 | 22.773 | +8.8% | 9.6% | 10.3% | 70000000 |
| refl/setmetatable | 19.641 | 19.632 | +0.0% | 0.1% | 0.1% | 72000042000000 |
| refl/type | 31.204 | 31.926 | -2.3% | 0.2% | 0.4% | 12000000 |
| strfast/byte | 24.637 | 25.428 | -3.1% | 0.1% | 0.1% | 2970000000 |
| strfast/byte_neg | 23.002 | 23.807 | -3.4% | 0.1% | 0.4% | 2376000000 |
| strfast/bytes | 19.917 | 20.721 | -3.9% | 0.4% | 0.3% | 2375992872 |
| strfast/char | 20.372 | 22.141 | -8.0% | 0.4% | 0.4% | 253499944 |
| strfast/rep | 1.036 | 26.945 | -96.2% | 0.1% | 0.3% | 20400000 |
| strfast/rep_sep | 0.670 | 14.668 | -95.4% | 6.7% | 0.3% | 12250000 |
| strfast/sub | 20.248 | 27.953 | -27.6% | 1.5% | 1.0% | 311999980 |
| string/concat | 14.980 | 19.470 | -23.1% | 0.9% | 1.1% | 4735200 |
| string/find | 14.811 | 15.380 | -3.7% | 0.1% | 3.9% | 12000000 |
| string/format | 10.579 | 20.451 | -48.3% | 1.3% | 1.1% | 3866680 |
| strops/lower | 20.332 | 22.127 | -8.1% | 0.2% | 0.5% | 275400000 |
| strops/reverse | 19.305 | 21.074 | -8.4% | 0.1% | 0.3% | 232800000 |
| strops/upper | 20.330 | 22.123 | -8.1% | 0.2% | 0.2% | 198600000 |
| table/alloc_sum | 32.727 | 32.726 | +0.0% | 0.1% | 0.1% | 2000040000000 |
| table/array_sum | 24.736 | 24.756 | -0.1% | 0.2% | 0.3% | 200010000000 |
| table/concat_bounds | 9.483 | 28.413 | -66.6% | 3.6% | 1.6% | 8710800 |
| table/concat_num | 9.353 | 34.442 | -72.8% | 1.3% | 0.3% | 8933580 |
| table/concat_sepnum | 9.237 | 28.827 | -68.0% | 2.9% | 1.5% | 8711440 |
| table/hash_sum | 31.336 | 32.874 | -4.7% | 0.9% | 0.9% | 800400000 |
| table/insert_remove | 5.930 | 24.516 | -75.8% | 1.7% | 1.0% | 360018000200000 |
| table/new | 16.359 | 16.365 | -0.0% | 0.1% | 0.1% | 200000010000000 |
| table/new_var | 0.509 | 20.082 | -97.5% | 1.4% | 1.1% | 180000300000 |
| table/reuse | 21.096 | 21.080 | +0.1% | 1.6% | 0.1% | 14403600000 |
| unpack/spread | 19.645 | 19.642 | +0.0% | 0.1% | 0.1% | 1500057000000 |
| unpack/window | 20.619 | 20.617 | +0.0% | 0.1% | 0.1% | 2941096200000 |

## Phase 71: primary-only string intern chain walk gated on `g->str.second` (2026-12-16)

`lj_str_new()` loaded every chain head and tested its low-bit secondary-hash
marker, even though `g->str.second` already records whether the intern table
contains any secondary chain and the marker is guaranteed zero while the flag
is clear. The lookup now checks `LJ_LIKELY(!g->str.second)` first and enters a
separate primary-only chain walk: the loaded bucket pointer is used directly
without the marker test, collisions are counted against `LJ_STR_MAXCOLL` with
the primary hash, a hit records `STR_CACHED` and the hit-cache slot
unconditionally (the secondary algorithm is known clear), and a miss
allocates with `hashalg = 0`. When `g->str.second` is set, the original
marker-checking walk is kept, including its `hashalg` test on a cache hit;
builds without `LUAJIT_SECURITY_STRHASH` retain the original single loop.

The fast path relies on the existing invariants: `lj_str_rehash_chain()` sets
`g->str.second = 1` and writes bit 0 on the chain head before rechaining, and
`lj_str_resize()` recomputes `newsecond` from primary chain lengths on every
resize, reverting secondary-hashed strings to their primary hash when the new
table has no chain over `LJ_STR_MAXCOLL`. `LJ_STR_MAXCOLL`, collision counting
and `newsecond` marking are unchanged, as are `STR_CACHED` and the arena bit.

### Targeted A/B (clean HEAD vs candidate)

Baseline is clean HEAD (`49af754`) built at
`/tmp/opencode/base_p71/src/luajit` and candidate at
`/tmp/opencode/cand_p71/src/luajit`, both 33-byte paths with sibling `jit/`
directories. Fresh processes ran interleaved under `setarch x86_64 -R`,
alternating build order; each cell is the median of the listed pairs. The
macro workload encodes/decodes JSON-ish data with keyed tables and string
churn, printing identical checksum `324270` on both builds.

| Workload | Baseline | Phase 71 | Delta | Paired median | Faster |
| --- | ---: | ---: | ---: | ---: | ---: |
| macro JSON/keyed/string workload | 1.7558 s | 1.7398 s | **-0.91%** | -0.78% | 16/24 |

Paired mean delta was -1.22%. An earlier 12-pair run of the same build pair
read -2.02% median (-1.44% paired, 9/12 faster), so the win is consistent
across runs but noisy in magnitude on this 1.7 s workload.

### Full-suite A/B

Three interleaved `RUNS=5` full-suite reports per build
(`/tmp/opencode/fs_p71` `{1,2,3}_{base,cand}.md`; baseline and candidate at
33-byte paths). All 103 checksums match in all six reports. Per-round
geometric means are +0.110%, +0.066% and +0.034%; the median-of-three
geometric mean is **+0.139%** (totals of medians 1823.498 -> 1826.452 ms,
+0.162%), 86/103 rows within +-1% and 98/103 within +-2%, median absolute
delta 0.102%. The suite is JIT-dominated and mostly allocation-free, so the
intern-lookup fast path is neutral overall; layout-noise rows are
`refl/getmetatable` +10.2% and `strfast/rep_sep` +7.8%. All six reports record
304 traces and 0 aborts on both builds; per-file trace counts are identical in
rounds 1-2 and 22/24 in round 3 (`closure.lua` base 7 vs candidate 6,
`strfast.lua` base 13 vs candidate 14, known jitter).

### Deterministic checks and regression test

* `-jv bench/table.lua`: 32 traces and 0 aborts on both builds; stderr is
  byte-identical.
* `-jdump=i /tmp/opencode/det_probe.lua`: 73 lines on both builds; masking
  addresses and numbers leaves a byte-identical diff.
* New `test/regression/tests/test_strsecond.lua` (893 assertions) builds a
  deterministic sparse-hash collision family: 40 keys of lengths 20..59 whose
  first/quarter/half fields are zero and whose tail u32 is the little-endian
  length, so the `len ^ seed ^ tail` term cancels to `seed` and every key
  shares one primary hash. Crossing `LJ_STR_MAXCOLL` forces
  `lj_str_rehash_chain()` and secondary hashing; the test verifies identity
  and table values through the rehash, growth resize while `newsecond` stays
  set, shrink with only 20 colliders live (`newsecond` returns to 0 and the
  keys revert to primary hashing), a second 40-key colliding batch of lengths
  80..119 that switches back to secondary hashing, and JIT/interpreter
  parity. An instrumented build confirmed both `lj_str_rehash_chain()` calls
  and `lj_str_resize()` with `second=1`, `second=1`, `second=0`. The test
  passes on both baseline and candidate, as do `test_strhash.lua`,
  `test_strhit.lua`, `test_strhit_sig.lua`, `test_strmid.lua` and
  `test_strintern.lua`.
* `./check.sh` exits 0: 79 regression files, unit suite, external corpus
  504/508 (4 known failures).

## Upstream comparison, phase 71 refresh (2026-12-16)

Refresh run at current HEAD (`49af754` plus the phase-71 lookup changes).
Pristine upstream `b82d612` was built with plain `make` from the fresh clone;
both builds were installed with their own `jit/` directories at equal-length
27-byte paths (`/tmp/opencode/cu_p71/luajit` and
`/tmp/opencode/up_p70/luajit`). `bench/run_bench.sh` (`RUNS=5`, all 24 files,
103 benchmarks) ran five interleaved rounds per build under `taskset -c 2`,
alternating build order each round; each cell is the median of that build's
five report medians at 3-decimal resolution, and `spread` is the build's own
max-min over the five medians as a percentage of its median.

### Result

- All **103 benchmarks produced the same checksum** on both builds in all 10 reports.
- Geometric mean of ours/upstream: **0.7499 (-25.01%)**.
- Median |delta|: **1.266%**; 49/103 within ±1%, 57/103 within ±2%.
- Total of the 103 medians: 1815.556 ms vs upstream 2185.315 ms (-16.92%).
- The `-jv` trace counts are identical for all 24 benchmark files except
  `strfast.lua`, which records 14 traces on our build vs upstream's 13 in all
  five rounds; upstream also records 13 vs our 12 traces for `raw.lua` in
  round 3 (known jitter). Our build records 304, 304, 303, 304, 304 (1519
  total) traces and upstream records 303 in all five rounds (1515 total),
  with **0 aborts in all 10 reports**.

The headline moves only from the phase-70 refresh's 0.7501 (-24.99%) to
0.7499 (-25.01%), as expected for a change the full suite reads as neutral.
This host ran at the phase-70 refresh's speed (totals 1816 vs 2185 ms,
compared with 1815 vs 2184 ms at phase 70 and 2338 vs 2821 ms at phase 69),
with tighter spreads: at most 8.1% on our build (`strfast/rep_sep`; every
other row at most 4.5%) and at most 7.0% upstream (`buffer/codec`). The
median absolute delta is 1.266% (compared with 1.540% at phase 70).
`buffer/putf` is -13.5% (17.893 vs 20.676 ms, 2.0%/0.4% spreads), `iter/next`
+1.4% (16.623 vs 16.392 ms, 0.2%/0.4% spreads), `fmt/int` -36.0% (13.395 vs
20.927 ms, 0.5%/0.8% spreads), and the invocation-layout canary `ffi/memcpy`
reads +1.6% (18.171 vs 17.887 ms, 0.1%/0.3% spreads). The largest regression
is `buffer/encbuf` +5.1% (20.797 vs 19.783 ms, 4.4%/3.3% spreads), followed by
`ffi/memcpy` +1.6%, `iter/next` +1.4% and `algorithms/matmul` / `sieve`
+1.3% each.

| Benchmark | Ours (ms) | Upstream (ms) | Delta | Ours spread | Upstream spread | Checksum |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| algorithms/comparator_sort | 7.065 | 17.452 | -59.5% | 3.9% | 2.4% | 963484782 |
| algorithms/fib | 31.922 | 31.908 | +0.0% | 0.2% | 0.2% | 25000000 |
| algorithms/matmul | 13.358 | 13.191 | +1.3% | 2.2% | 3.3% | 5212 |
| algorithms/quicksort | 15.360 | 15.363 | -0.0% | 0.9% | 0.2% | 106426113807872 |
| algorithms/search | 21.555 | 21.579 | -0.1% | 0.1% | 0.2% | 59994 |
| algorithms/sieve | 27.280 | 26.939 | +1.3% | 4.5% | 1.7% | 216816 |
| bit/hex | 12.429 | 23.459 | -47.0% | 0.8% | 0.4% | 54308910816 |
| bit/mix | 25.750 | 25.753 | -0.0% | 0.2% | 0.4% | 343364547264 |
| bit/shift | 11.143 | 22.904 | -51.3% | 0.2% | 0.1% | 126242226395 |
| bit64/mix | 24.540 | 24.546 | -0.0% | 0.0% | 0.1% | 37665272586475 |
| bit64/shift | 24.803 | 24.801 | +0.0% | 0.4% | 0.2% | 225781289535667 |
| bit64/tohex | 14.386 | 25.306 | -43.2% | 1.1% | 0.4% | 31621301 |
| buffer/codec | 13.850 | 22.286 | -37.9% | 0.6% | 7.0% | 2565920000 |
| buffer/encbuf | 20.797 | 19.783 | +5.1% | 4.4% | 3.3% | 5002000000 |
| buffer/get | 17.712 | 26.611 | -33.4% | 0.1% | 0.9% | 412000000 |
| buffer/put | 18.423 | 20.357 | -9.5% | 0.7% | 0.3% | 26178776000 |
| buffer/putf | 17.893 | 20.676 | -13.5% | 2.0% | 0.4% | 3608759000 |
| buffer/ref | 28.405 | 28.168 | +0.8% | 1.8% | 3.3% | 337941120 |
| buffer/reserve | 20.613 | 28.805 | -28.4% | 0.4% | 0.4% | 7200012000000 |
| buffer/set | 17.201 | 24.814 | -30.7% | 0.7% | 1.8% | 285525000 |
| buffer/skip | 17.618 | 17.646 | -0.2% | 0.1% | 0.2% | 31992000000 |
| call/assert | 17.677 | 17.667 | +0.1% | 0.1% | 0.1% | 6480032400000 |
| call/pcall | 14.666 | 14.665 | +0.0% | 0.2% | 0.0% | 23520016800000 |
| call/tailcall | 14.864 | 14.889 | -0.2% | 0.7% | 0.4% | 8640007200000 |
| call/vararg | 18.340 | 18.354 | -0.1% | 0.3% | 0.3% | 46080144000000 |
| call/xpcall | 20.182 | 20.187 | -0.0% | 0.1% | 0.2% | 84000000 |
| cdata/arith | 18.332 | 18.481 | -0.8% | 0.3% | 0.2% | 256467208000000 |
| cdata/divmod | 11.482 | 22.951 | -50.0% | 0.2% | 0.2% | 23497125644211 |
| cdata/tonumber | 21.814 | 21.842 | -0.1% | 0.1% | 0.2% | 38388128 |
| closure/iterator | 15.809 | 15.801 | +0.1% | 0.3% | 0.6% | 17280014400000 |
| closure/upvalue | 19.662 | 19.666 | -0.0% | 0.1% | 0.1% | 24000000 |
| conv/tonumber | 13.654 | 25.155 | -45.7% | 0.8% | 0.3% | 450001500000 |
| conv/tostring | 11.308 | 22.391 | -49.5% | 0.6% | 0.4% | 1688895 |
| conv/tostring_kinds | 8.694 | 14.267 | -39.1% | 0.5% | 0.4% | 2012223 |
| coroutine/resume | 17.929 | 18.385 | -2.5% | 0.7% | 2.4% | 80000200000 |
| coroutine/wrap | 18.098 | 18.143 | -0.2% | 0.3% | 1.1% | 320000400000 |
| ffi/alloc | 19.634 | 19.634 | +0.0% | 0.1% | 0.1% | 2400024000000 |
| ffi/cast | 16.777 | 16.773 | +0.0% | 0.2% | 0.2% | 2000980000000 |
| ffi/copy | 16.141 | 16.189 | -0.3% | 0.2% | 0.5% | 386562440 |
| ffi/copy_big | 15.619 | 15.780 | -1.0% | 1.5% | 5.0% | 49330201 |
| ffi/copy_str | 5.750 | 16.369 | -64.9% | 0.6% | 0.2% | 461363675 |
| ffi/fill | 12.839 | 16.476 | -22.1% | 0.2% | 0.3% | 571492261 |
| ffi/fill_big | 15.213 | 15.461 | -1.6% | 2.5% | 1.6% | 50799146 |
| ffi/memcpy | 18.171 | 17.887 | +1.6% | 0.1% | 0.3% | 120 |
| ffi/string | 9.850 | 13.668 | -27.9% | 1.1% | 1.2% | 335750000 |
| ffi/struct_sum | 15.786 | 15.783 | +0.0% | 0.6% | 0.2% | 1200000000000 |
| ffi/typeof | 19.629 | 19.635 | -0.0% | 0.1% | 0.1% | 54000000 |
| ffi/xof | 19.639 | 19.642 | -0.0% | 0.1% | 0.0% | 192000000 |
| fmt/char | 18.182 | 19.910 | -8.7% | 1.1% | 0.6% | 133997300 |
| fmt/int | 13.395 | 20.927 | -36.0% | 0.5% | 0.8% | 4215240 |
| fmt/str | 17.643 | 18.898 | -6.6% | 1.5% | 0.6% | 18125000 |
| io/flush | 35.372 | 35.376 | -0.0% | 3.4% | 0.1% | 7200000 |
| io/write | 38.461 | 38.476 | -0.0% | 0.3% | 0.7% | 28800000 |
| iter/ipairs | 20.549 | 20.550 | -0.0% | 0.2% | 0.2% | 12500012500000 |
| iter/next | 16.623 | 16.392 | +1.4% | 0.2% | 0.4% | 64000800000 |
| iter/pairs | 17.551 | 17.592 | -0.2% | 0.5% | 0.1% | 400002000000 |
| math/clamp | 12.202 | 24.546 | -50.3% | 0.2% | 0.2% | 604800000 |
| math/ldexp | 7.075 | 19.640 | -64.0% | 0.6% | 0.2% | 920700000 |
| math/pow | 16.502 | 16.796 | -1.8% | 0.3% | 0.3% | 104857500000 |
| math/random | 15.730 | 15.767 | -0.2% | 0.9% | 0.7% | 2001687077 |
| math/round | 26.448 | 26.449 | -0.0% | 0.1% | 0.0% | 96000008000000 |
| math/sqrt | 29.650 | 29.651 | -0.0% | 0.2% | 0.1% | 5329332000 |
| numeric/bit_mix | 20.457 | 20.459 | -0.0% | 0.1% | 0.1% | 377065184 |
| numeric/float_mix | 19.085 | 19.087 | -0.0% | 0.0% | 0.1% | 125000011250000 |
| numeric/int_sum | 17.457 | 17.450 | +0.0% | 0.2% | 0.2% | 400000020000000 |
| oop/arith | 13.764 | 13.757 | +0.1% | 0.2% | 0.2% | 16800000 |
| oop/chain | 14.723 | 14.720 | +0.0% | 0.1% | 0.1% | 60000000 |
| oop/method | 15.730 | 15.714 | +0.1% | 0.0% | 0.0% | 46080028800000 |
| pattern/gmatch | 10.827 | 14.932 | -27.5% | 0.5% | 0.7% | 1200000 |
| pattern/gsub | 9.267 | 15.482 | -40.1% | 1.0% | 1.1% | 1011850 |
| pattern/match | 5.799 | 15.104 | -61.6% | 3.7% | 0.7% | 432700 |
| raw/access | 17.681 | 17.628 | +0.3% | 0.4% | 0.4% | 156000000 |
| raw/equal | 16.044 | 16.068 | -0.1% | 1.1% | 0.7% | 1500000 |
| refl/debug_getmetatable | 21.571 | 21.574 | -0.0% | 0.6% | 0.8% | 21000000 |
| refl/getfenv | 32.888 | 32.886 | +0.0% | 0.1% | 0.0% | 10000110000000 |
| refl/getmetatable | 22.637 | 22.696 | -0.3% | 4.5% | 4.0% | 70000000 |
| refl/setmetatable | 19.630 | 19.638 | -0.0% | 0.0% | 0.1% | 72000042000000 |
| refl/type | 31.242 | 31.872 | -2.0% | 0.4% | 0.3% | 12000000 |
| strfast/byte | 24.639 | 25.430 | -3.1% | 0.1% | 0.1% | 2970000000 |
| strfast/byte_neg | 23.027 | 23.795 | -3.2% | 0.1% | 0.1% | 2376000000 |
| strfast/bytes | 19.926 | 20.717 | -3.8% | 0.3% | 0.5% | 2375992872 |
| strfast/char | 20.383 | 22.177 | -8.1% | 0.7% | 0.6% | 253499944 |
| strfast/rep | 1.035 | 27.069 | -96.2% | 0.4% | 1.2% | 20400000 |
| strfast/rep_sep | 0.668 | 14.725 | -95.5% | 8.1% | 0.4% | 12250000 |
| strfast/sub | 20.172 | 27.993 | -27.9% | 0.8% | 0.4% | 311999980 |
| string/concat | 14.981 | 19.515 | -23.2% | 0.5% | 1.3% | 4735200 |
| string/find | 14.834 | 15.503 | -4.3% | 0.9% | 3.4% | 12000000 |
| string/format | 10.667 | 20.427 | -47.8% | 1.5% | 0.4% | 3866680 |
| strops/lower | 20.165 | 22.096 | -8.7% | 0.2% | 1.2% | 275400000 |
| strops/reverse | 19.308 | 21.079 | -8.4% | 0.1% | 0.1% | 232800000 |
| strops/upper | 20.073 | 22.111 | -9.2% | 0.1% | 0.3% | 198600000 |
| table/alloc_sum | 32.730 | 32.729 | +0.0% | 0.1% | 0.1% | 2000040000000 |
| table/array_sum | 24.735 | 24.784 | -0.2% | 0.1% | 0.2% | 200010000000 |
| table/concat_bounds | 9.546 | 28.396 | -66.4% | 3.1% | 1.5% | 8710800 |
| table/concat_num | 9.488 | 34.442 | -72.5% | 2.2% | 0.3% | 8933580 |
| table/concat_sepnum | 9.248 | 28.489 | -67.5% | 2.7% | 1.4% | 8711440 |
| table/hash_sum | 32.004 | 33.055 | -3.2% | 1.0% | 1.4% | 800400000 |
| table/insert_remove | 5.860 | 24.514 | -76.1% | 2.4% | 0.8% | 360018000200000 |
| table/new | 16.360 | 16.362 | -0.0% | 0.1% | 0.1% | 200000010000000 |
| table/new_var | 0.502 | 20.038 | -97.5% | 1.4% | 0.4% | 180000300000 |
| table/reuse | 21.073 | 21.076 | -0.0% | 0.2% | 0.3% | 14403600000 |
| unpack/spread | 19.669 | 19.646 | +0.1% | 0.1% | 0.1% | 1500057000000 |
| unpack/window | 20.616 | 20.622 | -0.0% | 0.1% | 0.1% | 2941096200000 |



## Phase 72: allocator free small-chunk fast path and split consolidation helpers (2026-12-16)

`lj_alloc_free()` was the last queued C hotspot from the post-phase-67 profile
(6.7% of macro samples / 7.9% upstream), with its hot lines spread across the
top/dv/trim/direct branches and the forward/backward unlink paths.  The new
leaf checks `pinuse(p)` first, then `cinuse(next)`: when both neighbours are
allocated, `p` is neither top nor dv, so a small chunk calls
`set_free_with_pinuse()` and goes straight to `insert_small_chunk()`, while a
large one goes to `free_bin()` (which owns the large-bin insert and the
`release_checks` call to `release_unused_segments()`).  Backward
consolidation, including `IS_DIRECT_BIT` direct-mmap release, moved to
`free_backward()`; forward top/dv/trim merges and ordinary forward
unlink/reinsert moved to `free_forward()`.  `free_forward()` also replaces a
sole large treebin node in place when the merged size stays in the same tree
index (`tn->bk == tn`, no children and `*H == tn`), updating the tree/bin
links and the release check exactly like the unlink+insert pair.  Top/dv/trim,
direct-mmap release, `release_checks` and segment-release semantics are
preserved.

A baseline allocation-instrumented macro run (`S=50`, about 12.5M frees)
showed forward ordinary merges dominate that workload: 12.1M forward-unlink
cases, 11.1M ordinary large merges, 9.61M same-tree-index merges, 7.13M
sole-node merges and 6.11M same-index sole-node merges, while isolated small
frees were only 358k.  That is why the fast path is paired with the sole-node
same-treebin replacement for large forward merges.

### Targeted A/B (clean HEAD vs candidate)

Baseline is clean HEAD (`b809e7b`) built at `/tmp/opencode/p72/bas/src/luajit`
and candidate at `/tmp/opencode/p72/can/src/luajit`, both 32-byte paths with
sibling `jit/` directories (final `.text` 0x79585 baseline vs 0x79905
candidate).  C microbenchmarks ran fresh processes interleaved under
`taskset -c 2` with `setarch x86_64 -R` for the macro pairs; each cell is the
median of the listed pairs and the paired statistics are computed per pair.
The macro workload encodes/decodes JSON-ish data with keyed tables and string
churn, printing identical checksum `6231785756` on both builds.  An
exact-size layout control used a padded baseline binary
(`/tmp/opencode/p72/pdx/src/luajit`, `.fill 875`, final `.text` 0x79905) so
both binaries had the same total `.text` size as well as the same 32-byte
path.

| Workload | Baseline | Phase 72 | Paired median | Paired mean | Faster |
| --- | ---: | ---: | ---: | ---: | ---: |
| alloc isolated small frees (`free/isolated`, 11 pairs) | 0.008416 s | 0.007717 s | **-8.30%** | -9.55% | 11/11 |
| alloc forward merges (`free/forward`, 11 pairs) | 0.025069 s | 0.019637 s | **-22.00%** | -21.63% | 11/11 |
| alloc backward merges (`free/backward`, 11 pairs) | 0.028263 s | 0.027981 s | -1.19% | -1.36% | 8/11 |
| alloc/free mixed (`alloc_cbench2`, 11 pairs) | 0.035744 s | 0.034939 s | -2.60% | -2.15% | 11/11 |
| alloc/isolated (`alloc_cbench3`, 11 pairs) | 0.002587 s | 0.002398 s | -8.38% | -8.20% | 10/11 |
| alloc/forward 8 sizes (`alloc_cbench4`, 11 pairs) | 0.013640 s | 0.012144 s | -10.81% | -9.88% | 11/11 |
| alloc/fwd-ordinary (`alloc_cbench5`, 11 pairs) | 0.013711 s | 0.014149 s | +1.57% | +1.63% | 5/11 |
| ... same bench, repeat 21 pairs | 0.013759 s | 0.014195 s | +0.86% | +2.87% | 7/21 |
| alloc/fwd-sole (`alloc_cbench6`, 11 pairs) | 0.001747 s | 0.001425 s | **-18.06%** | -19.11% | 11/11 |
| macro workload, equal 32-byte paths (16 pairs) | 1.73370 s | 1.70614 s | **-1.64%** | -0.93% | 11/16 |
| ... exact-`.text` layout control (16 pairs) | 1.74367 s | 1.74035 s | -0.88% | -0.38% | 9/16 |

All C microbenchmarks verified their summed output checksum on every pair.
The macro pairs are noisy (paired range -5.05% .. +6.01% in the direct run and
-8.56% .. +9.25% in the layout control), so the macro result is read as
neutral-to-slightly-faster, not as a precise percentage.  The
`alloc_cbench5` forward-ordinary row is a small real regression in both runs
and is reported rather than dropped; the isolated small-free, forward merge
and sole-node large forward-merge paths are clear wins.

### Full-suite A/B

Three interleaved `RUNS=5` full-suite reports per build
(`/tmp/opencode/fs_p72` `{1,2,3}_{base,cand}.md`; baseline and candidate at
26-byte paths).  All 103 checksums match in all six reports.  Per-round
geometric means are +0.643%, -0.139% and -0.422%; the median-of-three
geometric mean is **+0.049%** (totals of medians 1263.154 -> 1262.350 ms,
-0.064%), 88/103 rows within +-1% and 98/103 within +-2%, median absolute
delta 0.243%, with 47/103 rows faster.  The suite is JIT-dominated and mostly
allocation-free, so the allocator change is neutral overall; the largest
layout-noise rows are `io/write` -6.8%, `ffi/fill_big` +5.0%,
`coroutine/resume` -2.7% and `table/new_var` +2.2%.  All six reports record
304 traces and 0 aborts on both builds, with identical per-file trace counts.

### Deterministic checks and regression test

* `-jv bench/table.lua`: 32 traces and 0 aborts on both builds; stderr is
  byte-identical and all 10 benchmark checksums match.
* `-jdump=i` on `/tmp/opencode/det_probe.lua` (139 lines) and
  `/tmp/opencode/alloc_det_check.lua` (252 lines): masking addresses and
  source slot numbers leaves byte-identical diffs on both builds; the
  allocator probe prints the same `4131088 189 true` output.
* New `test/regression/tests/test_alloc_consolidate.lua` (60 assertions)
  exercises mixed-size object churn with live guards, isolated small-chunk
  frees, alternating large/small blocks freed in different orders to drive
  backward and forward consolidation and sole-treebin replacement,
  direct-mmap blocks above the 128 KB threshold (`IS_DIRECT_BIT`), large
  table churn across segments/top/trim, bounded RSS, and JIT/interpreter
  parity.  It passes on both baseline and candidate.  An instrumented build
  confirmed the test exercises the paths (168,769 frees: 45,355 fast small,
  7,684 backward non-dv, 37,017 forward ordinary, 21,954 same-index, 10,488
  sole-node and 5,287 sole same-index, plus 113 direct-mmap releases).  As
  in the phase-71 test note, the new test is one focused file and brings the
  regression suite to 80 files.
* `./check.sh` exits 0: 80 regression files, unit suite, external corpus
  504/508 (4 known failures).

## Upstream comparison, phase 72 refresh (2026-12-16)

Refresh run at current HEAD (`b809e7b` plus the phase-72 allocator changes).
Pristine upstream `b82d612` was built with plain `make` from the fresh clone
`/tmp/opencode/upstream-luajit-p72`; both builds were installed with their own
`jit/` directories at equal-length 27-byte paths
(`/tmp/opencode/cu_p72/luajit` and `/tmp/opencode/up_p72/luajit`).
`bench/run_bench.sh` (`RUNS=5`, all 24 files, 103 benchmarks) ran five
interleaved rounds per build under `taskset -c 2`, alternating build order
each round; each cell is the median of that build's five report medians at
3-decimal resolution, and `spread` is the build's own max-min over the five
medians as a percentage of its median.

### Result

- All **103 benchmarks produced the same checksum** on both builds in all 10 reports.
- Geometric mean of ours/upstream: **0.7453 (-25.47%)**.
- Median |delta|: **1.236%**; 51/103 within ±1%, 55/103 within ±2%.
- Total of the 103 medians: 1261.219 ms vs upstream 1543.389 ms (-18.28%).
- The `-jv` trace counts are identical for all 24 benchmark files except
  `strfast.lua` (ours 14 vs upstream 13 in all five rounds) and
  `algorithms.lua` (ours 69 vs upstream 71 in rounds 3 and 5; known jitter).
  Our build records 304, 304, 302, 304, 302 traces (1516 total) and upstream
  records 303 in all five rounds (1515 total); both builds have **0 aborts in
  all 10 reports**.

This refresh ran on a much faster host than phase 71 (totals 1261 vs 1543 ms,
compared with 1815 vs 2185 ms at phase 71 and 1815 vs 2184 ms at phase 70).
The step from phase 71's 0.7499 (-25.01%) to 0.7453 (-25.47%) is therefore
refresh-to-refresh host/layout drift, not a suite-level allocator win: the
same-runner phase-72 full-suite A/B read +0.049% geometric mean.  The spread
columns are tighter than phase 71: our worst row is `algorithms/sieve` 7.8%
(then `refl/getmetatable` 6.4% and `iter/ipairs` 6.3%; all others <=5.6%),
upstream's worst is `io/write` 10.0% (then `ffi/string` 8.8% and
`buffer/codec` 7.2%; all others <=7.0%).  `buffer/putf` is -13.8% (12.543 vs
14.543 ms, 3.8%/0.8% spreads), `fmt/int` is -35.4% (10.206 vs 15.810 ms,
1.0%/2.9% spreads), `iter/next` is +1.2% (12.861 vs 12.704 ms, 2.6%/0.6%
spreads), and the invocation-layout canary `ffi/memcpy` reads -0.6% (9.769 vs
9.824 ms, 2.0%/4.4% spreads).  The largest regression is `buffer/encbuf`
+7.0% (15.436 vs 14.421 ms, 5.6%/4.2% spreads), followed by `iter/pairs`
+2.5% (12.723 vs 12.410 ms, 5.3%/1.1% spreads), `unpack/spread` +1.3%,
`iter/next` +1.2% and `buffer/ref` +0.7%; `algorithms/comparator_sort` is
-59.1% (5.060 vs 12.380 ms, 3.1%/1.0% spreads).

| Benchmark | Ours (ms) | Upstream (ms) | Delta | Ours spread | Upstream spread | Checksum |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| algorithms/comparator_sort | 5.060 | 12.380 | -59.1% | 3.1% | 1.0% | 963484782 |
| algorithms/fib | 16.339 | 16.395 | -0.3% | 1.2% | 0.8% | 25000000 |
| algorithms/matmul | 7.147 | 7.383 | -3.2% | 3.1% | 6.7% | 5212 |
| algorithms/quicksort | 12.013 | 12.018 | -0.0% | 1.0% | 0.6% | 106426113807872 |
| algorithms/search | 19.045 | 19.058 | -0.1% | 0.8% | 0.8% | 59994 |
| algorithms/sieve | 20.888 | 20.892 | -0.0% | 7.8% | 7.0% | 216816 |
| bit/hex | 10.027 | 19.039 | -47.3% | 4.3% | 1.1% | 54308910816 |
| bit/mix | 15.782 | 15.793 | -0.1% | 1.6% | 0.5% | 343364547264 |
| bit/shift | 7.242 | 17.559 | -58.8% | 3.3% | 0.3% | 126242226395 |
| bit64/mix | 17.757 | 17.749 | +0.0% | 0.8% | 0.5% | 37665272586475 |
| bit64/shift | 17.976 | 18.033 | -0.3% | 0.4% | 1.0% | 225781289535667 |
| bit64/tohex | 11.161 | 20.545 | -45.7% | 2.5% | 0.9% | 31621301 |
| buffer/codec | 10.128 | 17.115 | -40.8% | 1.0% | 7.2% | 2565920000 |
| buffer/encbuf | 15.436 | 14.421 | +7.0% | 5.6% | 4.2% | 5002000000 |
| buffer/get | 12.805 | 16.264 | -21.3% | 0.6% | 2.7% | 412000000 |
| buffer/put | 14.976 | 15.010 | -0.2% | 0.6% | 1.1% | 26178776000 |
| buffer/putf | 12.543 | 14.543 | -13.8% | 3.8% | 0.8% | 3608759000 |
| buffer/ref | 21.446 | 21.289 | +0.7% | 1.7% | 1.0% | 337941120 |
| buffer/reserve | 16.763 | 18.291 | -8.4% | 0.7% | 6.8% | 7200012000000 |
| buffer/set | 10.996 | 16.613 | -33.8% | 2.2% | 1.5% | 285525000 |
| buffer/skip | 17.874 | 17.941 | -0.4% | 0.4% | 0.9% | 31992000000 |
| call/assert | 13.246 | 13.234 | +0.1% | 0.3% | 5.9% | 6480032400000 |
| call/pcall | 10.288 | 10.258 | +0.3% | 0.9% | 5.4% | 23520016800000 |
| call/tailcall | 8.601 | 8.687 | -1.0% | 3.3% | 3.1% | 8640007200000 |
| call/vararg | 11.790 | 11.757 | +0.3% | 1.5% | 5.8% | 46080144000000 |
| call/xpcall | 14.552 | 14.565 | -0.1% | 1.1% | 4.9% | 84000000 |
| cdata/arith | 12.741 | 12.770 | -0.2% | 0.4% | 0.7% | 256467208000000 |
| cdata/divmod | 9.409 | 18.671 | -49.6% | 0.5% | 0.4% | 23497125644211 |
| cdata/tonumber | 17.055 | 17.056 | -0.0% | 0.2% | 0.3% | 38388128 |
| closure/iterator | 12.991 | 12.973 | +0.1% | 1.4% | 0.6% | 17280014400000 |
| closure/upvalue | 10.716 | 10.683 | +0.3% | 1.1% | 1.0% | 24000000 |
| conv/tonumber | 10.856 | 19.966 | -45.6% | 0.8% | 0.5% | 450001500000 |
| conv/tostring | 9.167 | 18.360 | -50.1% | 3.4% | 0.5% | 1688895 |
| conv/tostring_kinds | 6.413 | 10.756 | -40.4% | 0.6% | 0.2% | 2012223 |
| coroutine/resume | 11.329 | 11.861 | -4.5% | 1.4% | 2.3% | 80000200000 |
| coroutine/wrap | 12.381 | 12.538 | -1.3% | 3.5% | 1.9% | 320000400000 |
| ffi/alloc | 12.868 | 12.876 | -0.1% | 0.4% | 1.0% | 2400024000000 |
| ffi/cast | 12.297 | 12.335 | -0.3% | 0.5% | 1.8% | 2000980000000 |
| ffi/copy | 9.442 | 9.438 | +0.0% | 0.5% | 1.8% | 386562440 |
| ffi/copy_big | 7.817 | 7.770 | +0.6% | 3.4% | 4.5% | 49330201 |
| ffi/copy_str | 4.439 | 13.607 | -67.4% | 1.1% | 0.5% | 461363675 |
| ffi/fill | 10.347 | 12.014 | -13.9% | 0.7% | 0.8% | 571492261 |
| ffi/fill_big | 6.252 | 6.266 | -0.2% | 0.5% | 0.8% | 50799146 |
| ffi/memcpy | 9.769 | 9.824 | -0.6% | 2.0% | 4.4% | 120 |
| ffi/string | 7.333 | 8.740 | -16.1% | 1.0% | 8.8% | 335750000 |
| ffi/struct_sum | 9.333 | 9.365 | -0.3% | 1.2% | 3.4% | 1200000000000 |
| ffi/typeof | 10.662 | 10.674 | -0.1% | 0.4% | 2.4% | 54000000 |
| ffi/xof | 10.665 | 10.672 | -0.1% | 0.4% | 1.3% | 192000000 |
| fmt/char | 13.204 | 15.030 | -12.1% | 4.1% | 1.6% | 133997300 |
| fmt/int | 10.206 | 15.810 | -35.4% | 1.0% | 2.9% | 4215240 |
| fmt/str | 10.828 | 11.495 | -5.8% | 1.1% | 3.7% | 18125000 |
| io/flush | 21.704 | 21.855 | -0.7% | 1.1% | 4.5% | 7200000 |
| io/write | 22.869 | 24.227 | -5.6% | 5.5% | 10.0% | 28800000 |
| iter/ipairs | 11.289 | 11.294 | -0.0% | 6.3% | 1.1% | 12500012500000 |
| iter/next | 12.861 | 12.704 | +1.2% | 2.6% | 0.6% | 64000800000 |
| iter/pairs | 12.723 | 12.410 | +2.5% | 5.3% | 1.1% | 400002000000 |
| math/clamp | 9.686 | 18.703 | -48.2% | 0.5% | 0.3% | 604800000 |
| math/ldexp | 5.277 | 15.996 | -67.0% | 2.5% | 0.2% | 920700000 |
| math/pow | 12.022 | 12.247 | -1.8% | 3.5% | 0.3% | 104857500000 |
| math/random | 15.430 | 15.441 | -0.1% | 0.6% | 0.2% | 2001687077 |
| math/round | 18.775 | 18.785 | -0.1% | 0.4% | 0.3% | 96000008000000 |
| math/sqrt | 20.918 | 20.954 | -0.2% | 2.2% | 0.4% | 5329332000 |
| numeric/bit_mix | 16.645 | 16.667 | -0.1% | 0.3% | 0.2% | 377065184 |
| numeric/float_mix | 10.034 | 10.032 | +0.0% | 0.3% | 0.4% | 125000011250000 |
| numeric/int_sum | 12.540 | 12.540 | +0.0% | 0.5% | 0.3% | 400000020000000 |
| oop/arith | 14.937 | 14.953 | -0.1% | 0.3% | 5.4% | 16800000 |
| oop/chain | 7.995 | 8.003 | -0.1% | 0.3% | 2.6% | 60000000 |
| oop/method | 10.143 | 10.144 | -0.0% | 0.5% | 0.7% | 46080028800000 |
| pattern/gmatch | 7.123 | 10.577 | -32.7% | 3.6% | 3.8% | 1200000 |
| pattern/gsub | 6.062 | 10.913 | -44.5% | 0.6% | 1.2% | 1011850 |
| pattern/match | 4.987 | 11.981 | -58.4% | 2.3% | 0.6% | 432700 |
| raw/access | 11.246 | 11.352 | -0.9% | 1.4% | 3.7% | 156000000 |
| raw/equal | 11.193 | 11.285 | -0.8% | 1.2% | 3.1% | 1500000 |
| refl/debug_getmetatable | 14.080 | 14.073 | +0.0% | 1.0% | 0.5% | 21000000 |
| refl/getfenv | 22.415 | 22.431 | -0.1% | 0.8% | 1.0% | 10000110000000 |
| refl/getmetatable | 13.817 | 14.530 | -4.9% | 6.4% | 6.2% | 70000000 |
| refl/setmetatable | 13.527 | 13.648 | -0.9% | 1.1% | 0.9% | 72000042000000 |
| refl/type | 21.121 | 21.311 | -0.9% | 0.9% | 0.5% | 12000000 |
| strfast/byte | 18.162 | 18.803 | -3.4% | 0.3% | 0.4% | 2970000000 |
| strfast/byte_neg | 14.365 | 15.014 | -4.3% | 0.7% | 1.3% | 2376000000 |
| strfast/bytes | 14.581 | 15.192 | -4.0% | 0.6% | 1.3% | 2375992872 |
| strfast/char | 12.978 | 17.213 | -24.6% | 2.6% | 4.7% | 253499944 |
| strfast/rep | 0.730 | 20.446 | -96.4% | 5.6% | 1.1% | 20400000 |
| strfast/rep_sep | 0.516 | 11.099 | -95.4% | 1.0% | 0.9% | 12250000 |
| strfast/sub | 12.923 | 18.138 | -28.8% | 3.1% | 2.9% | 311999980 |
| string/concat | 11.984 | 14.097 | -15.0% | 0.6% | 3.5% | 4735200 |
| string/find | 10.118 | 10.182 | -0.6% | 1.2% | 1.7% | 12000000 |
| string/format | 8.088 | 15.772 | -48.7% | 1.7% | 3.2% | 3866680 |
| strops/lower | 15.075 | 17.154 | -12.1% | 0.4% | 2.2% | 275400000 |
| strops/reverse | 14.071 | 15.681 | -10.3% | 0.7% | 0.2% | 232800000 |
| strops/upper | 14.958 | 17.178 | -12.9% | 0.4% | 1.3% | 198600000 |
| table/alloc_sum | 24.259 | 24.225 | +0.1% | 0.5% | 0.3% | 2000040000000 |
| table/array_sum | 13.524 | 13.515 | +0.1% | 0.8% | 0.4% | 200010000000 |
| table/concat_bounds | 5.983 | 19.215 | -68.9% | 1.2% | 1.7% | 8710800 |
| table/concat_num | 6.429 | 24.148 | -73.4% | 1.4% | 0.7% | 8933580 |
| table/concat_sepnum | 5.822 | 19.286 | -69.8% | 4.6% | 1.5% | 8711440 |
| table/hash_sum | 24.845 | 27.533 | -9.8% | 1.2% | 1.1% | 800400000 |
| table/insert_remove | 4.300 | 22.688 | -81.0% | 5.5% | 1.6% | 360018000200000 |
| table/new | 12.054 | 12.027 | +0.2% | 0.5% | 1.1% | 200000010000000 |
| table/new_var | 0.367 | 14.316 | -97.4% | 2.2% | 1.0% | 180000300000 |
| table/reuse | 13.762 | 13.723 | +0.3% | 0.4% | 0.2% | 14403600000 |
| unpack/spread | 16.207 | 15.998 | +1.3% | 1.1% | 0.2% | 1500057000000 |
| unpack/window | 13.298 | 13.308 | -0.1% | 0.7% | 0.5% | 2941096200000 |


## Post-phase-72 discovery profiling (2026-12-17)

With the active queue empty after phase 72, this discovery turn re-profiled
current `HEAD` and pristine upstream `b82d612` with `perf record -e cpu-clock
-F 999` on unstripped `CCDEBUG="-g"` builds under `sudo -n`. Three realistic
macro workloads were added under `/tmp/opencode/macro/`: JSON encode/decode
with string keys, escaping and table churn (`json.lua`), log parsing with
anchored `match`, `gsub`, `gmatch` and `format` (`text.lua`), and a
table/graph workload with records, metatables, hash keys, `pairs` and GC churn
(`tables.lua`). Five interleaved fresh-process runs per build on core 2 at
equal 27-byte paths (`/tmp/opencode/cu_p73/luajit` and
`/tmp/opencode/up_p73/luajit`) gave: json 9.2 vs 10.4 ms (-11.8%), text 35.4
vs 58.9 ms (-39.8%) and tables 12.2 vs 14.0 ms (-12.5%), all with identical
checksums. The production full-suite profile (one pass over all 103 rows)
still puts `lj_str_new` first at 8.98%, then `gc_onestep` 1.64%,
`lj_strfmt_wint` 0.85%, `lj_tab_newkey_node` 0.72%, `strfmt_g14` 0.70%,
`lj_strfmt_putfxint` 0.63% and `lj_strfmt_wfnum` 0.42%; the
`bench/pattern.lua` profile is `match.part.0` 30.40%, `lj_str_new` 22.34%,
`lj_cf_string_gmatch_aux` 5.49%, `lj_cf_string_gsub` 5.13%,
`bclass_max_expand` 4.03%, `bclass_expand` 3.30% and `bclass_find_start`
1.47%.

The three macro profiles split the remaining C work cleanly:

- **JSON (`json.lua`)**: `str_find_aux` 9.31%, `bclass_find_start` 4.78%,
  `match.part.0` 4.41%, `lj_str_new` 4.29%, `lj_str_haspattern` 3.68%,
  `lj_cont_dispatch` 3.19%, `lj_lib_checkstr` 2.94%, `lj_alloc_malloc` 2.70%,
  `lj_tab_newkey_node` 2.57%, `match_class` 2.45% and `lj_vm_exit_interp`
  2.33%. Upstream's JSON profile reads `match.part.0` 9.42%,
  `lj_alloc_free` 5.24%, `matchbracketclass` 4.89%, `str_find_aux` 4.71%,
  `lj_str_new` 3.49% and `hash_sparse` 3.32%.
- **Text (`text.lua`)**: `match.part.0` 34.74%, `lj_str_new` 18.69%,
  `bclass_max_expand` 5.02%, `str_find_aux` 4.56%, `lj_strscan_scan` 2.25%,
  `bclass_expand` 2.11%, `max_expand` 2.11%, `pattern_prefix_load` 1.78% and
  `lj_cf_string_gmatch_aux` 1.72%. Hot source lines are
  `lib_string.c:1099` 4.62%, `:937` 4.56%, `:1068` 4.29%, `:1070` 2.84% and
  `:932` 1.98%, plus `lj_str.c:603`/`:605` about 8.7% combined. Upstream's
  text profile reads `match.part.0` 32.59%, `match_class` 13.67%,
  `lj_str_new` 9.35%, `max_expand` 8.19%, `classend` 4.19% and
  `matchbracketclass` 4.01%.
- **Tables (`tables.lua`)**: `free_forward` 13.41%, `lj_str_new` 8.29%,
  `propagatemark` 8.13%, `free_bin` 6.91%, `gc_sweep` 6.42%,
  `lj_alloc_malloc` 6.34%, `lj_tab_dup` 4.55%, `lj_alloc_f` 3.98%,
  `lj_tab_free` 3.17%, `newtab` 2.76%, `lj_tab_newkey_node` 2.60%,
  `lj_alloc_free` 2.52% and `gc_onestep` 2.11%. Upstream's tables profile
  reads `lj_alloc_free` 22.91%, `propagatemark` 8.17%, `lj_alloc_malloc` 7.68%,
  `lj_str_new` 5.61%, `gc_sweep` 5.54%, `lj_tab_dup` 4.91%,
  `hash_sparse` 2.70% and `gc_sweepstr` 1.66%.

The source-level samples identify five concrete next `src/` tasks, all
distinct from the phase 46 prefix scans, phase 64 traversal/sweep prefetch,
phase 66 intern hit cache and phase 72 free fast path:

1. `lj_str_new()` still saves six callee-saved registers and reserves 0x28
   bytes of stack on every call; the hit-cache path (`lj_str.c:603`/`:605`,
   including the slot load and length check) dominates text and pattern
   profiles. Split the hash/intern miss path into a cold noinline helper so
   the cache-hit path can be a small leaf with minimal saves.
2. `lj_str_haspattern()` is 3.68% of JSON and spends most samples in its
   byte loop / `strchr` calls on punctuation. Cache the immutable result in
   two spare `GCstr.hashalg` bits (bit 0 is dense hash, bit 1 `STR_CACHED`,
   bit 7 `STR_ARENA`) and test one `lj_char_bits`-style table per byte,
   preserving those bits across rehash and recycling and clearing them for
   fresh allocations.
3. `match()` is 34.74% of text and 30.40% of `bench/pattern.lua`, with the
   per-item switch at `lib_string.c:937`, literal compare at `:1068`,
   quantifier switch at `:1070` and tail advance at `:1090`. Consume
   consecutive unquantified literal pattern items in one tight loop before
   returning to the dispatch switch; this is a complement to phase 46's
   start-position prefix scan rather than a repeat of it.
4. `str_find_aux()` is 9.31% of JSON despite a small body: it allocates a
   0x2a8-byte `MatchState`/`PatternPrefix` frame and saves six registers on
   every call, including fixed-string searches. Split the fixed-string path
   into a lean leaf and move the pattern-search setup/frame into a noinline
   helper.
5. Allocator work is still about 33% of `tables.lua`: `free_forward` 13.41%
   (17.58% of its samples at the `tn->bk == tn` load/compare at
   `lj_alloc.c:1389` and 16.97% at the `*H == tn` check at `:1394`),
   `free_bin` 6.91% (`insert_large_chunk`), `lj_alloc_malloc` 6.34% (29.49%
   of its samples at the `dv` split remainder write, 16.67% in the prologue),
   `lj_alloc_f` 3.98% and `lj_alloc_free` 2.52%. A next allocator phase
   should add a lean malloc smallbin/dv split path and reduce the large
   tree-bin merge/insert checks in `free_forward`/`free_bin` without
   changing phase-72 fast-path semantics.

Macro `-jv` diagnostics: current JSON records 6 traces with one abort
(`leaving loop in root trace` at `json.lua:26`), upstream records 7 traces
with one `NYI: bytecode UCLO` abort at `json.lua:3`; text records 11 traces
with no abort on both builds and tables 4 traces with no abort on both. A
full `-jv` sweep of all 24 `bench/*.lua` files on current HEAD records 304
traces and zero aborts.

## Upstream comparison, post-phase-72 discovery refresh (2026-12-17)

Discovery refresh at current `HEAD` (`ba147cf`; `src/` is unchanged since
phase 72 `4f472db`). Pristine upstream `b82d612` (the vendored commit) was
cloned and built with plain `make`; both builds were installed with their own
`jit/` directories at equal-length 27-byte paths (`/tmp/opencode/cu_p73/luajit`
and `/tmp/opencode/up_p73/luajit`). `bench/run_bench.sh` (`RUNS=5`, all 24
files, 103 benchmarks) ran five interleaved rounds per build under
`taskset -c 2`, alternating the build order each round; each cell is the median
of that build's five report medians at 3-decimal resolution, and `spread` is
the build's own max-min over the five medians as a percentage of its median.

### Result

- All **103 benchmarks produced the same checksum** on both builds in all 10 reports.
- Geometric mean of ours/upstream: **0.7488 (-25.12%)**.
- Median |delta|: **1.059%**; 50/103 within ±1%, 55/103 within ±2%.
- Total of the 103 medians: 1814.139 ms vs upstream 2187.225 ms (-17.06%).
- The `-jv` trace counts are identical for all 24 benchmark files except
  `strfast.lua` (ours 14 vs upstream 13 in all five rounds) and `raw.lua`
  (ours 12 vs upstream 13 in round 1 only; 13 in the other four rounds).
  Ours recorded no abort in any round; upstream recorded one `buffer.lua`
  recording abort in round 5 (`error thrown or hook called during recording at
  buffer.lua:107`). Over five rounds ours records 1519 traces vs upstream
  1515.

This refresh reads 0.7488 (-25.12%) versus the phase-72 refresh's 0.7453
(-25.47%) with the same `src/`; the +0.35 percentage-point shift is
refresh-to-refresh host/layout drift (absolute medians dropped from the
phase-72 run's 1261 ms to 1814 ms here while upstream moved 1558 -> 2187 ms,
so compare only the relative columns). The large cumulative gaps remain
`table/new_var` -97.5%, `strfast/rep` -96.2%, `strfast/rep_sep` -95.5%,
`table/insert_remove` -75.8%, `table/concat_num` -72.8%,
`table/concat_sepnum` -67.8%, `table/concat_bounds` -66.7%,
`ffi/copy_str` -64.9%, `math/ldexp` -64.0%, `pattern/match` -62.6%,
`algorithms/comparator_sort` -59.7%, `bit/shift` -51.6%,
`cdata/divmod` -49.7%, `conv/tostring` -49.6%, `string/format` -47.9%,
`conv/tonumber` -45.6%, `bit64/tohex` -43.7% and `pattern/gsub` -40.1%
(9.280 vs 15.503 ms). The largest positive rows are `buffer/encbuf` +5.7%
(20.940 vs 19.808 ms, spreads 0.7%/1.5%), `algorithms/matmul` +2.3% (3.1%/5.0%),
the layout canary `ffi/memcpy` +1.5% (3.1%/0.3%), `iter/next` +1.1%
(0.3%/0.9%), `buffer/ref` +1.0% (1.1%/0.9%) and `algorithms/sieve` +0.4%
(2.2%/4.1%); `buffer/putf` reads -13.7% (17.899 vs 20.740 ms, 1.5%/0.2%),
`iter/pairs` -0.3% and `unpack/spread` -0.0%. Wide spreads are mostly single
episodes: ours `closure/iterator` 86.4% (round 5 read 29.429 ms vs
15.78-15.80 ms in rounds 1-4 while upstream stayed 15.78-16.32 ms),
`strfast/rep_sep` 16.9%, `refl/getmetatable` 9.8% and `strfast/sub` 9.2%;
upstream `refl/getmetatable` 12.4%, `coroutine/resume` 8.3%,
`buffer/codec` 7.1%, `buffer/reserve` 5.8%, `algorithms/matmul` 5.0% and
`algorithms/sieve` 4.1%; medians are taken over the five rounds.

| Benchmark | Ours (ms) | Upstream (ms) | Delta | Ours spread | Upstream spread | Checksum |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| algorithms/comparator_sort | 7.013 | 17.419 | -59.7% | 2.4% | 2.4% | 963484782 |
| algorithms/fib | 31.946 | 31.980 | -0.1% | 0.2% | 0.3% | 25000000 |
| algorithms/matmul | 13.557 | 13.255 | +2.3% | 3.1% | 5.0% | 5212 |
| algorithms/quicksort | 15.341 | 15.335 | +0.0% | 0.6% | 0.8% | 106426113807872 |
| algorithms/search | 21.556 | 21.563 | -0.0% | 0.3% | 0.2% | 59994 |
| algorithms/sieve | 26.399 | 26.304 | +0.4% | 2.2% | 4.1% | 216816 |
| bit/hex | 12.448 | 23.423 | -46.9% | 1.1% | 0.3% | 54308910816 |
| bit/mix | 25.771 | 25.792 | -0.1% | 0.3% | 0.2% | 343364547264 |
| bit/shift | 11.100 | 22.916 | -51.6% | 0.5% | 0.0% | 126242226395 |
| bit64/mix | 24.548 | 24.557 | -0.0% | 0.1% | 0.1% | 37665272586475 |
| bit64/shift | 24.816 | 24.827 | -0.0% | 0.5% | 0.4% | 225781289535667 |
| bit64/tohex | 14.298 | 25.378 | -43.7% | 1.5% | 0.8% | 31621301 |
| buffer/codec | 13.758 | 23.824 | -42.3% | 1.2% | 7.1% | 2565920000 |
| buffer/encbuf | 20.940 | 19.808 | +5.7% | 0.7% | 1.5% | 5002000000 |
| buffer/get | 17.742 | 26.571 | -33.2% | 0.5% | 3.0% | 412000000 |
| buffer/put | 18.371 | 20.400 | -9.9% | 1.8% | 0.2% | 26178776000 |
| buffer/putf | 17.899 | 20.740 | -13.7% | 1.5% | 0.2% | 3608759000 |
| buffer/ref | 28.296 | 28.003 | +1.0% | 1.1% | 0.9% | 337941120 |
| buffer/reserve | 20.603 | 28.820 | -28.5% | 0.7% | 5.8% | 7200012000000 |
| buffer/set | 17.217 | 24.845 | -30.7% | 2.7% | 1.5% | 285525000 |
| buffer/skip | 17.620 | 17.641 | -0.1% | 0.1% | 0.5% | 31992000000 |
| call/assert | 17.669 | 17.675 | -0.0% | 0.1% | 0.1% | 6480032400000 |
| call/pcall | 14.223 | 14.283 | -0.4% | 0.9% | 0.8% | 23520016800000 |
| call/tailcall | 14.844 | 14.847 | -0.0% | 0.8% | 0.6% | 8640007200000 |
| call/vararg | 18.356 | 18.347 | +0.0% | 0.4% | 0.1% | 46080144000000 |
| call/xpcall | 20.193 | 20.195 | -0.0% | 0.1% | 0.2% | 84000000 |
| cdata/arith | 18.416 | 18.489 | -0.4% | 0.5% | 0.4% | 256467208000000 |
| cdata/divmod | 11.541 | 22.947 | -49.7% | 0.8% | 0.1% | 23497125644211 |
| cdata/tonumber | 21.823 | 21.838 | -0.1% | 0.1% | 0.3% | 38388128 |
| closure/iterator | 15.790 | 15.841 | -0.3% | 86.4% | 3.4% | 17280014400000 |
| closure/upvalue | 19.673 | 19.667 | +0.0% | 0.2% | 0.2% | 24000000 |
| conv/tonumber | 13.682 | 25.149 | -45.6% | 0.7% | 0.2% | 450001500000 |
| conv/tostring | 11.292 | 22.390 | -49.6% | 1.9% | 0.6% | 1688895 |
| conv/tostring_kinds | 8.708 | 14.232 | -38.8% | 0.0% | 1.1% | 2012223 |
| coroutine/resume | 17.811 | 18.934 | -5.9% | 6.2% | 8.3% | 80000200000 |
| coroutine/wrap | 18.218 | 18.155 | +0.3% | 2.4% | 2.7% | 320000400000 |
| ffi/alloc | 19.631 | 19.638 | -0.0% | 0.1% | 0.1% | 2400024000000 |
| ffi/cast | 16.768 | 16.756 | +0.1% | 0.0% | 0.2% | 2000980000000 |
| ffi/copy | 16.132 | 16.190 | -0.4% | 0.8% | 0.4% | 386562440 |
| ffi/copy_big | 15.436 | 15.745 | -2.0% | 1.6% | 1.0% | 49330201 |
| ffi/copy_str | 5.752 | 16.381 | -64.9% | 0.4% | 0.4% | 461363675 |
| ffi/fill | 12.832 | 16.478 | -22.1% | 0.6% | 1.0% | 571492261 |
| ffi/fill_big | 15.461 | 15.514 | -0.3% | 2.4% | 2.3% | 50799146 |
| ffi/memcpy | 18.184 | 17.911 | +1.5% | 3.1% | 0.3% | 120 |
| ffi/string | 9.834 | 13.804 | -28.8% | 0.3% | 1.3% | 335750000 |
| ffi/struct_sum | 15.729 | 15.740 | -0.1% | 0.4% | 0.6% | 1200000000000 |
| ffi/typeof | 19.640 | 19.632 | +0.0% | 0.1% | 0.1% | 54000000 |
| ffi/xof | 19.631 | 19.634 | -0.0% | 0.1% | 0.2% | 192000000 |
| fmt/char | 18.189 | 19.937 | -8.8% | 0.8% | 2.4% | 133997300 |
| fmt/int | 13.408 | 20.845 | -35.7% | 0.5% | 0.5% | 4215240 |
| fmt/str | 17.864 | 18.891 | -5.4% | 1.7% | 0.9% | 18125000 |
| io/flush | 35.406 | 35.417 | -0.0% | 0.4% | 0.4% | 7200000 |
| io/write | 38.552 | 38.519 | +0.1% | 1.0% | 0.4% | 28800000 |
| iter/ipairs | 20.538 | 20.553 | -0.1% | 0.2% | 0.3% | 12500012500000 |
| iter/next | 16.599 | 16.425 | +1.1% | 0.3% | 0.9% | 64000800000 |
| iter/pairs | 17.556 | 17.610 | -0.3% | 0.5% | 1.2% | 400002000000 |
| math/clamp | 12.187 | 24.549 | -50.4% | 0.6% | 0.1% | 604800000 |
| math/ldexp | 7.080 | 19.679 | -64.0% | 2.7% | 0.2% | 920700000 |
| math/pow | 16.531 | 16.817 | -1.7% | 0.6% | 0.5% | 104857500000 |
| math/random | 15.759 | 15.801 | -0.3% | 1.2% | 0.9% | 2001687077 |
| math/round | 26.458 | 26.460 | -0.0% | 0.1% | 0.0% | 96000008000000 |
| math/sqrt | 29.653 | 29.653 | +0.0% | 0.1% | 0.1% | 5329332000 |
| numeric/bit_mix | 20.454 | 20.453 | +0.0% | 0.1% | 0.1% | 377065184 |
| numeric/float_mix | 19.083 | 19.081 | +0.0% | 0.1% | 0.1% | 125000011250000 |
| numeric/int_sum | 17.039 | 16.978 | +0.4% | 0.8% | 1.6% | 400000020000000 |
| oop/arith | 13.777 | 13.763 | +0.1% | 0.5% | 0.3% | 16800000 |
| oop/chain | 14.725 | 14.727 | -0.0% | 0.1% | 0.1% | 60000000 |
| oop/method | 15.727 | 15.722 | +0.0% | 0.1% | 0.2% | 46080028800000 |
| pattern/gmatch | 10.739 | 14.949 | -28.2% | 1.7% | 0.8% | 1200000 |
| pattern/gsub | 9.280 | 15.503 | -40.1% | 0.5% | 1.8% | 1011850 |
| pattern/match | 5.664 | 15.125 | -62.6% | 2.6% | 1.3% | 432700 |
| raw/access | 17.613 | 17.618 | -0.0% | 0.1% | 0.6% | 156000000 |
| raw/equal | 16.004 | 15.983 | +0.1% | 0.2% | 0.5% | 1500000 |
| refl/debug_getmetatable | 21.538 | 21.552 | -0.1% | 1.3% | 0.8% | 21000000 |
| refl/getfenv | 32.899 | 32.908 | -0.0% | 0.2% | 0.2% | 10000110000000 |
| refl/getmetatable | 22.704 | 22.740 | -0.2% | 9.8% | 12.4% | 70000000 |
| refl/setmetatable | 19.631 | 19.636 | -0.0% | 0.1% | 0.0% | 72000042000000 |
| refl/type | 31.244 | 31.895 | -2.0% | 0.3% | 0.7% | 12000000 |
| strfast/byte | 24.634 | 25.431 | -3.1% | 0.1% | 0.1% | 2970000000 |
| strfast/byte_neg | 23.027 | 23.813 | -3.3% | 0.4% | 0.2% | 2376000000 |
| strfast/bytes | 19.958 | 20.740 | -3.8% | 0.6% | 0.2% | 2375992872 |
| strfast/char | 20.395 | 22.183 | -8.1% | 0.8% | 0.4% | 253499944 |
| strfast/rep | 1.038 | 27.113 | -96.2% | 0.3% | 0.2% | 20400000 |
| strfast/rep_sep | 0.668 | 14.719 | -95.5% | 16.9% | 0.8% | 12250000 |
| strfast/sub | 20.159 | 28.051 | -28.1% | 9.2% | 2.1% | 311999980 |
| string/concat | 15.003 | 19.494 | -23.0% | 1.2% | 1.3% | 4735200 |
| string/find | 14.851 | 15.526 | -4.3% | 0.9% | 3.5% | 12000000 |
| string/format | 10.652 | 20.457 | -47.9% | 0.4% | 0.7% | 3866680 |
| strops/lower | 20.180 | 22.146 | -8.9% | 0.3% | 0.8% | 275400000 |
| strops/reverse | 19.320 | 21.234 | -9.0% | 0.1% | 1.2% | 232800000 |
| strops/upper | 20.100 | 22.136 | -9.2% | 0.8% | 3.4% | 198600000 |
| table/alloc_sum | 32.735 | 32.727 | +0.0% | 0.1% | 0.2% | 2000040000000 |
| table/array_sum | 24.765 | 24.787 | -0.1% | 0.3% | 0.4% | 200010000000 |
| table/concat_bounds | 9.468 | 28.418 | -66.7% | 4.3% | 1.2% | 8710800 |
| table/concat_num | 9.397 | 34.492 | -72.8% | 1.4% | 3.9% | 8933580 |
| table/concat_sepnum | 9.295 | 28.847 | -67.8% | 4.2% | 0.3% | 8711440 |
| table/hash_sum | 31.890 | 33.018 | -3.4% | 2.5% | 0.6% | 800400000 |
| table/insert_remove | 5.919 | 24.491 | -75.8% | 3.0% | 0.4% | 360018000200000 |
| table/new | 16.363 | 16.366 | -0.0% | 1.6% | 0.1% | 200000010000000 |
| table/new_var | 0.509 | 20.071 | -97.5% | 1.6% | 1.4% | 180000300000 |
| table/reuse | 21.142 | 21.098 | +0.2% | 0.6% | 0.2% | 14403600000 |
| unpack/spread | 19.647 | 19.651 | -0.0% | 0.2% | 0.2% | 1500057000000 |
| unpack/window | 20.615 | 20.614 | +0.0% | 0.1% | 0.1% | 2941096200000 |
## Phase 73: split `lj_str_new()` intern miss path into a cold helper (2026-12-17)

`lj_str_new()` kept the direct-mapped hit cache and the full hash, chain walk,
rehash and allocation path in one function, so GCC saved six callee-saved
registers and reserved 0x28 bytes of stack on every call, including a cache
hit.  The miss path now lives in `lj_str_new_miss()` (`LJ_NOINLINE`); the leaf
loads the prefix/tail words, computes the cache slot and probes the slot, then
passes `(lo, hi, hs)` to the helper so a miss reuses them instead of recomputing
the loads and signature.  Longer (`> 32` byte) comparisons use a call-free
inline 8-byte load loop (`str_streq_long()`) so the hit path has no libc call
and the only out-of-line transition from the leaf is a tail jump to the miss
helper.  The leaf still keeps `len` and one compare scratch in callee-saved
registers, so its prologue drops from six saved registers and 0x28 stack bytes
to two saves and 8 stack bytes; `.text` grows 176 bytes (628055 -> 628231).
Hash values, chain placement, `STR_CACHED` cache marking/invalidation,
secondary hashes and the arena bit are unchanged.  An intermediate variant
that passed only `(L, str, len)` and recomputed the words and signature inside
the helper read `text` +2.26% against baseline (15 pairs); passing the
already-loaded `(lo, hi, hs)` moved the same probe to -0.06%.

### Targeted A/B (clean HEAD vs candidate)

Baseline is clean HEAD (`29da702`) built at `/tmp/opencode/base73/luajit` and
candidate at `/tmp/opencode/cand74/luajit`, both 27-byte paths with sibling
`jit/` directories.  Fresh processes ran interleaved under
`setarch x86_64 -R taskset -c 2`, alternating build order, with identical
output checksums on every pair.  Each cell is the median; paired values are
per-pair deltas.

| Workload | Baseline | Phase 73 | Delta | Paired median | Faster |
| --- | ---: | ---: | ---: | ---: | ---: |
| `strfast/sub` (9 pairs) | 20.206 ms | 18.673 ms | **-7.59%** | -7.79% | 9/9 |
| `strfast/char` (9 pairs) | 20.355 ms | 20.188 ms | -0.82% | -0.75% | 9/9 |
| `pattern/gmatch` (9 pairs) | 10.672 ms | 10.585 ms | -0.82% | -0.76% | 9/9 |
| `pattern/match` (9 pairs) | 5.684 ms | 5.755 ms | +1.25% | +3.10% | 2/9 |
| `string/concat` (9 pairs) | 15.180 ms | 15.256 ms | +0.50% | +0.44% | 3/9 |
| `string/find` (9 pairs) | 14.799 ms | 14.806 ms | +0.05% | +0.04% | 3/9 |
| `string/format` (9 pairs) | 10.803 ms | 10.760 ms | -0.40% | -0.40% | 5/9 |
| macro JSON encode/decode (25 pairs) | 18.48 ms | 18.73 ms | +1.34% | +0.59% | 9/25 |
| macro text/log parse (25 pairs) | 36.13 ms | 36.03 ms | -0.27% | -0.39% | 17/25 |
| macro tables/GC churn (25 pairs) | 12.87 ms | 12.94 ms | +0.58% | +0.53% | 10/25 |
| intern hit probe (13 pairs) | 18.352 ms | 18.394 ms | +0.23% | +0.34% | 5/13 |
| intern miss probe (13 pairs) | 40.984 ms | 41.754 ms | +1.88% | +3.56% | 4/13 |

An earlier 15-pair macro run read JSON -1.35%, text -0.06% and tables -0.92%,
while the 25-pair repeat above flips JSON to +1.34%; the macro workload is
therefore treated as neutral/noisy.  The pure miss probe is slower because it
now pays the out-of-line call on every key, while the benchmark rows that call
`lj_str_new()` from C string operations (`strfast/sub`, `buffer/get`,
`buffer/set`, `fmt/str`, `fmt/char`, `pattern/gmatch`) are consistently faster.
The small `pattern/match` and concat/find movements are reported and revisited
in the full suite below.

### Full-suite A/B

Three interleaved `RUNS=5` full-suite reports per build
(`/tmp/opencode/fs_p74/{1,2,3}_{base,opt}.md`; 27-byte equal paths).  All 103
checksums match in all six reports and the `-jv` per-file trace/abort tables
are identical (304 traces, 0 aborts per report for both).  Per-round geometric
means are +0.052%, +0.012% and +0.009%; the median-of-three per-row geometric
mean is **+0.155%** (totals of medians 1815.364 -> 1816.312 ms, +0.052%;
85/103 within ±1%, 96/103 within ±2%, median absolute delta 0.127%, 50/103
rows faster).  Rows faster in all three rounds include `strfast/sub` -7.8%
(-8.4/-7.8/-5.1%), `buffer/get` -6.3% (-6.3/-6.3/-6.2%), `buffer/set` -5.3%
(-5.4/-5.3/-5.3%), `fmt/str` -2.0%, `fmt/char` -1.4%, `pattern/gmatch` -1.2%,
`strfast/char` -1.1% and `coroutine/resume` -1.0%.  The largest positive
medians are layout-sensitive rows `pattern/match` +4.6%
(+4.6/+2.4/+10.4%), `algorithms/sieve` +4.1% (+4.1/+0.9/+4.1%),
`table/concat_sepnum` +2.3%, `table/concat_num` +1.9%, `fmt/int` +1.7%,
`table/concat_bounds` +1.6% and `strops/reverse` +1.5%.  The suite is
JIT-dominated, so the overall read is statistically neutral (all three round
geomeans within +0.06% of zero; median-of-three per-row +0.155%), with the
string-cache rows moving clearly lower.

### Deterministic checks and regression test

* New `test/regression/tests/test_strnew_split.lua` (2094 assertions) covers
  the leaf cache-hit path, chain-hit caching through the miss helper, the
  >32-byte 8-byte compare loop over every single-byte variant, embedded NULs,
  cache eviction over all 4096 hit slots, GC sweep/recycle, and JIT/interpreter
  parity; it passes on both baseline and candidate and brings the regression
  suite to 81 files.
* `-jv` tables in all six full-suite reports are identical per file across
  both builds (304 traces, 0 aborts each), and direct `-jv` stderr/stdout
  comparisons on `bench/pattern.lua`, `bench/string.lua`, `bench/strfast.lua`
  and `bench/table.lua` are byte-identical with matching checksums (14, 8, 13
  and 32 trace lines).
* `-jdump=i` on `/tmp/opencode/str_new_probe.lua` produces 507 normalized
  lines (addresses, hash slots and source slot numbers masked) with a
  byte-identical diff on both builds; the probe prints checksum `599040` on
  both.
* `./check.sh` exits 0: 81 regression files, unit suite, external corpus
  EXT_RESULT.
## Upstream comparison, phase 73 refresh (2026-12-17)

Phase-73 refresh of the tree after the `lj_str_new()` miss-path split. Pristine
upstream `b82d612` (the vendored commit) was built with plain `make`; both
builds were installed with their own `jit/` directories at equal-length
27-byte paths (`/tmp/opencode/cu_p74/luajit` and
`/tmp/opencode/up_p74/luajit`). `bench/run_bench.sh` (`RUNS=5`, all 24 files,
103 benchmarks) ran five interleaved rounds per build under
`setarch x86_64 -R taskset -c 2`, alternating the build order each round; each
cell is the median of that build's five report medians at 3-decimal
resolution, and `spread` is the build's own max-min over the five medians as
a percentage of its median.

### Result

- All **103 benchmarks produced the same checksum** on both builds in all 10 reports.
- Geometric mean of ours/upstream: **0.7497 (-25.03%)**.
- Median |delta|: **1.209%**; 50/103 within ±1%, 55/103 within ±2%.
- Total of the 103 medians: 1814.230 ms vs upstream 2185.936 ms (-17.00%).
- The `-jv` trace counts are identical for all 24 benchmark files except
  `strfast.lua` (ours 14 vs upstream 13 in all five rounds) and `raw.lua`
  (ours 13 vs upstream 12 in round 5 only; 13 in the other four rounds).
  Neither build recorded an abort in any of the 10 reports. Over five rounds
  ours records 1520 traces vs upstream 1514.

This refresh reads 0.7497 (-25.03%) versus the post-phase-72 discovery
refresh's 0.7488 (-25.12%); the same-runner A/B of phase 73 against clean HEAD
(`29da702`) was neutral-to-slightly-slower on the full suite (+0.052%, +0.012%
and +0.009% per-round geometric mean, median-of-three per-row +0.155%) while
consistently moving the string-cache rows lower (`strfast/sub` -7.8%,
`buffer/get` -6.3%, `buffer/set` -5.3%), so the headline stays inside
refresh-to-refresh drift. The large cumulative gaps remain `table/new_var`
-97.5%, `strfast/rep` -96.2%, `strfast/rep_sep` -95.4%,
`table/insert_remove` -75.8%, `table/concat_num` -72.2%,
`table/concat_sepnum` -66.9%, `table/concat_bounds` -65.6%,
`ffi/copy_str` -64.9%, `math/ldexp` -64.0%, `pattern/match` -61.8%,
`algorithms/comparator_sort` -59.2%, `bit/shift` -51.5%,
`math/clamp` -50.5%, `cdata/divmod` -49.7%, `conv/tostring` -49.1%,
`string/format` -47.4%, `bit/hex` -46.5%, `conv/tonumber` -45.5% and
`bit64/tohex` -42.9%. The largest positive rows are `algorithms/matmul` +5.7%
(14.269 vs 13.501 ms, spreads 7.7%/3.0%), `buffer/encbuf` +5.4%
(21.006 vs 19.933 ms, 1.3%/1.0%), the layout canary `ffi/memcpy` +1.5%
(18.185 vs 17.914 ms, 0.8%/1.1%), `iter/next` +1.1% (16.568 vs 16.395 ms,
1.0%/0.5%), `buffer/ref` +1.0% (28.369 vs 28.096 ms, 1.0%/0.9%) and
`math/random` +0.5% (15.806 vs 15.720 ms, 0.9%/0.5%); `buffer/putf` reads
-14.2% (17.777 vs 20.709 ms, 1.2%/0.6%), `buffer/get` -37.5%,
`buffer/set` -34.0%, `strfast/sub` -33.5%, `fmt/int` -35.3%,
`pattern/gmatch` -29.1%, `iter/pairs` -0.4% and `unpack/window` +0.0%.
The widest spreads are ours `ffi/copy_big` 14.1%, `refl/getmetatable` 11.6%,
`algorithms/matmul` 7.7%, `strfast/rep_sep` 6.4%, `coroutine/resume` 5.8%,
`pattern/match` 4.5%, `algorithms/sieve` 3.8% and `table/concat_bounds` 3.6%;
upstream `coroutine/resume` 10.6%, `refl/getmetatable` 8.7%,
`buffer/codec` 7.4%, `buffer/reserve` 5.4%, `algorithms/sieve` 5.1%,
`buffer/get` 3.7%, `string/find` 3.3% and `algorithms/matmul` 3.0%; medians
are taken over the five rounds.

| Benchmark | Ours (ms) | Upstream (ms) | Delta | Ours spread | Upstream spread | Checksum |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| algorithms/comparator_sort | 7.026 | 17.202 | -59.2% | 2.7% | 1.4% | 963484782 |
| algorithms/fib | 31.924 | 31.946 | -0.1% | 0.2% | 0.6% | 25000000 |
| algorithms/matmul | 14.269 | 13.501 | +5.7% | 7.7% | 3.0% | 5212 |
| algorithms/quicksort | 15.375 | 15.332 | +0.3% | 0.6% | 0.3% | 106426113807872 |
| algorithms/search | 21.573 | 21.567 | +0.0% | 0.3% | 0.1% | 59994 |
| algorithms/sieve | 26.890 | 26.976 | -0.3% | 3.8% | 5.1% | 216816 |
| bit/hex | 12.521 | 23.414 | -46.5% | 0.4% | 1.2% | 54308910816 |
| bit/mix | 25.765 | 25.819 | -0.2% | 0.3% | 0.6% | 343364547264 |
| bit/shift | 11.116 | 22.921 | -51.5% | 0.4% | 0.1% | 126242226395 |
| bit64/mix | 24.550 | 24.555 | -0.0% | 0.1% | 0.1% | 37665272586475 |
| bit64/shift | 24.804 | 24.806 | -0.0% | 0.4% | 0.3% | 225781289535667 |
| bit64/tohex | 14.450 | 25.308 | -42.9% | 1.2% | 0.5% | 31621301 |
| buffer/codec | 13.933 | 22.290 | -37.5% | 0.4% | 7.4% | 2565920000 |
| buffer/encbuf | 21.006 | 19.933 | +5.4% | 1.3% | 1.0% | 5002000000 |
| buffer/get | 16.604 | 26.567 | -37.5% | 0.3% | 3.7% | 412000000 |
| buffer/put | 18.430 | 20.381 | -9.6% | 0.3% | 0.4% | 26178776000 |
| buffer/putf | 17.777 | 20.709 | -14.2% | 1.2% | 0.6% | 3608759000 |
| buffer/ref | 28.369 | 28.096 | +1.0% | 1.0% | 0.9% | 337941120 |
| buffer/reserve | 20.603 | 28.838 | -28.6% | 0.7% | 5.4% | 7200012000000 |
| buffer/set | 16.278 | 24.663 | -34.0% | 0.6% | 1.4% | 285525000 |
| buffer/skip | 17.629 | 17.651 | -0.1% | 0.2% | 0.4% | 31992000000 |
| call/assert | 17.680 | 17.669 | +0.1% | 0.3% | 0.1% | 6480032400000 |
| call/pcall | 14.283 | 14.270 | +0.1% | 0.8% | 0.7% | 23520016800000 |
| call/tailcall | 14.889 | 14.892 | -0.0% | 0.6% | 0.7% | 8640007200000 |
| call/vararg | 18.367 | 18.350 | +0.1% | 0.2% | 0.2% | 46080144000000 |
| call/xpcall | 20.186 | 20.189 | -0.0% | 0.3% | 0.3% | 84000000 |
| cdata/arith | 18.438 | 18.489 | -0.3% | 0.3% | 0.3% | 256467208000000 |
| cdata/divmod | 11.534 | 22.940 | -49.7% | 2.2% | 0.1% | 23497125644211 |
| cdata/tonumber | 21.831 | 21.835 | -0.0% | 0.2% | 0.1% | 38388128 |
| closure/iterator | 15.803 | 15.796 | +0.0% | 0.4% | 0.5% | 17280014400000 |
| closure/upvalue | 19.663 | 19.663 | +0.0% | 0.3% | 0.1% | 24000000 |
| conv/tonumber | 13.708 | 25.146 | -45.5% | 1.5% | 0.2% | 450001500000 |
| conv/tostring | 11.393 | 22.381 | -49.1% | 1.2% | 0.5% | 1688895 |
| conv/tostring_kinds | 8.789 | 14.254 | -38.3% | 0.3% | 0.6% | 2012223 |
| coroutine/resume | 18.419 | 18.368 | +0.3% | 5.8% | 10.6% | 80000200000 |
| coroutine/wrap | 18.226 | 18.368 | -0.8% | 0.7% | 1.9% | 320000400000 |
| ffi/alloc | 19.643 | 19.633 | +0.1% | 0.2% | 0.2% | 2400024000000 |
| ffi/cast | 16.794 | 16.783 | +0.1% | 0.7% | 0.3% | 2000980000000 |
| ffi/copy | 16.152 | 16.225 | -0.4% | 0.3% | 0.7% | 386562440 |
| ffi/copy_big | 15.445 | 15.634 | -1.2% | 14.1% | 0.3% | 49330201 |
| ffi/copy_str | 5.744 | 16.365 | -64.9% | 0.8% | 0.1% | 461363675 |
| ffi/fill | 12.826 | 16.473 | -22.1% | 0.2% | 0.7% | 571492261 |
| ffi/fill_big | 15.188 | 15.541 | -2.3% | 0.2% | 0.6% | 50799146 |
| ffi/memcpy | 18.185 | 17.914 | +1.5% | 0.8% | 1.1% | 120 |
| ffi/string | 9.840 | 13.674 | -28.0% | 1.2% | 0.3% | 335750000 |
| ffi/struct_sum | 15.764 | 15.771 | -0.0% | 0.1% | 0.5% | 1200000000000 |
| ffi/typeof | 19.643 | 19.641 | +0.0% | 0.1% | 0.2% | 54000000 |
| ffi/xof | 19.641 | 19.635 | +0.0% | 0.1% | 0.1% | 192000000 |
| fmt/char | 17.882 | 19.968 | -10.4% | 0.6% | 1.2% | 133997300 |
| fmt/int | 13.646 | 21.075 | -35.3% | 2.0% | 1.2% | 4215240 |
| fmt/str | 17.107 | 18.877 | -9.4% | 1.7% | 0.8% | 18125000 |
| io/flush | 35.424 | 35.425 | -0.0% | 0.6% | 0.2% | 7200000 |
| io/write | 38.557 | 38.515 | +0.1% | 0.9% | 1.6% | 28800000 |
| iter/ipairs | 20.550 | 20.534 | +0.1% | 0.2% | 0.2% | 12500012500000 |
| iter/next | 16.568 | 16.395 | +1.1% | 1.0% | 0.5% | 64000800000 |
| iter/pairs | 17.556 | 17.623 | -0.4% | 0.2% | 0.5% | 400002000000 |
| math/clamp | 12.158 | 24.555 | -50.5% | 0.9% | 0.1% | 604800000 |
| math/ldexp | 7.082 | 19.652 | -64.0% | 0.2% | 0.2% | 920700000 |
| math/pow | 16.524 | 16.806 | -1.7% | 2.0% | 0.3% | 104857500000 |
| math/random | 15.806 | 15.720 | +0.5% | 0.9% | 0.5% | 2001687077 |
| math/round | 26.470 | 26.465 | +0.0% | 0.1% | 0.1% | 96000008000000 |
| math/sqrt | 29.661 | 29.649 | +0.0% | 0.1% | 0.1% | 5329332000 |
| numeric/bit_mix | 20.458 | 20.470 | -0.1% | 0.0% | 0.3% | 377065184 |
| numeric/float_mix | 19.090 | 19.083 | +0.0% | 0.1% | 0.1% | 125000011250000 |
| numeric/int_sum | 17.014 | 17.000 | +0.1% | 1.4% | 1.0% | 400000020000000 |
| oop/arith | 13.759 | 13.765 | -0.0% | 0.2% | 0.7% | 16800000 |
| oop/chain | 14.726 | 14.733 | -0.0% | 0.1% | 0.2% | 60000000 |
| oop/method | 15.727 | 15.737 | -0.1% | 0.1% | 0.2% | 46080028800000 |
| pattern/gmatch | 10.598 | 14.953 | -29.1% | 0.7% | 0.8% | 1200000 |
| pattern/gsub | 9.271 | 15.565 | -40.4% | 2.0% | 0.9% | 1011850 |
| pattern/match | 5.764 | 15.102 | -61.8% | 4.5% | 0.5% | 432700 |
| raw/access | 17.656 | 17.656 | +0.0% | 0.7% | 1.0% | 156000000 |
| raw/equal | 16.037 | 16.024 | +0.1% | 1.3% | 1.0% | 1500000 |
| refl/debug_getmetatable | 21.606 | 21.538 | +0.3% | 1.6% | 0.8% | 21000000 |
| refl/getfenv | 32.899 | 32.896 | +0.0% | 0.1% | 0.1% | 10000110000000 |
| refl/getmetatable | 22.699 | 23.317 | -2.7% | 11.6% | 8.7% | 70000000 |
| refl/setmetatable | 19.644 | 19.639 | +0.0% | 0.1% | 0.2% | 72000042000000 |
| refl/type | 31.225 | 31.968 | -2.3% | 0.3% | 2.4% | 12000000 |
| strfast/byte | 24.667 | 25.438 | -3.0% | 0.1% | 0.1% | 2970000000 |
| strfast/byte_neg | 23.091 | 23.835 | -3.1% | 1.0% | 0.4% | 2376000000 |
| strfast/bytes | 19.963 | 20.744 | -3.8% | 0.2% | 0.3% | 2375992872 |
| strfast/char | 20.270 | 22.162 | -8.5% | 0.6% | 0.8% | 253499944 |
| strfast/rep | 1.037 | 27.037 | -96.2% | 0.2% | 1.0% | 20400000 |
| strfast/rep_sep | 0.676 | 14.677 | -95.4% | 6.4% | 1.4% | 12250000 |
| strfast/sub | 18.654 | 28.032 | -33.5% | 1.4% | 0.7% | 311999980 |
| string/concat | 15.107 | 19.401 | -22.1% | 0.3% | 1.8% | 4735200 |
| string/find | 14.862 | 15.455 | -3.8% | 0.7% | 3.3% | 12000000 |
| string/format | 10.774 | 20.474 | -47.4% | 0.9% | 0.8% | 3866680 |
| strops/lower | 20.337 | 22.101 | -8.0% | 0.1% | 0.9% | 275400000 |
| strops/reverse | 19.591 | 21.303 | -8.0% | 1.3% | 1.1% | 232800000 |
| strops/upper | 20.285 | 22.133 | -8.3% | 1.4% | 0.9% | 198600000 |
| table/alloc_sum | 32.731 | 32.729 | +0.0% | 0.1% | 0.1% | 2000040000000 |
| table/array_sum | 24.816 | 24.798 | +0.1% | 0.7% | 0.4% | 200010000000 |
| table/concat_bounds | 9.758 | 28.383 | -65.6% | 3.6% | 1.7% | 8710800 |
| table/concat_num | 9.603 | 34.526 | -72.2% | 2.3% | 0.3% | 8933580 |
| table/concat_sepnum | 9.397 | 28.423 | -66.9% | 1.9% | 0.5% | 8711440 |
| table/hash_sum | 32.267 | 32.904 | -1.9% | 1.5% | 1.5% | 800400000 |
| table/insert_remove | 5.936 | 24.553 | -75.8% | 2.3% | 0.8% | 360018000200000 |
| table/new | 16.363 | 16.370 | -0.0% | 0.2% | 0.1% | 200000010000000 |
| table/new_var | 0.508 | 20.008 | -97.5% | 0.6% | 1.4% | 180000300000 |
| table/reuse | 21.109 | 21.097 | +0.1% | 0.6% | 0.3% | 14403600000 |
| unpack/spread | 19.678 | 19.655 | +0.1% | 0.9% | 0.1% | 1500057000000 |
| unpack/window | 20.620 | 20.619 | +0.0% | 0.1% | 0.1% | 2941096200000 |

## Phase 74: cache `lj_str_haspattern()` in `GCstr.hashalg` with a byte table (2026-12-17)

`lj_str_haspattern()` ran on every `string.find()` call that did not take an
explicit fixed-string argument, and during trace recording, rescanning the
pattern bytes with `lj_char_ispunct()` followed by `strchr("^$*+?.([%-", c)`
for every punctuation byte. The immutable result is now cached in two spare
bits of `GCstr.hashalg` (`STR_PATTERN_KNOWN` 0x04, `STR_PATTERN_YES` 0x08),
alongside the dense-hash bit 0, `STR_CACHED` bit 1 and `STR_ARENA` bit 7.
`lj_str_haspattern()` is an inline header wrapper that returns the cached bit
when known; only the first call per interned string enters the cold
`lj_str_haspattern_slow()`, which scans once with a 256-byte
`str_pattern_bits` lookup table replacing the punctuation test and `strchr`.
The existing `s->hashalg = hashalg | (s->hashalg & STR_ARENA)` assignment
clears the pattern bits for fresh/reused blocks, while the rehash `|= 1` /
`&= ~1` operations and pool recycling preserve them. Binary `.text` grows by
184 bytes (628231 -> 628415); hashes, intern identity, `STR_CACHED` and the
arena bit are unchanged.

### Targeted A/B (clean HEAD vs candidate)

Baseline is clean HEAD (`46065fa`, same `src/` as `c1c800e`) built at
`/tmp/opencode/base74/luajit` and candidate at `/tmp/opencode/cand75/luajit`,
both 27-byte paths with sibling `jit/` directories. Fresh processes ran
interleaved under `setarch x86_64 -R taskset -c 2`, alternating build order,
with identical output checksums on every pair. Macro runs pass an explicit
round count (JSON 1200, text 1200, tables 600) to amortize process startup.

| Workload | Baseline | Phase 74 | Delta | Paired median | Paired mean | Faster |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| macro JSON encode/decode (21 pairs) | 66.97 ms | 63.01 ms | **-5.91%** | -3.78% | -4.25% | 17/21 |
| macro text/log parse (21 pairs) | 267.36 ms | 266.74 ms | -0.23% | -0.20% | +3.11% | 14/21 |
| macro tables/GC churn (21 pairs) | 53.13 ms | 53.08 ms | -0.09% | -0.05% | +0.26% | 11/21 |
| `pattern/gmatch` (9 pairs) | 10.678 ms | 10.631 ms | -0.44% | -0.15% | +0.32% | 5/9 |
| `pattern/gsub` (9 pairs) | 9.392 ms | 9.427 ms | +0.37% | -0.12% | +0.07% | 5/9 |
| `pattern/match` (9 pairs) | 5.943 ms | 5.907 ms | -0.61% | +0.55% | +0.35% | 3/9 |
| `string/find` (9 pairs) | 14.874 ms | 14.850 ms | -0.16% | -0.05% | +0.73% | 5/9 |
| `string/format` (9 pairs) | 10.902 ms | 10.987 ms | +0.78% | +1.82% | +1.98% | 2/9 |
| fixed/pattern `find` probe, `jit.off` (9 pairs) | 41.57 ms | 39.51 ms | -4.95% | -3.84% | -6.43% | 9/9 |

The JSON macro is the target: its decode loop repeatedly calls `string.find`
with the same interned patterns, so after the first call the cached bit makes
the check a header load/test. The text macro's patterns mostly begin with a
pattern-special byte, so its original scan exited on byte one and the gain is
small; tables never calls `lj_str_haspattern()` on a hot path and is neutral.
The 21-pair text paired mean is inflated by one outlier pair while its median
and 14/21 faster count show a small improvement. The full-suite pattern and
string rows are within run-to-run noise in the fresh targeted run (paired
medians -0.15%, -0.12%, +0.55%, -0.05% and +1.82%), while the interpreter-only
fixed/pattern probe repeats the gain at -3.84% paired median (9/9, checksum
57600 on all pairs).

### Full-suite A/B

Three interleaved `RUNS=5` full-suite reports per build
(`/tmp/opencode/fs_ab74/{1,2,3}_{base,opt}.md`; 27-byte equal paths). All 103
checksums match in all six reports and the `-jv` per-file trace/abort tables
are identical (304 traces, 0 aborts per report for both). Per-round geometric
means are -0.130%, -0.021% and -0.031%; the median-of-three per-row geometric
mean is **-0.022%** (totals of medians 1814.698 -> 1814.017 ms, -0.038%;
97/103 within ±1%, 101/103 within ±2%, median absolute delta 0.070%, 54/55/54
rows faster per round). The suite is JIT-dominated, so this is neutral as
expected for a change that only affects the pattern-special scan; the largest
negative medians are `coroutine/resume` -2.14%, `strops/upper` -1.22%,
`strfast/rep_sep` -1.17%, `algorithms/sieve` -1.05%, `numeric/int_sum` -0.91%,
`algorithms/comparator_sort` -0.61%, `coroutine/wrap` -0.56%,
`string/concat` -0.41%, `call/tailcall` -0.30%, `buffer/codec` -0.29%,
`table/concat_sepnum` -0.29% and `bit/hex` -0.27%. The largest positive
medians are layout-sensitive `pattern/match` +3.96% (the same known layout
noise as phase 73), `string/format` +1.26%, `refl/getmetatable` +0.80%,
`table/hash_sum` +0.57%, `algorithms/matmul` +0.29%, `table/concat_bounds`
+0.29%, `pattern/gmatch` +0.27%, `math/random` +0.27%, `table/insert_remove`
+0.27%, `buffer/ref` +0.20%, `conv/tonumber` +0.19% and `ffi/copy` +0.18%.

### Deterministic checks and regression test

* New `test/regression/tests/test_strhaspattern_cache.lua` (1953 assertions)
  covers the exact `^$*+?.([%-` accept set over all 256 byte values,
  malformed-pattern errors for `(`, `[` and `%`, cached results across
  intern-table growth/shrink, stale-cache recycling of a same-size block from
  a no-special literal into a malformed pattern and a valid pattern, and
  JIT/interpreter parity; the regression suite is now 82 files.
* All six full-suite reports have identical per-file `-jv` trace/abort tables
  (304 traces, 0 aborts each). Direct `-jv` on `bench/pattern.lua` and on
  `/tmp/opencode/hashat_probe.lua` produces byte-identical stderr (14 and 17
  lines) and matching checksums between base and candidate.
* Normalized `-jdump=i` on `/tmp/opencode/hashat_probe.lua` produces 537 lines
  with an identical diff on both builds; the probe prints checksum `44000` on
  both.
* `./check.sh` exits 0: 82 regression files, unit suite, external corpus
  504/508 with 4 known failures.

## Upstream comparison, phase 74 refresh (2026-12-17)

Phase-74 refresh of the tree after caching `lj_str_haspattern()` in
`GCstr.hashalg`. Pristine upstream `b82d612` (the vendored commit) was built
with plain `make`; both builds were installed with their own `jit/`
directories at equal-length 27-byte paths (`/tmp/opencode/cu_p75/luajit` and
`/tmp/opencode/up_p75/luajit`). `bench/run_bench.sh` (`RUNS=5`, all 24 files,
103 benchmarks) ran five interleaved rounds per build under
`setarch x86_64 -R taskset -c 2`, alternating the build order each round; each
cell is the median of that build's five report medians at 3-decimal
resolution, and `spread` is the build's own max-min over the five medians as a
percentage of its median.

### Result

- All **103 benchmarks produced the same checksum** on both builds in all 10 reports.
- Geometric mean of ours/upstream: **0.7501 (-24.99%)**.
- Median |delta|: **1.309%**; 48/103 within ±1%, 54/103 within ±2%.
- Total of the 103 medians: 1814.846 ms vs upstream 2183.803 ms (-16.90%).
- The `-jv` trace counts are identical for all 24 benchmark files except
  `strfast.lua` (ours 14 vs upstream 13 in all five rounds), `raw.lua`
  (round 5 only ours 13 vs upstream 12; 13 in rounds 1-4) and `algorithms.lua`
  (round 5 only ours 71 vs upstream 69; 71 in rounds 1-4). Neither build
  recorded an abort in any of our rounds; upstream recorded one `buffer.lua`
  recording abort in round 3 (`error thrown or hook called during recording`).
  Over five rounds ours records 1520 traces vs upstream 1512.

This refresh reads 0.7501 (-24.99%) versus the phase-73 refresh's 0.7497
(-25.03%), as expected for a change that leaves the suite neutral and targets
the JSON macro; the same-runner A/B of phase 74 against clean HEAD read
-0.130%, -0.021% and -0.031% per-round geomean. The large cumulative gaps
remain `table/new_var` -97.5%, `strfast/rep` -96.2%, `strfast/rep_sep`
-95.5%, `table/insert_remove` -76.2%, `table/concat_num` -72.3%,
`table/concat_sepnum` -67.0%, `table/concat_bounds` -65.7%, `ffi/copy_str`
-64.9%, `math/ldexp` -64.0%, `pattern/match` -61.9%,
`algorithms/comparator_sort` -60.1%, `bit/shift` -51.3%, `math/clamp` -50.3%,
`cdata/divmod` -49.7%, `conv/tostring` -49.1%, `string/format` -47.1%,
`bit/hex` -46.6% and `conv/tonumber` -45.4%. The largest positive rows are
`refl/getmetatable` +8.2% (24.611 vs 22.736 ms, 9.5%/13.5% spreads),
`buffer/encbuf` +6.5% (20.977 vs 19.697 ms, 3.6%/3.7%), `algorithms/matmul`
+4.9% (14.214 vs 13.552 ms, 8.1%/1.3%), the layout canary `ffi/memcpy` +1.5%
(18.175 vs 17.901 ms, 0.1%/0.2%), `iter/next` +1.2% (16.568 vs 16.366 ms,
0.6%/0.5%) and `buffer/ref` +1.1% (28.264 vs 27.964 ms, 1.4%/1.4%);
`buffer/putf` reads -13.9% (17.791 vs 20.670 ms, 0.4%/0.3%), `buffer/get`
-37.5%, `buffer/set` -33.5%, `strfast/sub` -33.5%, `fmt/int` -34.8%,
`pattern/gmatch` -28.8% and `pattern/gsub` -40.2%. The widest spreads are ours
`pattern/gmatch` 53.4% (round 1 read 16.216 ms vs 10.550-10.651 ms in rounds
2-5), `pattern/gsub` 24.5% (round 1 11.428 vs 9.169-9.282), `refl/getmetatable`
9.5%, `algorithms/matmul` 8.1%, `strfast/rep_sep` 7.5% and `pattern/match`
7.3%; upstream `refl/getmetatable` 13.5%, `algorithms/sieve` 5.3%,
`buffer/reserve` 5.2%, `coroutine/resume` 4.2%, `buffer/encbuf` 3.7%,
`string/find` 3.4% and `coroutine/wrap` 3.1%; medians are taken over the five
rounds.

| Benchmark | Ours (ms) | Upstream (ms) | Delta | Ours spread | Upstream spread | Checksum |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| algorithms/comparator_sort | 6.935 | 17.363 | -60.1% | 2.0% | 1.0% | 963484782 |
| algorithms/fib | 31.906 | 31.906 | +0.0% | 0.4% | 0.2% | 25000000 |
| algorithms/matmul | 14.214 | 13.552 | +4.9% | 8.1% | 1.3% | 5212 |
| algorithms/quicksort | 15.365 | 15.295 | +0.5% | 1.2% | 1.0% | 106426113807872 |
| algorithms/search | 21.573 | 21.538 | +0.2% | 0.2% | 0.4% | 59994 |
| algorithms/sieve | 26.798 | 26.891 | -0.3% | 2.4% | 5.3% | 216816 |
| bit/hex | 12.510 | 23.437 | -46.6% | 0.6% | 0.7% | 54308910816 |
| bit/mix | 25.735 | 25.748 | -0.1% | 0.3% | 0.2% | 343364547264 |
| bit/shift | 11.147 | 22.905 | -51.3% | 0.2% | 0.2% | 126242226395 |
| bit64/mix | 24.544 | 24.546 | -0.0% | 0.0% | 0.1% | 37665272586475 |
| bit64/shift | 24.832 | 24.814 | +0.1% | 0.4% | 0.7% | 225781289535667 |
| bit64/tohex | 14.385 | 25.255 | -43.0% | 0.3% | 0.5% | 31621301 |
| buffer/codec | 13.963 | 22.225 | -37.2% | 1.2% | 0.9% | 2565920000 |
| buffer/encbuf | 20.977 | 19.697 | +6.5% | 3.6% | 3.7% | 5002000000 |
| buffer/get | 16.609 | 26.555 | -37.5% | 0.3% | 0.7% | 412000000 |
| buffer/put | 18.411 | 20.348 | -9.5% | 0.0% | 0.3% | 26178776000 |
| buffer/putf | 17.791 | 20.670 | -13.9% | 0.4% | 0.3% | 3608759000 |
| buffer/ref | 28.264 | 27.964 | +1.1% | 1.4% | 1.4% | 337941120 |
| buffer/reserve | 20.584 | 28.798 | -28.5% | 0.1% | 5.2% | 7200012000000 |
| buffer/set | 16.279 | 24.498 | -33.5% | 0.1% | 2.9% | 285525000 |
| buffer/skip | 17.613 | 17.654 | -0.2% | 0.1% | 0.1% | 31992000000 |
| call/assert | 17.670 | 17.672 | -0.0% | 0.0% | 0.1% | 6480032400000 |
| call/pcall | 14.666 | 14.662 | +0.0% | 0.1% | 0.1% | 23520016800000 |
| call/tailcall | 14.844 | 14.861 | -0.1% | 0.3% | 0.5% | 8640007200000 |
| call/vararg | 18.335 | 18.344 | -0.0% | 0.2% | 0.4% | 46080144000000 |
| call/xpcall | 20.177 | 20.181 | -0.0% | 0.2% | 0.1% | 84000000 |
| cdata/arith | 18.420 | 18.468 | -0.3% | 0.2% | 0.1% | 256467208000000 |
| cdata/divmod | 11.544 | 22.929 | -49.7% | 0.6% | 0.2% | 23497125644211 |
| cdata/tonumber | 21.823 | 21.830 | -0.0% | 0.1% | 0.1% | 38388128 |
| closure/iterator | 15.795 | 15.787 | +0.1% | 0.1% | 0.1% | 17280014400000 |
| closure/upvalue | 19.661 | 19.656 | +0.0% | 0.1% | 0.1% | 24000000 |
| conv/tonumber | 13.726 | 25.160 | -45.4% | 1.4% | 0.3% | 450001500000 |
| conv/tostring | 11.381 | 22.372 | -49.1% | 0.5% | 0.2% | 1688895 |
| conv/tostring_kinds | 8.806 | 14.244 | -38.2% | 0.5% | 0.3% | 2012223 |
| coroutine/resume | 18.208 | 18.407 | -1.1% | 4.5% | 4.2% | 80000200000 |
| coroutine/wrap | 18.176 | 18.417 | -1.3% | 1.3% | 3.1% | 320000400000 |
| ffi/alloc | 19.634 | 19.631 | +0.0% | 0.1% | 0.1% | 2400024000000 |
| ffi/cast | 16.768 | 16.764 | +0.0% | 0.4% | 0.1% | 2000980000000 |
| ffi/copy | 16.121 | 16.212 | -0.6% | 0.8% | 0.5% | 386562440 |
| ffi/copy_big | 15.449 | 15.593 | -0.9% | 1.0% | 0.6% | 49330201 |
| ffi/copy_str | 5.743 | 16.370 | -64.9% | 0.3% | 0.1% | 461363675 |
| ffi/fill | 12.829 | 16.478 | -22.1% | 0.1% | 0.1% | 571492261 |
| ffi/fill_big | 15.178 | 15.543 | -2.3% | 0.1% | 1.0% | 50799146 |
| ffi/memcpy | 18.175 | 17.901 | +1.5% | 0.1% | 0.2% | 120 |
| ffi/string | 9.838 | 13.728 | -28.3% | 0.0% | 1.2% | 335750000 |
| ffi/struct_sum | 15.772 | 15.784 | -0.1% | 0.2% | 0.3% | 1200000000000 |
| ffi/typeof | 19.636 | 19.634 | +0.0% | 0.2% | 0.1% | 54000000 |
| ffi/xof | 19.636 | 19.629 | +0.0% | 0.1% | 0.0% | 192000000 |
| fmt/char | 17.851 | 19.977 | -10.6% | 0.1% | 2.1% | 133997300 |
| fmt/int | 13.605 | 20.852 | -34.8% | 0.4% | 0.4% | 4215240 |
| fmt/str | 17.148 | 18.843 | -9.0% | 0.7% | 0.3% | 18125000 |
| io/flush | 35.397 | 35.418 | -0.1% | 0.2% | 0.3% | 7200000 |
| io/write | 38.514 | 38.508 | +0.0% | 0.4% | 0.3% | 28800000 |
| iter/ipairs | 20.543 | 20.543 | +0.0% | 0.2% | 0.2% | 12500012500000 |
| iter/next | 16.568 | 16.366 | +1.2% | 0.6% | 0.5% | 64000800000 |
| iter/pairs | 17.565 | 17.582 | -0.1% | 0.3% | 0.2% | 400002000000 |
| math/clamp | 12.191 | 24.541 | -50.3% | 0.7% | 0.1% | 604800000 |
| math/ldexp | 7.078 | 19.640 | -64.0% | 0.3% | 0.2% | 920700000 |
| math/pow | 16.500 | 16.814 | -1.9% | 0.6% | 0.2% | 104857500000 |
| math/random | 15.829 | 15.743 | +0.5% | 0.6% | 0.6% | 2001687077 |
| math/round | 26.452 | 26.450 | +0.0% | 0.1% | 0.1% | 96000008000000 |
| math/sqrt | 29.652 | 29.651 | +0.0% | 0.1% | 0.1% | 5329332000 |
| numeric/bit_mix | 20.461 | 20.446 | +0.1% | 0.1% | 0.0% | 377065184 |
| numeric/float_mix | 19.085 | 19.088 | -0.0% | 0.1% | 0.1% | 125000011250000 |
| numeric/int_sum | 17.447 | 17.456 | -0.1% | 0.2% | 0.2% | 400000020000000 |
| oop/arith | 13.763 | 13.760 | +0.0% | 0.3% | 0.1% | 16800000 |
| oop/chain | 14.722 | 14.727 | -0.0% | 0.1% | 0.1% | 60000000 |
| oop/method | 15.726 | 15.717 | +0.1% | 0.3% | 0.2% | 46080028800000 |
| pattern/gmatch | 10.615 | 14.909 | -28.8% | 53.4% | 0.9% | 1200000 |
| pattern/gsub | 9.220 | 15.416 | -40.2% | 24.5% | 1.2% | 1011850 |
| pattern/match | 5.745 | 15.082 | -61.9% | 7.3% | 0.9% | 432700 |
| raw/access | 17.564 | 17.603 | -0.2% | 0.6% | 0.5% | 156000000 |
| raw/equal | 15.979 | 15.998 | -0.1% | 0.2% | 0.5% | 1500000 |
| refl/debug_getmetatable | 21.431 | 21.466 | -0.2% | 1.0% | 1.0% | 21000000 |
| refl/getfenv | 32.886 | 32.892 | -0.0% | 0.0% | 0.1% | 10000110000000 |
| refl/getmetatable | 24.611 | 22.736 | +8.2% | 9.5% | 13.5% | 70000000 |
| refl/setmetatable | 19.634 | 19.633 | +0.0% | 0.1% | 0.1% | 72000042000000 |
| refl/type | 31.210 | 31.877 | -2.1% | 0.3% | 0.3% | 12000000 |
| strfast/byte | 24.659 | 25.416 | -3.0% | 0.2% | 0.0% | 2970000000 |
| strfast/byte_neg | 23.039 | 23.793 | -3.2% | 0.2% | 0.1% | 2376000000 |
| strfast/bytes | 19.984 | 20.742 | -3.7% | 0.4% | 0.3% | 2375992872 |
| strfast/char | 20.254 | 22.146 | -8.5% | 0.6% | 0.4% | 253499944 |
| strfast/rep | 1.035 | 27.072 | -96.2% | 1.5% | 0.6% | 20400000 |
| strfast/rep_sep | 0.663 | 14.663 | -95.5% | 7.5% | 0.2% | 12250000 |
| strfast/sub | 18.634 | 28.012 | -33.5% | 0.8% | 2.0% | 311999980 |
| string/concat | 15.064 | 19.380 | -22.3% | 1.2% | 0.6% | 4735200 |
| string/find | 14.855 | 15.396 | -3.5% | 0.4% | 3.4% | 12000000 |
| string/format | 10.790 | 20.381 | -47.1% | 1.1% | 0.3% | 3866680 |
| strops/lower | 20.329 | 22.077 | -7.9% | 0.3% | 0.2% | 275400000 |
| strops/reverse | 19.561 | 21.131 | -7.4% | 1.3% | 1.1% | 232800000 |
| strops/upper | 20.281 | 22.105 | -8.3% | 2.0% | 0.2% | 198600000 |
| table/alloc_sum | 32.722 | 32.722 | +0.0% | 0.0% | 0.0% | 2000040000000 |
| table/array_sum | 24.730 | 24.770 | -0.2% | 0.4% | 0.1% | 200010000000 |
| table/concat_bounds | 9.711 | 28.353 | -65.7% | 1.0% | 0.4% | 8710800 |
| table/concat_num | 9.553 | 34.494 | -72.3% | 0.9% | 0.3% | 8933580 |
| table/concat_sepnum | 9.365 | 28.356 | -67.0% | 1.1% | 0.3% | 8711440 |
| table/hash_sum | 32.117 | 32.893 | -2.4% | 0.8% | 1.2% | 800400000 |
| table/insert_remove | 5.843 | 24.511 | -76.2% | 2.1% | 0.8% | 360018000200000 |
| table/new | 16.361 | 16.358 | +0.0% | 0.1% | 0.2% | 200000010000000 |
| table/new_var | 0.508 | 20.054 | -97.5% | 1.4% | 0.7% | 180000300000 |
| table/reuse | 21.087 | 21.071 | +0.1% | 0.1% | 0.2% | 14403600000 |
| unpack/spread | 19.650 | 19.644 | +0.0% | 0.1% | 0.1% | 1500057000000 |
| unpack/window | 20.613 | 20.613 | +0.0% | 0.1% | 0.2% | 2941096200000 |

## Phase 75: lean fixed-string `string.find()` leaf and inline argument fast paths (2026-12-17)

`string.find()` entered `str_find_aux()` on every call. That function carries
the full pattern matcher state, so even a pure plain/fixed search paid six
callee-saved pushes and a 0x2a8 stack frame before the fixed `lj_str_find()`
call; it also went through `lj_lib_checkstr()`/`lj_lib_optint()` for every
common string/string/index argument shape.

The new `LJ_NOINLINE str_find_fixed(L, s, p)` leaf accepts already-validated
string arguments and an absent/nil/number start, performs the same
negative/zero/clamped index normalization and `LJ_52` past-end handling, and
calls `lj_str_find()` with three saved registers and no stack frame. It falls
back to `str_find_aux(L, 1)` for any unusual argument shape so number-to-string
coercion, numeric-string starts, defaults and errors remain unchanged.
`str_find_aux()` keeps a shared inline fast path for two string arguments and
an absent/nil/number start (using the full library helpers for everything
else), which trims entry work for pattern searches and `string.match()` too.
`LJLIB_CF(string_find)` is now a zero-prologue tail dispatcher: explicit truthy
`plain` with two string arguments goes straight to `str_find_fixed()`;
otherwise a cached `STR_PATTERN_KNOWN`/non-`STR_PATTERN_YES` literal with two
string arguments also goes to the leaf; everything else tail-calls
`str_find_aux()`. Unknown patterns fall back once and let phase 74's cached
classification mark them for later calls. `string.match()` is unchanged and
still enters `str_find_aux(L, 0)`.

An earlier split that added a separate noinline pattern frame/setup helper was
rejected: the wrapper plus helper duplicate prologues cost about 5-6% on
pattern probes. Keeping argument parsing inline in `str_find_aux()` and
tail-dispatching only fixed searches avoids that cost. Binary `.text` grows
704 bytes (628799 -> 629503); `lj_cf_string_find` has no prologue and jumps
directly to the leaf or `str_find_aux()`, while `str_find_fixed` has three
pushes and no `sub %rsp` frame. `str_find_aux()` itself keeps its pattern
frame, but its inline argument path makes the call faster than baseline.

### Targeted A/B (clean HEAD `cc75b69` vs candidate)

Baseline is clean HEAD (`cc75b69`) at `/tmp/opencode/base76/luajit` and the
candidate at `/tmp/opencode/cand76/luajit`, both 27-byte paths with sibling
`jit/` directories. Fresh processes ran interleaved under
`setarch x86_64 -R taskset -c 2`, alternating build order, with identical
output checksums on every pair (11 pairs per workload).

| Workload | Baseline | Phase 75 | Delta | Paired median | Paired mean | Faster |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| fixed `find` probe, `jit.off` (11 pairs) | 8.901 ms | 8.127 ms | **-8.70%** | -9.05% | -9.01% | 11/11 |
| fixed `find` probe, JIT on (11 pairs) | 2.393 ms | 2.391 ms | -0.08% | -0.08% | -3.14% | 7/11 |
| pattern `find` probe, JIT on (11 pairs) | 2.304 ms | 2.153 ms | **-6.55%** | -6.55% | -5.42% | 10/11 |
| pattern `find` probe, `jit.off` (11 pairs) | 2.272 ms | 2.220 ms | -2.29% | -2.82% | -2.76% | 11/11 |
| JSON-like token scan macro, JIT on (11 pairs) | 2.738 ms | 2.501 ms | **-8.66%** | -8.85% | -8.94% | 11/11 |
| JSON-like token scan macro, `jit.off` (11 pairs) | 4.241 ms | 3.961 ms | -6.60% | -5.75% | -4.92% | 8/11 |
| `string.match` probe, JIT on (11 pairs) | 2.293 ms | 2.177 ms | -5.06% | -5.58% | -7.28% | 11/11 |

The fixed `find` probe is neutral with JIT on because `recff_string_find`
records fixed searches as a direct `IR_CALL_lj_str_find`, bypassing the C
entry point; the interpreter path takes the new leaf and drops 8.7%. Pattern
calls still run through C in traces, so both the pattern `find` probe and
`string.match()` benefit from the inline argument path, and the mixed JSON
token scan (fixed delimiters plus pattern scans) moves -8.66% median with
11/11 faster pairs. The earlier 9-pair macro run read -7.65% (9/9), consistent
with the 11-pair result. Checksums were identical on every pair.

### Full-suite A/B

Three interleaved `RUNS=5` full-suite reports per build
(`/tmp/opencode/fs_ab76/{1,2,3}_{base,cand}.md`; 27-byte equal paths). All 103
checksums match in all six reports and the per-file `-jv` trace/abort tables
are identical (304 traces, 0 aborts per report for both). Per-round geometric
means are -0.193%, -0.347% and -0.152%; the median-of-three per-row geometric
mean is **-0.185%** (totals of medians 2271.522 -> 2268.299 ms, -0.142%;
median absolute delta 0.098%, 97/103 within ±1%, 98/103 within ±2%, 55/103
rows faster). The largest negative medians are `strfast/rep_sep` -4.88%,
`pattern/match` -4.54%, `strfast/sub` -4.16%, `algorithms/sieve` -2.70%,
`refl/getmetatable` -2.10%, `iter/pairs` -1.24%, `closure/iterator` -0.86%,
`fmt/str` -0.63%, `refl/debug_getmetatable` -0.60%,
`table/insert_remove` -0.55%, `algorithms/comparator_sort` -0.41%,
`pattern/gmatch` -0.40% and `string/find` -0.29%. The largest positive medians
are `oop/arith` +0.85%, `buffer/codec` +0.84%, `refl/type` +0.74%,
`string/format` +0.69%, `math/round` +0.60%, `ffi/string` +0.51%,
`coroutine/resume` +0.44%, `conv/tostring_kinds` +0.41%,
`buffer/putf` +0.40%, `coroutine/wrap` +0.36% and `unpack/spread` +0.30%;
`pattern/gsub` is +0.08% in the suite and the targeted pattern probes are
consistently faster, so the suite reads as a small broad win plus layout noise.

### Deterministic checks and regression test

* New `test/regression/tests/test_str_find_fastpath.lua` (80 assertions)
  covers plain fixed finds including pattern-special bytes with `plain=true`,
  cached literal finds, negative/zero/past-end/float/numeric-string/nil start
  indices, pattern finds and captures, malformed patterns, numeric argument
  coercion, invalid argument errors and JIT/interpreter parity; the regression
  suite is now 84 files.
* A 20,924-case deterministic differential fuzz of `string.find` and
  `string.match` argument shapes, strings, patterns, starts and plain flags
  produced the same result digest (`3799725112`) on baseline and candidate.
* All six full-suite reports have identical per-file `-jv` trace/abort tables
  (304 traces, 0 aborts each). Direct `-jv` on
  `/tmp/opencode/dump_probe75.lua` produces identical 3-line trace output.
  Normalized `-jdump=i` (addresses, hash-slot offsets and timings masked)
  produces 62 identical lines on both builds; the probe prints checksum `4500`
  on both.
* `./check.sh` exits 0: 84 regression files, unit suite, external corpus
  504/508 with 4 known failures.

## Upstream comparison, phase 75 refresh (2026-12-17)

Phase-75 refresh of the tree after adding the lean fixed-string `string.find()`
leaf and inline argument fast paths. Pristine upstream `b82d612` (the vendored
commit) was built with plain `make`; both builds were installed with their own
`jit/` directories at equal-length 27-byte paths (`/tmp/opencode/cu_p76/luajit`
and `/tmp/opencode/up_p76/luajit`). `bench/run_bench.sh` (`RUNS=5`, all 24
files, 103 benchmarks) ran five interleaved rounds per build under
`setarch x86_64 -R taskset -c 2`, alternating the build order each round; each
cell is the median of that build's five report medians at 3-decimal
resolution, and `spread` is the build's own max-min over the five medians as a
percentage of its median.

### Result

- All **103 benchmarks produced the same checksum** on both builds in all 10 reports.
- Geometric mean of ours/upstream: **0.7486 (-25.14%)**.
- Median |delta|: **2.222%**; 47/103 within ±1%, 51/103 within ±2%.
- Total of the 103 medians: 2269.995 ms vs upstream 2741.205 ms (-17.19%).
- The `-jv` trace counts are identical for all 24 benchmark files except
  `strfast.lua` (ours 14 vs upstream 13 in all five rounds). Neither build
  recorded an abort in any of our rounds; upstream recorded one `buffer.lua`
  recording abort in round 1 (`error thrown or hook called during recording`).
  Over five rounds ours records 1520 traces vs upstream 1515.

This refresh reads 0.7486 (-25.14%) versus the phase-74 refresh's 0.7501
(-24.99%), within the host/layout drift between refreshes; the same-runner A/B
of phase 75 against clean HEAD read -0.193%, -0.347% and -0.152% per-round
geomean. The large cumulative gaps remain `table/new_var` -97.0%,
`strfast/rep` -96.9%, `strfast/rep_sep` -96.7%, `table/insert_remove` -79.5%,
`math/ldexp` -76.8%, `table/concat_num` -74.7%, `table/concat_sepnum` -68.0%,
`table/concat_bounds` -67.1%, `pattern/match` -58.1%,
`algorithms/comparator_sort` -57.5%, `cdata/divmod` -49.9%,
`ffi/copy_str` -48.4%, `conv/tostring` -48.3%, `bit/hex` -45.9%,
`string/format` -45.5%, `conv/tonumber` -43.1%, `bit64/tohex` -42.6%,
`pattern/gsub` -42.4% and `ffi/string` -41.0%. The largest positive rows are
`ffi/copy_big` +4.8% (19.704 vs 18.796 ms, 0.2%/0.3% spreads), the layout
canary `ffi/memcpy` +4.8% (24.192 vs 23.094 ms, 0.3%/0.4%),
`buffer/encbuf` +4.4% (20.706 vs 19.827 ms, 0.9%/0.8%), `unpack/spread` +2.8%
(16.030 vs 15.586 ms, 1.5%/0.4%), `refl/getmetatable` +2.8% (28.091 vs 27.319
ms, 2.5%/6.4%), `algorithms/sieve` +1.1%, `oop/arith` +0.9%,
`iter/next` +0.3% (17.062 vs 17.010 ms, 0.9%/0.8%) and `buffer/ref` -0.5%.
Target string/pattern rows read `string/find` -0.1% (17.848 vs 17.859 ms,
2.1%/0.9% spreads), `pattern/match` -58.1% (7.849 vs 18.744 ms, 2.0%/0.3%),
`pattern/gmatch` -28.5% (12.770 vs 17.866 ms, 0.4%/0.9%) and `pattern/gsub`
-42.4% (10.170 vs 17.646 ms, 0.9%/1.9%). `buffer/putf` reads -16.2% (22.350 vs
26.671 ms, 0.6%/3.3%), `buffer/get` -39.1%, `buffer/set` -34.1%,
`strfast/sub` -29.3%, `fmt/int` -35.4% and `algorithms/comparator_sort`
-57.5%. The widest spreads are ours `strfast/rep_sep` 7.3%,
`algorithms/sieve` 7.2%, `strfast/sub` 4.8%, `algorithms/matmul` 3.9%,
`oop/arith` 2.6%, `buffer/set` 2.5%, `refl/getmetatable` 2.5%,
`coroutine/resume` 2.4%, `bit/shift` 2.4%, `table/concat_bounds` 2.2%,
`string/find` 2.1% and `pattern/match` 2.0%; upstream `buffer/reserve` 26.2%,
`ffi/string` 13.9%, `buffer/codec` 7.5%, `algorithms/sieve` 7.4%,
`refl/getmetatable` 6.4%, `closure/iterator` 4.5%, `algorithms/matmul` 4.1%,
`oop/arith` 3.6%, `table/insert_remove` 3.4%, `buffer/putf` 3.3%,
`buffer/get` 3.0% and `strfast/sub` 2.2%; medians are taken over the five
rounds.

| Benchmark | Ours (ms) | Upstream (ms) | Delta | Ours spread | Upstream spread | Checksum |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| algorithms/comparator_sort | 8.026 | 18.879 | -57.5% | 0.7% | 0.4% | 963484782 |
| algorithms/fib | 40.260 | 40.268 | -0.0% | 0.3% | 0.1% | 25000000 |
| algorithms/matmul | 13.028 | 13.324 | -2.2% | 3.9% | 4.1% | 5212 |
| algorithms/quicksort | 14.355 | 14.351 | +0.0% | 0.4% | 0.6% | 106426113807872 |
| algorithms/search | 19.865 | 19.881 | -0.1% | 0.3% | 0.3% | 59994 |
| algorithms/sieve | 43.501 | 43.012 | +1.1% | 7.2% | 7.4% | 216816 |
| bit/hex | 14.992 | 27.693 | -45.9% | 0.3% | 0.5% | 54308910816 |
| bit/mix | 31.241 | 31.269 | -0.1% | 0.2% | 0.2% | 343364547264 |
| bit/shift | 14.977 | 20.986 | -28.6% | 2.4% | 0.2% | 126242226395 |
| bit64/mix | 34.574 | 34.586 | -0.0% | 0.1% | 0.0% | 37665272586475 |
| bit64/shift | 34.567 | 34.573 | -0.0% | 0.0% | 0.2% | 225781289535667 |
| bit64/tohex | 17.187 | 29.967 | -42.6% | 1.2% | 0.3% | 31621301 |
| buffer/codec | 16.712 | 26.857 | -37.8% | 0.5% | 7.5% | 2565920000 |
| buffer/encbuf | 20.706 | 19.827 | +4.4% | 0.9% | 0.8% | 5002000000 |
| buffer/get | 18.950 | 31.096 | -39.1% | 0.5% | 3.0% | 412000000 |
| buffer/put | 19.669 | 23.774 | -17.3% | 0.5% | 0.6% | 26178776000 |
| buffer/putf | 22.350 | 26.671 | -16.2% | 0.6% | 3.3% | 3608759000 |
| buffer/ref | 31.914 | 32.070 | -0.5% | 1.0% | 0.6% | 337941120 |
| buffer/reserve | 19.707 | 25.475 | -22.6% | 0.5% | 26.2% | 7200012000000 |
| buffer/set | 18.983 | 28.800 | -34.1% | 2.5% | 1.9% | 285525000 |
| buffer/skip | 22.884 | 22.977 | -0.4% | 0.4% | 0.4% | 31992000000 |
| call/assert | 24.885 | 24.892 | -0.0% | 0.1% | 0.2% | 6480032400000 |
| call/pcall | 19.360 | 19.359 | +0.0% | 0.1% | 0.1% | 23520016800000 |
| call/tailcall | 18.938 | 18.934 | +0.0% | 0.1% | 0.1% | 8640007200000 |
| call/vararg | 24.156 | 24.181 | -0.1% | 0.3% | 0.1% | 46080144000000 |
| call/xpcall | 27.658 | 27.650 | +0.0% | 0.1% | 0.1% | 84000000 |
| cdata/arith | 26.310 | 26.363 | -0.2% | 0.2% | 0.2% | 256467208000000 |
| cdata/divmod | 17.321 | 34.595 | -49.9% | 0.2% | 0.1% | 23497125644211 |
| cdata/tonumber | 31.709 | 31.744 | -0.1% | 0.1% | 0.2% | 38388128 |
| closure/iterator | 22.030 | 21.962 | +0.3% | 1.0% | 4.5% | 17280014400000 |
| closure/upvalue | 27.684 | 27.688 | -0.0% | 0.1% | 0.1% | 24000000 |
| conv/tonumber | 16.814 | 29.531 | -43.1% | 0.3% | 0.2% | 450001500000 |
| conv/tostring | 13.569 | 26.229 | -48.3% | 0.5% | 0.4% | 1688895 |
| conv/tostring_kinds | 10.221 | 16.273 | -37.2% | 0.4% | 0.2% | 2012223 |
| coroutine/resume | 19.769 | 21.017 | -5.9% | 2.4% | 0.7% | 80000200000 |
| coroutine/wrap | 22.976 | 23.240 | -1.1% | 1.2% | 0.8% | 320000400000 |
| ffi/alloc | 27.656 | 27.673 | -0.1% | 0.1% | 0.1% | 2400024000000 |
| ffi/cast | 23.495 | 23.490 | +0.0% | 0.2% | 0.1% | 2000980000000 |
| ffi/copy | 13.931 | 13.912 | +0.1% | 0.3% | 0.3% | 386562440 |
| ffi/copy_big | 19.704 | 18.796 | +4.8% | 0.2% | 0.3% | 49330201 |
| ffi/copy_str | 6.687 | 12.970 | -48.4% | 1.2% | 0.2% | 461363675 |
| ffi/fill | 15.060 | 18.758 | -19.7% | 0.3% | 0.2% | 571492261 |
| ffi/fill_big | 10.708 | 10.990 | -2.6% | 0.6% | 0.9% | 50799146 |
| ffi/memcpy | 24.192 | 23.094 | +4.8% | 0.3% | 0.4% | 120 |
| ffi/string | 9.955 | 16.870 | -41.0% | 0.6% | 13.9% | 335750000 |
| ffi/struct_sum | 20.538 | 20.539 | -0.0% | 0.4% | 0.3% | 1200000000000 |
| ffi/typeof | 27.654 | 27.659 | -0.0% | 0.1% | 0.1% | 54000000 |
| ffi/xof | 27.659 | 27.662 | -0.0% | 0.0% | 0.1% | 192000000 |
| fmt/char | 21.651 | 24.088 | -10.1% | 0.6% | 1.9% | 133997300 |
| fmt/int | 16.225 | 25.115 | -35.4% | 0.3% | 0.5% | 4215240 |
| fmt/str | 17.925 | 19.271 | -7.0% | 0.8% | 0.7% | 18125000 |
| io/flush | 37.706 | 37.741 | -0.1% | 0.3% | 0.5% | 7200000 |
| io/write | 38.092 | 38.114 | -0.1% | 0.6% | 0.3% | 28800000 |
| iter/ipairs | 28.925 | 28.936 | -0.0% | 0.1% | 0.2% | 12500012500000 |
| iter/next | 17.062 | 17.010 | +0.3% | 0.9% | 0.8% | 64000800000 |
| iter/pairs | 18.146 | 18.322 | -1.0% | 0.2% | 1.8% | 400002000000 |
| math/clamp | 16.535 | 22.505 | -26.5% | 0.7% | 0.3% | 604800000 |
| math/ldexp | 10.616 | 45.751 | -76.8% | 0.6% | 0.2% | 920700000 |
| math/pow | 23.979 | 24.428 | -1.8% | 0.2% | 0.3% | 104857500000 |
| math/random | 14.390 | 14.414 | -0.2% | 0.1% | 0.2% | 2001687077 |
| math/round | 41.440 | 41.503 | -0.2% | 0.4% | 1.9% | 96000008000000 |
| math/sqrt | 24.884 | 24.896 | -0.0% | 0.1% | 1.6% | 5329332000 |
| numeric/bit_mix | 21.611 | 21.610 | +0.0% | 0.2% | 0.1% | 377065184 |
| numeric/float_mix | 26.646 | 26.644 | +0.0% | 0.2% | 0.1% | 125000011250000 |
| numeric/int_sum | 23.053 | 23.060 | -0.0% | 0.1% | 0.2% | 400000020000000 |
| oop/arith | 23.385 | 23.169 | +0.9% | 2.6% | 3.6% | 16800000 |
| oop/chain | 20.741 | 20.754 | -0.1% | 0.1% | 0.1% | 60000000 |
| oop/method | 22.201 | 22.202 | -0.0% | 0.1% | 0.2% | 46080028800000 |
| pattern/gmatch | 12.770 | 17.866 | -28.5% | 0.4% | 0.9% | 1200000 |
| pattern/gsub | 10.170 | 17.646 | -42.4% | 0.9% | 1.9% | 1011850 |
| pattern/match | 7.849 | 18.744 | -58.1% | 2.0% | 0.3% | 432700 |
| raw/access | 29.370 | 29.393 | -0.1% | 0.2% | 0.1% | 156000000 |
| raw/equal | 21.890 | 22.137 | -1.1% | 0.3% | 0.5% | 1500000 |
| refl/debug_getmetatable | 24.587 | 24.588 | -0.0% | 1.1% | 1.1% | 21000000 |
| refl/getfenv | 48.406 | 48.402 | +0.0% | 0.2% | 0.1% | 10000110000000 |
| refl/getmetatable | 28.091 | 27.319 | +2.8% | 2.5% | 6.4% | 70000000 |
| refl/setmetatable | 27.649 | 27.656 | -0.0% | 0.0% | 0.1% | 72000042000000 |
| refl/type | 35.411 | 38.146 | -7.2% | 0.3% | 0.2% | 12000000 |
| strfast/byte | 34.765 | 36.186 | -3.9% | 0.2% | 0.1% | 2970000000 |
| strfast/byte_neg | 34.716 | 36.168 | -4.0% | 0.4% | 0.7% | 2376000000 |
| strfast/bytes | 27.853 | 29.273 | -4.9% | 0.1% | 0.1% | 2375992872 |
| strfast/char | 22.512 | 29.001 | -22.4% | 0.2% | 1.3% | 253499944 |
| strfast/rep | 1.382 | 44.487 | -96.9% | 0.5% | 0.8% | 20400000 |
| strfast/rep_sep | 0.797 | 24.213 | -96.7% | 7.3% | 1.3% | 12250000 |
| strfast/sub | 25.936 | 36.707 | -29.3% | 4.8% | 2.2% | 311999980 |
| string/concat | 17.685 | 22.416 | -21.1% | 0.4% | 0.7% | 4735200 |
| string/find | 17.848 | 17.859 | -0.1% | 2.1% | 0.9% | 12000000 |
| string/format | 13.158 | 24.140 | -45.5% | 0.8% | 0.9% | 3866680 |
| strops/lower | 24.473 | 26.459 | -7.5% | 0.1% | 0.4% | 275400000 |
| strops/reverse | 22.991 | 24.788 | -7.2% | 0.9% | 0.2% | 232800000 |
| strops/upper | 24.376 | 26.137 | -6.7% | 0.5% | 1.3% | 198600000 |
| table/alloc_sum | 46.102 | 46.114 | -0.0% | 0.1% | 0.1% | 2000040000000 |
| table/array_sum | 34.285 | 34.252 | +0.1% | 0.3% | 0.1% | 200010000000 |
| table/concat_bounds | 11.241 | 34.158 | -67.1% | 2.2% | 0.5% | 8710800 |
| table/concat_num | 10.722 | 42.386 | -74.7% | 0.6% | 0.3% | 8933580 |
| table/concat_sepnum | 10.935 | 34.130 | -68.0% | 1.6% | 0.6% | 8711440 |
| table/hash_sum | 38.796 | 42.001 | -7.6% | 0.4% | 2.0% | 800400000 |
| table/insert_remove | 6.539 | 31.924 | -79.5% | 0.8% | 3.4% | 360018000200000 |
| table/new | 23.059 | 23.049 | +0.0% | 0.1% | 0.1% | 200000010000000 |
| table/new_var | 0.694 | 23.286 | -97.0% | 0.1% | 1.5% | 180000300000 |
| table/reuse | 33.570 | 33.612 | -0.1% | 0.2% | 0.3% | 14403600000 |
| unpack/spread | 16.030 | 15.586 | +2.8% | 1.5% | 0.4% | 1500057000000 |
| unpack/window | 29.037 | 29.036 | +0.0% | 0.1% | 0.1% | 2941096200000 |

## Phase 76: literal-run matcher loop and long-run `gsub()` fast path (2026-12-17)

HEAD already carried the `match()` literal-run consumer from WIP `cc75b69`
(78-assertion `test_pattern_literal_run.lua`). This iteration completes the
literal-run queue item by adding a long-run `gsub()` path with the same
`str_lit_bits` semantics and records both the existing matcher loop and the
new gsub leaf.

`pattern_lit_run()` scans a leading run of unquantified plain literal items
using the same 256-byte table as `match()` (stopping before specials, NUL and
a quantifier attached to the preceding literal). `pattern_lit_match()` bounds
checks the run against `ms->src_end` and compares it with one `memcmp()` per
candidate. `str_gsub_lit()` uses `pattern_find_start()` for non-anchored scans,
skips directly to the first literal byte, checks the whole run once and only
delegates the remaining suffix to `match()`; `add_value_lit()`/`add_s_lit()`/
`add_capture_lit()` are cold copies of the replacement helpers.

The `LJLIB_CF(string_gsub)` wrapper only enters `string_gsub_lit_entry()` when
both arguments are strings, the source is at least `LJ_LIT_SRC_MIN` (128)
bytes, the pattern is not anchored, its leading run is longer than
`LJ_LIT_RUN_MIN` (8), and the source is more than eight times the run length
so the setup is amortized. Everything else calls `string_gsub_core()`, the
original gsub body kept `LJ_NOINLINE`; keeping the cold helpers separate
preserves the compiler's inlining for the common short-pattern path. The
helpers are marked `LJ_STRING_COLD` (`.text.unlikely`). In `lib_string.o`,
`match.part.0` is unchanged at 0xaef bytes and the same address in both
objects, and the core gsub body is the same 0x98e bytes as baseline
`lj_cf_string_gsub`; `.text` grows 2,628 bytes (19,965 -> 22,593).

### Targeted A/B (clean HEAD `f9bce83` vs candidate)

Baseline is HEAD (`f9bce83`) at `/tmp/opencode/base77/luajit` and the
candidate at `/tmp/opencode/cand77/luajit`, both 27-byte paths with sibling
`jit/` directories. Fresh processes ran interleaved under
`setarch x86_64 -R taskset -c 2`, alternating build order, with identical
output checksums on every pair (11 pairs per workload).

| Workload | Baseline | Phase 76 | Delta | Paired median | Paired mean | Faster |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| long literal `gsub` probe, JIT on (11 pairs) | 9.496 ms | 3.120 ms | **-67.14%** | -67.25% | -67.35% | 11/11 |
| long literal `gsub` captures + `%0` probe (11 pairs) | 7.197 ms | 6.527 ms | **-9.31%** | -9.37% | -9.81% | 11/11 |
| short literal `gsub` control `ab` (11 pairs) | 13.584 ms | 13.703 ms | +0.88% | +0.87% | +0.83% | 0/11 |
| short literal `gsub` control `abx` (11 pairs) | 10.044 ms | 10.073 ms | +0.29% | +0.30% | -0.87% | 3/11 |
| short literal `gsub` control `abxy` (11 pairs) | 15.474 ms | 15.180 ms | -1.90% | -2.01% | -3.56% | 9/11 |
| short literal `gsub` control `abc` (11 pairs) | 14.149 ms | 13.831 ms | -2.25% | -3.97% | -3.81% | 10/11 |
| short literal `gsub` control `axc` (11 pairs) | 13.528 ms | 13.495 ms | -0.24% | -1.64% | -1.60% | 9/11 |
| short pattern `gmatch` probe (11 pairs) | 5.580 ms | 5.607 ms | +0.48% | -0.41% | +0.10% | 6/11 |
| long literal match/find probes: anchor `match`, plain `match`, plain `find`, literal `match` (11 pairs) | 0.646 / 0.721 / 0.728 / 0.496 ms | 0.630 / 0.688 / 0.714 / 0.488 ms | -2.48% / -4.58% / -1.92% / -1.61% | -3.57% / -3.37% / -2.06% / -0.60% | -2.16% / -3.54% / -1.32% / +0.02% | 9/11, 10/11, 8/11, 6/11 |

The long literal source (22,400 bytes, 50-byte run, 400 matches per call)
drops 67% with 11/11 faster pairs; the capture/`%0` replacement probe also
drops 9.3% with 11/11. Short-pattern controls span +0.88% to -2.25%, with the
small `ab` wrapper overhead (0/11) inside the same layout band as the other
controls; the short `gmatch` control is neutral (paired median -0.41%). The
match/find probe patterns exercise the existing literal loop; `match.part.0`
assembly is unchanged, so those small layout shifts are not attributed to the
gsub leaf. Probe checksums were identical on every pair.

### Full-suite A/B

Five interleaved `RUNS=5` full-suite reports per build
(`/tmp/opencode/fs_ab77/{1..5}_{base,cand}.md`; 27-byte equal paths). All 103
checksums match in all 10 reports and the per-file `-jv` trace/abort tables
are identical (304 traces, 0 aborts per report for both). Per-round geometric
means are +3.615%, -0.314%, +0.134%, -0.131% and -0.160%; the median-of-five
per-row geometric mean is **-0.103%** (totals of medians 1263.300 -> 1262.770
ms, -0.042%; median absolute delta 0.170%, 93/103 within ±1%, 98/103 within
±2%, 48/103 rows faster). The suite's pattern workloads have no leading
literal runs longer than eight bytes in sources of at least 128 bytes, so a
neutral suite is expected while the focused long-run probes improve. Round 1
is a +3.615% outlier; rounds 2-5 read -0.314%, +0.134%, -0.131% and -0.160%.
The largest negative medians are `coroutine/resume` -9.68%,
`refl/getmetatable` -4.41%, `buffer/codec` -1.42%, `pattern/match` -1.21%,
`conv/tostring` -1.06%, `bit/hex` -1.00%, `fmt/int` -0.96%, `bit64/tohex`
-0.95%, `conv/tonumber` -0.78% and `table/concat_num` -0.75%. The largest
positive medians are layout-sensitive `io/write` +4.23%, `algorithms/sieve`
+2.32%, `buffer/encbuf` +2.23%, `strfast/rep` +1.53%, `fmt/char` +0.94%,
`math/ldexp` +0.93%, `io/flush` +0.92%, `strfast/sub` +0.91% and
`table/concat_bounds` +0.90%. Pattern suite rows read `pattern/gsub` -0.58%,
`pattern/match` -1.21% and `pattern/gmatch` +0.35%.

### Deterministic checks and regression test

* New `test/regression/tests/test_pattern_literal_long.lua` (46 assertions)
  covers long literal `find`/`match`/`gmatch`/`gsub` with plain and captured
  suffixes, every replacement kind (string, number, function, table, `%0`,
  `%%%0`, `%1`), max substitutions, anchored patterns, quantifiers, high-bit
  bytes, short sources and exact long-source length thresholds; it passes on
  both baseline and candidate. The existing 78-assertion
  `test_pattern_literal_run.lua` also passes; the regression suite is now 86
  files.
* `./check.sh` exits 0: 86 regression files, unit suite, external corpus
  504/508 with 4 known failures.
* A new long-source differential fuzz (`/tmp/opencode/pat_diff_long.lua`)
  compares 54,650 cases (2,381,650 bytes of output) across 7 literals, 26
  suffixes, 10 subjects >= 128 bytes, anchored/unanchored forms, find/match/
  gmatch, all gsub replacement types, max substitutions and malformed
  patterns; baseline and candidate output files are byte-identical. The
  earlier 18,544-case short-source fuzz is also byte-identical (73,194 cases
  total).
* Direct `-jv /tmp/opencode/dump_probe76.lua` produces the same 3-line trace
  list (2 traces, 0 aborts) and checksum `12000` on both builds. Normalized
  `-jdump=i` output (addresses and hash-slot offsets masked) is identical over
  36 lines on both builds.

## Upstream comparison, phase 76 refresh (2026-12-17)

Phase-76 refresh of the tree after the literal-run pattern work. Pristine
upstream `b82d612` (the vendored commit) was built with plain `make`; both
builds were installed with their own `jit/` directories at equal-length
27-byte paths (`/tmp/opencode/ours76/luajit` and `/tmp/opencode/upst76/luajit`).
`bench/run_bench.sh` (`RUNS=5`, all 24 files, 103 benchmarks) ran five
interleaved rounds per build under `setarch x86_64 -R taskset -c 2`,
alternating the build order each round; each cell is the median of that
build's five report medians at 3-decimal resolution, and `spread` is the
build's own max-min over the five medians as a percentage of its median.

### Result

- All **103 benchmarks produced the same checksum** on both builds in all 10 reports.
- Geometric mean of ours/upstream: **0.7444 (-25.56%)**.
- Median |delta|: **0.595%**; 54/103 within ±1%, 58/103 within ±2%.
- Total of the 103 medians: 1261.878 ms vs upstream 1545.170 ms (-18.33%).
- The `-jv` trace counts are identical for all 24 benchmark files except
  `strfast.lua` (ours 14 vs upstream 13 in all five rounds). Our build
  recorded no abort in any of the 10 reports; upstream recorded one
  `buffer.lua` recording abort in rounds 3 and 5 (`error thrown or hook called
  during recording`, at `buffer.lua:107` and `:108`). Over five rounds ours
  records 1520 traces vs upstream 1515.

This refresh reads 0.7444 (-25.56%) versus the phase-75 refresh's 0.7486
(-25.14%), within host/layout drift between refreshes; the same-runner A/B of
phase 76 against clean HEAD (`f9bce83`) reads -0.103% median-of-five
geometric mean (-0.042% totals, 93/103 within ±1%), while the focused long
literal gsub probe is -67.14% and the long capture/`%0` probe is -9.31%.
The large cumulative gaps remain `table/new_var` -97.4%, `strfast/rep` -96.5%,
`strfast/rep_sep` -95.4%, `table/insert_remove` -80.7%, `table/concat_num`
-73.2%, `table/concat_sepnum` -69.1%, `table/concat_bounds` -67.8%,
`ffi/copy_str` -67.3%, `math/ldexp` -67.1%, `pattern/match` -59.1%,
`algorithms/comparator_sort` -58.8%, `bit/shift` -58.5%, `conv/tostring`
-50.7%, `cdata/divmod` -49.6%, `string/format` -48.7%, `math/clamp` -48.3%,
`bit/hex` -47.2%, `bit64/tohex` -46.2%, `conv/tonumber` -45.9%,
`pattern/gsub` -44.7% and `buffer/codec` -40.7%. The largest positive rows are
`buffer/encbuf` +5.4% (15.252 vs 14.475 ms, 3.3%/2.8% spreads), `iter/next`
+1.2% (12.802 vs 12.651 ms, 1.1%/1.4%), `algorithms/sieve` +1.2% (20.071 vs
19.836 ms, 6.4%/1.7%), `ffi/copy_big` +1.1% (7.763 vs 7.682 ms, 0.8%/0.7%),
`call/tailcall` +0.7%, `io/write` +0.6%, the layout canary `ffi/memcpy` +0.6%
(9.920 vs 9.865 ms, 0.7%/0.7%), `buffer/ref` +0.5%, `iter/pairs` +0.4%,
`refl/debug_getmetatable` +0.4%, `bit/mix` +0.4%, `algorithms/fib` +0.3%,
`refl/getfenv` +0.3% and `table/reuse` +0.2%. Target string/pattern rows read
`string/find` -0.5% (10.095 vs 10.148 ms, 0.8%/2.0% spreads),
`pattern/match` -59.1% (4.889 vs 11.958 ms, 3.3%/1.8%), `pattern/gmatch`
-33.1% (7.195 vs 10.761 ms, 1.8%/3.5%) and `pattern/gsub` -44.7% (6.044 vs
10.922 ms, 2.5%/1.1%). `buffer/putf` reads -15.3% (12.425 vs 14.675 ms,
3.3%/2.1%), `buffer/get` -20.1%, `buffer/set` -40.5%, `strfast/sub` -33.4%,
`fmt/int` -35.2% and `algorithms/comparator_sort` -58.8%; `buffer/put` is
-0.2% (15.004 vs 15.037 ms, 0.8%/0.9%) in this refresh. The widest spreads
are ours `table/concat_bounds` 9.0%, `raw/access` 7.5%, `table/concat_num`
7.4%, `io/write` 6.8%, `raw/equal` 6.4%, `algorithms/sieve` 6.4%,
`refl/getmetatable` 5.8%, `buffer/set` 4.7%, `iter/pairs` 3.8%,
`strfast/rep` 3.6%, `algorithms/matmul` 3.3% and `buffer/encbuf` 3.3%;
upstream `ffi/string` 19.1%, `algorithms/matmul` 6.0%,
`refl/getmetatable` 5.9%, `iter/ipairs` 5.8%, `math/ldexp` 5.1%,
`io/write` 4.1%, `buffer/get` 3.7%, `pattern/gmatch` 3.5%,
`buffer/reserve` 3.4%, `strfast/char` 3.4%, `coroutine/resume` 3.1% and
`math/random` 3.0%; medians are taken over the five rounds.

| Benchmark | Ours (ms) | Upstream (ms) | Delta | Ours spread | Upstream spread | Checksum |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| algorithms/comparator_sort | 5.021 | 12.189 | -58.8% | 1.3% | 1.1% | 963484782 |
| algorithms/fib | 16.409 | 16.355 | +0.3% | 1.2% | 0.7% | 25000000 |
| algorithms/matmul | 7.016 | 7.010 | +0.1% | 3.3% | 6.0% | 5212 |
| algorithms/quicksort | 11.980 | 11.966 | +0.1% | 0.8% | 0.3% | 106426113807872 |
| algorithms/search | 19.026 | 19.016 | +0.1% | 0.6% | 0.3% | 59994 |
| algorithms/sieve | 20.071 | 19.836 | +1.2% | 6.4% | 1.7% | 216816 |
| bit/hex | 10.025 | 19.003 | -47.2% | 0.8% | 0.9% | 54308910816 |
| bit/mix | 15.873 | 15.816 | +0.4% | 0.7% | 0.4% | 343364547264 |
| bit/shift | 7.242 | 17.463 | -58.5% | 0.3% | 0.3% | 126242226395 |
| bit64/mix | 17.767 | 17.749 | +0.1% | 0.5% | 0.1% | 37665272586475 |
| bit64/shift | 18.023 | 17.997 | +0.1% | 0.4% | 0.4% | 225781289535667 |
| bit64/tohex | 11.075 | 20.585 | -46.2% | 1.3% | 0.4% | 31621301 |
| buffer/codec | 10.111 | 17.050 | -40.7% | 1.3% | 1.0% | 2565920000 |
| buffer/encbuf | 15.252 | 14.475 | +5.4% | 3.3% | 2.8% | 5002000000 |
| buffer/get | 12.984 | 16.242 | -20.1% | 1.2% | 3.7% | 412000000 |
| buffer/put | 15.004 | 15.037 | -0.2% | 0.8% | 0.9% | 26178776000 |
| buffer/putf | 12.425 | 14.675 | -15.3% | 3.3% | 2.1% | 3608759000 |
| buffer/ref | 21.956 | 21.854 | +0.5% | 2.1% | 0.9% | 337941120 |
| buffer/reserve | 16.794 | 18.398 | -8.7% | 0.3% | 3.4% | 7200012000000 |
| buffer/set | 9.819 | 16.502 | -40.5% | 4.7% | 1.3% | 285525000 |
| buffer/skip | 17.884 | 17.917 | -0.2% | 0.5% | 0.3% | 31992000000 |
| call/assert | 13.244 | 13.250 | -0.0% | 0.2% | 0.2% | 6480032400000 |
| call/pcall | 10.262 | 10.248 | +0.1% | 0.7% | 0.3% | 23520016800000 |
| call/tailcall | 8.702 | 8.639 | +0.7% | 2.1% | 0.9% | 8640007200000 |
| call/vararg | 11.806 | 11.848 | -0.4% | 0.7% | 1.5% | 46080144000000 |
| call/xpcall | 14.576 | 14.565 | +0.1% | 0.2% | 0.4% | 84000000 |
| cdata/arith | 12.749 | 12.823 | -0.6% | 0.3% | 0.8% | 256467208000000 |
| cdata/divmod | 9.415 | 18.695 | -49.6% | 0.5% | 0.2% | 23497125644211 |
| cdata/tonumber | 17.064 | 17.081 | -0.1% | 0.1% | 0.1% | 38388128 |
| closure/iterator | 12.887 | 12.900 | -0.1% | 0.7% | 1.1% | 17280014400000 |
| closure/upvalue | 10.705 | 10.708 | -0.0% | 0.2% | 0.2% | 24000000 |
| conv/tonumber | 10.850 | 20.071 | -45.9% | 0.2% | 0.5% | 450001500000 |
| conv/tostring | 9.107 | 18.465 | -50.7% | 0.6% | 0.4% | 1688895 |
| conv/tostring_kinds | 6.395 | 10.789 | -40.7% | 0.5% | 1.7% | 2012223 |
| coroutine/resume | 10.685 | 12.136 | -12.0% | 2.6% | 3.1% | 80000200000 |
| coroutine/wrap | 12.353 | 12.443 | -0.7% | 2.1% | 2.1% | 320000400000 |
| ffi/alloc | 12.874 | 12.880 | -0.0% | 0.6% | 0.2% | 2400024000000 |
| ffi/cast | 12.297 | 12.304 | -0.1% | 0.3% | 0.0% | 2000980000000 |
| ffi/copy | 9.454 | 9.443 | +0.1% | 0.8% | 0.6% | 386562440 |
| ffi/copy_big | 7.763 | 7.682 | +1.1% | 0.8% | 0.7% | 49330201 |
| ffi/copy_str | 4.448 | 13.593 | -67.3% | 0.4% | 0.8% | 461363675 |
| ffi/fill | 10.374 | 12.056 | -14.0% | 0.6% | 0.4% | 571492261 |
| ffi/fill_big | 6.265 | 6.262 | +0.0% | 1.1% | 1.6% | 50799146 |
| ffi/memcpy | 9.920 | 9.865 | +0.6% | 0.7% | 0.7% | 120 |
| ffi/string | 7.379 | 8.503 | -13.2% | 0.6% | 19.1% | 335750000 |
| ffi/struct_sum | 9.340 | 9.358 | -0.2% | 0.8% | 0.4% | 1200000000000 |
| ffi/typeof | 10.664 | 10.669 | -0.0% | 0.2% | 0.1% | 54000000 |
| ffi/xof | 10.671 | 10.671 | +0.0% | 0.3% | 0.2% | 192000000 |
| fmt/char | 13.071 | 15.032 | -13.0% | 1.8% | 1.4% | 133997300 |
| fmt/int | 10.304 | 15.901 | -35.2% | 0.5% | 1.1% | 4215240 |
| fmt/str | 10.307 | 11.560 | -10.8% | 0.5% | 1.0% | 18125000 |
| io/flush | 22.876 | 22.943 | -0.3% | 1.1% | 1.4% | 7200000 |
| io/write | 24.849 | 24.702 | +0.6% | 6.8% | 4.1% | 28800000 |
| iter/ipairs | 11.274 | 11.290 | -0.1% | 0.8% | 5.8% | 12500012500000 |
| iter/next | 12.802 | 12.651 | +1.2% | 1.1% | 1.4% | 64000800000 |
| iter/pairs | 12.386 | 12.331 | +0.4% | 3.8% | 0.8% | 400002000000 |
| math/clamp | 9.692 | 18.739 | -48.3% | 0.6% | 0.8% | 604800000 |
| math/ldexp | 5.272 | 16.028 | -67.1% | 0.9% | 5.1% | 920700000 |
| math/pow | 12.053 | 12.323 | -2.2% | 0.5% | 0.7% | 104857500000 |
| math/random | 15.441 | 15.466 | -0.2% | 0.1% | 3.0% | 2001687077 |
| math/round | 18.808 | 18.836 | -0.1% | 0.2% | 1.7% | 96000008000000 |
| math/sqrt | 20.939 | 20.964 | -0.1% | 0.3% | 0.7% | 5329332000 |
| numeric/bit_mix | 16.661 | 16.669 | -0.0% | 0.1% | 2.3% | 377065184 |
| numeric/float_mix | 10.049 | 10.048 | +0.0% | 0.3% | 0.2% | 125000011250000 |
| numeric/int_sum | 12.552 | 12.559 | -0.1% | 0.3% | 0.8% | 400000020000000 |
| oop/arith | 14.938 | 14.964 | -0.2% | 0.1% | 0.3% | 16800000 |
| oop/chain | 7.999 | 8.005 | -0.1% | 0.3% | 0.8% | 60000000 |
| oop/method | 10.160 | 10.155 | +0.0% | 1.1% | 0.3% | 46080028800000 |
| pattern/gmatch | 7.195 | 10.761 | -33.1% | 1.8% | 3.5% | 1200000 |
| pattern/gsub | 6.044 | 10.922 | -44.7% | 2.5% | 1.1% | 1011850 |
| pattern/match | 4.889 | 11.958 | -59.1% | 3.3% | 1.8% | 432700 |
| raw/access | 11.286 | 11.310 | -0.2% | 7.5% | 1.0% | 156000000 |
| raw/equal | 11.244 | 11.257 | -0.1% | 6.4% | 1.2% | 1500000 |
| refl/debug_getmetatable | 14.130 | 14.077 | +0.4% | 1.0% | 0.7% | 21000000 |
| refl/getfenv | 22.506 | 22.446 | +0.3% | 0.6% | 0.8% | 10000110000000 |
| refl/getmetatable | 14.499 | 14.509 | -0.1% | 5.8% | 5.9% | 70000000 |
| refl/setmetatable | 13.562 | 13.564 | -0.0% | 1.1% | 0.9% | 72000042000000 |
| refl/type | 21.038 | 21.349 | -1.5% | 0.4% | 0.3% | 12000000 |
| strfast/byte | 18.175 | 18.800 | -3.3% | 0.2% | 0.5% | 2970000000 |
| strfast/byte_neg | 14.329 | 14.997 | -4.5% | 0.5% | 1.7% | 2376000000 |
| strfast/bytes | 14.557 | 15.226 | -4.4% | 0.5% | 0.4% | 2375992872 |
| strfast/char | 12.885 | 16.939 | -23.9% | 0.8% | 3.4% | 253499944 |
| strfast/rep | 0.726 | 20.620 | -96.5% | 3.6% | 1.6% | 20400000 |
| strfast/rep_sep | 0.514 | 11.227 | -95.4% | 0.6% | 0.2% | 12250000 |
| strfast/sub | 12.075 | 18.142 | -33.4% | 1.5% | 0.7% | 311999980 |
| string/concat | 12.078 | 14.180 | -14.8% | 1.7% | 2.2% | 4735200 |
| string/find | 10.095 | 10.148 | -0.5% | 0.8% | 2.0% | 12000000 |
| string/format | 8.144 | 15.879 | -48.7% | 2.7% | 1.5% | 3866680 |
| strops/lower | 15.250 | 17.227 | -11.5% | 0.4% | 0.6% | 275400000 |
| strops/reverse | 14.210 | 15.695 | -9.5% | 0.3% | 0.3% | 232800000 |
| strops/upper | 14.750 | 17.218 | -14.3% | 0.1% | 1.3% | 198600000 |
| table/alloc_sum | 24.281 | 24.317 | -0.1% | 0.2% | 0.6% | 2000040000000 |
| table/array_sum | 13.517 | 13.560 | -0.3% | 0.4% | 0.7% | 200010000000 |
| table/concat_bounds | 6.204 | 19.260 | -67.8% | 9.0% | 0.8% | 8710800 |
| table/concat_num | 6.474 | 24.192 | -73.2% | 7.4% | 0.4% | 8933580 |
| table/concat_sepnum | 5.965 | 19.310 | -69.1% | 0.7% | 1.0% | 8711440 |
| table/hash_sum | 24.920 | 27.594 | -9.7% | 0.8% | 1.1% | 800400000 |
| table/insert_remove | 4.393 | 22.703 | -80.7% | 0.7% | 2.8% | 360018000200000 |
| table/new | 12.017 | 12.030 | -0.1% | 1.0% | 1.2% | 200000010000000 |
| table/new_var | 0.367 | 14.380 | -97.4% | 1.4% | 2.7% | 180000300000 |
| table/reuse | 13.764 | 13.741 | +0.2% | 0.3% | 0.3% | 14403600000 |
| unpack/spread | 16.037 | 16.052 | -0.1% | 1.0% | 0.2% | 1500057000000 |
| unpack/window | 13.319 | 13.332 | -0.1% | 0.3% | 0.3% | 2941096200000 |

## Phase 77: allocator smallbin/dv split and lean large-treebin merge checks (2026-12-17)

HEAD already carried the WIP allocator work from `f9bce83`: `malloc_slow()`
keeps the smallbin/dv split path a lean leaf and owns the small-tree,
large-tree, top and segment fallbacks; `insert_large_chunk_at()` reuses an
already computed tree index; `free_large_merge_slow()` handles non-leaf
unlinks; `free_forward_large()` replaces a leaf large-tree node in place
(same bin, shared ancestor path bits, no ancestor key match) and
`test_alloc_forward_tree.lua` (17 assertions) exercises the resulting merges
and reallocations. This iteration closes the remaining large-treebin leaf
fallback cost: `free_forward_large()` now loads `tn->parent`, `tn->index` and
the leaf test before `compute_tree_index()` and drops the redundant
`*H == tn` / `*OH == tn` checks. A leaf with `parent == H` is necessarily the
unique bin root, and duplicate-list nodes have `bk != tn` so the leaf test
excludes them (hence `parent == 0` can only occur in a duplicate list, which
never reaches the interior-leaf path). The non-in-place leaf detach + reinsert
fallback moved into an out-of-line `LJ_NOINLINE free_forward_leaf()` helper so
the common in-place replacements stay small; it still calls
`insert_large_chunk_at()` with the already computed index and preserves the
`release_checks` segment-release trigger.

Rejected/layout-sensitive variants (all macro-screened against clean HEAD
`de3c04e` over 12-20 interleaved pairs): top-inline `use_top` alone moved the
macro -0.543% mean in 12 pairs but neutralized with the helper (`T_helper`
+0.148% mean, 6/16), `nhead` preload was neutral-to-negative with the helper
(`N_helper` -0.167% mean, 11/16; `N_old_helper` 14/20 vs 19/20 for
`helper_only_old`), a `free_bin_large` split regressed the smallbin/dv C
synthetic +4.8-8.7%, an incremental path-bit check looked better in a 12-pair
screen but regressed the synthetic `forward_large` qfree phase +10.28% and was
less robust on the macro (-0.545% mean, 16/20 vs -0.853% mean, 19/20 for the
retained HEAD post-walk path check), and a `treebin_tab[256]` index lookup
caused severe regressions and was reverted.

### Targeted A/B (clean HEAD `de3c04e` vs candidate)

Macro workload: `/tmp/opencode/macro/tables_bench.lua` (tables/strings
allocation mix, checksum `5371086285` identical on every pair), 20
interleaved fresh-process pairs under `setarch x86_64 -R taskset -c 1`
(alternating build order). Candidate vs clean HEAD: median 115.076 -> 114.066
ms (**-0.878%**), mean 114.885 -> 113.904 ms (-0.854%), paired median -0.881%,
paired mean -0.853%, range -1.889%..+0.515%, 19/20 pairs faster. Against the
pre-WIP phase-76 allocator (`f66c821`/`pre77`), 20 interleaved pairs read
116.754 -> 114.983 ms (**-1.517%** median; mean 116.474 -> 114.696 ms,
-1.527%; paired median -1.531%, mean -1.522%, range -6.164%..+0.137%, 17/20
faster), which is the cumulative allocator gain for phase 77.

The aligned C allocator microbenchmark (`bench_alloc4.c` compiled with
`-falign-functions=64 -falign-loops=32 -falign-jumps=32`, `forward_large`
mode, 15 interleaved pairs) moves total 86.165 -> 86.069 ms (-0.111%, paired
median -0.057%, 8/15), alloc 67.741 -> 67.728 ms (-0.019%, 9/15), free 18.422
-> 18.361 ms (-0.331%, paired -0.376%, 9/15), qfree 3.064 -> 3.034 ms
(-0.979%, 8/15) and pfree 4.116 -> 4.038 ms (**-1.895%**, paired -2.769%,
12/15); an unaligned repeat was +0.200% total (free +1.070%, 5/15), so the C
microbenchmark is layout-sensitive and the macro/full-suite results are the
decision evidence. Checksums matched on every pair.

### Full-suite A/B

Five interleaved `RUNS=5` full-suite reports per build at equal-length
30-byte paths (`/tmp/opencode/p77/ab/H/luajit` and
`/tmp/opencode/p77/ab/F/luajit`, core 1; reports in
`/tmp/opencode/p77/abres_hf/`). Candidate/base time changes per round are
+0.045%, -0.372%, -0.234%, +0.081% and -0.062% (3/5 rounds faster). The
median-of-five per-row geometric mean is **-0.160%** (candidate faster) with
totals 1607.984 -> 1604.835 ms (**-0.196%**), median absolute delta 0.080%,
97/103 within ±1%, 100/103 within ±2% and 52/103 rows faster. The largest
negative medians are layout-sensitive `refl/getmetatable` -10.7% (21.771 ->
19.446 ms, 11.5%/2.7% spreads) and `buffer/set` -5.9% (14.012 -> 13.188 ms,
7.4%/9.9% spreads), then `conv/tostring_kinds` -1.2%, `buffer/encbuf` -1.1%,
`pattern/gmatch` -0.9%, `pattern/match` -0.9%, `table/concat_bounds` -0.8% and
`table/concat_sepnum` -0.8%; the largest positive medians are layout-sensitive
`strfast/rep_sep` +2.3%, `strfast/sub` +1.5%, `coroutine/wrap` +1.0%,
`string/format` +0.8%, `math/ldexp` +0.7%, `io/flush` +0.6% and `ffi/fill`
+0.6%. All 103 checksums and per-file `-jv` trace/abort tables are identical
between baseline and candidate in all five report pairs (304 traces, 0 aborts
per report). Against the pre-WIP build, three interleaved rounds read
candidate time changes -0.320%, -0.002% and +0.024% per round (median-of-three
per-row geometric mean +0.010%, totals -0.015%), i.e. the suite impact of the
whole phase is neutral within noise while the allocator-heavy macro moves
-1.52%.

### Deterministic checks and regression test

* `test/regression/tests/test_alloc_forward_tree.lua` (17 assertions, added
  with the WIP allocator in `f9bce83`) and `test/regression/tests/test_alloc_consolidate.lua` (60
  assertions) pass on both baseline and candidate, and both pass under an
  AddressSanitizer build (`-fsanitize=address -fno-omit-frame-pointer`,
  `ASAN_OPTIONS=detect_leaks=0` for the host buildvm leak). `./check.sh` exits
  0: 86 regression files, unit suite, external corpus 504/508 with 4 known
  failures.
* A normalized `-jdump=i` probe on a table/string loop is identical over 124
  lines after masking addresses, hash-slot offsets and large numeric
  constants, with identical output checksum `60300000 BCDEFGHIJK`.
* The full-suite reports above have identical 103 checksums and identical
  `-jv` per-file diagnostics (304 traces / 0 aborts each; no abort in either
  build across the upstream comparison either).


## Upstream comparison, phase 77 refresh (2026-12-17)

Phase-77 refresh of the tree (allocator smallbin/dv split and large-treebin
merge/leaf fallback cleanup). Pristine upstream `b82d612` (the vendored
commit, also upstream HEAD at clone time) was cloned and built with plain
`make`; both builds were installed with their own `jit/` directories at
equal-length 27-byte paths (`/tmp/opencode/ours77/luajit` and
`/tmp/opencode/upst77/luajit`). `bench/run_bench.sh` (`RUNS=5`, all 24 files,
103 benchmarks) ran five interleaved rounds per build under
`setarch x86_64 -R taskset -c 1`, alternating the build order each round; raw
reports are in `/tmp/opencode/upcmp77/` (`ours_r{1..5}.md`,
`up_r{1..5}.md`). Each cell is the median of that build's five report
medians at 3-decimal resolution, and `spread` is the build's own max-min over
the five medians as a percentage of its median.

### Result

- All **103 benchmarks produced the same checksum** on both builds in all 10 reports.
- Geometric mean of ours/upstream: **0.7385 (-26.15%)**.
- Median |delta|: **1.190%**; 50/103 within ±1%, 55/103 within ±2%; 76/103 rows faster.
- Total of the 103 medians: 1611.342 ms vs upstream 2019.789 ms (-20.22%).
- The `-jv` trace counts are identical for all 24 benchmark files except
  `strfast.lua` (ours 14 vs upstream 13 in all five rounds) and
  `algorithms.lua` (round 2: ours 71 vs upstream 69; identical 71 in the
  other four rounds). Neither build recorded an abort in any of the 10
  reports (no aborted trace recordings). Over five rounds ours records 1520
  traces vs upstream 1513.

This refresh reads 0.7385 (-26.15%) versus the phase-76 refresh's 0.7444
(-25.56%), within host/layout drift between refreshes; totals are 1611 vs
2020 ms here versus 1262 vs 1545 ms in the phase-76 refresh on a slower
sandbox regime (core 1). The same-runner A/B of phase 77 against clean HEAD
(`de3c04e`) reads -0.160% median-of-five geometric mean (-0.196% totals,
97/103 within ±1%), while the allocator-heavy macro workload moves -0.878%
median (paired median -0.881%, 19/20) and -1.517% cumulative versus the
pre-WIP phase-76 allocator (20 pairs, 17/20). The large cumulative gaps
remain `table/new_var` -98.1%, `strfast/rep` -97.5%, `strfast/rep_sep` -96.7%,
`math/ldexp` -84.6%, `table/insert_remove` -81.9%, `table/concat_num` -73.2%,
`table/concat_sepnum` -65.8%, `table/concat_bounds` -65.2%,
`algorithms/comparator_sort` -59.2%, `pattern/match` -58.5%,
`ffi/copy_str` -53.2%, `cdata/divmod` -50.0%, `conv/tostring` -47.9%,
`string/format` -46.6%, `bit/hex` -45.9%, `conv/tonumber` -43.1%,
`bit64/tohex` -42.8%, `pattern/gsub` -42.7%, `buffer/get` -39.8%,
`conv/tostring_kinds` -37.7%, `buffer/codec` -37.2%, `fmt/int` -33.4%,
`buffer/set` -31.7%, `buffer/reserve` -31.2% and `pattern/gmatch` -29.9%.
The largest positive rows are `buffer/encbuf` +4.5% (18.558 vs 17.754 ms,
1.2%/1.4% spreads), noisy `refl/getmetatable` +4.5% (21.877 vs 20.943 ms,
11.7%/12.2% spreads), `iter/next` +1.9% (16.309 vs 16.012 ms, 0.8%/1.7%
spreads), `algorithms/fib` +1.5% (32.016 vs 31.545 ms, 1.0%/1.8% spreads),
`iter/pairs` +0.7%, `math/pow` +0.6%, `io/write` +0.3%, `io/flush` +0.3%,
`raw/access` +0.2%, `unpack/spread` +0.2% and `unpack/window` +0.2%; the
remaining rows are within +0.1%. Target string rows read `string/find` +0.1%
(14.654 vs 14.645 ms, 1.8%/1.7% spreads), `pattern/match` -58.5%,
`pattern/gmatch` -29.9%, `pattern/gsub` -42.7%, `buffer/putf` -13.3%
(15.853 vs 18.291 ms, 0.2%/0.2% spreads), `buffer/get` -39.8%, `buffer/set`
-31.7%, `buffer/put` -20.3% (14.223 vs 17.841 ms, 0.4%/0.1% spreads),
`strfast/sub` -29.3%, `fmt/int` -33.4% and `algorithms/comparator_sort`
-59.2%. The invocation-layout canaries read `ffi/memcpy` -1.1% (15.852 vs
16.030 ms, 0.1%/0.5% spreads) and `ffi/fill_big` -0.4% (9.534 vs 9.570 ms,
0.5%/0.3% spreads); `table/new` is -0.1%, `table/array_sum` -0.1% and
`unpack/window` +0.2%. The widest spreads are ours `refl/getmetatable` 11.7%,
`buffer/set` 9.3%, `strfast/sub` 5.7%, `strfast/rep_sep` 4.4%,
`algorithms/matmul` 4.1%, `closure/iterator` 3.8%, `coroutine/wrap` 3.4%,
`string/concat` 2.5%, `conv/tostring_kinds` 2.5%, `table/concat_num` 2.4%,
`strops/lower` 2.2%, `string/format` 2.1%, `table/concat_sepnum` 2.1%,
`algorithms/sieve` 2.0% and `table/new_var` 2.0%; upstream
`refl/getmetatable` 12.2%, `buffer/codec` 5.7%, `raw/access` 4.2%,
`ffi/string` 3.5%, `ffi/copy` 3.3%, `coroutine/wrap` 2.8%,
`table/concat_bounds` 2.5%, `raw/equal` 2.4%, `conv/tostring` 2.3%,
`math/ldexp` 2.2%, `string/concat` 2.1%, `buffer/set` 2.0%, `fmt/char` 1.9%,
`fmt/str` 1.9% and `io/flush` 1.8%; medians are taken over the five rounds.

| Benchmark | Ours (ms) | Upstream (ms) | Delta | Ours spread | Upstream spread | Checksum |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| algorithms/comparator_sort | 6.717 | 16.462 | -59.2% | 0.9% | 0.7% | 963484782 |
| algorithms/fib | 32.016 | 31.545 | +1.5% | 1.0% | 1.8% | 25000000 |
| algorithms/matmul | 10.216 | 10.651 | -4.1% | 4.1% | 0.7% | 5212 |
| algorithms/quicksort | 13.071 | 13.192 | -0.9% | 0.3% | 0.4% | 106426113807872 |
| algorithms/search | 17.076 | 17.125 | -0.3% | 0.4% | 0.3% | 59994 |
| algorithms/sieve | 39.434 | 39.479 | -0.1% | 2.0% | 1.7% | 216816 |
| bit/hex | 13.331 | 24.627 | -45.9% | 0.2% | 0.8% | 54308910816 |
| bit/mix | 25.838 | 25.856 | -0.1% | 0.1% | 0.3% | 343364547264 |
| bit/shift | 11.669 | 15.749 | -25.9% | 0.5% | 0.1% | 126242226395 |
| bit64/mix | 16.869 | 16.869 | +0.0% | 0.8% | 0.2% | 37665272586475 |
| bit64/shift | 16.859 | 16.851 | +0.0% | 0.1% | 0.1% | 225781289535667 |
| bit64/tohex | 15.258 | 26.697 | -42.8% | 0.8% | 0.8% | 31621301 |
| buffer/codec | 15.283 | 24.322 | -37.2% | 0.3% | 5.7% | 2565920000 |
| buffer/encbuf | 18.558 | 17.754 | +4.5% | 1.2% | 1.4% | 5002000000 |
| buffer/get | 13.775 | 22.874 | -39.8% | 0.1% | 1.7% | 412000000 |
| buffer/put | 14.223 | 17.841 | -20.3% | 0.4% | 0.1% | 26178776000 |
| buffer/putf | 15.853 | 18.291 | -13.3% | 0.2% | 0.2% | 3608759000 |
| buffer/ref | 18.436 | 18.515 | -0.4% | 0.3% | 1.3% | 337941120 |
| buffer/reserve | 14.625 | 21.262 | -31.2% | 0.5% | 0.2% | 7200012000000 |
| buffer/set | 14.168 | 20.743 | -31.7% | 9.3% | 2.0% | 285525000 |
| buffer/skip | 19.525 | 19.522 | +0.0% | 0.1% | 0.1% | 31992000000 |
| call/assert | 12.125 | 12.118 | +0.1% | 0.3% | 0.1% | 6480032400000 |
| call/pcall | 9.439 | 9.435 | +0.0% | 0.1% | 0.2% | 23520016800000 |
| call/tailcall | 8.084 | 8.082 | +0.0% | 0.4% | 0.1% | 8640007200000 |
| call/vararg | 18.798 | 18.809 | -0.1% | 0.1% | 0.1% | 46080144000000 |
| call/xpcall | 13.488 | 13.476 | +0.1% | 0.3% | 0.1% | 84000000 |
| cdata/arith | 20.111 | 20.196 | -0.4% | 0.4% | 0.4% | 256467208000000 |
| cdata/divmod | 16.843 | 33.681 | -50.0% | 0.1% | 0.5% | 23497125644211 |
| cdata/tonumber | 26.936 | 26.954 | -0.1% | 0.1% | 0.1% | 38388128 |
| closure/iterator | 16.747 | 16.751 | -0.0% | 3.8% | 0.2% | 17280014400000 |
| closure/upvalue | 13.498 | 13.506 | -0.1% | 0.8% | 0.5% | 24000000 |
| conv/tonumber | 14.985 | 26.336 | -43.1% | 0.2% | 0.3% | 450001500000 |
| conv/tostring | 12.365 | 23.716 | -47.9% | 0.3% | 2.3% | 1688895 |
| conv/tostring_kinds | 8.917 | 14.321 | -37.7% | 2.5% | 0.3% | 2012223 |
| coroutine/resume | 14.552 | 15.327 | -5.1% | 0.6% | 1.1% | 80000200000 |
| coroutine/wrap | 17.474 | 17.547 | -0.4% | 3.4% | 2.8% | 320000400000 |
| ffi/alloc | 13.473 | 13.469 | +0.0% | 0.2% | 0.1% | 2400024000000 |
| ffi/cast | 11.696 | 11.714 | -0.2% | 0.5% | 0.5% | 2000980000000 |
| ffi/copy | 12.652 | 12.881 | -1.8% | 0.3% | 3.3% | 386562440 |
| ffi/copy_big | 13.241 | 13.246 | -0.0% | 0.2% | 0.8% | 49330201 |
| ffi/copy_str | 5.263 | 11.246 | -53.2% | 0.7% | 0.2% | 461363675 |
| ffi/fill | 11.872 | 16.246 | -26.9% | 0.5% | 0.3% | 571492261 |
| ffi/fill_big | 9.534 | 9.570 | -0.4% | 0.5% | 0.3% | 50799146 |
| ffi/memcpy | 15.852 | 16.030 | -1.1% | 0.1% | 0.5% | 120 |
| ffi/string | 8.968 | 12.199 | -26.5% | 0.5% | 3.5% | 335750000 |
| ffi/struct_sum | 12.294 | 12.276 | +0.1% | 0.5% | 0.4% | 1200000000000 |
| ffi/typeof | 13.472 | 13.467 | +0.0% | 0.2% | 0.1% | 54000000 |
| ffi/xof | 13.473 | 13.464 | +0.1% | 0.2% | 0.1% | 192000000 |
| fmt/char | 20.570 | 23.385 | -12.0% | 0.2% | 1.9% | 133997300 |
| fmt/int | 14.704 | 22.070 | -33.4% | 0.3% | 0.6% | 4215240 |
| fmt/str | 15.214 | 15.990 | -4.9% | 0.6% | 1.9% | 18125000 |
| io/flush | 34.894 | 34.786 | +0.3% | 1.0% | 1.8% | 7200000 |
| io/write | 32.643 | 32.541 | +0.3% | 0.8% | 0.9% | 28800000 |
| iter/ipairs | 14.710 | 14.717 | -0.0% | 0.3% | 0.4% | 12500012500000 |
| iter/next | 16.309 | 16.012 | +1.9% | 0.8% | 1.7% | 64000800000 |
| iter/pairs | 13.687 | 13.596 | +0.7% | 0.7% | 0.5% | 400002000000 |
| math/clamp | 13.046 | 16.868 | -22.7% | 0.2% | 0.2% | 604800000 |
| math/ldexp | 7.045 | 45.866 | -84.6% | 0.8% | 2.2% | 920700000 |
| math/pow | 17.748 | 17.646 | +0.6% | 0.3% | 0.7% | 104857500000 |
| math/random | 14.529 | 14.523 | +0.0% | 0.2% | 0.1% | 2001687077 |
| math/round | 17.982 | 18.001 | -0.1% | 0.1% | 0.9% | 96000008000000 |
| math/sqrt | 23.182 | 23.176 | +0.0% | 0.2% | 0.2% | 5329332000 |
| numeric/bit_mix | 21.044 | 21.047 | -0.0% | 0.0% | 0.2% | 377065184 |
| numeric/float_mix | 12.416 | 12.423 | -0.1% | 0.2% | 0.2% | 125000011250000 |
| numeric/int_sum | 11.258 | 11.259 | -0.0% | 0.2% | 0.4% | 400000020000000 |
| oop/arith | 16.510 | 16.516 | -0.0% | 0.2% | 0.3% | 16800000 |
| oop/chain | 10.109 | 10.110 | -0.0% | 0.2% | 0.3% | 60000000 |
| oop/method | 10.810 | 10.815 | -0.0% | 0.2% | 0.3% | 46080028800000 |
| pattern/gmatch | 10.118 | 14.426 | -29.9% | 0.6% | 1.8% | 1200000 |
| pattern/gsub | 8.676 | 15.154 | -42.7% | 1.4% | 0.5% | 1011850 |
| pattern/match | 6.523 | 15.715 | -58.5% | 1.5% | 1.0% | 432700 |
| raw/access | 21.459 | 21.410 | +0.2% | 0.2% | 4.2% | 156000000 |
| raw/equal | 17.516 | 17.727 | -1.2% | 0.3% | 2.4% | 1500000 |
| refl/debug_getmetatable | 22.009 | 21.994 | +0.1% | 1.4% | 1.0% | 21000000 |
| refl/getfenv | 22.439 | 22.449 | -0.0% | 0.1% | 0.2% | 10000110000000 |
| refl/getmetatable | 21.877 | 20.943 | +4.5% | 11.7% | 12.2% | 70000000 |
| refl/setmetatable | 13.476 | 13.470 | +0.0% | 0.1% | 0.1% | 72000042000000 |
| refl/type | 29.059 | 30.368 | -4.3% | 0.9% | 0.3% | 12000000 |
| strfast/byte | 18.853 | 20.287 | -7.1% | 0.1% | 0.2% | 2970000000 |
| strfast/byte_neg | 22.630 | 24.035 | -5.8% | 0.1% | 0.2% | 2376000000 |
| strfast/bytes | 13.621 | 15.021 | -9.3% | 0.3% | 0.3% | 2375992872 |
| strfast/char | 20.457 | 25.927 | -21.1% | 0.4% | 1.2% | 253499944 |
| strfast/rep | 0.961 | 39.208 | -97.5% | 0.8% | 0.3% | 20400000 |
| strfast/rep_sep | 0.707 | 21.642 | -96.7% | 4.4% | 0.6% | 12250000 |
| strfast/sub | 18.835 | 26.654 | -29.3% | 5.7% | 1.2% | 311999980 |
| string/concat | 15.767 | 20.287 | -22.3% | 2.5% | 2.1% | 4735200 |
| string/find | 14.654 | 14.645 | +0.1% | 1.8% | 1.7% | 12000000 |
| string/format | 11.060 | 20.725 | -46.6% | 2.1% | 1.6% | 3866680 |
| strops/lower | 20.554 | 23.275 | -11.7% | 2.2% | 0.2% | 275400000 |
| strops/reverse | 19.374 | 22.351 | -13.3% | 0.7% | 0.0% | 232800000 |
| strops/upper | 20.538 | 23.271 | -11.7% | 0.1% | 0.5% | 198600000 |
| table/alloc_sum | 22.450 | 22.460 | -0.0% | 0.1% | 0.2% | 2000040000000 |
| table/array_sum | 18.392 | 18.419 | -0.1% | 0.2% | 0.4% | 200010000000 |
| table/concat_bounds | 8.730 | 25.120 | -65.2% | 1.4% | 2.5% | 8710800 |
| table/concat_num | 8.209 | 30.629 | -73.2% | 2.4% | 0.5% | 8933580 |
| table/concat_sepnum | 8.568 | 25.070 | -65.8% | 2.1% | 0.5% | 8711440 |
| table/hash_sum | 37.445 | 39.866 | -6.1% | 1.3% | 1.2% | 800400000 |
| table/insert_remove | 5.232 | 28.922 | -81.9% | 1.0% | 0.7% | 360018000200000 |
| table/new | 11.222 | 11.229 | -0.1% | 0.1% | 0.2% | 200000010000000 |
| table/new_var | 0.399 | 21.262 | -98.1% | 2.0% | 1.5% | 180000300000 |
| table/reuse | 24.461 | 24.533 | -0.3% | 0.5% | 0.5% | 14403600000 |
| unpack/spread | 13.548 | 13.519 | +0.2% | 0.5% | 0.6% | 1500057000000 |
| unpack/window | 14.161 | 14.139 | +0.2% | 0.6% | 0.0% | 2941096200000 |

## Post-phase-77 discovery profiling (2026-12-21)

Discovery pass at `HEAD` (`5c119fc`; `src/` unchanged since phase 77
`61440a8`). Two `CCDEBUG="-g"` builds were used for symbol/line attribution:
current at `/tmp/opencode/prof_cur/src_tree/src/luajit` and pristine upstream
`b82d612` at `/tmp/opencode/prof_up/src_tree/src/luajit`. `sudo -n perf record
-e cpu-clock -F 999` sampled four new deterministic macros in
`/tmp/opencode/macro/`: `json.lua` (nested JSON encode/decode, escaping,
string-keyed table churn), `text.lua` (4000 formatted log lines scanned with
`gmatch`/`gsub`), `tables.lua` (hash-keyed records, metatables, `pairs`,
table copy), and `alloc.lua` (short-string, table and buffer allocation
churn). The current full suite was profiled the same way. `-jv` on the 24
benchmark files records 304 traces and 0 aborts; `-jdump` instruction output
was inspected for `numeric`, `table`, `string`, `strfast`, `ffi`,
`algorithms`, `math` and `conv` to check that the profiled C paths were not
an artifact of deoptimized traces.

Current profile shares: JSON `lj_str_new` 9.90%, `gc_onestep` 3.06%,
`bclass_find_start` 2.37%, `lj_tab_newkey_node` 2.15%, `lj_str_new_miss`
2.11%, `str_find_aux` 2.11%, `free_forward_large` 2.02%, `malloc_slow` 1.98%,
`lj_cont_dispatch` 1.89%, `lj_tab_free` 1.89%, `gc_sweep` 1.85%,
`propagatemark` 1.64%, with `lj_str.c:713` 4.39% and `:707` 1.16% line
samples. Text is dominated by the pattern matcher: `match.part.0` 63.66%,
`bclass_expand` 13.16%, `bclass_max_expand` 4.24% and `bclass_find_start`
4.03%; line samples put `lib_string.c:1148` 11.72%, `:965` 10.03%, `:967`
9.50%, `:970` 6.74%, `capture_to_close` lines `:199`/`:200` 5.68%/1.91%,
`:585` 3.18%, `:1103` 2.81%, `:892` 2.07%, `:824/:826` 1.64%/1.59% and
`:882` 1.06% there. `bclass_expand`'s disassembly also puts 32.66% of its
samples on the inlined `ms->depth` increment before calling `match.part.0`.
Tables: `free_forward_large` 19.11%, `lj_tab_free` 8.07%,
`lj_tab_newkey_node` 6.12%, `propagatemark` 4.17%, `gc_sweep` 3.79%,
`lj_alloc_free` 3.14%, `lj_str_new` 2.65%, `gc_onestep` 2.38%,
`lj_tab_setstr` 2.38%, `lj_tab_dup` 2.27%, `newtab` 2.11%, `free_forward_leaf`
1.52%, with `lj_alloc.c:1439` 8.55%, `:1445` 2.92%, `:1443` 2.49%,
`:1428` 1.25%, `:1501` 1.03%, `:1589` 1.25% and `lj_tab.c:220` 5.20%,
`:515` 1.08% line samples. Alloc: `lj_str_new` 24.06%, `lj_str_new_miss`
12.27%, `lj_tab_newkey_node` 6.37%, `gc_onestep` 4.71%, `strfmt_g14` 3.28%,
`lj_tab_setstr` 3.04%, `lj_strfmt_wint` 2.98%, `lj_tab_resize` 2.80%,
`hashkey` 2.08%, `propagatemark` 2.03%, with `lj_str.c:713` 12.51%, `:640`
3.99%, `:707` 3.93%, `:711` 2.44%, `:637` 2.08%, `lj_def.h:239` 1.79% and
`lj_str.c:581` 1.13%. Suite: `lj_str_new` 6.89%, `gc_onestep` 2.02%,
`lj_str_new_miss` 1.95%, `lj_strfmt_wint` 1.35%, `lj_tab_newkey_node` 0.61%,
`lj_tab_len` 0.56%, `lj_str_alloc` 0.54%, `match.part.0` 0.44%,
`free_forward_large` 0.32%; line samples `lj_str.c:713` 2.41%, `lj_def.h:239`
1.10%, `lj_str.c:707` 0.90%, `:640` 0.54%, `:637` 0.50%, `:711` 0.48%.

Upstream's same-macro profiles put `lj_alloc_free` 9.71%, `lj_str_new` 8.26%,
`match.part.0` 5.66%, `lj_alloc_malloc` 4.39%, `hash_sparse` 2.47%,
`classend` 2.43% and `gc_sweepstr` 2.26% in JSON; `match.part.0` 59.50%,
`match_class` 11.32%, `classend` 10.84%, `max_expand` 7.44% and
`lj_cf_string_gsub` 4.03% in text; `lj_alloc_free` 15.46%,
`lj_tab_newkey` 7.16%, `propagatemark` 6.21%, `lj_alloc_malloc` 5.13%,
`gc_sweep` 4.24%, `lj_tab_dup` 3.10% and `lj_tab_free` 3.10% in tables;
`lj_str_new` 14.81%, `lj_strfmt_wfnum` 9.63%, `gc_sweepstr` 8.53%,
`lj_tab_newkey` 6.32%, `hash_sparse` 5.47% and `gc_onestep` 3.51% in alloc.
Comparing the builds, phase 51/62/75/76's compiled classes and fixed find leaf
have cut upstream's `classend`/`match_class`/`matchbracketclass` share, and
the interning leaf/cache has cut `hash_sparse` and the single `lj_str_new`
share in alloc; the remaining hot spots are the shared recursive matcher and
its capture/depth bookkeeping, the `lj_str_new` hit probe plus miss chain walk,
and table/GC/allocator teardown and marking. Those observations define the
five queued tasks in `TASKS.md`: O(1) capture-close tracking; a smaller
`match()` frame with less depth bookkeeping; length-specialized intern hit/miss
validation plus hit-cache sizing checks; a leaner table lifecycle
(`lj_tab_free`/`lj_tab_dup`/`newtab`); and cheaper general GC sweep/mark paths
(without repeating phase 64's rejected child prefetches).

## Upstream comparison, post-phase-77 discovery refresh (2026-12-21)

Discovery refresh at `HEAD` (`5c119fc`; `src/` is unchanged since phase 77
`61440a8`). Pristine upstream `b82d612` (the vendored commit) was cloned and
built with plain `make`; both release builds were installed with their own
`jit/` directories at equal-length 27-byte paths
(`/tmp/opencode/ours78/luajit` and `/tmp/opencode/upst78/luajit`).
`bench/run_bench.sh` (`RUNS=5`, all 24 files, 103 benchmarks) ran five
interleaved rounds per build under `setarch x86_64 -R taskset -c 1`,
alternating the build order each round; each cell is the median of that
build's five report medians at 3-decimal resolution, and `spread` is the
build's own max-min over the five medians as a percentage of its median.
This is the second of two identical five-round runs on this host; the first
read 0.7483 (-25.17%), median 2.777%, and had one upstream `buffer.lua`
round-5 recording abort. This zero-abort run is the one recorded below.

### Result

- All **103 benchmarks produced the same checksum** on both builds in all 10 reports.
- Geometric mean of ours/upstream: **0.7423 (-25.77%)**.
- Median |delta|: **2.032%**; 31/103 within ±1%, 51/103 within ±2%.
- Total of the 103 medians: 1340.122 ms vs upstream 1646.781 ms (-18.62%).
- The `-jv` trace counts are identical for all 24 benchmark files except
  `strfast.lua` (ours 14 vs upstream 13 in all five rounds). Neither build
  recorded an abort in any of the 10 reports. Over five rounds ours records
  1520 traces vs upstream 1515.

This refresh reads 0.7423 (-25.77%) versus the phase-77 refresh's 0.7385
(-26.15%) with the same `src/`; the +0.38 percentage-point shift is
refresh-to-refresh host/layout drift (absolute medians rose from 1326/1616 ms
to 1340/1647 ms here, and 77/103 rows read faster while 31/103 are within
±1%). The large cumulative gaps remain `table/new_var` -97.5%,
`strfast/rep` -96.4%, `strfast/rep_sep` -95.5%, `table/insert_remove` -80.8%,
`table/concat_num` -73.4%, `table/concat_sepnum` -68.0%,
`table/concat_bounds` -67.9%, `ffi/copy_str` -67.6%, `math/ldexp` -65.5%,
`algorithms/comparator_sort` -60.0%, `pattern/match` -59.4%,
`bit/shift` -58.1%, `conv/tostring` -51.5%, `cdata/divmod` -50.3%,
`string/format` -48.4%, `math/clamp` -48.0%, `conv/tonumber` -47.5%,
`bit/hex` -47.1%, `bit64/tohex` -46.1% and `pattern/gsub` -45.2%
(6.403 vs 11.688 ms). The largest positive rows are `buffer/encbuf` +6.5%
(16.353 vs 15.357 ms, spreads 5.3%/6.4%), `unpack/spread` +2.6% (17.475 vs
17.037 ms, 15.3%/6.0%), `algorithms/quicksort` +1.6%, `ffi/copy_big` +1.6%,
`numeric/int_sum` +1.4%, `math/random` +1.2%, `math/sqrt` +1.1%,
`ffi/fill_big` +1.1% and `bit64/shift`/`bit64/mix`/`unpack/window` +1.0%;
the layout canary `ffi/memcpy` is -0.3% (10.356 vs 10.382 ms, 7.0%/4.7%),
`iter/next` is -2.2% (13.405 vs 13.707 ms, 7.2%/4.8%) and `buffer/putf`
reads -14.3% (13.389 vs 15.623 ms, 6.8%/3.2%). Host noise was wide this
time: ours `unpack/spread` 15.3%, `table/concat_num` 10.6%, `strfast/rep`
9.0%, `strfast/sub` 8.2%, `iter/ipairs` 8.1% and `table/concat_bounds` 8.1%;
upstream `io/flush` 69.9% (round 5 read 39.426 ms vs 22.9-23.9 in rounds
1-4), `bit/mix` 53.5% (25.382 vs 16.4-17.5), `bit/hex` 33.0% (26.924 vs
20.2-21.3), `ffi/string` 17.8%, `io/write` 15.7% and `iter/pairs` 13.7%;
medians are taken over the five rounds.

| Benchmark | Ours (ms) | Upstream (ms) | Delta | Ours spread | Upstream spread | Checksum |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| algorithms/comparator_sort | 5.355 | 13.375 | -60.0% | 2.4% | 4.1% | 963484782 |
| algorithms/fib | 17.520 | 17.446 | +0.4% | 3.2% | 3.7% | 25000000 |
| algorithms/matmul | 7.579 | 7.732 | -2.0% | 3.2% | 6.7% | 5212 |
| algorithms/quicksort | 12.927 | 12.724 | +1.6% | 2.4% | 4.4% | 106426113807872 |
| algorithms/search | 20.248 | 20.164 | +0.4% | 2.8% | 4.0% | 59994 |
| algorithms/sieve | 22.778 | 22.897 | -0.5% | 4.6% | 8.2% | 216816 |
| bit/hex | 10.757 | 20.349 | -47.1% | 6.1% | 33.0% | 54308910816 |
| bit/mix | 16.786 | 16.803 | -0.1% | 5.0% | 53.5% | 343364547264 |
| bit/shift | 7.736 | 18.456 | -58.1% | 6.2% | 6.0% | 126242226395 |
| bit64/mix | 18.949 | 18.761 | +1.0% | 6.9% | 3.7% | 37665272586475 |
| bit64/shift | 19.180 | 18.982 | +1.0% | 5.8% | 4.5% | 225781289535667 |
| bit64/tohex | 11.891 | 22.079 | -46.1% | 5.3% | 4.3% | 31621301 |
| buffer/codec | 11.022 | 18.551 | -40.6% | 4.4% | 9.6% | 2565920000 |
| buffer/encbuf | 16.353 | 15.357 | +6.5% | 5.3% | 6.4% | 5002000000 |
| buffer/get | 13.816 | 17.490 | -21.0% | 6.6% | 7.0% | 412000000 |
| buffer/put | 15.986 | 16.016 | -0.2% | 5.7% | 2.3% | 26178776000 |
| buffer/putf | 13.389 | 15.623 | -14.3% | 6.8% | 3.2% | 3608759000 |
| buffer/ref | 22.979 | 22.791 | +0.8% | 4.8% | 4.0% | 337941120 |
| buffer/reserve | 18.128 | 19.774 | -8.3% | 4.8% | 4.9% | 7200012000000 |
| buffer/set | 10.792 | 17.536 | -38.5% | 6.3% | 4.1% | 285525000 |
| buffer/skip | 19.053 | 19.084 | -0.2% | 5.2% | 2.7% | 31992000000 |
| call/assert | 13.839 | 14.243 | -2.8% | 7.5% | 3.1% | 6480032400000 |
| call/pcall | 10.706 | 10.915 | -1.9% | 7.6% | 3.6% | 23520016800000 |
| call/tailcall | 8.961 | 9.215 | -2.8% | 7.0% | 5.3% | 8640007200000 |
| call/vararg | 12.418 | 12.653 | -1.9% | 6.8% | 4.2% | 46080144000000 |
| call/xpcall | 15.174 | 15.466 | -1.9% | 7.4% | 2.4% | 84000000 |
| cdata/arith | 13.384 | 13.753 | -2.7% | 5.1% | 3.5% | 256467208000000 |
| cdata/divmod | 9.913 | 19.932 | -50.3% | 6.6% | 4.1% | 23497125644211 |
| cdata/tonumber | 18.238 | 18.325 | -0.5% | 7.4% | 3.7% | 38388128 |
| closure/iterator | 13.698 | 13.725 | -0.2% | 5.8% | 4.0% | 17280014400000 |
| closure/upvalue | 11.284 | 11.271 | +0.1% | 6.8% | 4.4% | 24000000 |
| conv/tonumber | 11.326 | 21.562 | -47.5% | 6.3% | 3.5% | 450001500000 |
| conv/tostring | 9.569 | 19.746 | -51.5% | 6.1% | 4.1% | 1688895 |
| conv/tostring_kinds | 6.711 | 11.512 | -41.7% | 6.3% | 2.6% | 2012223 |
| coroutine/resume | 10.674 | 12.835 | -16.8% | 3.6% | 5.0% | 80000200000 |
| coroutine/wrap | 13.020 | 13.290 | -2.0% | 3.7% | 1.9% | 320000400000 |
| ffi/alloc | 13.614 | 13.663 | -0.4% | 7.9% | 1.8% | 2400024000000 |
| ffi/cast | 13.093 | 13.063 | +0.2% | 7.3% | 2.2% | 2000980000000 |
| ffi/copy | 10.129 | 10.049 | +0.8% | 6.4% | 2.0% | 386562440 |
| ffi/copy_big | 8.236 | 8.110 | +1.6% | 6.1% | 1.5% | 49330201 |
| ffi/copy_str | 4.680 | 14.428 | -67.6% | 7.0% | 2.2% | 461363675 |
| ffi/fill | 10.976 | 12.747 | -13.9% | 7.6% | 3.0% | 571492261 |
| ffi/fill_big | 6.716 | 6.642 | +1.1% | 6.8% | 3.2% | 50799146 |
| ffi/memcpy | 10.356 | 10.382 | -0.3% | 7.0% | 4.7% | 120 |
| ffi/string | 7.860 | 9.237 | -14.9% | 6.7% | 17.8% | 335750000 |
| ffi/struct_sum | 9.903 | 9.944 | -0.4% | 7.2% | 3.7% | 1200000000000 |
| ffi/typeof | 11.286 | 11.249 | +0.3% | 7.3% | 4.7% | 54000000 |
| ffi/xof | 11.203 | 11.322 | -1.1% | 6.9% | 3.7% | 192000000 |
| fmt/char | 13.805 | 15.996 | -13.7% | 6.7% | 4.1% | 133997300 |
| fmt/int | 10.942 | 17.039 | -35.8% | 4.6% | 2.4% | 4215240 |
| fmt/str | 10.980 | 12.116 | -9.4% | 4.7% | 1.7% | 18125000 |
| io/flush | 23.313 | 23.624 | -1.3% | 5.7% | 69.9% | 7200000 |
| io/write | 26.180 | 27.068 | -3.3% | 5.9% | 15.7% | 28800000 |
| iter/ipairs | 11.821 | 11.989 | -1.4% | 8.1% | 3.7% | 12500012500000 |
| iter/next | 13.405 | 13.707 | -2.2% | 7.2% | 4.8% | 64000800000 |
| iter/pairs | 13.270 | 13.313 | -0.3% | 4.0% | 13.7% | 400002000000 |
| math/clamp | 10.245 | 19.719 | -48.0% | 4.4% | 6.4% | 604800000 |
| math/ldexp | 5.842 | 16.948 | -65.5% | 7.9% | 5.5% | 920700000 |
| math/pow | 12.808 | 12.960 | -1.2% | 3.8% | 4.8% | 104857500000 |
| math/random | 16.454 | 16.263 | +1.2% | 4.6% | 6.2% | 2001687077 |
| math/round | 19.944 | 19.833 | +0.6% | 5.2% | 4.4% | 96000008000000 |
| math/sqrt | 22.391 | 22.143 | +1.1% | 4.1% | 5.4% | 5329332000 |
| numeric/bit_mix | 17.779 | 17.654 | +0.7% | 7.2% | 5.4% | 377065184 |
| numeric/float_mix | 10.668 | 10.609 | +0.6% | 7.1% | 3.5% | 125000011250000 |
| numeric/int_sum | 13.471 | 13.290 | +1.4% | 6.5% | 4.6% | 400000020000000 |
| oop/arith | 15.758 | 15.736 | +0.1% | 6.5% | 5.8% | 16800000 |
| oop/chain | 8.447 | 8.433 | +0.2% | 5.0% | 5.6% | 60000000 |
| oop/method | 10.702 | 10.706 | -0.0% | 5.8% | 4.5% | 46080028800000 |
| pattern/gmatch | 7.634 | 11.183 | -31.7% | 7.4% | 6.2% | 1200000 |
| pattern/gsub | 6.403 | 11.688 | -45.2% | 5.3% | 5.9% | 1011850 |
| pattern/match | 5.202 | 12.818 | -59.4% | 4.8% | 3.4% | 432700 |
| raw/access | 12.149 | 12.197 | -0.4% | 4.1% | 3.5% | 156000000 |
| raw/equal | 12.115 | 12.133 | -0.1% | 4.0% | 4.7% | 1500000 |
| refl/debug_getmetatable | 14.940 | 14.928 | +0.1% | 4.5% | 3.5% | 21000000 |
| refl/getfenv | 23.682 | 23.922 | -1.0% | 5.3% | 3.2% | 10000110000000 |
| refl/getmetatable | 15.341 | 15.404 | -0.4% | 5.1% | 6.9% | 70000000 |
| refl/setmetatable | 14.298 | 14.371 | -0.5% | 4.8% | 3.9% | 72000042000000 |
| refl/type | 22.378 | 22.849 | -2.1% | 4.0% | 3.2% | 12000000 |
| strfast/byte | 19.327 | 20.180 | -4.2% | 3.5% | 3.0% | 2970000000 |
| strfast/byte_neg | 15.103 | 16.079 | -6.1% | 5.3% | 2.1% | 2376000000 |
| strfast/bytes | 15.420 | 16.239 | -5.0% | 4.0% | 3.1% | 2375992872 |
| strfast/char | 13.590 | 18.167 | -25.2% | 4.3% | 10.0% | 253499944 |
| strfast/rep | 0.788 | 22.143 | -96.4% | 9.0% | 4.1% | 20400000 |
| strfast/rep_sep | 0.543 | 11.947 | -95.5% | 7.6% | 3.0% | 12250000 |
| strfast/sub | 12.809 | 19.575 | -34.6% | 8.2% | 2.5% | 311999980 |
| string/concat | 12.993 | 14.923 | -12.9% | 3.8% | 4.8% | 4735200 |
| string/find | 10.895 | 10.805 | +0.8% | 4.7% | 3.2% | 12000000 |
| string/format | 8.767 | 16.979 | -48.4% | 3.1% | 4.3% | 3866680 |
| strops/lower | 16.103 | 18.151 | -11.3% | 4.5% | 10.3% | 275400000 |
| strops/reverse | 15.174 | 16.710 | -9.2% | 4.8% | 3.4% | 232800000 |
| strops/upper | 15.588 | 18.185 | -14.3% | 4.0% | 1.7% | 198600000 |
| table/alloc_sum | 25.556 | 25.854 | -1.2% | 7.4% | 4.2% | 2000040000000 |
| table/array_sum | 14.369 | 14.368 | +0.0% | 4.9% | 4.6% | 200010000000 |
| table/concat_bounds | 6.549 | 20.398 | -67.9% | 8.1% | 3.9% | 8710800 |
| table/concat_num | 6.869 | 25.812 | -73.4% | 10.6% | 4.1% | 8933580 |
| table/concat_sepnum | 6.563 | 20.536 | -68.0% | 6.8% | 4.0% | 8711440 |
| table/hash_sum | 26.728 | 29.401 | -9.1% | 5.2% | 4.1% | 800400000 |
| table/insert_remove | 4.694 | 24.470 | -80.8% | 7.9% | 6.8% | 360018000200000 |
| table/new | 12.619 | 12.779 | -1.3% | 7.6% | 5.5% | 200000010000000 |
| table/new_var | 0.387 | 15.391 | -97.5% | 5.9% | 4.9% | 180000300000 |
| table/reuse | 14.367 | 14.593 | -1.5% | 6.3% | 6.2% | 14403600000 |
| unpack/spread | 17.475 | 17.037 | +2.6% | 15.3% | 6.0% | 1500057000000 |
| unpack/window | 14.288 | 14.151 | +1.0% | 5.1% | 6.9% | 2941096200000 |

## Phase 78: O(1) pattern capture tracking with a pending chain (2026-12-21)

`capture_to_close()` scanned down from `ms->level` on every `)` until it found
an unfinished capture. `MatchState` now carries `pending` (the innermost
unfinished capture, or -1) and a `prevcap[LUA_MAXCAPTURES]` byte chain of
enclosing unfinished levels. The inline `start_capture()` records the previous
`pending` before installing the new level and restores it when the recursive
`match()` fails; the inline `end_capture()` uses `pending` directly, raises
`LJ_ERR_STRPATC` with `LJ_UNLIKELY(pending < 0)` for an unmatched `)`, pops
`prevcap[l]` before closing, and restores both `capture[l].len =
CAP_UNFINISHED` and `pending = l` on recursive failure. Position captures
(`()`) moved to the out-of-line `start_capture_pos()` helper so the recursive
matcher frame stays lean, and the old `capture_to_close()` and `match_reset()`
helpers are gone; `pending` is initialized to -1 at the four `MatchState` setup
sites (`str_find_aux`, `string_gmatch_aux`, `gsub_lit_entry`,
`string_gsub_core`). `match` is 0x8bb bytes versus 0x891 at baseline (the
position helper adds 0x54 bytes out of line) with one register spill across
the recursive call in `end_capture`.

Rejected/layout-sensitive variants screened on the text/capture/pattern
macros: a capture bitmask with `lj_fls` was ~4% slower (inline or not); storing
a full `MatchCapture` pointer/struct spilled more state and grew `match` to
~0xa21; moving the chain into a `LJ_NOINLINE` undo helper regressed text ~6%;
reordering `level`/`pending`/`prevcap` before `capture[]` shrank `match` to
0x8ab but read `pattern/match` +1.9%; encoding the previous level in
`capture[l].len` removed `prevcap` but grew `match` to 0x8eb and regressed the
text/capture macros 1.5-2%. The retained variant keeps `prevcap` as a compact
byte side array and leaves position captures cold.

### Targeted A/B (clean HEAD `962bb24` vs candidate)

Full-suite A/B: three interleaved `RUNS=5` reports per build at equal-length
29-byte paths (`/tmp/opencode/p78/ab/H/luajit` vs
`/tmp/opencode/p78/ab/F/luajit`, core 1). Candidate/base total changes per
round are -0.039%, +0.078% and -0.126% (2/3 faster); the median-of-three
per-row geometric mean is **-0.053%** (0.9995), totals 2150.880 -> 2150.863 ms
(-0.001%), median absolute delta 0.100%, 97/103 within ±1%, 99/103 within
±2% and 49/103 rows faster. The changed rows are `pattern/gmatch` **-4.71%**
(13.978 -> 13.320 ms, spreads 0.3%/0.5%), `pattern/gsub` **-3.55%**
(12.134 -> 11.703 ms, 0.7%/1.1%) and `pattern/match` +0.55% (8.234 -> 8.279
ms, 2.6%/0.6%); the remaining outliers are layout/host noise (`refl/getmetatable`
+10.05% with 12.9%/9.6% spreads, `algorithms/comparator_sort` +1.56% and
`algorithms/sieve` -2.79% with 6.2%/13.1% spreads), since the change is
confined to pattern capture bookkeeping. All 103 checksums and all 24 per-file
`-jv` trace/abort tables are identical between H and F in every report pair
(304 traces, 0 aborts per report, 24 files).

Three interleaved `RUNS=13` targeted `pattern.lua` report pairs under the same
pinning read `pattern/gmatch` 13.916 -> 13.308 ms (**-4.37%**), `pattern/gsub`
12.133 -> 11.825 ms (**-2.54%**) and `pattern/match` 8.134 -> 8.229 ms
(+1.17%). On focused macros, the nested/backtracking capture workload
`captext60.lua` moved 423.595 -> 420.682 ms (-0.69% median over five pairs,
wide per-pair spread), the anchored 10-capture `capmicro.lua` was neutral
(91.957 -> 91.814 ms over five pairs), while the sequential 11-capture log
macro `text30.lua` was 1.27% slower (430.854 -> 436.332 ms, six pairs). The
latter is expected: the old scan returned on its first top slot for sequential
captures, whereas nested/backtracking and gmatch/gsub scans paid for walking
finished captures; the per-capture pending-chain stores are the trade for
removing that scan. The suite's net effect is neutral within layout noise with
consistent wins on the gmatch/gsub workloads.

### Deterministic checks and regression test

* New `test/regression/tests/test_capture_tracking.lua` (33 assertions) covers
  nested and three-deep captures, sequential capture stacks, position captures
  interleaved with ordinary captures, greedy/non-greedy backtracking through
  close/undo, `gmatch`/`gsub` MatchState reuse, unmatched `)` (`invalid
  pattern capture`), unfinished capture (`unfinished capture`) and
  `LUA_MAXCAPTURES` limits; it passes on both clean HEAD and candidate. The
  existing `test/pattern*.lua` regression files also pass on both. `./check.sh`
  exits 0: 87 regression files, unit suite, external corpus 504/508 with 4
  known failures.
* The capture differential probe (`/tmp/opencode/p78/capcheck.lua`, nested,
  backtracking, position and malformed patterns) produces byte-identical output
  on baseline and candidate (`diff` clean).
* Direct `-jv /tmp/opencode/p78/det_probe2.lua` produces the same two-trace
  list with 0 aborts and checksum `2935` on both builds. Normalized `-jdump=i`
  output (addresses and numeric immediates masked; 42 trace/IR lines) is
  identical between baseline and candidate.
## Upstream comparison, phase 78 refresh (2026-12-21)

Phase-78 refresh of the tree after the O(1) capture-tracking change.
Pristine upstream `b82d612` (the vendored commit) was cloned and built with
plain `make`; both release builds were installed with their own `jit/`
directories at equal-length 29-byte paths (`/tmp/opencode/p78/ab/F/luajit` and
`/tmp/opencode/p78/ab/U/luajit`). `bench/run_bench.sh` (`RUNS=5`, all 24 files,
103 benchmarks) ran five interleaved rounds per build under `setarch x86_64 -R
taskset -c 1`, alternating the build order each round; each cell is the median
of that build's five report medians at 3-decimal resolution, and `spread` is
the build's own max-min over the five medians as a percentage of its median.
All 103 checksums matched in all 10 reports and neither build recorded an
abort.

### Result

- All **103 benchmarks produced the same checksum** on both builds in all 10 reports.
- Geometric mean of ours/upstream: **0.7449 (-25.51%)**.
- Median |delta|: **1.168%**; 51/103 within ±1%, 52/103 within ±2%.
- Total of the 103 medians: 2146.961 ms vs upstream 2614.382 ms (-17.88%).
- The `-jv` trace counts are identical for all 24 benchmark files except
  `strfast.lua` (ours 14 vs upstream 13 in all five rounds). Neither build
  recorded an abort in any of the 10 reports. Over five rounds ours records
  1520 traces vs upstream 1515.

This refresh reads 0.7449 (-25.51%) versus the post-phase-77 discovery
refresh's 0.7423 (-25.77%) with phase 78's capture-tracking change in `src/`.
The host was slower and noisier during this run (absolute medians 2146.961 vs
2614.382 ms here, 1340/1647 ms in the prior refresh), and the relative shift is
refresh-to-refresh host/layout drift: 78/103 rows read faster while 51/103 are
within ±1%. The large cumulative gaps remain `table/new_var` -97.9%,
`strfast/rep` -96.9%, `strfast/rep_sep` -96.1%, `table/insert_remove` -74.0%,
`table/concat_num` -71.1%, `table/concat_sepnum` -68.0%,
`table/concat_bounds` -66.3%, `ffi/copy_str` -62.9%, `math/ldexp` -62.6%,
`algorithms/comparator_sort` -60.0%, `pattern/match` -55.5% (8.240 vs 18.536
ms), `bit/shift` -52.1%, `conv/tostring` -48.9%, `math/clamp` -48.0%,
`buffer/get` -48.0%, `pattern/gsub` -47.1% (11.758 vs 22.239 ms),
`bit/hex` -45.9%, `string/format` -44.9%, `cdata/divmod`/`conv/tonumber`
-42.8%, `bit64/tohex` -42.3% and `pattern/gmatch` -42.2% (13.270 vs 22.976
ms). The largest positive row is the memory-copy canary `ffi/memcpy` +36.6%
(27.675 vs 20.259 ms, spreads 0.2%/0.1%); the same `src/` read -0.3% in the
post-phase-77 refresh and phase 78 did not touch FFI code, so this is a
host/layout anomaly in this run. The next positive rows are `buffer/encbuf`
+2.6% (23.392 vs 22.804 ms, 2.2%/0.9%), `algorithms/sieve` +1.2% (32.306 vs
31.933 ms, 2.3%/2.3%), `iter/next` +0.9% (19.440 vs 19.267 ms, 0.7%/0.5%),
`iter/pairs` +0.4%, then `table/array_sum`/`refl/debug_getmetatable`/
`raw/equal` +0.2% and `call/vararg`/`coroutine/wrap`/`call/xpcall` +0.1%; the
remaining positive rows are flat or within +0.1%. Host spreads were moderate:
ours `refl/getmetatable` 9.7%, `algorithms/matmul` 5.8%, `strfast/sub` 4.3%,
`buffer/set` 3.1%, `table/concat_bounds` 2.9% and `strfast/rep_sep` 2.8%;
upstream `refl/getmetatable` 9.6%, `strfast/rep` 7.1%, `buffer/codec` 6.4%,
`buffer/set` 5.6%, `buffer/get` 5.0% and `strfast/sub` 4.3%; medians are taken
over the five rounds.

| Benchmark | Ours (ms) | Upstream (ms) | Delta | Ours spread | Upstream spread | Checksum |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| algorithms/comparator_sort | 8.612 | 21.528 | -60.0% | 0.6% | 0.3% | 963484782 |
| algorithms/fib | 40.221 | 40.238 | -0.0% | 0.1% | 0.3% | 25000000 |
| algorithms/matmul | 16.935 | 17.066 | -0.8% | 5.8% | 1.5% | 5212 |
| algorithms/quicksort | 17.323 | 17.334 | -0.1% | 0.3% | 0.4% | 106426113807872 |
| algorithms/search | 25.580 | 25.572 | +0.0% | 0.2% | 0.2% | 59994 |
| algorithms/sieve | 32.306 | 31.933 | +1.2% | 2.3% | 2.3% | 216816 |
| bit/hex | 14.752 | 27.258 | -45.9% | 1.1% | 0.6% | 54308910816 |
| bit/mix | 28.303 | 28.305 | -0.0% | 0.3% | 0.4% | 343364547264 |
| bit/shift | 12.532 | 26.136 | -52.1% | 2.3% | 0.2% | 126242226395 |
| bit64/mix | 28.010 | 27.999 | +0.0% | 0.1% | 0.1% | 37665272586475 |
| bit64/shift | 28.008 | 28.013 | -0.0% | 0.3% | 0.1% | 225781289535667 |
| bit64/tohex | 17.009 | 29.501 | -42.3% | 1.5% | 0.6% | 31621301 |
| buffer/codec | 16.950 | 26.804 | -36.8% | 1.0% | 6.4% | 2565920000 |
| buffer/encbuf | 23.392 | 22.804 | +2.6% | 2.2% | 0.9% | 5002000000 |
| buffer/get | 18.988 | 36.497 | -48.0% | 0.9% | 5.0% | 412000000 |
| buffer/put | 23.775 | 24.955 | -4.7% | 0.4% | 0.2% | 26178776000 |
| buffer/putf | 23.280 | 26.917 | -13.5% | 1.2% | 1.0% | 3608759000 |
| buffer/ref | 32.046 | 32.109 | -0.2% | 0.7% | 0.7% | 337941120 |
| buffer/reserve | 23.546 | 32.940 | -28.5% | 0.4% | 0.3% | 7200012000000 |
| buffer/set | 19.336 | 31.449 | -38.5% | 3.1% | 5.6% | 285525000 |
| buffer/skip | 20.104 | 20.108 | -0.0% | 0.2% | 0.1% | 31992000000 |
| call/assert | 20.166 | 20.169 | -0.0% | 0.1% | 0.1% | 6480032400000 |
| call/pcall | 16.000 | 15.997 | +0.0% | 0.3% | 0.1% | 23520016800000 |
| call/tailcall | 15.786 | 15.798 | -0.1% | 0.3% | 0.1% | 8640007200000 |
| call/vararg | 20.952 | 20.937 | +0.1% | 0.1% | 0.1% | 46080144000000 |
| call/xpcall | 22.712 | 22.698 | +0.1% | 0.1% | 0.2% | 84000000 |
| cdata/arith | 20.723 | 20.800 | -0.4% | 0.3% | 0.3% | 256467208000000 |
| cdata/divmod | 14.971 | 26.179 | -42.8% | 0.4% | 0.1% | 23497125644211 |
| cdata/tonumber | 24.883 | 24.911 | -0.1% | 0.2% | 0.2% | 38388128 |
| closure/iterator | 18.224 | 18.242 | -0.1% | 0.7% | 0.4% | 17280014400000 |
| closure/upvalue | 22.440 | 22.442 | -0.0% | 0.2% | 0.1% | 24000000 |
| conv/tonumber | 17.255 | 30.148 | -42.8% | 0.9% | 0.8% | 450001500000 |
| conv/tostring | 13.337 | 26.088 | -48.9% | 1.2% | 0.7% | 1688895 |
| conv/tostring_kinds | 10.764 | 16.585 | -35.1% | 0.6% | 0.3% | 2012223 |
| coroutine/resume | 19.747 | 21.747 | -9.2% | 1.9% | 1.1% | 80000200000 |
| coroutine/wrap | 22.673 | 22.659 | +0.1% | 0.7% | 1.3% | 320000400000 |
| ffi/alloc | 22.401 | 22.395 | +0.0% | 0.1% | 0.1% | 2400024000000 |
| ffi/cast | 19.155 | 19.184 | -0.2% | 0.3% | 0.4% | 2000980000000 |
| ffi/copy | 18.687 | 18.717 | -0.2% | 0.2% | 0.2% | 386562440 |
| ffi/copy_big | 16.672 | 16.670 | +0.0% | 0.6% | 0.3% | 49330201 |
| ffi/copy_str | 6.939 | 18.686 | -62.9% | 0.4% | 0.1% | 461363675 |
| ffi/fill | 15.644 | 20.105 | -22.2% | 0.3% | 0.5% | 571492261 |
| ffi/fill_big | 16.074 | 16.827 | -4.5% | 0.2% | 0.3% | 50799146 |
| ffi/memcpy | 27.675 | 20.259 | +36.6% | 0.2% | 0.1% | 120 |
| ffi/string | 11.445 | 19.086 | -40.0% | 1.0% | 2.9% | 335750000 |
| ffi/struct_sum | 16.988 | 17.030 | -0.2% | 0.5% | 0.4% | 1200000000000 |
| ffi/typeof | 22.391 | 22.406 | -0.1% | 0.1% | 0.1% | 54000000 |
| ffi/xof | 22.393 | 22.392 | +0.0% | 0.1% | 0.1% | 192000000 |
| fmt/char | 22.860 | 25.707 | -11.1% | 1.6% | 1.7% | 133997300 |
| fmt/int | 15.837 | 25.297 | -37.4% | 0.5% | 0.5% | 4215240 |
| fmt/str | 21.565 | 23.414 | -7.9% | 2.2% | 2.2% | 18125000 |
| io/flush | 47.123 | 47.180 | -0.1% | 0.2% | 0.4% | 7200000 |
| io/write | 48.000 | 47.999 | +0.0% | 0.1% | 0.4% | 28800000 |
| iter/ipairs | 23.574 | 23.570 | +0.0% | 0.3% | 0.2% | 12500012500000 |
| iter/next | 19.440 | 19.267 | +0.9% | 0.7% | 0.5% | 64000800000 |
| iter/pairs | 21.023 | 20.939 | +0.4% | 2.6% | 0.5% | 400002000000 |
| math/clamp | 14.560 | 28.013 | -48.0% | 0.3% | 0.1% | 604800000 |
| math/ldexp | 8.394 | 22.420 | -62.6% | 0.2% | 0.2% | 920700000 |
| math/pow | 21.593 | 22.482 | -4.0% | 0.3% | 0.4% | 104857500000 |
| math/random | 18.701 | 18.711 | -0.1% | 0.1% | 0.1% | 2001687077 |
| math/round | 29.883 | 29.873 | +0.0% | 0.1% | 0.1% | 96000008000000 |
| math/sqrt | 33.921 | 33.928 | -0.0% | 0.1% | 0.1% | 5329332000 |
| numeric/bit_mix | 23.316 | 23.326 | -0.0% | 0.1% | 0.3% | 377065184 |
| numeric/float_mix | 20.685 | 20.691 | -0.0% | 0.2% | 0.1% | 125000011250000 |
| numeric/int_sum | 18.683 | 18.692 | -0.0% | 0.1% | 0.1% | 400000020000000 |
| oop/arith | 15.696 | 15.728 | -0.2% | 0.4% | 0.5% | 16800000 |
| oop/chain | 16.794 | 16.801 | -0.0% | 0.1% | 0.3% | 60000000 |
| oop/method | 19.443 | 19.446 | -0.0% | 0.1% | 0.1% | 46080028800000 |
| pattern/gmatch | 13.270 | 22.976 | -42.2% | 0.3% | 1.1% | 1200000 |
| pattern/gsub | 11.758 | 22.239 | -47.1% | 0.8% | 1.1% | 1011850 |
| pattern/match | 8.240 | 18.536 | -55.5% | 1.2% | 0.9% | 432700 |
| raw/access | 20.280 | 20.271 | +0.0% | 0.3% | 0.3% | 156000000 |
| raw/equal | 19.333 | 19.302 | +0.2% | 0.8% | 0.5% | 1500000 |
| refl/debug_getmetatable | 24.862 | 24.803 | +0.2% | 0.9% | 0.4% | 21000000 |
| refl/getfenv | 37.328 | 37.321 | +0.0% | 0.0% | 0.1% | 10000110000000 |
| refl/getmetatable | 26.628 | 28.686 | -7.2% | 9.7% | 9.6% | 70000000 |
| refl/setmetatable | 22.390 | 22.398 | -0.0% | 0.0% | 0.2% | 72000042000000 |
| refl/type | 35.930 | 36.842 | -2.5% | 0.2% | 0.8% | 12000000 |
| strfast/byte | 28.175 | 29.129 | -3.3% | 0.2% | 0.2% | 2970000000 |
| strfast/byte_neg | 26.327 | 27.241 | -3.4% | 0.3% | 0.3% | 2376000000 |
| strfast/bytes | 22.547 | 23.473 | -3.9% | 0.1% | 0.1% | 2375992872 |
| strfast/char | 25.799 | 29.544 | -12.7% | 0.5% | 1.3% | 253499944 |
| strfast/rep | 1.121 | 35.713 | -96.9% | 0.3% | 7.1% | 20400000 |
| strfast/rep_sep | 0.773 | 19.570 | -96.1% | 2.8% | 0.7% | 12250000 |
| strfast/sub | 24.878 | 37.898 | -34.4% | 4.3% | 4.3% | 311999980 |
| string/concat | 20.736 | 26.214 | -20.9% | 1.6% | 1.3% | 4735200 |
| string/find | 20.793 | 22.073 | -5.8% | 0.9% | 0.6% | 12000000 |
| string/format | 13.328 | 24.187 | -44.9% | 0.4% | 1.0% | 3866680 |
| strops/lower | 24.201 | 26.271 | -7.9% | 0.1% | 0.3% | 275400000 |
| strops/reverse | 23.423 | 24.820 | -5.6% | 1.1% | 0.9% | 232800000 |
| strops/upper | 24.183 | 25.779 | -6.2% | 0.6% | 0.3% | 198600000 |
| table/alloc_sum | 37.353 | 37.349 | +0.0% | 0.9% | 0.1% | 2000040000000 |
| table/array_sum | 28.388 | 28.318 | +0.2% | 0.5% | 1.2% | 200010000000 |
| table/concat_bounds | 12.608 | 37.407 | -66.3% | 2.9% | 0.8% | 8710800 |
| table/concat_num | 12.357 | 42.697 | -71.1% | 2.2% | 1.0% | 8933580 |
| table/concat_sepnum | 12.361 | 38.628 | -68.0% | 2.2% | 2.0% | 8711440 |
| table/hash_sum | 42.286 | 43.636 | -3.1% | 1.1% | 1.9% | 800400000 |
| table/insert_remove | 7.218 | 27.810 | -74.0% | 2.8% | 1.4% | 360018000200000 |
| table/new | 18.677 | 18.671 | +0.0% | 1.0% | 0.2% | 200000010000000 |
| table/new_var | 0.557 | 26.749 | -97.9% | 1.6% | 2.0% | 180000300000 |
| table/reuse | 23.711 | 23.783 | -0.3% | 2.1% | 2.0% | 14403600000 |
| unpack/spread | 22.434 | 22.428 | +0.0% | 1.3% | 1.6% | 1500057000000 |
| unpack/window | 23.512 | 23.513 | -0.0% | 0.2% | 0.9% | 2941096200000 |


## Phase 79: leaner `match()` tails, literal pre-dispatch and class-item dispatch (2026-12-21)

`match()`'s per-call overhead still dominated the text macro after phase 78.
Three changes target it without changing pattern semantics:

* `end_capture()` fast-finishes when the capture closes at end of pattern
  (`*p == '\0'`) or immediately before a final `$` anchor, avoiding the
  recursive `match()` call for those two common tails. The fast path is
  guarded by `depth < LJ_MAX_XLEVEL`, so the depth-limit error at the boundary
  still goes through the recursive call. On a failing final `$` it restores
  `capture[l].len = CAP_UNFINISHED` and `pending = l` exactly as the recursive
  failure undo did.
* `match()` consumes a run of unquantified plain literal items before the item
  dispatch switch, using the existing `str_lit_bits` byte table and checking
  the following quantifier bit before entering. Literal-heavy patterns skip
  the switch/quantifier checks for their first item; after the switch, the
  existing default-case literal loop now jumps straight to `dispatch` when it
  hits a special or quantified item instead of re-testing the literal
  pre-check.
* Compiled class dispatch (`%class` and `[...]`) defers the
  `bclass_ismatch()` subject test to the `?`, `+` and default cases that need
  it, instead of computing `m` before every switch on `ep`; `*` and `-`
  expand without touching the subject test.

Rejected/layout-sensitive variants screened on the targeted pattern macro and
full suite: skipping recursive `match()` calls for empty tails inside
`max_expand`/`bclass_expand`/`bclass_min_expand`/`min_expand` was ~1-2% slower
on `pattern/gsub`; forcing `bclass_max_expand` inline regressed `pattern/gmatch`
~1%; splitting `bclass_slot()`'s lookup out of line regressed `gmatch` ~1%; a
full rewrite that duplicated the literal loop into a shared `compiled` dispatch
path regressed `gmatch` ~1-2%. The retained variant keeps the two existing
dispatch points lean and the class lookup inline.

### Targeted A/B (clean HEAD `462f983` vs candidate)

Full-suite A/B: three interleaved `RUNS=5` reports per build at equal-length
29-byte paths (`/tmp/opencode/p79/base/luajit` vs
`/tmp/opencode/p79/new/luajit`, core 1). Candidate/base total changes per round
are +0.210%, -1.404% and -0.458% (2/3 faster; per-row round geomeans +0.273%,
-1.349% and -0.581%). The median-of-three per-row geometric mean is **-0.474%**
(0.9953), totals 1368.068 -> 1362.251 ms (-0.425%), median absolute delta
0.752%, 66/103 within ±1%, 97/103 within ±2% and 66/103 rows faster. The
changed rows are `pattern/gmatch` **-1.81%** (7.292 -> 7.160 ms),
`pattern/gsub` **-3.21%** (6.328 -> 6.125 ms) and `pattern/match` **-1.62%**
(5.119 -> 5.036 ms). The other largest movements are layout/host noise
(`refl/getmetatable` -6.00% and `table/concat_num` -5.86%, both unrelated to
pattern matching; the next largest are `strops/upper` -2.64% and
`buffer/encbuf` -2.38%). All 103 checksums and all 24 per-file `-jv`
trace/abort tables are identical between baseline and candidate in every
report pair (304 traces, 0 aborts per report, 24 files).

Seven interleaved `RUNS=15` targeted `pattern.lua` report pairs under the same
pinning (alternating build order each pair) read `pattern/gmatch` 7.005 ->
6.851 ms (**-2.20%** median delta, paired median -2.54%, 7/7 pairs faster,
range -6.12%..-1.04%), `pattern/gsub` 6.150 -> 5.901 ms (**-4.05%**, paired
-3.10%, 7/7, range -5.93%..-0.47%) and `pattern/match` 4.964 -> 4.849 ms
(**-2.32%**, paired -1.47%, 6/7, range -6.00%..+1.30%).

### Deterministic checks and regression test

* New `test/regression/tests/test_pattern_match_tail.lua` (45 assertions)
  covers capture chains closing at end-of-pattern, captures before a final `$`
  including failed-anchor undo and greedy backtracking, literal runs across
  quantifier/capture/class/anchor boundaries, and the `LJ_MAX_XLEVEL` depth
  error; it passes on both clean HEAD and candidate. The existing
  `test/pattern*.lua`, `test_pattern_literal_run.lua`,
  `test_pattern_prefix_cache.lua`, `test_pattern_gsub_setup.lua` and
  `test_capture_tracking.lua` files also pass on both.
* The deterministic differential probe `/tmp/opencode/p79/fuzz.lua` runs
  80,222 match/find/gmatch/gsub cases (random patterns, capture/tail probes
  and depth-boundary patterns) and produces byte-identical 1,495,830-byte
  output on baseline and candidate (SHA-256
  `9857814296479e744c4e2eebac23a425aa23921803aedbd7915405b52609d5b0` on both).
* Direct `-jv /tmp/opencode/p79/det_probe.lua` produces the same eight-trace
  list with 0 aborts and checksum `370027 0 0` on both builds. Normalized
  `-jdump=i` output (addresses and numeric immediates masked; 143 trace/IR
  lines) is identical between baseline and candidate.
* `./check.sh` exits 0: 88 regression files, unit suite, external corpus
  504/508 with 4 known failures.


## Upstream comparison, phase 79 refresh (2026-12-21)

Phase-79 refresh of the tree after the `match()` overhead change. Pristine
upstream `b82d612` (the vendored commit) was cloned and built with plain
`make`; both release builds were installed with their own `jit/` directories
at equal-length 29-byte paths (`/tmp/opencode/p79/ab/F/luajit` and
`/tmp/opencode/p79/ab/U/luajit`). `bench/run_bench.sh` (`RUNS=5`, all 24 files,
103 benchmarks) ran five interleaved rounds per build under
`setarch x86_64 -R taskset -c 1`, alternating the build order each round; each
cell is the median of that build's five report medians at 3-decimal
resolution, and `spread` is the build's own max-min over the five medians as a
percentage of its median. All 103 checksums matched in all 10 reports and
neither build recorded an abort.

### Result

- All **103 benchmarks produced the same checksum** on both builds in all 10 reports.
- Geometric mean of ours/upstream: **0.7458 (-25.42%)**.
- Median |delta|: **3.451%**; 31/103 within ±1%, 45/103 within ±2%.
- Total of the 103 medians: 1316.198 ms vs upstream 1608.614 ms (-18.18%).
- The `-jv` trace counts are identical for all 24 benchmark files except
  `strfast.lua` (ours 14 vs upstream 13 in all five rounds). Neither build
  recorded an abort in any of the 10 reports. Over five rounds ours records
  1520 traces vs upstream 1515.

This refresh reads 0.7458 (-25.42%) versus phase 78's 0.7449 (-25.51%) and
the post-phase-77 discovery refresh's 0.7423 (-25.77%). The host was noisier
this run: spreads reach 10.3% on our side and 47.6% upstream (`raw/access`),
so median |delta| is 3.451% with only 31/103 within ±1% and 45/103 within
±2% (68/103 rows faster); the absolute totals (1316 vs 1609 ms) are lower than
phase 78's 2147/2614 ms because the host was faster. The large cumulative gaps
remain `table/new_var` -97.5%, `strfast/rep` -96.5%, `strfast/rep_sep` -95.4%,
`table/insert_remove` -81.1%, `table/concat_num` -72.6%,
`table/concat_sepnum` -68.8%, `table/concat_bounds` -68.2%,
`ffi/copy_str` -67.4%, `math/ldexp` -66.9%, `pattern/match` -61.1% (4.873 vs
12.528 ms), `algorithms/comparator_sort` -59.7%, `bit/shift` -58.4%,
`conv/tostring` -50.5%, `cdata/divmod` -49.6%, `string/format` -48.7%,
`math/clamp` -47.9%, `bit/hex` -47.1%, `pattern/gsub` -46.8% (5.980 vs
11.237 ms), `conv/tonumber` -45.7%, `buffer/set` -44.4%, `bit64/tohex`
-43.7%, `conv/tostring_kinds` -41.0%, `buffer/codec` -40.0%, `strfast/sub`
-38.3%, `pattern/gmatch` -37.8% (6.893 vs 11.081 ms) and `fmt/int` -35.2%.
The largest positive row is again the memory-copy canary `ffi/memcpy` +21.5%
(12.462 vs 10.257 ms, 4.3%/4.5% spreads), which read -0.3% in the
post-phase-77 refresh and phases 78-79 did not touch FFI code; the next
positive rows are `coroutine/wrap` +8.2% (14.054 vs 12.992 ms, 5.8%/5.7%),
`buffer/encbuf` +5.6% (15.809 vs 14.974 ms, 2.9%/4.8%), `buffer/ref` +4.6%,
`buffer/skip` +3.7%, `bit64/shift` +3.6%, `buffer/put` +3.5%, `oop/chain`
+3.5%, `oop/method` +3.1%, `call/pcall` +2.7%, `bit64/mix`/`raw/equal` +2.4%
and `table/alloc_sum` +1.9%; remaining positive rows are <=1.8%. `buffer/putf`
is -11.7% (13.085 vs 14.827 ms, 2.6%/5.5%), `iter/next` +0.1% (13.401 vs
13.389 ms, 1.4%/6.3%) and `algorithms/sieve` +0.8% (23.050 vs 22.863 ms,
4.6%/8.9%). Host spreads were wide this time: ours `io/write` 10.3%,
`coroutine/resume` 8.8%, `algorithms/matmul` 8.0%, `io/flush` 7.0%,
`fmt/str` 6.7%, `table/new_var` 6.5% and `string/find` 6.3%; upstream
`raw/access` 47.6%, `ffi/string` 16.7%, `raw/equal` 16.2%, `io/write` 11.6%,
`algorithms/sieve` 8.9%, `refl/getmetatable` 8.5% and `pattern/gsub` 7.6%;
medians are taken over the five rounds.

| Benchmark | Ours (ms) | Upstream (ms) | Delta | Ours spread | Upstream spread | Checksum |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| algorithms/comparator_sort | 5.260 | 13.052 | -59.7% | 5.2% | 3.5% | 963484782 |
| algorithms/fib | 17.097 | 17.133 | -0.2% | 5.0% | 4.3% | 25000000 |
| algorithms/matmul | 7.239 | 7.342 | -1.4% | 8.0% | 4.3% | 5212 |
| algorithms/quicksort | 12.503 | 12.591 | -0.7% | 5.3% | 5.6% | 106426113807872 |
| algorithms/search | 19.825 | 19.890 | -0.3% | 4.9% | 4.2% | 59994 |
| algorithms/sieve | 23.050 | 22.863 | +0.8% | 4.6% | 8.9% | 216816 |
| bit/hex | 10.678 | 20.195 | -47.1% | 4.1% | 5.9% | 54308910816 |
| bit/mix | 16.369 | 16.586 | -1.3% | 5.0% | 6.6% | 343364547264 |
| bit/shift | 7.608 | 18.277 | -58.4% | 5.7% | 6.0% | 126242226395 |
| bit64/mix | 18.375 | 17.946 | +2.4% | 5.1% | 6.0% | 37665272586475 |
| bit64/shift | 18.844 | 18.195 | +3.6% | 5.5% | 5.8% | 225781289535667 |
| bit64/tohex | 11.805 | 20.977 | -43.7% | 6.0% | 6.9% | 31621301 |
| buffer/codec | 10.756 | 17.936 | -40.0% | 3.3% | 5.6% | 2565920000 |
| buffer/encbuf | 15.809 | 14.974 | +5.6% | 2.9% | 4.8% | 5002000000 |
| buffer/get | 13.586 | 16.722 | -18.8% | 2.0% | 6.6% | 412000000 |
| buffer/put | 15.748 | 15.217 | +3.5% | 1.9% | 5.4% | 26178776000 |
| buffer/putf | 13.085 | 14.827 | -11.7% | 2.6% | 5.5% | 3608759000 |
| buffer/ref | 22.596 | 21.596 | +4.6% | 2.0% | 4.2% | 337941120 |
| buffer/reserve | 17.682 | 18.991 | -6.9% | 1.6% | 7.5% | 7200012000000 |
| buffer/set | 9.512 | 17.106 | -44.4% | 1.7% | 4.6% | 285525000 |
| buffer/skip | 18.753 | 18.088 | +3.7% | 5.3% | 5.7% | 31992000000 |
| call/assert | 14.059 | 13.898 | +1.2% | 4.6% | 4.3% | 6480032400000 |
| call/pcall | 10.858 | 10.574 | +2.7% | 3.8% | 4.7% | 23520016800000 |
| call/tailcall | 9.081 | 9.037 | +0.5% | 4.8% | 4.2% | 8640007200000 |
| call/vararg | 12.430 | 12.318 | +0.9% | 3.0% | 3.8% | 46080144000000 |
| call/xpcall | 15.431 | 15.177 | +1.7% | 2.4% | 4.0% | 84000000 |
| cdata/arith | 13.376 | 13.394 | -0.1% | 1.7% | 4.3% | 256467208000000 |
| cdata/divmod | 9.886 | 19.628 | -49.6% | 2.4% | 4.0% | 23497125644211 |
| cdata/tonumber | 17.810 | 17.878 | -0.4% | 1.4% | 4.4% | 38388128 |
| closure/iterator | 13.746 | 13.507 | +1.8% | 2.3% | 4.0% | 17280014400000 |
| closure/upvalue | 11.237 | 11.097 | +1.3% | 1.1% | 4.0% | 24000000 |
| conv/tonumber | 11.525 | 21.207 | -45.7% | 3.5% | 3.0% | 450001500000 |
| conv/tostring | 9.738 | 19.663 | -50.5% | 3.0% | 4.8% | 1688895 |
| conv/tostring_kinds | 6.776 | 11.483 | -41.0% | 4.3% | 2.7% | 2012223 |
| coroutine/resume | 10.581 | 12.370 | -14.5% | 8.8% | 4.6% | 80000200000 |
| coroutine/wrap | 14.054 | 12.992 | +8.2% | 5.8% | 5.7% | 320000400000 |
| ffi/alloc | 13.441 | 13.449 | -0.1% | 4.4% | 4.1% | 2400024000000 |
| ffi/cast | 12.869 | 12.876 | -0.1% | 4.4% | 4.7% | 2000980000000 |
| ffi/copy | 9.820 | 9.896 | -0.8% | 5.3% | 5.0% | 386562440 |
| ffi/copy_big | 8.059 | 8.007 | +0.6% | 4.9% | 5.8% | 49330201 |
| ffi/copy_str | 4.628 | 14.190 | -67.4% | 4.8% | 4.7% | 461363675 |
| ffi/fill | 10.538 | 12.662 | -16.8% | 4.2% | 4.6% | 571492261 |
| ffi/fill_big | 6.090 | 6.576 | -7.4% | 5.4% | 4.5% | 50799146 |
| ffi/memcpy | 12.462 | 10.257 | +21.5% | 4.3% | 4.5% | 120 |
| ffi/string | 7.489 | 9.021 | -17.0% | 3.8% | 16.7% | 335750000 |
| ffi/struct_sum | 9.714 | 9.761 | -0.5% | 5.2% | 4.8% | 1200000000000 |
| ffi/typeof | 11.049 | 11.018 | +0.3% | 4.6% | 2.9% | 54000000 |
| ffi/xof | 10.976 | 11.078 | -0.9% | 4.1% | 3.8% | 192000000 |
| fmt/char | 13.603 | 15.416 | -11.8% | 5.0% | 3.3% | 133997300 |
| fmt/int | 10.728 | 16.545 | -35.2% | 4.5% | 5.9% | 4215240 |
| fmt/str | 10.844 | 11.822 | -8.3% | 6.7% | 3.7% | 18125000 |
| io/flush | 22.712 | 22.783 | -0.3% | 7.0% | 4.2% | 7200000 |
| io/write | 24.103 | 24.631 | -2.1% | 10.3% | 11.6% | 28800000 |
| iter/ipairs | 11.752 | 11.760 | -0.1% | 3.8% | 4.1% | 12500012500000 |
| iter/next | 13.401 | 13.389 | +0.1% | 1.4% | 6.3% | 64000800000 |
| iter/pairs | 12.932 | 12.994 | -0.5% | 3.5% | 5.5% | 400002000000 |
| math/clamp | 10.178 | 19.531 | -47.9% | 4.6% | 6.2% | 604800000 |
| math/ldexp | 5.574 | 16.828 | -66.9% | 5.4% | 6.1% | 920700000 |
| math/pow | 12.726 | 12.791 | -0.5% | 3.4% | 5.6% | 104857500000 |
| math/random | 16.236 | 16.200 | +0.2% | 3.7% | 5.2% | 2001687077 |
| math/round | 19.427 | 19.642 | -1.1% | 3.4% | 3.9% | 96000008000000 |
| math/sqrt | 22.046 | 21.995 | +0.2% | 1.6% | 5.4% | 5329332000 |
| numeric/bit_mix | 17.480 | 17.477 | +0.0% | 4.4% | 5.2% | 377065184 |
| numeric/float_mix | 10.549 | 10.401 | +1.4% | 2.4% | 4.3% | 125000011250000 |
| numeric/int_sum | 13.189 | 13.093 | +0.7% | 3.1% | 5.4% | 400000020000000 |
| oop/arith | 15.651 | 15.385 | +1.7% | 4.1% | 3.6% | 16800000 |
| oop/chain | 8.394 | 8.114 | +3.5% | 4.4% | 1.8% | 60000000 |
| oop/method | 10.666 | 10.343 | +3.1% | 4.3% | 3.0% | 46080028800000 |
| pattern/gmatch | 6.893 | 11.081 | -37.8% | 3.9% | 7.2% | 1200000 |
| pattern/gsub | 5.980 | 11.237 | -46.8% | 2.1% | 7.6% | 1011850 |
| pattern/match | 4.873 | 12.528 | -61.1% | 2.8% | 5.5% | 432700 |
| raw/access | 11.860 | 11.740 | +1.0% | 6.0% | 47.6% | 156000000 |
| raw/equal | 11.906 | 11.632 | +2.4% | 5.2% | 16.2% | 1500000 |
| refl/debug_getmetatable | 14.493 | 14.571 | -0.5% | 4.4% | 3.6% | 21000000 |
| refl/getfenv | 23.057 | 23.407 | -1.5% | 5.9% | 4.3% | 10000110000000 |
| refl/getmetatable | 14.878 | 14.670 | +1.4% | 4.7% | 8.5% | 70000000 |
| refl/setmetatable | 13.993 | 13.987 | +0.0% | 4.7% | 4.2% | 72000042000000 |
| refl/type | 21.411 | 22.483 | -4.8% | 5.3% | 5.3% | 12000000 |
| strfast/byte | 18.988 | 19.440 | -2.3% | 4.3% | 3.9% | 2970000000 |
| strfast/byte_neg | 14.897 | 15.675 | -5.0% | 4.2% | 4.5% | 2376000000 |
| strfast/bytes | 15.130 | 16.050 | -5.7% | 4.4% | 5.2% | 2375992872 |
| strfast/char | 13.255 | 17.644 | -24.9% | 4.0% | 3.1% | 253499944 |
| strfast/rep | 0.753 | 21.481 | -96.5% | 4.1% | 4.4% | 20400000 |
| strfast/rep_sep | 0.533 | 11.605 | -95.4% | 4.5% | 4.3% | 12250000 |
| strfast/sub | 11.885 | 19.248 | -38.3% | 4.3% | 6.8% | 311999980 |
| string/concat | 12.515 | 14.867 | -15.8% | 5.0% | 3.2% | 4735200 |
| string/find | 10.707 | 10.729 | -0.2% | 6.3% | 1.5% | 12000000 |
| string/format | 8.566 | 16.687 | -48.7% | 5.6% | 2.0% | 3866680 |
| strops/lower | 15.788 | 18.034 | -12.5% | 5.8% | 6.5% | 275400000 |
| strops/reverse | 14.751 | 16.457 | -10.4% | 6.1% | 6.3% | 232800000 |
| strops/upper | 15.665 | 17.984 | -12.9% | 4.1% | 6.2% | 198600000 |
| table/alloc_sum | 25.522 | 25.034 | +1.9% | 4.4% | 3.4% | 2000040000000 |
| table/array_sum | 14.141 | 14.076 | +0.5% | 5.6% | 1.9% | 200010000000 |
| table/concat_bounds | 6.445 | 20.247 | -68.2% | 5.7% | 2.4% | 8710800 |
| table/concat_num | 6.894 | 25.154 | -72.6% | 5.2% | 3.7% | 8933580 |
| table/concat_sepnum | 6.308 | 20.237 | -68.8% | 4.5% | 3.4% | 8711440 |
| table/hash_sum | 25.297 | 28.848 | -12.3% | 5.3% | 6.3% | 800400000 |
| table/insert_remove | 4.622 | 24.398 | -81.1% | 5.5% | 5.3% | 360018000200000 |
| table/new | 12.564 | 12.558 | +0.0% | 3.9% | 2.0% | 200000010000000 |
| table/new_var | 0.383 | 15.106 | -97.5% | 6.5% | 4.8% | 180000300000 |
| table/reuse | 14.366 | 14.451 | -0.6% | 5.2% | 3.1% | 14403600000 |
| unpack/spread | 16.957 | 16.713 | +1.5% | 3.5% | 3.7% | 1500057000000 |
| unpack/window | 13.828 | 13.897 | -0.5% | 4.9% | 4.5% | 2941096200000 |

## Phase 80: word-wise `string.lower`/`upper`/`reverse` transforms with 4-byte stores matching intern loads (2026-12-21)

The phase-73/79 intern leaf made the `lj_str_new()` cache hit a small
word-loading path, but `bench/strops.lua` still spent 57.6% of its samples in
`lj_str_new` and only 5-6% in the transforms themselves. The reason is store
forwarding, not hashing: the transforms wrote their result into the buffer
one byte at a time, and the trace then immediately formed the string through
`IR_BUFSTR` -> `lj_str_new()`, whose first act is two 4-byte payload loads
(`lo = lj_getu32(str)` and `hi = lj_getu32(str+len-4)` for the cache
signature and validation). Every such load was blocked behind pending
byte stores.

`src/lj_buf.c` now emits word stores whose offsets and width match those
loads:

* `lj_buf_putstr_lower()` and `lj_buf_putstr_upper()` use a shared
  `buf_case_str()` on x86/x64 for lengths >= 8. Each 4-byte chunk is
  converted in SSE2 lanes (`_mm_sub_epi8` by `0x41`/`0x61`, unsigned `<= 25`
  range mask via `_mm_min_epu8`/`_mm_cmpeq_epi8`, then `+0x20` for lower or
  `-0x20` for upper), so only ASCII `A-Z`/`a-z` move and every other byte is
  untouched. The loop steps by 4 bytes and finishes with an overlapping
  4-byte store at `len-4`. Short strings keep the scalar byte loop.
* `lj_buf_putstr_reverse()` for lengths >= 8 mirrors 4-byte chunks from the
  end (`lj_bswap(lj_getu32(...))`) into forward 4-byte stores and uses the
  same overlapping `len-4` tail store. Short strings keep the byte loop.
* Non-x86/x64 targets compile the original byte loops unchanged. No hash,
  `sid`, intern-table chain, GC-bit or allocation behavior changes; the
  transform functions still produce the same byte-identical Lua strings.

The 4-byte width is deliberate: an earlier reverse variant using 8-byte
stores measured only **-5.5%** on `strops/reverse` because its overlapping
8-byte tail stores straddled the intern reader's 4-byte first/last loads and
still stalled forwarding. Matching the reader's 4-byte loads and offsets
turns both initial loads into exact-store forwards; the resulting `lo`/`hi`
also satisfy the cached-string compare, so the whole transform+intern sequence
drops by half. `.text` grows by 504 bytes (634399 -> 634903).

### Targeted A/B (clean HEAD vs candidate)

Baseline is clean HEAD (`fdaa568`, same `src/` as phase-79 commit
`9f8449c`, saved at `/tmp/opencode/p80/base/luajit`) and candidate at
`/tmp/opencode/p80/cand/luajit`, both 29-byte paths with sibling `jit/`
directories. Five interleaved `RUNS=5` pairs of `bench/run_bench.sh
strops.lua` ran under `setarch x86_64 -R taskset -c 2`, alternating build
order each pair; all checksums matched on every pair (`275400000`,
`232800000`, `198600000`).

| Workload | Baseline | Phase 80 | Delta | Paired median | Faster |
| --- | ---: | ---: | ---: | ---: | ---: |
| `strops/lower` (5 pairs) | 20.390 ms | 10.210 ms | **-49.93%** | -49.92% | 5/5 |
| `strops/reverse` (5 pairs) | 19.281 ms | 9.582 ms | **-50.30%** | -50.28% | 5/5 |
| `strops/upper` (5 pairs) | 20.407 ms | 10.166 ms | **-50.18%** | -50.12% | 5/5 |

### Full-suite A/B

Three interleaved `RUNS=5` full-suite reports per build at the same 29-byte
paths (`/tmp/opencode/p80/fs_{1,2,3}_{base,cand}.md`). All 103 checksums match
in all six reports and the 24-file `-jv` trace/abort tables are byte-identical
(304 traces, 0 aborts per report on both builds). Per-round geometric means
are **-1.885%**, **-2.071%** and **-2.118%** (all three rounds faster; totals
-1.521%, -1.790% and -1.727%). The median-of-three per-row geometric mean is
**-1.991%** (totals of medians 1815.268 -> 1785.601 ms, -1.634%; median
absolute delta 0.065%, 91/103 within ±1%, 97/103 within ±2%, 48/103 rows
faster). The only systematic moves are `strops/reverse` -50.54%,
`strops/upper` -49.91% and `strops/lower` -49.81%; the next largest
negative rows are noise (`table/insert_remove` -4.42%, `algorithms/sieve`
-1.57%, `pattern/gsub` -1.42%) and the next positive rows are also noise
(`fmt/str` +3.64%, `buffer/putf` +2.56%, `table/concat_bounds` +1.92%),
confirming the change is confined to the three string-transform rows.

### Deterministic checks and regression test

* New `test/regression/tests/test_strtransform_words.lua` (422 assertions)
  checks exact byte output of all three transforms on lengths 0..100 around
  the 8-byte word-loop boundary, all 256 byte values and selected uniform
  bytes, embedded NULs, interned repeat identity, and interpreter/JIT parity
  through runtime word-table loops; it passes on both baseline and candidate.
  The existing `test_strops.lua` also passes on both. Regression suite is now
  90 files.
* All six full-suite reports have identical per-file `-jv` trace/abort tables
  (304 traces, 0 aborts each). Direct `-jv` on `bench/strops.lua` and on
  `/tmp/opencode/p80/dump_probe.lua` produces identical stderr trace lists
  (3 and 1 trace lines) and matching output checksums (`275400000/232800000/198600000`
  and `119650`) on both builds.
* Normalized `-jdump=i` output of `/tmp/opencode/p80/dump_probe.lua` (117
  lines; heap addresses and intern-table bucket numbers masked) is identical
  between baseline and candidate; both print checksum `119650`.
* `./check.sh` exits 0: 90 regression files, 101-assertion unit suite,
  external corpus 504/508 with the 4 known failures.

## Upstream comparison, phase 80 refresh (2026-12-21)

Phase-80 refresh of the tree after the word-wise string-transform change.
Pristine upstream `b82d612` (the vendored commit) was cloned and built with
plain `make`; both release builds were installed with their own `jit/`
directories at equal-length 29-byte paths (`/tmp/opencode/p80/ab/A/luajit` and
`/tmp/opencode/p80/ab/U/luajit`). `bench/run_bench.sh` (`RUNS=5`, all 24 files,
103 benchmarks) ran five interleaved rounds per build under
`setarch x86_64 -R taskset -c 2`, alternating the build order each round; each
cell is the median of that build's five report medians at 3-decimal
resolution, and `spread` is the build's own max-min over the five medians as a
percentage of its median. All 103 checksums matched in all 10 reports and
neither build recorded an abort.

### Result

- All **103 benchmarks produced the same checksum** on both builds in all 10 reports.
- Geometric mean of ours/upstream: **0.7333 (-26.67%)**.
- Median |delta|: **1.319%**; 50/103 within ±1%, 54/103 within ±2%.
- Total of the 103 medians: 1786.318 ms vs upstream 2186.710 ms (-18.31%).
- The `-jv` trace counts are identical for all 24 benchmark files except
  `strfast.lua` (ours 14 vs upstream 13 all five rounds), `algorithms.lua`
  (ours 71 vs upstream 69 in round 4 only; 71 vs 71 in the other four) and
  `raw.lua` (ours 13 vs upstream 12 in round 5 only; 13 vs 13 in the other
  four). Neither build recorded an abort in any of the 10 reports. Over five
  rounds ours records 1520 traces vs upstream 1512.

This refresh reads 0.7333 (-26.67%) versus phase 79's 0.7458 (-25.42%). The
step is the three phase-80 rows: `strops/lower`/`upper`/`reverse` now read
-53.8%/-54.0%/-54.4% (10.217 vs 22.092, 10.167 vs 22.098 and 9.605 vs 21.070
ms, spreads 0.4%/0.1%, 0.3%/0.4% and 0.8%/0.5%) instead of phase 79's
-12.5%/-12.9%/-10.4%. That matches the same-runner A/B's -1.99% full-suite
geomean; the remaining rows are unchanged within host noise. The large
cumulative gaps remain `table/new_var` -97.5%, `strfast/rep` -96.2%,
`strfast/rep_sep` -95.5%, `table/insert_remove` -77.2%,
`table/concat_num` -72.2%, `table/concat_sepnum` -66.9%,
`table/concat_bounds` -65.7%, `ffi/copy_str` -64.9%, `math/ldexp` -64.0%,
`pattern/match` -62.5% (5.659 vs 15.091 ms), `algorithms/comparator_sort`
-58.8%, `strops/reverse` -54.4%, `strops/upper` -54.0%, `strops/lower` -53.8%,
`bit/shift` -51.6%, `math/clamp` -50.4%, `cdata/divmod` -50.0%,
`conv/tostring` -48.8%, `string/format` -47.7%, `bit/hex` -46.7%,
`pattern/gsub` -46.6% (8.259 vs 15.454 ms), `conv/tonumber` -45.2% and
`bit64/tohex` -43.6%. The largest positive row is again the memory-copy
canary `ffi/memcpy` +40.3% (25.147 vs 17.927 ms, 2.5%/0.3% spreads); the phase
80 base-vs-candidate full-suite A/B read 25.111 -> 25.095 ms on that row and
none of the change touches FFI, so it is the same host/layout anomaly seen in
the earlier refreshes. The next positive rows are `buffer/encbuf` +5.3%
(20.783 vs 19.744 ms, 2.2%/1.2%), `algorithms/matmul` +5.0% (14.315 vs
13.629 ms, 8.8%/2.0%), `iter/next` +1.3% (16.593 vs 16.377 ms, 0.4%/0.3%),
`algorithms/sieve` +1.1% (27.451 vs 27.149 ms, 3.1%/1.9%),
`algorithms/quicksort` +0.4%, `coroutine/wrap` +0.3% and `call/vararg` +0.2%;
remaining positive rows are <=0.1%. `buffer/putf` is -12.0% (18.208 vs 20.699
ms, 0.9%/0.4%), `buffer/put` -9.7% (18.379 vs 20.345 ms, 0.2%/0.3%) and
`ffi/copy_big` is +0.0% with upstream spread 5.5%. The widest spreads this
time are ours `refl/getmetatable` 12.0%, `strfast/rep_sep` 11.0%,
`algorithms/matmul` 8.8%, `pattern/match` 8.3%, `table/concat_bounds` 4.3%,
`coroutine/resume` 3.3%, `algorithms/sieve` 3.1% and `ffi/memcpy` 2.5%;
upstream `refl/getmetatable` 9.2%, `coroutine/resume` 9.0%, `buffer/codec`
8.2%, `buffer/reserve` 5.7%, `ffi/copy_big` 5.5%, `string/concat` 2.4%,
`algorithms/matmul` 2.0% and `algorithms/sieve` 1.9%; medians are taken over
the five rounds.

| Benchmark | Ours (ms) | Upstream (ms) | Delta | Ours spread | Upstream spread | Checksum |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| algorithms/comparator_sort | 7.068 | 17.149 | -58.8% | 2.4% | 1.7% | 963484782 |
| algorithms/fib | 31.883 | 31.931 | -0.2% | 0.3% | 0.2% | 25000000 |
| algorithms/matmul | 14.315 | 13.629 | +5.0% | 8.8% | 2.0% | 5212 |
| algorithms/quicksort | 15.366 | 15.312 | +0.4% | 0.4% | 0.7% | 106426113807872 |
| algorithms/search | 21.550 | 21.536 | +0.1% | 0.1% | 0.4% | 59994 |
| algorithms/sieve | 27.451 | 27.149 | +1.1% | 3.1% | 1.9% | 216816 |
| bit/hex | 12.466 | 23.397 | -46.7% | 0.5% | 0.9% | 54308910816 |
| bit/mix | 25.766 | 25.765 | +0.0% | 0.2% | 0.2% | 343364547264 |
| bit/shift | 11.084 | 22.900 | -51.6% | 1.2% | 0.2% | 126242226395 |
| bit64/mix | 24.541 | 24.545 | -0.0% | 0.0% | 0.1% | 37665272586475 |
| bit64/shift | 24.812 | 24.777 | +0.1% | 0.4% | 0.8% | 225781289535667 |
| bit64/tohex | 14.254 | 25.270 | -43.6% | 0.5% | 0.5% | 31621301 |
| buffer/codec | 13.831 | 22.275 | -37.9% | 0.5% | 8.2% | 2565920000 |
| buffer/encbuf | 20.783 | 19.744 | +5.3% | 2.2% | 1.2% | 5002000000 |
| buffer/get | 16.582 | 26.485 | -37.4% | 0.1% | 0.3% | 412000000 |
| buffer/put | 18.379 | 20.345 | -9.7% | 0.2% | 0.3% | 26178776000 |
| buffer/putf | 18.208 | 20.699 | -12.0% | 0.9% | 0.4% | 3608759000 |
| buffer/ref | 28.061 | 28.045 | +0.1% | 0.9% | 1.0% | 337941120 |
| buffer/reserve | 20.559 | 28.792 | -28.6% | 0.5% | 5.7% | 7200012000000 |
| buffer/set | 14.541 | 24.546 | -40.8% | 0.5% | 1.0% | 285525000 |
| buffer/skip | 17.606 | 17.639 | -0.2% | 0.1% | 0.3% | 31992000000 |
| call/assert | 17.668 | 17.671 | -0.0% | 0.0% | 0.1% | 6480032400000 |
| call/pcall | 14.273 | 14.288 | -0.1% | 0.7% | 1.0% | 23520016800000 |
| call/tailcall | 14.843 | 14.831 | +0.1% | 0.5% | 0.8% | 8640007200000 |
| call/vararg | 18.371 | 18.338 | +0.2% | 0.4% | 0.1% | 46080144000000 |
| call/xpcall | 20.190 | 20.178 | +0.1% | 0.1% | 0.0% | 84000000 |
| cdata/arith | 18.396 | 18.497 | -0.5% | 0.2% | 0.3% | 256467208000000 |
| cdata/divmod | 11.473 | 22.935 | -50.0% | 0.3% | 0.1% | 23497125644211 |
| cdata/tonumber | 21.826 | 21.824 | +0.0% | 0.1% | 0.1% | 38388128 |
| closure/iterator | 15.794 | 15.822 | -0.2% | 0.2% | 0.4% | 17280014400000 |
| closure/upvalue | 19.665 | 19.658 | +0.0% | 0.1% | 0.2% | 24000000 |
| conv/tonumber | 13.771 | 25.151 | -45.2% | 1.0% | 0.4% | 450001500000 |
| conv/tostring | 11.472 | 22.385 | -48.8% | 0.6% | 0.4% | 1688895 |
| conv/tostring_kinds | 8.744 | 14.240 | -38.6% | 0.9% | 0.4% | 2012223 |
| coroutine/resume | 17.406 | 18.174 | -4.2% | 3.3% | 9.0% | 80000200000 |
| coroutine/wrap | 18.171 | 18.123 | +0.3% | 1.5% | 1.2% | 320000400000 |
| ffi/alloc | 19.632 | 19.626 | +0.0% | 0.1% | 0.1% | 2400024000000 |
| ffi/cast | 16.777 | 16.765 | +0.1% | 0.1% | 0.1% | 2000980000000 |
| ffi/copy | 16.124 | 16.165 | -0.3% | 0.2% | 0.7% | 386562440 |
| ffi/copy_big | 15.649 | 15.673 | -0.2% | 0.7% | 5.5% | 49330201 |
| ffi/copy_str | 5.744 | 16.369 | -64.9% | 0.3% | 0.1% | 461363675 |
| ffi/fill | 12.827 | 16.496 | -22.2% | 0.2% | 0.4% | 571492261 |
| ffi/fill_big | 14.083 | 15.527 | -9.3% | 0.2% | 0.9% | 50799146 |
| ffi/memcpy | 25.147 | 17.927 | +40.3% | 2.5% | 0.3% | 120 |
| ffi/string | 9.829 | 13.655 | -28.0% | 0.3% | 1.1% | 335750000 |
| ffi/struct_sum | 15.765 | 15.779 | -0.1% | 0.3% | 0.3% | 1200000000000 |
| ffi/typeof | 19.633 | 19.635 | -0.0% | 0.1% | 0.1% | 54000000 |
| ffi/xof | 19.638 | 19.632 | +0.0% | 0.1% | 0.0% | 192000000 |
| fmt/char | 18.230 | 19.962 | -8.7% | 0.3% | 1.3% | 133997300 |
| fmt/int | 13.431 | 20.876 | -35.7% | 0.3% | 0.3% | 4215240 |
| fmt/str | 18.291 | 18.833 | -2.9% | 1.2% | 0.2% | 18125000 |
| io/flush | 39.301 | 39.322 | -0.1% | 0.2% | 0.2% | 7200000 |
| io/write | 38.518 | 38.530 | -0.0% | 0.2% | 0.3% | 28800000 |
| iter/ipairs | 20.536 | 20.537 | -0.0% | 0.2% | 0.3% | 12500012500000 |
| iter/next | 16.593 | 16.377 | +1.3% | 0.4% | 0.3% | 64000800000 |
| iter/pairs | 17.572 | 17.599 | -0.2% | 0.2% | 0.5% | 400002000000 |
| math/clamp | 12.172 | 24.558 | -50.4% | 0.6% | 0.1% | 604800000 |
| math/ldexp | 7.076 | 19.647 | -64.0% | 0.6% | 0.2% | 920700000 |
| math/pow | 16.513 | 16.800 | -1.7% | 0.3% | 0.4% | 104857500000 |
| math/random | 15.722 | 15.759 | -0.2% | 0.6% | 1.1% | 2001687077 |
| math/round | 26.461 | 26.455 | +0.0% | 0.1% | 0.1% | 96000008000000 |
| math/sqrt | 29.652 | 29.652 | +0.0% | 0.0% | 0.2% | 5329332000 |
| numeric/bit_mix | 20.449 | 20.450 | -0.0% | 0.1% | 0.1% | 377065184 |
| numeric/float_mix | 19.088 | 19.096 | -0.0% | 0.2% | 0.1% | 125000011250000 |
| numeric/int_sum | 16.974 | 16.976 | -0.0% | 1.7% | 1.2% | 400000020000000 |
| oop/arith | 13.758 | 13.777 | -0.1% | 0.4% | 0.3% | 16800000 |
| oop/chain | 14.720 | 14.723 | -0.0% | 0.0% | 0.1% | 60000000 |
| oop/method | 15.721 | 15.720 | +0.0% | 0.1% | 0.1% | 46080028800000 |
| pattern/gmatch | 9.987 | 14.935 | -33.1% | 0.4% | 0.3% | 1200000 |
| pattern/gsub | 8.259 | 15.454 | -46.6% | 1.2% | 0.5% | 1011850 |
| pattern/match | 5.659 | 15.091 | -62.5% | 8.3% | 0.7% | 432700 |
| raw/access | 17.596 | 17.603 | -0.0% | 0.4% | 0.4% | 156000000 |
| raw/equal | 15.974 | 16.013 | -0.2% | 0.3% | 0.5% | 1500000 |
| refl/debug_getmetatable | 21.498 | 21.493 | +0.0% | 0.8% | 1.1% | 21000000 |
| refl/getfenv | 32.889 | 32.881 | +0.0% | 0.1% | 0.1% | 10000110000000 |
| refl/getmetatable | 22.641 | 22.721 | -0.4% | 12.0% | 9.2% | 70000000 |
| refl/setmetatable | 19.626 | 19.633 | -0.0% | 0.1% | 0.2% | 72000042000000 |
| refl/type | 31.278 | 31.878 | -1.9% | 0.4% | 0.4% | 12000000 |
| strfast/byte | 24.659 | 25.409 | -3.0% | 0.1% | 0.1% | 2970000000 |
| strfast/byte_neg | 23.009 | 23.786 | -3.3% | 0.2% | 0.1% | 2376000000 |
| strfast/bytes | 19.943 | 20.721 | -3.8% | 0.3% | 0.4% | 2375992872 |
| strfast/char | 20.522 | 22.105 | -7.2% | 0.1% | 0.5% | 253499944 |
| strfast/rep | 1.037 | 27.036 | -96.2% | 0.2% | 0.3% | 20400000 |
| strfast/rep_sep | 0.665 | 14.700 | -95.5% | 11.0% | 0.3% | 12250000 |
| strfast/sub | 17.472 | 27.874 | -37.3% | 1.5% | 1.1% | 311999980 |
| string/concat | 14.449 | 19.588 | -26.2% | 1.2% | 2.4% | 4735200 |
| string/find | 14.824 | 15.375 | -3.6% | 0.5% | 0.9% | 12000000 |
| string/format | 10.687 | 20.419 | -47.7% | 1.0% | 0.8% | 3866680 |
| strops/lower | 10.217 | 22.092 | -53.8% | 0.4% | 0.1% | 275400000 |
| strops/reverse | 9.605 | 21.070 | -54.4% | 0.8% | 0.5% | 232800000 |
| strops/upper | 10.167 | 22.098 | -54.0% | 0.3% | 0.4% | 198600000 |
| table/alloc_sum | 32.720 | 32.727 | -0.0% | 0.1% | 0.3% | 2000040000000 |
| table/array_sum | 24.728 | 24.781 | -0.2% | 0.2% | 0.1% | 200010000000 |
| table/concat_bounds | 9.724 | 28.359 | -65.7% | 4.3% | 0.3% | 8710800 |
| table/concat_num | 9.572 | 34.412 | -72.2% | 1.1% | 0.2% | 8933580 |
| table/concat_sepnum | 9.397 | 28.370 | -66.9% | 0.9% | 1.5% | 8711440 |
| table/hash_sum | 30.909 | 32.814 | -5.8% | 0.9% | 1.0% | 800400000 |
| table/insert_remove | 5.603 | 24.551 | -77.2% | 0.4% | 0.7% | 360018000200000 |
| table/new | 16.364 | 16.370 | -0.0% | 0.4% | 0.1% | 200000010000000 |
| table/new_var | 0.503 | 20.053 | -97.5% | 1.6% | 0.5% | 180000300000 |
| table/reuse | 21.080 | 21.085 | -0.0% | 0.1% | 0.2% | 14403600000 |
| unpack/spread | 19.645 | 19.653 | -0.0% | 0.2% | 0.1% | 1500057000000 |
| unpack/window | 20.615 | 20.617 | -0.0% | 0.1% | 0.1% | 2941096200000 |
