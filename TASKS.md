# LuaJIT `src/` Optimization Queue
Keep this file under 80 lines. Only add tasks that modify `src/`. Full
measurements, A/B tables and regression notes for every done item live in
`BENCH_LOG.md` (section per phase); this file only keeps the index.

## Done (one line + commit; details archived in `TASKS_OLD.md`)
- [x] Ph36-67: string/buffer/format/pattern/JIT/GC/sort/table phases (`547fb0c`..`140b4a6`)
- [x] Ph68-72: table node reuse, decimal writers, GC string sweep, intern chain walk, allocator free path (`984ad63`..`4f472db`)
- [x] Ph73: split `lj_str_new()` miss path into cold noinline helper (`c1c800e`)
- [x] Ph74: cache `lj_str_haspattern()` in `GCstr.hashalg` bits with byte table (`0e1527f`)
- [x] Ph75: lean fixed-string `string.find()` leaf + inline arg fast paths (`1e3cf1b`)
- [x] Ph76: literal-run `match()` loop + long-run `gsub()` fast path (`cfc6527`)
- [x] Ph77: allocator smallbin/dv split + lean large-treebin merge checks (`61440a8`)
- [x] Ph78: O(1) pattern capture tracking with pending/prevcap chain (`f4d8af4`)
- [x] Ph79: match() tail fast paths, literal pre-dispatch, deferred class tests (`9f8449c`)
- [x] Ph80: word-wise lower/upper/reverse stores matching intern loads (`189c4a3`)
- [x] Ph81: specialized intern hit/miss paths + direct GC rescue check (`5891110`)
- [x] Ph82: inline small-table hash nodes + lean lifecycle free/dup (`02ff023`)
- [x] Ph83: lean GC sweep/mark traversal + regression (`35547a2`)

## Queue
- [ ] Task 1 (`src/lib_string.c`): add a lean single-compiled-class pattern leaf for `string.find`/`gsub` (`[...]`/`%class` with no captures, quantifiers or anchor) that scans through the cached `PClassSlot`/`bclass_find_start()` without building `MatchState` or recursing through `match()`; measure JSON/text macros, `string/find`, `pattern/*` and full-suite A/B, with deterministic fuzz + regression test.
- [ ] Task 2 (`src/lib_string.c`): replace byte-at-a-time compiled-class run scans in `bclass_find_start()`, `bclass_expand()`, `bclass_min_expand()` and `bclass_max_expand()` with word-wise/SWAR prefiltered chunks and exact scalar fallback for `%d`/`%a`/`%w`/accept-map classes; measure text/JSON macros + `pattern/*`, checksums and a full byte/class matrix regression.
- [ ] Task 3 (`src/lib_string.c`): shrink the recursive `match()` hot frame by moving capture/balance/frontier/backref and rare quantifier dispatch out of line or reducing saved registers/spills around the literal-run/class-expansion loop; keep phase-79 tails; measure text/pattern macros and suite A/B with deterministic fuzz + `-jv`/`-jdump`.
- [ ] Task 4 (`src/lj_str.c`): pack a compact length/signature tag with the direct-mapped `strhit` slot (or a parallel tag array) so stale/colliding slots reject before dereferencing the old `GCstr`, preserving the 8192-slot 13-bit layout, hashes, `sid` and recycle invalidation; avoid the rejected keyed/4-way/size cache variants; measure tables/alloc/JSON macros + suite.
- [ ] Task 5 (`src/lj_strfmt.c`, `src/lj_buf.c`): reduce C-call and setup overhead in the trace concat/format integer path by sharing an inline digit writer between `lj_strfmt_putint()`/`wint()` and tightening `lj_buf_putchar()`/`putstr()`/`tostr()` checks without changing formatting bytes; measure tables/alloc macros, `fmt/int`, `string/format`, suite A/B and formatting regression.

## Avoid (already done or measured/rejected)
- ph61's `9acbfe3` all-empty four-chain grouping (replaced: real intern tables are 50-76% non-empty, so the group test only adds loads).
- ph42c cdata int64 `%` node reuse; ph43/44/44b/45 `wfnum` G14/integral/k-8 and `wint`/`wuint9` number formatting; ph46 pattern prefix scans; ph47 payload copy; ph48 pool/shrink; ph49 short-key hash inline; ph50 const-int `%` fold; ph51 bracket classes; ph52 bump chunks; ph53 upvalue-free FNEW/UCLO recording; ph54 internalized `table.sort`; ph60 `lj_tab_newkey` fast/slow split, `clearhpart` range clearing and clear-only-non-nil keys (all neutral; the last is also incorrect because main-position hash slots live below `freetop`). Do not re-add a fixed pool budget or an eager `poolput` growth (both regress `iter/next`/`iter/pairs`), and do not drop the per-class chunk charge from the retention budget (variant C measured `iter/next` +15% and `string/format` +10% against phase 52); do not replace phase-82 pointer-increment `lj_tab_dup()` copies with memcpy/unrolled small-template variants (slower/mixed).
