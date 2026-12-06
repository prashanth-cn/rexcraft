#!/usr/bin/env bash
# doctor-test.sh — scripts/doctor.sh agent PATH check: login PATH, interactive-only (WARN), PATH-only fallback, missing; fake HOME, stub rex and shell
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
command -v jq >/dev/null 2>&1 || { echo "jq not on PATH"; exit 77; }
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
FAILED=0
bad() { echo "doctor-test: FAIL $*"; FAILED=1; }

mkdir -p "$T/home" "$T/bin"
printf '#!/bin/sh\nexit 0\n' > "$T/bin/rex"
printf '#!/bin/sh\nexit 0\n' > "$T/bin/omp"
cat > "$T/shell" <<SH
#!/bin/sh
# stub login shell: -lc reads \$STUB_LOGIN, -ic reads \$STUB_INTER ("name=path" lines)
case "\$1" in -lc) f="$T/login" ;; -ic) f="$T/inter" ;; *) exit 0 ;; esac
sed -n "s|^\$4=||p" "\$f" | head -n 1
SH
chmod +x "$T/bin/rex" "$T/bin/omp" "$T/shell"
printf 'claude=/stub/login/claude\n' > "$T/login"
printf 'claude=/stub/login/claude\npi=/stub/home/bin/pi\n' > "$T/inter"

JQDIR="$(dirname "$(command -v jq)")"
env -i HOME="$T/home" SHELL="$T/shell" PATH="$T/bin:$JQDIR:/usr/bin:/bin" REX_BIN_DIR="$T/bin" bash "$ROOT/scripts/doctor.sh" > "$T/out" 2>&1
rc=$?
[ "$rc" = 0 ] || bad "doctor exit $rc"
grep -q '^\[OK\]   claude$' "$T/out" || bad "login PATH agent not OK"
grep -q '^\[WARN\] pi is only on your interactive shell PATH (/stub/home/bin); add it to ~/.zprofile so Rex panes and resume can start it$' "$T/out" || bad "interactive-only agent has no WARN"
grep -q '^\[OK\]   omp$' "$T/out" || bad "agent on the doctor PATH only is not OK"
grep -q '^\[WARN\] droid not found' "$T/out" || bad "missing agent has no not-found WARN"
grep -q '^\[OK\]   pi$' "$T/out" && bad "interactive-only agent reported OK"

[ "$FAILED" = 0 ] && echo "doctor-test: PASS" || { sed -n 1,30p "$T/out"; exit 1; }
