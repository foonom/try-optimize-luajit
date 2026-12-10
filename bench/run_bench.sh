#!/usr/bin/env bash
# Run all bench/*.lua microbenchmarks and report median runtimes plus
# luajit -jv trace/abort counts.
#
# Usage:
#   ./bench/run_bench.sh                 # print a markdown report
#   ./bench/run_bench.sh numeric.lua     # only the named bench files
#   ./bench/run_bench.sh --append FILE   # also append it to FILE
#
# Environment:
#   LUAJIT      path to the luajit binary (default: src/luajit)
#   RUNS        number of timed runs per benchmark (default: 5)
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
luajit="${LUAJIT:-$root/src/luajit}"
runs="${RUNS:-5}"
append=""
filters=()

while [ "$#" -gt 0 ]; do
  case "$1" in
    --append)
      append="${2:?--append requires a file argument}"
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

# The jit.* diagnostic modules live in src/jit, which is not on the default
# package.path of a freshly built tree.
if [ -n "${LUA_PATH:-}" ]; then
  export LUA_PATH="$root/src/?.lua;$LUA_PATH;;"
else
  export LUA_PATH="$root/src/?.lua;;"
fi

tmp="$(mktemp -d "${TMPDIR:-/tmp}/luajit-bench.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT

results="$tmp/results.txt"
diagnostics="$tmp/diagnostics.md"
reasons="$tmp/reasons.md"
report="$tmp/report.md"
: > "$results"
: > "$diagnostics"
: > "$reasons"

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
  traces="$(grep -Ec '^\[TRACE +[0-9]' "$tmp/jv.err" || true)"
  aborts="$(grep -Ec '^\[(TRACE ---|ABORT)' "$tmp/jv.err" || true)"
  printf '| %s | %s | %s |\n' "$base" "$traces" "$aborts" >> "$diagnostics"

  # Aggregate abort reasons per file, e.g. "inner loop in root trace at
  # algorithms.lua:23". This is what Phase 2 optimization work targets; the
  # totals alone are too noisy to act on.
  grep -E '^\[(TRACE ---|ABORT)' "$tmp/jv.err" 2>/dev/null \
    | sed -E 's/^\[(TRACE ---|ABORT)[^]]*-- ([^]]*)\]$/\2/' \
    | sort | uniq -c | sort -rn \
    | while read -r count reason; do
        printf '| %s | %s | %s |\n' "$base" "$count" "$reason" >> "$reasons"
      done || true

  for run in $(seq 1 "$runs"); do
    "$luajit" "$f" >> "$results"
  done
done

{
  printf '## Benchmark results (%s)\n\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  printf 'LuaJIT: `%s`\n\n' "$("$luajit" -v 2>&1 | head -n 1)"
  printf 'Timed runs per benchmark: %d (median).\n\n' "$runs"
  printf '| Benchmark | Median (ms) | Checksum |\n'
  printf '| --- | ---: | ---: |\n'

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
  ' "$results" | sort | while IFS=$'\t' read -r name median checksum; do
    printf '| %s | %.3f | %s |\n' "$name" "$median" "$checksum"
  done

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

cat "$report"

if [ -n "$append" ]; then
  printf '\n' >> "$append"
  cat "$report" >> "$append"
  echo "run_bench.sh: appended report to $append" >&2
fi
