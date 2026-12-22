# LuaJIT `src/` Optimization Queue
Keep this file under 80 lines. Only add tasks that modify `src/`. Full
measurements, A/B tables and regression notes for every done item live in
`BENCH_LOG.md` (section per phase); this file only keeps the index.

## Done (one line + commit; details archived in `TASKS_OLD.md`)
- [x] Ph36-94 + Tasks 1-5: string/buffer/format/pattern/JIT/GC/sort/table/allocator phases (`547fb0c`..`b83e0b2`)
- [x] Ph95-99: single-class match, class-content cache, all-string sort, buffer finalizer, dense array growth (`a85d988`..`184dd34`; index `eb502c5`)
- [x] Phase 100: inline capture result pushes in `push_onecapture()`/`push_captures()` (`951c218`)
- [x] Phase 101: lean string/base-metatable `__index` lookup (`c817332`)

## Queue
- [ ] **Word-wise density scan and nil fill in dense growth** (`src/lj_tab.c` `tab_setint_grow()`): replace the scalar `tvisnil` count loop with 8-byte word/SWAR all-nil/all-non-nil grouping (early exit at `need`) and fill the new tail with `0xff` word/`memset` stores under the 64-bit nil encoding; streamline the colocated-array separation copy without changing the exact `bestasize()` shape or sparse/hash fallback. Evidence: callbacks macro 21.15% self at `lj_tab.c:667-669` (9.7M calls), tables 3.23% (6.6M), alloc 1.05% (18.0M).
- [ ] **Lean anchored tokenizer pattern leaf** (`src/lib_string.c` `string.find()`/`string.match()` entries, `src/lj_str.c`): handle unadorned anchored `^` patterns that are one class+ (`^%d+`, `^[%a]+`) or two tokenizer items (`^[%a_][%w_]*`) with compiled class descriptors and no `MatchState`/recursive `match()`; fall back on captures, tails and malformed forms. Evidence: parse macro `str_find_aux` 17.14% self (19.44M calls), `match` 20.00% (30.84M), `bclass_slot_lookup` 2.86% (13.44M).
- [ ] **Dedicated class-run `string.gmatch` iterator leaf** (`src/lib_string.c` `string_gmatch`/`gmatch_aux`, `src/lj_str.c`): route single-class `+` patterns (`[%a]+`, `%S+`) to a lean iterator that reuses the compiled class descriptor and scans the next maximal run without per-yield `MatchState` re-init, `pattern_prefix`, `pattern_find_start` or `max_expand`; keep captures, anchors and empty matches on the current path. Evidence: text macro `string_gmatch_aux` 11.16% self (28.8M calls), `match` 11.59% (115.2M), `bclass_expand` 3.43% + `bclass_find_start` 3.00% + `max_expand` 3.00%.

## Avoid (already done or measured/rejected)
- ph61's `9acbfe3` all-empty four-chain grouping (replaced: real intern tables are 50-76% non-empty, so the group test only adds loads).
- ph42c cdata int64 `%` node reuse; ph43/44/44b/45 `wfnum` G14/integral/k-8 and `wint`/`wuint9` number formatting; ph46 pattern prefix scans; ph47 payload copy; ph48 pool/shrink; ph49 short-key hash inline; ph50 const-int `%` fold; ph51 bracket classes; ph52 bump chunks; ph53 upvalue-free FNEW/UCLO recording; ph54 internalized `table.sort`; ph60 `lj_tab_newkey` fast/slow split, `clearhpart` range clearing and clear-only-non-nil keys (all neutral; the last is also incorrect because main-position hash slots live below `freetop`). Do not re-add a fixed pool budget or an eager `poolput` growth (both regress `iter/next`/`iter/pairs`), and do not drop the per-class chunk charge from the retention budget (variant C measured `iter/next` +15% and `string/format` +10% against phase 52); do not replace phase-82 pointer-increment `lj_tab_dup()` copies with memcpy/unrolled small-template variants (slower/mixed).
