# LuaJIT `src/` Optimization Queue
Keep this file under 80 lines. Only add tasks that modify `src/`. Full
measurements, A/B tables and regression notes for every done item live in
`BENCH_LOG.md` (section per phase); this file only keeps the index.

## Done (one line + commit; details archived in `TASKS_OLD.md`)
- [x] Ph36-94 + Tasks 1-5: string/buffer/format/pattern/JIT/GC/sort/table/allocator phases (`547fb0c`..`b83e0b2`)
- [x] Ph95-99: single-class match, class-content cache, all-string sort, buffer finalizer, dense array growth (`a85d988`..`184dd34`; index `eb502c5`)
- [x] Phase 100: inline capture result pushes in `push_onecapture()`/`push_captures()` (`951c218`)
- [x] Phase 101: lean string/base-metatable `__index` lookup (`c817332`)
- [x] Phase 102: word-wise dense-growth scan and nil fill (`9e1f92c`)
- [x] Phase 103: lean anchored tokenizer pattern leaf (`4ca36a3`)
- [x] Phase 104: dedicated class-run `string.gmatch` iterator leaf (`60b3b56`)

## Queue
- (none)

## Avoid (already done or measured/rejected)
- ph61's `9acbfe3` all-empty four-chain grouping (replaced: real intern tables are 50-76% non-empty, so the group test only adds loads).
- ph42c cdata int64 `%` node reuse; ph43/44/44b/45 `wfnum` G14/integral/k-8 and `wint`/`wuint9` number formatting; ph46 pattern prefix scans; ph47 payload copy; ph48 pool/shrink; ph49 short-key hash inline; ph50 const-int `%` fold; ph51 bracket classes; ph52 bump chunks; ph53 upvalue-free FNEW/UCLO recording; ph54 internalized `table.sort`; ph60 `lj_tab_newkey` fast/slow split, `clearhpart` range clearing and clear-only-non-nil keys (all neutral; the last is also incorrect because main-position hash slots live below `freetop`). Do not re-add a fixed pool budget or an eager `poolput` growth (both regress `iter/next`/`iter/pairs`), and do not drop the per-class chunk charge from the retention budget (variant C measured `iter/next` +15% and `string/format` +10% against phase 52); do not replace phase-82 pointer-increment `lj_tab_dup()` copies with memcpy/unrolled small-template variants (slower/mixed).
