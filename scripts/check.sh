#!/usr/bin/env bash
# rexcraft checks: syntax, lint, JSON, agy plugin, config load, tests. --hygiene adds a leak scan.
set -u

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT" || exit 1
# shellcheck source=lib.sh
. "$ROOT/scripts/lib.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
FAILED=0
HYGIENE=0
[ "${1:-}" = "--hygiene" ] && HYGIENE=1

pass() { echo "PASS $1"; }
fail() { echo "FAIL $1"; FAILED=1; }
skip() { echo "SKIP $1"; }
step() { # name, command...
  local name="$1"; shift
  if "$@" > "$TMP/step.log" 2>&1; then pass "$name"; else fail "$name"; sed 's/^/  /' "$TMP/step.log"; fi
}

SH_FILES=()
while IFS= read -r f; do SH_FILES+=("$f"); done < <(git ls-files '*.sh')
for f in bin/*; do [ -f "$f" ] && SH_FILES+=("$f"); done
[ -f install.sh ] && ! git ls-files --error-unmatch install.sh >/dev/null 2>&1 && SH_FILES+=(install.sh)

syntax() {
  local rc=0 f
  for f in "${SH_FILES[@]}"; do bash -n "$f" || rc=1; done
  zsh -n shell/rexcraft.zsh || rc=1
  return $rc
}
step "bash/zsh syntax" syntax

if command -v shellcheck >/dev/null 2>&1; then
  step "shellcheck" shellcheck -S warning -e SC1010 "${SH_FILES[@]}"
else
  skip "shellcheck (not installed)"
fi

json_check() {
  local rc=0 f
  while IFS= read -r f; do jq empty "$f" || { echo "$f"; rc=1; }; done < <(git ls-files '*.json')
  return $rc
}
step "json" json_check

if command -v agy >/dev/null 2>&1; then
  step "agy plugin validate" agy plugin validate ./agy-plugin --strict
else
  skip "agy plugin validate (agy not installed)"
fi

if command -v claude >/dev/null 2>&1; then
  step "claude plugin validate" claude plugin validate claude-mod
  step "claude plugin test" claude plugin test claude-mod
else
  skip "claude plugin validate and test (claude not installed)"
fi

REX_BIN="$(find_rex 2>/dev/null || true)"
config_load() { # config path
  REXCRAFT_CONFIG="$1" "$REX_BIN" config check "$TMP/init.lua" > "$TMP/cc.log" 2>&1 || { cat "$TMP/cc.log"; return 1; }
  if grep -E '^(warning|error) ' "$TMP/cc.log"; then return 1; fi
  return 0
}
if [ -n "$REX_BIN" ]; then
  cat > "$TMP/init.lua" <<LUA
package.path = "$ROOT/lua/?.lua;$ROOT/lua/?/init.lua;" .. package.path
require("rexcraft").setup()
LUA
  step "config load (defaults)" config_load /nonexistent
  [ -f tests/fixtures/config.lua ] && step "config load (fixture)" config_load "$ROOT/tests/fixtures/config.lua"
  [ -f tests/unit.lua ] && step "rex do tests/unit.lua" "$REX_BIN" do tests/unit.lua
  [ -f scripts/keytable.lua ] && step "rex do keytable check" "$REX_BIN" do scripts/keytable.lua check=1
else
  skip "config load and rex scripts (rex not installed)"
fi
docs_ok() { # README stays short; every relative link in README and docs resolves
  [ "$(wc -l < README.md)" -le 100 ] || { echo "README.md is over 100 lines"; return 1; }
  local f l d rc=0
  for f in README.md docs/*.md; do
    d="$(dirname "$f")"
    while IFS= read -r l; do
      [ -n "$l" ] || continue
      [ -e "$d/$l" ] || { echo "$f: broken link $l"; rc=1; }
    done < <(grep -oE '\]\([^)#: ]+[)#]' "$f" | sed 's/^](//; s/[)#]$//')
  done
  return $rc
}
step "docs: README length and links" docs_ok
run_test() { # exit 77 = skipped; the test's last output line is the reason
  local t="$1" rc
  bash "$t" > "$TMP/step.log" 2>&1; rc=$?
  if [ "$rc" = 0 ]; then pass "$t"
  elif [ "$rc" = 77 ]; then skip "$t ($(tail -n 1 "$TMP/step.log"))"
  else fail "$t"; sed 's/^/  /' "$TMP/step.log"; fi
}
for t in tests/*-test.sh; do run_test "$t"; done
no_leaks() { ! pgrep -fl 'rexcraft-watch .*aaaaaaaa-'; }
step "no leaked test watchers" no_leaks

if [ "$HYGIENE" = 1 ]; then
  hygiene() {
    local out extra
    local deny='/Users/[a-z]'
    if [ -f .hygiene.local ]; then
      extra="$(awk 'NF' .hygiene.local | paste -sd'|' -)"
      [ -n "$extra" ] && deny="$deny|$extra"
    fi
    out="$(git ls-files -z | grep -zvE '^tasks/|^scripts/check.sh$' | xargs -0 grep -nIE "$deny")"
    [ -z "$out" ] || { echo "$out"; return 1; }
  }
  step "hygiene" hygiene
fi

if [ "$FAILED" = 0 ]; then echo "check: PASS"; else echo "check: FAIL"; exit 1; fi
