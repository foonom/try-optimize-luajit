# Vendored LuaJIT-test corpus

This directory is a vendored copy of `LuaJIT/LuaJIT-test-cleanup` (the only
public LuaJIT test corpus: `LuaJIT/LuaJIT-test` itself returns HTTP 404).

| Item | Value |
| --- | --- |
| Source | `https://github.com/LuaJIT/LuaJIT-test-cleanup` |
| Pinned commit | `014708bceb70550a3ab8d539cff14d9085ca9cb8` (2016-10-19, `master`) |
| Vendored | 2026-12-10 |
| Contents | the repository's `test/` subtree, unmodified (`index`, `test.lua`, `lang/`, `lib/`, `bc/`, `computations.lua`, `trace/`, `opt/`, plus the unindexed `misc/`, `src/`, `sysdep/`, `unportable/` helpers kept for completeness) |
| Not vendored | the repository's `bench/` subtree (this repo has its own `bench/`) |
| License | public domain / contributed test code, see `UPSTREAM-README` |

The corpus is unmodified except for the three files this wrapper adds
(`run.lua`, `gate.lua`, `known_failures.lua`) and `UPSTREAM-README` (the
original repository `README`, moved here so the corpus tree stays byte-identical
to upstream).

## How it is run

`./check.sh` executes `test/luajit-test/run.lua`, which shells out to the
corpus driver once:

```sh
./src/luajit test/luajit-test/test.lua --quiet   # what run.lua invokes
```

The driver selects 508 tests via `index`, honours the inline `do --- <name>
<tags>` metadata, and needs no network, no `$HOME` writes and no writable cwd.
The whole corpus takes ~0.3 s.

`--quiet` makes the driver print only failing tests, so `run.lua` can compare
the failing test names against `known_failures.lua` instead of relying on
positional test numbers. The gate fails when:

- a test outside the allowlist fails (new regression), or
- an allowlisted test starts passing (stale allowlist), or
- the number of tests changes (`EXPECTED_TESTS` in `run.lua`).

The output parsing and the allowlist verdict live in `gate.lua` (pure
functions, no IO) so they can be tested without running the corpus;
`test/regression/tests/test_luajit_test_gate.lua` does that and also drives the
real wrapper against fixture corpora through `--dir DIR` (corpus directory) and
`--expect N` (expected test count). Both options default to this directory and
the vendored 508 tests, so `./check.sh` runs the wrapper with no arguments.

## Known failures

Three `lib/contents.lua` cases describe LuaJIT 2.0 library contents and fail on
this tree on purpose, because the corpus was frozen in 2016: `math.mod` and
`string.gfind` were removed in LuaJIT 2.1 and `table.move` was added. Details
and the exact assertions are in `known_failures.lua`. Everything else (505
tests) passes, covering language semantics, the standard library, FFI, BC
dumps, trace recording (`trace/`) and the optimizer test corpus (`opt/`,
including `-O` passes such as sink/DSE/fold/fwd) under the real JIT.
