# LuaJIT `src/` Optimization Queue
Keep this file under 80 lines. Only add tasks that modify `src/`. Full
measurements, A/B tables and regression notes for every done item live in
`BENCH_LOG.md` (section per phase); this file only keeps the index.

## Done (one line + commit; details archived in `TASKS_OLD.md`)
- [x] Ph36-89: string/buffer/format/pattern/JIT/GC/sort/table/allocator phases (`547fb0c`..`2119e22`)
- [x] Ph91-94 + Tasks 1-5: short-string compare, capture-close retry, single-class find, string-key insert, Lua-comparator sort leaves (`4d31dcb`..`b83e0b2`)
- [x] Phase 95: lean cached single-class `string.match()` leaf (`a85d988`)
- [x] Phase 96: content-deduplicated compiled pattern-class cache (`9b9d0e8`)

## Queue
- [ ] Direct dense-integer array-growth path in `lj_tab_setinth()`/`lj_tab_set()` (`src/lj_tab.c`): when appending sequential integer keys to a table whose hash part is empty, grow the array part without a full `rehashtab()`/`lj_tab_resize()` count-and-reinsert at each growth step, keeping `bestasize()` shape/sizing and the sparse/hash fallbacks. Target: callbacks macro 2.0M `rehashtab` calls (20/round, 13.3% gprof); tables macro 3.19M `lj_tab_resize` calls (4.35%).
- [ ] Specialized all-string default `table.sort` path (`src/lib_table.c`): detect an all-string array once and instantiate `AUXSORT_FUNC` with a direct `lj_str_cmp()` comparator, eliminating per-comparison type dispatch and metamethod fallback; mixed/metatable arrays keep `sort_comp_def()`. Target: parse macro `auxsort_def` 11.54% gprof; tables macro `auxsort_def` 4.35% and `lj_str_cmp` 6.54M calls (6.52%).
- [ ] Fast-path stock buffer userdata finalization in `gc_finalize()` (`src/lj_gc.c`): when a `UDTYPE_BUFFER` userdata's resolved `__gc` is the built-in `buffer_method___gc`, release its buffer storage directly instead of paying the generic `gc_call_finalizer()` pcall/hook save-restore; keep the generic path for overridden metatables/finalizers, hooks and cdata. Target: alloc macro 2.4M `gc_call_finalizer` + 2.4M `lj_cf_buffer_method___gc` calls (2.47% each gprof) beside 20.99% `gc_onestep`.

## Avoid (already done or measured/rejected)
- ph61's `9acbfe3` all-empty four-chain grouping (replaced: real intern tables are 50-76% non-empty, so the group test only adds loads).
- ph42c cdata int64 `%` node reuse; ph43/44/44b/45 `wfnum` G14/integral/k-8 and `wint`/`wuint9` number formatting; ph46 pattern prefix scans; ph47 payload copy; ph48 pool/shrink; ph49 short-key hash inline; ph50 const-int `%` fold; ph51 bracket classes; ph52 bump chunks; ph53 upvalue-free FNEW/UCLO recording; ph54 internalized `table.sort`; ph60 `lj_tab_newkey` fast/slow split, `clearhpart` range clearing and clear-only-non-nil keys (all neutral; the last is also incorrect because main-position hash slots live below `freetop`). Do not re-add a fixed pool budget or an eager `poolput` growth (both regress `iter/next`/`iter/pairs`), and do not drop the per-class chunk charge from the retention budget (variant C measured `iter/next` +15% and `string/format` +10% against phase 52); do not replace phase-82 pointer-increment `lj_tab_dup()` copies with memcpy/unrolled small-template variants (slower/mixed).
