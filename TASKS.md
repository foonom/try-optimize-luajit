# LuaJIT `src/` Optimization Queue
Keep this file under 150 lines. Only add/split tasks that modify `src/`. Add tasks after the current ones are finished.

## Active Optimization Targets
- [ ] Profile `bench/*.lua` with `luajit -jv` and `luajit -jdump`; pick the highest-impact trace abort (`NYI` / fallback) in `src/lj_record.c` or `src/lj_ffrecord.c`, implement trace recording for it, verify A/B speedup + regression test.
- [x] Audit `src/lj_opt_fold.c` for missed algebraic, bitop, or comparison-guard folds triggered by `bench/*.lua`; implement a fold rule, verify reduced IR/mcode + A/B speedup + regression test. (Fold `FLOAD str.len` of a buffer construction chain to length arithmetic for constant strings, `string.char`, `SNEW`, nested buffers and constant-pattern `lj_buf_putstr_rep`, with an overflow guard: `strfast/rep` -97%, `rep_sep` -95%, `strfast/char` -4.6% and 121->109 IR; `test_buflen.lua`.)
- [ ] Audit `src/lj_opt_mem.c` / `src/lj_opt_sink.c` on allocation-heavy and table-heavy benchmarks; eliminate redundant loads/guards or enable sinking for a hot pattern + regression test.
- [x] Audit C string/buffer hot paths: optimize `lj_buf_putstr_rep` repeated-pattern copy (`string.rep`) with chunked `memcpy` + regression test.
- [x] Audit `src/lj_tab.c` and `src/lj_str.c` / `src/lj_strfmt.c` hot C/interpreter paths (e.g., string formatting, short-string/table hashing, array resize/rehash); optimize a verified bottleneck + regression test. (Short-string interning: `lj_str_new` now compares <=12-byte candidates with overlapping 16/32-bit loads instead of a `memcmp` call; -5% to -9% on string/table/strfast interning benches, `test_strintern.lua`.)
- [ ] Audit `src/lj_gc.c` and `src/lj_meta.c` overhead on GC-heavy and metamethod-heavy benchmarks; optimize fast-path checks or sweep/mark overhead + regression test.
- [ ] Audit FFI / numeric hotspots (`src/lj_cconv.c`, `src/lj_carith.c`, `src/lj_opt_narrow.c`) for unnecessary conversions or narrowing aborts; optimize a verified bottleneck + regression test.
