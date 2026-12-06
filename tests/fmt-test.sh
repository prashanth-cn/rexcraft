#!/usr/bin/env bash
# fmt-test.sh — bin/fmt/<format>.jq against tests/fixtures/fmt/<format>.jsonl: lines and final state
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
FAILED=0
bad() { echo "fmt-test: FAIL $*"; FAILED=1; }
n=0
for src in "$ROOT"/tests/fixtures/fmt/*.jsonl; do
  f="$(basename "$src" .jsonl)"
  n=$((n + 1))
  got="$(jq -R -r -f "$ROOT/bin/fmt/$f.jq" "$src")"
  [ "$got" = "$(cat "${src%.jsonl}.out")" ] || { bad "$f lines"; printf '%s\n' "$got"; }
  got="$(tail -n 1 "$src" | jq -r -f "$ROOT/bin/fmt/$f-state.jq")"
  [ "$got" = "$(cat "${src%.jsonl}.state")" ] || bad "$f state (got '$got')"
done
[ "$n" -gt 0 ] || bad "no fixtures"
# omp: a tool call is a running step, a stopped assistant message is final, a user message is a step
st() { sed -n "$1p" "$ROOT/tests/fixtures/fmt/omp.jsonl" | jq -r -f "$ROOT/bin/fmt/omp-state.jq"; }
[ "$(st 4)" = run ] || bad "omp tool call state (got '$(st 4)')"
[ "$(st 8)" = final ] || bad "omp final answer state (got '$(st 8)')"
[ "$(st 3)" = step ] || bad "omp user message state (got '$(st 3)')"
[ "$FAILED" = 0 ] && echo "fmt-test: PASS" || exit 1
