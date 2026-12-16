# LuaJIT `src/` Optimization Queue
Keep this file under 80 lines. Only add tasks that modify `src/`. Full
measurements, A/B tables and regression notes for every done item live in
`BENCH_LOG.md` (section per phase); this file only keeps the index.

## Done (one line + commit; details archived in `TASKS_OLD.md`)
- [x] Ph36-53: 21 string/buffer/format/pattern/GC/JIT phases (`547fb0c`..`0f52948`, details in `TASKS_OLD.md`)
- [x] Ph54 Internalized `table.sort` comparator and array access (`0c31345`)

## Queue
- [ ] Medium-length string intern fast path (`src/lj_str.c`): extend the inline length-specialized hash/compare beyond 1..8 bytes to common 9..32 byte keys with overlapping 8-byte loads, avoiding out-of-line `hash_sparse_slow` and libc `memcmp`; keep seeded hash distribution, secondary-hash rechain and arena/hashalg bits intact. Profile: 14.5M/46.4M suite `lj_str_new` calls are >8 B and 5.0M hit `memcmp` (`fmt.lua` 1.48M slow/1.0M memcmp; `ffi.lua` 4.0M slow/4.0M memcmp); macro `lj_str_new` is 24-32% (`2.15M` slow calls).
- [ ] Inline dead-string GC recycling (`src/lj_gc.c`, `src/lj_str.c`): fuse per-dead-string `lj_str_free`/poolput work into `gc_sweepstr` (class free-list push plus `str.num`/`gc.total`/budget accounting) so sweeping a chain of dead short strings avoids a call and repeated global-state refetch per block; keep arena bit, chunk-charge and growth-streak rules unchanged. Profile: macro `gc_sweepstr` 11.6% gprof / 4.6% sampler, `lj_str_free` 1.1%, `gc_onestep` 1.9%; suite `gc_sweepstr` 3.9% gprof / 1.1% sampler.
- [ ] Speed up fixed-width/hex integer formatting (`src/lj_strfmt.c` `lj_strfmt_putfxint`): replace the per-digit `%10`/`/=10` reverse decimal loop with two-digit pair output using `lj_strfmt_digits2`/reciprocal division, and write hex byte-pairs; target only `%0Nd`/`%x`/`%X` and width/precision conversions, not the already-done `wfnum` G14 or `wint`/`wuint9` writers. Profile: macro format-row trace 64 makes three `putfxint`/`putfnum` calls per iteration; `fmt/int` makes 2.16M `putfxint` calls and full-suite gprof also shows `lj_strfmt_wint` 5.8%, `lj_strfmt_putfnum` 1.9%.

## Avoid (already done or measured/rejected)
- ph42c cdata int64 `%` node reuse; ph43/44/44b/45 `wfnum` G14/integral/k-8 and `wint`/`wuint9` number formatting; ph46 pattern prefix scans; ph47 payload copy; ph48 pool/shrink; ph49 short-key hash inline; ph50 const-int `%` fold; ph51 bracket classes; ph52 bump chunks; ph53 FNEW/UCLO recording; ph54 internalized `table.sort`. Do not re-add a fixed pool budget or an eager `poolput` growth (both regress `iter/next`/`iter/pairs`), and do not drop the per-class chunk charge from the retention budget (variant C measured `iter/next` +15% and `string/format` +10% against phase 52).
