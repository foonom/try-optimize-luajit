# Benchmarks

Microbenchmarks for tracking LuaJIT performance and JIT diagnostics.

## Running

```sh
make
./bench/run_bench.sh                  # markdown report, median of 5 runs
RUNS=10 ./bench/run_bench.sh          # more samples
./bench/run_bench.sh numeric.lua      # only the named bench files
./bench/run_bench.sh --append BENCH_LOG.md
```

The script runs every `bench/*.lua` file with the freshly built `src/luajit`
(override with `LUAJIT=/path/to/luajit`; `-jv` then loads the version-matched
`jit/` modules that sit next to that binary, e.g. `LUAJIT=/other/build/src/luajit`
uses `/other/build/src/jit/`). Positional arguments select a subset
by file name (`algorithms.lua`, `bench/algorithms.lua`); an unknown name is an
error instead of a silent full run, which keeps single-file iteration honest.
The script also performs one `-jv` run per selected file to count successful
trace starts and aborted trace recordings (`[TRACE --- ...]` / `[ABORT ...]`).
Trace counts are informational; trace aborts are the primary diagnostic signal.

The `-jv` line format lives in `bench/lib/jv.lua`, which is shared with the
regression health gate (`test/regression/tests/test_bench_suite.lua`). It can
also be run as a script (`luajit bench/lib/jv.lua CAPTURED_OUTPUT`) to print
`traces`/`aborts`/`reason` rows for the shell harness, and it raises on a
diagnostic-shaped line it does not recognize, so a format change in
`src/jit/v.lua` cannot silently turn the reported counts (or the gate) into
zero.

## Writing a benchmark

Benchmarks use `bench/lib/bench.lua`, which warms up once, times one call, and
verifies a deterministic checksum:

```lua
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local b = dofile(dir .. "/lib/bench.lua")

local function work(n)
  local s = 0
  for i = 1, n do s = s + i end
  return s
end

b.run("example/sum", 5000050000, function() return work(100000) end)
```

Keep each timed workload around 15-30 ms on the reference machine so the
median is stable, and make the result depend on every loop so the JIT cannot
discard it.

When adding a benchmark, the checksum is initially unknown. Run it once in
discovery mode to print the actual value, then put that value into `b.run`:

```sh
BENCH_DISCOVER=1 ./src/luajit bench/example.lua
```

Discovery mode must not be used for baselines: normal runs fail on any checksum
mismatch.
