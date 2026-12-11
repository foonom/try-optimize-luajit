#!/usr/bin/env bash
# Run all bench/*.lua microbenchmarks and report median runtimes plus
# luajit -jv trace/abort counts.
#
# Usage:
#   ./bench/run_bench.sh                 # print a markdown report
#   ./bench/run_bench.sh numeric.lua     # only the named bench files
#   ./bench/run_bench.sh --append FILE   # also append it to FILE
#   ./bench/run_bench.sh --baseline FILE # also diff against a recorded report
#
# A --baseline FILE is any markdown report containing benchmark result rows
# (`| name | median | checksum |`, as printed by this script or committed to
# BENCH_LOG.md); the last report in the file wins. Comparison fails (exit 1)
# when a benchmark is slower than its baseline beyond the tolerance, or when
# its checksum changed (a changed workload is not comparable). Benchmarks only
# present in the baseline are reported as "not measured", so filtered runs work.
#
# Environment:
#   LUAJIT             path to the luajit binary (default: src/luajit)
#   RUNS               number of timed runs per benchmark (default: 5)
#   BASELINE_TOLERANCE allowed per-benchmark slowdown in percent (default: 20)
#   BASELINE_SLACK_MS  absolute per-benchmark slack in milliseconds (default: 0.5)
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
luajit="${LUAJIT:-$root/src/luajit}"
runs="${RUNS:-5}"
append=""
baseline=""
tolerance="${BASELINE_TOLERANCE:-20}"
slack="${BASELINE_SLACK_MS:-0.5}"
filters=()

while [ "$#" -gt 0 ]; do
  case "$1" in
    --append)
      append="${2:?--append requires a file argument}"
      shift 2
      ;;
    --baseline)
      baseline="${2:?--baseline requires a file argument}"
      shift 2
      ;;
    *)
      filters+=( "$1" )
      shift
      ;;
  esac
done

if [ ! -x "$luajit" ]; then
  echo "run_bench.sh: $luajit is not executable; run make first" >&2
  exit 1
fi
case "$runs" in
  ''|*[!0-9]*|0)
    echo "run_bench.sh: RUNS must be a positive integer" >&2
    exit 1
    ;;
esac
if ! awk -v t="$tolerance" 'BEGIN { exit !(t + 0 > 0) }'; then
  echo "run_bench.sh: BASELINE_TOLERANCE must be a positive number (percent)" >&2
  exit 1
fi
if ! awk -v s="$slack" 'BEGIN { exit !(s + 0 >= 0) }'; then
  echo "run_bench.sh: BASELINE_SLACK_MS must be a non-negative number" >&2
  exit 1
fi

# The jit.* diagnostic modules live in src/jit, which is not on the default
# package.path of a freshly built tree. Their vmdef.lua is generated per build
# and asserts the version of the interpreter that generated it, so the modules
# must come from the directory of the binary being run: an overridden LUAJIT is
# then diagnosed with its own modules instead of failing (or, worse, mixing)
# against this tree's. A bare command or a binary with no sibling jit/
# directory falls back to this tree's src/.
bin_dir="$(dirname "$luajit")"
jit_dir="$root/src"
if [ -f "$bin_dir/jit/vmdef.lua" ]; then
  jit_dir="$(cd "$bin_dir" && pwd)"
fi
if [ -n "${LUA_PATH:-}" ]; then
  export LUA_PATH="$jit_dir/?.lua;$LUA_PATH;;"
else
  export LUA_PATH="$jit_dir/?.lua;;"
fi

tmp="$(mktemp -d "${TMPDIR:-/tmp}/luajit-bench.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT

results="$tmp/results.txt"
diagnostics="$tmp/diagnostics.md"
reasons="$tmp/reasons.md"
medians="$tmp/medians.tsv"
report="$tmp/report.md"
: > "$results"
: > "$diagnostics"
: > "$reasons"

# Parse the baseline report before any timing run, so a mistyped or empty
# baseline cannot waste a suite run or silently compare against nothing.
if [ -n "$baseline" ]; then
  if [ ! -r "$baseline" ]; then
    echo "run_bench.sh: cannot read baseline report: $baseline" >&2
    exit 1
  fi
  awk -F '|' '
    {
      name = $2; gsub(/^[ \t]+|[ \t]+$/, "", name)
      med  = $3; gsub(/^[ \t]+|[ \t]+$/, "", med)
      sum  = $4; gsub(/^[ \t]+|[ \t]+$/, "", sum)
      if (name ~ /^[A-Za-z_][A-Za-z0-9_]*\/[A-Za-z0-9_]+$/ &&
          med ~ /^[0-9]+(\.[0-9]+)?$/ && sum ~ /^[0-9]+$/) {
        rows[name] = med "\t" sum
      }
    }
    END { for (name in rows) print name "\t" rows[name] }
  ' "$baseline" | sort > "$tmp/baseline.tsv"
  if [ ! -s "$tmp/baseline.tsv" ]; then
    echo "run_bench.sh: no benchmark rows in baseline report: $baseline" >&2
    echo "run_bench.sh: expected rows like '| algorithms/fib | 31.945 | 25000000 |'" >&2
    exit 1
  fi
fi

shopt -s nullglob
if [ "${#filters[@]}" -gt 0 ]; then
  # Accept either a bare basename (numeric.lua) or a path (bench/numeric.lua).
  files=()
  for name in "${filters[@]}"; do
    base="$(basename "$name")"
    path="$root/bench/$base"
    if [ ! -f "$path" ]; then
      echo "run_bench.sh: no such benchmark file: $name" >&2
      echo "run_bench.sh: available benchmark files:" >&2
      for available in "$root"/bench/*.lua; do
        echo "  $(basename "$available")" >&2
      done
      exit 1
    fi
    files+=( "$path" )
  done
else
  files=( "$root"/bench/*.lua )
fi
if [ ${#files[@]} -eq 0 ]; then
  echo "run_bench.sh: no bench/*.lua files found" >&2
  exit 1
fi

for f in "${files[@]}"; do
  base="$(basename "$f")"

  # One verbose run per file: validate the checksum and collect JIT events.
  "$luajit" -jv "$f" > "$tmp/jv.out" 2> "$tmp/jv.err"
  # bench/lib/jv.lua is the single definition of the -jv line format; the
  # health gate (test/regression/tests/test_bench_suite.lua) parses the same
  # module, so the report and the gate cannot disagree about what an event is.
  # It exits non-zero on format drift, which set -e makes fatal here.
  "$luajit" "$root/bench/lib/jv.lua" "$tmp/jv.err" > "$tmp/jv.tsv"
  traces="$(awk -F '\t' '$1 == "traces" { print $2 }' "$tmp/jv.tsv")"
  aborts="$(awk -F '\t' '$1 == "aborts" { print $2 }' "$tmp/jv.tsv")"
  printf '| %s | %s | %s |\n' "$base" "$traces" "$aborts" >> "$diagnostics"

  # Aggregate abort reasons per file, e.g. "inner loop in root trace at
  # algorithms.lua:23". This is what Phase 2 optimization work targets; the
  # totals alone are too noisy to act on.
  awk -F '\t' -v base="$base" \
    '$1 == "reason" { printf "| %s | %s | %s |\n", base, $2, $3 }' \
    "$tmp/jv.tsv" >> "$reasons"

  for run in $(seq 1 "$runs"); do
    "$luajit" "$f" >> "$results"
  done
done

# Median runtimes per benchmark: name<TAB>median (%.3f)<TAB>checksum.
awk -F '\t' '
  $1 == "BENCH" {
    key = $2
    n[key]++
    v[key, n[key]] = $3
    checksum[key] = $4
  }
  END {
    for (key in n) {
      for (i = 2; i <= n[key]; i++) {
        x = v[key, i]
        j = i - 1
        while (j >= 1 && v[key, j] > x) {
          v[key, j + 1] = v[key, j]
          j--
        }
        v[key, j + 1] = x
      }
      if (n[key] % 2) {
        median = v[key, (n[key] + 1) / 2]
      } else {
        median = (v[key, n[key] / 2] + v[key, n[key] / 2 + 1]) / 2
      }
      printf "%s\t%.3f\t%s\n", key, median, checksum[key]
    }
  }
' "$results" | sort > "$medians"

{
  printf '## Benchmark results (%s)\n\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  printf 'LuaJIT: `%s`\n\n' "$("$luajit" -v 2>&1 | head -n 1)"
  printf 'Timed runs per benchmark: %d (median).\n\n' "$runs"
  printf '| Benchmark | Median (ms) | Checksum |\n'
  printf '| --- | ---: | ---: |\n'
  while IFS=$'\t' read -r name median checksum; do
    printf '| %s | %s | %s |\n' "$name" "$median" "$checksum"
  done < "$medians"

  printf '\n### JIT trace diagnostics (`-jv`, one run per file)\n\n'
  printf '| File | Traces | Aborts |\n'
  printf '| --- | ---: | ---: |\n'
  cat "$diagnostics"

  printf '\n### Abort reasons (`-jv`, one run per file)\n\n'
  if [ -s "$reasons" ]; then
    printf '| File | Count | Reason |\n'
    printf '| --- | ---: | --- |\n'
    cat "$reasons"
  else
    printf 'No aborted trace recordings.\n'
  fi
} > "$report"

comparison_failed=0
if [ -n "$baseline" ]; then
  if ! awk -F '\t' -v tol="$tolerance" -v slack="$slack" \
      -v medfile="$medians" -v blab="$baseline" '
    FILENAME == medfile {
      cur[$1] = $2
      csum[$1] = $3
      corder[++nc] = $1
      next
    }
    {
      if (!($1 in cur)) border[++nb] = $1
      base[$1] = $2
      bsum[$1] = $3
    }
    END {
      printf "\n### Baseline comparison (`--baseline %s`)\n\n", blab
      printf "Allowed slowdown: +%.1f%% and +%.3g ms per benchmark.\n\n", tol, slack
      printf "| Benchmark | Baseline (ms) | Current (ms) | Delta | Checksum | Verdict |\n"
      printf "| --- | ---: | ---: | ---: | --- | --- |\n"
      failures = 0
      for (i = 1; i <= nc; i++) {
        name = corder[i]
        c = cur[name]
        if (!(name in base)) {
          printf "| %s | - | %.3f | - | %s | new |\n", name, c, csum[name]
          continue
        }
        b = base[name]
        allowed = b * (1 + tol / 100) + slack
        delta = b > 0 ? (c - b) / b * 100 : 0
        verdict = "ok"
        if (csum[name] != bsum[name]) {
          verdict = "CHECKSUM " bsum[name] " -> " csum[name]
          failures++
        } else if (c > allowed) {
          verdict = "REGRESSION"
          failures++
        }
        printf "| %s | %.3f | %.3f | %+.1f%% | %s | %s |\n",
          name, b, c, delta, csum[name], verdict
      }
      if (nb > 0) {
        printf "\nBaseline-only benchmarks (not measured in this run): "
        for (i = 1; i <= nb; i++) printf "%s%s", (i > 1 ? ", " : ""), border[i]
        printf "\n"
      }
      printf "\n"
      if (failures > 0) {
        printf "Baseline comparison FAILED: %d regression(s) or checksum change(s).\n", failures
      } else {
        printf "Baseline comparison passed.\n"
      }
      exit failures > 0 ? 1 : 0
    }
  ' "$medians" "$tmp/baseline.tsv" >> "$report"; then
    comparison_failed=1
  fi
fi

cat "$report"

if [ -n "$append" ]; then
  printf '\n' >> "$append"
  cat "$report" >> "$append"
  echo "run_bench.sh: appended report to $append" >&2
fi

if [ "$comparison_failed" -ne 0 ]; then
  echo "run_bench.sh: baseline comparison failed; see the report above" >&2
  exit 1
fi
