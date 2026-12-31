# Showcase

**TL;DR:** measured against pristine upstream LuaJIT `b82d612` on this host,
this tree is **0.554734 geometric mean (-44.53%)** over **103 benchmarks** in
**24 benchmark files**, with all 103 checksums identical. Per-file `-jv`
trace counts are identical for 19 of 24 benchmark files across seven paired
diagnostic passes: `algorithms.lua` records 90 traces / 0 aborts in six
passes and 89 / 0 in one on the candidate vs upstream 71 / 0 every pass,
`iter.lua` records 14 / 0 vs upstream 13 / 0 every pass (the phase-145 inline
array-boundary/value-guard side trace), `cdata.lua` records 8 / 0 vs upstream
6 / 0 every pass (the two phase-146 narrowed modulo side paths), `buffer.lua`
records 24 / 0 vs upstream 21 / 0 in six passes and 21 / 1 in one (the three
phase-149 guarded reserve side paths plus the known upstream finalizer abort),
and `strfast.lua` records 13 / 0 in six passes and 14 / 0 in one vs upstream
13 / 0 every pass; the other 19 files match their per-file trace counts with
0 aborts every pass on both builds. Over seven passes upstream records 303
traces / 0 aborts in six passes and 303 / 1 in one, and the candidate records
327-329 traces / 0 aborts every pass. The gain is real
but concentrated: it comes from string creation/formatting/transforms
(including batched quoted-string escape emission, literal-run/flagless
`string.format` parse and conversion fast paths, phase-131 byte-pair hex
emission with direct `%#` alternate-form formatting, plain `%.Nf`/`table.concat`
numeric fast paths and phase-144 x64 8-byte word conversions for
`string.lower`/`upper`/`reverse` in `lj_buf.c`), pattern matching
(including adjacent single-byte class-pair dispatch, inline capture-close
tails, tag-validated compiled class aliases, cached up-to-three-capture
class-run `gmatch`/`gsub` leaves with generation-cached descriptor
revalidation, phase-132 cached three-capture class-run `string.find()` leaf,
lean class-run scan shapes and phase-129 direct single-range class-run probes
with hoisted multi-range end checks), source-sliced identifier/keyword lexing
with direct hard-keyword classification (phase-133), trimmed JIT coroutine
resume/yield/wrap continuation paths in `src/vm_x64.dasc` (phase-134),
constant-base `2 ^ int`/`math.pow(2, int)` lowering to `IR_LDEXP` (phase-135),
fused explicit `next(t, k)` key lookup/traversal in `lj_tab.c`/`lj_record.c`
(phase-136), direct 2..4-argument `string.char()` interning helper (phase-137),
direct plain `%.Nf` decimal-grid formatting fast path (phase-138),
direct `table.concat()` integral/eighth-fraction G14 numeric writer (phase-139),
inline JIT array successor for explicit `next(t, k)` (phase-140),
inline numeric-array serializer encode/decode fast paths with pooled small
colocated tables (phase-141),
inline short fixed-string scanning with an 8-byte first-byte SWAR probe and
no-overread short compares in `lj_str_find()` (phase-142), the phase-143
inlined plain `%.Nf` fast path with inline `lj_strfmt_wint_core()` writes in
`lj_strfmt_num.c`, phase-144 x64 8-byte word paths for
`string.lower`/`upper`/`reverse` in `lj_buf.c`, phase-145 inline JIT
array-part `ITERN` traversal in `lj_record.c`, and phase-146 narrowed
integral constant/runtime numeric divisors in `lj_opt_narrow.c`, phase-147
folded single in-range negative-index `string.byte` endpoint guards in
`lj_ffrecord.c`, phase-148 direct precision-padded `%x`/`%X` emission for
`bit.tohex()`/`%.Nx` in `lj_strfmt.c`, and phase-149 guarded inline
`string.buffer:reserve()` capacity checks with an interpreter fallback in
`lj_ffrecord.c`, phase-150 folded width-padded `%c` buffer-chain lengths
and constant byte loads in `lj_opt_fold.c`, phase-151 folded
`#tostring(int)` to a dedicated decimal-length helper in
`lj_strfmt.c`/`lj_opt_fold.c`, phase-152 folded width/precision `%s` and `%q`
buffer-chain lengths with a `lj_strfmt_quoted_len()` helper in
`lj_strfmt.c`/`lj_opt_fold.c`, and phase-153 folded `lj_strfmt_putfxint()`
width-padded decimal and plain/precision hex buffer-chain lengths and bytes
with a `lj_strfmt_hex_len()` helper and decimal-width guards in
`lj_strfmt.c`/`lj_opt_fold.c`, phase-154 inline small-copy `lj_buf_putmem()`
with overlapping 16/8/4/2/1-byte copies in `lj_buf.c`,
capture pushes and compiled class descriptors for short remainders, dead-allocation
elimination, integer modulo lowering, all-string and all-number `table.sort`
specialization with direct dense-array slots, typed int-field swaps, cached
string/value pivots and phase-130 dense all-double direct `.n` compare/swap
with a double pivot and insertion-sort leaves, `table.insert`/`remove`
length lookups, dense-array `table.concat`, dense-array `table.insert()`
interior shifts, small-table allocation/free/dup, string-key table insertion,
dense array growth and paired append/length fast paths with 8-wide occupancy
scans/nil fills, lean anchored tokenizer pattern leaves, dedicated class-run
`string.gmatch` iterator leaves, string/base-metatable lookups, direct
string-receiver/string-key `BC_TGETS` lookups, paired-digit and direct
fractional short-decimal scanning with chunked four-digit decimal accumulation
and exact long-decimal correction, lean two-operand concat, lean short-string
intern misses and pooled allocation, inlined integer-argument helper fast
paths, lean Lua-closure allocation, lean single-class `gsub` string
replacements and GC/allocator work including single-call 256-chain string-sweep
batches and phase-128 lean string-sweep chain links and large forward-merge
bin checks, not from a uniformly faster interpreter. Median |delta| is
**8.074%** with **39/103** rows within ±1% and **42/103** within ±2% (76/103
rows faster); this refresh was noisier than the previous one on both builds
(widest candidate spreads: `conv/tonumber` 46.4%, `fmt/int` 42.5%,
`conv/tostring_kinds` 36.1%, `algorithms/sieve` 25.6%, `conv/tostring` 10.5%,
`closure/iterator` 10.5%, `unpack/spread` 9.3%, `buffer/set` 7.9%,
`strfast/rep_sep` 4.8%, `buffer/encbuf` 4.8%, `math/round` 3.9%,
`string/format` 3.8%, `fmt/str` 3.7%, `ffi/copy_big` 3.1% and `buffer/putf`
3.1%; upstream: `algorithms/sieve` 30.0%, `buffer/reserve` 21.7%,
`math/round` 9.4%, `closure/iterator` 9.3%, `refl/getmetatable` 6.6%,
`buffer/codec` 6.3%, `buffer/get` 4.7%, `algorithms/matmul` 4.3%, `iter/next`
3.9%, `ffi/string` 3.3%, `ffi/memcpy` 2.9%, `ffi/copy_big` 2.8%,
`refl/debug_getmetatable` 2.7%, `iter/pairs` 2.7% and `strfast/sub` 2.4%;
median |delta| 8.074%).
The phase-154 recorded pinned full-suite same-runner A/B in `BENCH_LOG.md` is
**+0.1492%** per-row median geometric mean / **+0.1521%** totals (47/103
faster; mean delta +0.1580%, median |delta| 0.1203%, 85/103 within ±1%,
94/103 within ±2%; all 103 checksums identical; target `buffer/ref` -1.82% at
31.970 -> 31.387 ms, 1.77%/2.66% spreads, paired median -1.67%, 5/5 faster;
adjacent `buffer/putf` -1.61% raw / -1.46% paired, 5/5 faster; both builds
record 0 aborts every round, all 24 per-file trace rows match in rounds 1-4
and round 5 differs only `algorithms.lua` 89/0 vs 90/0, with `buffer.lua`
24/0 on both every round), while its targeted 31-pair A/B reads **-2.00%** on
`buffer/ref` (31.947 -> 31.309 ms; paired median -2.00%; 29/31 faster;
13.39%/4.43% spreads; range -13.20%..+2.17%) and **-22.01%** on a custom fixed
32-byte putcdata loop (2.222 -> 1.733 ms; paired median -22.11%; 31/31
faster; 3.47%/23.08% spreads), with other `buffer.lua` controls within ±0.4%
raw except `buffer/putf` -1.07% raw / -1.06% paired (7.49%/20.37% spreads)
not on the long-copy putmem path.
The phase-153 recorded pinned full-suite same-runner A/B in `BENCH_LOG.md` is
**-8.5126%** per-row median geometric mean / **-2.1442%** totals (58/103
faster; mean delta -2.7765%, median |delta| 12.5280%, 97/103 within ±1%,
100/103 within ±2%; all 103 checksums identical; `fmt/int` -96.75% at
13.743 -> 0.447 ms, 2.59%/3.80% spreads, paired median -96.75%, 5/5 faster;
`bit/hex` -93.63% at 13.415 -> 0.855 ms, 2.40%/0.00% spreads, paired median
-93.63%, 5/5; `bit64/tohex` -94.91% at 14.728 -> 0.750 ms, 0.51%/0.27%
spreads, paired median -94.91%, 5/5; excluding those three rows the other 100
rows read -0.0076% / -0.0242% neutral, paired-median geomean +0.0250%; both
baseline and candidate 328 traces / 0 aborts every round with all 24 per-file
`-jv` rows identical), while its targeted 31-pair A/B reads **-96.76%** on
`fmt/int` (13.785 -> 0.447 ms; paired median -96.73%; 31/31 faster;
8.60%/11.86% spreads), **-93.72%** on `bit/hex` (13.634 -> 0.856 ms; paired
median -93.71%; 31/31 faster; 43.29%/4.21% spreads) and **-94.98%** on
`bit64/tohex` (14.918 -> 0.749 ms; paired median -94.97%; 31/31 faster;
5.70%/6.01% spreads), with neutral `fmt/str` (+1.90% raw, paired +1.48%,
78.21% baseline spread from outliers), `fmt/char` (+0.54%, paired +0.50%) and
bit/bit64 controls within ±0.06% (paired within ±0.05%); an incremental
15-pair A/B against interrupted HEAD `9bc3ed7` reads `fmt/int` **-50.66%**
(0.904 -> 0.446 ms; paired median -50.66%; 15/15 faster; 10.84%/5.61%
spreads).
The phase-152 recorded pinned full-suite same-runner A/B in `BENCH_LOG.md` is
**-1.4330%** per-row median geometric mean / **-0.6593%** totals (48/103
faster; mean delta -0.7817%, median |delta| 0.0804%, 97/103 within ±1%,
101/103 within ±2%; all 103 checksums identical; `fmt/str` -76.39% at
15.180 -> 3.584 ms, 1.07%/0.31% spreads, paired median -76.38%, 5/5 faster;
excluding it the other 102 rows read -0.0423% / -0.0428% neutral, paired
geomean -0.0207%; both baseline and candidate 328 traces / 0 aborts every
round with all 24 per-file `-jv` rows identical), while its targeted 31-pair
A/B reads **-76.40%** on `fmt/str` (15.172 -> 3.580 ms; paired median
-76.40%; 31/31 faster; 55.42%/4.25% spreads) with neutral `fmt/int` (-0.45%)
and `fmt/char` (+0.07%) controls.
The phase-151 recorded pinned full-suite same-runner A/B in `BENCH_LOG.md` is
**-2.8558%** per-row median geometric mean / **-0.5931%** totals (51/103
faster; mean delta -0.8625%, median |delta| 0.0738%, 98/103 within ±1%,
102/103 within ±2%; all 103 checksums identical; `conv/tostring` -95.25% at
10.533 -> 0.500 ms, 0.44%/2.60% spreads, paired median -95.25%, 5/5 faster;
excluding it the other 102 rows read +0.0621% / +0.0291% neutral, paired
geomean +0.1514%; both baseline and candidate 328 traces / 0 aborts every
round with all 24 per-file `-jv` rows identical), while its targeted 31-pair
A/B reads **-95.34%** on `conv/tostring` (10.552 -> 0.492 ms; paired median
-95.33%; 31/31 faster; 5.01%/8.13% spreads) with neutral `conv/tonumber`
(-0.38% paired) and `conv/tostring_kinds` (+0.46% paired) controls.
The phase-150 recorded pinned full-suite same-runner A/B in `BENCH_LOG.md` is
**-2.4594%** per-row median geometric mean / **-1.5335%** totals (50/103
faster; mean delta -1.1951%, median |delta| 0.2302%, 82/103 within ±1%,
86/103 within ±2%; all 103 checksums identical; `fmt/char` -89.00% at
17.005 -> 1.870 ms, 12.54%/13.58% spreads, paired median -88.37%, 5/5 faster;
excluding it the other 102 rows read -0.3496% / -0.3657% neutral, paired
geomean -0.0465%; both baseline and candidate 328 traces / 0 aborts every
round with all 24 per-file `-jv` rows identical), while its targeted 31-pair
A/B reads **-88.36%** on `fmt/char` (15.317 -> 1.783 ms; paired median
-88.36%; 31/31 faster; 2.00%/6.11% spreads) with neutral `fmt/int` (+0.04%
paired) and `fmt/str` (-0.19% paired) controls.
The phase-149 recorded pinned full-suite same-runner A/B in `BENCH_LOG.md` is
**-0.3061%** per-row median geometric mean / **-0.3309%** totals (52/103
faster; mean delta -0.2623%, median |delta| 0.0647%, 100/103 within ±1%,
102/103 within ±2%; all 103 checksums identical; `buffer/reserve` -27.09% at
23.512 -> 17.142 ms, 0.14%/5.45% spreads, paired median -27.11%, 5/5 faster;
excluding it the other 102 rows read +0.0002% / +0.0020% neutral; baseline
and candidate 325 and 328 traces / 0 aborts every round, differing only
`buffer.lua` 21/0 -> 24/0), while its targeted 15-pair A/B reads **-28.00%**
on `buffer/reserve` (23.498 -> 16.919 ms; paired median -28.30%; 15/15 faster;
0.73%/8.40% spreads) with neutral `buffer.lua` controls (all other rows
within ±0.9% except `buffer/set` -2.63% with a 39.97% baseline spread from
one outlier pair, and `buffer/get`'s candidate median unaffected by one
outlier).
The phase-148 recorded pinned full-suite same-runner A/B in `BENCH_LOG.md` is
**-0.2220%** per-row median geometric mean / **-0.1732%** totals (48/103
faster; mean delta -0.2119%, median |delta| 0.0978%, 95/103 within ±1%,
97/103 within ±2%; all 103 checksums identical; `bit/hex` -9.29% at
14.807 -> 13.432 ms, 0.46%/5.69% spreads, paired median -9.29%, 5/5 faster;
`bit64/tohex` -6.88% at 15.963 -> 14.864 ms, 2.07%/1.48%, paired median -6.88%,
5/5; excluding those two targets the other 101 rows read -0.0595% / -0.0455%
neutral; baseline and candidate 324 traces / 0 aborts with all 24 per-file
`-jv` rows identical), while its targeted 15-pair A/B reads **-5.00%** on
`bit/hex` (14.235 -> 13.523 ms; paired median -4.99%; 15/15 faster;
3.45%/3.91% spreads) and **-6.58%** on `bit64/tohex` (15.936 -> 14.888 ms;
paired median -6.22%; 13/15 faster, two candidate outlier pairs; 40.74%/2.25%
spreads), with neutral `bit/mix` (-0.03%), `bit/shift` (-0.13%),
`bit64/mix` (-0.03%) and `bit64/shift` (+0.01%) controls.
The phase-147 recorded pinned full-suite same-runner A/B in `BENCH_LOG.md` is
**-0.5333%** per-row median geometric mean / **-0.6504%** totals (59/103
faster; mean delta -0.4929%, median |delta| 1.1204%, 43/103 within ±1%,
84/103 within ±2%; all 103 checksums identical; `strfast/byte_neg` -15.37% at
26.600 -> 22.511 ms, 4.88%/5.64% spreads, paired median -15.82%, 5/5 faster;
`fmt/char` -2.68% at 19.499 -> 18.976 ms, 3.97%/3.02%, paired median -2.89%,
5/5; baseline and candidate 325 traces / 0 aborts with all 24 per-file `-jv`
rows identical), while its targeted 15-pair A/B reads **-15.23%** on
`strfast/byte_neg` (26.844 -> 22.757 ms; paired median -15.01%; 15/15 faster;
5.53%/5.36% spreads) and `fmt/char` -0.52% (7/15 pairs, noisy), with neutral
`strfast.lua` controls within ±0.93%.
The phase-146 recorded pinned full-suite same-runner A/B in `BENCH_LOG.md` is
**-1.8916%** per-row median geometric mean / **-2.3117%** totals (60/103
faster; mean delta -1.4627%, median |delta| 0.0605%, 93/103 within ±1%,
96/103 within ±2%; all 103 checksums identical; `raw/access` -45.92% at
19.770 -> 10.691 ms, 1.02%/2.20% spreads, paired median -45.58%, 5/5 faster;
`table/reuse` -45.67% at 22.546 -> 12.250 ms, 0.37%/0.75%, paired median
-45.61%, 5/5; `math/sqrt` -41.67% at 21.363 -> 12.460 ms, 0.13%/0.05%,
paired median -41.66%, 5/5; `raw/equal` -19.58% at 16.239 -> 13.059 ms,
0.79%/1.34%, paired median -19.43%, 5/5; `strfast/char` -5.67% at
7.640 -> 7.207 ms, 0.33%/0.32%, paired median -5.81%, 5/5; `algorithms/matmul`
-1.28% at 9.665 -> 9.541 ms, 0.34%/0.17%, paired median -1.26%, 5/5;
excluding the seven primary target rows the other 96 rows read +0.0922% /
+0.0799% neutral, and excluding the noisy math/sub rows too -0.0384% /
-0.0614%; baseline reports record 323 traces / 0 aborts and candidate reports
325 / 0 every round, differing only in `cdata.lua` 6/0 -> 8/0), while its
targeted 15-pair A/B reads **-45.97%** on `raw/access`, **-45.55%** on
`table/reuse`, **-41.65%** on `math/sqrt`, **-19.52%** on `raw/equal`,
**-5.76%** on `strfast/char` and **-1.09%** on `algorithms/matmul` (all 15/15
pairs faster), with layout-noise `math/pow` +17.08% and `math/ldexp` +1.37%
on identical IR.
The phase-145 recorded pinned full-suite same-runner A/B in `BENCH_LOG.md` is
**-0.6291%** per-row median geometric mean / **-0.4908%** totals (54/103
faster; mean delta -0.4968%, median |delta| 0.0849%, 98/103 within ±1%,
101/103 within ±2%; all 103 checksums identical; `iter/pairs` -42.60% at
17.567 -> 10.083 ms, 0.11%/0.28% spreads, paired median -42.60%, 5/5 faster;
excluding it the other 102 rows read -0.0929% / -0.0457% neutral, and
excluding the layout-sensitive `cdata/divmod` row too +0.0375% / +0.0528%;
baseline reports record 322 traces / 0 aborts and candidate reports 323 / 0
every round, differing only in `iter.lua` 13/0 -> 14/0 with the other 23
per-file `-jv` rows identical), while its targeted 15-pair A/B reads
**-42.51%** on `iter/pairs` (17.567 -> 10.100 ms; paired median -42.53%;
15/15 faster; 0.57%/1.17% spreads) with neutral controls `iter/next`
(+0.08%) and `iter/ipairs` (-0.10%).
The phase-144 recorded pinned full-suite same-runner A/B in `BENCH_LOG.md` is
**+0.0444%** per-row median geometric mean / **+0.0470%** totals (46/103
faster; mean delta +0.0577%, median |delta| 0.0911%, 94/103 within ±1%,
96/103 within ±2%; all 103 checksums identical; `strops/lower` -2.77% at
10.182 -> 9.900 ms, 0.32%/0.69% spreads, paired median -2.65%, 5/5 faster;
`strops/upper` -2.99% at 10.172 -> 9.868 ms, 0.12%/0.30% spreads, paired
median -2.99%, 5/5 faster; `strops/reverse` -4.43% at 9.696 -> 9.266 ms,
0.72%/0.37% spreads, paired median -4.51%, 5/5 faster; excluding those three
targets plus the layout-sensitive `cdata/divmod` row (+14.19% at 11.482 ->
13.111 ms, 0/5 faster), the other 99 rows read +0.0170% / +0.0105% neutral;
baseline and candidate carry 321/2-or-323/6 known retried `algorithms.lua`
helper attempts per report with 23/24 per-file `-jv` rows identical in
rounds 1, 3 and 5 and all 24/24 in rounds 2 and 4), while its targeted
15-pair A/B reads **-2.80%** on `strops/lower` (10.207 -> 9.921 ms; paired
median -2.81%; 15/15 faster; 0.6%/0.7% spreads), **-3.08%** on
`strops/upper` (10.182 -> 9.868 ms; paired median -3.08%; 15/15 faster;
0.6%/0.7% spreads) and **-4.59%** on `strops/reverse` (9.714 -> 9.268 ms;
paired median -4.59%; 15/15 faster; 2.5%/0.4% spreads).
The phase-143 recorded pinned full-suite same-runner A/B in `BENCH_LOG.md` is
**-0.5362%** per-row median geometric mean / **-0.5275%** totals (56/103
faster; mean delta -0.4955%, median |delta| 0.0720%, 94/103 within ±1%,
97/103 within ±2%; all 103 checksums identical; `buffer/putf` -14.95% at
11.385 -> 9.683 ms, 0.82%/0.48% spreads, paired median -14.92%, 5/5 faster;
`string/format` -3.42% at 10.172 -> 9.824 ms, 2.28%/1.69% spreads, 5/5 faster;
excluding the target rows plus the noisy conversion rows the other 99 rows
read -0.0120% / -0.0340% neutral; candidate and baseline each 324 traces / 1
known retried `algorithms.lua` helper abort per report with all 24 per-file
`-jv` rows identical), while its targeted 15-pair A/B reads **-14.89%** on
`buffer/putf` (11.391 -> 9.695 ms; paired median -14.91%; 15/15 faster;
0.89%/0.71% spreads) and **-2.29%** on `string/format` (10.126 -> 9.894 ms;
paired median -1.59%; 15/15 faster; 3.54%/4.88% spreads), with neutral
buffer/string controls and noisy conversion rows.
The phase-142 recorded pinned full-suite same-runner A/B in `BENCH_LOG.md` is
**-0.1895%** per-row median geometric mean / **-0.0944%** totals (47/103
faster; mean delta -0.1645%, median |delta| 0.0578%, 92/103 within ±1%,
96/103 within ±2%; all 103 checksums identical; excluding the target
`string/find` row, the other 102 rows read -0.0016% geomean / +0.0617% totals
neutral; `string/find` -17.62% at 14.805 -> 12.197 ms, 0.80%/0.18% spreads,
paired median -17.67%, 5/5 rounds faster; candidate and baseline each 322
traces / 0 aborts per report with all 24 per-file `-jv` rows identical), while
its targeted 15-pair A/B reads **-17.57%** on `string/find` (14.783 ->
12.185 ms; paired median -17.59%; 15/15 faster; range -18.46%..-17.07%),
with `string/concat` (-0.77%, 11.873 -> 11.782 ms) and `string/format`
(-0.04%, 8.103 -> 8.100 ms) layout-noise controls.
The phase-141 recorded pinned full-suite same-runner A/B in `BENCH_LOG.md` is
**-0.6157%** per-row median geometric mean / **-0.5506%** totals (59/103
faster; mean delta -0.5372%, median |delta| 0.0767%, 93/103 within ±1%,
99/103 within ±2%; all 103 checksums identical; excluding the two target rows
`buffer/codec` and `buffer/encbuf`, the other 101 rows read -0.1526% geomean /
-0.0947% totals, and excluding the layout-sensitive `ffi/copy_big` row too the
remaining 100 rows read +0.0753% / +0.0902% neutral; `buffer/codec` -22.25% at
12.924 -> 10.049 ms, 0.42%/2.04% spreads and `buffer/encbuf` -20.57% at
16.447 -> 13.064 ms, 1.67%/6.71% spreads; candidate and baseline each 322
traces / 0 aborts per report with all 24 per-file `-jv` rows identical), while
its targeted 15-pair A/B reads **-24.56%** on `buffer/encbuf` (16.262 ->
12.268 ms; paired median -25.57%; 15/15 faster) and **-22.45%** on
`buffer/codec` (12.995 -> 10.077 ms; paired median -22.39%; 15/15 faster),
with neutral `buffer/get` (+0.02%), `buffer/put` (+0.04%), `buffer/skip`
(+0.03%), `buffer/putf` (-0.15%), `buffer/ref` (+0.15%) and `buffer/reserve`
(+0.41%) controls. The phase-140 recorded pinned full-suite same-runner A/B in `BENCH_LOG.md` is
**-1.7038%** per-row median geometric mean / **-1.8799%** totals (53/103
faster; mean delta -1.3152%, median |delta| 0.1087%, 91/103 within ±1%,
99/103 within ±2%; all 103 checksums identical; excluding the target
`iter/next` row, the other 102 rows read -1.0819% geomean / -1.4415% totals;
excluding the target plus the two noisy conversion rows, the other 100 rows
read -0.0528% geomean / -0.0540% totals, neutral, and excluding
`algorithms/comparator_sort` as well the remaining 99 rows read -0.0388% /
-0.0515% totals; `iter/next` was -48.34% at 16.206 -> 8.372 ms, 3.22%/0.61%
spreads, `iter/ipairs` -0.14% and `iter/pairs` -0.23%; candidate and baseline
each 322 traces / 0 aborts per report with all 24 per-file `-jv` rows
identical), while its targeted 15-pair A/B reads **-47.18%** on `iter/next`
(15.872 -> 8.384 ms; paired median -47.14%; 15/15 faster), with neutral
`iter/ipairs` (+0.01%) and `iter/pairs` (+0.03%) controls. The phase-139
recorded pinned full-suite same-runner A/B in `BENCH_LOG.md` is
**-0.7075%** per-row median geometric mean / **+0.0280%** totals (56/103
faster; mean delta -0.4778%, median |delta| 0.5507%, 77/103 within ±1%,
94/103 within ±2%; all 103 checksums identical; excluding the three target
rows, the other 100 rows read +0.3265% geomean / +0.4861% totals, and
excluding the targets plus the two noisy conversion rows, the remaining 98
rows read -0.1090% geomean / -0.0820% totals, neutral; `table/concat_bounds`
was -29.16% at 6.546 -> 4.637 ms, 1.28%/2.22% spreads, `table/concat_num`
-25.50% at 6.489 -> 4.834 ms, 3.31%/1.55% spreads and
`table/concat_sepnum` -34.17% at 6.459 -> 4.252 ms, 2.83%/1.86% spreads;
candidate and baseline each 322 traces / 0 aborts per report with all 24
per-file `-jv` rows identical), while its targeted 15-pair A/B reads
**-28.88%** on `table/concat_bounds` (6.617 -> 4.706 ms; paired median
-29.28%; 15/15 faster), **-26.02%** on `table/concat_num` (6.673 -> 4.937 ms;
paired median -25.95%; 15/15 faster) and **-33.44%** on `table/concat_sepnum`
(6.513 -> 4.335 ms; paired median -33.58%; 15/15 faster). The phase-138 recorded pinned full-suite same-runner A/B in `BENCH_LOG.md` is
**-0.6504%** per-row median geometric mean / **-0.3817%** totals (53/103
faster; mean delta -0.4979%, median |delta| 0.7495%, 69/103 within ±1%,
99/103 within ±2%; all 103 checksums identical; excluding `buffer/putf` and
`string/format`, the other 101 rows read +0.0478% geomean / +0.0942% totals,
neutral; `buffer/putf` itself was -44.29% at 12.174 -> 6.782 ms,
3.53%/4.54% spreads and `string/format` -12.66% at 8.057 -> 7.037 ms,
3.80%/2.42% spreads; candidate and baseline each 322 traces / 0 aborts per
report with all 24 per-file `-jv` rows identical), while its targeted 15-pair
A/B reads **-43.11%** on `buffer/putf` (11.905 -> 6.773 ms; paired median
-43.33%; 15/15 faster) and **-13.12%** on `string/format` (8.016 -> 6.964 ms;
paired median -13.99%; 15/15 faster). The phase-137 recorded pinned full-suite same-runner A/B in `BENCH_LOG.md` is
**-0.8714%** per-row median geometric mean / **-0.6415%** totals (59/103
faster; mean delta -0.5990%, median |delta| 0.2855%, 94/103 within ±1%,
101/103 within ±2%; all 103 checksums identical; excluding `strfast/char`,
the other 102 rows read -0.0421% geomean / -0.0084% totals, neutral;
`strfast/char` itself was -57.62% at 14.155 -> 5.999 ms, 2.21%/2.03%
spreads; candidate and baseline each 322 traces / 0 aborts per report with
all 24 per-file `-jv` rows identical), while its targeted `strfast/char` A/B
reads **-57.57%** over 15 interleaved pairs (15/15 faster; paired median
-57.61%; 13.672 -> 5.801 ms; checksum `253499944`). The phase-136 recorded
pinned full-suite same-runner A/B in `BENCH_LOG.md` is
**-0.0229%** per-row median geometric mean / **-0.0419%** totals (47/103
faster; mean delta -0.0212%, median |delta| 0.0779%, 96/103 within ±1%,
101/103 within ±2%; all 103 checksums identical; excluding `iter/next`, the
other 102 rows read +0.0051% geomean, neutral; `iter/next` itself was -2.84%
at 19.697 -> 19.138 ms, 0.32%/0.35% spreads; candidate rounds carried 321/2,
323/6, 321/2, 321/2 and 323/6 traces/raw aborts vs baseline 321/2, 323/6,
321/2, 321/2 and 321/2, all known `algorithms.lua` helper attempts with
24-file per-file rows identical in rounds 1-4 and round 5 differing only
`algorithms.lua` 89/2 vs 91/6), while its targeted `iter/next` A/B reads
**-2.60%** over 15 interleaved pairs (14/15 faster; paired median -2.57%;
19.727 -> 19.214 ms; checksum `64000800000`). The phase-135 recorded pinned
full-suite same-runner A/B in `BENCH_LOG.md` is
**-1.8902%** per-row median geometric mean / **-0.7602%** totals (64/103
faster; mean delta -0.8623%, median |delta| 0.0792%, 94/103 within ±1%,
99/103 within ±2%; all 103 checksums identical; candidate and baseline each
322 traces / 0 aborts per report with all 24 per-file `-jv` rows identical),
while its targeted `math/pow` A/B reads **-85.41%** over 15 interleaved pairs
(15/15 faster; paired median -85.41%; 20.856 -> 3.042 ms; checksum
`104857500000`). The phase-134 recorded pinned full-suite same-runner
A/B in `BENCH_LOG.md` is **-0.3295%** per-row median geometric mean /
**-0.149%** totals (49/103 faster; mean delta -0.3097%, median |delta|
1.2102%, 43/103 within ±1%, 76/103 within ±2%; all 103 checksums identical;
candidate and baseline each 324 traces / 1 known retried abort per report with
all 24 per-file `-jv` rows identical), while its targeted coroutine A/B reads
**-4.49%** (`coroutine/resume`) and **-4.31%** (`coroutine/wrap`) over 15
interleaved pairs (paired median -4.75% / -3.95%; 15/15 and 13/15 pairs
faster; row-median geomean -4.40%; checksums `80000200000` / `320000400000`).
The phase-133 recorded pinned full-suite same-runner A/B in `BENCH_LOG.md` is
**-0.0189%** per-row median geometric mean / **+0.065%** totals (48/103
faster; mean delta -0.0090%, median |delta| 0.3926%, 88/103 within ±1%,
96/103 within ±2%; all 103 checksums identical; candidate 322 traces /
0 aborts per report vs baseline 321 / 0, with 22/24 per-file `-jv` rows
identical and layout-sensitive `algorithms.lua` 90 vs 88 and `strfast.lua`
13 vs 14 differing), while its targeted parse macro A/B reads **-20.66%**
(15/15 pairs faster; paired median -20.84%, range -17.48%..-21.49%;
948.655 -> 752.673 ms; checksum `59904000 42`). The
phase-132 recorded pinned full-suite same-runner A/B in `BENCH_LOG.md` is
**-0.2211%** per-row median geometric mean / **-0.321%** totals (55/103
faster; mean delta -0.1584%, median |delta| 0.0666%, 92/103 within ±1%,
99/103 within ±2%; all 103 checksums identical; a separate per-file `-jv`
pass records 321 traces / 0 aborts on both builds with all 24 rows identical;
`pattern/gmatch` +0.90%, `pattern/gsub` -1.19%, `pattern/match` +0.14%,
`string/find` -0.06%), while its targeted JSON-style capture-find A/B reads
**-49.96%** (`single`), **-50.15%** (`stream`) and **-48.10%** (`scan`),
**-49.41%** row-median geomean over 15 interleaved pairs. The
phase-131 recorded pinned full-suite same-runner A/B in `BENCH_LOG.md` is
**-0.0297%** per-row median geometric mean / **-0.000%** totals (43/103
faster; mean delta -0.0286%, median |delta| 0.0574%, 97/103 within ±1%,
102/103 within ±2%; all 103 checksums identical; candidate and baseline each
record 321 traces / 0 aborts in every report with all 24 per-file `-jv` rows
identical; `fmt/int` -1.80%, `bit/hex` -0.82%, `string/format` +0.11%),
while its targeted hex A/B reads **-3.48%** (`widthhex`), **-3.53%**
(`plainhex`) and **-3.19%** (`allhex`), **-3.44%** row-median geomean over
15 interleaved pairs, and a separate `bench/fmt.lua` 15-pair run reads
`fmt/int` **-1.62%**. The
phase-130 recorded pinned full-suite same-runner A/B in `BENCH_LOG.md` is
**-0.0022%** per-row median geometric mean / **-0.014%** totals (53/103
faster; mean delta +0.0041%, median |delta| 0.8103%, 61/103 within ±1%,
97/103 within ±2%; all 103 checksums identical; candidate and baseline each
record 321 traces / 0 aborts in every report with all 24 per-file `-jv` rows
identical; candidate spreads 2.2-8.2% and baseline 3.1-8.2%), while its
targeted dense-double sort A/B reads **-21.38%** (`sort_dense_dbl`),
**-19.72%** (`sort_dense_shapes`), **-31.39%** (`sort_dense_cutoff`) and
**-21.95%** (`tables_macro`), **-23.78%** paired geomean over 15 interleaved
pairs, all checksums matching. The phase-129 recorded pinned full-suite
same-runner A/B reads **+0.0130%** per-row median geometric mean / **+0.086%**
totals (46/103 faster; mean delta +0.0172%, median |delta| 0.1293%, 93/103
within ±1%, 98/103 within ±2%; all 103 checksums identical; candidate and
baseline each record 321 traces / 0 aborts in every report, with all 24
per-file `-jv` rows identical; `pattern/gmatch` -3.1%, `pattern/gsub` -0.5%,
`pattern/match` -0.3%). Its targeted 12-row
class-scan A/B reads **-1.150%** geomean (9/12 faster; `t/gmatch_cap` -3.17%,
`t/gsub_neg` -3.14%, `t/gsub_w` -2.96%, `t/gsub_d` -2.81%,
`t/gmatch_pair` -1.93%) and the shipped three-row `bench/pattern.lua` set
reads **-0.975%** (3/3 faster; `pattern/gmatch` -2.25%, `pattern/gsub`
-0.43%, `pattern/match` -0.23%). The full method and 103-row table are in
`BENCH_LOG.md`.
The one large regression found by an earlier comparison (`buffer/putf`,
+45.9%) is fixed: it runs 63.1% faster than upstream in the latest
post-phase-153 refresh (9.915 vs 26.849 ms, 0.7%/1.0% spreads; 63.1% in the
post-phase-152 refresh, 9.912 vs 26.837 ms, 0.2%/68.7% spreads; 64.1% in the
post-phase-151 refresh, 7.439 vs 20.694 ms, 2.8%/0.4% spreads; 61.7% in the
post-phase-150 refresh, 6.349 vs 16.562 ms, 12.8%/0.8% spreads; 63.1% in the
post-phase-149 refresh, 9.910 vs 26.877 ms, 1.1%/1.1% spreads; 63.1% in the
post-phase-148 refresh, 9.926 vs 26.935 ms, 0.6%/1.4% spreads; 62.7% in the
post-phase-146 refresh, 6.289 vs 16.846 ms, 3.4%/1.3% spreads; 62.2% in the
post-phase-145 refresh, 7.831 vs 20.719 ms, 0.3%/0.3% spreads; 62.1% in the
post-phase-144 refresh, 7.845 vs 20.690 ms, 0.4%/0.3% spreads; 63.9% in the
post-phase-143 refresh, 9.699 vs 26.889 ms, 0.6%/1.1% spreads; 57.8% in the
post-phase-142 refresh, 8.722 vs 20.686 ms, 2.6%/0.5% spreads; 59.0% in the
post-phase-141 refresh, 6.911 vs 16.871 ms, 4.8%/0.5% spreads; 54.9% in the
post-phase-140 refresh, 9.358 vs 20.749 ms, 2.5%/1.2% spreads; 58.2% in the
post-phase-139 refresh, 6.564 vs 15.699 ms, 1.8%/4.2% spreads; 58.4% in the
post-phase-138 refresh, 6.609 vs 15.893 ms, 3.6%/4.5% spreads; 24.6% in the
post-phase-137 refresh, 11.762 vs 15.596 ms, 6.0%/7.6% spreads; 24.3% in the
post-phase-136 refresh, 20.381 vs 26.913 ms, 0.5%/0.9% spreads; 21.6% in the
post-phase-135 refresh, 20.823 vs 26.549 ms, 1.2%/0.4% spreads; 24.8% in the
post-phase-134 refresh, 11.082 vs 14.736 ms, 1.6%/1.8% spreads; 18.7% in the
post-phase-133 refresh, 17.583 vs 21.628 ms, 1.9%/0.6% spreads; 21.1% in the
phase-109 refresh, 13.278 vs 16.830 ms, 0.5%/0.4% spreads). The `iter/next`
locality regression of the phase-47 string pool (+15.9%) was fixed by phase
52; the latest post-phase-153 refresh reads -50.1% (9.623 vs 19.293 ms,
1.0%/0.7% spreads; post-phase-152 -50.2%, 9.597 vs 19.282 ms, 1.2%/0.6%
spreads; post-phase-151 -48.7%, 8.410 vs 16.387 ms, 0.8%/1.1%
spreads; post-phase-150 -32.3%, 10.041 vs 14.821 ms, 4.3%/6.2%
spreads; post-phase-149 -49.9%, 9.625 vs 19.227 ms, 1.3%/0.5%
spreads; post-phase-148 -50.2%, 9.669 vs 19.402 ms, 1.1%/0.9%
spreads; post-phase-146 -31.4%, 10.347 vs 15.087 ms,
2.4%/1.9% spreads; post-phase-145 -49.0%, 8.383 vs 16.423 ms,
0.9%/0.7% spreads; post-phase-144 -49.0%, 8.358 vs 16.391 ms,
0.9%/0.5% spreads; post-phase-143 -50.7%, 9.640 vs 19.561 ms,
0.9%/4.5% spreads; post-phase-142 -49.0%, 8.382 vs 16.450 ms,
0.9%/0.8% spreads; post-phase-141 -31.8%, 10.377 vs 15.213 ms, 1.1%/1.7%
spreads; post-phase-140 -49.0%, 8.382 vs 16.433 ms, 1.0%/0.8%
spreads; post-phase-139 -1.7%, 13.435 vs 13.661 ms, 4.1%/2.9%
spreads; post-phase-138 -0.4%, 13.670 vs 13.725 ms, 1.8%/3.6%
spreads; post-phase-137 +0.4%, 13.768 vs 13.707 ms, 7.0%/7.2%
spreads; post-phase-136 -0.7%, 19.127 vs 19.270 ms, 1.4%/0.9% spreads;
post-phase-135 +1.8%, 21.516 vs 21.140 ms, 1.0%/0.6% spreads),
within the refresh drift seen on that row.
The largest current positive rows are `cdata/tonumber` +3.1% (25.656 vs
24.878 ms, 0.4%/0.2% spreads), `algorithms/sieve` +1.3% (33.357 vs 32.939
ms, 4.3%/25.9%), `ffi/copy_big` +0.6% (16.632 vs 16.538 ms, 4.0%/0.3%),
`refl/debug_getmetatable` +0.4% (24.984 vs 24.884 ms, 1.3%/1.4%),
`cdata/arith` +0.3% (20.852 vs 20.782 ms, 0.2%/1.1%), plus +0.2% rows
(`call/pcall`, `call/xpcall`, `bit/mix`) and +0.1% rows (`call/vararg`,
`ffi/cast`); the remaining rows are within ±0.1%.
These move within the refresh spreads; the post-phase-151 values were
`ffi/copy_big` +1.3% (15.608 vs 15.405 ms, 0.8%/1.2% spreads),
`cdata/tonumber` +1.0% (22.043 vs 21.823 ms, 0.1%/0.1% spreads),
`math/random` +0.7% (15.758 vs 15.655 ms, 1.1%/0.5%),
`algorithms/search` +0.5% (21.654 vs 21.553 ms, 0.2%/0.1%) and
`algorithms/sieve` +0.1% (27.588 vs 27.551 ms, 5.0%/6.2%), while the post-phase-149 values were `cdata/tonumber` +1.4%
(25.239 vs 24.885 ms), `ffi/copy_big` +0.6% (16.650 vs 16.546 ms),
`refl/debug_getmetatable` +0.5%, `cdata/arith` +0.2% and `unpack/spread`
+0.2%, the post-phase-148 values were `cdata/tonumber`
+1.4%, `refl/debug_getmetatable` +0.9%, `ffi/copy_big` +0.6%, `cdata/arith`
+0.5% and `algorithms/sieve` +0.2%, and the post-phase-146 values were
`ffi/copy_big` +2.1%, `algorithms/fib` +1.1%, `algorithms/sieve` +0.9%,
`io/flush` +0.2% and `cdata/arith` +0.2%.
`ffi/copy_big` remained layout-sensitive after the earlier +24.2%
post-phase-114 refresh (differing setup trace 18 via the documented
`fold_intmod_magic` expansion); the post-phase-126 refresh read -1.3% (15.194
vs 15.391 ms, 9.8%/0.6% spreads), the post-phase-127 refresh read -31.3%
(13.038 vs 18.965 ms, 0.2%/0.5% spreads), the post-phase-128 refresh read
+1.8% (16.833 vs 16.542 ms, 0.2%/1.1% spreads), the post-phase-129 9-report
refresh read -0.1% (16.598 vs 16.622 ms, 1.2%/1.1% spreads), the
post-phase-129 discovery refresh read -2.0% (14.164 vs 14.448 ms, 1.0%/2.7%
spreads), the post-phase-130 refresh read -3.8% (7.637 vs 7.936 ms,
4.4%/4.9% spreads), the post-phase-131 refresh read +1.9% (9.276 vs
9.101 ms, 0.8%/2.6% spreads), the post-phase-132 refresh read -2.0%
(9.113 vs 9.301 ms, 0.1%/0.3% spreads), the post-phase-133 refresh read
+2.2% (14.952 vs 14.629 ms, 2.9%/1.7% spreads), the post-phase-134 refresh
read +32.3% (10.077 vs 7.619 ms, 4.5%/3.6% spreads), the post-phase-135
refresh read +44.4% (26.761 vs 18.527 ms, 0.3%/0.5% spreads), the
post-phase-136 refresh read +2.0% (16.909 vs 16.585 ms, 0.2%/0.8% spreads),
the post-phase-137 refresh read +30.3% (10.601 vs 8.135 ms, 5.2%/4.8%
spreads), the post-phase-138 refresh read +29.7% (10.651 vs 8.209 ms,
2.9%/1.8% spreads), the post-phase-139 refresh read +28.8% (10.633 vs 8.257
ms, 2.4%/3.1% spreads), the post-phase-140 refresh read +26.0% (19.428 vs
15.418 ms, 0.4%/0.8% spreads), the post-phase-141 refresh read +2.2% (9.538
vs 9.330 ms, 0.2%/0.1% spreads), the post-phase-142 refresh read +1.6%
(15.626 vs 15.383 ms, 0.8%/0.5% spreads), the post-phase-143 refresh read
+0.3% (16.730 vs 16.681 ms, 0.7%/0.7% spreads), the post-phase-144 refresh
read -1.9% (15.247 vs 15.543 ms, 7.4%/2.9% spreads), the post-phase-145
refresh read +1.5% (15.602 vs 15.378 ms, 0.5%/0.4% spreads), the
post-phase-148 refresh read +0.6% (16.700 vs 16.599 ms, 1.4%/1.3% spreads;
the root cause remains a discovery finding, not a queued optimization; the
post-phase-146 value was +2.1%, 9.533 vs 9.339 ms, 0.1%/2.5% spreads), the
latest post-phase-149 refresh read +0.6% (16.650 vs 16.546 ms, 0.4%/0.7%
spreads), the post-phase-150 refresh read +2.1% (11.984 vs 11.735 ms,
11.1%/7.7% spreads), the post-phase-151 refresh read +1.3% (15.608 vs
15.405 ms, 0.8%/1.2% spreads), the post-phase-152 refresh read +0.6% (16.632
vs 16.538 ms, 4.0%/0.3% spreads), and the current post-phase-153 refresh
reads +0.9% (16.689 vs 16.538 ms, 0.5%/1.2% spreads). The memory-copy canary
`ffi/memcpy` reads +0.1% (20.595 vs 20.569 ms, 0.1%/0.4% spreads), while the
FFI cache-layout rows `ffi/copy` and `ffi/fill_big` read +0.1% (18.710 vs
18.699 ms, 0.4%/0.4% spreads) and -0.8% (16.691 vs 16.826 ms, 0.2%/0.3%
spreads), and `ffi/fill` reads -22.2% (15.618 vs 20.084 ms, 0.3%/0.3%
spreads); the post-phase-152 values were `ffi/memcpy` -0.1% (20.552 vs
20.571 ms), `ffi/copy` -0.1%, `ffi/fill_big` -0.1% and `ffi/fill` -22.4%
(15.586 vs 20.090 ms), the post-phase-151 values were `ffi/memcpy` +0.1%
(18.182 vs
18.168 ms), `ffi/copy` -0.2%, `ffi/fill_big` -2.6% and `ffi/fill` -21.6%
(12.914 vs 16.476 ms), prior post-phase-149 values were `ffi/memcpy` -0.1%
(20.558 vs 20.576 ms), `ffi/copy` +0.0%, `ffi/fill_big` -0.9% and
`ffi/fill` -22.3% (15.597 vs 20.078 ms), and earlier refreshes are recorded
in the log.
Phase 80's word-wise
`string.lower`/`upper`/`reverse` transforms cut `strops/lower`,
`strops/upper` and `strops/reverse` by **58.8%**, **58.6%** and **59.2%**
versus upstream in the phase-109 refresh (11.564 vs 28.044, 11.656 vs 28.165
and 11.174 vs 27.370 ms), and its full-suite same-runner A/B
reads -1.991%
geometric mean. Phase 81 specialized the intern hit/miss paths and restored
the direct GC rescue check (a state precheck measured ~6% slower on
`string.char`); its full-suite same-runner A/B reads **-0.206% geometric mean
/ -0.201% totals**, with `buffer/set` -12.66%, `string/concat` -10.46%,
`buffer/get` -9.48% and `table/hash_sum` -7.35%. Phase 82 colocates
small-table array and hash nodes in one block with lean free/dup paths; its
full-suite A/B is neutral (+0.208% geomean / +0.072% totals) while targeted
table-lifecycle macros read -6.2% to -27.2% (e.g. `tablesexact` -14.4%,
`tnew4` -27.2%, `hashshape1..4` -25.5%..-24.6%, `tables` -6.5%). Phase 83
trims GC sweep/mark cost in `src/lj_gc.c` with a local gray-list head,
pointer-increment strong-table walks and early hot prefetch of the next
object/string node; its eight GC-focused macro workloads read **-3.869%
paired-median geometric mean** (all faster, -0.59%..-5.74%), while the
full-suite same-runner A/B is neutral (-0.074% geomean / -0.017% totals, all
checksums and per-file `-jv` counts identical). The phase-84 discovery turn
profiled four deterministic macros and the full suite (no `src/` edit):
`match()`/`bclass_find_start()` still dominate tokenizing, `str_find_aux()`
dominates JSON scans, and `lj_str_new()` plus the integer/buffer concat path
dominate table/alloc churn. Phase 85 implements the queued word-wise
compiled-class scan task: SSE2/SWAR range chunks with a 12-byte scalar
prefix and exact scalar fallback replace byte-at-a-time class run/search
scans. Its 40-row targeted macro set reads **-45.05% geometric mean**
(38/40 faster; long runs and misses -46%..-86%, short rows within noise),
while the full-suite same-runner A/B reads **-0.231% geometric mean / -0.131%
totals** (median abs delta 0.156%, 90/103 within ±1%, 93/103 within ±2%;
`pattern/gmatch` -4.20%, `pattern/gsub` -4.03%, `pattern/match` -2.06%;
checksums identical and 0 aborts on both builds, candidate 303 vs baseline
304 traces from the layout-sensitive `strfast.lua` 14 vs 13 split). Four of
the five queued tasks remained in `TASKS.md` after phase 85. Phase 86
implements the queued Task 5 integer/buffer path: a shared inline digit
writer `strfmt_wint_core()` serves both `lj_strfmt_wint()` and an in-capacity
`lj_strfmt_putint()` (cold `LJ_NOINLINE lj_strfmt_putint_slow()` grow
helper), and `lj_buf_putstr()` copies strings up to 16 bytes in capacity with
overlapping 8/4/2/1-byte loads and stores instead of calling `memcpy`
(longer/grow/COW path in `LJ_NOINLINE lj_buf_putstr_slow()`). Its full-suite
same-runner A/B reads **-0.511% geometric mean / -0.445% totals** (five
interleaved rounds all negative, median abs delta 0.089%, 93/103 within ±1%,
98/103 within ±2%; `fmt/str` -21.66%, `buffer/putf` -12.30%, `string/concat`
-4.97%, `string/format` -4.08%, `pattern/gsub` -2.38%, `table/hash_sum`
-1.98%; checksums identical and 0 aborts on both builds, 303 traces per
report on both). Three of the five queued tasks remained in `TASKS.md`.
Phase 87 implements the queued Task 3 pattern-frame shrink: `min_expand()` is
`LJ_NOINLINE`, reducing `match()`'s saved registers from 6 to 2 and its stack
frame from 72 to 56 bytes while keeping the phase-79 literal tails and
capture-close helpers. Its full-suite same-runner A/B reads **-0.057%
geometric mean / -0.020% totals** (median abs delta 0.054%, 99/103 within
±1%, 101/103 within ±2%, 59/103 rows faster; `pattern/gsub` -3.95%,
`pattern/gmatch` -2.43%, `pattern/match` -0.10%; checksums identical and 0
aborts on both builds, 303 traces per report on both), while the targeted
5-round `pattern.lua` suite reads -2.06% geomean (all five rounds negative)
and the deterministic text macro tokenize loop reads -9.55%. Two queued
tasks remained in `TASKS.md` after phase 87. Phase 88 implements the queued
Task 4 compact intern hit-cache tag: the 16-bit tag now occupies the low bits
of the packed slot with the 48-bit pointer shifted above it, and one
golden-ratio product of the content signature supplies both the 8192-slot
index and the low ten signature tag bits (short keys also encode exact length;
long keys map a zero fragment to tag 1). Its full-suite same-runner A/B reads
**-0.215% geometric mean / -0.159% totals** (all five rounds negative,
-0.098%..-0.533%; median abs delta 0.115%, 88/103 within ±1%, 98/103 within
±2%, 61/103 rows faster; `strfast/sub` -3.92%, `buffer/set` -3.01%,
`bit/hex` -2.21%, `fmt/char` -2.06%, `string/format` -1.45%,
`table/hash_sum` -1.07%; checksums identical and 303 traces / 0 aborts per
report on both builds), while the persistent hit-cache macro reads -1.50%
short, -2.27% medium and -0.27% long (paired medians -1.23%, -1.41%, -0.61%;
4/5 faster each). One queued task remains in `TASKS.md`. Phase 89 implements
the queued Task 1 single-class pattern leaf. The inherited working tree
already had the class scanner/rewrite leaves and a helper parser; this phase
removes the duplicate per-call parser, caches the single-class classification
in `GCstr.hashalg` via `lj_str_is_singleclass()`, and adds a lean
`str_find_class_entry()` that mirrors `str_find_fixed()`'s argument/start
handling and calls the class leaf without reserving `str_find_aux()`'s frame
or a `MatchState`; `string.gsub()` takes the same cached classification with
its existing length guard. Its 18-row targeted macro A/B against clean
phase-88 HEAD `98eef29` reads **-3.879% geometric mean** over nine
interleaved pairs (`json_macro` -10.97%, `text_macro` -14.72%,
`find_bracket_scan` -12.68%, `find_bracket_short` -9.58%,
`find_d_hit_loop` -6.97%, `gsub_bracket_short` -2.37%; all checksums
identical), while the full-suite same-runner A/B is neutral (+0.039%
med-of-five geomean / +0.048% totals, median abs delta 0.044%, 99/103 within
±1%, 103/103 within ±2%, all checksums and per-file `-jv` tables identical
with 303 traces / 0 aborts per report), as expected because the suite's
pattern rows use captures/quantifiers and its `string/find` row searches plain
fixed text; the targeted `pattern.lua`/`string.lua` rerun is likewise neutral
(+0.226% / +0.070% geomean). The new cache/entry tests bring
`test_pattern_class_leaf.lua` to 866 assertions, a 7,152-case differential
fuzz prints identical output and digest, deterministic `-jv`/`-jdump=i`
checks match (8 traces / 0 aborts, 90-line dump identical), and `./check.sh`
exits 0 with 100 regression files. Phase 89 left no queued tasks in
`TASKS.md`. The following dedicated discovery turn (phase 90, no `src/`
change) archived older entries, profiled seven deterministic realistic macros
and the full suite with `perf` plus `-jv`, and queued five new `src/` tasks
(quantified single-class `find()` leaf, capture-close/`gmatch` overhead,
short-string `lj_str_cmp()`, string-key table insert/set path, and
Lua-comparator `table.sort` overhead); its fresh upstream comparison reads
**0.7109 (-28.91%)** with per-file `-jv` counts identical on all 24 files in
all 10 reports and ran to support those tasks. Task 3 (short-string
`lj_str_cmp()`) landed in phase 91: `lj_str_cmp()` now hoists `strdata()` and
replaces the data-dependent partial-tail shift branch with a branchless
unsigned mask, so mixed short-length comparisons no longer mispredict on
whether a mismatching word is full or partial. Its four recreated
string-order macros against clean HEAD `6c52457` read -5.07% to -10.47% on
the mixed sort/tokenizer rows (four-row geomean -6.14%; the artificial
all-prefix `strcmp` row is +1.10% inside spread), while the full-suite
same-runner A/B is neutral (-0.049% median-of-five geomean / -0.070% totals,
median abs delta 0.333%, 88/103 within ±1%, 102/103 within ±2%, all checksums
and 303-trace `-jv` tables identical). The new `test_str_cmp_short.lua` adds
14 assertions, deterministic `-jv`/`-jdump=i` checks match (10 traces, 0
aborts, 223-line normalized dump identical except a 4-byte `-jdump` GC-count
difference), and `./check.sh` exits 0 with 101 regression files. Task 3 is
cleared from `TASKS.md`; four queued tasks remained (Tasks 1, 2, 4 and 5). Its
fresh upstream comparison reads **0.7249 (-27.51%)**. Phase 92 implements the
queued Task 2 capture-close/rollback path: `expand_capture_close()` now closes
the capture once at the enclosing `prevcap` level across greedy backtracking
retries, restores `CAP_UNFINISHED`/`pending` only on total failure,
fast-rejects plain literal tails before touching capture state or entering
`match()`, skips `match()` for trailing end-of-pattern/`$`, and enters
`match()` after the already-verified first literal byte. Its targeted
capture-close macros read -6.45% to -27.07% (`backtrack_us` -17.68%,
`gsub_capture_retry` -27.07%, `gsub_literal_tail` -19.84%, `json_fields`
-6.45%; four-row geomean -18.09%; `gmatch_pairs` -1.01% and
`nodigit_backtrack` +0.08% neutral), while the full-suite same-runner A/B is
-0.20% med-of-five geomean / -0.15% totals (median abs delta 0.131%, 95/103
within ±1%, 102/103 within ±2%; `pattern/match` -3.56%, `pattern/gsub`
-1.89%, `pattern/gmatch` -1.01%; checksums and all 303-trace `-jv` tables
identical). The new `test_pattern_close_retry.lua` adds 31 assertions;
deterministic `-jv` checks match (4 traces, 0 aborts, 48-line normalized
`-jdump=i` identical) and a 45,210-case differential fuzz prints the same
digest; `./check.sh` exits 0 with 102 regression files. Task 2 is cleared from
`TASKS.md`; three queued tasks remain (Tasks 1, 4 and 5). Its fresh upstream
comparison reads **0.7248 (-27.52%)**. Phase 93 implements the queued Task 4
string-key table set/insert path: `lj_tab_newkey_node()` is now a small
`LJ_AINLINE` fast path and the occupied-main-slot/collision/relink/free-list/
rehash fallback moved verbatim into `LJ_NOINLINE lj_tab_newkey_slow()` (with
`rehashtab()` also `LJ_NOINLINE`), so `lj_tab_setstr()` and `lj_tab_newkey()`
inline only the empty-main-slot store and GC barrier instead of calling a
0x41d-byte helper; `lj_tab_setstr()` keeps the phase-68 probed-node reuse
without re-adding a phase-60 setter split. Its targeted string-key/record
macros against clean HEAD `99cf578` read -0.62% to -14.69% (`strkey_small`
-14.69%, `strkey_macro` -11.63%, `json_build` -9.08%, `fields_macro` -5.01%,
`tablem` -0.62%; controls `sort_only` -0.22%, `hashsum_only` -0.48% neutral;
nine interleaved pairs each, all checksums identical), while the full-suite
same-runner A/B is neutral within host drift (-0.519% med-of-eight geomean /
-0.462% totals, median abs delta 1.034%, 50/103 within ±1%, 84/103 within
±2%, 68/103 rows faster; rounds +1.998%, -3.894%, -1.818%, -3.745%, -1.699%,
+4.191%, +1.255%, -1.483%; all checksums and 303-trace / 0-abort `-jv` tables
identical). The new `test_table_newkey_str.lua` adds 15 assertions covering
colliding string buckets, Brent relinks, delete/reinsert, rehash, GC and JIT
parity; deterministic `det_strtab.lua` prints the same `acc=987360` with 11
traces / 0 aborts and an identical 379-line normalized `-jdump=i`; `./check.sh`
exits 0 with 103 regression files. Task 4 is cleared from `TASKS.md`; one
queued task remains (Task 5). Its fresh upstream comparison reads
**0.7247 (-27.53%)**. Phase 94 completes the queued Task 5 Lua-comparator
`table.sort` optimization: the inherited Lua-side state-machine helper in
`LJLIB_LUA(table_sort_lua)` now hands partitions with `u - l < 8` to a
state-3 insertion-sort leaf, cutting comparator calls while keeping raw
`TGETR`/`TSETR` accesses, the returned-`false` canonical C error and a single
loop; `src/host/buildvm_libbc.h` was regenerated with `make -C src libbc`, and
`test_bench_suite.lua` raises the `algorithms.lua` trace ceiling 92 -> 100 for
the 4-6 extra insertion-leaf traces, and `test_bench_harness.lua` accepts the
known retried `builtin:sort_lua` guard abort alongside zero aborts. Its targeted eight-report
`algorithms.lua` A/B against clean HEAD `fdacb44` reads -22.72% on
`algorithms/comparator_sort` (2.117 -> 1.636 ms, spreads 9.54%/3.06%; other
five algorithms -0.28%..-2.97%), while the five-round full-suite A/B is flat
within host/layout drift (+0.214% geomean / +0.588% totals, median abs delta
0.658%, 72/103 within ±1%, 89/103 within ±2%; target row -19.75%, base/cand
spreads 14.83%/3.97%; checksums match, 0 aborts on both builds, algorithms.lua
83 -> 89 traces, total 316 -> 322). The new `test_table_sort_lua_fast.lua`
adds 15 assertions for cutoff boundaries, ascending/descending/string/truthy
comparators, raw accesses, invalid/callback errors, GC allocation inside
comparators, JIT parity and tracing; deterministic `det_sort.lua` prints
`acc=899919437` with 54 traces / 0 aborts (base 48 / 0) and identical normalized
`-jdump=i` across repeated candidate runs over 1358 lines after masking
node-slot indices. `./check.sh` exits 0 with 104 regression files. Task 5 is
cleared from `TASKS.md`; no queued tasks remain. Its fresh upstream comparison
reads **0.7083 (-29.17%)**. The following post-phase-94 discovery turn (no
`src/` change) archived older index entries in `TASKS_OLD.md`, profiled seven
deterministic realistic macros (`json`, `text`, `tables`, `alloc`, `parse`,
`ffi`, `callbacks`; identical checksums on both builds) with `gprof` on `-pg`
builds plus `-jp=v`/`-jp=f` and `-jdump=i` on the release build, and queued
five new `src/` tasks in `TASKS.md` (single-class `string.match` leaf,
content-deduplicated compiled-class cache, dense-integer append growth path,
all-string `table.sort` specialization, and stock buffer finalizer fast path).
Its fresh upstream comparison reads **0.7104 (-28.96%)**, with trace counts
identical for 23 of 24 files in all five paired rounds (`algorithms.lua` 90/0
vs 71/0; `strfast.lua` back to 13/0 on both; over five rounds upstream records
1515 traces / 0 aborts and the candidate 1610 traces / 0 aborts).

Phase 95 implements the queued single-class `string.match()` leaf:
`string.match()` checks the cached `STR_CLASS_KIND` classification for two
string arguments and routes unadorned one-class patterns through the class-scan
leaf, mirroring `str_find_class_entry()`'s argument/start handling and reusing
`bclass_leaf_find()`/`PClassSlot` without reserving `str_find_aux()`'s pattern
frame or a `MatchState`. Its targeted parse macro reads **-10.67%** (22.937 ->
20.489 ms, spreads 6.4%/5.8%; nine interleaved pairs all faster,
-6.96%..-14.01%), while the four-report full-suite same-runner A/B is neutral
(-0.802% med-of-four geomean / -0.820% totals, median abs delta 0.984%, 53/103
within ±1%, 92/103 within ±2%, all checksums and identical 24-file `-jv` rows
with 325 traces / one known guard abort per report). The new
`test_pattern_match_class_leaf.lua` adds 125 assertions; deterministic
`det_match.lua` prints `acc=144000` with 8 traces / 0 aborts and identical
normalized `-jdump=i` over 144 lines; `./check.sh` exits 0 with 105 regression
files. Its fresh upstream comparison reads **0.7090 (-29.10%)**, with trace
counts identical for 21 of 24 files in all five paired rounds (`algorithms.lua`
92 traces / one known abort per report vs 70-71 / 0 upstream; `strfast.lua`
14/0 vs 13/0; `raw.lua` matches at 13/0 except one upstream round at 12/0; over
five rounds upstream records 1513 traces / 0 aborts and the candidate 1625
traces / 5 aborts).

Phase 96 implements the queued content-deduplicated compiled pattern-class
cache: `PClassSlot` entries are now keyed and validated by class source
content (with a direct-mapped occurrence-pointer alias memo whose byte
validation keeps recycled pattern addresses safe), so repeated `%class` or
bracket items in one pattern or across patterns share a descriptor instead of
evicting and recompiling each other. Its targeted text macro reads **-80.22%**
(116.295 -> 23.008 ms, spreads 4.5%/6.1%), with `pat_bench.lua` -3.17%,
`parse_min.lua` -2.46% and `p2.lua` -1.97% non-regression controls. Its
four-report full-suite same-runner A/B reads **-0.622% med-of-four geomean /
-0.421% totals** (median abs delta 0.107%, 87/103 within ±1%, 92/103 within
±2%; `pattern/gmatch` -8.67%, `pattern/match` -1.48%, `pattern/gsub` +0.82%;
rounds -0.959%..+0.451%; all checksums match and 23 of 24 per-file `-jv` rows
are identical, with candidate 321 traces / 0 aborts vs base 322 traces / 0
aborts per report from the layout-sensitive `strfast.lua` 13 vs 14 split).
The new `test_pattern_class_content_cache.lua` adds 830 assertions;
deterministic `det_class.lua` prints `4488` with 4 traces / 0 aborts and
identical normalized `-jdump=i` over 123 lines; `./check.sh` exits 0 with 106
regression files. Its fresh upstream comparison reads **0.7208 (-27.92%)**,
with trace counts identical for 22 of 24 files in all five paired rounds
(`algorithms.lua` 89/0 vs 71/0 upstream, `raw.lua` matching at 13/0 except one
upstream round at 12/0; over five rounds upstream records 1514 traces / 0
aborts and the candidate 1605 traces / 0 aborts).

Phase 97 implements the queued specialized all-string default `table.sort`
path: `table_sort()` checks the raw array/hash slots once (`sort_allstr()`,
skipping tables with a metatable) and selects a new
`AUXSORT_FUNC(auxsort_str, sort_comp_str)` instantiation whose comparator calls
`lj_str_cmp()` directly, eliminating per-comparison type dispatch and
metamethod fallback; mixed/metatable arrays keep `sort_comp_def()`. Its
targeted isolated all-string sort macro reads **-6.41%** (27.712 -> 25.936 ms,
spreads 5.4%/7.5%) and the tokenizer+string-sort macro reads -2.61%, with a
numeric control within layout noise. Its four-report full-suite same-runner
A/B reads **-0.009% med-of-four geomean / -0.049% totals** (median abs delta
0.098%, 93/103 within ±1%, 101/103 within ±2%; all checksums match and
per-file `-jv` rows match on all 24 files in rounds 2-4 and 23/24 in round 1,
candidate 321 traces / 0 aborts vs base 321-322 traces / 0 aborts per report).
The new `test_table_sort_string_fast.lua` adds 13 grouped assertions;
deterministic `det_sort.lua` prints `42258` with identical 5 traces / 0 aborts
and identical normalized 315-line `-jdump=i`; `./check.sh` exits 0 with 107
regression files. Its fresh upstream comparison reads **0.7217 (-27.83%)**,
with trace counts identical for 20 of 24 files in all five paired rounds
(`algorithms.lua` 89/0 vs 71/0 upstream, `raw.lua`/`strfast.lua` match except
one upstream round-3 count each, `buffer.lua` matches except the known
upstream round-4 finalizer abort; over five rounds upstream records 1515
traces / 1 abort and the candidate 1605 traces / 0 aborts).

Phase 98 implements the queued stock buffer userdata finalizer fast path:
`gc_finalize()` in `src/lj_gc.c` checks `UDTYPE_BUFFER`, `g->hookmask == 0`
and `lj_buf_is_stock_gc(mo)` (a new helper in `src/lib_buffer.c` comparing the
resolved `__gc` C function with the built-in `buffer_method___gc`) and then
calls `lj_bufx_free()` directly, skipping `gc_call_finalizer()`'s pcall, hook
and threshold save-restore; overridden metatables/finalizers, hooks, cdata and
regular userdata keep the generic path. Its targeted temporary-buffer macros
read **-7.17% to -8.14%** (2.4M buffers 252.339 -> 231.791 ms, -8.14%,
spreads 3.5%/4.0%; 1M buffers -8.05%; 400k buffers + 40 full GCs -7.17%;
table-allocation control +0.03%), while the four-report full-suite same-runner
A/B is neutral (-0.159% med-of-four geomean / -0.101% totals, median abs delta
0.076%, 97/103 within ±1%, 100/103 within ±2%; all checksums and all 24
per-file `-jv` rows identical at 321 traces / 0 aborts per report). The new
`test_buffer_gc_fastpath.lua` adds 14 assertions; deterministic
`det_buf_finalize.lua` prints the same checksum with identical 8-trace / 0-abort
`-jv` and identical 218-line normalized `-jdump=i`; `./check.sh` exits 0 with
108 regression files. Its fresh upstream comparison reads **0.7197 (-28.03%)**,
with trace counts identical for 23 of 24 files in all five paired rounds
(`algorithms.lua` 89/0 vs 71/0 upstream; over five rounds upstream records
1515 traces / 0 aborts and the candidate 1605 traces / 0 aborts).

Phase 99 implements the queued direct dense-integer array-growth fast path:
`lj_tab_setinth()` and `lj_tab_newkey()` (covering `lj_tab_set()` and JIT
`IR_NEWREF`/VM TSETV numeric integer appends) grow an array-only table
(`hmask == 0`) in place when the key is sequential, using the same
`bestasize()` shape (`asize = 3` for an empty table with key 0..2 or
`asize == 1` append; otherwise `(2 << fls(asize-1)) + 1` when the non-nil
count reaches `1 << (fls(asize-1) - 1)`), while sparse/holey, hash-bearing and
overflowing tables keep the `rehashtab()` fallback. The setter bodies are
split into slow helpers so `lj_tab_resize()` reinsertion cannot re-enter the
fast path. Its targeted macros read **-10.00%** (callbacks-style fill 90 -> 81
ms) and **-15.98%** (dense 1-based fill 219 -> 184 ms), with sparse and
string-key controls at +0.86%/+0.00%, while the four-report full-suite
same-runner A/B is neutral (-0.063% med-of-four geomean / -0.044% totals,
median abs delta 0.079%, 96/103 within ±1%, 100/103 within ±2%; all checksums
and all 24 per-file `-jv` rows identical at 321 traces / 0 aborts per report).
The new `test_table_dense_growth.lua` adds 32 assertions; deterministic
`shape_int.lua` prints an identical 169-line dump and `det_dense.lua` prints
`11412` with identical 10-trace / 0-abort `-jv` and identical 313-line
normalized `-jdump=i`; `./check.sh` exits 0 with 109 regression files. Its
fresh upstream comparison reads **0.7181 (-28.19%)**, with trace counts
identical for 23 of 24 files in all five paired rounds (`algorithms.lua` 89/0
vs 71/0 upstream; over five rounds upstream records 1515 traces / 0 aborts and
the candidate 1605 traces / 0 aborts).

The following post-phase-99 discovery turn (no `src/` change) archived the
older index entries in `TASKS_OLD.md`, profiled seven deterministic realistic
macros (`json`, `text`, `tables`, `alloc`, `parse`, `ffi`, `callbacks`;
identical checksums on both builds) with `gprof` over `-pg` builds plus
`-jv` on the release build, and queued five new `src/` tasks in `TASKS.md`
(inline capture result pushes, a lean string/base-metatable `__index` lookup,
word-wise density/scan and nil fill in `tab_setint_grow()`, an anchored
tokenizer pattern leaf, and a dedicated class-run `string.gmatch` iterator
leaf). Its fresh upstream comparison reads **0.7162 (-28.38%)**, with trace
counts identical for 22 of 24 files in all five paired rounds
(`algorithms.lua` 89/0 vs 71/0 upstream; `buffer.lua` records 21 traces on
both, with the known upstream `error thrown or hook called during recording`
abort at `buffer.lua:108` in rounds 2 and 4 and none on the candidate; over
five rounds upstream records 1515 traces / 2 aborts and the candidate 1605
traces / 0 aborts).

Phase 100 implements the queued inline capture result pushes:
`push_onecapture()`/`push_captures()` in `src/lib_string.c` write captured
strings and `CAP_POSITION` integers directly into Lua stack slots behind one
hoisted stack/GC check per batch instead of per-capture
`lua_pushlstring()`/`lua_pushinteger()` calls, with each string stored before
the next `lj_str_new()` so earlier results remain GC-anchored. Its targeted
capture-heavy text macro reads **-5.63%** (2.84 -> 2.68 ms, spreads
2.8%/0.7%; outputs match), `parse.lua` reads -0.87%, and the five-round
`pattern.lua` rerun reads `pattern/match` -2.27%, `pattern/gsub` -1.16% and
`pattern/gmatch` +0.48%; the four-report full-suite same-runner A/B is
neutral (-0.044% med-of-four geomean / -0.125% totals, median abs delta
0.087%, 90/103 within ±1%, 99/103 within ±2%; all checksums and 24-file
`-jv` rows identical at 321 traces / 0 aborts per report). The new
`test_capture_push.lua` adds 49 assertions; deterministic `det.lua` prints
`8460` with identical 64-trace / 0-abort `-jv`, identical 1728-line
normalized `-jdump=i` and identical GC count 112.466796875; `./check.sh`
exits 0 with 110 regression files. Its fresh upstream comparison reads
**0.7174 (-28.26%)**, with trace counts identical for 22 of 24 files in all
five paired rounds (`algorithms.lua` 89/0 vs 71-71-71-71-70 / 0 upstream and
`buffer.lua` 21/0 on both except the known upstream round-3 abort; over five
rounds upstream records 1514 traces / 1 abort and the candidate 1605 traces
/ 0 aborts).

Phase 101 implements the queued lean string/base-metatable `__index` lookup:
`lj_tab_getstr_fast()` in `src/lj_tab.h` inlines the sid-hashed string probe;
`lj_tab_getstr()` delegates to it, `lj_meta_cache()` uses it, and
`lj_meta_lookup()`/`lj_meta_tget()` cache `global_State *`, select the
string metatable with `basemt_it(g, LJ_TSTR)`, and probe `mmname_str()` or
`MM_index` directly for non-table bases (while `lj_meta_tget()` also takes
the inline string probe for table keys). Its nine-run targeted
`strmeth_interp.lua` macro reads **-10.21%** (110.320 -> 99.058 ms, spreads
1.8%/3.7%; all outputs `31480800`), and the four-report full-suite
same-runner A/B is neutral (-0.031% med-of-four geomean / -0.013% totals,
median abs delta 0.090%, 101/103 within ±1%, 102/103 within ±2%; all
checksums and 24-file `-jv` rows identical at 321 traces / 0 aborts per
report). The new `test_meta_tget_lookup.lua` adds 43 assertions;
deterministic `det3.lua` prints `134152`/`300`/`s1`/`s300` and GC count
`171.815430` with identical 12-line `-jv` / 0 aborts and identical 283-line
normalized `-jdump=i`; `./check.sh` exits 0 with 111 regression files. Its
fresh upstream comparison reads **0.7203 (-27.97%)**, with trace counts
identical for 23 of 24 files across the five paired rounds (`algorithms.lua`
89/0 vs 71/0 every round; `raw.lua` 13/0 vs upstream 12/0 in round 5;
`buffer.lua` 21/0 on both; over five rounds upstream records 1514 traces /
0 aborts and the candidate 1605 traces / 0 aborts).

Phase 102 implements the queued word-wise dense-growth occupancy scan and
wide nil fill: `tab_count_dense()` in `src/lj_tab.c` reads four TValues per
iteration with two unaligned SSE2 loads, compares both 32-bit lanes of each
against all-ones (the GC64 nil encoding), and maps the packed lane masks
through a 256-byte lookup table, stopping as soon as the density threshold
`need` is met; a 0..3-element scalar tail finishes the scan, with a 4-word
`uint64_t` fallback on non-x86 GC64 and the original scalar loop on non-GC64.
It keeps the exact `bestasize()` shape and sparse/hash fallback, fills the new
tail with `memset(..., 0xff, ...)` under GC64, and copies a separated
colocated array with `memcpy()`. Its targeted macros read **-3.13%** on
callbacks map/filter (93.999 -> 91.056 ms, spreads 5.5%/3.0%), **-3.77%** on
dense 1-based append/read (147.289 -> 141.733 ms, 2.4%/1.6%) and **-1.38%**
on mixed table churn (27.788 -> 27.405 ms, 3.2%/3.3%); the four-report
full-suite same-runner A/B is neutral (+0.058% med-of-four geomean / +0.069%
totals, median abs delta 0.106%, 95/103 within ±1%, 100/103 within ±2%; all
checksums and 24-file `-jv` rows identical at 321 traces / 0 aborts per
report). The new `test_table_dense_scan.lua` adds 42 assertions and
`test_table_dense_growth.lua` still passes 32; deterministic `det_growth.lua`
prints `214493` and `det_jit.lua` prints `1304650` with identical 7-line `-jv`
/ 0 aborts and identical 161-line normalized `-jdump=i`; `./check.sh` exits 0
with 112 regression files. Its fresh upstream comparison reads **0.7192
(-28.08%)**, with trace counts identical for 22 of 24 files across the five
paired rounds (`algorithms.lua` 89/0 vs 71/0 every round; `raw.lua` 13/0 on
both; `buffer.lua` 21 traces on both with 0 candidate aborts and upstream
aborts at `buffer.lua:108` in round 2 and `buffer.lua:107` in round 5; over
five rounds upstream records 1515 traces / 2 aborts and the candidate 1605
traces / 0 aborts).

Phase 103 implements the queued lean anchored tokenizer pattern leaf for
`string.find()` and `string.match()`. `src/lib_string.c`, `src/lj_obj.h` and
`src/lj_gc.c` add a 32-slot global `APatSlot` cache keyed by the interned
pattern string object (cleared at the start of every GC string sweep and on
class-generation wrap). A miss parses and validates one or two cacheable
class items with their optional `?`/`*`/`+` quantifiers (including
unquantified forms), resolves the `PClassSlot` descriptors and install tags
through `bclass_lookup_leaf()`, and caches negative results as well. Validated
patterns starting with `^` dispatch from `string.find()` and `string.match()`
to `str_anchor_entry()`, which mirrors the other class leaves' integer/nil
start normalization (falling back to `str_find_aux()` for non-integer starts,
coercion and errors), runs `bclass_ismatch()` and `bclass_scan_run()` directly,
and pushes the find positions or interns the matched slice once. Unsupported
anchored forms (`^` alone, captures, tails, `-` minimum quantifiers,
`%b`/`%f`/`%digit` specials, long bracket classes and malformed patterns) use
the cached negative entry and fall back to the general matcher unchanged;
plain searches still take the fixed-string leaf first. Its anchored find,
match and mixed tokenizer macros read **-38.09%** (49.685 -> 30.761 ms),
**-22.24%** (48.403 -> 37.640 ms) and **-31.89%** (49.374 -> 33.629 ms) over
eleven interleaved pinned runs each (output checksum `5184000`); the
eight-report full-suite same-runner A/B is neutral (-0.130% median-of-eight
geomean / -0.112% totals, median abs delta 0.293%, 80/103 within ±1%, 95/103
within ±2%, rounds -1.219%..+3.706% with one host-load outlier, all checksums
identical, 22/24 per-file `-jv` rows identical at 321 traces / 0 aborts per
report). The new
`test_pattern_anchor_leaf.lua` adds 783 assertions; deterministic
`det_anchor.lua` prints `144000	alpha	1	3` on both builds with identical
8-trace / 0-abort `-jv` logs and identical 101-line normalized `-jdump=i`
dumps; `./check.sh` exits 0 with 113 regression files. Its fresh upstream
comparison reads **0.7084 (-29.16%)**, with trace counts identical for 22 of
24 files across the five paired rounds (`algorithms.lua` 88/0 vs 71/0 every
round; `strfast.lua` 14/0 vs 13/0 every round; the other 22 files match; over
five rounds upstream records 1515 traces / 0 aborts and the candidate 1605
traces / 0 aborts).

Phase 104 implements the queued dedicated class-run `string.gmatch()`
iterator leaf for single-class `+` patterns (`%a+`, `%S+`, `[^,]+`, ...).
`src/lj_obj.h`, `src/lj_gc.c` and `src/lib_string.c` add a 32-slot
`GPatSlot` cache in `global_State` keyed by the interned pattern string and
holding the resolved `PClassSlot *` plus its install tag; it is cleared in
`gc_ppfx_clear()` at the start of each GC string sweep and in
`pclass_gen_wrap()`. `string_gmatch_class_aux()` revalidates the cached
pattern and class install tag on every yield (re-resolving after class-slot
eviction or wrap), uses `bclass_scan_find()`/`bclass_scan_run()` for compiled
classes and the exact scalar `matchbracketclass()` fallback for long bracket
classes, updates the iterator position, keeps the stack check and
`lj_gc_check()` before `lj_str_new()`, and returns the matched string;
captures, anchors, malformed and empty-match-capable patterns stay on
`string_gmatch_aux()`. `string_gmatch()` dispatches on
`lj_str_class_kind(p) == 2`, and `src/lj_record.c` adds
`FF_string_gmatch_class_aux` beside `FF_string_gmatch_aux`. Its five
targeted class-run macros read **-32.82%** (`[^,]+`), **-41.74%** (`%S+`),
**-33.08%** (`%a+`), **-24.20%** (`%d+`) and **-41.60%** (`%w+`) over eleven
interleaved pinned runs each (same checksums per workload); the eight-report
full-suite same-runner A/B is neutral (+0.128% median-of-eight round
geomean / +0.106% totals; per-row medians +0.039% / +0.023%; median abs delta
0.121%, 94/103 within ±1%, 100/103 within ±2%, all checksums and all 24
per-file `-jv` rows identical at 324 traces / 1 known retried abort per
report on both builds). The new `test_pattern_gmatch_class_leaf.lua` adds 828
assertions; a 2,334-case fuzz parity check matches digest `528653843`;
deterministic `det_gmatch_bound.lua` prints the same `46080` and `9` with
15-trace / 0-abort `-jv` logs (candidate traces `string.gmatch_class_aux`)
and identical 127-line normalized `-jdump=i`, and the GC/allocator probe
prints `6240000` with post-GC memory 125.3 vs 126.1 KB (the 0.8 KB
`GPatSlot` cache). `./check.sh` exits 0 with 114 regression files. Its fresh
upstream comparison reads **0.7068 (-29.32%)**, with trace counts identical
for 21 of 24 files in every round (`algorithms.lua` 88-90 / 0 vs 71 / 0,
`strfast.lua` 14 or 13 / 0 vs 13 / 0, `raw.lua` 13 or 12 / 0 vs 13 / 0;
`buffer.lua` 21 traces on both with one upstream round-5 abort; over five
rounds upstream records 1515 traces / 1 abort and the candidate 1605 traces /
0 aborts).

Phase 106 implements the queued inline integer/nil fast paths for
`lj_lib_checkint()` and `lj_lib_optint()`. `src/lj_lib.h` adds
`static LJ_AINLINE` wrappers that check `o < L->top` and the number tag
(`tvisnumber`/`tvisint`/`tvisnum`, converting dual-number floats in place
with `setintV`) and return `lj_num2int(numV(o))`; `lj_lib_optint()` also
returns its default for an in-range `nil` or missing argument, and only
string coercion or invalid arguments call the out-of-line
`lj_lib_checkint_slow()`/`lj_lib_optint_slow()` helpers in `src/lj_lib.c`
(which keep `lj_strscan_numberobj()` coercion and `lj_err_argt()` errors).
Its nine targeted interpreter macros read **-7.88%** (`string.byte` one-byte),
**-11.44%** (`string.byte` range), **-11.95%** (`string.char`), **-3.63%**
(`table.concat` bounds), **-1.46%** (`table.insert`/`remove`), **-2.06%**
(`string.format("%c")`), **-5.84%** (`tonumber` base), **-7.98%** (`unpack`
bounds) and **-8.56%** (JSON-like parsing) over nine interleaved pinned runs
each (same checksums per workload); the eight-report full-suite same-runner
A/B is neutral (-0.120% median-of-eight round geomean / -0.112% totals;
per-row medians -0.093% / -0.089%; median abs delta 0.062%, 98/103 within
±1%, 101/103 within ±2%, rounds -3.523%..+4.098% with noisy host spreads, all
checksums and all 24 per-file `-jv` rows identical at 324 traces / 1 known
retried abort per report on both builds). The new `test_lib_int_fastpath.lua`
adds 86 assertions covering numeric coercion, float truncation, optional nil
defaults and argument errors across the string/table/base callers;
deterministic `det_lib_int.lua` prints the same `458631`, `22922` and
`gc=127.4` with identical 4-trace / 0-abort `-jv` logs and identical 309-line
normalized `-jdump=i` dumps except the final GC-count print under the dump
module (`203.2` vs `203.3` KB). `./check.sh` exits 0 with 116 regression
files. Its fresh upstream comparison reads **0.7193 (-28.07%)**, with trace
counts identical for 21 of 24 files across the five paired rounds (22 of 24
identical in rounds 1-4 and 21 in round 5: `algorithms.lua` 88 / 0 vs 71 / 0
every round, `strfast.lua` 14 / 0 vs 13 / 0 every round, `raw.lua` 13 / 0 vs
upstream 13 / 0 in rounds 1-4 and 12 / 0 in round 5; over five rounds upstream
records 1514 traces / 0 aborts and the candidate 1605 traces / 0 aborts).

Phase 107 implements the queued compiled-class handling for short pattern
remainders: `match()` in `src/lib_string.c` now calls `bclass_slot()` for
`L_ESC` and `[` items at every subject length, so optional, greedy,
possessive and non-greedy items with only a few bytes left use the compiled
accept map via `bclass_ismatch()`/`bclass_expand()`/`bclass_min_expand()`
instead of re-running `classend()` and `matchbracketclass()` per position;
the isolated start-scan/frontier/single-byte helpers keep their 16-byte
threshold and uncacheable long classes still take the plain fallback. Its
15-run targeted macros read **-8.13%** (`%a+` captures), **-15.27%**
(`[^,]*` captures), **-1.97%** (`%a+=%d+` match), **-4.08%** (`gmatch`),
**-7.09%** (`%w+` word runs) and **-44.76%** (short bracket-run loop), all
with matching checksums. The eight-report full-suite same-runner A/B reads
**-0.178%** median-of-eight round geometric mean / **-0.172%** totals
(per-row medians -0.086% / -0.074%; median abs delta 0.083%, 98/103 within
±1%, 101/103 within ±2%, rounds +0.041%..-0.526%; all checksums and all 24
per-file `-jv` rows identical at 324 traces / 1 known retried abort per report
on both builds), with `pattern/match` -1.98%, `pattern/gmatch` -1.85% and
`pattern/gsub` -0.12%; the host was noisy and the larger movers were outside
the changed paths. The new `test_pattern_class_short.lua` adds 201 assertions
for short captures, threshold boundaries, backtracking, `gsub`/`gmatch`, long
classes, cache wrap, malformed patterns and JIT parity; deterministic
`det_shortpat.lua` prints `140341` on both with identical 5-trace / 0-abort
`-jv` logs and identical 130-line normalized `-jdump=i` dumps; `./check.sh`
exits 0 with 117 regression files. Its fresh upstream comparison reads
**0.7188 (-28.12%)**, with trace counts identical for 22 of 24 files across
the five paired rounds (`algorithms.lua` 88 / 0 vs 71 / 0 every round,
`strfast.lua` 14 / 0 vs 13 / 0 every round, the other 22 including `raw.lua`
and `buffer.lua` matching all five; over five rounds upstream records 1515
traces / 0 aborts and the candidate 1605 traces / 0 aborts).

Phase 108 implements the queued direct string-receiver, string-key
`BC_TGETS` fast path. `src/vm_x64.dasc` keeps the original `checktab`/
`BC_TGETS_Z` table hot path (so all earlier VM subroutine offsets stay put)
and redirects non-table receivers to a new `lj_tgets_str` helper placed at
the end of `code_sub` immediately before the required-last `vm_ffi_call`; it
accepts only string receivers, probes the string base metatable's interned
`__index`, follows a table-valued `__index` string-key chain, stores a
non-nil result with the destination reloaded from `PC_RA` and falls back to
`lj_vmeta_tgets` on every miss or unexpected shape. The C fallback in
`lj_meta_tget()`'s non-table branch probes table-valued `mo` with
`lj_tab_getstr_fast()` for string keys and returns found non-nil values
(false and 0 included), preserving chains, `nomm` and loop/error semantics.
Its 15-run targeted macros read **-22.16%** (`tgets_only`, 25.638 -> 19.956
ms; 25.41%/11.32% spreads with one host outlier) and **-11.50%**
(`strmeth_interp`, 56.403 -> 49.918 ms; 7.57%/2.42%), with per-method
`upper`/`lower`/`sub`/`byte`/`len`/`find`/`reverse` rows -11.01%..-16.98%
and table/library controls within ±0.4%. The six-report full-suite
same-runner A/B is neutral-to-positive (-0.131% median-of-six round
geometric mean / -0.163% totals; per-row medians -0.283% / -0.291%; median
abs delta 0.464%, 87/103 within ±1%, 100/103 within ±2%, rounds
-1.186%..+0.098% with noisy host spreads; all 103 checksums and all 24
per-file `-jv` rows identical at 324 traces / 1 known retried abort per
report on both builds). The new `test_tgets_string_fastpath.lua` adds 45
assertions; deterministic `det_tgets.lua` prints `3097790` with identical
3-trace / 0-abort `-jv` logs and identical 271-line normalized `-jdump=i`
dumps; `./check.sh` exits 0 with 118 regression files. Its fresh upstream
comparison reads **0.6987 (-30.13%)**, with trace counts identical for 21 of
24 files across the five paired rounds (`algorithms.lua` 88 / 0 vs 71 / 0
every round, `strfast.lua` 14 / 0 vs 13 / 0 every round, `buffer.lua` 21
traces on both with one upstream round-3 retry abort and none on the
candidate; over five rounds upstream records 1515 traces / 1 abort and the
candidate 1605 traces / 0 aborts).

Phase 109 implements the queued paired-digit short-decimal scanner fast path.
HEAD (`6e9b75f`) already had the byte-at-a-time 1..9-digit fast path from
checkpoint `0ae4e82`; the new `lj_strscan_scan()` loop consumes two decimal
digits per iteration with `d1 > 9 || d2 > 9`, updates
`x = x * 100u + d1 * 10u + d2`, and sends any non-digit suffix through the
same `scan_fallback` as a bad first byte, preserving leading zeros, inf/nan,
signs, dots, exponents, C/hex/octal/binary suffixes and embedded-NUL errors.
Its 15-run targeted macros read **-10.14%** (`interp`), **-10.54%** (`jit`),
**-23.23%** (`roundtrip`, 60.603 -> 46.522 ms) and **-4.25%** (`mixed`),
all with matching checksum assertions. The five-report full-suite
same-runner A/B is neutral (+0.045% median-of-five round geometric mean /
+0.191% totals; per-row medians +0.018% / +0.059%; median abs delta 0.253%,
95/103 within ±1%, 102/103 within ±2%; rounds -0.122%..+0.303%; all 103
checksums and all 24 per-file `-jv` rows identical at 324 traces / 1 known
retried abort per report on both builds), with `conv/tonumber` -1.12%
(16.269 -> 16.087 ms). `test_strscan_short_dec.lua` grows to 270 assertions
for two-digit and trailing-digit boundaries; deterministic `det_strscan.lua`
prints `112487882350 1124828773500` with identical 3-trace / 0-abort `-jv`
logs and identical 95-line normalized `-jdump=i` dumps, and a 216,347-case
`tonumber()` fuzz matches digest `216347 -155172979` on both builds.
`./check.sh` exits 0 with 118 regression files. Its fresh upstream comparison
reads **0.7007 (-29.93%)**, with trace counts identical for 22 of 24 files
across the five paired rounds (`algorithms.lua` 88 / 0 vs 71 / 0 every
round, `strfast.lua` 14 / 0 vs 13 / 0 every round, and `buffer.lua` 21 / 0 on
both every round; over five rounds upstream records 1515 traces / 0 aborts
and the candidate 1605 traces / 0 aborts).

Phase 110 fixes the dead-store-elimination call barrier in
`lj_opt_dse_ustore()` so intervening `IR_CALLS`/`IR_CALLXS`/`IR_CALLA`
records block elimination of a frame-sync store that a recorded `BC_UCLO`
relies on; `test/regression/tests/test_uclo_dse.lua` adds 169 lines of
regression coverage and the suite now has 119 regression files. The
post-phase-110 discovery turn (no further `src/` change) profiled nine
deterministic macros (`json`, `text`, `tables`, `alloc`, `parse`,
`callbacks`, `ffi`, `fmt`, `methods`) and the suite with `gprof` `-pg`
builds because `perf` remains blocked (`perf_event_paranoid=4`). Candidate
profile leaders include `table.insert()`'s interior-shift loop at 52.1% of
`tables`, `strscan_dec()` at 21.2% of `parse`, `lj_meta_cat()` at 7.2% of
`json`, `lj_func_newL_gc()` plus `lj_mem_newgco()` at 8.5% + 4.3% of
`callbacks`, and the 5M-call single-class `gsub` leaf in `methods`. Its
fresh upstream comparison reads **0.7184 (-28.16%)** over all 103
benchmarks with median |delta| **1.003%**, 51/103 within ±1% and 55/103
within ±2% (76/103 faster; totals 2089.131 vs 2621.804 ms, -20.32%), and
trace counts identical for 21 of 24 files across five paired rounds
(`algorithms.lua` 88/0 vs upstream 71/0 every round; `strfast.lua` 14/0 vs
13/0 every round; `raw.lua` 13/0 every candidate round vs upstream 13/0 in
rounds 1-3 and 5 and 12/0 in round 4; over five rounds upstream 1514
traces / 0 aborts, candidate 1605 / 0 aborts). Five `src/` tasks are queued
in `TASKS.md` from those profiles: dense-array backward shift for
interior `table.insert()`, direct fractional short-decimal scanning,
two-operand concat in `lj_meta_cat()`, lean closure allocation, and a lean
string-replacement loop in the cached single-class `gsub` leaf.

Phase 111 implements the queued dense-array backward-shift fast path in
`table.insert()`: for the three-argument form when `1 <= n < #t+1` and the
destination range fits the existing array part, `lj_cf_table_insert()` now
shifts the tail in one `memmove(&array[n+1], &array[n], ...)` instead of
calling `lj_tab_setint()`/`lj_tab_getint()` per slot, while preserving the
fallback loop for zero, negative, out-of-range and resize-needed positions,
hash keys/`t[0]`, holes and the GC barrier on the inserted value. Its 21
interleaved same-runner pairs on the `tables` macro read **-24.13%**
(417.107 -> 316.463 ms, identical checksum `1508542546`); the five-report
full-suite same-runner A/B is neutral (-0.164% median-of-five round geometric
mean / -0.173% totals; per-row medians -0.020% / +0.000%; median abs delta
0.071%, 98/103 within ±1%, 102/103 within ±2%; all 103 checksums and all 24
per-file `-jv` rows identical at 324 traces / 1 known retried abort per
report on both builds). The new `test_table_insert_shift.lua` adds 24
assertions for dense shifts, holes, pre-sized tables, hash parts,
boundary/error cases, GC steps and JIT parity; deterministic `-jv` (69
traces / 0 aborts, normalized logs equal), `-jdump=i` (117-line normalized
dump equal, output `85637400`) and a 300-round insert fuzz (digest
`496131045`) match on both builds. `./check.sh` exits 0 with 120 regression
files. Its fresh upstream comparison reads **0.7173 (-28.27%)** over all 103
benchmarks with median |delta| **1.693%**, 50/103 within ±1% and 54/103
within ±2% (75/103 faster; totals 2087.972 vs 2625.375 ms, -20.47%), and
trace counts identical for 22 of 24 files across five paired rounds
(`algorithms.lua` 88/0 vs upstream 71/0 every round; `strfast.lua` 14/0 vs
13/0 every round; the other 22 including `raw.lua` and `buffer.lua` matching
all five; over five rounds upstream 1515 traces / 0 aborts, candidate 1605 /
0 aborts).

Phase 113 implements the queued lean Lua-closure allocation path in
`src/lj_func.c`: a static `LJ_AINLINE func_newL_alloc()` helper inlines
`lj_mem_newgco()`'s allocation failure check, pointer assertion, `gc.total`
accounting, root linkage and `newwhite()` marking plus the Lua-closure header,
prototype `pc` and environment setup, while keeping exact white-mark/GC state
and the same saturating 3-bit closure counter. `lj_func_newL_gc()` caches
`pt->sizeuv` before the GC check, performs the threshold test and
`lj_gc_step_fixtop()` directly, returns immediately for upvalue-free closures,
handles the single-upvalue local and inherited cases without the general loop,
and keeps the original loop for multi-upvalue closures; `lj_func_newL_empty()`
and `lj_func_newL_jit()` share the same allocator helper. Its 21 interleaved
targeted pairs read **-3.47%** on upvalue-free creation (75.301 -> 72.686 ms),
**-3.00%** on single inherited-upvalue creation (79.792 -> 77.398 ms),
-0.73% on multi-upvalue creation and **-1.06%** overall (479.642 -> 474.577
ms; the single local-upvalue row reads +0.82% with one candidate outlier);
the callbacks-like macro reads -0.10% interpreter / -0.66% JIT. Deterministic
probes match on both builds: `det_alloc.lua` prints
`checksum=62557500 alloc=898.531 final=119.161`, and `det_closure.lua` prints
`checksum=10023000 alloc=364.863 final=153.105` with identical 1-trace /
0-abort `-jv` logs and identical 64-line normalized `-jdump=i` output. The
five-report full-suite same-runner A/B is neutral (-0.032% median-of-five
round geometric mean / -0.060% totals; per-row medians -0.086% / -0.118%;
median abs delta 0.083%, 98/103 within ±1%, 101/103 within ±2%; rounds
-3.302%..+1.042% with noisy host spreads; all 103 checksums and all 24
per-file `-jv` rows identical at 324 traces / 1 known retried abort per report
on both builds). `HEAD` (`fe0df96`) already contains pending two-operand
concat source changes in `src/lj_meta.c`; both sides contain them and the
incremental delta measures only the closure change. The suite's
`closure/iterator` (-0.94%) and `closure/upvalue` (+0.03%) rows are flat
because they measure closure iteration and upvalue access, not hot closure
creation. The new `test_closure_alloc.lua` adds 27 assertions; `./check.sh`
exits 0 with 122 regression files. Its fresh upstream comparison reads
**0.7191 (-28.09%)** over all 103 benchmarks with median |delta| **1.138%**,
51/103 within ±1% and 56/103 within ±2% (71/103 faster; totals 2087.546 vs
2618.434 ms, -20.28%), and trace counts identical for 21 of 24 files across
five paired rounds (`algorithms.lua` 88/0 vs upstream 71/0 every round;
`strfast.lua` 14/0 vs 13/0 every round; `raw.lua` 13/0 on the candidate every
round vs upstream 13/0 in rounds 1-4 and 12/0 in round 5; over five rounds
upstream 1514 traces / 0 aborts, candidate 1605 / 0 aborts).

Phase 114 implements the queued lean string-replacement loop in the cached
single-class `string.gsub()` leaf in `src/lib_string.c`:
`string_gsub_class_entry()` reads replacement and `max_s` arguments directly,
uses a fast exact `luaL_optint()` equivalent for missing/nil/integer/number
limits (other values, coercion and diagnostics stay on the helper), handles
`max_s <= 0` and empty subjects early, and dispatches string/number
replacements to the new `string_gsub_class_str()` while function/table
replacements keep the existing buffer/callback path. The new path scans
matches with the cached class descriptor and builds results directly in a
stack/temp buffer with no per-match `luaL_Buffer`/`add_class_value()`
overhead: no-match and lone `%0`/`%1` identity return the source with their
counts; validated `%0`/`%1`/`%%`/`%<char>` templates fall back to the general
leaf for invalid captures or trailing `%` so lazy errors and NUL behavior
stay exact; empty/single-byte replacements write in one pass, long deletions
count first for exact sizing, and multi-byte replacements use a single pass
when worst-case output fits the 256-byte stack buffer and otherwise count,
reject `>= LJ_MAX_STR` with `LJ_ERR_STROV`, and allocate exact output.
`gsub_copystr()` uses overlapping unaligned 8/4/2/1-byte copies (`memcpy` with
`LUAJIT_NO_UNALIGNED`) and `gsub_class_push()` roots result and count before
`lj_gc_check()`. Its 21 interleaved targeted pairs read **-42.03% geometric
mean / -43.43% totals** (1290.83 -> 730.28 ms; deletion -46.24%, 1-byte
literal -50.53%, 2-byte literal -39.99%, escape -41.44%, identity -58.68%,
no-match -43.59%, limit -37.78%, long deletion -50.84%, long literal -21.31%,
long escape -18.23%; identical checksums). Differential checks match (13,390
normalized cases, `fuzz_meta` digest `3630550649`, `fuzz_long` digest
`3732103132`, limit-edge cases), and deterministic `det_gsub_class.lua`
prints `checksum=1196000 alloc=13.930 final=153.298` on both builds with
identical 6-trace / 0-abort `-jv` logs and identical 107-line normalized
`-jdump=i` output. The five-report full-suite same-runner A/B is neutral
(+0.001% median-of-five round geometric mean / +0.043% totals; per-row
medians -0.031% / -0.036%; median abs delta 0.052%, 97/103 within ±1%,
102/103 within ±2%; rounds -0.152%..+0.080% with all checksums and all 24
per-file `-jv` rows identical at 324 traces / 1 known retried abort per
report on both builds); `HEAD` (`0d107f5`) already contains the two-operand
concat source changes in `src/lj_meta.c`, so only the gsub change is
measured. The new `test_gsub_class_repl.lua` adds 105 assertions;
`./check.sh` exits 0 with 123 regression files. The subsequent post-phase-114
upstream refresh reads **0.7082 (-29.18%)** over all 103 benchmarks with
median |delta| **2.897%**, 22/103 within ±1% and 45/103 within ±2%
(82/103 faster; totals 1237.312 vs 1570.197 ms, -21.20%), and per-file trace
counts identical for 22 of 24 files across five paired rounds
(`algorithms.lua` 89/0 vs upstream 71/0 every round; `strfast.lua` 14/0 vs
13/0 every round; the other 22 files have 21 traces / 0 aborts every round
except upstream `buffer.lua` recorded 21/1 in rounds 1-2 and 21/0 in rounds
3-5 while the candidate had 21/0 all five; over five rounds upstream 1515
traces / 2 aborts, candidate 1610 / 0 aborts). The earlier phase-114 refresh
read 0.7188 (-28.12%) with median 0.702%, 53/103 within ±1%, 56/103 within
±2%, 71/103 faster and totals 2084.911 vs 2615.876 ms (-20.30%).

Phase 115 implements the queued all-number default `table.sort()`
specialization in `src/lib_table.c`: `sort_classify()` replaces the
all-string-only scan and returns 1 for all strings, 2 for all numbers (int or
float) or 0 for mixed/nil/hole/other values, and `table_sort()` selects
`auxsort_str()` or the new `auxsort_num()` instantiation while keeping the
metatable check and `auxsort_def()` fallback. `sort_comp_num()` is the exact
numeric subset of `sort_comp_def()`: int/int compares `intV`, mixed int/float
compares `numberVnum`, and nil, NaN, mixed-type errors and metamethod
semantics are unchanged. Its interleaved same-runner macros read **-34.04%**
(`sort_only_num`, 0.047 -> 0.031 ms), **-32.61%** (`sort_only_float`),
**-24.56%** (`sort_copy400`, 0.171 -> 0.129 ms), **-25.00%**
(`sort_copy400f`) and -1.68% on the mixed `tables` macro, all with identical
checksums. Deterministic `det_sort.lua` prints the same
`checksum=7131315 alloc=39.625 final=190.018` on both builds with identical
11-trace / 0-abort `-jv` logs and identical 261-line normalized `-jdump=i`
dumps. The new `test_table_sort_number_fast.lua` adds 16 assertions;
`./check.sh` exits 0 with 124 regression files. The clean-HEAD-to-phase-115
full-suite same-runner A/B is -0.391% median-of-five round geometric mean /
-0.110% totals (per-row medians -0.471% / -0.510%, 71/103 faster; median abs
delta 0.672%, 62/103 within ±1%, 89/103 within ±2%; all checksums and all 24
per-file `-jv` rows identical at 321 traces / 0 aborts per report on both
builds). The post-phase-115 upstream refresh reads **0.7074
(-29.26%)** over all 103 benchmarks with median |delta| **2.531%**, 25/103
within ±1% and 45/103 within ±2% (79/103 faster; totals 1254.565 vs 1594.670
ms, -21.33%), and per-file trace counts identical for 22 of 24 files across
five paired rounds (`algorithms.lua` 89/0 vs upstream 71/0 every round;
`strfast.lua` 14/0 vs 13/0 every round; the other 22 files 21/0 every round
on both builds; over five rounds upstream 1515 traces / 0 aborts, candidate
1610 / 0 aborts).

Phase 116 implements the queued paired dense append/length fast path in
`src/lj_tab.c`: `lj_tab_len()` validates the cached `lenhint` and its
immediate neighbours from shared slot loads (removing `tab_isborder()`),
returning only real borders and preserving the binary/slow fallback;
`tab_count_dense()` scans eight TValues per SSE2 chunk ahead of its 4-wide
tail with a zero-mask fast count for all-non-nil chunks; and
`lj_tab_len_hint()` records the validated hint for later unhinted `#t` queries
and is 64-byte aligned on GCC/Clang so the append-loop validator stays in one
fetch line. Its 21 interleaved paired macros read **-5.45%** (`callbacks_big`,
416.90 -> 394.17 ms), **-4.33%** (`pushfill_big`), **-4.07%**
(`callback_len`), **-2.34%** (`densefill_big`) and **-1.58%**
(`len_after_push_big`) with identical checksums. Deterministic
`det_dense_pair.lua` prints `acc=315271 live=126.108` on both builds with
identical 12-trace / 0-abort `-jv` logs and identical 819-line normalized
`-jdump=i` output. The new `test_table_dense_len_pair.lua` adds 640
assertions; `./check.sh` exits 0 with 125 regression files. The
clean-HEAD-to-phase-116 full-suite same-runner A/B is -0.410%
median-of-five round geometric mean / -0.390% totals (per-row medians
-0.236% / -0.222%, 56/103 faster; median abs delta 0.111%, 96/103 within ±1%,
100/103 within ±2%; all checksums and all 24 per-file `-jv` rows identical at
324 traces / 1 known retried abort per report on both builds). The latest
post-phase-116 upstream refresh reads **0.7165 (-28.35%)** over all 103
benchmarks with median |delta| **1.396%**, 50/103 within ±1% and 54/103
within ±2% (76/103 faster; totals 2094.768 vs 2628.981 ms, -20.32%), and
per-file trace counts identical for 22 of 24 files across five paired rounds
(`algorithms.lua` 89/0 vs upstream 70/0 in round 1 and 71/0 in rounds 2-5;
`strfast.lua` 14/0 vs 13/0 every round; the remaining 22 files match per-file;
over five rounds upstream 1514 traces / 0 aborts, candidate 1610 / 0 aborts).

Phase 117 trims the queued matcher class-dispatch/retry and capture-close
overhead in `src/lib_string.c`, `src/lj_obj.h` and `src/lj_gc.c`.
`bclass_slot()` tests the direct-mapped occurrence alias cache inline before
calling the out-of-line lookup, `PClassAlias` records the resolved
`PClassSlot` install tag so alias validation checks pointer plus tag instead
of re-reading the pattern source bytes, and generation wrap plus the GC
string-sweep cache clear drop alias entries before pattern-string addresses
can be recycled. `bclass_max_expand()` folds into its only caller
`bclass_expand()`, and max-expand items whose following item is the final `)`
or `)$` close the pending capture with inline `capture_close_end()`/
`capture_close_dollar()` helpers while keeping the previous diagnostics and
longer-tail fallback. Its 15-pair interleaved macro set reads **-10.15%**
(`tok`, 16.03 -> 14.40 ms), **-9.33%** (`ngsub`, 8.76 -> 7.94 ms), **-7.33%**
(`amatch`, 82.02 -> 76.01 ms), **-7.20%** (`text`, 108.46 -> 100.65 ms),
**-6.83%** (`gsub2`, 9.47 -> 8.82 ms) and -0.75% on the plain class-run
`pat` control, all with identical checksums; deterministic `det_close.lua`
prints `76800` on both builds with identical 11-trace / 0-abort `-jv` logs
and identical 232-line normalized `-jdump=i` output. The new
`test_pattern_class_alias_tag.lua` adds 1156 assertions; `./check.sh` exits 0
with 126 regression files. The clean-HEAD-to-phase-117 full-suite same-runner
A/B is **-0.083%** median-of-five round geometric mean / **-0.000%** totals
(per-row medians -0.151% / -0.045%, 62/103 faster; median abs delta 0.107%,
93/103 within ±1%, 95/103 within ±2%; all 103 checksums and all 24 per-file
`-jv` rows identical at 321 traces / 0 aborts per report on both builds),
with `pattern/match` -7.53%, `pattern/gmatch` -6.38% and `pattern/gsub`
-3.00%. The post-phase-117 upstream refresh reads **0.715 (-28.46%)** over
all 103 benchmarks with median |delta| **1.698%**, 50/103 within ±1% and
52/103 within ±2% (69/103 faster; totals 2093.972 vs 2630.132 ms, -20.39%),
and per-file trace counts identical for 22 of 24 files across five paired
rounds (`algorithms.lua` 89/0 vs upstream 71/0 every round; `strfast.lua`
14/0 vs 13/0 every round; the remaining 22 files match; over five rounds
upstream 1515 traces / 0 aborts, candidate 1610 / 0 aborts).

Phase 118 (single-call 256-chain string-sweep batches) raises
`GCSWEEPSTRMAX` in `src/lj_gc.c` from 16 to 256. At default `stepmul` 200
the `lj_gc_step()` budget is 2000 and the sweep returns 10 per chain, so the
old 16-chain cap took 13 `gc_onestep()` calls per step to sweep 208 chains;
64 and 128 reach 256 chains in 4 and 2 calls, while 256 reaches 256 in one
call (cutting 12 calls and 48 chains of overshoot versus 16), with the sweep
loop, chain-head marker, recycle order and shrink logic unchanged. An
out-of-line `gc_sweepstr_dead()` continuation plus a 64-chain cap was rejected
after regressing `incr_alloc` and producing a noisy full-suite run, and a
two-way unrolled array traversal was neutral/slower. Its 9-pair interleaved
macro A/B reads **-3.96%** (`arr_mark`), **-2.34%** (`hash_mark`),
**-3.34%** (`incr_alloc`), **-8.49%** (`strsweep`) and **-6.13%**
(`sweepobj`), all checksums matching; deterministic `strsweep` prints
`6250000` with identical normalized `-jv` (13 trace lines / 0 aborts) and
`-jdump=i` (397 lines), and the new 89-assertion
`test_gc_sweepstr_batch256.lua` covers >256-chain sweeps, incremental steps,
reclamation, dead-head collider chains and JIT parity. Release binaries
differ from baseline only in the 20-byte build-id and the two-byte immediate
encoding the 16 -> 256 constant. The clean-HEAD-to-phase-118 full-suite
same-runner A/B is **-0.196%** median-of-five round geometric mean /
**-0.157%** totals (per-row medians -0.591% / -0.546%, 66/103 faster; median
abs delta 0.479%, 77/103 within ±1%, 90/103 within ±2%; rounds
-1.925%..+0.129% geomean; all 103 checksums and all 24 per-file `-jv` rows
identical at 321 traces / 0 aborts per report on both builds), with
`bit64/tohex` -6.55%, `bit/hex` -5.85%, `fmt/int` -4.54%,
`string/format` -4.32%, `refl/getmetatable` -4.16%, `conv/tostring` -3.89%,
`conv/tonumber` -3.67% and `algorithms/matmul` -3.56%. The post-phase-118
upstream refresh reads **0.703 (-29.66%)** with median |delta| **2.346%**,
28/103 within ±1% and 45/103 within ±2% (85/103 faster; totals 1317.105 vs
1679.142 ms, -21.56%); per-file trace counts match for 22 of 24 across five
paired rounds (`algorithms.lua` 89/0 vs upstream 71/0 every round;
`strfast.lua` 14/0 vs 13/0; upstream `buffer.lua` recorded one known retried
abort in rounds 1 and 3; over five rounds upstream 1515 traces / 2 aborts,
candidate 1610 / 0).

Phase 119 (lean short-string intern misses and pooled allocation) keeps the
interning table, hit cache and pool/GC accounting semantics of
`src/lj_str.c`, but passes the already-loaded prefix/tail words from
`lj_str_new()`/`lj_str_new_tiny()` into `lj_str_new_miss8()`/
`lj_str_new_miss32()`, trims `lj_str_alloc()` to the pooled-block fast path
(empty pool, reseed, refill and long copies route through
`lj_str_alloc_slow()`), combines the header/sid and hash/len stores on
byte-aligned little-endian targets with separate-store fallbacks for
`LJ_BE`/`LUAJIT_NO_UNALIGNED`, and splits the unconditional <=32-byte
`str_copy_short()` limbs from the >32-byte `memcpy()` path. `src/lj_alloc.c`
was re-inspected and left unchanged because phase 77 already covers the
allocator's smallbin/dv split and lean large-treebin merge checks. The 24-row
targeted string/format/bit/buffer A/B reads **-1.039%** geometric mean /
**-1.024%** totals (21/24 faster; median delta -0.514%, median |delta| 0.650%;
`buffer/ref` -4.64%, `buffer/set` -4.25%, `conv/tonumber` -2.80%,
`string/format` -2.06%, `conv/tostring` -1.87%, `string/concat` -1.80%,
`bit64/tohex` -1.57%, `bit/hex` -1.10%; only `buffer/put` +0.77% and
`bit/mix` +0.53% above +0.5%), all checksums matching. Its deterministic
probe prints the same `3272720 500 500 500500 600 247.7`, identical normalized
`-jv` (15 lines, 0 aborts) and `-jdump=i` (729 lines); all 103 benchmark
checksums match, and 22/24 per-file `-jv` rows match baseline (only the
layout-sensitive `algorithms.lua` 88/0 vs 92/1 and `strfast.lua` 14/0 vs 13/0
differ). The new 7532-assertion `test_str_alloc_short.lua` covers short/medium/
long boundaries, one-byte variants, embedded NULs, pool/GC/sid-reseed churn,
pattern-cache clearing and shared prefix/suffix keys; `./check.sh` exits 0
with 128 regression files. The clean-HEAD-to-phase-119 full-suite same-runner
A/B is **-0.184%** per-row median geometric mean / **-0.074%** totals (57/103
faster; median delta -0.111%, median |delta| 0.700%, 69/103 within ±1%,
85/103 within ±2%; `buffer/putf` -3.00%, `string/format` -2.21%,
`buffer/codec` -1.46%, `bit64/tohex` -1.20%, `conv/tostring` -1.20%,
`conv/tostring_kinds` -1.13%). The post-phase-119 7-round upstream refresh
reads **0.7079 (-29.21%)** with median |delta| **1.356%**, 48/103 within ±1%
and 55/103 within ±2% (81/103 faster; totals 1217.844 vs 1545.628 ms,
-21.21%); per-file trace counts match for 22 of 24 across seven paired
rounds (`algorithms.lua` 88/0 vs upstream 71/0 every round; `strfast.lua`
14/0 vs 13/0; upstream `buffer.lua` recorded one known retried abort in
round 4; over seven rounds upstream 2121 traces / 1 abort, candidate 2247
/ 0).

Phase 120 (dense-array direct-slot paths for default `table.sort()`) uses
the `sort_classify()` scan to record whether every slot `1..n` was read from
the array part; a new `SORT_DENSE` bit selects hoisted `TValue *array` dense
instantiations `auxsort_str_dense`/`auxsort_num_dense` with direct
`&array[i]` get/set/swap helpers, while generic instantiations keep
recomputing `tvref(t->array)` for metamethod callbacks, and hash-part inputs
keep the existing fallback. Its targeted A/B reads **-36.96%**
(`sort_dense_num`, 21 interleaved pairs), **-11.07%** (`sort_dense_str`, 21
pairs) and **-4.32%** (`tables` macro, 15 pairs), all checksums matching. Its
full-suite same-runner A/B is neutral at **+0.012%** geometric mean /
**+0.006%** totals (median |delta| 0.095%, 99/103 within ±1%, 102/103 within
±2%, 55/103 faster; rounds -0.321%..+0.018% geomean; all 103 checksums and all
24 per-file `-jv` rows identical at 324 traces / 1 known retried abort per
report on both builds). The new 14-assertion
`test_table_sort_dense_fast.lua` covers partition shapes/sizes up to 513,
dense/hash/mixed fallbacks, GC churn, canonical errors and JIT parity;
deterministic `det_sort_dense.lua` prints `checksum=383517549` with identical
normalized `-jv` (24 traces / 0 aborts) and 1006-line `-jdump=i` output;
`./check.sh` exits 0 with 129 regression files. The post-phase-120 7-round
upstream refresh reads **0.7074 (-29.26%)** with median |delta| **1.153%**,
51/103 within ±1% and 56/103 within ±2% (79/103 faster; totals 1217.092 vs
1545.446 ms, -21.25%); per-file trace counts match for 22 of 24 across seven
paired rounds (`algorithms.lua` 88/0 vs upstream 71/0 in six rounds and 70/0
in round 5; `strfast.lua` 14/0 vs 13/0; upstream `buffer.lua` recorded one
known retried abort in round 1; over seven rounds upstream 2120 traces / 1
abort, candidate 2247 / 0).

Phase 121 (batched quoted-string escape emission) factors the per-byte escape
logic of `strfmt_putquotedlen()` into an inlined local pointer writer and
reserves worst-case output capacity once for strings up to 64 bytes
(`len*4+2`, including both quotes) or in bounded 64-byte chunks for longer
inputs, shrinking the chunk to one byte near `LJ_MAX_BUF` to keep the original
incremental growth/error boundary. The exact `"`/`\`/newline rule, decimal
control escapes, three-digit padding before a following digit and high-byte
passthrough are unchanged. Its targeted A/B reads **-15.56%** (`qbench`
300000 short plus 60000 long rotating `%q` formats, 7.231 -> 6.106 ms, 15
interleaved pairs) and **-6.51%** (`fmt/str`, 19.286 -> 18.031 ms, 21 pairs),
all checksums matching. Its full-suite same-runner A/B is neutral at
**+0.0419%** per-row median geometric mean / **+0.029%** totals (43/103
faster; mean delta +0.0473%, median |delta| 0.0960%, 96/103 within ±1%,
99/103 within ±2%; rounds -0.0690%..+0.2429% geomean; all 103 checksums and
all 24 per-file `-jv` rows identical at 324 traces / 1 known retried abort
per report on both builds), with `fmt/str` -6.54%, `buffer/putf` -0.82% and
`string/format` -0.64%. The new 25-assertion `test_fmt_quoted.lua` covers
pinned escapes, every byte alone and before a decimal digit, chunk
boundaries, long/binary strings, embedded NULs, buffer `putf` growth and JIT
parity; deterministic `det_fmt_quoted.lua` prints `checksum=853740` with
identical normalized `-jv` (3 traces / 0 aborts) and 136-line `-jdump=i`
output; `./check.sh` exits 0 with 130 regression files. The post-phase-121
7-round upstream refresh reads **0.7171 (-28.29%)** with median |delta|
**1.829%**, 48/103 within ±1% and 52/103 within ±2% (78/103 faster; totals
2092.151 vs 2621.988 ms, -20.21%); per-file trace counts match for 22 of 24
across seven paired rounds (`algorithms.lua` 88/0 in six rounds and 92/1 in
round 6 vs upstream 71/0 every round; `strfast.lua` 14/0 in six rounds and
13/0 in round 2 vs 13/0 every round; upstream `buffer.lua` recorded one known
retried abort in round 3; over seven rounds upstream 2121 traces / 1 abort,
candidate 2251 / 1).

Phase 122 (adjacent single-byte class-pair dispatch) classifies whole
two-item patterns (`%a%a`, `%d%d`, `[a-z][a-z]`, ...) as kind 3 in the
immutable `GCstr.hashalg` class cache through a shared `str_class_item_end()`
parser, stores the same shape in `APatSlot` with both compiled descriptors,
and teaches `match()` to consume adjacent class atoms in one `class_run` loop
reusing the prior descriptor when the source bytes match while memoizing each
item at its own pattern pointer. Dedicated pair leaves serve string and
dynamic `gsub` (template validation once, one-pass stack-buffer output for
short results, tag revalidation before each scan for callbacks) and `gmatch`
(`string_gmatch_class_pair_aux`, specialized in `lj_record.c`). Its targeted
21-pair A/B reads **-68.68%** (`gsub_pair_rot`, 9.488 -> 2.972 ms),
**-74.63%** (`gsub_bracket_pair`, 6.000 -> 1.522 ms), **-43.37%**
(`gmatch_pair`, 10.582 -> 5.993 ms), **-15.58%** (`gsub_general_seq`, 9.044
-> 7.635 ms), **-3.29%** (`match_pair`, 4.561 -> 4.411 ms), **-2.88%**
(`match_general_seq`, 3.302 -> 3.207 ms) and **-3.63%** (`find_pair`, 1.791
-> 1.726 ms), all checksums matching. The exhaustive 2,100,080-line pair
parity harness and 130,184-line random-pattern fuzz are byte-identical to
baseline; deterministic `det_pair.lua` matches (`checksum=4420008`, JIT and
`-joff`), normalized `-jv` (17 traces / 0 aborts) and 199-line `-jdump=i`
output are identical after masking addresses and the new FF leaf name, and an
iterated allocator probe reports zero live growth on the candidate. The new
`test_pattern_class_pair_leaf.lua` adds 11,463 assertions; `./check.sh`
exits 0 with 131 regression files. Its full-suite same-runner A/B reads
**-0.0235%** per-row median geometric mean / **-0.040%** totals (52/103
faster; mean delta -0.0214%, median |delta| 0.0979%, 95/103 within ±1%,
100/103 within ±2%; paired-round geomeans -0.0432%..-0.0778%, totals
-0.0416%..-0.1388%; all 103 checksums matched; four of five paired reports
had all 24 per-file `-jv` rows identical at 321 traces / 0 aborts, and round
5 differed only at `strfast.lua` 13/0 vs baseline 14/0; zero aborts on both
builds). The post-phase-122 7-round upstream refresh reads **0.7171 (-28.29%)**
with median |delta| **1.430%**, 50/103 within ±1% and 53/103 within ±2%
(70/103 faster; totals 2092.906 vs 2622.883 ms, -20.21%); per-file trace
counts match for 22 of 24 across seven paired rounds (`algorithms.lua` 88/0
every round vs upstream 71/0 every round; `strfast.lua` 14/0 in five rounds
and 13/0 in rounds 4-5 vs upstream 13/0 every round; upstream `buffer.lua`
recorded one known retried abort in round 6, trace count 21 on both builds
every round; over seven rounds upstream 2121 traces / 1 abort, candidate
2245 / 0).

Phase 123 (chunked decimal accumulation in `lj_strscan_scan()`) adds a
four-digit validation/accumulation helper `strscan_dec4()`, extends the TONUM
short-decimal path to 10..17-digit integers and exact correction for mantissas
above 2^53, adds a TONUM 18..20-character plain integer/decimal chunked path
converted exactly nearest-even by `strscan_dec_u64()` (IEEE quotient corrected
with `__int128` products; guarded by `__SIZEOF_INT128__`), and adds a
non-TONUM 10..19-digit integer fast path preserving lexer/C-parser `INT`,
`U32`/`C`, `NUM` and overflow semantics; the general scanner remains the
fallback and `strscan_dec_slow()` holds its old body. Its targeted 11-pair A/B
reads **-67.02%** (`int19`, 1.119 -> 0.369 ms), **-81.79%** (`flong`, 2.998 ->
0.546 ms), **-67.94%** (`strscan int19`), **-67.54%** (`int19_small`),
**-80.13%** (`frac_long`) and **-66.80%** (`lexints`), with short/fallback
rows within +2.1% and all checksums matching. Differential fuzz output is
byte-identical over 48,502 lines across five harnesses (1,416 random decimal,
6,421 integer/decimal/edge, 40,015 midpoint-tie/long-decimal, 633 lexer-literal
and 17 C-parser lines); deterministic `det_strscan.lua` matches at JIT/`-joff`
with identical `-jv` and 48-line normalized `-jdump=i`; the new 208-assertion
`test_strscan_chunked_dec.lua` passes and `./check.sh` exits 0 with 132
regression files. Its full-suite same-runner A/B is neutral within host drift
at **+0.1641%** per-row median geometric mean / **+0.223%** totals (40/103
faster; mean delta +0.1683%, median |delta| 0.0643%, 95/103 within ±1%,
98/103 within ±2%; all 103 checksums identical; candidate 321 traces / 0
aborts in every report, baseline matches in rounds 2/3/5 and differs only at
the known `strfast.lua` layout split in round 1 and one known retried
`algorithms.lua` helper abort in round 4). The post-phase-123 7-round upstream
refresh reads **0.7170 (-28.30%)** with median |delta| **1.388%**, 51/103
within ±1% and 52/103 within ±2% (63/103 faster; totals 2094.643 vs 2627.193
ms, -20.27%); per-file trace counts match for 22 of 24 across seven paired
rounds (`algorithms.lua` 88/0 in six rounds and 89/0 in round 2 vs upstream
71/0; `strfast.lua` 14/0 every round vs 13/0; in round 7 `raw.lua` 12/0 vs
13/0; upstream `buffer.lua` recorded one known retried abort in round 1,
trace count 21 on both builds every round; over seven rounds upstream 2121
traces / 1 abort, candidate 2247 / 0).

Phase 124 (lean compiled-class capture leaves) caches one- or two-capture
class-run patterns with literal prefixes, separators and tails in `GCapSlot`
descriptors (`src/lj_obj.h`, cleared with the pattern caches in `src/lj_gc.c`,
recorded by `src/lj_record.c`). `string.gmatch()` uses a
`string_gmatch_capture_aux` iterator leaf and `string.gsub()`'s
string/number replacement form uses `string_gsub_capture_entry()`; both
resolve literal runs with `memchr()`/single-byte-tail checks and class runs
with the compiled accept map, re-resolving descriptor tags after eviction,
callbacks, buffer growth or GC. Unsupported, anchored, malformed or ambiguous
shapes fall back to the general matcher. Its targeted 11-pair A/B against
clean `622ebfb` reads **-32.59%** (`pattern/gmatch`, 8.503 -> 5.732 ms),
**-1.68%** (`pattern/gsub`, 7.300 -> 7.177 ms) and **+0.47%** neutral
(`pattern/match`, 4.300 -> 4.320 ms); macro rows read **-32.08%**
(`gmatch_cap`, 1.194 -> 0.811 ms), **-38.14%** (`gmatch_tok`, 0.708 -> 0.438
ms), **-0.88%** (`gsub_cap`, 2.153 -> 2.134 ms) and **+0.23%** neutral
(`gsub_pair`, 2.151 -> 2.156 ms), all checksums matching. Differential fuzz
output is byte-identical over 318,581 lines across four harnesses (95,718
`gmatch`, 99,637 `gsub`/`gmatch`, 62,767 random capture and 60,459 edge/GC
lines); deterministic `det_capture.lua` matches at JIT/`-joff` on both builds
with 6 `-jv` traces / 0 aborts (only the leaf name changes) and an 84-line
normalized `-jdump=i` dump identical over 18 dump traces. The new
4,718-assertion `test_pattern_capture_leaf.lua` passes and `./check.sh` exits
0 with 133 regression files. Its full-suite same-runner A/B against clean
`622ebfb` reads **-0.7979%** per-row median geometric mean / **-0.611%**
totals (50/103 faster; mean delta -0.6414%, median |delta| 0.0827%, 87/103
within ±1%, 95/103 within ±2%; all 103 checksums identical; 321 traces / 0
aborts per report on both builds with all 24 per-file `-jv` rows identical);
paired rounded geometric means are -0.6032%, -0.8400%, -1.0105%, -0.8405%
and -0.8405%, and paired totals are -0.5881%, -0.5125%, -0.7504%, -0.7834%
and -0.5546%. The post-phase-124 discovery 7-round upstream refresh reads
**0.6920 (-30.80%)** with median |delta| **2.087%**, 47/103 within ±1% and
51/103 within ±2% (76/103 faster; totals 1793.144 vs 2367.986 ms, -24.28%);
per-file trace counts match for 22 of 24 across seven paired rounds
(`algorithms.lua` 89/0 every round vs upstream 69/0 in rounds 1 and 3 and
71/0 in rounds 2, 4, 5, 6 and 7; `strfast.lua` 14/0 every round vs 13/0; over
seven rounds upstream 2117 traces / 0 aborts, candidate 2254 / 0).

Phase 125 (direct dense-array `table.sort()` loops) removes the generic
get/set/swap helper and scratch-`TValue` overhead from the default dense
sort paths in `src/lib_table.c`. `sort_classify()` adds `SORT_INTNUM` while
every classified number is an integer; `table_sort()` dispatches dense all-int
arrays to `auxsort_int_dense()` (swapping only the `.i` fields of validated
`LJ_TISNUM` slots), dense mixed-number arrays to `auxsort_num_dense()` (direct
slots with a local value pivot) and dense all-string arrays to
`auxsort_str_dense()` (direct slots, a cached `GCstr *` pivot and
`sort_barrier2()` preserving both-slot backward write barriers). Partition
layout, recursive-split order and `LJ_ERR_TABSORT` bounds match the generic
instantiations; hash-part, mixed-type and metatable cases keep the previous
paths. Its targeted 21-pair A/B against clean `HEAD` (`34e3930`) reads
**-15.79%** (`sort_dense_int`, 212.682 -> 179.103 ms), **-15.36%**
(`sort_dense_flt`, 231.846 -> 196.245 ms), **-1.87%** (`sort_dense_str`,
290.445 -> 285.019 ms) and **-9.78%** (`tables` macro, 40.984 -> 36.977 ms),
all checksums matching. Deterministic `det_sort_dense.lua` prints
`checksum=363436874` on both builds at JIT/`-joff` with identical `-jv` (28
traces / 0 aborts) and byte-identical 989-line normalized `-jdump=i` output;
the new 23-assertion `test_table_sort_dense_fields.lua` passes and
`./check.sh` exits 0 with 134 regression files. Its full-suite same-runner
A/B is neutral within host drift at **+0.1266%** per-row median geometric
mean / **+0.172%** totals (48/103 faster; mean delta +0.1307%, median |delta|
0.1329%, 98/103 within ±1%, 100/103 within ±2%; all 103 checksums identical;
candidate and baseline each record 321 traces / 0 aborts in every report with
all 24 per-file `-jv` rows identical); the suite only sorts with an explicit
Lua comparator, so the targeted A/B above is the primary signal. The
post-phase-125 7-round upstream refresh read **0.6890 (-31.10%)** with median
|delta| **2.088%**, 48/103 within ±1% and 51/103 within ±2% (79/103 faster;
totals 1789.794 vs 2371.951 ms, -24.54%); per-file trace counts match for 22
of 24 across seven paired rounds (`algorithms.lua` 88/0 every round vs
upstream 71/0 every round; `strfast.lua` 14/0 every round vs 13/0; over seven
rounds upstream 2121 traces / 0 aborts, candidate 2247 / 0).

Phase 126 (generation-cached capture revalidation and lean class-run shapes)
stores `global_State.pclass_gen` in each `GCapSlot` descriptor and skips the
per-item class-tag walk when the generation is unchanged, revalidating the
full descriptor until stable after any class slot reinstall; `gcap_load()`
also classifies one/two `class+` shapes separated or led by one-byte literals
(`(%a+)=(%d+)`, `(%d+)`, `x(%d+)`) while checking single-capture tails via
`litlen[1]` so trailing-literal patterns keep the general matcher. Its
21-pair targeted A/B against clean `HEAD` (`ef32335`) reads **-13.71%**
(`pattern/gmatch`, 5.740 -> 4.953 ms), **-5.53%** (`pattern/gsub`,
7.112 -> 6.719 ms), **-0.12%** neutral (`pattern/match`, 4.278 -> 4.273 ms),
**-38.23%** (`gcap_two_alpha`, 1.342 -> 0.829 ms), **-11.08%**
(`gcap_two_plus`, 1.660 -> 1.476 ms), **-12.18%** (`gcap_one_plus`,
2.422 -> 2.127 ms), **-10.41%** (`gcap_leadlit`, 1.057 -> 0.947 ms),
**-4.26%** (`gcap_twoitems`, 0.962 -> 0.921 ms) and **-12.71%** (record-parse
macro, 3.956 -> 3.453 ms), all checksums matching. Deterministic
`det_gcap.lua` prints `checksum=3765998` at JIT/`-joff` on both builds with
identical normalized `-jv` (17 trace lines / 0 aborts) and a 276-line
normalized `-jdump=i` (17 dump traces); the new 853-assertion
`test_pattern_gcap_generation.lua` covers class eviction/revalidation, GC
churn, trailing-literal patterns and JIT parity, and `./check.sh` exits 0
with 135 regression files. Its full-suite same-runner A/B is
**-0.2559%** per-row median geometric mean / **-0.167%** totals (61/103
faster; mean delta -0.2411%, median |delta| 0.0771%, 98/103 within ±1%,
98/103 within ±2%; all 103 checksums identical; candidate and baseline each
record 324 traces / 1 known retried abort per report with all 24 per-file
`-jv` rows identical). The post-phase-126 7-round upstream refresh reads
**0.7089 (-29.11%)** with median |delta| **1.280%**, 49/103 within ±1% and
55/103 within ±2% (75/103 faster; totals 1754.707 vs 2189.015 ms, -19.84%);
per-file trace counts match for 22 of 24 across seven paired rounds
(`algorithms.lua` 88/0 every round vs upstream 71/0 every round;
`strfast.lua` 14/0 every round vs 13/0; over seven rounds upstream 2121
traces / 0 aborts, candidate 2247 / 0).

Phase 127 (literal-run scanning, flagless `%d`/`%i`/`%s`/`%q` parse dispatch and
conversion fast paths in `lj_strfmt.c`) scans literals to the next `%` in
`lj_strfmt_parse()`, folds `%%` runs, uses a lean flagless parser path, writes
short literals and exact plain `%s` fields directly through short-copy helpers,
and adds direct hex nibble, padded decimal, char/string padding and batched
`%q` safe-run copies while preserving `%q` ignore-field semantics and error
offsets. Its 21-pair targeted A/B against clean `HEAD` (`0ec51b7`) reads
**-6.92%** (`fmt/char`, 21.266 -> 19.794 ms), **-12.13%** (`fmt/int`,
14.966 -> 13.151 ms), **-11.28%** (`fmt/str`, 16.541 -> 14.676 ms), **-56.67%**
(`char_field`, 19.310 -> 8.368 ms), **-11.51%** (`hex_pair`, 28.241 -> 24.992
ms), **-14.12%** (`runtime_mixed`, 8.934 -> 7.673 ms), **-9.16%** (`parse_nyi`
fixed, 13.023 -> 11.830 ms), **-8.66%** (`parse_nyi` dynamic, 12.931 -> 11.811
ms), **-8.19%** (`str_fields`, 9.516 -> 8.737 ms), **-2.31%** (`quote_fields`,
7.264 -> 7.096 ms), **-1.38%** (`zero_pad`, 23.623 -> 23.298 ms), **-1.11%**
(`space_pad`, 22.827 -> 22.573 ms) and neutral +0.40% (`runtime_plain`, 6.831
-> 6.858 ms), all checksums matching. Deterministic `det_fmt.lua` prints
`acc=125610/32502 qlen=154` on both builds under JIT and `-joff` with
identical `-jv` output (5 traces / 0 aborts) and identical 286-line normalized
`-jdump=i` output after masking addresses, one `HREFK` slot index and the final
GC count; the 4,000-format allocator canary is deterministic per build at
`138.836914` KB baseline and `133.559570` KB candidate (`acc=222813`). A
6,035-case format matrix and a 2,593-case `%q` flags/width/precision matrix
match byte-for-byte. The new 205-assertion `test_fmt_parse_fastpath.lua` covers
literal/`%%`/NUL/long literals, errors, flagless and flagged conversions,
64-bit ctypes, `%q` chunk boundaries, `buffer:putf` and JIT parity, and
`./check.sh` exits 0 with 136 regression files. Its full-suite same-runner A/B
is **-0.3647%** per-row median geometric mean / **-0.204%** totals (55/103
faster; mean delta -0.3475%, median |delta| 0.1189%, 91/103 within ±1%,
98/103 within ±2%; all 103 checksums identical; candidate and baseline each
record 321 traces / 0 aborts in every report with all 24 per-file `-jv` rows
identical). The post-phase-127 7-round upstream refresh reads **0.7001
(-29.99%)** with median |delta| **2.486%**, 46/103 within ±1% and 49/103
within ±2% (75/103 faster; totals 2209.307 vs 2775.521 ms, -20.40%);
per-file trace counts match for 22 of 24 across seven paired rounds
(`algorithms.lua` 88/0 every round vs upstream 71/0 every round;
`strfast.lua` 14/0 every round vs 13/0; over seven rounds upstream 2121
traces / 0 aborts, candidate 2247 / 0).

Phase 128 (lean string-sweep chain links and large forward-merge bin check)
walks the original `GCobj *o` chain directly in `gc_sweepstr()` without a
temporary stack `GCRef` and address-taken pointer, storing a dead head link
in place while preserving its secondary-hash low bit and skipping head
writeback on mostly-alive chains; `free_forward_large()` in `src/lj_alloc.c`
tests whether the merged size stays in the old treebin
(`OI == NTREEBINS-1 || psize < minsize_for_tree_index(OI+1)`) before calling
`compute_tree_index()` and reuses `I = OI` for root/leaf in-place replacement
and same-bin leaf reinsertion. Fifteen pinned interleaved pairs against clean
`HEAD` (`265e988`) read **-0.91%** (`alloc.lua`, 319.777 -> 316.869 ms),
**-3.93%** (`gc.lua`, 246.933 -> 237.240 ms), **-1.18%** (`alloc_gc2.lua`,
213.524 -> 211.000 ms), **-3.70%** (`strsweep.lua`, 389.858 -> 375.425 ms),
**-0.43%** (`strsweep_dead.lua`, 388.529 -> 386.872 ms), **-1.53%**
(`mixed_gc.lua`, 69.240 -> 68.181 ms) and **-1.75%** (`str_dead_gc.lua`,
111.125 -> 109.184 ms), all checksums matching. Deterministic
`det_gc_alloc.lua` prints `acc=6211256 gc=1164.225586` under JIT and
`acc=6211256 gc=1126.077148` under `-joff` on both builds;
`det_jit_gc_alloc.lua` prints `acc=4615230 gc=128.665039` under JIT and
`acc=4615230 gc=120.942383` under `-joff` on both builds, with identical
`-jv` output (8 traces / 0 aborts) and identical 318-line normalized
`-jdump=i` output after masking addresses, hash-slot indices and the final GC
count. The new 29-assertion `test_gc_alloc_churn_stress.lua` covers wide live
intern tables with dead-head collider chains, incremental sweeps interleaved
with interning, string churn, large/small prefix forward merges across
treebin boundaries, duplicate-size tree nodes, guards/reallocation and JIT
churn; it passes on the candidate and clean `HEAD`. The assertion build has
two pre-existing assertion-only issues unrelated to this phase
(`src/lj_func.c:250` `parent->l.nupvalues` and a 1,920-byte leak in
`test_buffer_gc_fastpath.lua` on both builds); with a temporary `/tmp` fix
for the typo, all GC/allocator regressions and macros pass under assertions.
Its pinned five-round full-suite A/B is **+0.0434%** per-row median
geometric mean / **+0.084%** totals (52/103 faster; mean delta +0.0476%,
median |delta| 0.0892%, 97/103 within ±1%, 100/103 within ±2%; all 103
checksums identical; candidate and baseline each record 321 traces / 0
aborts in every report with all 24 per-file `-jv` rows identical); its
full-suite `fmt/str` row is a layout-sensitive +3.16% (15.050 -> 15.526 ms;
a padding control restores +0.39% and targeted `bench_fmtstr.lua` reads
-0.26%). The post-phase-128 7-round upstream refresh reads **0.705651
(-29.43%)** with median |delta| **1.128%**, 50/103 within ±1% and 53/103
within ±2% (70/103 faster; totals 2063.402 vs 2614.680 ms, -21.08%);
per-file trace counts match for 21 of 24 across seven paired rounds
(`algorithms.lua` 88/0 every round vs upstream 71/0 every round;
`strfast.lua` 14/0 every round vs 13/0; `raw.lua` 13/0 on both in six
rounds and 13/0 vs 12/0 only in round 4; over seven rounds upstream 2120
traces / 0 aborts, candidate 2247 / 0).

Phase 129 (compiled-class run-probe specialization and hoisted end checks)
extends the compiled-class short-run fast path in `src/lib_string.c`:
`bclass_scan_run()` now tests common single-range classes (`%d`, `%l`, `%u`,
`[a-z]`, ...) with a direct inclusive range predicate instead of dispatching
through `bclass_ismatch()` on twelve scalar probes, while multi-range compact
classes (`%a`, `[^,]+`, `%w`, ...) use a hoisted end-of-string check
(`BCLASS_PROBE12_N`) for runs of at least `LJ_PCLASS_PREFIX` (12) bytes and
fall back to the exact map loop for shorter tails; classes with no compact
range summary keep the accept-map fallback and the word-wise SIMD/SWAR paths
are unchanged. Against clean `HEAD` (`cd15f5c`), a 21-pair targeted A/B reads
**-1.150%** geomean over twelve class-scan rows (9/12 faster; `t/gmatch_cap`
-3.17%, `t/gsub_neg` -3.14%, `t/gsub_w` -2.96%, `t/gsub_d` -2.81%,
`t/gmatch_pair` -1.93%, `t/gsub_az` -0.65%, `t/match_anchor` -0.53%,
`t/gmatch_class` -0.48%, `t/find_class` -0.04%, with `t/gsub_pair` +0.22%,
`t/gsub_s` +0.85% and `t/gsub_a` +0.97%), and a 41-pair run of
`bench/pattern.lua` reads **-0.975%** (3/3 faster: `pattern/gmatch` -2.25%,
`pattern/gsub` -0.43%, `pattern/match` -0.23%), all checksums matching.
Deterministic probes print `acc=3841600` on both builds under JIT and `-joff`,
with identical normalized `-jv` (12 traces / 0 aborts) and 218-line
`-jdump=i` output after masking addresses, trace numbers, GC counts and the
two hash-slot indices; the allocator canary prints `acc=3840000
alloc=128.149414` under JIT and `122.157227` under `-joff` on both builds.
The new 11,279-assertion `test_pattern_class_short_scan.lua` covers all 0..255
bytes for single-range and map-fallback classes, runs/gaps around the 12-byte
probe, pairs, `gsub`/`find`/`match`/`gmatch`, descriptor cache churn and
JIT/interpreter parity; `./check.sh` exits 0 with 138 regression files. Its
pinned five-round full-suite A/B is **+0.0130%** per-row median geometric mean
/ **+0.086%** totals (46/103 faster; mean delta +0.0172%, median |delta|
0.1293%, 93/103 within ±1%, 98/103 within ±2%; all checksums identical;
candidate and baseline each record 321 traces / 0 aborts per report, with 22
of 24 per-file `-jv` rows identical in every round; `pattern/gmatch` -3.1%,
`pattern/gsub` -0.5%, `pattern/match` -0.3%). The post-phase-129 9-report
upstream refresh reads **0.703678 (-29.63%)** with median |delta| **0.638%**,
55/103 within ±1% and 56/103 within ±2% (80/103 faster; totals 2066.978 vs
2623.652 ms, -21.22%); per-file trace counts match for 22 of 24 across eleven
paired diagnostic passes (`algorithms.lua` 88/0 in seven passes, 90/0 in three
and 92/1 in one vs upstream 71/0 every pass; `strfast.lua` 14/0 every pass vs
13/0; over eleven passes upstream 3333 traces / 0 aborts, candidate 3541 / 1).

Phase 130 (dense all-double default `table.sort()`) adds `SORT_DBLNUM`
classification to `sort_classify()` and a new `auxsort_dbl_dense()` in
`src/lib_table.c`: validated dense all-double arrays compare and swap only the
`.n` double field with a local `double pivot` and finish partitions under 64
elements with insertion sort, while int, mixed-number, hash-part, metatable
and NaN cases retain their prior paths. Fifteen interleaved targeted pairs
read **-21.38%** (`sort_dense_dbl`), **-19.72%** (`sort_dense_shapes`),
**-31.39%** (`sort_dense_cutoff`) and **-21.95%** (`tables_macro`), a
**-23.78%** paired geomean, with all checksums matching; deterministic probes
print `acc=295322 nanok=true` under JIT/`-joff`, identical `-jv` (10 traces /
0 aborts) and byte-identical 271-line `-jdump=i`, and the allocator canary
reads `acc=3995619 alloc=543.134766` (JIT) / `536.458984` (`-joff`) on both
builds. The 17-assertion `test_table_sort_double_dense.lua` covers the new
path, cutoff boundaries, extremes, NaN/hash/metatable fallbacks, dual-number
correctness and JIT parity; `./check.sh` exits 0 with 139 regression files.
Its pinned five-round full-suite A/B (`RUNS=11`) is **-0.0022%** per-row
median geometric mean / **-0.014%** totals (53/103 faster; mean delta
+0.0041%, median |delta| 0.8103%, 61/103 within ±1%, 97/103 within ±2%; all
checksums identical; candidate and baseline each record 321 traces / 0 aborts
per report with all 24 per-file `-jv` rows identical). The post-phase-130
7-round upstream refresh reads **0.699837 (-30.02%)** with median |delta|
**2.214%**, 31/103 within ±1% and 47/103 within ±2% (68/103 faster; totals
1257.431 vs 1604.479 ms, -21.63%); per-file trace counts match for 22 of 24
across seven paired diagnostic passes (`algorithms.lua` 88/0 every pass vs
upstream 71/0 every pass; `strfast.lua` 14/0 every pass vs upstream 13/0;
`buffer.lua` 21 traces on both every pass, upstream with one retried abort in
round 2 and 0 in the other six; over seven passes upstream 2121 traces / 1
abort, candidate 2247 / 0).

Phase 131 (`lj_strfmt_putfxint()`, extending the inherited width/zero/left
direct path already in HEAD `44f4cf6`) adds a 1,024-byte lowercase/uppercase
hex byte-pair table with shared `strfmt_hexlen()` / `strfmt_whexrev()` helpers
and direct `%#`/`%#x`/`%#X` width/zero/left emission with default precision;
precision, plus/space flags and non-hex conversions keep the general path.
Fifteen interleaved targeted pairs read **-3.48%** (`widthhex`), **-3.53%**
(`plainhex`) and **-3.19%** (`allhex`), a **-3.44%** row-median geomean, with
all checksums matching, and a separate 15-pair `bench/fmt.lua` run reads
`fmt/int` -1.62% (`fmt/str` -0.28%, `fmt/char` +0.05%); deterministic probes
print identical `acc=1067607` under JIT/`-joff`, byte-identical normalized
110-line `-jdump=i`, identical 1-trace/0-abort `-jv`, and allocator canary
`acc=820000 gc_delta=30.570` (JIT) / `28.102` (`-joff`) on both builds. The
expanded 36-assertion `test_fmt_hex_width.lua` covers the new alternate form
and width/precision boundaries; `./check.sh` exits 0 with 140 regression
files. Its pinned five-round full-suite A/B (`RUNS=11`) is **-0.0297%**
per-row median geometric mean / **-0.000%** totals (43/103 faster; mean delta
-0.0286%, median |delta| 0.0574%, 97/103 within ±1%, 102/103 within ±2%; all
checksums identical; candidate and baseline each record 321 traces / 0 aborts
per report with all 24 per-file `-jv` rows identical; `fmt/int` -1.80%,
`bit/hex` -0.82%). The post-phase-131 7-round upstream refresh reads
**0.692383 (-30.76%)** with median |delta| **1.923%**, 50/103 within ±1% and
53/103 within ±2% (75/103 faster; totals 1416.180 vs 1861.587 ms, -23.93%);
per-file trace counts match for 22 of 24 across seven paired diagnostic
passes (`algorithms.lua` 88/0 every pass vs upstream 71/0 every pass;
`strfast.lua` 14/0 every pass vs upstream 13/0; `buffer.lua` 21/0 on both
every pass; over seven passes upstream 2121 traces / 0 aborts, candidate
2247 / 0).

Phase 132 extends the shared `GCapSlot` cache to three captures and adds
`str_find_capture_entry()` in `src/lib_string.c`: unanchored non-plain
`string.find()` patterns with literal runs around up to three simple class
captures use the same deterministic scanner as the `gmatch`/`gsub` leaves,
bypassing `MatchState`/`pattern_prefix()`/recursive `match()`, while
unsupported, ambiguous or malformed shapes and non-integer start coercions
fall back to `str_find_aux()`. Fifteen interleaved targeted pairs read
**-49.96%** (`single`), **-50.15%** (`stream`) and **-48.10%** (`scan`), a
**-49.41%** row-median geomean, with all checksums matching. Deterministic
probes print identical `19100` under JIT/`-joff`, identical 11-line `-jv`
(10 traces / 1 known root-trace leaving-loop abort), byte-identical 154-line
`-jdump=i`, allocator canary `acc=1480000 gc_delta=2.188` (JIT) / `0.195`
(`-joff`) on both builds, and a 1,200-round differential fuzzer digest
`1654746704` on both. The 894-assertion `test_str_find_capture_leaf.lua`
covers parity, JSON extraction, offsets, embedded NULs, plain/coercion
fallbacks, malformed shapes, cache eviction/GC reuse and JIT parity;
`./check.sh` exits 0 with 141 regression files. Its pinned five-round
full-suite A/B (`RUNS=5`) is **-0.2211%** per-row median geometric mean /
**-0.321%** totals (55/103 faster; mean delta -0.1584%, median |delta|
0.0666%, 92/103 within ±1%, 99/103 within ±2%; all 103 checksums identical;
separate per-file `-jv` pass 321 traces / 0 aborts on both builds with all 24
rows identical; `pattern/gmatch` +0.90%, `pattern/gsub` -1.19%,
`pattern/match` +0.14%, `string/find` -0.06%). The post-phase-132 7-round
upstream refresh reads **0.689280 (-31.07%)** with median |delta| **1.825%**,
47/103 within ±1% and 52/103 within ±2% (87/103 faster; totals 1401.662 vs
1852.233 ms, -24.33%); per-file trace counts match for 22 of 24 across seven
paired diagnostic passes (`algorithms.lua` 89/0 every pass vs upstream 71/0
every pass; `strfast.lua` 14/0 every pass vs upstream 13/0; `buffer.lua` 21
traces on both every pass, upstream one retried abort in five of seven
passes and candidate zero; other 21 files match with 0 aborts every pass on
both builds; over seven passes upstream 2121 traces / 5 aborts, candidate
2254 / 0).

Phase 133 (`src/lj_lex.c`) source-slices buffered identifiers in `lex_scan()`
and classifies reserved words with `lex_keyword()` before interning: a
whole identifier in the current input buffer is passed directly to
`lj_parse_keepstr()` without per-character `lex_savenext()`/`sb` copies, hard
keywords return their token without interning/anchoring or setting `tokval`,
soft keywords `const`/`continue`/`goto` still intern and set `tokval` for use
as names, and boundary/streaming identifiers keep the original copying loop;
`lj_lex_error()` reads `TK_name` text from `tokval`. Fifteen interleaved
parse-macro pairs read **-20.66%** (948.655 -> 752.673 ms; paired median
-20.84%, range -17.48%..-21.49%, all 15 faster; checksum `59904000 42`).
Deterministic probes match under JIT/`-joff` (`42 3668000`; GC-stopped
10-parse delta falls 903.611 -> 716.111 KB), normalized `-jv` is byte-identical
(1 trace / 0 aborts, sha256
`0e2ee8c79ec08d01f497a7ab70366ccfb6b591c847da48bb82a7f1d8b78fb826` on both),
and the 96-line normalized `-jdump=i` IR dump is identical after masking
`HREFK` slots and addresses. The 244-assertion
`test_lex_ident_keyword_scan.lua` covers every keyword, soft-keyword names
and statements, lookalike identifiers, long/buffer-end identifiers and 1..19
byte streaming chunks, repeated keyword-shaped string constants under GC,
error token names and JIT/interpreter parity; `./check.sh` exits 0 with 142
regression files. Its pinned five-round full-suite A/B is **-0.0189%**
per-row median geometric mean / **+0.065%** totals (48/103 faster; mean delta
-0.0090%, median |delta| 0.3926%, 88/103 within ±1%, 96/103 within ±2%; all
103 checksums identical; candidate 322 traces / 0 aborts per report vs
baseline 321 / 0, with 22/24 per-file `-jv` rows identical and
layout/GC-phase-sensitive `algorithms.lua` 90 vs 88 and `strfast.lua` 13 vs
14 differing). The post-phase-133 7-round upstream refresh reads **0.686304
(-31.37%)** with median |delta| **1.645%**, 49/103 within ±1% and 52/103
within ±2% (67/103 faster; totals 1817.543 vs 2413.114 ms, -24.68%); per-file
trace counts match for 22 of 24 across seven paired diagnostic passes
(`algorithms.lua` 90/0 every pass vs upstream 71/0 every pass; `raw.lua`
13/0 every pass vs upstream 13/0 in five passes and 12/0 in two; over seven
passes upstream 2119 traces / 0 aborts and candidate 2254 / 0).


Phase 134 (`src/vm_x64.dasc`) trims the JIT coroutine resume/yield/wrap
continuation handoff without changing stack moves, errors, hooks or wrap
propagation: `vm_exit_interp` defers current-frame `KBASE` loading to the
normal-bytecode label (still loading on static `BC_JLOOP` dispatch, where
`BC_ITERN` may continue in the same frame); `cont_dispatch` skips caller
`KBASE` reload for `->cont_stitch`; `cont_stitch` loads `KBASE` lazily only
for an interpreter continuation, unrolls the first result copy and skips the
loop for a single result, and replaces pointer-based nil-fill bookkeeping
with a `PC_RB - MULTRES` fill loop; `coroutine_resume_wrap` adds a
single-result copy fast path; `coroutine_yield` stores a zero `cframe`
directly and loads `LUA_YIELD` via `eax`. Fifteen interleaved pairs read
**-4.49%** (`coroutine/resume`) and **-4.31%** (`coroutine/wrap`) medians
(paired median -4.75% / -3.95%; 15/15 and 13/15 faster; row-median geomean
-4.40%). Deterministic probes print `1001000 0.000` under JIT/`-joff` on both
builds, `bench/coroutine.lua` emits the same 9 `-jv` traces/names on both, and
normalized `-jdump=+b` output matches over all 36 trace header/IR/stop lines
after masking mcode bytes and timings. The 36-assertion
`test_coroutine_continuation.lua` covers multi-result resume/wrap,
single-result copies, argument/result moves, nil fill, dead/error resume,
wrap error propagation and JIT/interpreter parity; `./check.sh` exits 0 with
143 regression files. Its pinned five-round full-suite A/B is **-0.3295%**
per-row median geometric mean / **-0.149%** totals (49/103 faster; mean delta
-0.3097%, median |delta| 1.2102%, 43/103 within ±1%, 76/103 within ±2%; all
103 checksums identical; candidate and baseline each 324 traces / 1 known
retried abort per report with all 24 per-file `-jv` rows identical). The
post-phase-134 7-round upstream refresh reads **0.700468 (-29.95%)** with
median |delta| **1.384%**, 47/103 within ±1% and 55/103 within ±2% (69/103
faster; totals 1211.819 vs 1544.955 ms, -21.56%); per-file trace counts match
for 22 of 24 across seven paired diagnostic passes (`algorithms.lua` 90/0
every pass vs upstream 71/0 every pass; `buffer.lua` 21/0 every pass on the
candidate vs upstream 21/0 in six passes and 21/1 in one; over seven passes
upstream 2121 traces / 1 abort and candidate 2254 / 0).

Phase 135 (`src/lj_opt_narrow.c`) lowers constant-base `2 ^ e` and
`math.pow(2, e)` with an integer exponent to `IR_LDEXP` (mantissa `1.0`),
avoiding the libm `pow()` call; on x86/x64 it takes the same `MULSD` fast
path as `math.ldexp()` with the x87 `FSCALE` fallback, and non-2/non-integer
paths are unchanged. A standalone C check established bit-identical
`pow(2.0, e)`/`ldexp(1.0, e)` results across boundary and full-int32
exponents. Fifteen interleaved pairs read **-85.41%** on `math/pow`
(20.856 -> 3.042 ms; paired median -85.41%, 15/15 faster; checksum
`104857500000`). Deterministic probes match on baseline/candidate/upstream
(`20971500000 1.031` JIT, `20971500000 0.000` `-joff`), `-jv` records the
same six traces/names with zero aborts, and normalized `-jdump=i` differs
only by four `POW +2` -> `LDEXP +1` instructions and two `HREFK` slot
indices. The 18-assertion `test_pow2_ldexp.lua` covers parity and the trace
lowering; `./check.sh` exits 0 with 144 regression files at that phase. Its pinned
five-round full-suite A/B is **-1.8902%** per-row median geometric mean /
**-0.7602%** totals (64/103 faster; mean delta -0.8623%, median |delta|
0.0792%, 94/103 within ±1%, 99/103 within ±2%; 102-row geomean excluding
`math/pow` -0.0399%; all 103 checksums identical; both builds 322 traces /
0 aborts per report with all 24 per-file `-jv` rows identical). The
post-phase-135 7-round upstream refresh reads **0.693968 (-30.60%)** with
median |delta| **1.779%**, 48/103 within ±1% and 52/103 within ±2% (72/103
faster; totals 2241.799 vs 2822.360 ms, -20.57%); per-file trace counts match
for 22 of 24 across seven paired diagnostic passes (`algorithms.lua` 90/0
every pass vs upstream 71/0 every pass; `buffer.lua` 21/0 every pass on the
candidate vs upstream 21/0 in six passes and 21/1 in round 1; over seven
passes upstream 2121 traces / 1 abort and candidate 2254 / 0).

Phase 136 (`src/lj_tab.c`, `src/lj_record.c`, `src/lj_ffrecord.c`,
`src/lj_ircall.h`) fuses explicit `next(t, k)` key lookup and traversal into
`lj_tab_next_tv(GCtab *t, TValue *tv)`. The recorder passes a two-result
`TMPREF` when the key is non-nil and no reusable traversal index is needed,
replacing `lj_tab_keyindex()` plus `lj_vm_next()` with one helper call that
carries the input key / returned value in `tv[0]` and the next key in `tv[1]`,
with array and interned-string key fast paths before the shared static inline
`tab_keyindex()` fallback; `BC_ITERN`, `mobj` and nil-result paths retain
`lj_vm_next` and the invalid-key check. Fifteen interleaved pairs read
**-2.60%** on `iter/next` (19.727 -> 19.214 ms; paired median -2.57%, 14/15
faster; checksum `64000800000`). Deterministic probes match JIT and `-joff`
output on baseline/candidate/upstream (GC delta within noise), `-jv` for
`bench/iter.lua` is identical, and `-jdump=i` shows 5 `lj_tab_next_tv` call
references in the hot `next` traces instead of the baseline's
`lj_tab_keyindex`/`lj_vm_next` pair (candidate retains 1 `lj_tab_keyindex` and
6 `lj_vm_next` references for the kept paths). The 14-assertion
`test_next_fused.lua` covers array/hash/hole/end/key-type transitions,
invalid keys, mutation and JIT/interpreter parity; `./check.sh` exits 0 with
146 regression files. Its pinned five-round full-suite A/B is **-0.0229%**
per-row median geometric mean / **-0.0419%** totals (47/103 faster; mean delta
-0.0212%, median |delta| 0.0779%, 96/103 within ±1%, 101/103 within ±2%; the
other 102 rows excluding `iter/next` read +0.0051% geomean, neutral;
`iter/next` -2.84%, `iter/pairs` -0.03%, `iter/ipairs` -0.07%; all 103
checksums identical; candidate 321/2, 323/6, 321/2, 321/2, 323/6 traces/raw
aborts per report vs baseline 321/2, 323/6, 321/2, 321/2, 321/2, all known
`algorithms.lua` helper attempts; 24 per-file `-jv` rows identical in rounds
1-4 and round 5 differs only `algorithms.lua` 89/2 vs 91/6). The
post-phase-136 7-round upstream refresh reads **0.688921 (-31.11%)** with
median |delta| **1.954%**, 50/103 within ±1% and 52/103 within ±2% (66/103
faster; totals 2036.008 vs 2614.709 ms, -22.13%); per-file trace counts match
for 22 of 24 across seven paired diagnostic passes (`algorithms.lua` 89/2 in
six passes and 91/6 in one vs upstream 71/0 in six and 70/0 in one;
`buffer.lua` 21/0 every pass vs upstream 21/0 in four passes and 21/1 in
three; over seven passes upstream 2120 traces / 3 aborts and candidate 2249
/ 18).

Phase 137 (`src/lj_strfmt.c`, `src/lj_strfmt.h`, `src/lj_ircall.h`,
`src/lj_ffrecord.c`, `src/lj_opt_fold.c`) adds direct fixed-length interning
helpers `lj_strfmt_chars2/3/4()` that assemble the 2..4 bytes on the stack and
call `lj_str_new()` once. `recff_string_char()` keeps the per-argument
narrowing and `IR_ULE 255` guards but replaces the temporary `IR_TOSTR_CHAR`
values plus `IR_BUFPUT`/`IR_BUFSTR` chain with a single `IR_CALLN`, while 0, 1
and >4 arguments retain the old path; `fload_str_len_chars()` folds the known
`STR_LEN` of these helper results. Fifteen interleaved pairs read **-57.57%**
on `strfast/char` (13.672 -> 5.801 ms; paired median -57.61%, 15/15 faster;
checksum `253499944`). Deterministic probes match JIT and `-joff` checksums on
baseline/candidate (`acc=2297496`; JIT GC-stopped churn delta 33.641 -> 30.953
KB), `bench/strfast.lua` produces identical normalized `-jv` output (13
traces, 0 aborts), and normalized `-jdump=i` replaces 6 `TOSTR`, 8 `BUFPUT`,
2 `BUFSTR` and 2 `BUFHDR` instructions with 2 `CALLN` references to
`lj_strfmt_chars4` while keeping the 6 `IR_ULE` guards. The 29-assertion
`test_string_char_fast.lua` covers 2..4-argument bytes, fallbacks, interning,
double inputs, folded length and error parity; `./check.sh` exits 0 with 147
regression files. Its pinned five-round full-suite A/B is **-0.8714%**
per-row median geometric mean / **-0.6415%** totals (59/103 faster; mean delta
-0.5990%, median |delta| 0.2855%, 94/103 within ±1%, 101/103 within ±2%; all
103 checksums identical; excluding `strfast/char`, the other 102 rows read
-0.0421% geomean / -0.0084% totals, neutral; `strfast/char` itself was -57.62%
at 14.155 -> 5.999 ms; candidate and baseline each 322 traces / 0 aborts per
report with all 24 per-file `-jv` rows identical). The post-phase-137 7-round
upstream refresh reads **0.678712 (-32.13%)** with median |delta| **1.031%**,
51/103 within ±1% and 55/103 within ±2% (76/103 faster; totals 1272.924 vs
1655.865 ms, -23.13%); per-file trace counts match for 23 of 24 across seven
paired diagnostic passes (`algorithms.lua` 90/0 every pass vs upstream 71/0
every pass; over seven passes upstream 2121 traces / 0 aborts and candidate
2254 / 0).

Phase 138 (`src/lj_strfmt_num.c`) adds an out-of-line `strfmt_fixed()` fast
path for plain fixed-point `%.Nf` (`0 <= N <= 9`, no flags/width) when
`n * 10^N` round-trips exactly through `lj_num2int()` as an int32. It writes
the sign, integer part and fractional digits directly (specialized `/100`
and `/10` paths with `lj_strfmt_digits2` for the common precisions), while
negative zero, non-grid values, int32 edges, precision >9 and flagged/width
formats stay on generic `lj_strfmt_wfnum()`. Fifteen interleaved pairs read
**-43.11%** on `buffer/putf` (11.905 -> 6.773 ms; paired median -43.33%,
15/15 faster) and **-13.12%** on `string/format` (8.016 -> 6.964 ms; paired
median -13.99%, 15/15 faster). Deterministic probes match JIT and `-joff`
checksums on baseline/candidate/upstream (`acc=740016779`; GC-stopped churn
delta 1020.566 JIT / 1019.691 `-joff`, upstream 1028.566 / 1027.691);
normalized `-jv` is identical on `bench/string.lua` and `bench/buffer.lua`
(8 traces / 0 aborts and 21 / 0), and normalized `-jdump=i` (287/931 lines)
is identical. The 38-assertion `test_strfmt_fixed_fast.lua` covers the grid,
`-0.0`, int32 edges, rounding ties, non-finite fallbacks, precision/flag
fallbacks, JIT parity and `buffer:putf`; `./check.sh` exits 0 with 149
regression files. Its pinned five-round full-suite A/B is **-0.6504%**
per-row median geometric mean / **-0.3817%** totals (53/103 faster; mean
delta -0.4979%, median |delta| 0.7495%, 69/103 within ±1%, 99/103 within ±2%;
excluding the two targets, the other 101 rows read +0.0478% geomean / +0.0942%
totals, neutral; `buffer/putf` -44.29%, `string/format` -12.66%; all 103
checksums identical; candidate and baseline each 322 traces / 0 aborts per
report with all 24 per-file `-jv` rows identical). The post-phase-138 7-round
upstream refresh reads **0.679406 (-32.06%)** with median |delta| **1.565%**,
38/103 within ±1% and 55/103 within ±2% (73/103 faster; totals 1289.966 vs
1674.224 ms, -22.95%); per-file trace counts match for 23 of 24 across seven
paired diagnostic passes (`algorithms.lua` 90/0 every pass vs upstream 71/0
every pass; over seven passes upstream 2121 traces / 0 aborts and candidate
2254 / 0).

Phase 139 (`src/lj_buf.c`, `src/lj_strfmt.h`, `src/lj_strfmt.c`) adds an
inline G14 fast path to `table.concat()` numeric formatting: values that
round-trip as an int32 write integer digits through the shared inline
`lj_strfmt_wint_core()`, and exact `k8/8` values write their at-most-three
fraction digits through `buf_wfrac8()`, while `-0.0`, non-eighth decimals,
non-finite and out-of-range values fall back to `lj_strfmt_putfnum()` with
full `STRFMT_MAXBUF_NUM + seplen` capacity. Fifteen interleaved pairs read
**-28.88%** on `table/concat_bounds` (6.617 -> 4.706 ms; paired median
-29.28%, 15/15 faster), **-26.02%** on `table/concat_num` (6.673 -> 4.937 ms;
paired median -25.95%, 15/15 faster) and **-33.44%** on `table/concat_sepnum`
(6.513 -> 4.335 ms; paired median -33.58%, 15/15 faster). Deterministic
probes match baseline/candidate under JIT and `-joff` (`acc=599333234`;
GC-stopped churn delta 2304.492 JIT / 2302.922 `-joff`, upstream b82d612
2304.484 / 2306.914), and `bench/table.lua` has identical raw `-jv` (32
traces / 0 aborts) plus identical normalized `-jdump=i` over 929 lines. The
15-assertion `test_table_concat_num_fast.lua` covers values, signs, `-0.0`,
fallbacks, boundaries, separators and JIT parity; `./check.sh` exits 0 with
150 regression files. Its pinned five-round full-suite A/B is **-0.7075%**
per-row median geometric mean / **+0.0280%** totals (56/103 faster; mean
delta -0.4778%, median |delta| 0.5507%, 77/103 within ±1%, 94/103 within ±2%;
excluding the three targets, the other 100 rows read +0.3265% geomean /
+0.4861% totals, and excluding targets plus the two noisy conversion rows the
other 98 rows read -0.1090% / -0.0820% neutral; all 103 checksums identical;
candidate and baseline each 322 traces / 0 aborts per report with all 24
per-file `-jv` rows identical). The post-phase-139 7-round upstream refresh
reads **0.674562 (-32.54%)** with median |delta| **1.370%**, 44/103 within
±1% and 53/103 within ±2% (66/103 faster; totals 1277.775 vs 1658.468 ms,
-22.95%); per-file trace counts match for 22 of 24 across seven paired
diagnostic passes (`algorithms.lua` 90/0 every pass vs upstream 71/0 in
rounds 1-6 and 70/0 in round 7; `raw.lua` 13/0 vs 13/0 in rounds 1-5 and
12/0 in rounds 6-7; `buffer.lua` same count 21 but one upstream abort in
round 3; over seven passes upstream 2118 traces / 1 abort and candidate
2254 / 0).

Phase 140 (`src/lj_record.c`, `src/lj_record.h`, `src/lj_ffrecord.c`) adds an
inline JIT array-successor fast path for explicit `next(t, k)`: integral
array keys whose successor slot is non-nil record `CONV`/`GE 0`/`ADD`/
`FLOAD tab.asize`/`ABC`/`FLOAD tab.array`/`AREF`/guarded `ALOAD` instead of
the `TMPREF` + `lj_tab_next_tv` call, with holes, type changes, resizes, hash
transitions, non-integral/invalid keys and single-result callers falling back
to the helper path. Fifteen interleaved pairs read **-47.18%** on `iter/next`
(15.872 -> 8.384 ms; paired median -47.14%, 15/15 faster; checksums matching)
with neutral `iter/ipairs` (+0.01%) and `iter/pairs` (+0.03%) controls.
Deterministic probes match baseline/candidate/upstream under JIT and `-joff`
(`acc=64002080000`; GC-stopped churn delta 2.098 JIT / 0.445 `-joff` KB on
all three); `bench/iter.lua` has identical raw `-jv` (13 traces / 0 aborts)
and normalized `-jdump=i` differs only in traces 10 and 12, replacing the
helper call in the array loop with inline array loads while keeping the
fallback references. The 45-assertion `test_next_array_fastpath.lua` covers
mixed values, holes, mutations, edge keys, JIT parity and the inline
`IR_ALOAD` IR pin; `./check.sh` exits 0 with 151 regression files. Its pinned
five-round full-suite A/B is **-1.7038%** per-row median geometric mean /
**-1.8799%** totals (53/103 faster; mean delta -1.3152%, median |delta|
0.1087%, 91/103 within ±1%, 99/103 within ±2%; excluding the target, other
102 rows -1.0819% / -1.4415% due to noisy conversion rows, and excluding the
target plus the two conversion rows the other 100 rows -0.0528% / -0.0540%
neutral; all 103 checksums identical; candidate and baseline each 322 traces
/ 0 aborts per report with all 24 per-file `-jv` rows identical). The
post-phase-140 7-round upstream refresh reads **0.668005 (-33.20%)** with
median |delta| **2.655%**, 49/103 within ±1% and 50/103 within ±2% (82/103
faster; totals 1690.944 vs 2190.043 ms, -22.79%); per-file trace counts match
for 23 of 24 across seven paired diagnostic passes (`algorithms.lua` 90/0
every pass vs upstream 71/0 every pass; over seven passes upstream 2121
traces / 0 aborts and candidate 2254 / 0).

Phase 141 (`src/lj_serialize.c` plus the pooled small colocated table blocks
in `src/lj_obj.h`/`src/lj_gc.c`/`src/lj_tab.c`/`src/lj_tab.h` completed in
the intermediate loop commits) adds numeric-array fast paths to serializer
put/get: hoisted per-run capacity checks, a direct header+numeric encode loop
with rollback for mixed/non-number arrays, a colocated array-only decode
allocation (`serialize_newtab_arr`) filling every slot before returning with
a partial-tag fallback, a stack-buffer `lj_serialize_encode()` fast path for
top-level 1..16-element all-number arrays, direct `SBufExt` initialization in
encode/decode, and per-class recycling of `newtab_small()` blocks bounded by a
shared 256 KiB budget and released in `lj_gc_freeall()`. The 125-assertion
`test_serialize_numeric_array_fast.lua` covers module/method encode/decode,
1..17-element arrays, large `n = 32/223/224/300` fallbacks, offset-0/offset-1
tables, holes/mixed/boolean/nested fallbacks, metatable-dictionary guards,
crafted partial-tag decode fallbacks, NaN canonicalization, malformed/
truncated/leftover/depth errors, tiny method buffers and JIT parity/tracing;
it passes on candidate, clean HEAD and pristine upstream, and `./check.sh`
exits 0 with 153 regression files. Deterministic probes match under JIT and
`-joff` (`check=768738878`, `churn_acc=88000`; GC-stopped delta 203.793 KB
JIT / 203.125 KB `-joff` on both baseline and candidate, upstream 188.168 /
187.500 KB), `bench/buffer.lua` has identical raw `-jv` (21 traces / 0
aborts) and checksums and identical normalized `-jdump=i` over 922 IR lines.
Its pinned five-round full-suite A/B is **-0.6157%** per-row median geometric
mean / **-0.5506%** totals (59/103 faster; mean delta -0.5372%, median
|delta| 0.0767%, 93/103 within ±1%, 99/103 within ±2%; excluding the targets,
101 rows -0.1526% / -0.0947%, and excluding the layout-sensitive
`ffi/copy_big` row too the other 100 rows +0.0753% / +0.0902% neutral;
`buffer/codec` -22.25% at 12.924 -> 10.049 ms and `buffer/encbuf` -20.57% at
16.447 -> 13.064 ms; all 103 checksums identical; candidate and baseline each
322 traces / 0 aborts per report with all 24 per-file `-jv` rows identical).
Against the intermediate HEAD `5196e36` the final changes read **-0.0828%**
geomean / -0.0663% totals (57/103 faster, 99/103 within ±1% and ±2%;
`buffer/codec` -4.57% 10.550 -> 10.068 ms, `buffer/encbuf` -6.21% 14.067 ->
13.193 ms, 5/5 rounds faster each, other 101 rows +0.0081% / +0.0183%
neutral). The post-phase-141 7-round upstream refresh reads **0.653573
(-34.64%)** with median |delta| **2.229%**, 47/103 within ±1% and 51/103
within ±2% (83/103 faster; totals 1358.599 vs 1859.075 ms, -26.92%);
`buffer/codec` -54.9% (10.089 vs 22.389 ms), `buffer/encbuf` -18.5% (12.720
vs 15.610 ms); per-file trace counts match for 23 of 24 across seven paired
diagnostic passes (`algorithms.lua` 90/0 every pass vs upstream 71/0 every
pass; over seven passes upstream 2121 traces / 0 aborts and candidate 2254 /
0).

Phase 142 (`src/lj_str.c`) rewrites `lj_str_find()`'s short fixed-string
scan: one-byte patterns use one direct `memchr()`, 2..9-byte patterns probe
the first 16 candidate positions inline with an 8-byte little-endian SWAR
first-byte test (two words) verified against the byte and
`str_find_eq_small()`'s overlapping 16/32-bit tail compare, and the scalar
tail up to 16 positions; longer candidate ranges and patterns longer than
nine bytes route to out-of-line `str_find_long()` retaining `memchr()` and
`memcmp()` fallbacks. The 12-assertion
`test_str_find_short_fixed.lua` covers over 10,000 short-fixed cases across
lengths 0..12, offsets, false first-byte candidates, binary/high bytes,
start-index forms, deterministic random subjects, JIT/interpreter parity and
a traced benchmark-shaped scan; it passes on candidate, clean HEAD and
upstream `b82d612`, and `./check.sh` exits 0 with 154 regression files. Its
targeted 15-pair A/B reads **-17.57%** on `string/find` (14.783 -> 12.185
ms; paired median -17.59%; 15/15 faster; range -18.46%..-17.07%) with
layout-noise controls `string/concat` (-0.77%) and `string/format` (-0.04%).
Deterministic `bench/string.lua` runs have identical raw `-jv` trace streams
(8 traces / 0 aborts) and checksums, and identical normalized `-jdump=i`
over 287 lines; no allocation/GC code changed. Its pinned five-round
full-suite A/B is **-0.1895%** per-row median geometric mean / **-0.0944%**
totals (47/103 faster; mean delta -0.1645%, median |delta| 0.0578%, 92/103
within ±1%, 96/103 within ±2%; other 102 rows -0.0016% geomean / +0.0617%
totals neutral; `string/find` -17.62% at 14.805 -> 12.197 ms, 0.80%/0.18%
spreads, paired median -17.67%, 5/5 faster; all 103 checksums identical;
candidate and baseline each 322 traces / 0 aborts per report with all 24
per-file `-jv` rows identical). The post-phase-142 7-round upstream refresh
reads **0.660367 (-33.96%)** with median |delta| **2.254%**, 49/103 within
±1% and 51/103 within ±2% (75/103 faster; totals 1674.231 vs 2190.031 ms,
-23.55%); `string/find` -21.7% (12.183 vs 15.558 ms, 0.2%/3.5% spreads);
per-file trace counts match for 23 of 24 across seven paired diagnostic
passes (`algorithms.lua` 90/0 every pass vs upstream 71/0 every pass; over
seven passes upstream 2121 traces / 0 aborts and candidate 2254 / 0).

Phase 144 (`src/lj_buf.c`) moves the x64 whole-string
`string.lower`/`string.upper`/`string.reverse` paths from 4-byte to 8-byte
words: `buf_case8()` applies the SSE2 ASCII case mask to eight bytes at once,
`lj_buf_putstr_reverse()` uses `movbe` 8-byte loads/stores, case conversion
routes 5..7-byte remainders to an out-of-line 4-byte fallback, and the rare
buffer-grow paths are split into `LJ_NOINLINE` `*_slow()` helpers so the
in-buffer path is frame-free; the x86 four-byte loops and short-string byte
loops are unchanged. Its 387-assertion `test_strtransform_x64_words.lua`
covers lengths 0..40 plus 47..129 and cold-grow 257..4097, all byte values
including high bytes/NULs, repeat interning identity, double reverse and a
traced mixed-length JIT loop with interpreter parity; it passes on candidate,
clean HEAD and upstream `b82d612`, and `./check.sh` exits 0 with 157
regression files. Deterministic `bench/strops.lua` runs have identical `-jv`
stderr trace streams (3/0 traces/aborts) and checksums, identical normalized
`-jdump=i` over 234 lines, and matching `-joff` checksums. Its targeted
15-pair A/B reads **-2.80%** on `strops/lower` (10.207 -> 9.921 ms; paired
median -2.81%; 15/15 faster; 0.6%/0.7% spreads), **-3.08%** on `strops/upper`
(10.182 -> 9.868 ms; paired median -3.08%; 15/15 faster; 0.6%/0.7% spreads)
and **-4.59%** on `strops/reverse` (9.714 -> 9.268 ms; paired median -4.59%;
15/15 faster; 2.5%/0.4% spreads). Its pinned five-round full-suite A/B is
**+0.0444%** per-row median geometric mean / **+0.0470%** totals (46/103
faster; mean delta +0.0577%, median |delta| 0.0911%, 94/103 within ±1%,
96/103 within ±2%; `strops/lower` -2.77% at 10.182 -> 9.900 ms,
0.32%/0.69% spreads, paired median -2.65%, 5/5 faster; `strops/upper`
-2.99% at 10.172 -> 9.868 ms, 0.12%/0.30% spreads, paired median -2.99%,
5/5 faster; `strops/reverse` -4.43% at 9.696 -> 9.266 ms, 0.72%/0.37%
spreads, paired median -4.51%, 5/5 faster; excluding the targets plus the
layout-sensitive `cdata/divmod` row (+14.19%, 11.482 -> 13.111 ms, 0/5
faster) the other 99 rows read +0.0170% / +0.0105% neutral; baseline and
candidate each carry 321/2-or-323/6 known retried `algorithms.lua` helper
attempts with 23/24 per-file `-jv` rows identical in rounds 1, 3 and 5 and
24/24 in rounds 2 and 4). The post-phase-144 7-round upstream refresh reads
**0.658716 (-34.13%)** with median |delta| **2.594%**, 49/103 within ±1%
and 50/103 within ±2% (74/103 faster; totals 1670.756 vs 2191.630 ms,
-23.77%); `strops/lower` -55.2%, `strops/upper` -55.4%, `strops/reverse`
-56.1%, `buffer/putf` -62.1% and `string/format` -60.5%, with candidate
spreads much tighter (up to 18.1% on `algorithms/comparator_sort`) and
per-file trace counts matching for 23 of 24 across seven paired diagnostic
passes (`algorithms.lua` 89/2-or-91/6 known retried helper attempts every
pass vs upstream 71/0 every pass; upstream's known async `buffer.lua`
finalizer abort appears in round 5; over seven passes upstream 2121 traces /
1 abort and candidate 2251 / 22).

Phase 145 (`src/lj_record.c`) records the `ITERN` array-part step inline
instead of calling `lj_vm_next()` for every contiguous array element.
`rec_itern_array()` emits `FLOAD tab.asize`, an `ABC` array-bound guard,
`FLOAD tab.array`, `AREF`, a typed `ALOAD`, the numeric key conversion and
`ADD idx + 1`, and falls back to `lj_record_next()` for holes, the array/hash
boundary, non-integral or keyindex-tagged control values, type changes and
resizes. Its 36-assertion `test_itern_array_fastpath.lua` covers contiguous
and mixed-type arrays, holes, hash tails, key zero, single/hash-only tables,
mutation after trace compilation, JIT/interpreter parity and an inline
`IR_ALOAD` pin; it passes on the candidate, clean HEAD and upstream `b82d612`,
and `./check.sh` exits 0 with 158 regression files. Deterministic
`bench/iter.lua` runs have candidate raw `-jv` 14 traces / 0 aborts vs baseline
13 / 0 (the intended new boundary/value-guard side trace), matching checksums,
and a normalized `-jdump=i` diff limited to the trace-4 IR replacement and
side-trace renumbering; JIT/`-joff` outputs match, and a GC-stopped
table-mutation probe reports identical sums and allocation counts. Its
targeted 15-pair A/B reads **-42.51%** on `iter/pairs` (17.567 -> 10.100 ms;
paired median -42.53%; 15/15 faster; range -42.71%..-42.00%; 0.57%/1.17%
spreads) with neutral controls `iter/next` (+0.08%) and `iter/ipairs`
(-0.10%). Its pinned five-round full-suite A/B is **-0.6291%** per-row median
geometric mean / **-0.4908%** totals (54/103 faster; mean delta -0.4968%,
median |delta| 0.0849%, 98/103 within ±1%, 101/103 within ±2%; `iter/pairs`
-42.60% at 17.567 -> 10.083 ms, 0.11%/0.28% spreads, paired median -42.60%,
5/5 faster; excluding it the other 102 rows read -0.0929% / -0.0457%
neutral, and excluding layout-sensitive `cdata/divmod` too +0.0375% /
+0.0528%; baseline and candidate record 322/0 and 323/0 traces/aborts every
report, differing only in `iter.lua` 13/0 -> 14/0). The post-phase-145
7-round upstream refresh reads **0.656097 (-34.39%)** with median |delta|
**2.541%**, 47/103 within ±1% and 49/103 within ±2% (83/103 faster; totals
1666.640 vs 2192.092 ms, -23.97%); `iter/pairs` -42.4% (10.108 vs 17.555 ms,
0.4%/0.4% spreads), `iter/next` -49.0%, `buffer/putf` -62.2%,
`strops/lower`/`upper`/`reverse` -55.9%/-56.1%/-57.0%, and `string/format`
-60.6%; per-file trace counts match for 22 of 24 across seven paired
diagnostic passes (`algorithms.lua` 90/0 every pass vs upstream 71/0; the
new `iter.lua` 14/0 vs upstream 13/0; other 22 files match with 0 aborts
every pass; over seven passes upstream 303 traces / 0 aborts and candidate
323 / 0).

Phase 146 (`src/lj_opt_narrow.c`) narrows constant and runtime integral
numeric divisors in `lj_opt_narrow_mod()`: a `KNUM` divisor passing
`lj_num2int_check()` and nonzero narrows to `KINT`, and a loop-invariant
runtime `NUM` divisor observed as a nonzero int32 gets an `EQ num` guard
against `knum(k)` before narrowing, so power-of-two `BAND` and
`fold_intmod_magic()` lowering apply instead of the FP
`DIV`/`FPMATH floor`/`MUL`/`SUB` sequence. A numeric dividend is recovered
from a preceding `CONV num.int` when possible or checked with
`CONV int.num` (`IRCONV_CHECK`); fractional, zero, out-of-int32, NaN,
infinity and `-0.0` inputs remain on the FP path with unchanged string and
table-key coercion. Its 104-assertion `test_mod_narrow.lua` covers
constant/runtime integral divisors (positive/negative, powers of two,
non-powers and int32 boundaries), changing/fractional/large divisors,
`-0.0`/zero-divisor/NaN/infinity/strings/table keys, JIT/interpreter parity
and the IR contract, passing on the candidate and failing the IR-contract
assertion on clean HEAD; `./check.sh` exits 0 with 159 regression files
(`test_bench_suite.lua`'s exact cdata trace count moves 6 -> 8 for the two
guarded narrowed-mod side paths). Deterministic `-jv` matches on 23/24
benchmark files (only `cdata.lua` 6/0 -> 8/0), and normalized `-jdump=i`
differs only in `algorithms.lua`, `cdata.lua`, `math.lua` (sqrt trace),
`raw.lua`, `strfast.lua` and `table.lua`. Its targeted 15-pair A/B reads
**-45.97%** on `raw/access` (19.786 -> 10.691 ms), **-45.55%** on
`table/reuse`, **-41.65%** on `math/sqrt` (21.369 -> 12.468 ms), **-19.52%**
on `raw/equal`, **-5.76%** on `strfast/char` and **-1.09%** on
`algorithms/matmul` (all 15/15 pairs faster), with layout-noise `math/pow`
and `math/ldexp` on identical IR. Its pinned five-round full-suite A/B is
**-1.8916%** per-row median geometric mean / **-2.3117%** totals (60/103
faster; mean delta -1.4627%, median |delta| 0.0605%, 93/103 within ±1%,
96/103 within ±2%; `raw/access` -45.92%, `table/reuse` -45.67%, `math/sqrt`
-41.67%, `raw/equal` -19.58%, `strfast/char` -5.67%, `algorithms/matmul`
-1.28%, `cdata/tonumber` -0.24%, all 5/5 faster; baseline 323 traces / 0
aborts vs candidate 325 / 0 every round, differing only `cdata.lua` 6/0 ->
8/0). The post-phase-146 7-round upstream refresh reads **0.634913
(-36.51%)** with median |delta| **7.645%**, 42/103 within ±1% and 44/103
within ±2% (78/103 faster; totals 1313.379 vs 1856.543 ms, -29.26%);
per-file trace counts match for 21 of 24 across seven paired diagnostic
passes (`algorithms.lua` 90/0 every pass vs upstream 71/0; `iter.lua` 14/0
vs upstream 13/0; `cdata.lua` 8/0 vs upstream 6/0; other 21 files match
with 0 aborts every pass; over seven passes upstream 303 traces / 0 aborts
and candidate 325 / 0).

Phase 143 (`src/lj_strfmt_num.c`) marks the phase-138 plain `%.Nf` fast path
`LJ_AINLINE` and replaces its three internal `lj_strfmt_wint()` calls with
the shared inline `lj_strfmt_wint_core()` writer, removing two call/return
levels from `string.format` and `buffer:putf` fixed-precision conversion while
keeping the generic fallbacks, `-0.0`, rounding and width/flag behavior. Its
22-assertion `test_strfmt_fixed_inline.lua` covers exact `%.1f`/`%.2f` values
at half/quarter, sign, int32-scaled boundaries, off-grid/width fallbacks,
model-checked JIT loops for `string.format` and `buffer:putf`, and traced-loop
checks; it passes on candidate, clean HEAD and upstream `b82d612`, and
`./check.sh` exits 0 with 156 regression files. Its targeted 15-pair A/B
reads **-14.89%** on `buffer/putf` (11.391 -> 9.695 ms; paired median -14.91%;
15/15 faster; 0.89%/0.71% spreads) and **-2.29%** on `string/format` (10.126
-> 9.894 ms; paired median -1.59%; 15/15 faster; 3.54%/4.88% spreads), with
neutral `buffer/put`, `buffer/get`, `string/concat`, `string/find` and
`conv/tostring` controls (within 0.1-0.6%). Deterministic `bench/buffer.lua`
and `bench/string.lua` runs have identical raw `-jv` trace streams (21/0 and
8/0 traces/aborts) and checksums, and identical normalized `-jdump=i` over
931 and 287 lines; no allocation/GC code changed. Its pinned five-round
full-suite A/B is **-0.5362%** per-row median geometric mean / **-0.5275%**
totals (56/103 faster; mean delta -0.4955%, median |delta| 0.0720%, 94/103
within ±1%, 97/103 within ±2%; `buffer/putf` -14.95% at 11.385 -> 9.683 ms,
0.82%/0.48% spreads, paired median -14.92%, 5/5 faster; `string/format`
-3.42% at 10.172 -> 9.824 ms, 2.28%/1.69% spreads, 5/5 faster; excluding the
targets plus the noisy conversion rows the other 99 rows read -0.0120% /
-0.0340% neutral; all 103 checksums identical; candidate and baseline each
324 traces / 1 known retried `algorithms.lua` helper abort per report with all
24 per-file `-jv` rows identical). The post-phase-143 7-round upstream refresh
read **0.657247 (-34.28%)** with median |delta| **3.095%**, 50/103 within
±1% and 51/103 within ±2% (70/103 faster; totals 1979.926 vs 2631.291 ms,
-24.75%); `buffer/putf` -63.9% (9.699 vs 26.889 ms, 0.6%/1.1% spreads) and
`string/format` -59.1% (9.905 vs 24.236 ms, 3.4%/0.9% spreads); candidate
spreads were wider this run (up to 80.2% on `bit/shift`), and per-file trace
counts match for 23 of 24 across seven paired diagnostic passes
(`algorithms.lua` 92/1 known retried helper abort every pass vs upstream
71/0 every pass; upstream's known async `buffer.lua` finalizer abort appears
in rounds 1, 2 and 7; over seven passes upstream 2121 traces / 3 aborts and
candidate 2268 / 7). The post-phase-142 refresh read **0.660367 (-33.96%)**
with median |delta| 2.254%, 49/103 within ±1% and 51/103 within ±2% (75/103
faster; totals 1674.231 vs 2190.031 ms, -23.55%); `string/find` -21.7%
(12.183 vs 15.558 ms, 0.2%/3.5% spreads).

Read the headline as a whole-tree number, not as per-phase attribution: two
refreshes of the *same* upstream source differ by a median of 7% per row, with
a few layout-sensitive rows moving 2-2.3x, so the step from the phase-54
refresh's 0.7912 (-20.88%) to phase 55's 0.7772 (-22.28%) is mostly that
refresh-to-refresh drift and not any single phase's change; the latest post-phase-146 7-round refresh reads 0.634913 (-36.51%), the post-phase-145 7-round refresh reads 0.656097 (-34.39%), the post-phase-144 7-round refresh reads 0.658716 (-34.13%), the post-phase-143 7-round refresh reads 0.657247 (-34.28%), the post-phase-142 7-round refresh reads 0.660367 (-33.96%), the post-phase-141 7-round refresh reads 0.653573 (-34.64%), the post-phase-140 7-round refresh reads 0.668005 (-33.20%), the post-phase-139 7-round refresh reads 0.674562 (-32.54%), the post-phase-138 7-round refresh reads 0.679406 (-32.06%), the post-phase-137 7-round refresh reads 0.678712 (-32.13%), the post-phase-136 7-round refresh reads 0.688921 (-31.11%), the post-phase-135 7-round refresh reads 0.693968 (-30.60%), the post-phase-134 7-round refresh reads 0.700468 (-29.95%), the post-phase-133 7-round refresh reads 0.686304 (-31.37%), the post-phase-132 7-round refresh reads 0.689280 (-31.07%), the post-phase-131 7-round refresh reads 0.692383 (-30.76%), the post-phase-130 7-round refresh reads 0.699837 (-30.02%), the post-phase-129 discovery 9-round refresh reads 0.686396 (-31.36%), the post-phase-129 9-report refresh reads 0.703678 (-29.63%), the post-phase-128 7-round refresh reads 0.705651 (-29.43%), the post-phase-127 7-round refresh reads 0.7001 (-29.99%), the post-phase-126 7-round refresh reads 0.7089 (-29.11%), the post-phase-125 7-round refresh reads 0.6890 (-31.10%), the post-phase-124 discovery 7-round refresh reads 0.6920 (-30.80%), the post-phase-124 7-round refresh read 0.7117 (-28.83%), the post-phase-123 7-round refresh reads 0.7170 (-28.30%), the post-phase-122 7-round refresh reads 0.7171 (-28.29%), the post-phase-121 7-round refresh reads 0.7171 (-28.29%), the post-phase-120 7-round refresh reads 0.7074 (-29.26%), the post-phase-119 7-round refresh reads 0.7079 (-29.21%), the post-phase-119 five-round refresh reads 0.708 (-29.20%), the post-phase-118 refresh reads 0.703 (-29.66%), the post-phase-117 refresh reads 0.715 (-28.46%), the post-phase-116 refresh reads 0.7165 (-28.35%), the post-phase-115 refresh reads 0.7074 (-29.26%), the post-phase-114 refresh reads 0.7082 (-29.18%), the phase-114 refresh reads 0.7188 (-28.12%), the phase-113 refresh reads 0.7191 (-28.09%), the phase-112 refresh reads 0.7185 (-28.15%), the phase-111 refresh reads 0.7173 (-28.27%), the phase-110 refresh reads 0.7184 (-28.16%), the phase-109 refresh reads 0.7007 (-29.93%), the phase-108 refresh reads 0.6987 (-30.13%), the phase-107 refresh reads 0.7188 (-28.12%), the phase-106 refresh reads 0.7193 (-28.07%), the phase-105 refresh reads 0.7161 (-28.39%), the phase-104 refresh reads 0.7068 (-29.32%), the phase-103 refresh reads 0.7084 (-29.16%), the phase-102 refresh reads 0.7192 (-28.08%), the phase-101 refresh reads 0.7203 (-27.97%), the phase-100 refresh reads 0.7174 (-28.26%), the post-phase-99
discovery refresh reads 0.7162 (-28.38%), the phase-99 refresh
reads 0.7181 (-28.19%), the phase-98 refresh reads 0.7197
(-28.03%), the phase-97 refresh reads 0.7217
(-27.83%), the phase-96 refresh reads 0.7208
(-27.92%), the phase-95 refresh reads 0.7090 (-29.10%), the post-phase-94
discovery refresh
reads 0.7104 (-28.96%), the phase-94 refresh
read 0.7083 (-29.17%), the phase-93 refresh read 0.7247
(-27.53%), the phase-92 refresh read 0.7248 (-27.52%), the phase-91 refresh
read 0.7249 (-27.51%), after the
post-phase-89 discovery
refresh's 0.7109 (-28.91%), the phase-89 refresh's 0.7102 (-28.98%) and the
phase-88 refresh's 0.7252
(-27.48%), the phase-87 refresh's 0.7269 (-27.31%), the phase-86 refresh's
0.7281 (-27.19%), the phase-85 refresh's
0.7130 (-28.70%), the phase-84 discovery
refresh's 0.7193 (-28.07%),
phase-83's 0.7184 (-28.16%),
phase 82's 0.7291 (-27.09%),
phase 81's 0.7082 (-29.18%), phase 80's 0.7333 (-26.67%),
the phase-79 refresh's 0.7458
(-25.42%), the phase-78 refresh's
0.7449 (-25.51%), the post-phase-77 discovery
refresh's 0.7423 (-25.77%), the phase-77 refresh's 0.7385 (-26.15%), the phase-76 refresh's 0.7444
(-25.56%), the phase-75 refresh's 0.7486
(-25.14%), the phase-74 refresh's 0.7501
(-24.99%), the phase-73 refresh's 0.7497
(-25.03%), the post-phase-72 discovery refresh's 0.7488 (-25.12%), the phase-72 refresh's 0.7453 (-25.47%), the
phase-71 refresh's 0.7499 (-25.01%), the
phase-70 refresh's 0.7501 (-24.99%), the
phase-69 refresh's 0.7483 (-25.17%), the phase-68 refresh's 0.7343 (-26.57%), the post-phase-67
discovery refresh's 0.7351 (-26.49%), the phase-67 refresh's 0.7495 (-25.05%),
the phase-66 refresh's 0.7493 (-25.07%), the phase-65 refresh's 0.7574
(-24.26%), the phase-64 refresh's 0.7603 (-23.97%), the post-phase-62
discovery refresh's 0.7707 (-22.93%) and phase-62's 0.7603 (-23.98%), with the
step from phase 62 including the phase-63 dense-concat gain. Each phase is
attributed by the same-runner A/B tables in `BENCH_LOG.md`.

Phase 47 (inline short-string payload copies) was a further incremental
-0.32% full-suite geometric mean, -0.30% totals, measured against the
phase-46 build; it is reported below as an incremental row and is not part of
the
headline figure, which is a direct upstream run after phase 146 (the
latest post-phase-146 7-round refresh; phases 58-146 have separate incremental A/Bs reported below).

Phase 48 (adaptive short-string pool budget, peak-aware intern-table shrink)
is **-13.6% on the macro JSON/inspect workload** (median of 30 interleaved
pairs) and neutral on this suite (+0.21% geometric mean, inside the +-1.3%
same-build noise).

Phase 49 (inline the length-specialized 1..8 byte string hash into `lj_str_new`
instead of calling the sparse hash out of line) is **-15.1% on a pure C
`lua_pushlstring()` intern-hit microbenchmark for 1..8 byte keys** (9.09 ->
7.72 ns/key), -10.7% for mixed 1..12 byte keys, about **-1.9% on the macro
workload** and **-1.3% on the string-heavy 38-benchmark subset**, while the
full 103-benchmark suite was neutral (+0.07%, inside a +-3-4% split-half
noise band). It changes no hash value, `sid` or intern identity, only the call
structure.

Phase 50 (constant integer modulo) turns `i % k` into a ceil-magic
multiply/shift plus a three-op sign fixup, so no constant divisor reaches
`lj_vm_modi` any more. Against the pre-fold parent `b08edbb` it is **-3.66%
on the full 103-benchmark geometric mean / -2.68% on the totals**, with every
round between -3.58% and -3.81%; `ffi/copy_str` -64.9%, `math/ldexp` -63.9%,
`bit/shift` -51.4%, `math/clamp` -50.4%, `ffi/fill` -22.0%,
`buffer/reserve` -19.7%. The three-op fixup alone is another -1.62% on a
39-benchmark modulo-heavy subset and -10.7% on a pure `i % k` loop over the
`ac98c26` build.

Phase 51 (compiled bracket classes) compiles each `[...]` class once into a
256-bit accept set cached in `global_State`, so the matcher's run-length loops
test one bit per byte instead of re-parsing the class source for every byte.
Against the phase-50 build (`2806d44`) on a lexer-like 156 KB source:
`gsub [%d]+` **-59.2%**, `gsub` / `gmatch [%a_][%w_]*` **-33.6% / -33.9%**,
`gsub [0-9a-f]+` -19.1%, `gmatch [0-9a-f]+` -17.6%, and a `find [0-9a-f]+`
loop -5.6%. One-off tiny patterns are unchanged (worst +0.8%, and runs under
16 bytes keep the old scan), and the 103-benchmark suite is neutral (-0.32%
geometric mean, -0.42% totals, all checksums identical) because
`bench/pattern.lua` uses `%d+`/`%a+` and contains no bracket classes.
Byte-exact equivalence with upstream is pinned by a 0..255 byte matrix over 39
class forms (identical 10,553-byte digest on both builds) and by a
268-assertion regression test that also passes on pristine `b82d612`.

Phase 52 (contiguous bump chunks under the short-string free lists) gives
each `lj_str_size()` class an 8 KB bump chunk that fresh blocks are carved
from, while swept blocks keep coming from the phase-47/48 free lists. This
restores the locality the free lists had traded away: a table built by
`"k"..i` again has its equal-length key headers next to each other, so
explicit `next(t, "k"..i)` re-hashing walks a contiguous run. In a targeted
six-file run (31 benchmarks, five `RUNS=7` rounds per build, pinned CPU) the
change is -0.13% geomean and `iter/next` is 15.251 -> 13.427 ms (**-12.0%**),
while the full suite is neutral (+0.21%/+0.71% in the two measurement sets,
inside a same-binary control whose paired rounds span -1.4%..+0.9%). Arena
ownership lives in bit 7 of `hashalg`, so recycled blocks never reach the
general allocator, and the phase-48 byte budget now covers chunks plus
non-arena free-list blocks.

Phase 53 (record upvalue-free `BC_FNEW` closures and safe `BC_UCLO` no-ops)
removes the trace-abort/blacklist wall in closure-creating hot loops. Against
the pre-change build it is **-7.47% paired median (-5.90% mean)** on the macro
workload over 20 pinned interleaved pairs (identical checksum), and a direct
callback probe replaces 9 `NYI: bytecode FNEW` aborts with one recorded loop
trace and 0 aborts. Across five fresh macro `-jv` runs, FNEW aborts drop from
23-32 to 3 (the remaining upvalue-capturing closure, still conservative) and
the observed encoder blacklisting (18 blacklist aborts in 1/5 base runs)
disappears. The 103-benchmark suite is neutral (+0.15% geometric mean,
+0.07% totals against the pre-change build, all checksums and trace counts
identical), so it does not move the headline delta.

Phase 54 (internalized `table.sort`) replaces the public-API keep-juggling
with direct `lj_tab_getint`/`lj_tab_setint` access, GC-rooted `TValue`
scratch slots and a direct `lj_vm_call` comparator path, with fast default
comparisons for nil, numbers and strings. Against the phase-53 build
(`3cdfc32`) it is **-59.8% on `algorithms/comparator_sort`** (17.504 -> 7.035
ms, spreads 3.4%/2.9%), **-1.041% full-suite geometric mean** and -0.701%
totals over three interleaved `RUNS=5` rounds. Targeted pinned pairs give
-56.0% on default numeric sorts, -47.0% on default string sorts, -57.7% on
an explicit Lua comparator and -23.9% on `__lt` tables; the mixed macro
workload moves 0.1858 -> 0.1363 s (**-26.65%**, paired median -26.67%,
15/15 pairs faster, checksum `8622917` identical).

Phase 55 (inline the sparse string hash for every key over 8 bytes, compare up
to 32 bytes inline) removes the last out-of-line hash call from interning: the
ARX body is constant time, so the wrapper only added a call for 9..12 byte and
>32 byte keys, and the compare dispatch left 9..32 byte bucket hits on
`memcmp()`. No hash value changes, so bucket placement, secondary hashing,
`sid`, intern identity and the arena bit are untouched. Against the pre-change
HEAD (`7219fc9`) the full 103-benchmark suite is **-0.150% geometric mean**
over five interleaved `RUNS=5` rounds (all five rounds negative, totals flat),
the string/allocation-heavy 38-benchmark subset is **-0.529%**, and the rows
that intern their own output move most: `table/concat_bounds` **-8.2%**,
`table/concat_sepnum` -8.1%, `buffer/put` -3.9%, `fmt/str` -3.8%,
`table/concat_num` -2.0%, `strops/lower` -1.4%, `strops/upper` -1.3% and
`ffi/string` -1.1%, each faster in 5/5 rounds. The mixed macro workload is
neutral, because interning is only a few percent of it.

Phase 56 (two-digit decimal and byte-pair hex integer formatting) replaces the
reverse single-digit `%10`/`/=10` and nibble loops in
`lj_strfmt_putfxint()` with `lj_strfmt_digits2` pair writers and removes the
compiler-generated `memset`/`memcpy` calls from short field padding and digit
copies. Against the pre-change HEAD (`7ed4d05`) the suite benchmark `fmt/int`
is **-4.27%** over five interleaved `RUNS=5` rounds (faster 5/5, 19.210 ->
18.389 ms), the macro format row `%06d:%s:%.2f:%x` is **-4.93%** over nine
pinned interleaved pairs (50.583 -> 48.087 ms), and a broader five-`putfxint`
fixed-width/hex row is **-14.00%** (70.857 -> 60.934 ms). The full 103-row
suite is neutral (round geomeans -0.26%..+0.22%, mean -0.01%), with only
`fmt/int` on the changed path.

Phase 57 (inline dead-string recycling in the GC string sweep) removes the
per-chain and per-dead-string call boundaries from the sweep and keeps the
intern-table pointer in a local for the whole sweep batch. Against the
pre-change HEAD (`6400e80`) the short-string churn row is **-4.07%** (median
of 15 interleaved pairs, mean -4.18%), the mixed macro workload is **-1.48%**
(median, mean -1.33%), and the full suite is neutral (-0.30% geometric mean,
-0.14% totals, 56/103 rows faster), as expected for a GC-sweep change.

Phase 58 (cached pattern prefixes and inlined capture stack checks) removes
per-yield pattern-prefix parsing from `gmatch_aux` and the out-of-line
`luaL_checkstack` call from `push_captures`, and scans `%class` prefixes
without the `singlematch` dispatch. Against the pre-change HEAD (`f60dd07`)
the targeted five-round interleaved `pattern.lua` A/B moves `pattern/gmatch`
**-3.45% median** (9.378 -> 9.054 ms, paired mean -3.79%, range -5.69% ..
-0.45%), `pattern/match` **-2.11%**, and `pattern/gsub` flat (+0.01%, paired
mean -0.31%). The full 103-row suite is neutral within layout noise (+0.42%
geometric mean, +0.47% totals, with the three pattern rows faster by
1.4-2.8%); all checksums and all 24 per-file `-jv` trace counts are identical.

Phase 59 (COW/self-set fast paths in `buffer:set`) skips the free/reset/init
sequence when `buffer:set` replaces an already-borrowed string, restores only
the read pointer when re-setting the same anchored string, and emits a single
two-argument `lj_bufx_setstr` helper call from the recorder instead of a
`STRREF`/`FLOAD` pair plus four-argument `lj_bufx_set`. Against the pre-change
HEAD (`1744206`) the targeted five-round interleaved `buffer.lua` A/B moves
`buffer/set` **-12.11% median** (15.455 -> 13.584 ms, paired mean -13.39%,
range -16.47% .. -10.95%), and the full 103-row suite is neutral-to-faster
(-0.238% geometric mean, -0.276% totals, 58/103 rows faster); all checksums
and `-jv` trace counts are identical.

Phase 60 (per-table border hint for `lj_tab_len`) caches the last validated
length border in a new `GCtab.lenhint` slot and lets `lj_tab_len` probe it and
its two neighbours before running the binary search, so repeated `#t` in
`table.insert`/`table.remove` sequences is O(1) while a stale hint still
revalidates to a real border. Against the pre-change HEAD (`9acbfe3`)
`table/insert_remove` (60,000 inserts followed by 60,000 removes) falls
24.561 -> 5.748 ms (**-76.60%**, faster 5/5 pairs), and the full 103-row suite
is **-1.364% geometric mean / -0.875% totals** (61/103 rows faster, 89/103
within ±1%, every round negative); `GCtab` grows 64 -> 72 bytes and the
allocation rows stay flat within 0.2%. All checksums and per-file `-jv` trace
counts are identical.

Phase 61 (batched intern-table chain sweep) keeps phase 57's 16-chain batch and
`GCSWEEPCOST` accounting exactly, but turns the cost budget into one exclusive
end index per step, loads four chain heads and sweeps the non-empty ones from
those registers, and passes the head plus the per-batch `otherwhite()` mask into
`gc_sweepstr()`. It replaces HEAD's all-empty four-chain group test, whose
premise does not hold: instrumented runs put real intern tables at 50-76%
non-empty chains, so the group test mostly paid three extra loads. Against HEAD
(`74bacad`) the GC churn row (100k interned strings, 100 full collections) is
**-8.36%** and a 100k-live-key table with per-cycle churn is **-10.46%** (medians
of 9 interleaved rounds), phase-57's short-string churn row is -3.73%, and the
full 103-benchmark suite is neutral (+0.03% geometric mean, -0.04% totals, all
checksums identical). The instruments agree that nothing else moved: `-jv`
trace/abort counts and all 24 per-file checksums match HEAD, `-jdump` output is
identical after masking ASLR addresses, and an instrumented build pair prints
the same sweep accounting per intern-table pass (64/256/512/1024 steps of 16
chains).

Phase 62 extends the phase-51 compiled bracket-class bitmap to the remaining
matcher paths: single-character tests (`singlematch`, including default
unquantified items and `?`/`*`/`+`/`-` quantification), minimum expansions,
two-byte `%class` items, and `%f[...]` frontiers. The class cache grows to 16
hashed/probed slots with last-hit memoization, stores a char-class bit mask for
common `%a`/`%d`/`%w` forms and a compiled 256-bit map for the rest, and keeps
the original byte-scan fallbacks for short subjects and long class source. The
new `bclass_min_expand()` path also revalidates its descriptor after recursive
`match()` calls can compile other classes and evict its cache slot, fixing a
latent stale-map read in the phase-51 baseline. On targeted class microbenchmarks
it moves single-test `gsub [%a]` **-40.66%**, `%a` -28.60%, `%A` -77.37% and
anchored `%D` -82.81%, bracket `+` runs -31.79%, `%W` runs -45.03%, and
`%f[%a]` start scans -50.71%, while the fixed/min-expand and short-subject rows
stay within about +-2%. The full 103-row suite is neutral (-0.047% geometric
mean, -0.029% totals, 49/103 rows faster, 96/103 within ±1%), with
`pattern/gsub` -5.1% and `pattern/gmatch` -4.6% and identical checksums. A new
590-assertion regression test (589 under `-joff`) covers every class form,
fallback, cache eviction, malformed pattern and the min-expand eviction case;
it passes here and on pristine upstream `b82d612`, and fails on the phase-61
baseline at that eviction assertion.

Phase 63 adds a dense-array fast path to `lj_buf_puttab()` for
`table.concat`: the loop keeps the write cursor and buffer end in locals,
walks contiguous `arrayslot()` entries directly with `lj_tab_getint()`
fallback at the array/hash boundary or sparse indices, reserves the exact
per-element maximum before writing, hoists the separator and copies one-byte
separators directly, and only calls `lj_buf_more()` on overflow. Against the
pre-change HEAD build, three interleaved `RUNS=5` full-suite rounds move
`table/concat_sepnum` **-35.18%** (18.205 -> 11.800 ms), `table/concat_bounds`
**-34.28%** (18.534 -> 12.181 ms), `table/concat_num` **-27.20%** (16.648 ->
12.120 ms) and `string/concat` **-14.73%** (22.389 -> 19.092 ms). The total
of the 103 medians falls 2392.950 -> 2371.680 ms and the geometric mean is
**-1.288%** (44/103 rows faster); excluding the four concat rows the other
99 benchmarks are neutral (-0.005%). All 103 checksums agree, directed `-jv`
runs of `table.lua`/`string.lua` record the same 32/8 traces and 0 aborts,
and normalized `-jdump=i` output is identical. A new 38-assertion regression
test covers dense/sparse ranges, holes, separators, growth, G14 numbers,
retained buffers and JIT consistency.

Phase 64 (prefetched GC sweep linked lists) software-pipelines the next
`GCobj` in `gc_sweep()` and `gc_sweepstr()` with `__builtin_prefetch(next, 0, 1)`
at the end of each loop body, overlapping the current node's checks, free or
recycle work with the fetch of the next node. On the nine-workload focused GC
set (nine interleaved fresh-process pairs per workload) it is **-5.67%
geometric mean (8/9 faster)**, including -7.59% on small live/dead tables,
-8.37% on mixed string/table churn, -8.09% on interned-string churn, -7.28% on
weak-value collects and -5.96% on a garbage sweep. The full 103-row suite is
neutral (-0.068% geometric mean, -0.134% totals, 53/103 rows faster, 93/103
within ±1%), since the benchmark suite is JIT-dominated. A companion
child-object prefetch in `gc_traverse_tab()` was tried and rejected because it
regressed isolated large-hash, large-array and weak-table runs. A new
63-assertion regression test covers full and incremental sweeps, weak values,
dropped coroutine upvalues, finalizers, memory bounds and JIT parity.

Phase 65 (pattern call-setup caching plus gsub replacement setup hoist). The
pattern prefix cache was already hash-indexed by pattern `GCstr` with the
resolved `PClassSlot` and install tag seeding `MatchState.pc_memo`; this
increment resolves the invariant string/number `gsub` replacement once per call
in `lj_cf_string_gsub()` instead of calling `lua_type()`/`lua_tolstring()` per
match. Against pre-change HEAD (`4fcb462`) the targeted five-round `pattern.lua`
A/B moves `pattern/gsub` **-8.83% median** (13.168 -> 12.005 ms, paired median
-8.98%, range -9.24% .. -6.51%) while `pattern/gmatch` +0.67% and
`pattern/match` +2.05% are layout drift; the full 103-row suite is -0.114%
geomean / -0.138% totals (48/103 rows faster, 93/103 within ±1%). All
checksums and the 14 pattern traces/0 aborts match, `-jdump=i` is identical
after masking addresses, and `test_pattern_gsub_setup.lua` adds 46 assertions
(73 regression files at phase 65; 74 after phase 66). In the phase-65 upstream
refresh the gsub row reads 12.061 vs 21.710 ms (-44.4%).

Phase 66 (direct-mapped intern hit cache). The hash-keyed cache landed in the
unlogged checkpoint `52b3e0f` stored `(hash, len, GCstr*)` slots and still
called `hash_sparse()` before every cache lookup; this iteration replaces it
with a 4096-slot pointer-only cache indexed by a cheap content signature
(`len ^ lo ^ rol(hi, 16)` from the first/last four bytes), so a hit validates
length and payload and returns before hashing or walking the intern table.
On a miss the same `lo`/`hi` words feed `hash_short_words()` /
`hash_sparse_words()` with identical hash output; resizes/rehashes clear the
table and `lj_str_recycle()` recomputes the signature to clear only a matching
cached pointer. Against pre-change HEAD (`6e4ed95`) 11 interleaved full-suite
rounds move the geometric mean **-1.506%** and totals 1860.773 -> 1831.045 ms
(-1.598%), with 65/103 rows faster and 80/103 within ±1%; `buffer/get`
**-21.74%** (22.645 -> 17.722 ms), `buffer/set` -14.26%, `strfast/sub` -13.27%,
`strfast/char` -11.10%, `ffi/string` -9.97%, `strops/upper` -9.06%,
`fmt/char` -8.81%, `strops/reverse` -7.93%, `table/hash_sum` -6.66%,
`string/concat` -5.81% and `fmt/str` -3.02%; unrelated `pattern/match` +5.14%
(5.486 -> 5.768 ms) is layout drift. Rejected variants: populating on fresh
allocation (+1.40% geomean), keyed signature slots / 4-way slots (slower), a
2048-slot pointer cache (more collisions), an 8192-slot cache (64 KB; +6.57%
`fmt/char`, +2.35% `conv/tostring_kinds`), and keeping entries across
resize/rehash (+0.30% geomean on a 50-row A/B). All 103 checksums and all 24
per-file `-jv` trace/abort counts match, normalized `-jdump=i` is identical
(308 lines after masking addresses and randomized hash slots), and
`test_strhit_sig.lua` adds 532 assertions (74 regression files total);
`./check.sh` exits 0. In the phase-66 upstream refresh the intern-sensitive
rows read `buffer/get` 17.743 vs 26.505 ms (-33.1%), `buffer/set` -29.9%,
`strfast/sub` -27.5%, `ffi/string` -28.2%, `string/concat` -23.1% and
`table/hash_sum` -4.3%.

Phase 67 (upvalue-capturing `BC_FNEW` recording and direct local-upvalue
resolution). The runtime helper and UCLO sync/close path landed in checkpoint
commits `4fcb462`/`6e4ed95`; this increment resolves accesses to local
upvalues of a freshly recorded FNEW closure directly to the creating frame's
SSA slot instead of emitting a `UREFO` open-upvalue guard, so a non-escaping
callback loses its allocation entirely. A recorded `BC_UCLO` invalidates
cached closures whose local upvalues it closes, preserving post-UCLO slot
reuse and closures returned from inlined helpers; the new post-UCLO regression
case catches that bug (`got -1`) on the pre-invalidation fast path. Against
clean HEAD (`3e8203b`) the non-escaping local-capture probe (20M iterations)
moves 855.413 -> 68.118 ms (**-92.04%**, paired median -92.04%, faster 10/10)
and captured-local read 444.441 -> 17.318 ms (**-96.10%**, paired median
-96.14%, faster 10/10); escaping callbacks are -1.24%/-1.53% (allocation and
`closeuv` dominate). The five-round full-suite A/B is +0.056% geometric mean /
+0.029% totals (neutral, 92/103 within ±1%, all checksums identical), and the
two existing closure rows are flat because they do not create closures in a
hot loop. `-jdump=i` shows two `CALLA lj_func_newL_jit` and two `UREFO`/guard
chains disappear from the localcapture trace (36 -> 27 normalized lines), and
a fresh `-jv` closure probe has 4 traces and 0 aborts with no `NYI: bytecode
FNEW` or `UCLO` messages. In the phase-67 upstream refresh the closure probe
is not a suite row, so the headline stays 0.7495 (-25.05%); the suite rows
move only with layout noise.

The 2026-12-16 post-phase-67 discovery refresh re-ran the whole upstream
comparison at the phase-67 tree with five interleaved `RUNS=5` reports per
build; its 0.7351 (-26.49%) result differed from the phase-67 refresh's 0.7495
(-25.05%) only by refresh-to-refresh host/layout drift. Phase 68 (reusing the
table setter's already-probed main hash node instead of hashing a missing key
a second time in `lj_tab_newkey`) shows **-1.76%** on a string-keyed
insertion macro (paired median -1.735%, faster 8/9, checksum identical) and
is neutral on the full suite (-0.102% median-of-three geometric mean, 89/103
rows within ±1%, 100/103 within ±2%, all checksums identical; the suite has no
isolated new-key setter loop). Phases 51-71 move bracket-class work,
the `iter/next` locality row, closure recording, `table.sort`, string intern
and its content-signature hit cache, fixed-width/hex integer formatting,
reverse decimal digit-group writers, the string sweep, cached pattern prefixes,
buffer COW/self-set handling, `#t`-driven insert/remove, the compiled
pattern-class tests, dense-array `table.concat`, GC sweep and next-group
chain-head prefetch, `gsub`
replacement setup and table insertion in realistic code; the macro workload
measured
**-7.47%** paired median at phase 53, phase 54's internalized sort is measured
separately above, phase 56's format row is -4.93%, phase 57's churn target is
-4.07%, phase 61's GC churn and live-key sweep targets are -8.36% and -10.46%,
phase 58's gmatch target is -3.45%, phase 59's buffer/set target is -12.11%,
phase 60's insert/remove target is -76.60%, phase 62's pattern-class rows are
-5.1% on gsub and -4.6% on gmatch, phase 63's concat rows are -69.0%
(`table/concat_bounds`), -75.4% (`table/concat_num`) and -68.9%
(`table/concat_sepnum`) (-37.8% on `string/concat`) in the latest full-suite
comparison, phase 64's GC sweep target is -5.96% on the focused garbage
sweep, phase 65's gsub target is -8.83%, phase 66's intern cache target is
-21.74% on `buffer/get` and -1.506% across the suite, phase 67's direct
local-upvalue resolution is -92.04% on the non-escaping local-capture probe
and neutral on the suite, phase 68's table-insertion node reuse is -1.76%
on the string-key macro and neutral on the suite, phase 70's GC sweep
target is -12.82% on the focused live-intern sweep and -0.95% on the macro
workload (neutral on the suite), phase 71's primary-only intern chain
walk is -0.91% on the macro workload (paired -0.78%, neutral on the
suite), and phase 72's allocator free path is -8.30% on isolated small C
frees, -22.00% on forward C merges and -18.06% on sole same-treebin large
forward merges while remaining neutral on the suite, phase 73's split intern
leaf moves `strfast/sub` -7.59% on targeted pairs (-7.8% full-suite median),
`buffer/get` -6.3% and `buffer/set` -5.3% while the suite stays neutral, and
phase 74's cached pattern-special check moves the JSON macro -3.78% paired
median, phase 75's lean fixed-string `find` leaf moves the interpreter-only
fixed probe -9.05% and the JSON token macro -8.85% while the suite adds
-0.185%, and phase 76's literal-run matcher/gsub work moves the long literal
`gsub` probe -67.14% and the long capture/`%0` probe -9.31% while the suite is
neutral (-0.103% median-of-five), and phase 77's allocator leaf cleanup moves
the allocator-heavy tables macro -0.878% median (paired -0.881%, 19/20) and
-1.517% cumulative vs the pre-WIP build while the suite is neutral (-0.160%
median-of-five, -0.196% totals), so phases 46-77 show up in realistic code as
well as in the microbenchmarks.

Phase 69 (digit-group reverse decimal writers in `lj_strfmt_putfxint`) shows
**-10.76%** on a 64-bit `%020u`/`%d` cdata row (14/15 pairs faster), -2.75% on
32-bit 7-8 digit `%010u`, -2.66% on 32-bit 9-10 digit `%010u` and -0.55% on a
mixed six-`putfxint` row, while the `%06d:%s:%.2f:%x` macro row and the
103-row full-suite A/B are neutral (median-of-three -0.058% geometric mean,
97/103 within ±1%, all checksums identical). The phase-69 upstream refresh
read 0.7483 (-25.17%) versus the phase-68 refresh's 0.7343 (-26.57%), a
refresh-to-refresh host/layout drift; `fmt/int` remains -36.4% versus upstream
and `buffer/putf` -14.5% in the phase-70 refresh.

Phase 70 (prefetched next-group string-sweep chain heads and unchanged-head
store skip) prefetches the first node of each four-chain group in the
`GCSsweepstring` batch before sweeping it, with a high-locality hint for the
next group's heads, and only writes a chain head back when a node died. It
moves the focused live-intern sweep **-12.82%** (0.5778 -> 0.5037 s, paired
median -12.30%, 12/12 pairs faster) and the mixed macro workload -0.95%
(paired -1.17%, 7/10), while the 103-row suite is neutral (median-of-three
+0.019% geometric mean, 96/103 within ±1%, all checksums identical). The
phase-70 upstream refresh reads 0.7501 (-24.99%), essentially unchanged from
0.7483; `fmt/int` is -36.4%, `buffer/putf` -14.5%, `ffi/memcpy` +1.6%,
`iter/next` +1.2% and the largest regression `buffer/encbuf` +9.9%.

Phase 71 (primary-only string intern chain walk gated on `g->str.second`)
checks the global secondary-hash flag before loading a chain head's low-bit
marker and uses a separate primary-only walk while the table has no secondary
chains, so the common lookup never branches on the loaded bucket pointer's
marker and records a primary hit in the intern cache unconditionally. It
moves the mixed macro workload **-0.91%** (paired median -0.78%, mean -1.22%,
16/24 pairs faster; an earlier 12-pair run read -2.02%) while the 103-row
suite is neutral (median-of-three +0.139% geometric mean, +0.162% totals,
86/103 within ±1%, all checksums identical). The phase-71 upstream refresh
reads 0.7499 (-25.01%), essentially unchanged from 0.7501; `fmt/int` is
-36.0%, `buffer/putf` -13.5%, `ffi/memcpy` +1.6%, `iter/next` +1.4% and the
largest regression `buffer/encbuf` +5.1%.

Phase 72 (allocator free small-chunk fast path with split consolidation
helpers) makes `lj_alloc_free()` check the both-neighbours-in-use case first
and send small chunks straight to `insert_small_chunk()`, moves backward,
direct-mmap, forward and top/dv/trim handling into cold helpers, and replaces a
sole large treebin node in place when a forward merge keeps the same tree index.
On pure C allocator benchmarks it moves isolated small frees **-8.30%**
(11/11 pairs), ordinary forward merges **-22.00%** (11/11), mixed alloc/free
-2.60% (11/11), eight-size forward merging -10.81% (11/11), and sole same-bin
large forward merges **-18.06%** (11/11); backward merges are -1.19% (8/11)
and one forward-ordinary variant is +1.57% (5/11; a 21-pair repeat is +0.86%,
7/21), reported rather than dropped. On the mixed macro workload the median
is -1.64% over 16 equal-path pairs (paired mean -0.93%, 11/16) and -0.88%
under an exact-`.text`-size layout control (mean -0.38%, 9/16), with high
pair-to-pair variance. The 103-row suite is neutral (+0.049% median-of-three
geometric mean, -0.064% totals, 88/103 within ±1%, all checksums and per-file
trace counts identical), and the focused 60-assertion regression test passes
on both baseline and candidate.

Phase 73 (split `lj_str_new()` intern miss path into a cold noinline helper)
moves the sparse hash, intern-chain walk, rehash and allocation out of
`lj_str_new()` into `LJ_NOINLINE lj_str_new_miss()`. The leaf loads the
prefix/tail words, computes the cache slot and probes the direct-mapped hit
cache, then passes `(lo, hi, hs)` to the helper so a miss reuses them; longer
(`> 32` byte) comparisons use a call-free inline 8-byte loop so the hit path
has no libc call and only a tail jump leaves the leaf. This reduces the leaf
prologue from six saved registers and 0x28 stack bytes to two saves and
8 stack bytes while leaving hashes, chain placement, `STR_CACHED` and the
arena bit unchanged. Against clean HEAD (`29da702`) nine-pair targeted runs
move `strfast/sub` **-7.59%** (9/9 faster), `strfast/char` -0.82% (9/9),
`pattern/gmatch` -0.82% (9/9), `string/format` -0.40% (5/9), while
`pattern/match` +1.25% (paired +3.10%) and `string/concat` +0.50% are noisy;
a 25-pair macro repeat reads JSON +1.34%, text -0.27% and tables +0.58%
(an earlier 15-pair run read -1.35%/-0.06%/-0.92%, so the macro is neutral),
and pure intern probes read +0.23% hit / +1.88% miss. Three interleaved
`RUNS=5` full-suite rounds are neutral (+0.052%, +0.012%, +0.009% per-round
geomean; median-of-three per-row +0.155%, totals +0.052%, 85/103 within ±1%,
96/103 within ±2%) with the string-cache rows lower in all three rounds:
`strfast/sub` -7.8%, `buffer/get` -6.3%, `buffer/set` -5.3%, `fmt/str`
-2.0%, `fmt/char` -1.4%, `pattern/gmatch` -1.2%, `strfast/char` -1.1% and
`coroutine/resume` -1.0%; the largest positive medians are layout-sensitive
`pattern/match` +4.6%, `algorithms/sieve` +4.1%, `table/concat_sepnum` +2.3%,
`table/concat_num` +1.9%, `fmt/int` +1.7%, `table/concat_bounds` +1.6% and
`strops/reverse` +1.5%. All checksums and per-file `-jv` trace counts match
(304 traces/0 aborts per suite report), normalized `-jdump=i` is identical
over 507 lines, and the new 2094-assertion regression test brings the suite
to 81 files with `./check.sh` exiting 0. The phase-73 upstream refresh reads
0.7497 (-25.03%) versus the post-phase-72 discovery refresh's 0.7488
(-25.12%), within refresh drift, with `strfast/sub` -33.5%, `buffer/get`
-37.5%, `buffer/set` -34.0% and `fmt/int` -35.3% versus upstream.

Phase 74 (cached `lj_str_haspattern()` in two spare `GCstr.hashalg` bits and a
byte lookup table) adds `STR_PATTERN_KNOWN`/`STR_PATTERN_YES` bits 2-3 beside
the dense-hash bit 0, `STR_CACHED` bit 1 and `STR_ARENA` bit 7. The header
wrapper returns the cached answer immediately after the first call per
interned string, and the cold scan uses a 256-byte table instead of
`lj_char_ispunct()` plus `strchr()`. Fresh/reused blocks clear the bits through
the existing allocation assignment, while rehash and pool recycling preserve
them. Against clean HEAD (`46065fa`) 21 interleaved pairs of the 1200-round
JSON encode/decode macro move **-3.78% paired median** (17/21 faster, totals
66.97 -> 63.01 ms) while text is -0.20% paired median and tables -0.05%; a
`jit.off` fixed/pattern `find` probe moves -3.84% paired median (9/9). Three
interleaved `RUNS=5` full-suite rounds are neutral (-0.130%, -0.021%, -0.031%
per-round geomean; median-of-three per-row -0.022%, totals -0.038%, 97/103
within ±1%, 101/103 within ±2%). All checksums and per-file `-jv` trace
counts match (304 traces/0 aborts per suite report), normalized `-jdump=i` is
identical over 537 lines, and the new 1953-assertion regression test brings
the suite to 82 files with `./check.sh` exiting 0. The phase-74 upstream
refresh reads 0.7501 (-24.99%) versus the phase-73 refresh's 0.7497 (-25.03%),
within refresh drift.

Phase 75 (lean fixed-string `string.find()` leaf and inline argument fast paths)
adds `LJ_NOINLINE str_find_fixed()` with three saved registers and no stack
frame, inline string/string/index fast paths in `str_find_aux()` shared by
pattern searches and `string.match()`, and a zero-prologue `string.find()`
tail dispatcher that routes explicit plain searches and cached non-pattern
literals to the leaf. Against clean HEAD (`cc75b69`) 11 interleaved pairs move
the interpreter-only fixed `find` probe **-9.05% paired median** (8.901 ->
8.127 ms, 11/11), the `jit.off` pattern probe -2.82% (11/11), the JIT-on
pattern probe **-6.55%** (10/11), the `string.match` probe -5.06% (11/11), the
JSON-like token scan macro **-8.85%** paired median (11/11) and its
`jit.off` form -5.75% (8/11); the JIT-on fixed probe is neutral (-0.08%)
because traces call `lj_str_find()` directly. Three interleaved `RUNS=5`
full-suite rounds are **-0.193%, -0.347% and -0.152%** per-round geometric
mean (median-of-three -0.185% geomean / -0.142% totals, 97/103 within ±1%,
98/103 within ±2%; `pattern/match` -4.54%, `string/find` -0.29%), with all
checksums and per-file `-jv` trace counts identical (304 traces, 0 aborts).
Normalized `-jdump=i` is identical over 62 lines, a 20,924-case differential
fuzz matches baseline digest `3799725112`, and the new 80-assertion regression
test brings the suite to 84 files with `./check.sh` exiting 0. The phase-75
upstream refresh reads 0.7486 (-25.14%) versus the phase-74 refresh's 0.7501
(-24.99%), within refresh drift.

Phase 76 (literal-run matcher loop and long-run `gsub()` fast path) records the
`match()` literal-run consumer already present from WIP `cc75b69` and adds a
cold long-literal `gsub()` leaf with `pattern_lit_run()`/`pattern_lit_match()`
(`memcmp()` run check), a wrapper threshold of 128-byte sources and runs over
eight bytes longer than one-eighth of the source, and frozen `match.part.0` /
`string_gsub_core` hot bodies. Against clean HEAD (`f9bce83`) 11 interleaved
pairs move the long literal `gsub` probe **-67.14%** (9.496 -> 3.120 ms,
11/11, paired median -67.25%) and the long capture/`%0` probe **-9.31%**
(7.197 -> 6.527 ms, 11/11), while short literal `gsub` controls span +0.88%
to -2.25% and short `gmatch` is neutral (5.580 -> 5.607 ms, paired median
-0.41%). Five interleaved `RUNS=5` full-suite rounds read +3.615%, -0.314%,
+0.134%, -0.131% and -0.160% per-round geomean (median-of-five **-0.103%**
geomean / -0.042% totals, 93/103 within ±1%, 98/103 within ±2%; the suite's
patterns have no leading literal runs longer than eight bytes in long
sources), with all 103 checksums and per-file `-jv` trace counts identical
(304 traces, 0 aborts in all 10 reports). A new 54,650-case long-source
differential fuzz is byte-identical (2,381,650 bytes of output), normalized
`-jdump=i` is identical over 36 lines, and the new 46-assertion regression
test brings the suite to 86 files with `./check.sh` exiting 0. The phase-76
upstream refresh reads 0.7444 (-25.56%) versus the phase-75 refresh's 0.7486
(-25.14%), within refresh drift.

Phase 77 (allocator smallbin/dv split and lean large-treebin merge checks)
completes the WIP allocator from `f9bce83` by shrinking
`free_forward_large()`, moving the non-in-place leaf detach/reinsert fallback
into an out-of-line `free_forward_leaf()` helper and dropping redundant tree
root checks using the unique-leaf/duplicate-list invariants. Against clean
HEAD (`de3c04e`) 20 interleaved pairs move the tables macro **-0.878% median**
(paired -0.881%, 19/20) and 20 pairs against the pre-WIP phase-76 allocator
read **-1.517% median** (paired -1.531%, 17/20; allocator cumulative). Five
interleaved `RUNS=5` full-suite rounds read candidate/base time changes
+0.045%, -0.372%, -0.234%, +0.081% and -0.062%, with median-of-five **-0.160%**
geomean and **-0.196%** totals (97/103 within ±1%, 100/103 within ±2%, all
checksums and per-file `-jv` diagnostics identical: 304 traces, 0 aborts),
and three cumulative rounds vs the pre-WIP build are neutral (+0.010%
median-of-three geomean, -0.015% totals). Both allocator regression tests pass,
including under AddressSanitizer, normalized `-jdump=i` is identical over 124
lines, and `./check.sh` exits 0. The phase-77 upstream refresh reads 0.7385
(-26.15%) versus the phase-76 refresh's 0.7444 (-25.56%), within host/layout
drift; the post-phase-77 discovery refresh re-ran the same `src/` and read
0.7423 (-25.77%), and the phase-78 refresh reads 0.7449 (-25.51%) with the
capture-tracking change in `src/`; the phase-79 refresh reads 0.7458 (-25.42%)
with the `match()` overhead change.

Phase 78 (O(1) pattern capture tracking) replaces `capture_to_close()`'s
level-down scan with a `pending` index plus `prevcap[32]` chain, restores the
enclosing unfinished capture on close/backtrack, keeps unmatched `)` on
`LJ_ERR_STRPATC`, and moves rare position captures `()` out of line. Against
clean HEAD (`962bb24`) three interleaved `RUNS=5` full-suite rounds read
candidate/base totals -0.039%, +0.078% and -0.126% (median-of-three per-row
**-0.053%** geomean, -0.001% totals; 97/103 within ±1%, 99/103 within ±2%, all
checksums and 24 per-file `-jv` tables identical: 304 traces, 0 aborts).
The changed rows are `pattern/gmatch` **-4.71%**, `pattern/gsub` **-3.55%**
and `pattern/match` +0.55% in the suite, and **-4.37%**, **-2.54%** and
+1.17% over three `RUNS=13` targeted `pattern.lua` report pairs; the nested
capture macro is -0.69% (423.595 -> 420.682 ms, five pairs) while the
sequential 11-capture log macro is 1.27% slower (430.854 -> 436.332 ms, six
pairs) because its old top-slot scan was already one probe. The new
33-assertion `test_capture_tracking.lua` covers nested/backtracking captures,
position captures, gmatch/gsub reuse and malformed-pattern errors, normalized
`-jdump=i` is identical over 42 trace/IR lines, and `./check.sh` exits 0 with
87 regression files.

Phase 79 (leaner `match()` tails, literal pre-dispatch and class-item dispatch)
fast-finishes `end_capture()` at end-of-pattern and before a final `$` (while
keeping the recursive call at the `LJ_MAX_XLEVEL` boundary), consumes a run
of unquantified literal items before the item switch, and defers the compiled
class subject test to the quantifier cases that need it. Against clean HEAD
(`462f983`) three interleaved `RUNS=5` full-suite rounds read candidate/base
totals +0.210%, -1.404% and -0.458% (median-of-three per-row **-0.474%**
geomean, -0.425% totals; 66/103 within ±1%, 97/103 within ±2%, 66/103 rows
faster, all checksums and 24 per-file `-jv` tables identical: 304 traces,
0 aborts). The changed rows are `pattern/gmatch` **-1.81%** (7.292 -> 7.160
ms), `pattern/gsub` **-3.21%** (6.328 -> 6.125 ms) and `pattern/match`
**-1.62%** (5.119 -> 5.036 ms); seven interleaved `RUNS=15` targeted
`pattern.lua` pairs read **-2.20%** / **-4.05%** / **-2.32%** median delta
(paired medians -2.54% / -3.10% / -1.47%; faster 7/7, 7/7, 6/7). The new
45-assertion `test_pattern_match_tail.lua` covers capture tails, final `$`
backtracking, literal/quantifier boundaries and the depth limit; an 80,222-case
differential fuzz produces byte-identical 1,495,830-byte output on baseline
and candidate, normalized `-jdump=i` is identical over 143 trace/IR lines, and
`./check.sh` exits 0 with 88 regression files.

Phase 80 (word-wise `string.lower`/`string.upper`/`string.reverse`
transforms with 4-byte stores matching `lj_str_new()`'s first/last-word
loads) converts 4-byte payload chunks with SSE2 range masks and mirrors
4-byte chunks for reverse, with an overlapping 4-byte tail store; shorter
strings keep the scalar byte loop. Against clean HEAD (`fdaa568`, phase-79
`src/`) three interleaved `RUNS=5` full-suite rounds read candidate/base
geomean -1.885%, -2.071% and -2.118% (median-of-three per-row **-1.991%**
geomean, -1.634% totals; median abs delta 0.065%, 91/103 within ±1%, 97/103
within ±2%, all checksums and 24 per-file `-jv` tables identical: 304 traces,
0 aborts). The changed rows are `strops/lower` **-49.81%** (20.390 -> 10.210
ms over five targeted pairs, paired median -49.92%), `strops/reverse`
**-50.30%** (19.281 -> 9.582 ms, paired -50.28%) and `strops/upper`
**-50.18%** (20.407 -> 10.166 ms, paired -50.12%); an earlier 8-byte reverse
store variant read only -5.5% because it straddled the intern reader's
4-byte loads. The new 422-assertion `test_strtransform_words.lua` covers
lengths 0..100 around the word boundary, all 256 bytes, embedded NULs and
JIT/interpreter parity; normalized `-jdump=i` is identical over 117 lines
(the probe prints 119650 on both), and `./check.sh` exits 0 with 90
regression files.

Phase 81 (specialized intern hit/miss paths and direct GC rescue check)
raises the direct-mapped hit cache to 13 bits (`LJ_STRHIT_BITS`, 8192 pointer
slots), packs per-size-class short-string `pool`/`bump`/`end` pointers into
`StrClass`, writes the four adjacent `GCstr` header bytes in one 32-bit store,
keeps the <=32-byte allocation fast path in a leaf with cold
`lj_str_alloc_slow()`/`lj_str_resize_ret()` helpers, and splits miss lookup
into 1..8-byte (`lj_str_new_miss8()`), 9..32-byte (`lj_str_new_miss32()`),
long (`lj_str_new_long()`/`lj_str_new_miss_long()`) and secondary-hash
(`lj_str_new_miss_second()`) cold helpers with a packed 64-bit `hash`+`len`
chain compare. Hits refresh the direct-mapped cache via `str_hit_store()`;
`str_resurrect()` checks `isdead()` directly instead of gating on
`g->gc.state == GCSsweepstring`, recovering ~7% on `strfast/char` versus the
inherited precheck. Against clean HEAD (`bd61a77`) five interleaved `RUNS=5`
pairs on seven string/intern-heavy files read -0.084% geomean with
`strfast/char` **-6.84%** (23.755 -> 22.131 ms, paired median -7.12%, 5/5).
Against phase-80 (`189c4a3`) three interleaved full-suite `RUNS=5` rounds read
candidate/base geomeans -0.764%, -0.012% and -0.365% (median-of-three
per-row **-0.206%** geomean, -0.201% totals; median abs delta 0.684%, 66/103
within ±1%, 84/103 within ±2%); the largest moves are `buffer/set` -12.66%,
`string/concat` -10.46%, `buffer/get` -9.48%, `table/hash_sum` -7.35%,
`pattern/match` -6.14% and `pattern/gmatch` -5.60%. Cache sizing over a
25-benchmark subset kept 13 bits (14.250 ms geomean) ahead of 12/11/10 bits
(14.357/14.361/14.411 ms). The new 2,556-assertion
`test_strintern_gc_hit.lua` covers GC rescue across short/medium/long hits;
deterministic `-jv` (13 traces, 0 aborts) and normalized `-jdump=i` are
identical, `./check.sh` exits 0 with 92 regression files, and the upstream
refresh reads 0.7082 (-29.18%) with trace counts identical on all 24 files
(303 traces per report / 1515 per build, 0 aborts).

Phase 82 (inline small-table hash nodes and lean lifecycle free/dup) extends
`GCtab.colo` in `src/lj_tab.c` so small tables carry up to 16 array slots and
2/4/8 inline hash nodes in one allocation, with bit 7 marking a separated
array and the array left directly after `GCtab` for the JIT `TNEW`
array-base fusion. `newtab_small()` creates the combined block while
`newtab_regular()` keeps the separate path for large arrays/hashes;
`lj_tab_new()`/`lj_tab_new1()`/`lj_tab_dup()` dispatch directly without the
removed `newtab()` wrapper. `lj_tab_dup()` copies template nodes in one
pointer-increment pass while restoring nil markers and resetting `t->nomm`;
`lj_tab_free()` has a lean no-inline-hash path with `tab_free_inline()` for
grown/separated parts, and `lj_tab_resize()` frees only old external hash
nodes. Tested variants that were slower or mixed were rejected: v2 local
copies regressed small hash shapes, v3 memcpy-plus-fixup was slower
(`tablesexact` 24.51 vs 23.50 ms, `hashshape4` 32.10 vs 29.90,
`hashshape8` 48.48 vs 43.85), v5 unrolled switch regressed `tables`, and
v6/v7 unrolled/memcpy variants were neutral/mixed. Against clean HEAD
(`5891110`) seven interleaved equal-path runs read `tables` -6.5%
(171.10 -> 159.93 ms), `tablesexact` -14.4% (27.73 -> 23.75 ms), `tabchurn`
-6.2%, `tnew4` -27.2% (35.74 -> 26.01 ms), `hashshape1/2/4/8`
-25.5%/-26.0%/-24.6%/-10.2%, `hs16` -5.5% and `tnew16` +0.2%. Three
interleaved full-suite `RUNS=5` rounds read geomeans +0.190%, +0.330% and
+0.248% (median-of-three **+0.208%** geomean, +0.072% totals; median abs
delta 0.085%, 91/103 within ±1%, 100/103 within ±2%; neutral within noise);
all 103 checksums match and neither build records an abort. Per-file `-jv`
counts match for 23/24 files; `strfast.lua` reads 13 baseline vs 14 candidate
traces in all three full-suite reports (its `rep_sep` root-trace assignment
is layout-sensitive, and a direct relative-path run flips to 14 vs 13). The
new 897-assertion `test_table_lifecycle.lua` covers shape/growth/clear,
literal TDUP nil markers and metamethod keys, JIT parity, weak metatable
teardown and bounded churn; `test_intmod_fold.lua` keeps generated closures
alive until its IR scan to remove a GC-timing flake. Deterministic probes
print identical outputs (`acc=85938597`; `32700`/`42342`), normalized `-jv`
is identical (24 traces, 0 aborts), normalized `-jdump=i` is identical over
143 lines (2 traces, 0 aborts), and `./check.sh` exits 0 with 93 regression
files (the external corpus stays 504/508 with 4 known failures). GC memory in
the churn probe stays bounded at a constant +0.375 KB live footprint from
retained inline capacity. The phase-82 upstream refresh reads 0.7291
(-27.09%) with trace counts identical on all 24 files (303 traces per report
/ 1515 per build, 0 aborts).

Phase 83 (lean GC sweep and strong-table mark traversal) keeps the gray-list
head in a local `GCRef` during the strong-table array/hash pointer loops,
flushing and reloading it only around slow object marks, marks hash values
before keys, and issues `GC_PREFETCH_HOT` for the next object/string node
immediately after loading its link in `gc_sweep()`/`gc_sweepstr()`. Against
clean phase-82 HEAD (`3a56b11`) the eight-workload GC macro set reads
**-3.869% paired-median geometric mean** (every workload faster, from
`strings` -0.59% to `json` -5.74%: `tables` -4.72%, `alloc` -2.59%,
`mark_arr` -4.81%, `mark_hash` -4.15%, `sweep` -4.42%, `weak` -3.85%). Five
interleaved full-suite `RUNS=5` reports per build are neutral within host
noise (-0.074% median-of-five geomean, -0.017% totals, 52/103 within ±1%,
86/103 within ±2%, all checksums and 24 per-file `-jv` tables identical: 303
traces, 0 aborts per report). Deterministic probes match (`acc=2651360` and
`acc=676500`; normalized `-jdump=i` identical over 166 lines; identical
memory probe), the new 416-assertion `test_gc_sweep_mark_lean.lua` covers
slow-marked objects, weak tables, open-upvalue threads and mixed live/dead
sweeps, and `./check.sh` exits 0 with 94 regression files. The phase-83
upstream refresh reads **0.7184 (-28.16%)** with trace counts identical on
all 24 files (303 traces per report / 1515 per build, 0 aborts).

Phase 84 is a discovery turn (no `src/` changes): four deterministic macros
(`json`, `text`, `tables`, `alloc`; identical checksums on both builds) and a
full-suite pass were profiled with `perf record -e cpu-clock` on unstripped
debug builds. The profiles put `match()` at 43.2% of text, `bclass_find_start`
at 10.5% text / 3.9% JSON, `str_find_aux` at 6.7% JSON, `lj_str_new` at 41.2%
tables / 42.6% alloc / 8.1% JSON, and the integer/buffer concat helpers at
about 15% of tables. Five concrete `src/`-only tasks were queued in
`TASKS.md` from those samples (single-class `find`/`gsub` leaf, word-wise
class run scans, smaller `match()` frame, tagged intern hit-cache slots, and
leaner integer/buffer write paths). The refreshed direct upstream comparison
reads **0.7193 (-28.07%)** with all 103 checksums identical and trace counts
identical on all 24 files (303 traces per report / 1515 per build; our build
had 0 aborts in its five reports, base round 1 had one retried `buffer.lua`
finalizer-race abort and the other four base reports had 0).

Phase 85 (word-wise compiled-class scans) replaces the byte-at-a-time class
run/search scans with at-most-four inclusive byte ranges tested in 16-byte
SSE2 chunks on x86/x64 and 8-byte SWAR chunks elsewhere, a 12-byte scalar
prefix/probe on the 256-byte accept table, and an exact scalar tail/fallback
for classes with more than four split ranges. Against clean phase-84 HEAD
(`6be7a34`) the 40-row targeted macro set reads **-45.05% geometric mean**
(38/40 faster; long runs and misses -46%..-86%, e.g. `text_find_d_miss`
-86.75%, `find_w_miss` -86.10%, `long_hex_run` -82.74%, `gsub_a_runs`
-73.31%, `long_a_run` -71.26%; the two slower short probes are
`json_num_scan` +1.98% and `find_w_hit` +0.90%). Three interleaved
full-suite `RUNS=5` rounds per build read **-0.231% median-of-three
geomean / -0.131% totals** (rounds -0.310%, -0.303%, -0.076%; median abs
delta 0.156%, 90/103 within ±1%, 93/103 within ±2%, 47/103 faster), with
`pattern/gmatch` -4.20%, `pattern/gsub` -4.03% and `pattern/match` -2.06%.
All checksums match and neither build records an abort; per-file `-jv`
counts are 303 traces per report on the candidate vs 304 on baseline, the
only difference being `strfast.lua` 13 vs 14. The new 3364-assertion
`test_pattern_class_word_scan.lua` passes on the candidate, clean HEAD and
pristine upstream `b82d612`; deterministic probes print `acc=23906904` and
an identical 2.54 KB churn delta, normalized `-jv` is identical (59 traces,
0 aborts), and normalized `-jdump=i` is identical over 777 lines.
`./check.sh` exits 0 with 96 regression files. The phase-85 upstream refresh
reads **0.7130 (-28.70%)** with trace counts identical on all 24 files (303
traces per report / 1515 per build, 0 aborts).

Earlier revisions of this file said the opposite: that this repository does not contain a faster LuaJIT,
which was correct at the time. `src/` was
byte-identical to upstream and the only deltas were measurement artifacts.
Since then, phases 36-153 changed `src/`; downstream sections keep the old
methodology and its lessons, and the numbers are new.

## The comparison

| Metric | Value |
| --- | ---: |
| Benchmarks compared | 103 |
| Checksums identical | 103/103 |
| Geometric mean (ours / upstream) | 0.548944 (-45.11%) |
| Median absolute delta | 13.197% |
| Within ±1% | 44/103 |
| Within ±2% | 44/103 |
| `-jv` trace counts identical | 19 of 24 files across 7 paired diagnostic passes (`algorithms.lua` 90 traces / 0 aborts every pass on the candidate vs upstream 71/0 every pass; `iter.lua` 14/0 vs upstream 13/0 every pass for the inline array-boundary/value-guard side trace; `cdata.lua` 8/0 vs upstream 6/0 every pass for the two narrowed-modulo side paths; `buffer.lua` 24/0 vs upstream 21/0 every pass for the three phase-149 guarded reserve side paths; `raw.lua` 13/0 every candidate pass vs upstream 13/0 in six passes and 12/0 in one; the other 19 files match their per-file trace counts with 0 aborts every pass on both builds; upstream 303 traces / 0 aborts in six passes and 302 / 0 in one; candidate 328 traces / 0 aborts) |
| `-jv` aborts | candidate: 0 in every pass; upstream: 0 in every pass |

The full 103-row table, the method and the raw reports are in `BENCH_LOG.md`
("Upstream comparison, post-phase-153 7-round refresh
(2026-12-31)"). Pristine
`b82d612` was built with plain `make`; both release binaries were built from
clean archives (the phase-153 candidate) at equal-length 34-byte paths
(`/tmp/opencode/p153/upxx/src/luajit` and
`/tmp/opencode/p153/ours/src/luajit`) with their own `jit/`
directories, and the two binaries were run interleaved under `setarch
x86_64 -R taskset -c 2` over seven rounds
(all 24 files, 103 benchmarks), alternating build order each round, through
`bench/run_bench.sh` with `RUNS=5` and each binary's own `jit/` modules
(`LUA_PATH=<binary-dir>/?.lua;;`).
All seven paired rounds were kept (host timing noise: paired-report
geometric means -45.2707%..-43.9957% and paired totals
-30.3095%..-28.1376%).
Each cell is the median of the kept seven report
medians, and the spread columns in the log are its own max-min as a
percentage of its median, so a row that moves with process layout cannot
masquerade as a win. This refresh was noisier than the post-phase-152
one on both builds, with the widest candidate spreads
`io/write` 86.5%, `math/pow` 86.1%, `strfast/sub` 67.9%,
`math/ldexp` 67.6%, `strfast/rep_sep` 66.2%, `strfast/rep` 60.1%,
`strfast/char` 57.9%, `math/clamp` 49.4%, `unpack/spread` 44.3%,
`strfast/byte_neg` 22.1%, `math/sqrt` 10.3% and `table/insert_remove` 7.9%,
and widest upstream `io/write` 76.6%, `pattern/gmatch` 55.2%,
`strfast/rep` 12.0%, `refl/getmetatable` 9.6%, `algorithms/sieve` 8.8%,
`table/insert_remove` 7.6%, `buffer/codec` 6.3%, `coroutine/resume` 6.2%,
`buffer/reserve` 5.7%, `ffi/string` 5.5%, `strfast/sub` 4.3% and
`fmt/char` 2.7% (median |delta| 13.197%). All 103 checksums
matched in all 14 reports. Totals are
1843.257 vs 2628.448 ms (-29.87%) (compared with 1866.123 vs 2617.046 ms
(-28.69%) in the post-phase-152 7-round refresh, 1602.965 vs 2189.980 ms
(-26.80%) in the post-phase-151 7-round refresh, 1279.095 vs 1830.831 ms
(-30.14%) in the post-phase-150 7-round refresh, 1906.895 vs 2615.956 ms
(-27.11%) in the post-phase-149 7-round refresh, 1927.267 vs 2621.653 ms
(-26.49%) in the post-phase-148 7-round refresh, 1313.379 vs 1856.543 ms
(-29.26%) in the post-phase-146 7-round refresh, 1666.640 vs 2192.092 ms
(-23.97%) in the post-phase-145 7-round refresh, 1670.756 vs 2191.630 ms
(-23.77%) in the post-phase-144 7-round refresh, 1979.926 vs 2631.291 ms
(-24.75%) in the post-phase-143 7-round refresh, 1674.231 vs 2190.031 ms
(-23.55%) in the post-phase-142 7-round refresh, 1358.599 vs 1859.075 ms
(-26.92%) in the post-phase-141 7-round refresh, 1690.944 vs 2190.043 ms in
the post-phase-140 7-round refresh, 1277.775 vs 1658.468 ms in
the post-phase-139 7-round refresh, 1289.966 vs 1674.224 ms in
the post-phase-138 7-round refresh, 1272.924 vs 1655.865 ms in
the post-phase-137 7-round refresh, 2036.008 vs 2614.709 ms in
the post-phase-136 7-round refresh, 2241.799 vs 2822.360 ms in
the post-phase-135 7-round refresh, 1211.819 vs 1544.955 ms in
the post-phase-134 7-round refresh, 1817.543 vs 2413.114 ms in
the post-phase-133 7-round refresh, 1401.662 vs 1852.233 ms in
the post-phase-132 7-round refresh, 1416.180 vs 1861.587 ms in
the post-phase-131 7-round refresh, 1257.431 vs 1604.479 ms in
the post-phase-130 7-round refresh, 2066.978 vs 2623.652 ms in
the post-phase-129 9-report refresh, 2063.402 vs 2614.680 ms in
the post-phase-128 seven-round refresh, 2209.307 vs 2775.521 ms in
the post-phase-127 seven-round refresh, 1754.707 vs 2189.015 ms in
the post-phase-126 seven-round refresh, 1789.794 vs 2371.951 ms in
the post-phase-125 seven-round refresh, 1793.144 vs 2367.986 ms in
the post-phase-124 discovery seven-round refresh, 2094.643 vs 2627.193 ms in
the post-phase-123 seven-round refresh, 2092.906 vs 2622.883 ms in
the post-phase-122 seven-round refresh, 2092.151 vs 2621.988 ms in
the post-phase-121 seven-round refresh, 1217.092 vs 1545.446 ms in
the post-phase-120 seven-round refresh, 1217.844 vs 1545.628 ms in
the post-phase-119 seven-round refresh, 1261.827 vs 1605.569 ms in
the post-phase-119 five-round refresh, 1317.105 vs 1679.142 ms in
the post-phase-118 refresh, 2093.972 vs 2630.132 ms in the post-phase-117
refresh, 2094.768 vs 2628.981 ms in the post-phase-116
refresh, 1254.565 vs 1594.670 ms in the post-phase-115 refresh, 1237.312 vs
1570.197 ms in
the post-phase-114 refresh, 2084.911 vs 2615.876 ms in the phase-114 refresh,
2087.546 vs 2618.434 ms in the phase-113 refresh,
2092.828 vs 2625.893 ms in the
1846.579 vs 2422.562 ms in the phase-109 refresh, 1830.228 vs 2409.667 ms in the phase-108 refresh, 2088.842 vs 2619.902 ms in the phase-107 refresh, 2090.461 vs 2619.478 ms in the phase-106 refresh, 1760.296 vs 2189.693 ms in the phase-105 refresh, 1222.930 vs 1552.967 ms in the phase-104 refresh, 1222.854 vs 1550.559 ms in the phase-103 refresh, 2087.790 vs 2618.424 ms in the phase-102
refresh, 2088.537 vs 2615.569 ms in the phase-101
refresh, 2218.110 vs 2755.051 ms in the phase-100
refresh, 2228.668 vs 2774.224 ms in the post-phase-99 discovery
refresh, 1769 vs 2193 ms in the phase-99
refresh, 1771 vs 2191 ms in the phase-98
refresh, 2094 vs 2618 ms in the phase-97
refresh, 2093 vs 2621 ms in the phase-96
refresh, 1304 vs 1651 ms in the phase-95 refresh, 1324 vs 1677 ms in the
post-phase-94 discovery refresh, 1303 vs 1651
ms in the phase-94 refresh, 1890 vs 2343 ms in the phase-93 refresh, 1906 vs
2362 ms in the phase-92 refresh, 1769 vs 2191 ms in the phase-91 refresh, 1444
vs 1868 ms in the post-phase-89 discovery refresh, 1439 vs 1863 ms in the
phase-89 refresh, 1769 vs 2190 ms in the phase-88 refresh, 1774 vs 2191 ms in
the phase-87 refresh, 1776 vs 2191 ms in the phase-86 refresh, 1445 vs 1871 ms
in the phase-85 refresh, 1357 vs 1711 ms in the phase-84 discovery refresh,
1898 vs 2372 ms in the phase-83 refresh, 1778 vs 2191 ms in the phase-82
refresh, 1836 vs 2396 ms in the phase-81 refresh, 1786 vs 2187 ms in the
phase-80 refresh, 1316 vs 1609 ms in the phase-79 refresh, 2147 vs 2614 ms in
the phase-78 refresh, 1340 vs 1647 ms in the post-phase-77 discovery refresh,
1611 vs 2020 ms in the phase-77 refresh, 1262 vs 1545 ms in the phase-76
refresh, 2270 vs 2741 ms in the phase-75 refresh, 1815 vs 2184 ms in the
phase-74 refresh, 1261 vs 1543 ms at phase 72 and 1814 vs 2187 ms in the
post-phase-72 discovery refresh). The clean-HEAD-to-phase-143 pinned
same-runner A/B is **-0.5362%** per-row median geometric mean / **-0.5275%**
totals (56/103 faster; mean delta -0.4955%, median abs delta 0.0720%, 94/103
within ±1%, 97/103 within ±2%; all 103 checksums matched; `buffer/putf` itself
was -14.95% at 11.385 -> 9.683 ms, 0.82%/0.48% spreads, paired median -14.92%,
5/5 faster, and `string/format` -3.42% at 10.172 -> 9.824 ms, 2.28%/1.69%
spreads, 5/5 faster; excluding those two target rows plus the noisy
conversion rows the other 99 rows read -0.0120% / -0.0340% neutral; candidate
and baseline each 324 traces / 1 known retried abort per report with all 24
per-file `-jv` rows identical in all five rounds), targeting the inlined
plain `%.Nf` fast path and inline `lj_strfmt_wint_core()` writes in
`src/lj_strfmt_num.c` with targeted 15-pair medians **-14.89%** on
`buffer/putf` (11.391 -> 9.695 ms; paired median -14.91%; 15/15 faster;
checksum `3608759000`) and **-2.29%** on `string/format` (10.126 -> 9.894 ms;
paired median -1.59%; 15/15 faster; checksum `3866680`), with neutral
buffer/string controls and noisy conversion rows. The clean-HEAD-to-phase-141 pinned
same-runner A/B is **-0.6157%** per-row median geometric mean / **-0.5506%**
totals (59/103 faster; mean delta -0.5372%, median abs delta 0.0767%, 93/103
within ±1%, 99/103 within ±2%; all 103 checksums matched; excluding the two
target rows, the other 101 rows read -0.1526% geomean / -0.0947% totals,
excluding the layout-sensitive `ffi/copy_big` row too the remaining 100 rows
read +0.0753% / +0.0902% neutral, and excluding the noisy `strfast/sub` row
too the remaining 99 rows read -0.0075% / -0.0194%; `buffer/codec` itself was
-22.25% at 12.924 -> 10.049 ms, 0.42%/2.04% spreads, and `buffer/encbuf`
-20.57% at 16.447 -> 13.064 ms, 1.67%/6.71% spreads; candidate and baseline
each 322 traces / 0 aborts per report with all 24 per-file `-jv` rows
identical in all five rounds), targeting the inline numeric-array serializer
put/get fast paths and pooled small colocated tables with targeted 15-pair
medians **-22.45%** on `buffer/codec` (12.995 -> 10.077 ms; paired median
-22.39%; 15/15 faster; checksum `2565920000`) and **-24.56%** on
`buffer/encbuf` (16.262 -> 12.268 ms; paired median -25.57%; 15/15 faster;
checksum `5002000000`), with neutral `buffer/get` (+0.02%), `buffer/put`
(+0.04%), `buffer/skip` (+0.03%), `buffer/putf` (-0.15%), `buffer/ref`
(+0.15%) and `buffer/reserve` (+0.41%) controls. The clean-HEAD-to-phase-140 pinned
same-runner A/B is **-1.7038%** per-row median geometric mean / **-1.8799%**
totals (53/103 faster; mean delta -1.3152%, median abs delta 0.1087%, 91/103
within ±1%, 99/103 within ±2%; all 103 checksums matched; excluding the target
`iter/next` row, the other 102 rows read -1.0819% geomean / -1.4415% totals;
excluding the target plus the two noisy conversion rows, the remaining 100
rows read -0.0528% / -0.0540% neutral, and excluding
`algorithms/comparator_sort` too the remaining 99 rows read -0.0388% /
-0.0515%; `iter/next` itself was -48.34% at 16.206 -> 8.372 ms, 3.22%/0.61%
spreads; candidate and baseline each 322 traces / 0 aborts per report with all
24 per-file `-jv` rows identical in all five rounds), targeting the inline JIT
array successor for explicit `next(t, k)` in
`src/lj_record.c`/`src/lj_record.h`/`src/lj_ffrecord.c` with targeted 15-pair
medians **-47.18%** on `iter/next` (15.872 -> 8.384 ms; paired median -47.14%;
15/15 faster; checksum `64000800000`) and neutral controls `iter/ipairs`
(+0.01%, checksum `12500012500000`) and `iter/pairs` (+0.03%, checksum
`400002000000`). The clean-HEAD-to-phase-139 pinned
same-runner A/B is **-0.7075%** per-row median geometric mean / **+0.0280%**
totals (56/103 faster; mean delta -0.4778%, median abs delta 0.5507%, 77/103
within ±1%, 94/103 within ±2%; all 103 checksums matched; excluding the three
target rows, the other 100 rows read +0.3265% geomean / +0.4861% totals; and
excluding those targets plus the two noisy conversion rows, the remaining 98
rows read -0.1090% / -0.0820% neutral; `table/concat_bounds` itself was
-29.16% at 6.546 -> 4.637 ms, 1.28%/2.22% spreads, `table/concat_num` -25.50%
at 6.489 -> 4.834 ms, 3.31%/1.55% spreads and `table/concat_sepnum` -34.17% at
6.459 -> 4.252 ms, 2.83%/1.86% spreads; candidate and baseline each 322
traces / 0 aborts per report with all 24 per-file `-jv` rows identical in all
five rounds), targeting the direct `table.concat()` integral/eighth-fraction
G14 numeric writer in `src/lj_buf.c`/`src/lj_strfmt.h` with targeted 15-pair
medians **-28.88%** on `table/concat_bounds` (6.617 -> 4.706 ms; paired median
-29.28%; 15/15 faster; checksum `8710800`), **-26.02%** on `table/concat_num`
(6.673 -> 4.937 ms; paired median -25.95%; 15/15 faster; checksum `8933580`)
and **-33.44%** on `table/concat_sepnum` (6.513 -> 4.335 ms; paired median
-33.58%; 15/15 faster; checksum `8711440`). The clean-HEAD-to-phase-138 pinned
same-runner A/B is **-0.6504%** per-row median geometric mean / **-0.3817%**
totals (53/103 faster; mean delta -0.4979%, median abs delta 0.7495%, 69/103
within ±1%, 99/103 within ±2%; all 103 checksums matched; excluding
`buffer/putf` and `string/format`, the other 101 rows read +0.0478% geomean /
+0.0942% totals, neutral; `buffer/putf` itself was -44.29% at 12.174 ->
6.782 ms, 3.53%/4.54% spreads and `string/format` -12.66% at 8.057 ->
7.037 ms, 3.80%/2.42% spreads; candidate and baseline each 322/0
traces/raw aborts per report with all 24 per-file `-jv` rows identical in
all five rounds), targeting the direct plain `%.Nf` decimal-grid fast path
in `src/lj_strfmt_num.c` with targeted 15-pair medians **-43.11%** on
`buffer/putf` (11.905 -> 6.773 ms; paired median -43.33%, 15/15 faster;
checksum `3608759000`) and **-13.12%** on `string/format` (8.016 -> 6.964 ms;
paired median -13.99%, 15/15 faster; checksum `3866680`). The
clean-HEAD-to-phase-137 pinned
same-runner A/B is **-0.8714%** per-row median geometric mean / **-0.6415%**
totals (59/103 faster; mean delta -0.5990%, median abs delta 0.2855%, 94/103
within ±1%, 101/103 within ±2%; all 103 checksums matched; excluding
`strfast/char`, the other 102 rows read -0.0421% geomean / -0.0084% totals,
neutral; `strfast/char` itself was -57.62% at 14.155 -> 5.999 ms, 2.21%/2.03%
spreads; candidate and baseline each 322/0 traces/raw aborts per report with
all 24 per-file `-jv` rows identical in all five rounds), targeting direct
2..4-argument `string.char()` interning helpers in
`src/lj_strfmt.c`/`src/lj_ffrecord.c` with a targeted 15-pair `strfast/char`
median **-57.57%** (13.672 -> 5.801 ms; paired median -57.61%, 15/15 faster;
checksum `253499944`). The clean-HEAD-to-phase-136 pinned
same-runner A/B is **-0.0229%** per-row median geometric mean / **-0.0419%**
totals (47/103 faster; mean delta -0.0212%, median abs delta 0.0779%, 96/103
within ±1%, 101/103 within ±2%; all 103 checksums matched; excluding
`iter/next`, the other 102 rows read +0.0051% geomean, neutral; `iter/next`
itself was -2.84% at 19.697 -> 19.138 ms, 0.32%/0.35% spreads; candidate
321/2, 323/6, 321/2, 321/2, 323/6 traces/raw aborts per report vs baseline
321/2, 323/6, 321/2, 321/2, 321/2, all known `algorithms.lua` helper
attempts; 24 per-file `-jv` rows identical in rounds 1-4, round 5 differs
only `algorithms.lua` 89/2 vs 91/6), targeting the fused `lj_tab_next_tv()`
explicit `next(t, k)` key lookup/traversal in `src/lj_tab.c`/`src/lj_record.c`
with a targeted 15-pair `iter/next` median **-2.60%** (19.727 -> 19.214 ms;
paired median -2.57%, 14/15 pairs faster; checksum `64000800000`). The
clean-HEAD-to-phase-135 pinned
same-runner A/B is **-1.8902%** per-row median geometric mean / **-0.7602%**
totals (64/103 faster; mean delta -0.8623%, median abs delta 0.0792%, 94/103
within ±1%, 99/103 within ±2%; all 103 checksums matched; both builds 322
traces / 0 aborts per report with all 24 per-file `-jv` rows identical),
targeting constant-base `2 ^ int`/`math.pow(2, int)` lowering to `IR_LDEXP`
in `src/lj_opt_narrow.c`, with a targeted 15-pair `math/pow` median
**-85.41%** (20.856 -> 3.042 ms; paired median -85.41%, 15/15 pairs faster;
checksum `104857500000`). The clean-HEAD-to-phase-134 pinned
same-runner A/B is **-0.3295%** per-row median geometric mean / **-0.149%**
totals (49/103 faster; mean delta -0.3097%, median abs delta 1.2102%, 43/103
within ±1%, 76/103 within ±2%; all 103 checksums matched; candidate and
baseline each 324 traces / 1 known retried abort per report with all 24
per-file `-jv` rows identical), targeting JIT coroutine resume/yield/wrap
continuation trims in `src/vm_x64.dasc`, with targeted 15-pair medians
**-4.49%** (`coroutine/resume`) and **-4.31%** (`coroutine/wrap`; paired
medians -4.75% and -3.95%, 15/15 and 13/15 pairs faster, row-median geomean
-4.40%). The clean-HEAD-to-phase-133 pinned
same-runner A/B is **-0.0189%** per-row median geometric mean / **+0.065%**
totals (48/103 faster; mean delta -0.0090%, median abs delta 0.3926%,
88/103 within ±1%, 96/103 within ±2%; all 103 checksums matched; candidate
322 traces / 0 aborts per report vs baseline 321 / 0, with 22/24 per-file
`-jv` rows identical and layout/GC-phase-sensitive `algorithms.lua` 90 vs 88
and `strfast.lua` 13 vs 14 differing), targeting source-sliced
identifier/keyword lexing and direct hard-keyword classification in
`src/lj_lex.c`, with a targeted parse macro **-20.66%** (15/15 pairs faster,
paired median -20.84%, 948.655 -> 752.673 ms), GC-stopped parse garbage
903.611 -> 716.111 KB, and identical normalized `-jv`/`-jdump=i` output. The
clean-HEAD-to-phase-129 pinned
same-runner A/B is **+0.0130%** per-row median geometric mean / **+0.086%**
totals (46/103 faster; mean delta +0.0172%, median abs delta 0.1293%, 93/103
within ±1%, 98/103 within ±2%; all 103 checksums matched; candidate and
baseline each record 321 traces / 0 aborts per report, with 22/24 per-file
`-jv` rows identical in every round), targeting direct single-range
compiled-class run probes and hoisted multi-range end checks in
`src/lib_string.c`, with targeted **-1.150%** over twelve class-scan rows
(9/12 faster) and **-0.975%** over the three shipped `bench/pattern.lua` rows
(3/3 faster; `pattern/gmatch` -2.25%, `pattern/gsub` -0.43%, `pattern/match`
-0.23%). The clean-HEAD-to-phase-128 pinned
same-runner A/B is **+0.0434%**
per-row median geometric mean / **+0.084%** totals (52/103 faster; mean delta
+0.0476%, median abs delta 0.0892%, 97/103 within ±1%, 100/103 within ±2%; all
103 checksums matched; candidate and baseline each record 321 traces / 0
aborts in every one of the five reports with all 24 per-file `-jv` rows
identical), targeting lean string-sweep chain links in `src/lj_gc.c` and the
large forward-merge bin check in `src/lj_alloc.c`, with targeted **-0.91%**
(`alloc.lua`), **-3.93%** (`gc.lua`), **-1.18%** (`alloc_gc2.lua`), **-3.70%**
(`strsweep.lua`), **-0.43%** (`strsweep_dead.lua`), **-1.53%** (`mixed_gc.lua`)
and **-1.75%** (`str_dead_gc.lua`), and a layout-sensitive full-suite
`fmt/str` +3.16% (padding control +0.39%, targeted `bench_fmtstr.lua`
-0.26%). The clean-HEAD-to-phase-127 same-runner A/B is **-0.3647%**
per-row median geometric mean / **-0.204%** totals (55/103 faster; mean delta
-0.3475%, median abs delta 0.1189%, 91/103 within ±1%, 98/103 within ±2%; all
103 checksums matched; candidate and baseline each record 321 traces / 0
aborts in every one of the five reports with all 24 per-file `-jv` rows
identical), targeting literal-run scanning, flagless parse dispatch and
conversion fast paths in `src/lj_strfmt.c`, with targeted **-6.92%**
(`fmt/char`), **-12.13%** (`fmt/int`), **-11.28%** (`fmt/str`), **-56.67%**
(`char_field`), **-11.51%** (`hex_pair`), **-14.12%** (`runtime_mixed`),
**-9.16%** (`parse_nyi` fixed), **-8.66%** (`parse_nyi` dynamic), **-8.19%**
(`str_fields`), **-2.31%** (`quote_fields`), **-1.38%** (`zero_pad`),
**-1.11%** (`space_pad`) and **+0.40%** neutral (`runtime_plain`). The
clean-HEAD-to-phase-126 same-runner A/B is **-0.2559%**
per-row median geometric mean / **-0.167%** totals (61/103 faster; mean delta
-0.2411%, median abs delta 0.0771%, 98/103 within ±1%, 98/103 within ±2%; all
103 checksums matched; candidate and baseline each record 324 traces / 1
known retried abort in every one of the five reports with all 24 per-file
`-jv` rows identical), targeting generation-cached descriptor revalidation
and lean class-run capture shapes in `src/lib_string.c`/`src/lj_obj.h`, with
targeted **-13.71%** (`pattern/gmatch`), **-5.53%** (`pattern/gsub`),
**-0.12%** neutral (`pattern/match`), **-38.23%** (`gcap_two_alpha`),
**-11.08%** (`gcap_two_plus`), **-12.18%** (`gcap_one_plus`), **-10.41%**
(`gcap_leadlit`), **-4.26%** (`gcap_twoitems`) and **-12.71%** (`macro`).
The clean-HEAD-to-phase-125 same-runner A/B is **+0.1266%**
per-row median geometric mean / **+0.172%** totals (48/103 faster; mean delta
+0.1307%, median abs delta 0.1329%, 98/103 within ±1%, 100/103 within ±2%; all
103 checksums matched; candidate and baseline each record 321 traces / 0
aborts in every one of the five reports with all 24 per-file `-jv` rows
identical), targeting direct dense-array `table.sort()` loops in
`src/lib_table.c`, with targeted **-15.79%** (`sort_dense_int`), **-15.36%**
(`sort_dense_flt`), **-1.87%** (`sort_dense_str`) and **-9.78%** (`tables`
macro). The clean-HEAD-to-phase-124 same-runner A/B is **-0.7979%**
per-row median geometric mean / **-0.611%** totals (50/103 faster; mean delta
-0.6414%, median abs delta 0.0827%, 87/103 within ±1%, 95/103 within ±2%; all
103 checksums matched; candidate and baseline each record 321 traces / 0
aborts in every one of the five reports with all 24 per-file `-jv` rows
identical), targeting cached class-run capture leaves in `src/lib_string.c`,
with targeted **-32.59%** (`pattern/gmatch`), **-1.68%** (`pattern/gsub`),
**-32.08%** (`gmatch_cap`) and **-38.14%** (`gmatch_tok`). The clean-HEAD-to-phase-123 same-runner A/B is **+0.1641%**
per-row median geometric mean / **+0.223%** totals (40/103 faster; mean delta
+0.1683%, median abs delta 0.0643%, 95/103 within ±1%, 98/103 within ±2%; all
103 checksums matched; candidate 321 traces / 0 aborts in every report, while
baseline matches at 321/0 in rounds 2/3/5, splits only at the known
`strfast.lua` layout split in round 1 (13/0 vs 14/0, baseline 320 vs candidate
321 traces) and records one known retried `algorithms.lua` helper abort in
round 4 (baseline 92/1 vs candidate 88/0, baseline 325 vs candidate 321
traces)), targeting chunked decimal accumulation in `src/lj_strscan.c`, with
targeted **-67.02%** (`int19`), **-81.79%** (`flong`), **-67.54%**
(`int19_small`) and **-80.13%** (`frac_long`). The clean-HEAD-to-phase-122 same-runner A/B is **-0.0235%**
per-row median geometric mean / **-0.040%** totals (52/103 faster; mean delta
-0.0214%, median abs delta 0.0979%, 95/103 within ±1%, 100/103 within ±2%; all
103 checksums matched; four of five paired reports had all 24 per-file `-jv`
rows identical at 321 traces / 0 aborts, while round 5 differed only at the
layout-sensitive `strfast.lua` candidate 13/0 vs baseline 14/0, giving
candidate 320 vs baseline 321 traces; zero aborts on both builds), targeting
adjacent single-byte class-pair dispatch in pattern matching, with targeted
**-68.68%** (`gsub_pair_rot`) and **-43.37%** (`gmatch_pair`). The clean-HEAD-to-phase-121 same-runner A/B is **+0.0419%**
per-row median geometric mean / **+0.029%** totals (43/103 faster; mean delta
+0.0473%, median abs delta 0.0960%, 96/103 within ±1%, 99/103 within ±2%; all
103 checksums matched, all 24 per-file `-jv` rows identical at 324 traces / 1
known retried abort per report on both builds), targeting batched quoted-string
escape emission in `src/lj_strfmt.c`, with targeted **-15.56%** (`qbench`) and
**-6.51%** (`fmt/str`). The clean-HEAD-to-phase-120 same-runner A/B is **+0.012%** per-row
median geometric mean / **+0.006%** totals (55/103 faster; mean delta
+0.013%, median abs delta 0.095%, 99/103 within ±1%, 102/103 within ±2%; all
103 checksums matched, all 24 per-file `-jv` rows identical at 324 traces / 1
known retried abort per report on both builds), targeting dense-array direct
slot paths for default `table.sort()`. The clean-HEAD-to-phase-119 same-runner A/B is **-0.184%** per-row
median geometric mean / **-0.074%** totals (57/103 faster; mean delta
-0.169%, median delta -0.111%, median abs delta 0.700%, 69/103 within ±1%,
85/103 within ±2%; all 103 checksums matched, 22/24 per-file `-jv` rows
identical with only the layout-sensitive `algorithms.lua` 88/0 vs baseline
92/1 and `strfast.lua` 14/0 vs 13/0 differing), targeting the lean
short-string intern/allocation path in `src/lj_str.c`. The
clean-HEAD-to-phase-118 same-runner A/B is
-0.196% median-of-five round geometric mean / -0.157% totals (per-row
medians -0.591% / -0.546%, 66/103 faster; median abs delta 0.479%, 77/103
within ±1%, 90/103 within ±2%; five rounds ranged -1.925%..+0.129% geomean
and -1.848%..+0.050% totals, all checksums and all 24 per-file `-jv` rows
identical at 321 traces / 0 aborts per report on both builds), targeting the
256-chain string-sweep batch cap in `src/lj_gc.c`. The clean-HEAD-to-phase-115 same-runner A/B is
-0.391% median-of-five round geometric mean / -0.110% totals (per-row
medians -0.471% / -0.510%, 71/103 faster; median abs delta 0.672%, 62/103
within ±1%, 89/103 within ±2%; five rounds ranged -1.653%..+0.066% geomean
and -1.798%..+0.082% totals, all checksums and all 24 per-file `-jv` rows
identical at 321 traces / 0 aborts per report on both builds), targeting the
all-number default `table.sort` specialization in `src/lib_table.c`. The
clean-HEAD-to-phase-114 same-runner A/B is
+0.001% median-of-five round geometric mean / +0.043% totals (per-row
medians geomean -0.031% / totals -0.036%, 45/103 faster; median abs delta
0.052%, 97/103 within ±1%, 102/103 within ±2%; five rounds ranged
-0.152%..+0.080% geomean and -0.150%..+0.066% totals, all checksums and all 24
per-file `-jv` rows identical at 324 traces / 1 known retried abort per report
on both builds), targeting the lean single-class `gsub` string-replacement
loop in `src/lib_string.c`. The clean-HEAD-to-phase-113 same-runner A/B is
-0.032% median-of-five round geometric mean / -0.060% totals (per-row
medians -0.086% / -0.118%; median abs delta 0.083%, 98/103 within ±1%,
101/103 within ±2%; five rounds ranged -3.302%..+1.042% geomean and
-3.370%..+1.277% totals with noisy host outliers, all checksums and all 24
per-file `-jv` rows identical at 324 traces / 1 known retried abort per report
on both builds), targeting the lean Lua-closure allocation path in
`lj_func.c`. The clean-HEAD-to-phase-111 same-runner A/B is
-0.164% median-of-five round geometric mean / -0.173% totals (per-row
medians -0.020% / +0.000%; median abs delta 0.071%, 98/103 within ±1%,
102/103 within ±2%; five rounds ranged -1.372%..+0.060% geomean and
-2.322%..+0.046% totals, neutral within host noise, all checksums and all 24
per-file `-jv` rows identical at 324 traces / 1 known retried abort per report
on both builds), targeting the dense-array backward-shift path in
`table.insert()`. The clean-HEAD-to-phase-109 same-runner A/B is
+0.045% median-of-five round geometric mean / +0.191% totals (per-row
medians +0.018% / +0.059%; median abs delta 0.253%, 95/103 within ±1%,
102/103 within ±2%; five rounds ranged -0.122%..+0.303% with noisy host
spreads, all checksums and all 24 per-file `-jv` rows identical at 324 traces
/ 1 known retried abort per report on both builds),
targeting the paired-digit short-decimal scanner fast path. The clean-HEAD-to-phase-108 same-runner A/B is
-0.131% median-of-six round geometric mean / -0.163% totals (per-row
medians -0.283% / -0.291%; median abs delta 0.464%, 87/103 within ±1%,
100/103 within ±2%; six rounds ranged -1.186%..+0.098% with noisy host
spreads, all checksums and all 24 per-file `-jv` rows identical at 324 traces
/ 1 known retried abort per report on both builds),
targeting the direct string-receiver/string-key `BC_TGETS` fast path. The clean-HEAD-to-phase-107 same-runner A/B is
-0.178% median-of-eight round geometric mean / -0.172% totals (per-row
medians -0.086% / -0.074%; median abs delta 0.083%, 98/103 within ±1%,
101/103 within ±2%; eight rounds ranged -0.526%..+0.097% with noisy host
spreads, all checksums and all 24 per-file `-jv` rows identical at 324 traces
/ 1 known retried abort per report on both builds),
targeting compiled class descriptors for short pattern remainders. The clean-HEAD-to-phase-106 same-runner A/B is
-0.120% median-of-eight round geometric mean / -0.112% totals (per-row
medians -0.093% / -0.089%; median abs delta 0.062%, 98/103 within ±1%,
101/103 within ±2%; eight rounds ranged -3.523%..+4.098% with noisy host
spreads, all checksums and all 24 per-file `-jv` rows identical at 324 traces
/ 1 known retried abort per report on both builds),
targeting the inlined integer/nil helper fast paths. The clean-HEAD-to-phase-104 same-runner A/B is
+0.128% median-of-eight round geometric mean / +0.106% totals (per-row
medians +0.039% / +0.023%; median abs delta 0.121%, 94/103 within ±1%,
100/103 within ±2%; eight rounds ranged -0.220%..+1.506%, all checksums and
all 24 per-file `-jv` rows identical at 324 traces / 1 known retried abort
per report on both builds),
targeting the dedicated class-run `string.gmatch` iterator leaf. The clean-HEAD-to-phase-103 same-runner A/B was
-0.130% med-of-eight geometric mean / -0.112% totals (median abs delta 0.293%,
80/103 within ±1%, 95/103 within ±2%; eight rounds ranged -1.219%..+3.706%
with one host-load outlier),
targeting the lean anchored tokenizer pattern leaf. The clean-HEAD-to-phase-102 same-runner A/B is
+0.058% med-of-four geometric mean / +0.069% totals (median abs delta 0.106%,
95/103 within ±1%, 100/103 within ±2%; four rounds ranged -1.345%..+0.972%),
targeting the word-wise dense-growth occupancy scan and nil fill. The clean-HEAD-to-phase-101 same-runner A/B is
-0.031% med-of-four geometric mean / -0.013% totals (median abs delta 0.090%,
101/103 within ±1%, 102/103 within ±2%; four rounds ranged -0.083%..+0.157%),
targeting lean string/base-metatable `__index` lookup. The clean-HEAD-to-phase-100 same-runner A/B is
-0.044% med-of-four geometric mean / -0.125% totals (median abs delta 0.087%,
90/103 within ±1%, 99/103 within ±2%; four rounds ranged -0.396%..+0.376%),
targeting inline capture result pushes. The clean-HEAD-to-phase-99 same-runner A/B is
-0.063% med-of-four geometric mean / -0.044% totals (median abs delta 0.079%,
96/103 within ±1%, 100/103 within ±2%; four rounds ranged -0.145%..+0.188%),
targeting the direct dense-integer array-growth path. The
clean-HEAD-to-phase-98 same-runner A/B is
-0.159% med-of-four geometric mean / -0.101% totals (median abs delta 0.076%,
97/103 within ±1%, 100/103 within ±2%; four rounds ranged -0.275%..-0.137%),
targeting the stock buffer finalizer fast path. The
clean-HEAD-to-phase-97 same-runner A/B was -0.009% med-of-four geometric mean
/ -0.049% totals (median abs delta 0.098%, 93/103 within ±1%, 101/103 within
±2%; four rounds ranged -0.235%..+0.202%), targeting the all-string default
`table.sort` specialization. The
clean-HEAD-to-phase-96 same-runner A/B was -0.622% med-of-four geometric mean
/ -0.421% totals (median abs delta 0.107%, 87/103 within ±1%, 92/103 within
±2%; four rounds ranged -0.959%..+0.451%), targeting repeated
`%class`/bracket items via content-deduplicated compiled classes. The clean-HEAD-to-phase-95 same-runner A/B was -0.802% med-of-four
geometric mean / -0.820% totals (median abs delta 0.984%, 53/103 within ±1%,
92/103 within ±2%; four rounds ranged -2.265%..+0.283%), targeting the
unsupported single-class `string.match()` tokenizer path. The
clean-HEAD-to-phase-94 same-runner A/B was +0.214% med-of-five geometric mean /
+0.588% totals (median abs delta 0.658%, 72/103 within ±1%, 89/103 within ±2%;
five rounds ranged -0.486%..+0.288% with layout-sensitive outliers), and the
targeted `algorithms/comparator_sort` row was -19.75% (2.137 -> 1.715 ms) while
standalone `algorithms.lua` read -22.72% (2.117 -> 1.636 ms); the cumulative
comparator-sort row versus upstream reads -75.7% (3.678 vs 15.139 ms,
0.8%/0.4% spreads) in the latest post-phase-146 7-round refresh, from
-82.1% (3.088 vs 17.222 ms, 17.8%/2.6% spreads) in the post-phase-145
refresh, from -81.5% (3.189 vs 17.263 ms, 18.1%/3.8% spreads) in the
post-phase-144 refresh, from -77.1% (4.982 vs 21.747 ms, 24.9%/1.3% spreads) in the post-phase-143
refresh and -85.4% (2.548 vs 17.441 ms, 24.3%/1.1% spreads) in the post-phase-142
refresh and -75.9% (3.651 vs 15.166 ms, 0.9%/0.4% spreads) in the post-phase-141 refresh
and -83.1% (2.905 vs 17.201 ms, 23.3%/2.5% spreads) in the post-phase-140
refresh, from
-84.5% (2.073 vs 13.388 ms, 5.6%/2.7% spreads) in the post-phase-139 refresh, from
-84.4% (2.098 vs 13.470 ms, 6.7%/5.1% spreads) in the post-phase-138 refresh,
from -84.8%
(2.005 vs 13.155 ms) in the post-phase-137 7-round refresh, -77.6% (4.864 vs
21.713 ms) in
the post-phase-136 7-round refresh, -85.2% (3.328 vs 22.503 ms) in
the post-phase-135 7-round refresh, -84.5% (1.908 vs 12.323 ms) in
the post-phase-134 7-round refresh, -78.9% (4.617 vs 21.892 ms) in
the post-phase-133 7-round refresh, -76.0% (3.628 vs 15.110 ms) in
the post-phase-132 7-round refresh, -76.0% (3.670 vs 15.278 ms) in
the post-phase-131 7-round refresh, -84.5% (1.992 vs 12.865 ms) in
the post-phase-130 7-round refresh, -78.6% (4.615 vs 21.520 ms) in the
post-phase-129 discovery 9-round refresh, -77.9% (4.792 vs
21.667 ms) in the post-phase-129 9-report refresh and -77.1% (4.944 vs 21.630 ms) in
the post-phase-128 7-round refresh, -77.0% (4.329 vs 18.814 ms) in the
post-phase-127 7-round refresh,
-86.0% (2.450 vs 17.560 ms) in the post-phase-126 7-round refresh, -78.9% (4.527 vs 21.436 ms) in the
post-phase-125 7-round refresh, -78.8% (4.539 vs 21.448 ms) in the
post-phase-124 discovery 7-round refresh, -77.0% (4.999 vs 21.724 ms) in the
post-phase-123 7-round refresh, -77.1% (4.980 vs 21.732 ms) in the
post-phase-122 7-round refresh, -77.2% (4.960 vs 21.707 ms) in the
post-phase-121 7-round refresh, -84.5% (1.904 vs 12.265 ms) in
the post-phase-120 7-round refresh, -84.5% (1.904 vs 12.265 ms) in
the post-phase-119 7-round refresh, -84.2% (2.063 vs 13.086 ms) in the
post-phase-119 five-round refresh, -87.5% (1.704 vs 13.640 ms) in the
post-phase-118 refresh, -86.8% (1.678 vs 12.665 ms) in the
post-phase-115 refresh, -86.8% (1.678 vs 12.665 ms) in the
post-phase-114 refresh, -77.1% (4.945 vs 21.611 ms) in the phase-114 refresh,
-76.8% (5.026 vs 21.643 ms) in the phase-113 refresh,
-77.1% (4.956 vs 21.639 ms) in the phase-111 refresh,
-77.4% (4.905 vs 21.694 ms) in the phase-110 refresh,
-78.9% (4.599 vs 21.819 ms) in the phase-109 refresh, -79.2% (4.557 vs 21.868 ms) in the phase-108 refresh, -76.9% (5.007 vs 21.640 ms) in the phase-107 refresh, -77.3% (4.907 vs 21.622 ms) in the phase-106 refresh, -86.9% (1.628 vs 12.427 ms) in the phase-105 and phase-104 refreshes, -89.6% (1.677 vs 16.162 ms) in the phase-103 refresh, -78.2% in the phase-102 refresh, -78.5% (4.670 vs 21.671 ms) in the phase-101
refresh, -78.4% (4.059 vs 18.802 ms) in the phase-100
refresh, -78.3% (4.083 vs 18.850 ms) in the post-phase-99 discovery refresh
and -78.1% in the phase-97 refresh). The
clean-HEAD-to-phase-93 A/B was neutral (-0.52% geometric mean / -0.46% totals,
median abs delta 1.034%, 50/103 within ±1%, 84/103 within ±2%), the phase-92
A/B was also neutral (-0.20% geometric mean / -0.15% totals, median abs delta
0.131%, 95/103 within ±1%, 102/103 within ±2%) and the phase-91 A/B was
likewise neutral (-0.049% geometric mean / -0.070% totals, median abs delta
0.333%, 88/103 within ±1%, 102/103 within ±2%). Absolute timings moved on both
builds across refreshes (phase-94 1303 vs 1651 ms, phase-95 1304 vs 1651 ms,
phase-104 1223 vs 1553 ms, phase-105 1760 vs 2190 ms, phase-106 2090 vs 2619 ms, phase-107 2089 vs 2620 ms, phase-108 1830 vs 2410 ms, phase-109 1847 vs 2423 ms, phase-110 2089 vs 2622 ms, phase-112 2093 vs 2626 ms, phase-113 2088 vs 2618 ms, phase-114 2085 vs 2616 ms, post-phase-114 1237 vs 1570 ms, post-phase-115 1255 vs 1595 ms, post-phase-118 1317 vs 1679 ms, post-phase-119 five-round 1262 vs 1606 ms, post-phase-119 7-round 1218 vs 1546 ms, post-phase-120 7-round 1217 vs 1545 ms, post-phase-121 7-round 2092 vs 2622 ms, post-phase-122 7-round 2093 vs 2623 ms, post-phase-123 7-round 2095 vs 2627 ms, post-phase-124 7-round 1759 vs 2192 ms, post-phase-124 discovery 7-round 1793 vs 2368 ms, post-phase-125 7-round 1790 vs 2372 ms, post-phase-126 7-round 1755 vs 2189 ms, post-phase-127 7-round 2209 vs 2776 ms, post-phase-128 7-round 2063 vs 2615 ms, post-phase-129 9-report 2067 vs 2624 ms, post-phase-129 discovery 9-round 1792 vs 2380 ms, post-phase-130 7-round 1257 vs 1604 ms, post-phase-131 7-round 1416 vs 1862 ms, post-phase-132 7-round 1402 vs 1852 ms, post-phase-133 7-round 1818 vs 2413 ms, post-phase-134 7-round 1212 vs 1545 ms, post-phase-135 7-round 2242 vs 2822 ms, post-phase-136 7-round 2036 vs 2615 ms, post-phase-137 7-round 1273 vs 1656 ms, post-phase-138 7-round 1290 vs 1674 ms, post-phase-139 7-round 1278 vs 1658 ms, post-phase-140 7-round 1691 vs 2190 ms, post-phase-141 7-round 1359 vs 1859 ms, post-phase-142 7-round 1674 vs 2190 ms, post-phase-143 7-round 1980 vs 2631 ms, post-phase-144 7-round 1671 vs 2192 ms, post-phase-145 7-round 1667 vs 2192 ms, latest post-phase-146 7-round 1313 vs 1857 ms) with the host's
faster/noisier conditions; since phase
94 the `src/` changes are the phase-95 single-class `string.match()` leaf, the
phase-96 content-deduplicated class cache, the phase-97 all-string default
`table.sort` path, the phase-98 stock buffer finalizer fast path, the phase-99
direct dense-integer array-growth path, the phase-100 inline capture result
pushes, the phase-101 lean string/base-metatable `__index` lookup, the
phase-102 word-wise dense-growth occupancy scan/nil fill, the phase-103
lean anchored tokenizer pattern leaf, the phase-104 dedicated class-run
`string.gmatch` iterator leaf, the phase-106 inline integer/nil helper
fast paths, the phase-107 compiled class descriptors for short pattern
remainders, the phase-108 direct string-receiver/string-key `BC_TGETS`
fast path, the phase-109 paired-digit short-decimal scanner fast path, the
phase-110 DSE call barrier for recorded UCLO frame-sync stores, the
phase-111 dense-array backward-shift path in `table.insert()`, the phase-112
direct fractional short-decimal scanner fast path in `lj_strscan_scan()`, the
phase-113 lean Lua-closure allocation path in `lj_func.c`, the phase-114
lean single-class gsub string-replacement loop in `lib_string.c`, phase-115
all-number default `table.sort` comparator, phase-116 paired dense
append/length fast path, phase-117 close-tail helpers and tag-validated class
aliases, phase-118 256-chain sweep batches, phase-119 lean short-string intern
misses and pooled allocation, phase-120 dense-array direct-slot default
`table.sort()`, phase-121 batched quoted-string escape emission in
`lj_strfmt.c`, phase-122 adjacent single-byte class-pair dispatch in
`lib_string.c`/`lj_str.c`/`lj_str.h`/`lj_record.c`, phase-123 chunked
decimal accumulation and exact long-decimal correction in `lj_strscan.c`,
phase-124 cached class-run capture leaves in `lib_string.c`/`lj_obj.h`/
`lj_gc.c`/`lj_record.c`, phase-125 direct dense-array `table.sort()`
loops in `lib_table.c`, phase-126 generation-cached descriptor
revalidation and lean class-run capture shapes in `lib_string.c`/`lj_obj.h`,
phase-127 literal-run scanning, flagless parse dispatch and conversion
fast paths in `lj_strfmt.c`, phase-128 lean string-sweep chain links in
`lj_gc.c` plus the large forward-merge bin check in `lj_alloc.c`, and
phase-129 direct single-range class-run probes plus hoisted multi-range end
checks in `lib_string.c`, phase-130 dense all-double default `table.sort()`
direct `.n` compare/swap in `lib_table.c`, phase-131 byte-pair hex table
plus direct `%#` alternate-form hex formatting in `lj_strfmt.c`,
phase-132 cached three-capture class-run `string.find()` leaf and shared
three-capture `GCapSlot` in `lib_string.c`/`lj_obj.h`, and phase-133
source-sliced identifier/keyword lexing with direct hard-keyword
classification in `lj_lex.c`, phase-134 JIT coroutine
resume/yield/wrap continuation trims in `vm_x64.dasc`, phase-135
constant-base `2 ^ int`/`math.pow(2, int)` lowering to `IR_LDEXP` in
`lj_opt_narrow.c`, phase-136 fused explicit `next(t, k)` key
lookup/traversal via `lj_tab_next_tv()` in
`lj_tab.c`/`lj_tab.h`/`lj_record.c`/`lj_record.h`/`lj_ffrecord.c`/`lj_ircall.h`,
phase-137 direct 2..4-argument `string.char()` interning helpers in
`lj_strfmt.c`/`lj_strfmt.h`/`lj_ffrecord.c`/`lj_ircall.h`/`lj_opt_fold.c`,
phase-138 direct plain `%.Nf` decimal-grid formatting in
`lj_strfmt_num.c`, phase-139 direct `table.concat()` integral/eighth-fraction
G14 numeric writer in `lj_buf.c`/`lj_strfmt.h`/`lj_strfmt.c`, phase-140
inline JIT array successor for explicit `next(t, k)` in
`lj_record.c`/`lj_record.h`/`lj_ffrecord.c`, and phase-141 inline
numeric-array serializer put/get fast paths in `lj_serialize.c` plus pooled
small colocated tables in `lj_obj.h`/`lj_gc.c`/`lj_tab.c`/`lj_tab.h`,
phase-142 inline short-string scanning in `lj_str.c`, phase-143 inlined
plain `%.Nf` writer in `lj_strfmt_num.c`, phase-144 x64 word string
transforms in `lj_buf.c`, phase-145 inline `ITERN` traversal in
`lj_record.c` and phase-146 narrowed integral numeric modulo divisors in
`lj_opt_narrow.c`
(`HEAD` also carries two-operand concat source changes in
`lj_meta.c`, included on both sides of the phase-113 and phase-114 incremental
A/Bs). The
widest candidate spreads are `strfast/sub` 45.3%, `math/pow` 36.6%,
`buffer/set` 34.4%, `buffer/encbuf` 11.8%, `algorithms/sieve` 7.7%,
`table/insert_remove` 5.8%, `table/new_var` 4.6%, `buffer/putf` 3.4%,
`string/format` 3.2% and `table/concat_bounds` 2.9%;
upstream `refl/getmetatable` 13.5%, `ffi/string` 7.7%, `algorithms/sieve`
7.0%, `strfast/char` 3.8%, `algorithms/matmul` 3.7%, `buffer/encbuf` 3.6%,
`fmt/str` 2.7%, `ffi/copy_big` 2.5%, `ffi/struct_sum` 1.9% and `iter/next`
1.9%.
The
equal-length path choice controls the known
`ffi/memcpy` JIT-layout flip: at four-character paths the phase-64 comparison
read +39.1% on our build, the phase-77 refresh read -1.1%, the phase-78
refresh read +36.6%, the phase-79 refresh read +21.5%, the phase-80 refresh
read +40.3%, the phase-81 and phase-82 refreshes each read -0.4%, the
phase-83 refresh read -1.6%, the phase-84 discovery refresh read +1.2%, the
phase-85 refresh read +0.3%, the phase-86 refresh read -0.1%, the phase-87
refresh read -0.1%, the phase-88 refresh read +0.0%, the phase-89 refresh
read -0.3%, the post-phase-89 discovery refresh read -0.3%, the phase-91
refresh read -0.2%, the phase-92 refresh read -1.0% (19.463 vs 19.658 ms,
5.3%/3.9% spreads), the phase-93 refresh read -2.7% (19.303 vs 19.837 ms,
8.7%/5.2% spreads), the phase-94 refresh read -1.9% (10.395 vs 10.600 ms,
4.1%/2.9% spreads), the post-phase-94 discovery refresh read -3.0% (10.678 vs
11.010 ms, 6.8%/12.5% spreads), the phase-95 refresh read +0.3% (10.662 vs
10.626 ms, 8.4%/8.4% spreads), the phase-96 refresh read +0.0% (20.570 vs
20.564 ms, 0.3%/0.2% spreads), the phase-97 refresh read -0.0% (20.577 vs
20.581 ms, 1.1%/0.3% spreads), the phase-98 refresh read -0.1% (18.157 vs
18.179 ms, 0.0%/0.2% spreads), the phase-99 refresh read -0.2% (18.174 vs
18.203 ms, 0.3%/0.3% spreads), the phase-100 refresh read -0.6% (23.050 vs
23.187 ms, 0.1%/0.3% spreads), the phase-101 refresh read -0.0% (20.572 vs
20.573 ms, 0.2%/0.2% spreads), the phase-102 refresh read -0.0% (20.587 vs
20.591 ms, 0.4%/0.2% spreads) and the phase-103 refresh read +1.3% (10.127 vs
9.994 ms, 5.6%/3.9% spreads), the phase-104 refresh read -1.0% (9.985 vs
10.081 ms, 6.3%/6.5% spreads), the phase-105 refresh read +0.1% (18.175 vs
18.154 ms, 0.3%/0.3% spreads), the phase-106 refresh read -0.1% (20.574
vs 20.590 ms, 2.0%/0.4% spreads), the phase-107 refresh read -0.2%
(20.555 vs 20.594 ms, 0.3%/0.2% spreads), the phase-108 refresh read
-0.0% (18.979 vs 18.982 ms, 1.3%/1.0% spreads), the phase-109 refresh
read +0.2% (19.111 vs 19.071 ms, 1.1%/1.0% spreads), the phase-110 refresh
read +0.1% (20.587 vs 20.573 ms, 0.3%/0.5% spreads), the phase-111 refresh
read -0.0% (20.588 vs 20.591 ms, 0.3%/0.2% spreads), the phase-112 refresh
read +0.2% (20.617 vs 20.583 ms, 0.1%/0.2% spreads), the phase-113 refresh
reads +0.1% (20.581 vs 20.555 ms, 0.4%/0.3% spreads), the phase-114
refresh reads +0.0% (20.574 vs 20.571 ms, 0.3%/0.1% spreads), the
post-phase-115 refresh reads -2.5% (10.128 vs 10.391 ms, 5.2%/7.3% spreads),
the post-phase-118 refresh reads -1.9% (10.543 vs 10.749 ms, 2.9%/1.7%
spreads), the post-phase-119 five-round refresh read +24.4% (12.532 vs
10.077 ms, 18.4%/6.3% spreads), the post-phase-119 7-round refresh read +20.5%
(11.868 vs 9.850 ms, 7.4%/5.3% spreads), the post-phase-120 7-round refresh
read +20.3% (11.865 vs 9.866 ms, 0.8%/1.8% spreads), the post-phase-121
7-round refresh read +28.0% (26.338 vs 20.580 ms, 0.2%/0.2% spreads), the
post-phase-122 7-round refresh read +27.8% (26.326 vs 20.592 ms, 0.2%/1.8%
spreads), the post-phase-123 7-round refresh read +27.7% (26.320 vs 20.608
ms, 21.8%/14.4% spreads), the post-phase-124 7-round refresh read -0.4%
(18.178 vs 18.247 ms, 0.2%/0.5% spreads), the post-phase-124 discovery
7-round refresh read -1.0% (18.445 vs 18.636 ms, 0.3%/0.6% spreads), the
post-phase-125 7-round refresh read +0.7% (18.761 vs 18.636 ms, 0.5%/0.4%
spreads), the post-phase-126 7-round refresh read -0.1% (18.167 vs 18.183
ms, 0.4%/0.4% spreads), the post-phase-127 7-round refresh read +2.5% (23.709
vs 23.134 ms, 0.3%/0.8% spreads), the post-phase-128 7-round refresh read
-0.0% (20.548 vs 20.553 ms, 0.4%/0.3% spreads), the post-phase-129 9-report
refresh read -0.1% (20.546 vs 20.572 ms, 0.8%/0.5% spreads), the latest
post-phase-129 discovery refresh read -1.5% (18.578 vs 18.855 ms,
0.6%/0.4% spreads), the post-phase-130 refresh read +0.8% (10.326 vs
10.241 ms, 3.7%/5.5% spreads), the post-phase-131 refresh read +0.6%
(11.249 vs 11.177 ms, 0.5%/0.6% spreads), the post-phase-132 refresh read
-0.1% (11.123 vs 11.131 ms, 0.1%/0.2% spreads), the post-phase-133 refresh
read +0.8% (19.107 vs 18.963 ms, 1.1%/2.0% spreads), the post-phase-134
refresh read -0.7% (9.854 vs 9.924 ms, 4.7%/3.1% spreads), the post-phase-135
refresh read -0.1% (23.427 vs 23.444 ms, 0.2%/0.7% spreads), the post-phase-136
refresh read +0.0% (20.563 vs 20.557 ms, 0.4%/0.2% spreads), the
post-phase-137 refresh reads -0.9% (10.566 vs 10.661 ms, 4.8%/6.9% spreads)
the post-phase-138 refresh read +1.3% (10.813 vs 10.672 ms, 2.7%/3.3%
spreads), the post-phase-139 refresh read -0.0% (10.677 vs 10.678 ms,
2.7%/2.5% spreads), the post-phase-140 refresh read +0.5% (18.263 vs 18.173
ms, 0.4%/0.2% spreads), the post-phase-141 refresh read -0.1%
(11.438 vs 11.455 ms, 0.2%/0.1% spreads), the post-phase-142 refresh reads
-0.5% (18.164 vs 18.250 ms, 0.2%/1.3% spreads), the post-phase-144 refresh
read -0.0% (18.181 vs 18.182 ms, 0.3%/14.6% spreads), another layout-sensitive
row, the post-phase-145 refresh read -0.5% (18.169 vs 18.253 ms,
0.7%/0.7% spreads), and the latest post-phase-146 refresh reads -0.2%
(11.440 vs 11.460 ms, 0.2%/0.2% spreads). The `ffi/fill_big` canary reads
-0.2% (8.840 vs 8.860 ms, 0.6%/0.3% spreads), `ffi/copy` reads -3.9% (11.266
vs 11.718 ms, 1.1%/0.8% spreads), and `ffi/copy_big` reads +2.1% (9.533 vs
9.339 ms, 0.1%/2.5% spreads) in the post-phase-146 refresh (the
post-phase-145 refresh read +1.7%, +0.4% and +1.5%; the post-phase-144
refresh read +6.9%, -0.1% and -1.9%; the post-phase-143 refresh
read +0.02%, +0.3%, -0.7% and +0.3%; the post-phase-142 refresh
read +1.9%, -0.0% and +1.6% respectively; the post-phase-141 refresh
read -0.3%, -4.2% and +2.2% respectively; the post-phase-140 refresh read
-2.7%, -0.0% and +26.0% respectively, the post-phase-139 refresh read -0.0%,
+0.0% and +28.8% respectively, the post-phase-138 refresh read -1.9%, +0.3%
and +29.7% respectively, the
post-phase-137 refresh read -2.1%, +0.3% and +30.3% respectively, the
post-phase-136 refresh
read -0.1%, -0.1% and +2.0% respectively, the post-phase-135 refresh
read -0.1%, -0.1% and +44.4% respectively, and the post-phase-134 refresh
read -2.0%, +0.1% and +32.3% respectively).
Per-file trace counts are identical for 19 of 24 benchmark files across the
seven paired diagnostic passes in the latest post-phase-153 7-round
refresh: `algorithms.lua` records 90 traces / 0 aborts every pass on the
candidate vs upstream 71 / 0 every pass, `iter.lua` records 14 / 0 vs
upstream 13 / 0 every pass (the inline array-boundary/value-guard side
trace), `cdata.lua` records 8 / 0 vs upstream 6 / 0 every pass (the
two narrowed-modulo side paths), `buffer.lua` records 24 / 0 vs upstream
21 / 0 every pass (the three phase-149 guarded reserve side paths), and
`raw.lua` records 13 / 0 every candidate pass vs upstream 13 / 0 in six
passes and 12 / 0 in one; the other 19 files match their per-file trace
counts with 0 aborts every pass on both builds. Over seven passes upstream
records 303 traces / 0 aborts in six passes and 302 / 0 in one, and the
candidate 328 traces / 0 aborts every pass, with every checksum agreeing.
Per-optimization contributions. Percentages in the first block are the
phase-115 refresh's row medians (historical; the latest post-phase-146
rows are in the comparison table in `BENCH_LOG.md`), so they are cumulative
versus upstream at that refresh, and the change column names the change that
produced most of that gap; the later rows are incremental A/B measurements
against the pre-change build named in the log.

| Change | Benchmark | Delta |
| --- | --- | ---: |
| `TNEW` range guard + sinking (ph39) | `table/new_var` | -97.9% |
| buffer length folding (ph38) | `strfast/rep`, `rep_sep` | -96.9%, -96.0% |
| integral + `k/8` number formatting (ph43/44) + dense concat fast path (ph63) | `table/concat_num` | -72.1% |
| ... same formatting path + dense concat fast path (ph63) | `table/concat_bounds` | -67.0% |
| ... same formatting path + dense concat fast path (ph63) | `table/concat_sepnum` | -68.5% |
| cdata `div` reuse for `%` (ph42c) | `cdata/divmod` | -42.7% |
| pattern prefix scans + expansion (ph46) + short-remainder compiled classes (ph107) | `pattern/match` | -61.0% |
| ... same matcher | `pattern/gsub`, `gmatch` | -55.6%, -48.2% |
| number formatting + short-string arena | `conv/tostring` | -48.5% |
| short-string arena (ph42) | `bit/hex`, `bit64/tohex` | -42.9%, -43.3% |
| ... short-string arena | `conv/tonumber` | -46.2% |
| ... short-string arena | `buffer/codec` | -36.9% |
| compiled-class run probes + hoisted end checks (ph129, targeted) | 12 class-scan rows / `bench/pattern.lua` | -1.150% geomean (9/12), -0.975% (3/3) |
| deterministic three-capture class-run `find` leaf + shared 3-capture `GCapSlot` (ph132, targeted) | `single` / `stream` / `scan` JSON-like find rows | **-49.96%** / **-50.15%** / **-48.10%** (600.069->300.277, 89.721->44.730, 153.295->79.558 ms; 15 interleaved pairs; checksums matching) |
| ... same phase | full-suite geomean / totals | -0.2211% per-row median geomean / -0.321% (55/103 faster; mean delta -0.1584%, median |delta| 0.0666%, 92/103 within ±1%, 99/103 within ±2%; all 103 checksums identical; separate per-file `-jv` pass 321 traces / 0 aborts on both with all 24 rows identical) |
| ... same phase | 894-assertion regression / deterministic `-jv` / `-jdump=i` / allocator canary | passes both builds; same output `19100`; 10 traces / 1 known root-trace leaving-loop abort; 154-line dump identical; `acc=1480000 gc_delta=2.188` JIT / `0.195` `-joff`; 141 regression files |
| source-sliced identifier/keyword lexing + direct hard-keyword classification (ph133, targeted) | parse macro (100-function source load, 2000 reps) | **-20.66%** (948.655->752.673 ms; paired median -20.84%, range -21.49%..-17.48%, 15 pairs; checksum `59904000 42`) |
| ... same phase | full-suite geomean / totals | -0.0189% per-row median geomean / +0.065% (48/103 faster; mean delta -0.0090%, median |delta| 0.3926%, 88/103 within ±1%, 96/103 within ±2%; all 103 checksums identical; candidate 322 traces / 0 aborts per report vs baseline 321 / 0, 22/24 per-file `-jv` rows identical) |
| ... same phase | 244-assertion regression / deterministic `-jv` / `-jdump=i` / allocator canary | passes both builds; `42 3668000` JIT/`-joff`; 2-line normalized `-jv` identical; 96-line normalized IR dump identical; GC-stopped 10-parse delta 903.611 -> 716.111 KB; 142 regression files |
| trimmed JIT coroutine resume/yield/wrap continuation paths (ph134, targeted) | `coroutine/resume`, `coroutine/wrap` (15 interleaved pairs) | **-4.49%**, **-4.31%** medians (paired median -4.75%, -3.95%; 15/15 and 13/15 faster; row-median geomean -4.40%; checksums matching) |
| ... same phase | full-suite geomean / totals | -0.3295% per-row median geomean / -0.149% (49/103 faster; mean delta -0.3097%, median |delta| 1.2102%, 43/103 within ±1%, 76/103 within ±2%; all 103 checksums identical; both 324 traces / 1 known retried abort per report, all 24 per-file rows identical) |
| ... same phase | 36-assertion regression / deterministic `-jv` / `-jdump=+b` / allocator canary | passes both builds; `1001000 0.000` JIT/`-joff`; 9 identical `-jv` traces; normalized 36-line `-jdump=+b` match; 143 regression files |
| constant-base `2 ^ int` lowering to `IR_LDEXP` (ph135, targeted) | `math/pow` (15 interleaved pairs) | **-85.41%** (20.856->3.042 ms; paired median -85.41%, 15/15 faster; checksum `104857500000`) |
| ... same phase | full-suite geomean / totals | -1.8902% per-row median geomean / -0.7602% (64/103 faster; mean delta -0.8623%, median |delta| 0.0792%, 94/103 within ±1%, 99/103 within ±2%; all 103 checksums identical; both 322 traces / 0 aborts per report, all 24 per-file rows identical) |
| ... same phase | 18-assertion regression / deterministic `-jv` / `-jdump=i` / allocator canary | passes both builds; `20971500000 1.031` JIT / `20971500000 0.000` `-joff`; 6 identical `-jv` traces/names; IR swaps `POW`->`LDEXP` in the hot traces; 144 regression files |
| fused explicit `next(t,k)` key lookup/traversal (ph136, targeted) | `iter/next` (15 interleaved pairs) | **-2.60%** (19.727->19.214 ms; paired median -2.57%, 14/15 faster; checksum `64000800000`) |
| ... same phase | full-suite geomean / totals | -0.0229% per-row median geomean / -0.0419% (47/103 faster; mean delta -0.0212%, median |delta| 0.0779%, 96/103 within ±1%, 101/103 within ±2%; other 102 rows +0.0051% neutral; `iter/next` -2.84%; all 103 checksums identical; candidate 321/2, 323/6, 321/2, 321/2, 323/6 vs baseline 321/2, 323/6, 321/2, 321/2, 321/2 traces/raw aborts, all known `algorithms.lua` helper attempts; 24 per-file rows identical in rounds 1-4, round 5 differs only `algorithms.lua` 89/2 vs 91/6) |
| ... same phase | 14-assertion regression / deterministic `-jv` / `-jdump=i` / allocator probe | passes both builds; same JIT/`-joff` acc/checksum with GC delta within noise; identical `iter.lua` `-jv`; 5 `lj_tab_next_tv` references in hot traces vs baseline `lj_tab_keyindex`+`lj_vm_next`; 146 regression files |
| direct 2..4-argument `string.char()` interning helpers (ph137, targeted) | `strfast/char` (15 interleaved pairs) | **-57.57%** (13.672->5.801 ms; paired median -57.61%, 15/15 faster; checksum `253499944`) |
| ... same phase | full-suite geomean / totals | -0.8714% per-row median geomean / -0.6415% (59/103 faster; mean delta -0.5990%, median |delta| 0.2855%, 94/103 within ±1%, 101/103 within ±2%; other 102 rows -0.0421% / -0.0084% neutral; `strfast/char` -57.62%; all 103 checksums identical; both 322 traces / 0 aborts per report, all 24 per-file rows identical) |
| ... same phase | 29-assertion regression / deterministic `-jv` / `-jdump=i` / allocator probe | passes both builds; `acc=2297496` JIT/`-joff`, GC-stopped delta 33.641->30.953 KB; identical `strfast.lua` `-jv` (13 traces, 0 aborts); 2 `lj_strfmt_chars4` CALLN refs replacing TOSTR/BUFPUT/BUFSTR/BUFHDR; 147 regression files |
| direct plain `%.Nf` decimal-grid fast path (ph138, targeted) | `buffer/putf`, `string/format` (15 interleaved pairs) | **-43.11%**, **-13.12%** medians (paired median -43.33%, -13.99%; 15/15 pairs faster; 11.905->6.773, 8.016->6.964 ms; checksums matching) |
| ... same phase | full-suite geomean / totals | -0.6504% per-row median geomean / -0.3817% (53/103 faster; mean delta -0.4979%, median |delta| 0.7495%, 69/103 within ±1%, 99/103 within ±2%; other 101 rows +0.0478% / +0.0942% neutral; `buffer/putf` -44.29%, `string/format` -12.66%; all 103 checksums identical; both 322 traces / 0 aborts per report, all 24 per-file rows identical) |
| ... same phase | 38-assertion regression / deterministic `-jv` / `-jdump=i` / allocator probe | passes both builds; `acc=740016779` JIT/`-joff`, GC-stopped delta 1020.566 JIT / 1019.691 `-joff`; identical string/buffer `-jv` (8/0, 21/0 traces/aborts); normalized 287/931-line `-jdump=i` identical; 149 regression files |
| direct `table.concat()` integral/eighth-fraction G14 numeric writer (ph139, targeted) | `table/concat_bounds`, `table/concat_num`, `table/concat_sepnum` (15 interleaved pairs) | **-28.88%**, **-26.02%**, **-33.44%** medians (paired median -29.28%, -25.95%, -33.58%; all 15/15 pairs faster; 6.617->4.706, 6.673->4.937, 6.513->4.335 ms; checksums matching) |
| ... same phase | full-suite geomean / totals | -0.7075% per-row median geomean / +0.0280% (56/103 faster; mean delta -0.4778%, median |delta| 0.5507%, 77/103 within ±1%, 94/103 within ±2%; other 100 rows +0.3265% / +0.4861%, and excluding two noisy conversion rows the remaining 98 rows -0.1090% / -0.0820% neutral; `table/concat_bounds` -29.16%, `table/concat_num` -25.50%, `table/concat_sepnum` -34.17%; all 103 checksums identical; both 322 traces / 0 aborts per report, all 24 per-file rows identical) |
| ... same phase | 15-assertion regression / deterministic `-jv` / `-jdump=i` / allocator probe | passes both builds plus upstream; `acc=599333234`, churn delta 2304.492 JIT / 2302.922 `-joff`; identical table `-jv` (32 traces / 0 aborts); normalized 929-line `-jdump=i` identical; 150 regression files |
| inline JIT array successor for explicit `next(t, k)` (ph140, targeted) | `iter/next` (15 interleaved pairs) | **-47.18%** median (paired median -47.14%; 15/15 pairs faster; 15.872->8.384 ms; checksum matching; neutral `iter/ipairs` +0.01%, `iter/pairs` +0.03%) |
| ... same phase | full-suite geomean / totals | -1.7038% per-row median geomean / -1.8799% (53/103 faster; mean delta -1.3152%, median |delta| 0.1087%, 91/103 within ±1%, 99/103 within ±2%; other 102 rows -1.0819% / -1.4415% due to noisy conversion rows, excluding target plus two conversion rows the other 100 rows -0.0528% / -0.0540% neutral; `iter/next` -48.34%, `iter/ipairs` -0.14%, `iter/pairs` -0.23%; all 103 checksums identical; both 322 traces / 0 aborts per report, all 24 per-file rows identical) |
| ... same phase | 45-assertion regression / deterministic `-jv` / `-jdump=i` / allocator probe | behavior passes candidate plus clean HEAD/upstream, x64 IR pin candidate-only; `acc=64002080000`, churn delta 2.098 JIT / 0.445 `-joff` KB; identical iter `-jv` (13 traces / 0 aborts); normalized 316/325-line `-jdump=i` differs only in traces 10/12 (inline `ALOAD` replacing helper); 151 regression files |
| inline numeric-array serializer put/get fast paths + pooled small colocated tables (ph141, targeted) | `buffer/encbuf`, `buffer/codec` (15 interleaved pairs) | **-24.56%**, **-22.45%** medians (paired median -25.57%, -22.39%; 15/15 pairs faster; 16.262->12.268, 12.995->10.077 ms; checksums matching; neutral `buffer/get` +0.02%, `buffer/put` +0.04%, `buffer/skip` +0.03%, `buffer/putf` -0.15%, `buffer/ref` +0.15%, `buffer/reserve` +0.41%) |
| ... same phase | full-suite geomean / totals | -0.6157% per-row median geomean / -0.5506% (59/103 faster; mean delta -0.5372%, median |delta| 0.0767%, 93/103 within ±1%, 99/103 within ±2%; other 101 rows -0.1526% / -0.0947%, excluding `ffi/copy_big` too the other 100 rows +0.0753% / +0.0902% neutral; `buffer/codec` -22.25%, `buffer/encbuf` -20.57%; all 103 checksums identical; both 322 traces / 0 aborts per report, all 24 per-file rows identical; final changes vs `5196e36`: -0.0828% geomean / -0.0663% totals, `buffer/codec` -4.57%, `buffer/encbuf` -6.21%, other 101 rows +0.0081% / +0.0183% neutral) |
| ... same phase | 125-assertion regression / deterministic `-jv` / `-jdump=i` / allocator probe | passes candidate, clean HEAD and upstream; `check=768738878`, `churn_acc=88000`, GC-stopped delta 203.793 JIT / 203.125 `-joff` KB; identical buffer `-jv` (21 traces / 0 aborts) and checksums; normalized 922-line `-jdump=i` identical; 153 regression files |
| inline short fixed-string scanning in `lj_str_find()` (ph142, targeted) | `string/find` (15 interleaved pairs) | **-17.57%** (14.783->12.185 ms; paired median -17.59%, 15/15 faster; range -18.46%..-17.07%; controls `string/concat` -0.77%, `string/format` -0.04%) |
| ... same phase | full-suite geomean / totals | -0.1895% per-row median geomean / -0.0944% (47/103 faster; mean delta -0.1645%, median |delta| 0.0578%, 92/103 within ±1%, 96/103 within ±2%; other 102 rows -0.0016% / +0.0617% neutral; `string/find` -17.62%; all 103 checksums identical; both 322 traces / 0 aborts per report, all 24 per-file rows identical) |
| ... same phase | 12-assertion regression / deterministic `-jv` / `-jdump=i` / allocator probe | passes candidate, clean HEAD and upstream; identical string `-jv` (8 traces / 0 aborts) and checksums; normalized 287-line `-jdump=i` identical; no allocation/GC code changed; 154 regression files |
| inline plain `%.Nf` writer with `lj_strfmt_wint_core()` in `lj_strfmt_num.c` (ph143, targeted) | `buffer/putf`, `string/format` (15 interleaved pairs) | **-14.89%**, **-2.29%** medians (paired median -14.91%, -1.59%; 15/15 pairs faster each; 11.391->9.695, 10.126->9.894 ms; checksums matching; neutral buffer/string/conversion controls) |
| ... same phase | full-suite geomean / totals | -0.5362% per-row median geomean / -0.5275% (56/103 faster; mean delta -0.4955%, median |delta| 0.0720%, 94/103 within ±1%, 97/103 within ±2%; `buffer/putf` -14.95%, `string/format` -3.42%; excluding targets plus noisy conversion rows the other 99 rows -0.0120% / -0.0340% neutral; all 103 checksums identical; both 324 traces / 1 known retried abort per report, all 24 per-file rows identical) |
| ... same phase | 22-assertion regression / deterministic `-jv` / `-jdump=i` / allocator probe | passes candidate, clean HEAD and upstream; identical buffer/string `-jv` (21/0 and 8/0) and checksums; normalized 931/287-line `-jdump=i` identical; no allocation/GC code changed; 156 regression files |
| x64 8-byte word paths for `string.lower`/`upper`/`reverse` in `lj_buf.c` (ph144, targeted) | `strops/lower`, `strops/upper`, `strops/reverse` (15 interleaved pairs) | **-2.80%**, **-3.08%**, **-4.59%** medians (paired median -2.81%, -3.08%, -4.59%; 15/15 pairs faster each; 10.207->9.921, 10.182->9.868, 9.714->9.268 ms; checksums matching) |
| ... same phase | full-suite geomean / totals | +0.0444% per-row median geomean / +0.0470% (46/103 faster; mean delta +0.0577%, median |delta| 0.0911%, 94/103 within ±1%, 96/103 within ±2%; `strops/lower` -2.77%, `strops/upper` -2.99%, `strops/reverse` -4.43%; excluding targets plus layout-sensitive `cdata/divmod` +14.19% the other 99 rows +0.0170% / +0.0105% neutral; all 103 checksums identical; both builds 321/2-or-323/6 known retried `algorithms.lua` helper attempts per report, 23/24 per-file rows identical in rounds 1, 3 and 5 and 24/24 in rounds 2 and 4) |
| ... same phase | 387-assertion regression / deterministic `-jv` / `-jdump=i` / `-joff` | passes candidate, clean HEAD and upstream; identical `strops.lua` `-jv` (3 traces / 0 aborts) and checksums; normalized 234-line `-jdump=i` identical; matching `-joff` checksums; no allocation/GC code changed; 157 regression files |
| inline JIT array-part traversal for `ITERN` in `lj_record.c` (ph145, targeted) | `iter/pairs` (15 interleaved pairs) | **-42.51%** median (paired median -42.53%; 15/15 pairs faster; range -42.71%..-42.00%; 17.567->10.100 ms; checksum matching; neutral `iter/next` +0.08%, `iter/ipairs` -0.10%) |
| ... same phase | full-suite geomean / totals | -0.6291% per-row median geomean / -0.4908% (54/103 faster; mean delta -0.4968%, median |delta| 0.0849%, 98/103 within ±1%, 101/103 within ±2%; `iter/pairs` -42.60% at 17.567->10.083 ms; excluding it the other 102 rows -0.0929% / -0.0457%, and excluding layout-sensitive `cdata/divmod` too +0.0375% / +0.0528% neutral; all 103 checksums identical; baseline 322 traces / 0 aborts vs candidate 323 / 0 every report, differing only `iter.lua` 13/0 -> 14/0) |
| ... same phase | 36-assertion regression / deterministic `-jv` / `-jdump=i` / `-joff` / allocator probe | passes candidate, clean HEAD and upstream; iter `-jv` 14/0 vs baseline 13/0 (new boundary/value-guard side trace) and matching checksums; normalized `-jdump=i` differs only in trace-4 inline `ALOAD` replacing `lj_vm_next` + side-trace renumbering; JIT/`-joff` sums and GC-stopped churn identical; 158 regression files |
| narrowed integral numeric modulo divisors (ph146, targeted) | `raw/access`, `table/reuse`, `math/sqrt`, `raw/equal`, `strfast/char`, `algorithms/matmul`, `cdata/tonumber` (15 interleaved pairs) | **-45.97%**, **-45.55%**, **-41.65%**, **-19.52%**, **-5.76%**, **-1.09%**, **-0.24%** medians (all 15/15 pairs faster; 19.786->10.691, 22.566->12.288, 21.369->12.468, 16.247->13.075, 7.642->7.202, 9.655->9.550, 24.855->24.796 ms; checksums matching; layout-noise `math/pow` +17.08% and `math/ldexp` +1.37% on identical IR) |
| ... same phase | full-suite geomean / totals | -1.8916% per-row median geomean / -2.3117% (60/103 faster; mean delta -1.4627%, median |delta| 0.0605%, 93/103 within ±1%, 96/103 within ±2%; `raw/access` -45.92%, `table/reuse` -45.67%, `math/sqrt` -41.67%, `raw/equal` -19.58%, `strfast/char` -5.67%, `algorithms/matmul` -1.28%, `cdata/tonumber` -0.24%; excluding those 7 targets the other 96 rows +0.0922% / +0.0799%, and excluding noisy `math/ldexp`/`math/pow`/`strfast/sub` too -0.0384% / -0.0614% neutral; all 103 checksums identical; baseline 323 traces / 0 aborts vs candidate 325 / 0 every round, differing only `cdata.lua` 6/0 -> 8/0) |
| ... same phase | 104-assertion regression / deterministic `-jv` / `-jdump=i` / semantic fuzzer | passes candidate; fails clean HEAD IR-contract assertion as intended; `-jv` matches 23/24 files (only `cdata.lua` 6/0 -> 8/0); normalized `-jdump=i` differs only in `algorithms.lua`, `cdata.lua`, `math.lua`, `raw.lua`, `strfast.lua`, `table.lua`; semantic modulo fuzzer passes; 159 regression files |
| folded single in-range negative-index `string.byte` endpoint guards (ph147, targeted) | `strfast/byte_neg`, `fmt/char` (15 interleaved pairs) | **-15.23%**, -0.52% medians (paired median -15.01%; 15/15 faster on target; 26.844->22.757 ms; checksums matching; `fmt/char` 7/15 noisy, neutral `strfast.lua` controls within ±0.93%) |
| ... same phase | full-suite geomean / totals | -0.5333% per-row median geomean / -0.6504% totals (59/103 faster; mean delta -0.4929%, median |delta| 1.1204%, 43/103 within ±1%, 84/103 within ±2%; all 103 checksums identical; both 325 traces / 0 aborts every round, all 24 per-file rows identical) |
| ... same phase | 43-assertion regression / deterministic `-jv` / `-jdump=i` / `-joff` | passes candidate, fails clean HEAD IR-contract assertion as intended; JIT/`-joff` parity; normalized `-jdump=i` replaces `NEG`/`LT`/`SUB`/`ADD`/`GE`/`SUBOV`/`EQ` with `SUB`/`ULT` in `strfast.lua` and `fmt.lua`; 160 regression files |
| direct precision-padded `%x`/`%X` emission in `lj_strfmt_putfxint()` (ph148, targeted) | `bit/hex`, `bit64/tohex` (15 interleaved pairs) | **-5.00%**, **-6.58%** medians (paired median -4.99%, -6.22%; 15/15 and 13/15 faster; 14.235->13.523, 15.936->14.888 ms; checksums matching; neutral bit controls within 0.13%) |
| ... same phase | full-suite geomean / totals | -0.2220% per-row median geomean / -0.1732% totals (48/103 faster; mean delta -0.2119%, median |delta| 0.0978%, 95/103 within ±1%, 97/103 within ±2%; `bit/hex` -9.29%, `bit64/tohex` -6.88%; excluding targets the other 101 rows -0.0595% / -0.0455% neutral; all 103 checksums identical; both 324 traces / 0 aborts every report, all 24 per-file rows identical) |
| ... same phase | 26-assertion regression / deterministic `-jv` / `-jdump=i` / `-joff` | passes candidate, clean HEAD and upstream; JIT/`-joff` checksum parity; normalized `-jdump=i` identical on 23/24 files (`conv.lua` nondeterministic on both builds); 161 regression files |
| guarded inline `string.buffer:reserve()` fast path (ph149, targeted) | `buffer/reserve` (15 interleaved pairs) | **-28.00%** median (paired median -28.30%; 15/15 faster; 23.498->16.919 ms; checksums matching; neutral other `buffer.lua` rows except noisy `buffer/set` -2.63% with one baseline outlier pair) |
| ... same phase | full-suite geomean / totals | -0.3061% per-row median geomean / -0.3309% totals (52/103 faster; mean delta -0.2623%, median |delta| 0.0647%, 100/103 within ±1%, 102/103 within ±2%; `buffer/reserve` -27.09% at 23.512->17.142 ms; excluding it the other 102 rows +0.0002% / +0.0020% neutral; all 103 checksums identical; baseline 325 traces / 0 aborts vs candidate 328 / 0 every round, differing only `buffer.lua` 21/0 -> 24/0) |
| ... same phase | 40-assertion regression / deterministic `-jv` / `-jdump=i` / `-joff` / allocator probe | passes candidate, clean HEAD and upstream for behavior; fails clean HEAD IR-contract assertion as intended; inline `SUB`/`CONV`/`UGE` + `USE` keeps `BUFHDR WRITE` live and removes four `CALLS lj_bufx_more` in focused probe; JIT/`-joff` checksums identical on all 103 benchmarks; GC-stopped JIT delta 16.484 vs 17.102 KB and identical 363.906 KB `-joff`; 162 regression files |
| fold `#tostring(int)` to a decimal-length helper in `lj_strfmt.c`/`lj_opt_fold.c` (ph151, targeted) | `conv/tostring` (31 interleaved pairs) | **-95.34%** median (paired median -95.33%; 31/31 pairs faster; 10.552->0.492 ms; range -95.54%..-94.97%; neutral `conv/tonumber` -0.38% paired and `conv/tostring_kinds` +0.46% paired; checksums matching) |
| ... same phase | full-suite geomean / totals | -2.8558% per-row median geomean / -0.5931% totals (51/103 faster; mean delta -0.8625%, median |delta| 0.0738%, 98/103 within ±1%, 102/103 within ±2%; `conv/tostring` -95.25% at 10.533->0.500 ms; excluding it the other 102 rows +0.0621% / +0.0291% neutral, paired geomean +0.1514%; all 103 checksums identical; 328 traces / 0 aborts every round on both builds, all 24 per-file rows identical) |
| ... same phase | 61-assertion regression / deterministic `-jv` / `-jdump=i` / `-joff` / allocator probe | passes candidate; JIT/`-joff` checksums identical on all 103 benchmarks; raw `bench/conv.lua` `-jv` identical (6 traces / 0 aborts); trace 1 `-jdump=+rs` 27 IR lines / 360 B mcode / 2 `TOSTR` -> 25 IR lines / 233 B / 0 `TOSTR` with `CALLN lj_strfmt_int_len`; GC-stopped JIT growth 1021.250 KB -> 0.000 KB while `-joff` stays 1021.250 KB; 164 regression files |
| fold width/precision `%s` and `%q` buffer-chain lengths in `lj_strfmt.c`/`lj_opt_fold.c` (ph152, targeted) | `fmt/str` (31 interleaved pairs) | **-76.40%** median (paired median -76.40%; 31/31 pairs faster; 15.172->3.580 ms; range -84.69%..-75.46%; neutral `fmt/int` -0.45% and `fmt/char` +0.07%; checksums matching) |
| ... same phase | full-suite geomean / totals | -1.4330% per-row median geomean / -0.6593% totals (48/103 faster; mean delta -0.7817%, median |delta| 0.0804%, 97/103 within ±1%, 101/103 within ±2%; `fmt/str` -76.39% at 15.180->3.584 ms; excluding it the other 102 rows -0.0423% / -0.0428% neutral, paired geomean -0.0207%; all 103 checksums identical; 328 traces / 0 aborts every round on both builds, all 24 per-file rows identical) |
| ... same phase | 391-assertion regression / deterministic `-jv` / `-jdump=+rs` / `-joff` / allocator probe | passes candidate; JIT/`-joff` checksums identical on all 103 benchmarks; raw `bench/fmt.lua` `-jv` identical (6 traces / 0 aborts); trace 3 `-jdump=+rs` 1013 B mcode / 2 `BUFHDR`, 8 `BUFPUT`, 6 `CALLL`, 2 `BUFSTR` -> 792 B / none of those, 2 `CALLN lj_strfmt_quoted_len`, 4 `MAX`, 2 `LE` guards, 6 `str.len` `FLOAD`s; GC-stopped JIT growth 540.449 KB -> 0.000 KB while `-joff` stays 412.449 KB; 165 regression files |
| fold `lj_strfmt_putfxint()` decimal/hex buffer-chain lengths and bytes in `lj_strfmt.c`/`lj_opt_fold.c` (ph153, targeted) | `fmt/int`, `bit/hex`, `bit64/tohex` (31 interleaved pairs) | **-96.76%**, **-93.72%**, **-94.98%** medians (paired median -96.73%, -93.71%, -94.97%; 31/31 pairs faster each; 13.785->0.447, 13.634->0.856, 14.918->0.749 ms; neutral `fmt/str` +1.48% paired, `fmt/char` +0.50% paired, bit/bit64 controls within ±0.05% paired; checksums matching) |
| ... same phase | full-suite geomean / totals | -8.5126% per-row median geomean / -2.1442% totals (58/103 faster; mean delta -2.7765%, median |delta| 12.5280%, 97/103 within ±1%, 100/103 within ±2%; `fmt/int` -96.75% at 13.743->0.447 ms, `bit/hex` -93.63% at 13.415->0.855 ms, `bit64/tohex` -94.91% at 14.728->0.750 ms; excluding those three rows the other 100 rows -0.0076% / -0.0242% neutral, paired geomean +0.0250%; all 103 checksums identical; 328 traces / 0 aborts every round on both builds, all 24 per-file rows identical; incremental vs `9bc3ed7` `fmt/int` -50.66%, 15/15 pairs faster) |
| ... same phase | 411-assertion regression / deterministic `-jv` / `-jdump=+rs` / `-joff` / allocator probe | passes candidate; JIT/`-joff` checksums identical on all 103 benchmarks; raw `bench/fmt.lua` `-jv` identical (6 traces / 0 aborts); trace 1 `-jdump=+rs` 577 B mcode / 60 IR lines / 2 `BUFHDR`, 4 `BUFPUT`, 2 `BUFSTR`, 6 `CALLL` -> 345 B / 54 lines / none of those, 2 `CALLN lj_strfmt_hex_len`, 2 `ULE` guards, 10 `ADD`s; GC-stopped JIT growth 387.102 KB -> 0.000 KB while `-joff` stays 387.102 KB; 166 regression files |
| short-string copy + recycling (ph47-49) + intern cache (ph66) + intern split (ph81) | `buffer/get`, `buffer/set` | -48.0%, -40.6% |
| ... same phases + dense concat fast path (ph63) + intern cache (ph66) + intern split (ph81) | `strfast/sub`, `string/concat` | -36.7%, -42.4% |
| out-of-line G14 fast paths (ph44b) | `buffer/putf` | +45.9% -> -24.6% |
| batched `%q` escape emission (ph121, targeted) | `qbench` `%q`, `fmt/str` | -15.56%, -6.51% |
| two-digit writers (ph45) | `string/format`, `buffer/put` | -46.2%, -16.0% |
| inline short-string copy (ph47, vs phase 46) | `buffer/put` | -5.6% |
| ... same copy, no libc call for <=32-byte payloads | `table/concat_bounds` | -4.4% |
| ... same copy | `fmt/int`, `string/format` | -3.1%, -3.1% |
| adaptive pool budget + peak-gated shrink (ph48, vs phase 47) | macro JSON/inspect churn | -13.6% |
| ... intern table, same macro run | 384 -> 7 resizes, 1.89M -> 16K rehashes | -99.1% |
| ... short-string pool, same macro run | allocator misses 15.6% -> 1.1% | -93.4% |
| inline short-key hash (ph49, vs phase 48) | C interning, 1..8 byte keys | -15.1% |
| ... same inlining | macro JSON/keyed/tostr/tokenize | -1.9% |
| ... same inlining | string-heavy subset (38 benchmarks) | -1.3% |
| constant int `%` fold (ph50, vs phase 49) | `ffi/copy_str`, `math/ldexp` | -64.9%, -64.0% |
| ... same fold | `bit/shift`, `math/clamp` | -51.3%, -50.3% |
| ... same fold | `ffi/fill`, `buffer/reserve` | -22.1%, -28.4% |
| ... same fold, full suite | 103-benchmark geomean / totals | -3.66%, -2.68% |
| three-op positive-divisor fixup (ph50, vs `ac98c26`) | pure `i % k`, 30M iterations | -10.7% |
| ... same fixup | 39-benchmark modulo subset | -1.62% |
| compiled bracket classes (ph51, vs phase 50) | `gsub [%d]+`, 156 KB text | -59.2% |
| ... same phase | `gmatch [%d]+` | -56.4% |
| ... same phase | `gsub`/`gmatch [%a_][%w_]*` | -33.6%, -33.9% |
| ... same phase | `gmatch [0-9a-f]+`, `find` loop | -17.6%, -5.6% |
| ... same phase, full suite | 103-benchmark geomean / totals | -0.32%, -0.42% |
| contiguous short-string chunks (ph52, vs phase 51) | `iter/next` | -12.0% |
| ... same phase | `iter/pairs`, `iter/ipairs` | -0.3%, -0.1% |
| ... same phase, full suite | 103-benchmark geomean / totals | +0.21%/+0.71%, +0.08%/+0.58% (neutral) |
| upvalue-free closure + safe UCLO recording (ph53, vs `1ac8fc7`) | macro workload, paired median | -7.47% (mean -5.90%) |
| ... same phase | direct callback probe | 9 `NYI FNEW` aborts -> 1 loop trace, 0 aborts |
| ... same phase | macro `-jv`, five fresh runs | FNEW aborts 23-32 -> 3; 0 blacklists |
| ... same phase, full suite | 103-benchmark geomean / totals | +0.15% / +0.07% (neutral) |
| internalized `table.sort` (ph54, vs `3cdfc32`) | `algorithms/comparator_sort` | -59.8% |
| ... same phase | default string / explicit comparator sorts | -47.0%, -57.7% |
| ... same phase | mixed macro workload, paired median | -26.65% (mean -26.84%) |
| ... same phase, full suite | 103-benchmark geomean / totals | -1.041% / -0.701% |
| inline sparse hash >8B + 32B compare (ph55, vs `7219fc9`) | full suite / string-heavy subset | -0.150% / -0.529% |
| ... same phase | `table/concat_bounds`, `fmt/str` | -8.2%, -3.8% |
| two-digit decimal + byte-pair hex int formatting (ph56, vs `7ed4d05`) | `fmt/int` | -4.27% |
| ... same phase | macro `%06d:%s:%.2f:%x` row | -4.93% |
| ... same phase | five-`putfxint` fixed-width/hex row | -14.00% |
| ... same phase, full suite | 103-benchmark geomean / totals | -0.01% mean / +0.11% median (neutral) |
| inline dead-string recycling in the string sweep (ph57, vs `6400e80`) | short-string churn, paired median | -4.07% (mean -4.18%) |
| ... same phase | macro JSON/keyed/tostr/tokenize | -1.48% (mean -1.33%) |
| ... same phase | `conv/tostring`, `fmt/int`, `bit/hex` | -4.8%, -4.4%, -4.3% |
| ... same phase, full suite | 103-benchmark geomean / totals | -0.30% / -0.14% (neutral) |
| cached pattern prefixes + inline capture stack check (ph58, vs `f60dd07`) | `pattern/gmatch`, `pattern/match` | -3.45%, -2.11% |
| ... same phase, full suite | 103-benchmark geomean / totals | +0.42% / +0.47% (neutral drift; pattern rows -1.4%..-2.8%) |
| COW/self-set fast paths in `buffer:set` (ph59, vs `1744206`) | `buffer/set` | -12.11% (full suite -14.81%) |
| ... same phase, full suite | 103-benchmark geomean / totals | -0.238% / -0.276% |
| per-table `#t` border hint (ph60, vs `9acbfe3`) | `table/insert_remove` | -76.60% |
| ... same phase, full suite | 103-benchmark geomean / totals | -1.364% / -0.875% |
| batched chain sweep without per-chain budget tests (ph61, vs `74bacad`) | GC churn, 100k interned strings | -8.36% |
| ... same phase | 100k live keys + churn sweep | -10.46% |
| ... same phase | short-string churn (`churn57`) | -3.73% |
| ... same phase, full suite | 103-benchmark geomean / totals | +0.03% / -0.04% (neutral) |
| compiled class descriptors for single tests, min-expand, default items and `%f` (ph62, vs phase 61) | `gsub [%a]` single, `%a` single, `%A` single | -40.66%, -28.60%, -77.37% |
| ... same phase | anchored `%D`, `%W` runs, bracket `+` runs | -82.81%, -45.03%, -31.79% |
| ... same phase | `%f[%a]` start scan, full suite | -50.71%, -0.047% geomean / -0.029% totals (neutral) |
| ... same phase, full suite | `pattern/gsub`, `pattern/gmatch` | -5.1%, -4.6% |
| dense-array `table.concat` fast path (ph63, vs phase 62) | `string/concat` | -14.73% |
| ... same phase | `table/concat_bounds`, `table/concat_num` | -34.28%, -27.20% |
| ... same phase | `table/concat_sepnum` | -35.18% |
| ... same phase, full suite | 103-benchmark geomean / totals | -1.288% / -0.889% (other 99 rows -0.005%, neutral) |
| prefetched GC sweep linked lists (ph64, vs phase 63 + part 1 of GC task) | 9-workload focused GC set | -5.67% geomean (8/9 faster) |
| ... same phase | small live/dead tables, mixed string/table churn | -7.59%, -8.37% |
| ... same phase | interned-string churn, weak-value collect, garbage sweep | -8.09%, -7.28%, -5.96% |
| ... same phase, full suite | 103-benchmark geomean / totals | -0.068% / -0.134% (neutral) |
| pattern call-setup cache + gsub replacement setup hoist (ph65, vs `4fcb462`) | `pattern/gsub` | -8.83% targeted (-8.04% full suite) |
| ... same phase | `pattern/gmatch`, `pattern/match` | +0.67%, +2.05% (layout drift) |
| ... same phase | `-jv bench/pattern.lua` | 14 traces / 0 aborts, identical to base |
| ... same phase, full suite | 103-benchmark geomean / totals | -0.114% / -0.138% (neutral) |
| direct-mapped intern hit cache, signature-indexed pointer slots (ph66, vs `6e4ed95`) | full suite | -1.506% geomean / -1.598% totals |
| ... same phase | `buffer/get`, `buffer/set`, `strfast/sub` | -21.74%, -14.26%, -13.27% |
| ... same phase | `strfast/char`, `ffi/string`, `fmt/char` | -11.10%, -9.97%, -8.81% |
| ... same phase | `table/hash_sum`, `string/concat`, `fmt/str` | -6.66%, -5.81%, -3.02% |
| ... same phase | 24-file `-jv` / 103 checksums / normalized `-jdump=i` | 304 traces, 0 aborts; identical |
| direct local-upvalue resolution for FNEW closures (ph67, vs `3e8203b`) | non-escaping local-capture probe, 20M | -92.04% (paired median, 10/10) |
| ... same phase | captured-local read probe, 20M | -96.10% |
| ... same phase | escaping table callbacks probes | -1.24%, -1.53% |
| ... same phase | `localcap` `-jdump=i` / `-jv` probe | 2 `CALLA newL` + 2 `UREFO` guards -> 0; 4 traces, 0 aborts |
| ... same phase, full suite | 103-benchmark geomean / totals | +0.056% / +0.029% (neutral) |
| table-insertion main-node reuse (ph68, vs `85d45e1`) | `keys.lua` string-key insert, paired median | -1.76% (faster 8/9) |
| ... same phase, full suite | 103-benchmark geomean / totals | -0.102% / -0.151% (neutral) |
| digit-group reverse decimal writers (ph69, vs `4e94da0`) | 64-bit `%020u`/`%d` cdata row | -10.76% (paired -10.64%, 14/15) |
| ... same phase | 32-bit 7-8 / 9-10 digit `%010u` rows | -2.75%, -2.66% (15/15 each) |
| ... same phase | mixed six-`putfxint` / macro format row | -0.55% / +0.14% (neutral) |
| ... same phase, full suite | 103-benchmark geomean / totals | -0.058% / -0.089% (neutral) |
| prefetched next-group string-sweep chain heads + unchanged-head skip (ph70, vs `c84061e`) | gcprobe (120k live intern keys, 200 full collects) | -12.82% (paired -12.30%, 12/12) |
| ... same phase | macro JSON/keyed/string workload | -0.95% (paired -1.17%, 7/10) |
| ... same phase | sparse/dense sweep and weak-table invariants | 51-assertion regression, `-jdump=i` identical |
| ... same phase, full suite | 103-benchmark geomean / totals | +0.019% / -0.036% (neutral) |
| primary-only intern chain walk gated on `g->str.second` (ph71, vs `49af754`) | macro JSON/keyed/string workload | -0.91% (paired -0.78%, mean -1.22%, 16/24; 12-pair run -2.02%) |
| ... same phase | secondary-chain rehash + resize transitions | 893-assertion regression, `-jdump=i` identical |
| ... same phase, full suite | 103-benchmark geomean / totals | +0.139% / +0.162% (neutral) |
| allocator free fast path + split consolidation helpers (ph72, vs `b809e7b`) | isolated small C frees / forward merges | -8.30% / -22.00% (11/11 each) |
| ... same phase | sole same-treebin large forward merges (cbench6) | -18.06% (11/11) |
| ... same phase | macro workload, paired median | -1.64% direct / -0.88% exact-`.text` (11/16, 9/16) |
| ... same phase, full suite | 103-benchmark geomean / totals | +0.049% / -0.064% (neutral) |
| split `lj_str_new()` miss path out of line (ph73, vs `29da702`) | `strfast/sub`, `buffer/get`, `buffer/set` (full-suite medians) | -7.8%, -6.3%, -5.3% (all 3 rounds faster) |
| ... same phase | macro workload / pure intern probes | +1.34%, -0.27%, +0.58% / +0.23% hit, +1.88% miss |
| ... same phase | `-jv` suite / normalized `-jdump=i` / 2094-assertion regression | 304 traces, 0 aborts; 507-line diff identical; 81 regression files |
| ... same phase, full suite | 103-benchmark geomean / totals | +0.155% med-of-three / +0.052% (neutral; rounds +0.009%..+0.052%) |
| cache `lj_str_haspattern()` in `GCstr.hashalg` + byte table (ph74, vs `46065fa`) | macro JSON encode/decode, paired median | -3.78% (17/21; 21-pair median -5.91%) |
| ... same phase | `jit.off` fixed/pattern `find` probe | -3.84% paired median (9/9) |
| ... same phase | `-jv` suite / normalized `-jdump=i` / 1953-assertion regression | 304 traces, 0 aborts; 537-line diff identical; 82 regression files |
| ... same phase, full suite | 103-benchmark geomean / totals | -0.022% med-of-three / -0.038% (neutral; rounds -0.130%..-0.021%) |
| lean fixed-string `string.find()` leaf + inline arg fast paths (ph75, vs `cc75b69`) | JSON-like token scan macro, paired median | -8.85% (11/11; median -8.66%) |
| ... same phase | fixed `find` probe (`jit.off` / JIT on) | -9.05% (11/11) / neutral (-0.08%, 7/11) |
| ... same phase | pattern `find` probe (JIT on / `jit.off`) | -6.55% (10/11) / -2.82% (11/11) |
| ... same phase | `string.match` probe | -5.06% (11/11) |
| ... same phase | 20,924-case differential fuzz / normalized `-jdump=i` | identical digest `3799725112`; 62-line diff identical |
| ... same phase | `-jv` suite / 80-assertion regression | 304 traces, 0 aborts; 84 regression files |
| ... same phase, full suite | 103-benchmark geomean / totals | -0.185% med-of-three / -0.142% (rounds -0.347%..-0.152%) |
| literal-run matcher loop + long-run `gsub()` fast path (ph76, vs `f9bce83`) | long literal `gsub` probe / capture + `%0` probe | -67.14% / -9.31% (11/11 each) |
| ... same phase | short literal `gsub` controls / short `gmatch` | +0.88%..-2.25% / neutral (paired median -0.41%) |
| ... same phase | 54,650-case long-source differential fuzz / normalized `-jdump=i` | identical 2,381,650-byte output; 36-line diff identical |
| ... same phase | `-jv` suite / 46-assertion regression | 304 traces, 0 aborts; 86 regression files |
| ... same phase, full suite | 103-benchmark geomean / totals | -0.103% med-of-five / -0.042% (rounds -0.314%..+3.615%; 93/103 within ±1%) |
| allocator smallbin/dv split + lean large-treebin merge checks (ph77, vs `de3c04e`) | macro tables workload, paired median | -0.881% (19/20; cumulative vs pre-WIP -1.531%, 17/20) |
| ... same phase | aligned C `forward_large` / pfree | -0.111% total / -1.895% pfree (15 pairs, layout-sensitive) |
| ... same phase | `-jv` suite / allocator regression | 304 traces, 0 aborts; 2 tests pass, ASan clean; 86 regression files |
| ... same phase, full suite | 103-benchmark geomean / totals | -0.160% med-of-five / -0.196% (rounds +0.045%, -0.372%, -0.234%, +0.081%, -0.062%; 97/103 within ±1%) |
| O(1) capture tracking with pending/prevcap chain (ph78, vs `962bb24`) | `pattern/gmatch`, `pattern/gsub` (full suite) | -4.71%, -3.55% |
| ... same phase, targeted `pattern.lua` | `gmatch`, `gsub`, `match` | -4.37%, -2.54%, +1.17% |
| ... same phase | 33-assertion capture regression / normalized `-jdump=i` | passes both builds; 42-line diff identical; 87 regression files |
| ... same phase, full suite | 103-benchmark geomean / totals | -0.053% med-of-three / -0.001% (rounds -0.039%, +0.078%, -0.126%; 97/103 within ±1%) |
| reduce `match()` per-call overhead: tail fast paths, literal pre-dispatch, class dispatch (ph79, vs `462f983`) | targeted `pattern.lua`: `gmatch`, `gsub`, `match` | -2.20%, -4.05%, -2.32% med-delta (paired -2.54%, -3.10%, -1.47%; 7/7, 7/7, 6/7) |
| ... same phase | full-suite `pattern/gmatch`, `gsub`, `match` | -1.81%, -3.21%, -1.62% |
| ... same phase | 45-assertion regression / 80,222-case differential fuzz / normalized `-jdump=i` | passes both builds; identical output; 143-line diff identical; 88 regression files |
| ... same phase, full suite | 103-benchmark geomean / totals | -0.474% med-of-three / -0.425% (rounds +0.273%, -1.349%, -0.581%; 66/103 within ±1%) |
| word-wise `string.lower`/`upper`/`reverse` with 4-byte stores matching intern loads (ph80, vs `fdaa568`) | `strops/lower`, `strops/upper`, `strops/reverse` | -49.93%, -50.18%, -50.30% (paired medians -49.92%, -50.12%, -50.28%; 5/5 each) |
| ... same phase | full-suite `strops/lower`, `strops/upper`, `strops/reverse` | -49.81%, -49.91%, -50.54% |
| ... same phase | 422-assertion transform regression / normalized `-jdump=i` / `-jv` | passes both builds; 117-line diff identical; 304 traces, 0 aborts; 90 regression files |
| ... same phase, full suite | 103-benchmark geomean / totals | -1.991% med-of-three / -1.634% (rounds -1.885%, -2.071%, -2.118%; 91/103 within ±1%) |
| specialized intern hit/miss paths + direct GC rescue check (ph81, vs `bd61a77` and `189c4a3`) | `strfast/char` (7-file targeted, 5 pairs) | -6.84% (paired median -7.12%; 5/5) |
| ... same phase | full-suite `buffer/set`, `string/concat`, `buffer/get` | -12.66%, -10.46%, -9.48% |
| ... same phase | full-suite `table/hash_sum`, `pattern/match`, `pattern/gmatch` | -7.35%, -6.14%, -5.60% |
| ... same phase | 2,556-assertion GC-rescue regression / normalized `-jdump=i` / `-jv` | passes; 13 trace lines / 0 aborts; 92 regression files |
| ... same phase, full suite | 103-benchmark geomean / totals | -0.206% med-of-three / -0.201% (rounds -0.764%, -0.012%, -0.365%; 66/103 within ±1%) |
| inline small-table hash nodes + lean lifecycle free/dup (ph82, vs `5891110`) | `tnew4`, `hashshape1..4`, `tablesexact` | -27.2%, -25.5%..-24.6%, -14.4% (7 interleaved runs) |
| ... same phase | `tables`, `tabchurn`, `hs16` | -6.5%, -6.2%, -5.5% |
| ... same phase | 897-assertion lifecycle regression / normalized `-jdump=i` / `-jv` | passes; 143-line diff identical; 24 traces, 0 aborts; 93 regression files |
| ... same phase, full suite | 103-benchmark geomean / totals | +0.208% med-of-three / +0.072% (neutral; rounds +0.190%, +0.330%, +0.248%; 91/103 within ±1%) |
| lean GC sweep/mark: local gray head, pointer loops, early hot prefetch (ph83, vs `3a56b11`) | 8 GC-focused macros, paired median | -3.869% geomean (all faster, -0.59%..-5.74%; `json` -5.74%, `mark_arr` -4.81%, `tables` -4.72%) |
| ... same phase | 416-assertion regression / deterministic `-jv` / normalized `-jdump=i` | passes both builds; 5 traces / 0 aborts; 166-line diff identical; 94 regression files |
| ... same phase, full suite | 103-benchmark geomean / totals | -0.074% med-of-five / -0.017% (neutral; rounds +3.634%..-2.371%; 52/103 within ±1%) |
| word-wise compiled-class scans: SSE2/SWAR ranges + scalar prefix/fallback (ph85, vs `6be7a34`) | 40-row targeted macro set, median geomean | -45.05% (38/40 faster; long runs/misses -46%..-86%) |
| ... same phase | full-suite `pattern/gmatch`, `pattern/gsub`, `pattern/match` | -4.20%, -4.03%, -2.06% |
| ... same phase | 3364-assertion matrix regression / normalized `-jv` / `-jdump=i` | passes candidate, HEAD and upstream; 59 traces / 0 aborts; 777-line diff identical; 96 regression files |
| ... same phase, full suite | 103-benchmark geomean / totals | -0.231% med-of-three / -0.131% (rounds -0.310%, -0.303%, -0.076%; 90/103 within ±1%) |
| shared inline digit writer + short `lj_buf_putstr` copy (ph86, vs `d49040b`) | `fmt/str`, `buffer/putf` | -21.66%, -12.30% |
| ... same phase | full-suite `string/concat`, `string/format`, `table/hash_sum` | -4.97%, -4.08%, -1.98% |
| ... same phase | 331-assertion regression / normalized `-jv` / `-jdump=i` | passes both builds; 1 trace / 0 aborts; 205-line diff identical; 97 regression files |
| ... same phase, full suite | 103-benchmark geomean / totals | -0.511% five-round median / -0.445% (rounds -0.498%, -0.526%, -0.518%, -0.430%, -0.654%; 93/103 within ±1%) |
| out-of-line non-greedy `min_expand()` reduces `match()` frame (ph87, vs `91b191d`) | `pattern/gsub`, `pattern/gmatch` | -3.95%, -2.43% (targeted 5-round suite -3.39%, -2.15%) |
| ... same phase | targeted text macro tokenize / non-greedy gsub | -9.55% / -2.96% |
| ... same phase | 44-assertion regression / 14,976-record fuzz / normalized `-jv` / `-jdump=i` | passes both builds; identical hash/output; 8 trace lines / 0 aborts; 136-line diff identical; 99 regression files |
| ... same phase, full suite | 103-benchmark geomean / totals | -0.057% med-of-five / -0.020% (rounds -0.010%, -0.073%, -0.061%, -0.000%, -0.221%; 99/103 within ±1%) |
| packed intern hit-cache slot: low 16-bit tag + 48-bit pointer, one hash product for index/tag (ph88, vs `e60f7d6`) | full suite | -0.215% med-of-five / -0.159% (all five rounds negative; 88/103 within ±1%) |
| ... same phase | persistent hit-cache macro short / medium / long keys | -1.50%, -2.27%, -0.27% medians (paired -1.23%, -1.41%, -0.61%; 4/5 faster each) |
| ... same phase | full-suite `strfast/sub`, `buffer/set`, `bit/hex`, `fmt/char` | -3.92%, -3.01%, -2.21%, -2.06% |
| ... same phase | 1,649-assertion packed-tag regression / normalized `-jv` / `-jdump=i` / allocator probe | passes both builds; 17 trace lines / 0 aborts; 853-line diff identical; 100 regression files |
| single-class pattern leaf: cached `GCstr` class bit + lean find class entry (ph89, vs `98eef29`) | 18-row class macro set | -3.879% geomean (9 pairs; JSON/text macros -10.97%/-14.72%, bracket find loop -12.68%) |
| ... same phase | full-suite `pattern/gmatch`, `pattern/match`, `string/find` | +0.68%, +0.28%, -0.04% (suite neutral overall: +0.039% geomean / +0.048% totals) |
| ... same phase | targeted `pattern.lua` / `string.lua` | +0.226% / +0.070% (neutral; suite rows use captures/quantifiers or plain find) |
| ... same phase | 866-assertion regression / 7,152-case fuzz / `-jv` / `-jdump=i` | passes both builds; identical digest/output; 8 traces / 0 aborts; 90-line diff identical; 100 regression files |
| branchless short-string tail compare in `lj_str_cmp()` (ph91, vs `6c52457`) | `shortmix` / `sortstr` / `tokenparse` macros | -5.07% / -9.70% / -10.47% (4-row geomean -6.14%; all-prefix `strcmp` +1.10% inside spread) |
| ... same phase | full-suite geomean / totals | -0.049% med-of-five / -0.070% (neutral; rounds +0.605%..-1.898%; 88/103 within ±1%) |
| ... same phase | 14-assertion regression / deterministic `-jv` / `-jdump=i` | passes both builds; 10 traces / 0 aborts; 223-line diff identical except 4-byte `-jdump` GC count; 101 regression files |
| capture-close retry fast path in `expand_capture_close()` (ph92, vs `d935160`) | `backtrack_us` / `gsub_capture_retry` / `gsub_literal_tail` / `json_fields` macros | -17.68% / -27.07% / -19.84% / -6.45% (4-row geomean -18.09%; `gmatch_pairs` -1.01%, `nodigit_backtrack` +0.08%) |
| ... same phase | full-suite geomean / totals | -0.20% med-of-five / -0.15% (neutral; rounds -0.098%..+0.169% clean, -5.456%/-1.990% host-drift; 95/103 within ±1%) |
| ... same phase | 31-assertion regression / 45,210-case fuzz / deterministic `-jv` / `-jdump=i` | passes both builds; identical digest/output; 4 traces / 0 aborts; 48-line dump identical; 102 regression files |
| inline empty-main-slot string-key insertion fast path + out-of-line collision/relink/rehash helper (ph93, vs `99cf578`) | `strkey_small` / `strkey_macro` / `json_build` / `fields_macro` / `tablem` macros | -14.69% / -11.63% / -9.08% / -5.01% / -0.62% (9 pairs each; controls -0.22%, -0.48%) |
| ... same phase | full-suite geomean / totals | -0.519% med-of-eight / -0.462% (neutral; rounds +1.998%..-3.894%, +4.191%..-1.483%; 50/103 within ±1%, 84/103 within ±2%) |
| ... same phase | 15-assertion regression / deterministic `-jv` / `-jdump=i` | passes both builds; same acc/output; 11 traces / 0 aborts; 379-line dump identical; 103 regression files |
| Lua-comparator `table.sort` insertion-sort leaves + state-machine tuning (ph94, vs `fdacb44`) | `algorithms/comparator_sort` (standalone `algorithms.lua` A/B) | -22.72% (2.117 -> 1.636 ms; spreads 9.54%/3.06%) |
| ... same phase | full-suite geomean / totals | +0.214% med-of-five / +0.588% (neutral within host/layout drift; target row -19.75%; rounds -0.486%..+0.288%; 72/103 within ±1%, 89/103 within ±2%) |
| ... same phase | upstream cumulative `algorithms/comparator_sort` | -87.3% (1.664 vs 13.101 ms; cumulative row was -60.4%) |
| ... same phase | 15-assertion regression / deterministic `-jv` / `-jdump=i` | passes both builds; same acc/output; 54 traces / 0 aborts; 1358-line normalized dump identical; 104 regression files |
| cached single-class `string.match()` leaf (ph95, vs `1bb03cb`) | parse macro (`c:match("%s")`/`[%a_]`/`%d` tokenizer) | -10.67% (22.937 -> 20.489 ms; spreads 6.4%/5.8%; 9/9 paired runs -6.96%..-14.01%) |
| ... same phase | full-suite geomean / totals | -0.802% med-of-four / -0.820% (neutral; rounds +0.141%..-2.265%; 53/103 within ±1%, 92/103 within ±2%; all 103 checksums and 24-file `-jv` rows identical) |
| ... same phase | 125-assertion regression / deterministic `-jv` / `-jdump=i` | passes both builds; same `acc=144000`; 8 traces / 0 aborts; 144-line normalized dump identical; 105 regression files |
| content-deduplicated compiled pattern-class cache + alias memo (ph96, vs `a85d988`) | repeated-class text macro | -80.22% (116.295 -> 23.008 ms; spreads 4.5%/6.1%) |
| ... same phase | non-repeated controls (`parse_min`, `pat_bench`, `p2`..`p2e`) | -2.46%, -3.17%, -2.11%..-0.17% |
| ... same phase, full suite | 103-benchmark geomean / totals | -0.622% med-of-four / -0.421% (median abs 0.107%; 87/103 within ±1%, 92/103 within ±2%; rounds -0.959%..+0.451%; `pattern/gmatch` -8.67%, `pattern/match` -1.48%, `pattern/gsub` +0.82%) |
| ... same phase | 830-assertion regression / deterministic `-jv` / `-jdump=i` | passes both builds; same output `4488`; 4 traces / 0 aborts; 123-line normalized dump identical; 106 regression files |
| all-string default `table.sort` comparator specialization (ph97, vs `d921d69`) | isolated all-string sort / tokenizer+string-sort macro | -6.41% (27.712 -> 25.936 ms; spreads 5.4%/7.5%) / -2.61% |
| ... same phase | full-suite geomean / totals | -0.009% med-of-four / -0.049% (neutral; rounds -0.235%..+0.202%; 93/103 within ±1%, 101/103 within ±2%) |
| ... same phase | 13-assertion regression / deterministic `-jv` / `-jdump=i` | passes both builds; same output `42258`; 5 traces / 0 aborts; 315-line normalized dump identical; 107 regression files |
| fast-path stock buffer userdata finalization (ph98, vs `3caf271`) | 2.4M / 1M / 400k buffer finalizer macros | -8.14% / -8.05% / -7.17% (table-allocation control +0.03%) |
| ... same phase | full-suite geomean / totals | -0.159% med-of-four / -0.101% (neutral; median abs 0.076%; 97/103 within ±1%, 100/103 within ±2%; all 24 `-jv` rows identical at 321 traces / 0 aborts) |
| ... same phase | 14-assertion regression / deterministic `-jv` / `-jdump=i` | passes both builds; same output; 8 traces / 0 aborts; 218-line normalized dump identical; 108 regression files |
| direct dense-integer array growth in `lj_tab_setinth()`/`lj_tab_newkey()` (ph99, vs `1ea96a0`) | callbacks-style fill / dense 1-based fill macros | -10.00% (90 -> 81 ms) / -15.98% (219 -> 184 ms); sparse +0.86%, string-key +0.00% controls |
| ... same phase | full-suite geomean / totals | -0.063% med-of-four / -0.044% (neutral; rounds +0.013%..+0.188%; median abs 0.079%; 96/103 within ±1%, 100/103 within ±2%; all 24 `-jv` rows identical at 321 traces / 0 aborts) |
| ... same phase | 32-assertion regression / deterministic `-jv` / `-jdump=i` / shape parity | passes both builds; same output `11412`; 10 traces / 0 aborts; 313-line normalized dump identical; 169-line shape dump identical; 109 regression files |
| inline capture result pushes in `push_onecapture()`/`push_captures()` (ph100, vs `4935473`) | capture-heavy `text.lua` / `pattern.lua` match, gsub, gmatch | -5.63% (2.84 -> 2.68 ms) / -2.27%, -1.16%, +0.48% (`parse.lua` -0.87%) |
| ... same phase | full-suite geomean / totals | -0.044% med-of-four / -0.125% (neutral; rounds +0.243%..-0.186%; median abs 0.087%; 90/103 within ±1%, 99/103 within ±2%; all 24 `-jv` rows identical at 321 traces / 0 aborts) |
| ... same phase | 49-assertion regression / deterministic `-jv` / `-jdump=i` | passes both builds; same output `8460`; 64 trace lines / 0 aborts; 1728-line normalized dump identical; 110 regression files |
| inline sid-hashed string-key probe + cached-global string/base-metatable `__index` lookup in `lj_meta_lookup()`/`lj_meta_tget()` via `lj_tab_getstr_fast()` (ph101, vs `92a3b8d`) | `strmeth_interp` string-method lookup macro | -10.21% (110.320 -> 99.058 ms; 9 interleaved pairs; spreads 1.8%/3.7%) |
| ... same phase | full-suite geomean / totals | -0.031% med-of-four / -0.013% (neutral; rounds -0.083%..+0.157%; median abs 0.090%; 101/103 within ±1%, 102/103 within ±2%; all 24 `-jv` rows identical at 321 traces / 0 aborts) |
| ... same phase | 43-assertion regression / deterministic `-jv` / `-jdump=i` | passes both builds; same output `134152`/`300`/`s1`/`s300`; 12 trace lines / 0 aborts; 283-line normalized dump identical; 111 regression files |
| word-wise dense-growth occupancy scan + wide nil fill (ph102, vs `7cb4baf`) | callbacks map/filter / dense 1-based fill / mixed table churn macros | -3.13% (93.999 -> 91.056 ms) / -3.77% (147.289 -> 141.733 ms) / -1.38% (27.788 -> 27.405 ms); 11 interleaved runs each |
| ... same phase | full-suite geomean / totals | +0.058% med-of-four / +0.069% (neutral; rounds -1.345%..+0.972%; median abs 0.106%; 95/103 within ±1%, 100/103 within ±2%; all 24 `-jv` rows identical at 321 traces / 0 aborts) |
| ... same phase | 42-assertion regression / deterministic `-jv` / `-jdump=i` | passes both builds; same output `214493`/`1304650`; 7 trace lines / 0 aborts; 161-line normalized dump identical; 112 regression files |
| lean anchored tokenizer pattern leaf in `string.find()`/`string.match()` (ph103, vs `cc3be46`) | anchored find / match / mixed tokenizer macros | -38.09% (49.685 -> 30.761 ms) / -22.24% (48.403 -> 37.640 ms) / -31.89% (49.374 -> 33.629 ms); 11 interleaved runs each, output checksum `5184000` |
| ... same phase | full-suite geomean / totals | -0.130% med-of-eight / -0.112% (neutral; rounds -1.219%..+3.706% with one host-load outlier; median abs 0.293%; 80/103 within ±1%, 95/103 within ±2%; all 103 checksums identical, 22/24 `-jv` rows identical at 321 traces / 0 aborts per report) |
| ... same phase | 783-assertion regression / deterministic `-jv` / `-jdump=i` | passes both builds; same output `144000 alpha 1 3`; 8 traces / 0 aborts; 101-line normalized dump identical; 113 regression files |
| dedicated class-run `string.gmatch` iterator leaf (ph104, vs `a7c2863`) | `[^,]+` / `%S+` / `%a+` / `%d+` / `%w+` gmatch macros | -32.82% (84.339 -> 56.659 ms) / -41.74% (53.333 -> 31.074 ms) / -33.08% (36.027 -> 24.109 ms) / -24.20% (14.817 -> 11.231 ms) / -41.60% (53.213 -> 31.077 ms); 11 interleaved runs each |
| ... same phase | full-suite geomean / totals | +0.128% median-of-eight round / +0.106% (neutral; per-row medians +0.039% / +0.023%; median abs 0.121%; 94/103 within ±1%, 100/103 within ±2%; all 103 checksums identical, all 24 `-jv` rows identical at 324 traces / 1 retried abort per report on both) |
| ... same phase | 828-assertion regression / deterministic `-jv` / `-jdump=i` | passes both builds; same output `46080`/`9`; 15 traces / 0 aborts; 127-line normalized dump identical; GC/allocator probe `6240000`; 114 regression files |
| inlined `lj_lib_checkint()`/`lj_lib_optint()` fast paths (ph106, vs `0ae4e82`) | interpreter `string.byte`/`char`/`concat`/`tonumber`/`unpack`/JSON-like macros | -7.88%..-11.95% for byte/char; -3.63% concat; -5.84% tonumber; -7.98% unpack; -8.56% JSON-like; 9 interleaved runs each |
| ... same phase | full-suite geomean / totals | -0.120% median-of-eight round / -0.112% (neutral; per-row medians -0.093% / -0.089%; median abs 0.062%; 98/103 within ±1%, 101/103 within ±2%; rounds -3.523%..+4.098% with noisy host spreads; all 103 checksums and all 24 `-jv` rows identical at 324 traces / 1 retried abort per report on both) |
| ... same phase | 86-assertion regression / deterministic `-jv` / `-jdump=i` | passes both builds; same output `458631`/`22922`/`gc=127.4`; 4 traces / 0 aborts; 309-line normalized dump identical except final GC count `203.2` vs `203.3`; 116 regression files |
| compiled class descriptors for short pattern remainders in `match()` (ph107, vs `91e779e`) | short capture / negative-class / bracket-run / word-run macros | -8.13% / -15.27% / -44.76% / -7.09%; key/value match -1.97%, gmatch -4.08%; 15 interleaved runs each, all checksums matching |
| ... same phase | full-suite geomean / totals | -0.178% median-of-eight round / -0.172% (per-row medians -0.086% / -0.074%; median abs 0.083%; 98/103 within ±1%, 101/103 within ±2%; rounds -0.526%..+0.097% with noisy host spreads; `pattern/match` -1.98%, `pattern/gmatch` -1.85%, `pattern/gsub` -0.12%; all 103 checksums and all 24 `-jv` rows identical at 324 traces / 1 retried abort per report on both) |
| ... same phase | 201-assertion regression / deterministic `-jv` / `-jdump=i` | passes both builds; same output `140341`; 5 traces / 0 aborts; 130-line normalized dump identical; 117 regression files |
| direct string-receiver/string-key `BC_TGETS` fast path + `lj_meta_tget()` C fallback (ph108, vs `ad1a7f6`) | `tgets_only` / `strmeth_interp` interpreter method lookup macros | -22.16% (25.638 -> 19.956 ms) / -11.50% (56.403 -> 49.918 ms); per-method upper/lower/sub/byte/len/find/reverse -11.0%..-17.0%; 15 interleaved runs each, checksums matching |
| ... same phase | full-suite geomean / totals | -0.131% median-of-six round / -0.163% (per-row medians -0.283% / -0.291%; median abs 0.464%; 87/103 within ±1%, 100/103 within ±2%; rounds -1.186%..+0.098% with noisy host spreads; all 103 checksums and all 24 `-jv` rows identical at 324 traces / 1 retried abort per report on both) |
| ... same phase | 45-assertion regression / deterministic `-jv` / `-jdump=i` | passes both builds; same output `3097790`; 3 traces / 0 aborts; 271-line normalized dump identical; 118 regression files |
| paired-digit short-decimal scanner fast path in `lj_strscan_scan()` (ph109, vs `6e9b75f`) | plain 1..9 digit macros interp / jit / roundtrip / mixed | -10.14% / -10.54% / -23.23% / -4.25% (15 interleaved runs at 20,000 rounds; checksums matching) |
| ... same phase | full-suite geomean / totals | +0.045% median-of-five round / +0.191% (per-row medians +0.018% / +0.059%; median abs 0.253%; 95/103 within ±1%, 102/103 within ±2%; rounds -0.122%..+0.303%; `conv/tonumber` -1.12%; all 103 checksums and all 24 `-jv` rows identical at 324 traces / 1 known retried abort per report on both builds) |
| ... same phase | 270-assertion regression / deterministic `-jv` / `-jdump=i` / 216,347-case fuzz | passes both builds; same output `112487882350 1124828773500`; 3 traces / 0 aborts; 95-line normalized dump identical; same fuzz digest `216347 -155172979`; 118 regression files |
| dense-array `table.insert()` backward-shift fast path (ph111, vs `523a2cb`) | `tables` macro (interior insert/remove + churn) | **-24.13%** (417.107 -> 316.463 ms; 21 interleaved runs; checksum `1508542546`) |
| ... same phase | full-suite geomean / totals | -0.164% med-of-five / -0.173% (per-row medians -0.020% / +0.000%; median abs delta 0.071%; 98/103 within ±1%, 102/103 within ±2%; rounds -1.372%..+0.060%; all checksums and 24-file `-jv` rows identical at 324 traces / 1 known retried abort per report on both builds) |
| ... same phase | 24-assertion regression / deterministic `-jv` / `-jdump=i` / 300-round fuzz | passes both builds; same checksum/digest `496131045`; 69 traces / 0 aborts; 117-line normalized dump identical; 120 regression files |
| lean Lua-closure allocation in `lj_func_newL_gc()`/`func_newL()` (ph113, vs `fe0df96`) | `closure_pure` macro upvalue-free / inherited / total | **-3.47%** / **-3.00%** / **-1.06%** (75.301 -> 72.686, 79.792 -> 77.398, 479.642 -> 474.577 ms; 21 interleaved runs; checksums matching) |
| ... same phase | full-suite geomean / totals | -0.032% med-of-five / -0.060% (per-row medians -0.086% / -0.118%; median abs delta 0.083%; 98/103 within ±1%, 101/103 within ±2%; rounds -3.302%..+1.042% with noisy host spreads; all checksums and 24-file `-jv` rows identical at 324 traces / 1 known retried abort per report on both builds) |
| ... same phase | 27-assertion regression / deterministic `-jv` / `-jdump=i` / allocator probe | passes both builds; same output `10023000` and `62557500 alloc=898.531 final=119.161`; 1 trace / 0 aborts; 64-line normalized dump identical; 122 regression files |
| lean single-class `gsub` string-replacement path in `string_gsub_class_str()` (ph114, vs `0d107f5`) | `gsub_class` macro delete/lit/escape/identity/nomatch/limit/long rows | **-42.03%** geomean / **-43.43%** totals (1290.83 -> 730.28 ms; deletion -46.24%, 1-byte literal -50.53%, 2-byte literal -39.99%, escape -41.44%, identity -58.68%, no-match -43.59%, limit -37.78%, long deletion -50.84%, long literal -21.31%, long escape -18.23%; 21 interleaved runs; checksums matching) |
| ... same phase | full-suite geomean / totals | +0.001% med-of-five / +0.043% (per-row medians -0.031% / -0.036%; median abs delta 0.052%; 97/103 within ±1%, 102/103 within ±2%; rounds -0.152%..+0.080%; all checksums and 24-file `-jv` rows identical at 324 traces / 1 known retried abort per report on both builds) |
| ... same phase | 105-assertion regression / deterministic `-jv` / `-jdump=i` | passes both builds; same output `1196000` and `alloc=13.930 final=153.298`; 6 traces / 0 aborts; 107-line normalized dump identical; 123 regression files |
| all-number default `table.sort()` fast comparator (ph115, vs `591d7fa`) | `sort_only_num` / `sort_only_float` / `sort_copy400` / `sort_copy400f` / `tables` macro | **-34.04%** / **-32.61%** / **-24.56%** / **-25.00%** / -1.68% (0.047->0.031, 0.046->0.031, 0.171->0.129, 0.176->0.132, 0.298->0.293 ms; 21/15/15/15/21 interleaved runs; checksums matching) |
| ... same phase | full-suite geomean / totals | -0.391% med-of-five / -0.110% (per-row medians -0.471% / -0.510%; median abs delta 0.672%; 62/103 within ±1%, 89/103 within ±2%; rounds -1.653%..+0.082%; all checksums and 24-file `-jv` rows identical at 321 traces / 0 aborts per report on both builds) |
| ... same phase | 16-assertion regression / deterministic `-jv` / `-jdump=i` | passes both builds; same output `7131315` and `alloc=39.625 final=190.018`; 11 traces / 0 aborts; 261-line normalized dump identical; 124 regression files |
| paired dense append/length fast path in `lj_tab.c` (ph116, vs `973057f`) | `callbacks_big` / `pushfill_big` / `callback_len` / `densefill_big` / `len_after_push_big` macros | **-5.45%** / **-4.33%** / **-4.07%** / **-2.34%** / **-1.58%** (416.90->394.17, 273.76->261.90, 23.18->22.23, 356.51->348.18, 81.36->80.07 ms; 21 interleaved runs; checksums matching) |
| ... same phase | full-suite geomean / totals | -0.410% med-of-five / -0.390% (per-row medians -0.236% / -0.222%; median abs delta 0.111%; 56/103 faster, 96/103 within ±1%, 100/103 within ±2%; all checksums and 24-file `-jv` rows identical at 324 traces / 1 known retried abort per report on both builds) |
| ... same phase | 640-assertion regression / deterministic `-jv` / `-jdump=i` | passes both builds; same output `acc=315271 live=126.108`; 12 traces / 0 aborts; 819-line normalized dump identical; 125 regression files |
| matcher close-tail helpers + tag-validated class aliases (ph117, vs `8e17b3a`) | `tok` / `ngsub` / `amatch` / `text` / `gsub2` / `pat` macros | **-10.15%** / **-9.33%** / **-7.33%** / **-7.20%** / **-6.83%** / -0.75% (16.03->14.40, 8.76->7.94, 82.02->76.01, 108.46->100.65, 9.47->8.82, 17.97->17.84 ms; 15 interleaved runs each; checksums matching) |
| ... same phase | full-suite `pattern/match`, `pattern/gmatch`, `pattern/gsub` / geomean / totals | **-7.53%**, **-6.38%**, **-3.00%** / -0.083% med-of-five / -0.000% (per-row medians -0.151% / -0.045%; median abs delta 0.107%; 62/103 faster, 93/103 within ±1%, 95/103 within ±2%; all checksums and 24-file `-jv` rows identical at 321 traces / 0 aborts per report on both builds) |
| ... same phase | 1156-assertion regression / deterministic `-jv` / `-jdump=i` | passes both builds; same output `76800`; 11 traces / 0 aborts; 232-line normalized dump identical; 126 regression files |
| single-call 256-chain string-sweep batches in `lj_gc.c` (ph118, vs `67e133e`) | `arr_mark` / `hash_mark` / `incr_alloc` / `strsweep` / `sweepobj` GC macros | **-3.96%** / **-2.34%** / **-3.34%** / **-8.49%** / **-6.13%** (9 interleaved pairs each; all checksums matching) |
| ... same phase | full-suite `bit64/tohex`, `bit/hex`, `fmt/int`, `string/format` / geomean / totals | **-6.55%**, **-5.85%**, **-4.54%**, **-4.32%** / -0.196% med-of-five / -0.157% (per-row medians -0.591% / -0.546%; median abs delta 0.479%; 77/103 within ±1%, 90/103 within ±2%, 66/103 faster; rounds -1.925%..+0.129% geomean; all checksums and 24-file `-jv` rows identical at 321 traces / 0 aborts per report on both builds) |
| ... same phase | 89-assertion regression / deterministic `-jv` / `-jdump=i` | passes both builds; same output `6250000` on `strsweep`; 13 trace lines / 0 aborts; 397-line normalized dump identical; 127 regression files |
| lean short-string intern misses + pooled allocation in `lj_str.c` (ph119, vs `a4b1133`) | 24-row string/format/bit/buffer targeted A/B | **-1.039%** geomean / **-1.024%** totals (21/24 faster; `buffer/ref` -4.64%, `buffer/set` -4.25%, `conv/tonumber` -2.80%, `string/format` -2.06%, `conv/tostring` -1.87%, `string/concat` -1.80%, `bit64/tohex` -1.57%, `bit/hex` -1.10%; only `buffer/put` +0.77% and `bit/mix` +0.53% above +0.5%; checksums matching) |
| ... same phase | full-suite geomean / totals | -0.184% per-row median geomean / -0.074% (57/103 faster; mean delta -0.169%, median delta -0.111%, median abs delta 0.700%, 69/103 within ±1%, 85/103 within ±2%; all 103 checksums identical, 22/24 per-file `-jv` rows identical with only `algorithms.lua` 88/0 vs 92/1 and `strfast.lua` 14/0 vs 13/0 differing) |
| ... same phase | 7532-assertion regression / deterministic `-jv` / `-jdump=i` | passes both builds; same output `3272720 500 500 500500 600 247.7`; 15 trace lines / 0 aborts; 729-line normalized dump identical; 128 regression files |
| dense-array direct-slot paths for default `table.sort()` (ph120, vs `6109926`) | `sort_dense_num` / `sort_dense_str` / `tables` macro | **-36.96%** / **-11.07%** / **-4.32%** (37.654->23.738, 104.385->92.825, 1336.236->1278.485 ms; 21/21/15 interleaved pairs; checksums matching) |
| ... same phase | full-suite geomean / totals | +0.012% per-row median geomean / +0.006% (55/103 faster; mean delta +0.013%, median abs delta 0.095%, 99/103 within ±1%, 102/103 within ±2%; rounds -0.321%..+0.018% geomean, -0.339%..+0.124% totals; all 103 checksums and all 24 per-file `-jv` rows identical at 324 traces / 1 known retried abort per report on both builds) |
| ... same phase | 14-assertion regression / deterministic `-jv` / `-jdump=i` | passes both builds; same output `checksum=383517549`; 24 traces / 0 aborts; 1006-line normalized dump identical; 129 regression files |
| chunked four-digit decimal accumulation + exact long-decimal correction in `lj_strscan_scan()` (ph123, vs `81474e8`) | `int19` / `flong` / `frac_long` / `int19_small` / `lexints` macros | **-67.02%** / **-81.79%** / **-80.13%** / **-67.54%** / **-66.80%** (1.119->0.369, 2.998->0.546, 1.485->0.295, 2.868->0.931, 5.762->1.913 ms; 11 interleaved pairs; short/fallback controls within +2.1%; checksums matching) |
| ... same phase | full-suite geomean / totals | +0.1641% per-row median geomean / +0.223% (40/103 faster; mean delta +0.1683%, median abs delta 0.0643%, 95/103 within ±1%, 98/103 within ±2%; candidate 321 traces / 0 aborts in every report, baseline matches in rounds 2/3/5 and differs only at known round-1 `strfast.lua` and round-4 retried-abort `algorithms.lua` layout events; all 103 checksums identical) |
| ... same phase | 208-assertion regression / differential fuzz / deterministic `-jv` / `-jdump=i` | passes both builds; 48,502-line fuzz output byte-identical; 1 trace line, 48-line normalized dump identical; 132 regression files |
| cached class-run capture leaves in `string.gmatch()`/`string.gsub()` (`lib_string.c`, ph124, vs `622ebfb`) | `pattern/gmatch` / `pattern/gsub` / `pattern/match` / `gmatch_cap` / `gmatch_tok` / `gsub_cap` / `gsub_pair` | **-32.59%** / **-1.68%** / +0.47% / **-32.08%** / **-38.14%** / **-0.88%** / +0.23% (8.503->5.732, 7.300->7.177, 4.300->4.320, 1.194->0.811, 0.708->0.438, 2.153->2.134, 2.151->2.156 ms; 11 interleaved pairs; checksums matching) |
| ... same phase | full-suite geomean / totals | -0.7979% per-row median geomean / -0.611% (50/103 faster; mean delta -0.6414%, median abs delta 0.0827%, 87/103 within ±1%, 95/103 within ±2%; all 103 checksums identical; candidate and baseline each 321 traces / 0 aborts in every report with all 24 per-file `-jv` rows identical) |
| ... same phase | 4,718-assertion regression / differential fuzz / deterministic `-jv` / `-jdump=i` | passes both builds; 318,581-line fuzz output byte-identical across four harnesses; 6 traces / 0 aborts, 84-line normalized dump identical; 133 regression files |
| direct dense-array int/mixed/string `table.sort()` loops (`lib_table.c`, ph125, vs `34e3930`) | `sort_dense_int` / `sort_dense_flt` / `sort_dense_str` / `tables` macro | **-15.79%** / **-15.36%** / **-1.87%** / **-9.78%** (212.682->179.103, 231.846->196.245, 290.445->285.019, 40.984->36.977 ms; 21 interleaved pairs; checksums matching) |
| ... same phase | full-suite geomean / totals | +0.1266% per-row median geomean / +0.172% (48/103 faster; mean delta +0.1307%, median abs delta 0.1329%, 98/103 within ±1%, 100/103 within ±2%; all 103 checksums identical; candidate and baseline each 321 traces / 0 aborts in every report with all 24 per-file `-jv` rows identical) |
| ... same phase | 23-assertion regression / deterministic `-jv` / `-jdump=i` | passes both builds; same output `checksum=363436874`; 28 traces / 0 aborts; 989-line normalized dump identical; 134 regression files |
| generation-cached descriptor revalidation + lean class-run capture shapes in `gmatch()`/`gsub()` (`lib_string.c`/`lj_obj.h`, ph126, vs `ef32335`) | `pattern/gmatch` / `pattern/gsub` / `pattern/match` / `gcap_two_alpha` / `gcap_two_plus` / `gcap_one_plus` / `gcap_leadlit` / `gcap_twoitems` / `macro` | **-13.71%** / **-5.53%** / -0.12% neutral / **-38.23%** / **-11.08%** / **-12.18%** / **-10.41%** / **-4.26%** / **-12.71%** (5.740->4.953, 7.112->6.719, 4.278->4.273, 1.342->0.829, 1.660->1.476, 2.422->2.127, 1.057->0.947, 0.962->0.921, 3.956->3.453 ms; 21 interleaved pairs; checksums matching) |
| ... same phase | full-suite geomean / totals | -0.2559% per-row median geomean / -0.167% (61/103 faster; mean delta -0.2411%, median abs 0.0771%, 98/103 within ±1%, 98/103 within ±2%; rounds -0.2664%..+0.0852% geomean, -0.1984%..+0.2229% totals; all 103 checksums identical; candidate and baseline each 324 traces / 1 known retried abort in every report with all 24 per-file `-jv` rows identical) |
| ... same phase | 853-assertion regression / deterministic `-jv` / `-jdump=i` | passes both builds; same output `checksum=3765998`; 17 trace lines / 0 aborts; 276-line normalized dump identical; 135 regression files |
| literal-run scanning, flagless parse dispatch + conversion fast paths (`lj_strfmt.c`, ph127, vs `0ec51b7`) | `fmt/char` / `fmt/int` / `fmt/str` / `char_field` / `hex_pair` / `str_fields` / `runtime_mixed` / `parse_nyi` fixed | **-6.92%** / **-12.13%** / **-11.28%** / **-56.67%** / **-11.51%** / **-8.19%** / **-14.12%** / **-9.16%** (21.266->19.794, 14.966->13.151, 16.541->14.676, 19.310->8.368, 28.241->24.992, 9.516->8.737, 8.934->7.673, 13.023->11.830 ms; 21 interleaved pairs; checksums matching) |
| ... same phase | full-suite geomean / totals | -0.3647% per-row median geomean / -0.204% (55/103 faster; mean delta -0.3475%, median abs 0.1189%, 91/103 within ±1%, 98/103 within ±2%; all 103 checksums identical; candidate and baseline each 321 traces / 0 aborts in every report with all 24 per-file `-jv` rows identical) |
| ... same phase | 205-assertion regression / deterministic `-jv` / `-jdump=i` / allocator canary | passes both builds; same output `acc=125610/32502 qlen=154`; 5 traces / 0 aborts; 286-line normalized dump identical; 136 regression files |
| lean string-sweep chain links + large forward-merge bin check (`lj_gc.c`/`lj_alloc.c`, ph128, vs `265e988`) | `alloc.lua` / `gc.lua` / `alloc_gc2.lua` / `strsweep.lua` / `strsweep_dead.lua` / `mixed_gc.lua` / `str_dead_gc.lua` | **-0.91%** / **-3.93%** / **-1.18%** / **-3.70%** / **-0.43%** / **-1.53%** / **-1.75%** (319.777->316.869, 246.933->237.240, 213.524->211.000, 389.858->375.425, 388.529->386.872, 69.240->68.181, 111.125->109.184 ms; 15 interleaved pairs; checksums matching) |
| ... same phase | full-suite geomean / totals | +0.0434% per-row median geomean / +0.084% (52/103 faster; mean delta +0.0476%, median abs 0.0892%, 97/103 within ±1%, 100/103 within ±2%; all 103 checksums identical; candidate and baseline each 321 traces / 0 aborts in every report with all 24 per-file `-jv` rows identical; `fmt/str` layout-sensitive +3.16%, padding control +0.39%, targeted -0.26%) |
| ... same phase | 29-assertion regression / deterministic `-jv` / `-jdump=i` | passes both builds; same output `acc=6211256 gc=1164.225586` / `acc=4615230 gc=128.665039`; 8 traces / 0 aborts; 318-line normalized dump identical; 137 regression files |

## Two rows are not a speedup you can spend

`table/new_var` and `strfast/rep` are allocation-elimination wins on
deliberately minimal workloads: one stores and reloads a single value through
a fresh table (the `TNEW` sinks, the loop becomes scalar code), the other only
observes `#string.rep` (the length folds to arithmetic, the allocation is
dropped). The official run_bench rows are honest measurements of those
programs, and the optimizer change is real - `table.lua` drops from 832 to 826
recorded IR instructions and `strfast.lua` from 699 to 685 - but a real
program that consumes the table or the string bytes does not get 50x. The
string-pool and formatting rows above are the ones backed by realistic work.

## The `iter/next` locality regression, and how phase 52 fixed it

`iter/next` measured 19.007 ms versus upstream's 16.401 ms (**+15.9%**) in
the phase-50 comparison, with a 0.5% spread in both builds, and it was a
genuine data-locality cost of the phase-47 string pool. Bisecting the source
in the phase-49 layout gave phase 45 19.9 ms, phase 46 19.7 ms, phase 47
22.2 ms and phase 49 22.2 ms; the phase-50 pre-fold A/B moved this row by
-0.26% (inside its 0.6% spread), so the fold was not involved. Phase 47
replaced the contiguous short-string arena with per-size-class free lists, so
each `"k"..i` key header became an individual malloc. `next(t, k)` re-hashes
the string key (`lj_tab_keyindex()` reads `str->hash`), so an explicit-next
loop dereferenced 80k scattered headers per pass; `pairs`/`ipairs` never hash
the key and stayed at +0.0%/+0.2%. The same split appeared with `jit.off()`
on both sides, which rules out machine-code placement.

Phase 52 fixes it by carving fresh blocks from an 8 KB per-class bump chunk
placed under the free lists (the free list is still tried first, so recycling
is unchanged). The phase-52 upstream comparison measured `iter/next` at
13.906 vs 13.851 ms (+0.4%, spreads 4.5%/3.9%), and the targeted A/B was
12.0% faster than the phase-51 build. That is the whole point of the phase:
the string keys built by `"k"..i` are contiguous again, so re-hashing them
walks a sequential run. Nothing else in the suite moved systematically; the
suite-level difference is inside the invocation/build noise band measured by a
same-binary control. The phase-83 refresh reads 17.953 vs 17.419 ms (+3.1%;
5.7%/6.4% spreads; phase 82 read 16.594 vs 16.382 ms +1.3%, 0.8%/0.3% spreads;
phase 81 read 19.119 vs 18.921 ms +1.0%, 1.5%/1.7% spreads;
phase 80 read 16.593 vs 16.377 ms +1.3%, 0.4%/0.3% spreads;
phase 79 read 13.401 vs 13.389 ms +0.1%, 1.4%/6.3% spreads;
phase 78 read 19.440 vs 19.267 ms +0.9%, 0.7%/0.5% spreads), within refresh
drift and far below the old +15.9% regression (the post-phase-77 discovery
refresh read 13.405 vs 13.707 ms, -2.2%).

The one real regression found earlier, `buffer/putf`, used to be 39.433 ms
versus upstream's 27.029 ms (+45.9%), stable within each process but bimodal
across processes (31.3-32.6, 39.4-39.8, 49.4 ms). Nine fresh processes per
build put the blame on the phase-44 `k/8` block inside `lj_strfmt_wfnum`:
removing only that block restored 26.5-27.1 ms, while adding it to pristine
upstream cost +3%. Phase 44b moved both G14 fast paths out of line; the phase
52 comparison had it 15.2% faster, the phase-67 refresh read -12.2%, the
phase-68 refresh read -4.1%, the phase-75 refresh read -16.2%, the phase-77
refresh read -13.3%, the post-phase-77 discovery refresh read -14.3%, the
phase-78 refresh read -13.5% (23.280 vs 26.917 ms, 1.2%/1.0% spreads), the
phase-79 refresh read -11.7% (13.085 vs 14.827 ms, 2.6%/5.5% spreads), the
phase-80 refresh read -12.0% (18.208 vs 20.699 ms, 0.9%/0.4% spreads), and the
phase-83 refresh reads -15.0% (19.580 vs 23.041 ms, 6.8%/8.5% spreads), well
clear of the old +45.9%. Its
earlier 23.6-28.4 ms bimodality is shared with the base build and is not a
code change.

In the phase-80 refresh the largest positive row is the
memory-copy canary `ffi/memcpy` +40.3% (25.147 vs 17.927 ms, 2.5%/0.3%
spreads), which read 25.111 -> 25.095 ms in the phase-80 base-vs-candidate
A/B and is the same host/layout anomaly (phase 80 did not touch FFI code).
The next positive rows are `buffer/encbuf` +5.3% (20.783 vs 19.744 ms,
2.2%/1.2%), `algorithms/matmul` +5.0% (14.315 vs 13.629 ms, 8.8%/2.0%),
`iter/next` +1.3% (16.593 vs 16.377 ms, 0.4%/0.3%), `algorithms/sieve` +1.1%
(27.451 vs 27.149 ms, 3.1%/1.9%), `algorithms/quicksort` +0.4%,
`coroutine/wrap` +0.3% and `call/vararg` +0.2%; remaining positive rows are
<=0.1%. Phase 80's three string-transform rows are `strops/lower` **-53.8%**
(10.217 vs 22.092 ms, 0.4%/0.1%), `strops/upper` **-54.0%** (10.167 vs 22.098
ms, 0.3%/0.4%) and `strops/reverse` **-54.4%** (9.605 vs 21.070 ms, 0.8%/0.5%).
`buffer/putf` is -12.0% (18.208 vs 20.699 ms, 0.9%/0.4%), `buffer/put` -9.7%
(18.379 vs 20.345 ms, 0.2%/0.3%), `pattern/match` **-62.5%** (5.659 vs 15.091
ms, 8.3%/0.7%), `pattern/gsub` **-46.6%** (8.259 vs 15.454 ms, 1.2%/0.5%),
`pattern/gmatch` **-33.1%** (9.987 vs 14.935 ms, 0.4%/0.3%) and `fmt/int`
**-35.7%** (13.431 vs 20.876 ms, 0.3%/0.3%). The widest spreads this time are
our `refl/getmetatable` 12.0%, `strfast/rep_sep` 11.0%,
`algorithms/matmul` 8.8%, `pattern/match` 8.3%, `table/concat_bounds` 4.3%,
`coroutine/resume` 3.3%, `algorithms/sieve` 3.1% and `ffi/memcpy` 2.5%;
upstream `refl/getmetatable` 9.2%, `coroutine/resume` 9.0%,
`buffer/codec` 8.2%, `buffer/reserve` 5.7%, `ffi/copy_big` 5.5%,
`string/concat` 2.4%, `algorithms/matmul` 2.0% and `algorithms/sieve` 1.9%,
with the medians taken over five rounds.

## Why the old file said "no speedup", and what that taught us

The previous version of this page was a warning about microbenchmark
arithmetic, and its central experiment is still the reason every number here
is path-controlled. That version reported `ffi/fill_big` as 5.5% faster in
this tree even though `src/` was byte-identical to upstream. Re-measuring the
**same binary bytes** from two install paths:

| Interpreter | `ffi/fill_big` median (ms), 3 reports |
| --- | --- |
| `src/luajit` in this repository (68-byte path) | 18.309 / 18.320 / 18.303 |
| the same file at a 38-byte path | 19.306 / 19.253 / 19.310 |

Identical bytes, 5.4% apart. The JIT writes machine code into freshly mapped
memory, and its placement/alignment moves a tight loop by several percent. So
the rules this repository enforces are unchanged:

- Differences below roughly 5% are not evidence of a code change *per row*;
  the geometric mean over 103 rows is the signal, and the per-row spreads are
  printed next to every delta.
- Compare interleaved runs of both builds at equal-length install paths.
- Treat a changed checksum as "the workload changed", never as a speedup.
- Rebuild and re-run before believing a large win: `table/new_var` and
  `strfast/rep` were re-verified with a separate control build for exactly
  this reason.

## CPU-side profiling of realistic workloads

The benchmark suite is useful but JIT-dominated: a SIGPROF profile of two
full-suite passes lands 63.1% in JIT mcode/unknown and 9.9% in `lj_str_new`,
leaving little C headroom. A mixed macro workload (JSON-ish encode/decode of
nested records, inspect-style pretty printing, Lua-source tokenizing,
comparator sort, 120k `string.format` rows, 360k string-keyed inserts, small
N-body) has a much larger C share; profiling it with a SIGPROF sampler, a
separate `-pg`/gprof build and LuaJIT `-jp=vl`/`-jdump=i` traces is where the
current `TASKS.md` entries come from. The post-phase-57 gprof flat profile
(still noisy because gprof instruments every call; recursive matcher call-graph
cycles are not trustworthy, so flat self-time and call counts are used):

| C hotspot | macro workload (gprof) | whole suite (gprof) |
| --- | ---: | ---: |
| string interning (`lj_str_new`) | 30.3% | 34.1% |
| GC (`gc_onestep`, `gc_sweepstr` lines) | 9.0% + ~6% lines | 5.6% |
| pattern matcher (`bclass_find_start` + `classend`/`matchbracketclass`/`singlematch`) | 3.7% + ~4.0% | 1.2% `bclass_find_start` |
| table (`newtab`, `lj_tab_newkey`, `clearhpart`) | 3.0% + 3.0% + ~1.7% | 1.9% `lj_tab_newkey` |
| string buffer set (`lj_bufx_set`) | <1% | 5.0% |
| integer formatting (`lj_strfmt_wint` / `putfnum` / `putfxint`) | 1.0% | 5.6% (`92.1M` calls) |

An earlier same-runner A/B of that macro workload (15 interleaved fresh
processes per build) was 506.0 ms vs 535.0 ms: -5.6%, identical checksum;
phase 53 measured **-7.47% paired median** on 20 interleaved pairs and phase
54's internalized `table.sort` measured **-26.65% paired median** on a
15-pair macro probe. The phase-46 pattern-prefix scans and the string/format
work addressed the old C share; phase 54 removed the `table.sort` API path
(macro line 131) from the profile, and phase 55 removed the out-of-line sparse
hash and the `memcmp()` from interning (14.5M/46.4M suite calls intern more
than 8 bytes, 5.0M of them compared through `memcmp`, `ffi.string`'s 16-byte
copies alone 4.0M calls). Phase 57 inlined dead-string recycling in the GC
sweep, closing the old top queued item: `gc_sweepstr` is now inlined and
`gc_onestep` remains 5.6% of the suite profile. That turn's `TASKS.md` queue
came from the remaining macro hotspots (`gmatch_aux` 4.0% / 9.36M calls,
`bclass_find_start` 3.7% / 26.0M, `classend`/`matchbracketclass` ~1.7% each,
`singlematch` 0.67% / 58.2M, `pattern_prefix` 9.78M calls) and the suite
`lj_bufx_set`/`lj_tab_newkey`/`lj_strfmt_wint` shares. At that time
`perf record` was blocked by kernel profiling restrictions on this host
(`perf_event_paranoid=4`), so that turn used the sampler/gprof pair.

Phase 56 closes the fixed-width/hex integer-writer item with -4.93% on that
format row (`%06d:%s:%.2f:%x`, trace 64) and -14.00% on a five-`putfxint`
fixed-width/hex row; phase 57 closes the dead-string sweep item, phase 58
closes the `gmatch_aux` setup item, phase 59 closes the `buffer:set` fast-path
item, and the post-phase-57 discovery turn ranks the remaining tasks in
`TASKS.md`.

For the post-phase-67 discovery refresh, `perf record -e cpu-clock -F 999`
on unstripped `CCDEBUG="-g"` builds (run with `sudo -n`) gave the current
macro profile: `lj_str_new` 32.8% (45% of its samples on the secondary-hash
low-bit test at `lj_str.c:621` and 25% on the chain `next` load), `gc_onestep`
9.9% (`gc_sweepstr` line `lj_gc.c:506` 8.0%), `lj_alloc_free` 6.7%,
`propagatemark` 2.5%, `gc_sweep` 2.4%, `lj_tab_setstr` 1.8%, `lj_tab_newkey`
1.5%, `match.part.0` 1.2%, `str_find_aux` 0.7% and `lj_strfmt_putfxint` 0.7%;
a string-keyed table macro attributes `lj_str_new` 24.7%, `gc_onestep` 23.3%,
`lj_tab_newkey` 6.3%, `lj_tab_setstr` 6.3%, `hashkey` 5.8% and `lj_tab_set`
2.7%. Upstream's macro profile reads `lj_str_new` 21.5%,
`gc_sweepstr` 9.4%, `lj_alloc_free` 7.9%, `hash_sparse` 5.5% and `lj_str_resize`
5.1%; the full-suite profile reads `lj_str_new` 10.7%, `gc_onestep` 2.1%,
`lj_strfmt_wint` 1.5%, `lj_vm_next` 0.8%, `lj_strfmt_putfxint` 0.7% and
`lj_tab_newkey` 0.6%. The remaining `TASKS.md` queue is derived from those
hotspots: phase 68 closes the setter main-node probe reuse, phase 69 the
reverse decimal writer split, phase 70 the four-wide GC string-chain sweep,
phase 71 the secondary-hash flag gate, and phase 72 the small-chunk allocator
free fast path with split consolidation helpers.

The post-phase-72 discovery refresh repeated this on three new realistic
macros at equal 27-byte paths with unstripped `CCDEBUG="-g"` builds under
`sudo -n perf record -e cpu-clock -F 999`; phase 73 implements the split
`lj_str_new()` leaf/helper, phase 74 caches `lj_str_haspattern()`, and phase 75
trims `string.find()` entry with a lean fixed-string leaf and inline argument
paths. Current HEAD
profiles: JSON
`str_find_aux` 9.31%, `bclass_find_start` 4.78%, `match.part.0` 4.41%,
`lj_str_new` 4.29%, `lj_str_haspattern` 3.68%, `lj_lib_checkstr` 2.94% and
`match_class` 2.45%; text `match.part.0` 34.74%, `lj_str_new` 18.69%,
`bclass_max_expand` 5.02%, `str_find_aux` 4.56%, `bclass_expand` 2.11% and
`max_expand` 2.11%; tables `free_forward` 13.41%, `lj_str_new` 8.29%,
`propagatemark` 8.13%, `free_bin` 6.91%, `gc_sweep` 6.42%,
`lj_alloc_malloc` 6.34%, `lj_tab_dup` 4.55%, `lj_alloc_f` 3.98%,
`lj_tab_free` 3.17% and `newtab` 2.76%. Upstream's same profiles read JSON
`match.part.0` 9.42% and `lj_alloc_free` 5.24%, text `match.part.0` 32.59%
and `match_class` 13.67%, and tables `lj_alloc_free` 22.91%,
`propagatemark` 8.17% and `lj_alloc_malloc` 7.68%. The suite profile still
leads with `lj_str_new` 8.98% and `gc_onestep` 1.64%; `bench/pattern.lua`
puts `match.part.0` at 30.40% and `lj_str_new` at 22.34%. Line samples put
most `lj_str_new` time on the hit-cache slot/length check (`lj_str.c:603/605`)
and a 6-register prologue, most `match` time on the per-item switch and
literal/quantifier dispatch (`lib_string.c:937/1068/1070/1090`), most JSON
`str_find_aux` time on its 0x2a8 stack frame and call setup, and most
`lj_str_haspattern` time in its byte loop / punctuation `strchr`. The new
`TASKS.md` queue targets those five spots: split the `lj_str_new` miss path
out of line, cache the `lj_str_haspattern` result on the `GCstr` and use a
byte table, consume literal runs inside `match()`, trim `str_find_aux()`'s
entry frame, and streamline malloc dv splitting plus large-treebin
merge/insert checks in the allocator.

The macro trace diagnostics were the other half of the profile: in the
phase-46 workload 64 recordings aborted, including 21 `NYI: bytecode UCLO`
and 17 `NYI: bytecode FNEW` (the per-record `gsub` callback), followed by
`enc` being blacklisted at its first line. Hoisting that one callback out of
the loop (same output) was -10% on upstream and -3% here, which put recording
those bytecodes in the queue. Phase 53 closes that item: five fresh macro
`-jv` runs per build show base at 23-32 FNEW aborts and 18 blacklist aborts in
one run, versus phase 53 at 3 FNEW aborts (only the still-unsupported
upvalue-capturing closure) and zero blacklists in all five runs. The post-phase-72
discovery refresh's macro `-jv` runs record 6 traces/1 abort in JSON on our
build vs 7 traces/1 `UCLO` abort upstream, and 11/4 traces with no aborts on
text/tables for both builds; the phase-73 refresh's five-round suite
comparison records no abort on either build.

The post-phase-77 discovery pass profiled four new deterministic macros
(`json`, `text`, `tables`, `alloc`) plus the full suite with
`sudo -n perf record -e cpu-clock -F 999` on unstripped `CCDEBUG="-g"`
builds, and inspected `-jv`/`-jdump` output. Current `HEAD` profiles: JSON
`lj_str_new` 9.90%, `gc_onestep` 3.06%, `bclass_find_start` 2.37%,
`lj_tab_newkey_node` 2.15%, `lj_str_new_miss`/`str_find_aux` 2.11% each and
`free_forward_large` 2.02%; text `match.part.0` 63.66%,
`bclass_expand` 13.16%, `bclass_max_expand` 4.24% and
`bclass_find_start` 4.03%, with `capture_to_close()` lines `lib_string.c:199`/
`:200` 7.6% of the macro and its `match()`/`ms->depth` line samples focused on
`:965/:967/:970/:1148` (~38%); tables `free_forward_large` 19.11%,
`lj_tab_free` 8.07%, `lj_tab_newkey_node` 6.12%, `propagatemark` 4.17%,
`gc_sweep` 3.79%, `lj_alloc_free` 3.14%, `lj_tab_setstr` 2.38%,
`lj_tab_dup` 2.27% and `newtab` 2.11%; alloc `lj_str_new` 24.06% +
`lj_str_new_miss` 12.27% (hit/validation lines `lj_str.c:640,707,713`),
`lj_tab_newkey_node` 6.37%, `gc_onestep` 4.71% and `propagatemark` 2.03%;
suite `lj_str_new` 6.89%, `gc_onestep` 2.02%, `lj_str_new_miss` 1.95%,
`lj_strfmt_wint` 1.35% and `lj_tab_newkey_node` 0.61%. The remaining
`TASKS.md` queue targets those five spots: O(1) `capture_to_close()` tracking
across capture backtracking; a smaller `match()` frame with less depth
bookkeeping; specialized intern hit/miss validation and hit-cache sizing
checks; a leaner table lifecycle (free/dup/newtab); and cheaper general GC
sweep/mark paths without repeating phase 64's rejected child prefetches.

Phase 80 used a 1 kHz `SIGPROF` `LD_PRELOAD` sampler on the phase-79 binary
(`perf_event_paranoid=4` still blocks `perf record`). On `bench/strops.lua`
it put 57.6% of samples in `lj_str_new`, 22.9% in JIT mcode and only 6.6% /
5.8% / 5.5% in `lj_buf_putstr_upper`/`lower`/`reverse`; instruction samples
in `lj_str_new` clustered on the `cmp $0x20,%edx`/`mov -0x4(%rsi,%rdx),%r8d`
first/last payload loads right after the transform's byte stores. That led
to the word-wise transform stores in `lj_buf.c` rather than another
`lj_str.c` change.

The post-phase-114 discovery turn profiled `HEAD` (`c65712c`; `src/` unchanged
since phase 114 `80bdde9`) and pristine upstream `b82d612` with `gprof` `-pg`
builds (`/tmp/opencode/disc/prof/{cand,base}`) on eight deterministic macros
(`json`, `parse`, `tables`, `text`, `alloc`, `fmt`, `callbacks`, `ffiwork` in
`/tmp/opencode/disc/macros/`) plus the full suite
(`/tmp/opencode/disc/gprof2/{cand,base}/<macro>/` and
`/tmp/opencode/disc/gprof_bench/{cand,base}/`); candidate and upstream macro
checksums match. Candidate profile leaders include `match` 41.05% and
`bclass_slot_lookup` 10.53% of `text`, `auxsort_def` 90.09% of `tables`,
`gc_onestep` 25.00% plus `gc_sweep`/`lj_alloc_malloc`/`lj_str_new_miss8` 7.14%
each of `alloc`, `lj_tab_len` 42.11% plus `tab_setint_grow` 21.05% of
`callbacks`, `lj_str_new` 18.52% of the full suite and `lj_str_new_miss8`
8.86% of `parse`. Five new `src/` tasks are queued in `TASKS.md`: default
all-number `table.sort()`, strong-table GC traversal/sweep/onestep, dense
append/length paired fast path in `lj_tab.c`, matcher class-dispatch/capture
retry overhead in `lib_string.c`, and short-string intern/allocator
consolidation. Macro `-jv` traces also show candidate `alloc` at 13/0 vs
upstream 7/17 (`NYI: bytecode FNEW`) and candidate `callbacks` 38/4 vs
upstream 37/24, while `json`, `parse`, `tables`, `text` and `ffiwork` match.
The only systematic row regression in the fresh comparison is the layout-
sensitive `ffi/copy_big` row (+24.2%, 9.539 vs 7.683 ms, 14.7%/4.1% spreads):
main loop trace 19 is equivalent, while setup trace 18 at `ffi.lua:163`
differs because `fold_intmod_magic` expands the non-power-of-two constant
`MOD 251` into multiply/shift/fixup IR (8 extra ops) instead of native `MOD`;
direct inline probes match and the root cause is not proven, so it is
reported as a discovery finding and no const-int `%` fold change is queued.
Upstream `buffer.lua` also showed a nondeterministic recording abort across
fresh processes (rounds 1-2 of the five-round comparison: 21/1, then 21/0 in
rounds 3-5; `error thrown or hook called during recording`) while the candidate
recorded 21/0 in all five; candidate `strfast.lua` consistently records 14
traces vs upstream 13.

## What is in `src/` now

- Recorder/optimizer: `TNEW` bound analysis in `lj_ffrecord.c`, buffer-length
  folding and the constant-integer `%` magic reciprocal in `lj_opt_fold.c`,
  cdata `%`/`div` node reuse in `lj_crecord.c`, and upvalue-capturing `BC_FNEW`
  closure materialization with `BC_UCLO` sync/close and direct local-upvalue
  resolution plus UCLO invalidation in `lj_record.c`
  (`lj_func_newL_jit()` in `lj_func.c`, `IRCALL_lj_func_newL_jit` in
  `lj_ircall.h`), and a DSE barrier in `lj_opt_mem.c` that keeps recorded
  UCLO frame-sync stores across intervening calls
- Machine code: SSE2 `math.ldexp()` scaling in `lj_asm_x86.h`.
- Runtime C: chunked `string.rep` fill, inline short-string compare, inline
  short-string payload copy (no `memcpy` call for payloads up to 32 bytes),
  bounded short-string recycling with batched GC string-chain sweeps and
  inlined per-block recycling in those sweeps, an
  8 KB per-class bump chunk under the free lists so fresh short strings are
  contiguous, an adaptive budget that doubles only under sustained churn, a
  cycle-peak guard on intern-table shrink, integral and `k/8`
  number-formatting fast paths, pattern-prefix scans and class expansion
  loops, cached parsed pattern prefixes and inlined capture stack checks in the
  pattern matcher and compiled class descriptors for all-subject-length
  match/capture items, single tests, min expansions, default items and `%f`
  frontiers, single-class `find()`/`gsub()`
  leaves gated by cached `GCstr.hashalg` classification with a lean
  argument/start find entry, a cached `APatSlot` anchored tokenizer pattern
  leaf in `string.find()`/`string.match()`, and a cached `GPatSlot` class-run
  `string.gmatch()` iterator leaf for single-class `+` patterns, direct
  capture copies and
  hoisted replacement setup in `gsub()`, an inlined sparse
  string hash for every key over eight bytes with an inline compare up to 32
  bytes, two-digit decimal and byte-pair hex integer formatting with
  independent digit-group reverse writers (out-of-line >1e6 32-bit helper and
  8-digit 64-bit groups) and inline short-field padding/copy, COW/self-set
  fast paths for `buffer:set`, a
  dense-array `table.concat` fast path in `lj_buf_puttab()`, an
  internalized `table.sort` with GC-rooted scratch slots, a direct comparator
  path, a Lua-side state-machine helper with insertion-sort leaves and
  dense-array direct-slot instantiations and typed int-field/cached-pivot
  swap loops for the default int/number/string sorts,
  lean GC
  sweep/mark loops with a local gray-list head,
  pointer-increment strong-table traversal and early `GC_PREFETCH_HOT` for
  the next object/string node in `gc_sweep()` and `gc_sweepstr()` (alongside
  the next-group chain-head prefetching and unchanged-head store skip in the
  string sweep), a direct-mapped intern hit
  cache in `lj_str_new()`
  whose slot packs a low 16-bit length/signature tag with a shifted 48-bit
  `GCstr` pointer and shares one golden-ratio product for the 13-bit slot
  index and tag, indexed by a cheap content signature with inline payload
  validation and GC recycle invalidation, a slim `lj_str_new()` cache-hit leaf
  with the intern
  miss path split into a cold `LJ_NOINLINE lj_str_new_miss()` helper (passing
  `(lo, hi, hs)` so the helper reuses the already-probed slot), cached
  `lj_str_haspattern()` bits in `GCstr.hashalg` with an inline header check
  and a 256-byte scan table, a lean fixed-string `str_find_fixed()` leaf with a
  zero-prologue `string.find()` tail dispatcher and inline string/string/start
  fast paths in `str_find_aux()`, a literal-run consumer in `match()`, plus
  pre-dispatch literal runs, end-of-pattern/final-`$` capture tail finishes
  and deferred subject tests in compiled class-item dispatch, and a
  cold long-literal `gsub()` leaf with `memcmp()` run checks and cold copies
  of the replacement helpers, a
  primary-only intern chain walk gated on
  `g->str.second` that skips the secondary-hash marker test while the flag is
  clear, reuse of the table setter's probed main hash node
  in `lj_tab_newkey_node()` so a missing key is hashed only once, inline
  small-table layout in `GCtab.colo` (2/4/8 hash nodes adjacent to the
  colocated array with one-allocation `newtab_small()` creation, a lean
  `lj_tab_free()` path plus `tab_free_inline()`, and pointer-increment
  `lj_tab_dup()` node copying), and a lean
  `lj_alloc_malloc()` smallbin/dv split path with the slow bin/tree/top
  fallback in `malloc_slow()`, plus a lean `lj_alloc_free()` fast path that
  bins both-in-use small chunks directly with cold backward/forward
  consolidation helpers (including in-place replacement for large forward
  tree leaves and an out-of-line leaf detach/reinsert helper), plus an
  inlined empty-main-slot string-key store with the collision/relink/rehash
  path outlined in `lj_tab_newkey_slow()`, an inline sid-hashed string-key
  probe `lj_tab_getstr_fast()` shared by `lj_tab_getstr()`,
  `lj_meta_cache()`, `lj_meta_lookup()` and `lj_meta_tget()` with a cached
  `G(L)` and direct `basemt_it()`/`mmname_str()` string/base-metatable
  lookup, a direct string-receiver/string-key `BC_TGETS` VM helper in
  `src/vm_x64.dasc` (with its `lj_meta_tget()` table-valued `__index` probe
  fallback), a paired-digit plain short-decimal scanner fast path in
  `src/lj_strscan.c` (two digits per loop with the unchanged general
  fallback), word-wise SSE2 dense-array occupancy scans with early density threshold
  exit, wide `0xff` nil fills and `memcpy()` colocated-array separation copies
  in `tab_setint_grow()`, plus word-wise
  SSE2 `string.lower()`/`string.upper()` case conversion and 4-byte
  `string.reverse()` mirroring in `lj_buf.c` whose overlapping first/last
  stores match the 4-byte payload loads of the `lj_str_new()` hit path,
  plus a shared inline digit writer used directly by `lj_strfmt_putint()`
  (with a cold grow helper), an in-capacity short-string copy in
  `lj_buf_putstr()` using overlapping 8/4/2/1-byte loads and stores (longer
  and grow/COW paths in an out-of-line helper), inline integer/nil fast
  paths for `lj_lib_checkint()`/`lj_lib_optint()` in `lj_lib.h` with coercion
  and argument errors in out-of-line `lj_lib_checkint_slow()`/
  `lj_lib_optint_slow()` helpers in `lj_lib.c`, and a direct one-pass
  fractional `digits.digits` TONUM fast path in `lj_strscan_scan()` using
  exact `2^53`-bounded mantissas and a single IEEE division, a paired dense
  append/length fast path in `lj_tab.c`, matcher close-tail helpers plus
  tag-validated compiled-class aliases in `lib_string.c`/`lj_obj.h`/`lj_gc.c`,
  single-call 256-chain string-sweep batches in `lj_gc.c`, direct
  single-range compiled-class run probes and hoisted multi-range end checks
  in `lib_string.c`, dense all-double direct-`.n` swap/pivot sorting in
  `lib_table.c`, plus literal-run
  scanning, flagless `%d`/`%i`/`%s`/`%q` parse dispatch and short
  literal/exact-`%s`/hex/padded-decimal/char/string/`%q`-safe-run conversion
  fast paths in `lj_strfmt.c`, and JIT coroutine resume/yield/wrap
  continuation trims in `src/vm_x64.dasc` (`vm_exit_interp`, `cont_dispatch`,
  `cont_stitch`, `coroutine_resume_wrap` and `coroutine_yield`), constant-base
  `2 ^ int`/`math.pow(2, int)` lowering to `IR_LDEXP` in `lj_opt_narrow.c`,
  and fused explicit `next(t, k)` key lookup/traversal via `lj_tab_next_tv()`
  in `lj_tab.c`/`lj_tab.h`/`lj_record.c`/`lj_record.h`/`lj_ffrecord.c`/
  `lj_ircall.h`, and direct 2..4-argument `string.char()` interning helpers
  in `lj_strfmt.c`/`lj_strfmt.h`/`lj_ffrecord.c`/`lj_ircall.h`/
  `lj_opt_fold.c`, plus the phase-138 direct plain `%.Nf` decimal-grid
  formatting fast path in `lj_strfmt_num.c`, phase-139 direct
  `table.concat()` integral/eighth-fraction G14 numeric writer in
  `lj_buf.c`/`lj_strfmt.h`/`lj_strfmt.c`, phase-140 inline JIT array
  successor for explicit `next(t, k)` in
  `lj_record.c`/`lj_record.h`/`lj_ffrecord.c`, phase-141 inline
  numeric-array serializer put/get fast paths in `lj_serialize.c` plus
  pooled small colocated tables in `lj_obj.h`/`lj_gc.c`/`lj_tab.c`/`lj_tab.h`,
  phase-142 inline short fixed-string scanning with an 8-byte SWAR
  first-byte probe and no-overread short compares in `lj_str.c`, and
  phase-143 inlining `strfmt_fixed()` with shared inline
  `lj_strfmt_wint_core()` integer-part writes in `lj_strfmt_num.c`, and
  phase-144 x64 8-byte word paths for `string.lower`/`upper`/`reverse` with
  out-of-line buffer-grow helpers in `lj_buf.c`, phase-145 inline JIT
  array-part `ITERN` traversal with guarded array loads and `ADD idx + 1`
  control updates in `lj_record.c`, and phase-146 narrowed integral
  constant/runtime numeric modulo divisors with guarded `EQ num`/checked
  `CONV int.num` narrowing in `lj_opt_narrow.c`, phase-147 folded single
  in-range negative-index `string.byte` endpoint guards into one unsigned
  range check in `lj_ffrecord.c`, and phase-148 direct precision-padded
  `%x`/`%X` zero-fill and byte-pair nibble emission in `lj_strfmt.c`, and
  phase-149 guarded inline `string.buffer:reserve()` capacity checks with an
  interpreter grow/compact fallback in `lj_ffrecord.c`.
- Every change is paired with a regression file: the suite now has 162
  regression files, the 101-assertion unit suite and the vendored external
  corpus (504/508, 4 known failures, `./check.sh: OK`), all driven by
  `./check.sh`.
  Phase 95's `test_pattern_match_class_leaf.lua` adds 125 assertions for the
  single-class `string.match()` leaf; phase 96's
  `test_pattern_class_content_cache.lua` adds 830 assertions for the
  content-deduplicated class cache; phase 97's
  `test_table_sort_string_fast.lua` adds 13 grouped assertions for the
  all-string default sort path; phase 98's
  `test_buffer_gc_fastpath.lua` adds 14 assertions for the stock buffer
  finalizer fast path; phase 99's `test_table_dense_growth.lua` adds 32
  assertions for the direct dense-integer array-growth path; phase 100's
  `test_capture_push.lua` adds 49 assertions for inline capture result pushes;
  phase 101's `test_meta_tget_lookup.lua` adds 43 assertions for lean
  string/base-metatable `__index` lookups; phase 102's
  `test_table_dense_scan.lua` adds 42 assertions for word-wise dense-growth
  occupancy scans, wide nil fills and colocated-array separation copies;
  phase 103's `test_pattern_anchor_leaf.lua` adds 783 assertions for lean
  anchored tokenizer pattern leaves; phase 104's
  `test_pattern_gmatch_class_leaf.lua` adds 828 assertions for the dedicated
  class-run `string.gmatch()` iterator leaf and its compiled-class cache;
  phase 106's `test_lib_int_fastpath.lua` adds 86 assertions for the inlined
  integer/nil helper fast paths and their coercion/error behavior; phase 107's
  `test_pattern_class_short.lua` adds 201 assertions for compiled class
  descriptors on short pattern remainders, captures and fallback/error paths;
  phase 108's `test_tgets_string_fastpath.lua` adds 45 assertions for direct
  string-receiver/string-key `BC_TGETS` lookups, custom/mutated string
  metatables, chained `__index` tables, errors and JIT parity;
  phase 109's `test_strscan_short_dec.lua` extension brings that existing
  short-decimal regression to 270 assertions covering two-digit and
  trailing-digit boundaries; phase 110's `test_uclo_dse.lua` adds 169 lines
  covering the DSE call barrier and recorded UCLO frame-sync stores; phase 111's
  `test_table_insert_shift.lua` adds 24 assertions for dense-array interior
  `table.insert()` shifts, holes, pre-sized tables, hash/`t[0]` preservation,
  boundary/error cases, incremental GC steps and JIT/interpreter parity;
  phase 112's `test_strscan_short_frac.lua` adds 138 assertions for the
  fractional TONUM fast path, exact `2^53` boundaries, fallback categories,
  generated digit-model decimals, lexer/coercion paths and JIT parity;
  phase 113's `test_closure_alloc.lua` adds 27 assertions for upvalue-free,
  single-local, single-inherited, multi-upvalue and reloaded empty-upvalue
  closures, sibling upvalue sharing, GC churn and JIT/interpreter parity;
  phase 114's `test_gsub_class_repl.lua` adds 105 assertions for lean
  single-class `gsub` string/number replacements, escapes, limits, long/
  binary subjects, callbacks, fallback shapes, GC stress and JIT parity;
  phase 115's `test_table_sort_number_fast.lua` adds 16 assertions for
  specialized all-number default `table.sort` ordering, int32 boundaries,
  NaN/hash layouts, metatable and mixed-type fallbacks and JIT parity;
  phase 116's `test_table_dense_len_pair.lua` adds 640 assertions for paired
  dense append/length fast paths and their fallbacks; phase 117's
  `test_pattern_class_alias_tag.lua` adds 1156 assertions for close-tail
  helpers, tag-validated aliases, cache eviction/wrap, GC recycling and
  fallback/error paths; phase 118's `test_gc_sweepstr_batch256.lua` adds 89
  assertions for >256-chain string-sweep batches, incremental GC steps while
  interning, dead-string reclamation, dead-head collider chains and JIT parity;
  phase 119's `test_str_alloc_short.lua` adds 7532 assertions for short/medium/
  long intern boundaries, one-byte variants, embedded NULs, arena/pool/sid
  reseed churn, pattern-cache clearing and shared prefix/suffix keys; phase
  120's `test_table_sort_dense_fast.lua` adds 14 assertions for dense-array
  direct-slot default string/number sorts, partition shapes up to 513,
  hash/mixed fallbacks, GC churn, canonical errors and JIT parity; phase
  121's `test_fmt_quoted.lua` adds 25 assertions for batched `%q` escaping,
  every byte alone and before a decimal digit, chunk boundaries, long/binary
  strings, embedded NULs, buffer `putf` growth and JIT parity; phase 122's
  `test_pattern_class_pair_leaf.lua` adds 11,463 assertions for adjacent
  single-byte class-pair leaves, 3+-class runs, templates, callbacks and
  descriptor eviction, limits, embedded NULs and JIT parity; phase 123's
  `test_strscan_chunked_dec.lua` adds 208 assertions for 10..19-digit integer
  and long-decimal fast paths, exact rounding/midpoint ties, format handling
  for lexer/C-parser callers, fallback/malformed categories and JIT parity;
  phase 124's `test_pattern_capture_leaf.lua` adds 4,718 assertions for
  one/two-capture `gmatch` and `gsub` leaves, quantifiers, separators, edits,
  anchors, malformed patterns, limits and number replacements, descriptor
  eviction/GC revalidation and JIT parity; phase 125's
  `test_table_sort_dense_fields.lua` adds 23 assertions for dense all-int,
  mixed-number and all-string default sorts, int32 boundaries, shared-prefix/
  empty/embedded-NUL strings, extra hash keys, hash-part fallback, GC barrier
  churn, canonical mixed errors and JIT parity; phase 126's
  `test_pattern_gcap_generation.lua` adds 853 assertions for
  generation-skip and forced class-slot revalidation, interleaved iterators,
  trailing-literal patterns, `gmatch`/`gsub` parity and JIT parity; phase 127's
  `test_fmt_parse_fastpath.lua` adds 205 assertions for literal/`%%`/NUL/long
  literals, errors, flagless and flagged `%d`/`%i`/`%s`/`%q`, 64-bit ctypes,
  `%q` chunk boundaries, `buffer:putf` and JIT parity; phase 128's
  `test_gc_alloc_churn_stress.lua` adds 29 assertions for live intern-table
  dead-head collider chains, incremental sweeps interleaved with interning,
  string churn, prefix forward merges across treebin boundaries,
  duplicate-size tree nodes, guards/reallocation and JIT churn; phase 129's
  `test_pattern_class_short_scan.lua` adds 11,279 assertions covering all
  0..255 bytes for single-range and map-fallback classes, short runs/gaps
  around the 12-byte probe, class pairs, `gsub`/`find`/`match`/`gmatch`,
  descriptor cache churn and JIT/interpreter parity; phase 130's
  `test_table_sort_double_dense.lua` adds 17 assertions for dense all-double
  sorts across the cutoff, extremes, NaN/hash/metatable fallbacks and JIT
  parity; phase 131 extends `test_fmt_hex_width.lua` to 36 assertions for the
  byte-pair table and direct `%#` alternate-form width/zero/left/case rules;
  phase 132's `test_str_find_capture_leaf.lua` adds 894 assertions for
  three-capture `string.find`/`gmatch`/`gsub` parity, JSON extraction, start
  offsets, empty/embedded-NUL subjects, plain-flag and coercion fallbacks,
  malformed/dynamic patterns, cache eviction/GC reuse and JIT parity;
  phase 133's `test_lex_ident_keyword_scan.lua` adds 244 assertions for every
  keyword, soft-keyword names and statements, lookalike identifiers,
  long/buffer-end identifiers, 1..19 byte streaming chunks, keyword-shaped
  string anchoring under GC, error token names and JIT parity; phase 134's
  `test_coroutine_continuation.lua` adds 36 assertions for multi-result
  resume/wrap, single-result copies, argument/result moves, nil fill,
  dead/error resume, wrap error propagation and JIT/interpreter parity;
  phase 135's `test_pow2_ldexp.lua` adds 18 assertions for constant-base
  power/`LDEXP` parity and trace lowering; phase 136's `test_next_fused.lua`
  adds 14 assertions for mixed array/hash iteration, holes, end-of-traversal,
  key-type transitions, invalid keys, mutation and JIT/interpreter parity;
  phase 137's `test_string_char_fast.lua` adds 29 assertions for 2..4-argument
  output bytes, 0/1/5-argument fallbacks, interning, double inputs, folded
  length and JIT/interpreter error parity; phase 138's
  `test_strfmt_fixed_fast.lua` adds 38 assertions for exact decimal-grid
  formatting, `-0.0`, int32 edges, rounding-tie and flag/precision fallbacks,
  non-finite values, JIT/interpreter parity and `buffer:putf`; phase 140's
  `test_next_array_fastpath.lua` adds 45 assertions for mixed array values,
  holes, mutations, edge keys, JIT/interpreter parity and the inline
  `IR_ALOAD` IR pin; phase 141's `test_serialize_numeric_array_fast.lua`
  adds 125 assertions for module/method numeric-array encode/decode, 1..17
  and large-`n` arrays, offset-0/offset-1 tables, mixed/hole/nested and
  metatable-dictionary fallbacks, crafted partial-tag decode fallbacks, NaN
  canonicalization, malformed/truncated/leftover/depth errors, tiny method
  buffers and JIT parity/tracing; phase 142's `test_str_find_short_fixed.lua`
  adds 12 assertions over more than 10,000 fixed-string cases spanning
  pattern lengths 0..12, every word/tail offset, false first-byte candidates,
  binary/high bytes, start-index forms, random subjects, JIT/interpreter
  parity and a traced benchmark-shaped scan; phase 143's
  `test_strfmt_fixed_inline.lua` adds 22 assertions over exact `%.1f`/`%.2f`
  sign, half/quarter, int32-scaled boundary, off-grid and width fallbacks plus
  model-checked JIT loops and traced `string.format`/`buffer:putf` loops;
  phase 144's `test_strtransform_x64_words.lua` adds 387 assertions over
  lengths 0..40 plus 47..129 and cold-grow 257..4097, exact byte models with
  high bytes/NULs, interning identity, double reverse, and a traced mixed
  length JIT loop with interpreter parity; phase 145's
  `test_itern_array_fastpath.lua` adds 36 assertions for contiguous/mixed-type
  arrays, holes, hash tails, key zero, mutation after trace compilation,
  JIT/interpreter parity and an inline `IR_ALOAD` trace pin; phase 146's
  `test_mod_narrow.lua` adds 104 assertions for constant/runtime integral
  modulo divisors, changing/fractional/large/negative/int32-boundary values,
  `-0.0`/zero-divisor/NaN/infinity/string/table-key coercion, JIT parity and
  the integer-`MOD` IR contract; phase 147's
  `test_string_byte_neg_fast.lua` adds 43 assertions for in-range and dynamic
  negative-index `string.byte` results, explicit equal endpoints, `-0.0` and
  the folded `ULT` IR contract; phase 148's `test_strfmt_hex_prec_fast.lua`
  adds 26 assertions for precision-padded `%x`/`%X`, `bit.tohex()` and
  fallback flags; phase 149's `test_buffer_reserve_inline.lua` adds 40
  assertions for fixed/growth/compaction/COW/empty reserve, error and JIT
  parity, and the inline `UGE`/`BUFHDR`/no-`lj_bufx_more` IR contract.
- The benchmark gate still fails on a checksum change, a trace-count ceiling
  overrun, an unretried abort or a missing benchmark. The `algorithms.lua`
  trace ceiling is 100 (up from 92) to accommodate the 90-92 traces / occasional
  retried `guard would always fail` abort recorded by the Lua-comparator sort
  helper in same-runner A/B runs. Recent full-suite A/Bs recorded 321 traces /
  0 aborts per report on both builds for phases 101, 115, 117 and 118 (phase
  112 recorded 320 / 0), and 324 traces / 1 known retried abort per report on
  both builds for phases 104, 106-109, 111, 113-114, 116, 120 and 121, with
  all 24 per-file `-jv` rows identical. Phase 122 recorded 321 traces / 0
  aborts per report on both builds in four of five reports, with round 5
  differing only at the known layout-sensitive `strfast.lua` split (candidate
  13/0 vs baseline 14/0, candidate 320 vs baseline 321 traces; zero aborts on
  both builds). Phase 123 recorded 321 traces / 0 aborts per report on the
  candidate across all five reports; baseline matched at 321/0 in rounds 2, 3
  and 5, split only at the known `strfast.lua` layout event in round 1
  (baseline 13/0 vs candidate 14/0; baseline 320 vs candidate 321 traces) and
  recorded one known retried `algorithms.lua` helper abort in round 4
  (baseline 92/1 vs candidate 88/0; baseline 325 vs candidate 321 traces).
  Phase 128 recorded 321 traces / 0 aborts per report on both the clean
  baseline and the candidate in all five pinned reports with all 24 per-file
  `-jv` rows identical. Across five paired diagnostic passes Phase 129's
  clean baseline records 321 traces / 0 aborts in every pass and the candidate
  matches its per-file counts on 22 of 24 files in every pass, differing only
  on the layout-sensitive `strfast.lua` (14/0 baseline; candidate 13/0 in two
  passes and 14/0 in three) and `algorithms.lua` (88/0 baseline; candidate
  88/0 in four passes and 92/1 in one, for 320..324 traces / 1 abort across
  the five passes). Phase 130 recorded 321 traces / 0 aborts per report on
  both the clean baseline and the candidate in all five pinned reports with
  all 24 per-file `-jv` rows identical. Phase 131 recorded 321 traces / 0
  aborts per report on both the clean baseline and the candidate in all five
  pinned reports with all 24 per-file `-jv` rows identical. Phase 132's
  separate per-file `-jv` pass recorded 321 traces / 0 aborts on both the
  clean baseline and the candidate with all 24 per-file rows identical.
  Phase 133 recorded 322 traces / 0 aborts per report on the candidate vs
  321 / 0 on the baseline in all five pinned reports, with 22/24 per-file
  `-jv` rows identical and layout-sensitive `algorithms.lua` 90 vs 88 and
  `strfast.lua` 13 vs 14 differing. Phase 134 recorded 324 traces / 1 known
  retried abort per report on both the clean baseline and the candidate in
  all five pinned reports with all 24 per-file `-jv` rows identical.
  Phase 135 recorded 322 traces / 0 aborts per report on both the clean
  baseline and the candidate in all five pinned reports with all 24 per-file
  `-jv` rows identical. Phase 136 recorded candidate per-report counts
  321/2, 323/6, 321/2, 321/2, 323/6 vs baseline 321/2, 323/6, 321/2, 321/2,
  321/2, all raw aborts being known `algorithms.lua` comparator-sort helper
  attempts; 24 per-file `-jv` rows were identical in rounds 1-4 and round 5
  differed only at `algorithms.lua` (candidate 89/2 vs baseline 91/6).
  Phase 137 recorded 322 traces / 0 aborts per report on both the clean
  baseline and the candidate in all five pinned reports with all 24 per-file
  `-jv` rows identical. Phase 138 recorded 322 traces / 0 aborts per report
  on both the clean baseline and the candidate in all five pinned reports
  with all 24 per-file `-jv` rows identical. Phase 139 recorded 322 traces /
  0 aborts per report on both the clean baseline and the candidate in all
  five pinned reports with all 24 per-file `-jv` rows identical. Phase 140
  recorded 322 traces / 0 aborts per report on both the clean baseline and
  the candidate in all five pinned reports with all 24 per-file `-jv` rows
  identical. Phase 141 recorded 322 traces / 0 aborts per report on both the
  clean baseline and the candidate in all five pinned reports with all 24
  per-file `-jv` rows identical. Phase 142 recorded 322 traces / 0 aborts per
  report on both the clean baseline and the candidate in all five pinned
  reports with all 24 per-file `-jv` rows identical. Phase 144 recorded
  either 321 traces / 2 or 323 traces / 6 known retried `algorithms.lua`
  helper aborts per report on both builds, with 23/24 per-file `-jv` rows
  identical in rounds 1, 3 and 5 and all 24/24 in rounds 2 and 4. Phase 143
  recorded 324 traces / 1 known retried `algorithms.lua` helper abort per
  report on both the clean baseline and the candidate in all five pinned
  reports with all 24 per-file `-jv` rows identical. Phase 145 recorded
  baseline 322 traces / 0 aborts vs candidate 323 / 0 every report, differing
  only `iter.lua` 13/0 -> 14/0. Phase 146 recorded baseline 323 traces / 0
  aborts vs candidate 325 / 0 every report, differing only `cdata.lua` 6/0 ->
  8/0. Phase 147 recorded 325 traces / 0 aborts per report on both builds in
  all five pinned reports with all 24 per-file `-jv` rows identical. Phase
  148 recorded 324 traces / 0 aborts per report on both builds in all five
  pinned reports with all 24 per-file `-jv` rows identical. Phase 149
  recorded baseline 325 traces / 0 aborts vs candidate 328 / 0 every report,
  differing only `buffer.lua` 21/0 -> 24/0. Phase 150 recorded 328 traces /
  0 aborts per report on both builds in all five pinned reports with all 24
  per-file `-jv` rows identical. Phase 151 recorded 328 traces / 0 aborts
  per report on both builds in all five pinned reports with all 24 per-file
  `-jv` rows identical. Phase 152 recorded 328 traces / 0 aborts per report
  on both builds in all five pinned reports with all 24 per-file `-jv` rows
  identical. Phase 153 recorded 328 traces / 0 aborts per report on both
  builds in all five pinned reports with all 24 per-file `-jv` rows
  identical.
  Phase 127 recorded 321 traces / 0 aborts per report
  on both the clean baseline and the candidate in all five reports with all
  24 per-file `-jv` rows identical. Phase 126 recorded 324 traces / 1 known retried abort per
  report on both the clean baseline and the candidate in all five reports with
  all 24 per-file `-jv` rows identical. Phase 125 recorded 321 traces / 0 aborts per
  report on both the clean baseline and the candidate in all five reports with
  all 24 per-file `-jv` rows identical. Phase 124 recorded 321 traces / 0
  aborts per report on both
  the clean baseline and the candidate in all five reports with all 24
  per-file `-jv` rows identical. Phase 119 recorded 321 traces / 0
  aborts per report on the candidate vs 324 traces / 1 known retried abort on
  baseline, with 22/24 per-file `-jv` rows identical (only layout-sensitive
  `algorithms.lua` 88/0 vs 92/1 and `strfast.lua` 14/0 vs 13/0 differ).
  Between upstream and this build in the latest post-phase-153 7-round
  comparison, 19 of 24 benchmark files have identical per-file trace counts
  across the seven paired diagnostic passes (`algorithms.lua` candidate 90
  traces / 0 aborts every pass vs upstream 71/0 every pass, `iter.lua`
  candidate 14/0 vs upstream 13/0 every pass for the inline
  array-boundary/value-guard side trace, `cdata.lua` candidate 8/0 vs
  upstream 6/0 every pass for the two narrowed-modulo side paths,
  `buffer.lua` candidate 24/0 vs upstream 21/0 every pass for the three
  phase-149 guarded reserve side paths, and `raw.lua` candidate 13/0 every
  pass vs upstream 13/0 in six passes and 12/0 in one; the other 19 files
  match with 0 aborts in every pass on both builds). Over seven passes
  upstream records 303 traces / 0 aborts in six passes and 302 / 0 in one,
  and the candidate 328 traces / 0 aborts every pass, with every checksum
  agreeing.
  Earlier refreshes saw fewer matching files and a retried
  `buffer.lua` finalizer abort (a known async race at 7/15 baseline, 11/15 ours
  and 7/15 upstream in direct reruns); the phase-76 refresh had no abort for
  our build and two upstream `buffer.lua` recording aborts (rounds 3 and 5),
  the phase-81, phase-82, phase-83, phase-89, post-phase-89, phase-91,
  phase-92, phase-93, post-phase-94 discovery and phase-95 refreshes had no
  upstream aborts (phase 95 records the known candidate guard abort per report), and phase-88 upstream recorded one known async `buffer.lua`
  finalizer abort (round 4).
## Reproduce it

```sh
make -j"$(nproc)"
./check.sh                          # build, unit, regression, external corpus
RUNS=5 ./bench/run_bench.sh         # full markdown report
./bench/run_bench.sh --append BENCH_LOG.md --baseline BENCH_LOG.md
```

For the upstream comparison: `git clone` LuaJIT at `b82d612`, `make` it, copy
both interpreters (with their sibling `jit/` directories) to equal-length
34-byte paths (the latest run uses `/tmp/opencode/p153/upxx/src/luajit`
and `/tmp/opencode/p153/ours/src/luajit`; comparing path lengths controls
the `ffi/memcpy` layout flip documented in the log), then run the two builds
interleaved with relative `bench/*.lua` script arguments and
`LUA_PATH=<binary-dir>/?.lua;;` (the latest refresh alternated build order
over seven rounds and kept all seven reports). The exact commands, the 103-row
table and the control-build checks are in `BENCH_LOG.md`.

## Non-goals and limitations

- The suite measures single-threaded desktop x86-64 LuaJIT behavior with
  tens-of-milliseconds microbenchmarks. It says nothing about memory use,
  startup latency, GC throughput, ARM/MIPS/PowerPC, or large real programs.
- Absolute times are host-specific; only checksums, trace shapes and
  same-host, same-path, interleaved comparisons are portable.
- The geometric mean mixes two allocation-elimination microbenchmarks with
  realistic ones; the per-row table is the honest unit of comparison, and the
  macro-workload A/B is the honest check on real code.
- One old row regressed by 45.9% before it was fixed and `iter/next`
  regressed by 15.9% through string-header locality; phase 52 fixed the
  latter (the latest post-phase-153 refresh reads -50.1% versus upstream,
  9.623 vs 19.293 ms, 1.0%/0.7% spreads, including the phase-140 inline
  array-successor and phase-145 ITERN gains on top of the phase-52 fix;
  post-phase-152 read -50.2%, 9.597 vs 19.282 ms, 1.2%/0.6% spreads;
  post-phase-151 read -48.7%, 8.410 vs 16.387 ms, 0.8%/1.1% spreads;
  post-phase-150 read -32.3%, 10.041 vs 14.821 ms, 4.3%/6.2% spreads;
  post-phase-149 read -49.9%, 9.625 vs 19.227 ms, 1.3%/0.5% spreads;
  post-phase-148 read -50.2%, 9.669 vs 19.402 ms, 1.1%/0.9% spreads;
  post-phase-145 read -49.0%, 8.383 vs 16.423 ms, 0.9%/0.7% spreads;
  post-phase-144 read -49.0%, 8.358 vs 16.391 ms, 0.9%/0.5% spreads; post-phase-143 read -50.7%,
  9.640 vs 19.561 ms, 0.9%/4.5% spreads; post-phase-142 read -49.0%,
  8.382 vs 16.450 ms, 0.9%/0.8% spreads). Both are reported rather
  than averaged away.
