#!/usr/bin/env bash
# checklist-test.sh — lib.sh checklist driven through a pty with script; skips without script
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
command -v script >/dev/null 2>&1 || { echo "checklist-test: SKIP (script not on PATH)"; exit 77; }
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
FAILED=0
bad() { echo "checklist-test: FAIL $*"; FAILED=1; }
eq() { [ "$1" = "$2" ] || bad "$3 (got '$1', want '$2')"; }

cat > "$T/drv.sh" <<DRV
. "$ROOT/scripts/lib.sh"
out="\$(checklist "Pick" "b,c" "a|Alpha" "b|Beta" "c|Gamma" "d|Delta")"
echo "rc=\$? out=[\$out]" > "$T/res"
DRV

# pick <input> [<delay> <more input>]: the driver's result line
pick() {
  rm -f "$T/res"
  { printf '%b' "$1"; [ -n "${2:-}" ] && { sleep "$2"; printf '%b' "$3"; }; } | script -q "$T/pty.out" bash "$T/drv.sh" >/dev/null 2>&1 &
  local p=$!
  ( sleep 20; kill "$p" 2>/dev/null ) >/dev/null 2>&1 &
  local w=$!
  wait "$p"
  kill "$w" 2>/dev/null
  wait "$w" 2>/dev/null
  cat "$T/res" 2>/dev/null
}

eq "$(pick '\n')" "rc=0 out=[b c]" "enter keeps the preselection"
eq "$(pick ' \n')" "rc=0 out=[a b c]" "space toggles the first row on"
eq "$(pick 'j \n')" "rc=0 out=[c]" "j then space toggles the second row off"
eq "$(pick 'k \n')" "rc=0 out=[b c d]" "k wraps to the last row"
eq "$(pick '\033[B\033[B \n')" "rc=0 out=[b]" "down arrows move"
eq "$(pick '\033[B\033[B\033[A \n')" "rc=0 out=[c]" "up arrow moves back"
eq "$(pick 'a\n')" "rc=0 out=[a b c d]" "a selects all"
eq "$(pick 'aa\n')" "rc=0 out=[]" "a twice clears all"
eq "$(pick 'q')" "rc=1 out=[]" "q aborts"
grep -aq 'Aborted; nothing changed.' "$T/pty.out" || bad "q prints the abort message"
eq "$(pick '\033' 3 '\n')" "rc=1 out=[]" "a bare Esc aborts before a later enter"
eq "$(pick 'jjjjjjjjjjjjjjjjjjjjjj \n')" "rc=0 out=[b]" "a burst of 22 downs wraps twice and lands on row 3"
[ "$(grep -ac '\[x\] Beta' "$T/pty.out")" -ge 1 ] || bad "draws a checked row"

rm -f "$T/res"
perl -e 'use POSIX; POSIX::setsid(); exec @ARGV' bash "$T/drv.sh" </dev/null >/dev/null 2>&1
eq "$(cat "$T/res" 2>/dev/null)" "rc=2 out=[]" "no controlling terminal returns 2 with empty stdout"

[ "$FAILED" = 0 ] && echo "checklist-test: PASS" || exit 1
