# LuaJIT `src/` Optimization Queue
Keep this file under 80 lines. Only add tasks that modify `src/`. Full
measurements, A/B tables and regression notes for every done item live in
`BENCH_LOG.md` (section per phase); this file only keeps the index.

## Done (one line + commit)
- [x] Ph36 Chunked `string.rep` fill in `lj_buf_putstr_rep` (`547fb0c`)
- [x] Ph37 Inline short-string compare in `lj_str_new` (`beedcab`)
- [x] Ph38 Fold `#` of buffer construction chains in `lj_opt_fold` (`bbd22fb`)
- [x] Ph39 Sink variable-size `table.new()` behind a range guard (`ee6db99`)
- [x] Ph40 Fold `#` of `IR_XSNEW` (`ffi.string`, `buffer:get`) (`8601b18`)
- [x] Ph41 SSE2 `math.ldexp()` for integer exponents (`7cb0629`)
- [x] Ph42 Recycle swept short-string blocks through a bounded arena (`fa0ce98`)
- [x] Ph42b Batch string-chain GC sweeps, 1/8 table-shrink hysteresis (`7b2ba25`)
- [x] Ph42c Reuse a cdata `div` node for `%` (one 64-bit idiv less) (`76aa005`)
- [x] Ph43 Integral fast path in `lj_strfmt_wfnum` (`fa7a7ad`)
- [x] Ph44 Fast path for multiples of 1/8 in `lj_strfmt_wfnum` (`8026684`)
- [x] Ph44b Out-of-line G14 fast paths restore `buffer:putf` (`339f81c`)
- [x] Ph45 Two-digit pair-table integer writers (`4b015da`)
- [x] Ph46 Pattern prefix scans + literal/class expansion fast paths (`7dd7ba6`)
- [x] Ph47 Inline short-string payload copy, no `memcpy` call up to 32 B (`2d24ef3`)
- [x] Ph48 Adaptive pool budget + peak-gated intern-table shrink (`0958c7d`)

## Active Optimization Targets
- [ ] Short-string hash/interning: `lj_str_new` 13.1% + `hash_sparse` 4.5% of
  the macro profile (post-ph48; `lj_str_resize` is gone from it). Add a
  length-specialized hash for 1-8 byte keys and keep the sparse/secondary
  hash only for long or colliding keys, without changing `sid`s, the
  `LUAJIT_SECURITY_STRHASH` secondary-hash behavior or intern identity.
  Verify `test_strpool.lua`, `test_strbudget.lua`, the case/pattern/table
  benchmarks and `-jv` trace counts.
