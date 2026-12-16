# LuaJIT `src/` Optimization Queue
Keep this file under 80 lines. Only add tasks that modify `src/`. Full
measurements, A/B tables and regression notes for every done item live in
`BENCH_LOG.md` (section per phase); this file only keeps the index.

## Done (one line + commit; details archived in `TASKS_OLD.md`)
- [x] Ph36-59: 24 string/buffer/format/pattern/JIT/GC/sort phases (`547fb0c`..`9ae0ee2`, details in `TASKS_OLD.md`)
- [x] Ph60: per-table `#t` border hint in `GCtab` (`78b09fd`)
- [x] Ph61: 4-wide intern-chain sweep batching, no per-chain budget test (`c916391`)
- [x] Ph62: compiled class descriptors for single tests, min-expand, default items and `%f` frontier (`de80b9c`)

## Queue
- [ ] Pattern call-setup/slot caching: make `ppfx_load()` hash-indexed instead of linearly scanning `PPfxSlot`s and validating source bytes on every `find`/`gmatch`/`gsub` call, store the resolved `PClassSlot` in the prefix cache, and seed `MatchState.pc_memo` from it (with class-slot validation on eviction) so repeated patterns skip `bclass_slot()` probing/byte compares and per-call `bclass_find_start`/`str_find_aux` setup (perf macro: ~9% C combined); add regression tests for cache hits, evictions and reused-address patterns.
- [ ] Direct-mapped intern hit cache in `lj_str_new()`: keep a small per-`global_State` hash-indexed cache of recent interned `(GCstr *, hash, len)` entries checked before the intern-table bucket/chain walk, invalidate the matching entry in `lj_str_recycle()` when a string is swept/reused, and preserve hash/sid/identity semantics exactly (perf: `lj_str_new` 17.5% macro / 11.5% suite C); test mixed hit/miss/churn with forced GC and intern identity.
- [ ] GC sweep/traverse latency: software-pipeline/prefetch the next `GCobj` in `gc_sweep()`/`gc_sweepstr()` and the next `Node` in `gc_traverse_tab()`'s array/hash loops, and split the common strong-table no-weak path so per-slot weak tests and type branches are hoisted (perf: GC sweep+propagate ~13% macro / ~4% suite); test GC-heavy churn with weak tables, finalizers and open upvalues, checking object counts and collected memory.
- [ ] Dense-array `table.concat` fast path in `lj_buf_puttab()`: iterate contiguous `arrayslot(t, i)` entries directly for the in-range array part (fall back to `lj_tab_getint()` for sparse/hash/boundary indices), hoist separator writes and reserve/grow the buffer in chunks instead of per-element `lj_buf_more()` (perf: `lj_buf_puttab` 1.5% macro / 2.3% suite); test dense+sparse+hole+negative-range equivalence and pin the concat checksums.
- [ ] Record upvalue-capturing `BC_FNEW` (phase 53 follow-up): add a trace-safe closure-creation path for FNEW bytecodes that capture enclosing function upvalues (e.g. a runtime helper/IRCALL that allocates `GCfuncL` and links captured open/closed upvalues correctly), extending phase 53 beyond upvalue-free closures so callback-creating loops stop aborting with `NYI: bytecode FNEW` (macro `-jv` still repeats FNEW aborts and fallback traces at `esc()` line 15); test closed/open upvalue sharing, mutation visibility, loop-created callbacks and the trace/abort count.

## Avoid (already done or measured/rejected)
- ph61's `9acbfe3` all-empty four-chain grouping (replaced: real intern tables are 50-76% non-empty, so the group test only adds loads).
- ph42c cdata int64 `%` node reuse; ph43/44/44b/45 `wfnum` G14/integral/k-8 and `wint`/`wuint9` number formatting; ph46 pattern prefix scans; ph47 payload copy; ph48 pool/shrink; ph49 short-key hash inline; ph50 const-int `%` fold; ph51 bracket classes; ph52 bump chunks; ph53 upvalue-free FNEW/UCLO recording; ph54 internalized `table.sort`; ph60 `lj_tab_newkey` fast/slow split, `clearhpart` range clearing and clear-only-non-nil keys (all neutral; the last is also incorrect because main-position hash slots live below `freetop`). Do not re-add a fixed pool budget or an eager `poolput` growth (both regress `iter/next`/`iter/pairs`), and do not drop the per-class chunk charge from the retention budget (variant C measured `iter/next` +15% and `string/format` +10% against phase 52).
