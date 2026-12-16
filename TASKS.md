# LuaJIT `src/` Optimization Queue
Keep this file under 80 lines. Only add tasks that modify `src/`. Full
measurements, A/B tables and regression notes for every done item live in
`BENCH_LOG.md` (section per phase); this file only keeps the index.

## Done (one line + commit; details archived in `TASKS_OLD.md`)
- [x] Ph36-53: 21 string/buffer/format/pattern/GC/JIT phases (`547fb0c`..`0f52948`, details in `TASKS_OLD.md`)
- [x] Ph54 Internalized `table.sort` comparator and array access (`0c31345`)
- [x] Ph55 Inline sparse ARX hash for all >8 B keys + 32-byte inline compare (`86887bb`)
- [x] Ph56 Two-digit decimal + byte-pair hex integer formatting (`9549343`)

## Queue
- [ ] Inline dead-string GC recycling (`src/lj_gc.c`, `src/lj_str.c`): fuse per-dead-string `lj_str_free`/poolput work into `gc_sweepstr` (class free-list push plus `str.num`/`gc.total`/budget accounting) so sweeping a chain of dead short strings avoids a call and repeated global-state refetch per block; keep arena bit, chunk-charge and growth-streak rules unchanged. Profile: macro `gc_sweepstr` 11.6% gprof / 4.6% sampler, `lj_str_free` 1.1%, `gc_onestep` 1.9%; suite `gc_sweepstr` 3.9% gprof / 1.1% sampler.

## Avoid (already done or measured/rejected)
- ph42c cdata int64 `%` node reuse; ph43/44/44b/45 `wfnum` G14/integral/k-8 and `wint`/`wuint9` number formatting; ph46 pattern prefix scans; ph47 payload copy; ph48 pool/shrink; ph49 short-key hash inline; ph50 const-int `%` fold; ph51 bracket classes; ph52 bump chunks; ph53 FNEW/UCLO recording; ph54 internalized `table.sort`. Do not re-add a fixed pool budget or an eager `poolput` growth (both regress `iter/next`/`iter/pairs`), and do not drop the per-class chunk charge from the retention budget (variant C measured `iter/next` +15% and `string/format` +10% against phase 52).
