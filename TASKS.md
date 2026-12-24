# LuaJIT `src/` Optimization Queue
Keep this file under 80 lines. Only add tasks that modify `src/`. Full
measurements, A/B tables and regression notes for every done item live in
`BENCH_LOG.md` (section per phase); this file only keeps the index.

## Done (one line + commit; details archived in `TASKS_OLD.md`)
- [x] Ph36-104 + Tasks 1-5: string/buffer/format/pattern/JIT/GC/sort/table/allocator phases (`547fb0c`..`60b3b56`; index `eb502c5`, `TASKS_OLD.md`)
- [x] Ph106-110: inline int/nil helpers, short pattern classes, direct `TGETS`, paired-digit strscan, DSE call barrier (`6ef4bfa`..`bbda27b`; `TASKS_OLD.md`)
- [x] Phase 111: dense-array backward-shift fast path in `table.insert()` (`a893008`)
- [x] Phase 112: direct fractional short-decimal fast path in `lj_strscan_scan()` (`4198bc1`)
- [x] Phase 113: lean Lua-closure allocation in `lj_func_newL_gc()`/`func_newL()` (`5fe903a`)
- [x] Phase 114: lean string-replacement loop in cached single-class `string.gsub()` leaf (`80bdde9`)
- [x] Two-operand string/number concat fast path in `lj_meta_cat()` (`fe0df96`; swept into loop-state commit)

## Queue (post-phase-114 discovery, profiling in `BENCH_LOG.md`)
- [ ] Specialize default all-number `table.sort()` after scanning array (`src/lib_table.c`: `auxsort_def` 358, `sort_comp_def` 282-285; `tables` 90.09% `auxsort_def`).
- [ ] Lean strong-table GC array traversal and sweep/onestep hot loops (`src/lj_gc.c`: `gc_traverse_tab` 262, `gc_onestep` 777/846/850/852, `gc_sweepstr` 534/548; `alloc` 25% `gc_onestep`).
- [ ] Dense append/length paired fast path using validated border/density state (`src/lj_tab.c`: `lj_tab_len` 1010/1011/1043, `tab_isborder` 1001, `tab_count_dense` 674/681, `tab_setint_grow` 737; `callbacks` 42.11% `lj_tab_len`).
- [ ] Trim matcher class-dispatch/retry and capture-close retry overhead (`src/lib_string.c`: `match` 1441-1545, `bclass_slot_lookup` 475/483/512, `expand_capture_close` 1349/1360, `bclass_expand` 1171; `text` 41.05% `match`).
- [ ] Lean short-string intern miss/short allocation and large-chunk allocator consolidation (`src/lj_str.c`: `lj_str_new_miss8` 842/856, `lj_str_alloc` 649/659, `lj_str_new` 944/957/968; `src/lj_alloc.c`: `free_forward_large` 1445/1466/1478, `free_backward` ~1548, `malloc_slow` 1305, `lj_alloc_malloc` 1336/1364; suite 18.52% `lj_str_new`).

## Avoid (already done or measured/rejected)
- ph61's `9acbfe3` all-empty four-chain grouping (replaced: real intern tables are 50-76% non-empty, so the group test only adds loads).
- ph42c cdata int64 `%` node reuse; ph43/44/44b/45 `wfnum` G14/integral/k-8 and `wint`/`wuint9` number formatting; ph46 pattern prefix scans; ph47 payload copy; ph48 pool/shrink; ph49 short-key hash inline; ph50 const-int `%` fold; ph51 bracket classes; ph52 bump chunks; ph53 upvalue-free FNEW/UCLO recording; ph54 internalized `table.sort`; ph60 `lj_tab_newkey` fast/slow split, `clearhpart` range clearing and clear-only-non-nil keys (all neutral; the last is also incorrect because main-position hash slots live below `freetop`). Do not re-add a fixed pool budget or an eager `poolput` growth (both regress `iter/next`/`iter/pairs`), and do not drop the per-class chunk charge from the retention budget (variant C measured `iter/next` +15% and `string/format` +10% against phase 52); do not replace phase-82 pointer-increment `lj_tab_dup()` copies with memcpy/unrolled small-template variants (slower/mixed).
- `fold_intmod_magic` (`src/lj_opt_fold.c`) expands non-power-of-two constant `%`; the latest `ffi/copy_big` refresh reads +24.2% with setup trace 18 differing via that expansion, so do not expand or remove it without a direct A/B on that row.
