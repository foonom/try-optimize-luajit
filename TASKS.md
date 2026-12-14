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

## Active Optimization Targets
- [ ] Fix the Ph44 `buffer:putf` regression: HEAD is 39.4 ms vs 27.0 ms
  upstream (+45.9%, and bimodal 30-42 ms across processes). Removing the
  `k/8` block restores 26.5-27.1 ms; adding it alone to upstream costs only
  ~3%, so the extra call/frame it forces into `lj_strfmt_wfnum` is what makes
  the `%.Nf` path layout-sensitive. Move both G14 fast paths (integral and
  `k/8`) into an out-of-line entry point reached only when
  `sf == STRFMT_G14`, leaving `lj_strfmt_wfnum` byte-identical to upstream;
  verify `buffer/putf` returns to ~27 ms while `table/concat_num` and
  `conv/tostring` keep their -59%/-32% wins; add a regression test that pins
  `%d`/`%.1f`/`%.14g` output parity and a `-jdump=i` check that the `%.Nf`
  trace is unchanged.
- [ ] Pattern matcher fast paths (14% of a JSON/inspect macro profile:
  `match` 6.7%, `matchbracketclass` 2.6%, `classend` 2.0%, `str_find_aux`
  2.2%, `match_class` 1.0%; Lua-level `gsub` in encoders is the driver).
  Add a `memchr`-based replacement loop for `gsub`/`gmatch`/`find` when the
  pattern is one literal character (no `%`, no magic char), and compile a
  `[...]` class once per call into a 256-bit bitmap instead of rescanning the
  class at every input position. Add `pattern/gsub_lit` and `pattern/class`
  rows (pin checksums and `-jv` counts in `test_bench_suite.lua`) plus a
  JIT/interpreter parity test over escapes, `^`, empty matches and captures.
- [ ] Cut string-interning cost (`lj_str_new` 15.6% + `hash_sparse` 3.4% of
  the macro profile; 6.9% + 3.8% of the suite profile). Add a one-entry
  inline cache of the last interned `(hash, len, GCstr *)` that skips the
  chain probe for repeated keys (check `isdead` and compare bytes on hit),
  and specialize `hash_sparse` for `len <= 16` with one or two unaligned
  8-byte loads. Verify with `bit/hex`, `conv/*`, `fmt/*`, `iter/pairs` and
  the macro workload, plus identity-across-GC regression coverage.
- [ ] String arena and allocator overhead (`gc_sweepstr` 4.4% +
  `lj_str_free` 1.1% + `lj_alloc_free` 5.3% of the macro profile).
  `lj_str_free` scans up to 32 chunk bases with `lj_str_inarena` for every
  swept short string, and only payloads <128 bytes are pooled. Replace the
  scan with an O(1) occupancy-bitmap/range test and add size classes up to
  1 KB (grown on demand inside the existing retention cap), so JSON/inspect
  sized temporaries stop round-tripping through `lj_alloc_free`. Verify
  allocator-call counts, `gc.total` accounting, `test_strpool.lua`
  invariants and `bit/hex`, `buffer/codec`, `conv/tostring`.
- [ ] Make the integer writer cheaper: `lj_strfmt_wint` is now called 30.7M
  times per suite pass (sampler 1.6%, gprof self time 5.9%) because number
  formatting calls it directly. Write two digits per step from a 200-byte
  pair table (or a SWAR digit extraction), drop the temporary 9-digit
  staging buffer in `lj_strfmt_wint`/`lj_strfmt_wuint9`, and keep `%d`,
  `%.14g` and hex output byte-identical on the 5.39M-line formatting
  corpus. Verify `table/concat_num`, `table/concat_bounds`, `fmt/int` and
  `conv/tostring`.
