#!/usr/bin/env bash
# settings-test.sh — bin/rexcraft settings and bin/rexcraft-cfg against a temp config; skips without rex
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=../scripts/lib.sh
. "$ROOT/scripts/lib.sh"
REX="$(find_rex 2>/dev/null)" || { echo "settings-test: SKIP (rex not reachable)"; exit 77; }
"$REX" do "$ROOT/scripts/cfg.lua" get=default_agent config=/nonexistent >/dev/null 2>&1 || { echo "settings-test: SKIP (rex not reachable)"; exit 77; }

T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
FAILED=0
bad() { echo "settings-test: FAIL $*"; FAILED=1; }
eq() { [ "$1" = "$2" ] || bad "$3 (got '$1', want '$2')"; }
sha() { shasum -a 256 "$1" | awk '{print $1}'; }

mkdir -p "$T/tmp" "$T/xdg"
export TMPDIR="$T/tmp" XDG_CONFIG_HOME="$T/xdg" REXCRAFT_CONFIG="$T/config.lua" REXCRAFT_NO_RELOAD=1
unset REXCRAFT_RUNTIME
C="$T/config.lua"
RC="$ROOT/bin/rexcraft"
CG="$ROOT/bin/rexcraft-cfg"

seed() {
  cfg_template "$C"
  block_write "$C" "-- >>> rexcraft installer >>>" "-- <<< rexcraft installer <<<" 'cfg.default_agent = "agy"'
  awk '{ print } $0=="-- <<< rexcraft installer <<<" { print "cfg.viewer = {\"less\"}" }' "$C" > "$C.new" && mv "$C.new" "$C"
  rm -f "$C.rexcraft.bak"
}
seed
SEED="$(sha "$C")"

"$RC" settings set agents.codex.panes off > "$T/o1" 2>&1; eq "$?" 0 "set exit"
eq "$(grep -cxF '  ["agents.codex.panes"] = false,' "$C")" 1 "block line"
eq "$(grep -cxF 'cfg.viewer = {"less"}' "$C")" 1 "viewer line intact"
eq "$(grep -cxF 'return cfg' "$C")" 1 "one return cfg"
eq "$(grep -cxF -- '-- >>> rexcraft settings >>>' "$C")" 1 "one block"
eq "$(grep -cxF 'cfg.default_agent = "agy"' "$C")" 1 "installer line intact"

eq "$("$RC" settings get agents.codex.panes)" off "get"
eq "$("$CG" agents.codex.panes)" false "cfg cache"

"$RC" settings set agents.codex.watch split >/dev/null 2>&1
"$RC" settings set subagents.close_after 60 >/dev/null 2>&1
"$RC" settings set guardian.ports off >/dev/null 2>&1
"$RC" settings set dispatch.auto_close 30 >/dev/null 2>&1
eq "$("$RC" settings get dispatch.auto_close)" 30 "get dispatch.auto_close"
"$CG" --refresh
eq "$("$CG" dispatch.auto_close)" 30 "cfg cache dispatch.auto_close"
L="$("$RC" settings list)"
for k in agents.codex.panes agents.codex.watch subagents.close_after guardian.ports dispatch.auto_close; do
  printf '%s\n' "$L" | awk -F'\t' -v k="$k" '$1==k && $2 ~ /\*$/ {f=1} END {exit !f}' || bad "list marks $k"
done
printf '%s\n' "$L" | awk -F'\t' '$1=="guardian.labels" && $2 ~ /\*$/ {f=1} END {exit f}' || bad "list marks an unset key"

"$RC" settings set agents.codex.panes on >/dev/null 2>&1
eq "$(grep -c 'agents.codex.panes' "$C")" 0 "default removes the line"

B="$(sha "$C")"
"$RC" settings set agents.codex.watch sideways >/dev/null 2>"$T/e5"; eq "$?" 2 "bad value exit"
grep -q 'must be one of' "$T/e5" || bad "bad value message"
eq "$(sha "$C")" "$B" "file unchanged after bad value"
"$RC" settings set nope.x on >/dev/null 2>&1; eq "$?" 2 "unknown key exit"

"$RC" settings reset --all >/dev/null 2>&1; eq "$?" 0 "reset exit"
eq "$(sha "$C")" "$SEED" "reset --all restores the seed"

printf 'local cfg = {}\ncfg.viewer = {"less"}\n' > "$C"
B="$(sha "$C")"
"$RC" settings set guardian.ports off >/dev/null 2>&1; eq "$?" 1 "no return cfg exit"
eq "$(sha "$C")" "$B" "file unchanged without return cfg"

printf '{"agents":{"claude":{"watch":"tab"}}}\n' > "$T/rt.json"
eq "$(REXCRAFT_RUNTIME="$T/rt.json" "$CG" agents.claude.watch)" '"tab"' "runtime seam"
eq "$(REXCRAFT_RUNTIME="$T/rt.json" "$CG" agents.nope.watch)" null "missing key"

seed
"$CG" --refresh
eq "$("$CG" subagents.close_after)" null "no such runtime key"
eq "$("$CG" close_after)" 30 "refreshed cache"

RT="$TMPDIR/rexcraft-panes-$(id -u)/runtime.json"
setclose() { sed "s/^return cfg\$/cfg.subagents = { close_after = $1 }\nreturn cfg/" "$C" > "$C.new" && mv "$C.new" "$C"; }
seed
rm -f "$RT"
eq "$("$CG" close_after)" 30 "stale: built when missing"
setclose 60; sleep 1; touch "$C"
eq "$("$CG" close_after)" 60 "stale: rebuilt when the config is newer"
setclose 10; touch -t 202001010000 "$C"; touch "$RT"
eq "$("$CG" close_after)" 60 "stale: kept when the cache is newer than the config"
setclose 5; touch -t 201901010000 "$C"; touch -t 202001010000 "$RT"
eq "$("$CG" close_after)" 5 "stale: rebuilt when config.lua is newer than the cache"

seed
eq "$("$RC" settings < /dev/null | head -1 | cut -f1)" agents.claude.panes "no tty prints the list"
eq "$(sha "$C")" "$SEED" "the list does not write"

if command -v script >/dev/null 2>&1; then
  tui() {
    { printf '%b' "$1"; [ -n "${2:-}" ] && { sleep "$2"; printf '%b' "$3"; }; } | script -q "$T/tui.out" "$RC" settings >/dev/null 2>&1 &
    local p=$!
    ( sleep 20; kill "$p" 2>/dev/null ) &
    local w=$!
    wait "$p"
    kill "$w" 2>/dev/null
    wait "$w" 2>/dev/null
  }
  tui ' q'
  eq "$(grep -cxF '  ["agents.claude.panes"] = false,' "$C")" 1 "tui: space toggles the first row"
  tui '\033[B\033[C\033' 2 'j '
  eq "$(grep -cxF '  ["agents.agy.panes"] = false,' "$C")" 1 "tui: down arrow, right arrow"
  eq "$(grep -c '^  \[' "$C")" 2 "tui: a bare ESC quits before later input"
  tui 'jhq'
  eq "$(grep -c 'agents.agy.panes' "$C")" 0 "tui: left arrow style h undoes a toggle"
  tui 'rq'
  eq "$(grep -c 'agents.claude.panes' "$C")" 0 "tui: r resets the row"
  tui ' q'
  grep -aq 'saved agents.claude.panes = off' "$T/tui.out" || bad "tui: status line shows saved"
  seed
  tui 'jjjjjjjjj q'
  eq "$(grep -cxF '  ["agents.agy.watch"] = "off",' "$C")" 1 "tui: nine downs reach the agy watch row"
  seed
  last=$(( $("$RC" settings list | wc -l) - 1 ))
  for i in $(seq 0 "$last"); do
    keys=""
    for _ in $(seq 1 "$i"); do keys="${keys}j"; done
    [ "$i" = 0 ] && keys=""
    tui "${keys}q"
    n="$(sed "$(printf 's/\033\[2J/@@FRAME@@/')" "$T/tui.out" | awk '/@@FRAME@@/ {n = 0} /^> / {n++} END {print n + 0}')"
    eq "$n" 1 "tui: cursor $i shows exactly one > line"
  done
  cursor_row() { sed "$(printf 's/\033\[2J/@@FRAME@@/')" "$T/tui.out" | awk '/@@FRAME@@/ {r = ""} /^> / {r = substr($0, 3, 44)} END {print r}' | sed 's/[[:space:]]*$//'; }
  burst() { # <count> <escape sequence>
    local b="" i
    for i in $(seq 1 "$1"); do b="$b$2"; done
    tui "${b}q"
  }
  burst 20 '\033[B'
  eq "$(cursor_row)" "Resume droid" "tui: 20 downs sent in one burst land on row 20"
  burst 30 '\033[B'
  eq "$(cursor_row)" "Codex: opens Rex panes" "tui: 30 downs in one burst wrap past the 28 rows to row 3"
  tui 'jjjjjjjjjjjjjjjjjjjjkkkkkjjq'
  eq "$(cursor_row)" "Git tab in project workspaces" "tui: mixed j and k burst (20 down, 5 up, 2 down = row 17)"
else
  echo "settings-test: SKIP tui (script not on PATH)"
fi

[ "$FAILED" = 0 ] && echo "settings-test: PASS" || exit 1
