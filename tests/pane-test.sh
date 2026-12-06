#!/usr/bin/env bash
# pane-test.sh — bin/rexcraft-pane (runtime config from a stub rex): open/line/done, repeat open, watch=off, agent off, no block
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
FAILED=0
bad() { echo "pane-test: FAIL $*"; FAILED=1; }
eq() { [ "$1" = "$2" ] || bad "$3 (got '$1', want '$2')"; }

mkdir -p "$T/bin" "$T/tmp"
cat > "$T/bin/rex" <<'SH'
#!/usr/bin/env bash
if [ "${1:-}" = do ]; then printf '%s\n' "$SHIM_CFG"; exit 0; fi
printf '%s\n' "$*" >> "$SHIM_LOG"
case "${1:-}" in block) echo "${SHIM_BLOCK:-{\"session_id\":\"s1\",\"block\":{\"window_id\":\"w9\"}}}" ;; window) echo '{"window_id":"w1","block_ids":["b1"]}' ;; split) echo '{"block_id":"b2"}' ;; esac
SH
chmod +x "$T/bin/rex"

pane() { env PATH="$T/bin:$PATH" REX_BIN_DIR="$T/bin" TMPDIR="$T/tmp" REXCRAFT_CONFIG="$T/none.lua" SHIM_LOG="$T/rex.log" SHIM_CFG="$CFG" "$@"; }
reset() { rm -rf "$T/tmp"/* "$T/rex.log" "$T/none.lua"; : > "$T/rex.log"; }
wait_log() { local i=0; while [ "$(wc -l < "$T/rex.log")" -lt "$1" ] && [ "$i" -lt 50 ]; do sleep 0.1; i=$((i + 1)); done; }
S="$T/tmp/rexcraft-panes-$(id -u)"
rt() { # claude-watch codex-watch close agy-watch: runtime JSON
  printf '{"agents":{"claude":{"panes":true,"watch":"%s"},"codex":{"panes":true,"watch":"%s"},"agy":{"panes":true,"watch":"%s"}},"close_after":%s}' "$1" "$2" "${4:-off}" "$3"
}

CFG="$(rt split off 7)"
reset
pane env REX_BLOCK=test "$ROOT/bin/rexcraft-pane" open claude a1 "Explore: list $(printf '\001')files" || bad "open exit"
wait_log 1
eq "$(wc -l < "$T/rex.log" | tr -d ' ')" 1 "one rex call"
grep -q '^split -b test --split=right --ratio 35 --focus=false --label Explore: list  files -- .*/bin/rexcraft-tail .*/claude-a1.log 7 .*/claude-a1.done$' "$T/rex.log" || { bad "split argv"; cat "$T/rex.log"; }
[ -e "$S/claude-a1.log" ] || bad "log missing"
[ "$(stat -f %Lp "$S" 2>/dev/null || stat -c %a "$S")" = 700 ] || bad "state dir mode"

pane "$ROOT/bin/rexcraft-pane" line claude a1 "first
second" ; pane "$ROOT/bin/rexcraft-pane" line claude a1 "$(printf 'x%.0s' $(seq 1 400))"
eq "$(sed -n 1p "$S/claude-a1.log")" "first second" "line cleaned"
eq "$(sed -n 2p "$S/claude-a1.log" | wc -c | tr -d ' ')" 301 "line cut to 300"
pane "$ROOT/bin/rexcraft-pane" done claude a1 "result
text"
eq "$(sed -n 3p "$S/claude-a1.log")" "── done ──" "done marker"
eq "$(sed -n 4,5p "$S/claude-a1.log" | tr '\n' '|')" "result|text|" "done text"
[ -e "$S/claude-a1.done" ] || bad "done file missing"
pane "$ROOT/bin/rexcraft-pane" line claude a1 "late"
eq "$(grep -c late "$S/claude-a1.log")" 0 "line after done"

pane env REX_BLOCK=test "$ROOT/bin/rexcraft-pane" open claude a1 "again"; sleep 0.5
eq "$(wc -l < "$T/rex.log" | tr -d ' ')" 1 "second open for the same id does nothing"

pane env REX_BLOCK=test "$ROOT/bin/rexcraft-pane" open codex c1 "x"; sleep 0.5
eq "$(wc -l < "$T/rex.log" | tr -d ' ')" 1 "agent disabled opens nothing"
[ ! -e "$S/codex-c1.log" ] || bad "log for disabled agent"

CFG="$(rt split off 30)"
reset
mkdir -p "$S"
: > "$S/claude-old.log"; : > "$S/claude-new.log"; touch -t 202001010000 "$S/claude-old.log"
pane env REX_BLOCK=test "$ROOT/bin/rexcraft-pane" open claude p1 "x"; wait_log 1
[ ! -e "$S/claude-old.log" ] || bad "open keeps a state file older than a day"
[ -e "$S/claude-new.log" ] || bad "open removed a fresh state file"

CFG="$(rt off off 30)"
reset
pane env REX_BLOCK=test "$ROOT/bin/rexcraft-pane" open claude b1 "x"; sleep 0.5
eq "$(wc -l < "$T/rex.log" | tr -d ' ')" 0 "watch=off opens nothing"

CFG="$(rt split off 30)"
reset
pane env -u REX_BLOCK "$ROOT/bin/rexcraft-pane" open claude n1 "x"; sleep 0.5
eq "$(wc -l < "$T/rex.log" | tr -d ' ')" 0 "no REX_BLOCK opens nothing"

reset
pane env REX_BLOCK=test "$ROOT/bin/rexcraft-pane" line claude zz "x"; pane "$ROOT/bin/rexcraft-pane" done claude zz "x"
[ ! -e "$S/claude-zz.log" ] || bad "line or done created a log"

CFG="$(rt tab off 30)"
reset
pane env REX_BLOCK=test REX_SESSION=s1 "$ROOT/bin/rexcraft-pane" open claude t1 "one"; wait_log 2
pane env REX_BLOCK=test REX_SESSION=s1 "$ROOT/bin/rexcraft-pane" open claude t2 "two"; wait_log 4
pane env REX_BLOCK=test REX_SESSION=s1 "$ROOT/bin/rexcraft-pane" open claude t3 "three"; wait_log 6
grep -q '^window new -s test Subagents --focus=false --json -- ' "$T/rex.log" || bad "tab window"
eq "$(grep -c '^window new' "$T/rex.log")" 1 "one Subagents window"
grep -q '^split -b b1 --split=right --focus=false --label two --json ' "$T/rex.log" || bad "second pane right of first"
grep -q '^split -b b2 --split=below --focus=false --label three --json ' "$T/rex.log" || bad "third pane below second"

CFG="$(rt split off 30 | jq -c '.agents.claude.panes=false')"
reset
pane env REX_BLOCK=test "$ROOT/bin/rexcraft-pane" open claude pf1 "x"; sleep 0.5
eq "$(wc -l < "$T/rex.log" | tr -d ' ')" 0 "panes=false opens nothing"

CFG="$(rt float off 30 | jq -c ".watch_bounds=[0.1,0.2,0.3,0.4]")"
reset
pane env REX_BLOCK=test "$ROOT/bin/rexcraft-pane" open claude f1 "float one"; wait_log 2
eq "$(grep -c '^api call -s test session.new_layer ' "$T/rex.log")" 1 "float opens one layer"
eq "$(grep -c '^split ' "$T/rex.log")" 0 "float does not split"
LAYER="$(grep '^api call -s test session.new_layer ' "$T/rex.log" | sed 's/^api call -s test session.new_layer //')"
eq "$(printf '%s' "$LAYER" | jq -c '[.focus, .session_id, .window_id, .layout.block.label]')" '[false,"s1","w9","float one"]' "float layer args"
eq "$(printf '%s' "$LAYER" | jq -c .bounds)" "[0.1,0.2,0.3,0.4]" "float bounds"
eq "$(printf '%s' "$LAYER" | jq -r '.layout.block.options.command[0] | split("/") | .[-1]')" rexcraft-tail "float command"

CFG="$(rt float off 30)"
reset
pane env REX_BLOCK=test SHIM_BLOCK='{}' "$ROOT/bin/rexcraft-pane" open claude f2 "float refused"; wait_log 2
eq "$(grep -c '^api call ' "$T/rex.log")" 0 "refused float opens no layer"
eq "$(grep -c '^split -b test --split=right ' "$T/rex.log")" 1 "refused float falls back to a split"

OUT="$(pane env REX_BLOCK=test "$ROOT/bin/rexcraft-pane" open claude q1 "x" 2>&1)"; eq "$OUT" "" "quiet"

printf 'a\nb\n' > "$T/src.log"; : > "$T/d.done"
OUT="$("$ROOT/bin/rexcraft-tail" "$T/src.log" 0 "$T/d.done" 2>&1)"
eq "$OUT" "$(printf 'a\nb')" "tail prints the log then stops at done"
OUT="$("$ROOT/bin/rexcraft-tail" "$T/missing.log" 0 "$T/d.done" 2>&1)"
eq "$OUT" "transcript unavailable" "tail with no source"

# agy: bridge opens one pane per subagent conversation; the viewer formats the transcript
BR="$ROOT/agy-plugin/scripts/rex-bridge.sh"
TR="$T/transcript.jsonl"
cat > "$TR" <<'EOF'
{"type":"SYSTEM_MESSAGE","status":"DONE","content":"hidden\n[Message] sender=x content=Count the files\nmore"}
{"type":"USER_INPUT","status":"DONE","content":"user words"}
{"type":"PLANNER_RESPONSE","status":"DONE","content":"Looking <system-reminder>secret\nreminder</system-reminder>around","tool_calls":[{"name":"run_command","args":{"CommandLine":"ls   -la","toolSummary":"x"}}]}
{"type":"GENERIC","status":"RUNNING","content":"working"}
{"type":"GENERIC","status":"DONE","content":"out"}
{"type":"PLANNER_RESPONSE","status":"DONE","tool_calls":[{"name":"read_file","args":{"Path":"/a/b"}}]}
{"type":"GENERIC","status":"ERROR","content":"boom"}
not json
{"type":"PLANNER_RESPONSE","status":"DONE","content":"All done"}
EOF
bridge() { # payload; env from CFG
  printf '%s' "$1" | pane env REX_BLOCK=test REXCRAFT_DIR="$ROOT" "$BR" pre-invocation
}
SUBP='{"conversationId":"sub-1","rootConversationId":"root-1","invocationNum":0,"transcriptPath":"'"$TR"'"}'
ROOTP='{"conversationId":"root-1","rootConversationId":"root-1","invocationNum":1,"transcriptPath":"'"$TR"'"}'
CFG="$(rt off off 5 split)"
reset
eq "$(bridge "$ROOTP")" "{}" "root hook prints {}"; sleep 0.5
eq "$(wc -l < "$T/rex.log" | tr -d ' ')" 0 "root conversation opens nothing"
eq "$(bridge "$SUBP")" "{}" "subagent hook prints {}"; wait_log 1
bridge "$SUBP" >/dev/null; bridge "$SUBP" >/dev/null; sleep 0.5
eq "$(wc -l < "$T/rex.log" | tr -d ' ')" 1 "subagent opens exactly once"
grep -q "^split -b test --split=right --ratio 35 --focus=false --label agy subagent Count the files -- .*/bin/rexcraft-tail $TR 5 .*/agy-sub-1.done agy" "$T/rex.log" || { bad "agy split argv"; cat "$T/rex.log"; }
bridge '{"conversationId":"sub-2","rootConversationId":"root-1","transcriptPath":"'"$T"'/none.jsonl"}' >/dev/null; sleep 0.5
eq "$(wc -l < "$T/rex.log" | tr -d ' ')" 1 "missing transcript opens nothing"

OUT="$(REXCRAFT_IDLE=1 "$ROOT/bin/rexcraft-tail" "$TR" 0 "$T/never.done" agy 2>&1)"
WANT="$(printf '%s\n' 'Looking around  → run_command ls -la' '✓' '→ read_file /a/b' '✗' 'All done' '── done ──')"
eq "$OUT" "$WANT" "agy transcript formatted"
OUT="$(REXCRAFT_IDLE=1 "$ROOT/bin/rexcraft-tail" "$ROOT/tests/fixtures/fmt/codex.jsonl" 0 "$T/never.done" codex 2>&1)"
eq "$(printf '%s\n' "$OUT" | grep -c '^── done ──$')" 1 "codex pane prints done once"
SP="$(sh -c 'echo $$')"
OUT="$(REXCRAFT_IDLE=30 "$ROOT/bin/rexcraft-tail" "$TR" 0 "$T/never.done" agy "$SP" 2>&1)"
eq "$(printf '%s' "$OUT" | tail -n 1)" "── done ──" "agy viewer ends when the agy process is gone"

CFG="$(rt off off 30 off)"
reset
bridge "$SUBP" >/dev/null; sleep 0.5
eq "$(wc -l < "$T/rex.log" | tr -d ' ')" 0 "agy watch=off opens nothing"
CFG="$(rt split split 30 off)"
reset
bridge "$SUBP" >/dev/null; sleep 0.5
eq "$(wc -l < "$T/rex.log" | tr -d ' ')" 0 "agy agent off opens nothing"
CFG="$(rt off off 30 split)"
reset
printf '%s' "$SUBP" | pane env -u REX_BLOCK REXCRAFT_DIR="$ROOT" "$BR" pre-invocation >/dev/null; sleep 0.5
eq "$(wc -l < "$T/rex.log" | tr -d ' ')" 0 "agy without REX_BLOCK opens nothing"

# the bridge skips the pane call when the runtime config says agy watch is off
mkdir -p "$T/fake/bin"
printf '#!/usr/bin/env bash\necho "$*" >> "%s"\n' "$T/stub.log" > "$T/fake/bin/rexcraft-pane"
printf '#!/usr/bin/env bash\ncat "%s"\n' "$T/watchval" > "$T/fake/bin/rexcraft-cfg"
chmod +x "$T/fake/bin/rexcraft-pane" "$T/fake/bin/rexcraft-cfg"
stub_bridge() { printf '%s' "$SUBP" | pane env REX_BLOCK=test REXCRAFT_DIR="$T/fake" "$BR" pre-invocation >/dev/null; sleep 0.5; }
reset; rm -f "$T/stub.log"; : > "$T/stub.log"
echo '"off"' > "$T/watchval"
stub_bridge
eq "$(wc -l < "$T/stub.log" | tr -d ' ')" 0 "bridge skips the pane when the config says off"
reset; : > "$T/stub.log"
echo '"split"' > "$T/watchval"
stub_bridge
eq "$(wc -l < "$T/stub.log" | tr -d ' ')" 1 "bridge calls the pane when the config says on"

[ "$FAILED" = 0 ] && echo "pane-test: PASS" || exit 1
