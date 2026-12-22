# LuaJIT `src/` Optimization Queue
Keep this file under 80 lines. Only add tasks that modify `src/`. Full
measurements, A/B tables and regression notes for every done item live in
`BENCH_LOG.md` (section per phase); this file only keeps the index.

## Done (one line + commit; details archived in `TASKS_OLD.md`)
- [x] Ph36-67: string/buffer/format/pattern/JIT/GC/sort/table phases (`547fb0c`..`140b4a6`)
- [x] Ph68-72: table node reuse, decimal writers, GC string sweep, intern chain walk, allocator free path (`984ad63`..`4f472db`)
- [x] Ph73-83: intern split/cache, pattern/allocator/GC/table phases (`c1c800e`..`35547a2`)
- [x] Ph85: word-wise compiled-class scans + matrix regression (`d3974bc`)
- [x] Ph86: shared inline digit writer + short buffer puts (`897a74f`)
- [x] Ph87: out-of-line non-greedy `min_expand()` shrinks `match()` frame (`be6e13c`)
- [x] Ph88: packed intern hit-cache low-16 tag + shared hash product (`3d2ef1b`)
- [x] Ph89: cached single-class `find()`/`gsub()` pattern leaf + regression (`2119e22`)

## Queue
- [ ] Task 1: Add a lean quantified single compiled-class `string.find()` leaf (`%w+`, `[%w_]+`, no captures/anchors) that bypasses `str_find_aux()`/`match()` and add a focused regression test.
- [ ] Task 2: Cut per-match capture close/rollback overhead in `expand_capture_close()`/`end_capture()` and `string_gmatch_aux()` (text macro 7.3%/4.6% self-time, `gmatch_aux` 6.8%) while preserving capture depth/rollback semantics with regression coverage.
- [ ] Task 3: Add a one-byte/short-string fast path to `lj_str_cmp()` before its generic 4-byte bswap loop for tokenizer ordering compares (parse macro `lj_str_cmp` 7.6%) and add a regression test.
- [ ] Task 4: Streamline the string-key set/insert path in `lj_tab_setstr()`/`lj_tab_newkey_node()` (redundant colliding-chain/relink work; tables macro 7.34%/4.17%, JSON 3.57%/2.40%) with a regression test; do not re-add rejected phase-60 splits.
- [ ] Task 5: Trim Lua-comparator `table.sort` call overhead in `sort_comp()`/`auxsort()` (tables macro `auxsort` 5.61% + `sort_comp` 3.84% + call dispatch 3.98%) with a regression test.

## Avoid (already done or measured/rejected)
- ph61's `9acbfe3` all-empty four-chain grouping (replaced: real intern tables are 50-76% non-empty, so the group test only adds loads).
- ph42c cdata int64 `%` node reuse; ph43/44/44b/45 `wfnum` G14/integral/k-8 and `wint`/`wuint9` number formatting; ph46 pattern prefix scans; ph47 payload copy; ph48 pool/shrink; ph49 short-key hash inline; ph50 const-int `%` fold; ph51 bracket classes; ph52 bump chunks; ph53 upvalue-free FNEW/UCLO recording; ph54 internalized `table.sort`; ph60 `lj_tab_newkey` fast/slow split, `clearhpart` range clearing and clear-only-non-nil keys (all neutral; the last is also incorrect because main-position hash slots live below `freetop`). Do not re-add a fixed pool budget or an eager `poolput` growth (both regress `iter/next`/`iter/pairs`), and do not drop the per-class chunk charge from the retention budget (variant C measured `iter/next` +15% and `string/format` +10% against phase 52); do not replace phase-82 pointer-increment `lj_tab_dup()` copies with memcpy/unrolled small-template variants (slower/mixed).
