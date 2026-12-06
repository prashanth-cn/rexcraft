#!/usr/bin/env bash
# hook-test.sh — bin/rexcraft-hook (agy, codex, copilot, droid): report, label, rules context, panes/labels toggles, no block, subagent pane, context
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
HK="$ROOT/bin/rexcraft-hook"
FX="$ROOT/tests/fixtures/hook"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
FAILED=0
bad() { echo "hook-test: FAIL $*"; FAILED=1; }
eq() { [ "$1" = "$2" ] || bad "$3 (got '$1', want '$2')"; }

mkdir -p "$T/bin" "$T/tmp"
cat > "$T/bin/rex" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$SHIM_LOG"
case "${1:-}" in
  block) echo '{"block":{"label":"shell"}}' ;;
  whoami) [ -n "${SHIM_NO_WHOAMI:-}" ] || echo '{"session_id":"s","window_id":"w","block_id":"b"}' ;;
  __internal)
    [ -n "${SHIM_NO_SESSION_START:-}" ] && { echo "unknown command"; exit 1; }
    printf 'You are in Rex (%s).\nRun `rex session rename <label>`.\n' "${4:-}"
    ;;
esac
SH
chmod +x "$T/bin/rex"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> "%s"\n' "$T/pane.log" > "$T/pane"
chmod +x "$T/pane"

rt() { # agy-panes agy-watch labels
  printf '{"agents":{"agy":{"panes":%s,"watch":"%s"}},"labels":%s,"close_after":30}' "$1" "$2" "$3"
}
hook() { # payload-file event [env...]: stdout of the hook
  local f="$1" ev="$2"; shift 2
  env PATH="$T/bin:$PATH" REX_BIN_DIR="$T/bin" SHIM_LOG="$T/rex.log" REXCRAFT_RUNTIME="$T/rt.json" REXCRAFT_REPORT_TTY="$T/tty" \
    REXCRAFT_AGENT_PID="$$" OSC7577_TOKEN=tok REX_BLOCK=blk TMPDIR="$T/tmp" REXCRAFT_PANE="$T/pane" "$@" "$HK" "${HA:-agy}" "$ev" < "$f"
}
reset() { rm -rf "$T/tmp" "$T/tty" "$T/rex.log" "$T/pane.log"; mkdir -p "$T/tmp"; : > "$T/rex.log"; }
CONV=11111111-2222-3333-4444-555555555555
SIZE() { wc -c < "$T/tty" 2>/dev/null | tr -d ' '; }

rt true off true > "$T/rt.json"
reset
OUT="$(hook "$FX/agy-session-start.json" session-start)"
MSG="$(printf '%s' "$OUT" | jq -r '.injectSteps[0].systemMessage.systemMessage')"
case "$MSG" in *"You are in Rex (agy)."*) ;; *) bad "context lacks rex session-start" ;; esac
case "$MSG" in *"rex session rename"*) ;; *) bad "context lacks session rename guidance" ;; esac
case "$MSG" in *"Rex Spatial"*) ;; *) bad "context lacks the rules" ;; esac
case "$MSG" in *alwaysApply*) bad "front matter not stripped" ;; esac
case "$MSG" in *"Rex: session=s window=w block=b"*) ;; *) bad "context lacks the Rex ids" ;; esac
grep -q '^__internal session-start --agent agy$' "$T/rex.log" || bad "agy did not run rex __internal session-start"
MSG_NOWHO="$(hook "$FX/agy-session-start.json" session-start SHIM_NO_WHOAMI=1 | jq -r '.injectSteps[0].systemMessage.systemMessage')"
case "$MSG_NOWHO" in *"You are in Rex (agy)."*) ;; *) bad "no-whoami context lacks rex session-start" ;; esac
case "$MSG_NOWHO" in *"Rex: block="*) bad "redundant Rex: block= appended when rex session-start succeeded" ;; esac
REC="$(tr -d '\033' < "$T/tty")"
case "$REC" in *"]7577;pid="*) ;; *) bad "no OSC 7577 record" ;; esac
BODY="${REC#*]7577;}"; BODY="${BODY%:mac=*}"
ARGV="$(printf '%s' "$BODY" | sed 's/.*:argv=//; s/:cwd=.*//' | tr ',' '\n' | { cat; echo; } | while read -r p; do printf '%s ' "$(printf '%s' "$p" | base64 -d)"; done)"
eq "$ARGV" "agy --conversation $CONV " "argv"
MAC="${REC#*:mac=}"; MAC="${MAC%%\\*}"
eq "$MAC" "$(printf '%s:%s' "$BODY" tok | shasum -a 256 | awk '{print $1}')" "mac"
grep -q '^api call -s blk session.set_block_label .*agy · demo' "$T/rex.log" || bad "label not set"

S1="$(SIZE)"
hook "$FX/agy-session-start.json" session-start >/dev/null
eq "$(SIZE)" "$S1" "same id reports once"
eq "$(grep -c set_block_label "$T/rex.log")" 1 "same id labels once"

rt false off true > "$T/rt.json"
reset
OUT="$(hook "$FX/agy-session-start.json" session-start)"
MSG="$(printf '%s' "$OUT" | jq -r '.injectSteps[0].systemMessage.systemMessage')"
case "$MSG" in *"You are in Rex (agy)."*) ;; *) bad "panes off dropped rex session-start" ;; esac
case "$MSG" in *"Rex Spatial"*) bad "panes off still included spatial rules" ;; esac
grep -q '^whoami' "$T/rex.log" && bad "panes off called whoami"
[ -s "$T/tty" ] || bad "panes off still reports"
grep -q set_block_label "$T/rex.log" || bad "panes off still labels"
reset
OUT="$(hook "$FX/agy-session-start.json" session-start SHIM_NO_SESSION_START=1)"
eq "$OUT" "{}" "panes off without rex session-start prints {}"

rt true off false > "$T/rt.json"
reset
hook "$FX/agy-session-start.json" session-start >/dev/null
grep -q set_block_label "$T/rex.log" && bad "labels off still labels"
[ -s "$T/tty" ] || bad "labels off must still report"

rt true off true > "$T/rt.json"
reset
OUT="$(hook "$FX/agy-session-start.json" session-start env -u REX_BLOCK)"
eq "$OUT" "{}" "no REX_BLOCK prints {}"
[ ! -e "$T/tty" ] || bad "no REX_BLOCK wrote the tty"

echo transcript > "$T/sub.jsonl"
jq --arg t "$T/sub.jsonl" '.transcriptPath=$t' "$FX/agy-pre-invocation-sub.json" > "$T/sub.json"
rt true split true > "$T/rt.json"
reset
OUT="$(hook "$T/sub.json" pre-invocation)"
eq "$OUT" "{}" "pre-invocation prints {}"
i=0; while [ ! -s "$T/pane.log" ] && [ "$i" -lt 30 ]; do sleep 0.1; i=$((i + 1)); done
eq "$(cut -d' ' -f1-3 "$T/pane.log")" "open agy aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee" "pane open args"
eq "$(awk '{print $NF}' "$T/pane.log")" agy "pane format"
hook "$T/sub.json" pre-invocation >/dev/null; sleep 0.3
eq "$(wc -l < "$T/pane.log" | tr -d ' ')" 1 "subagent opens once"

rt true off true > "$T/rt.json"
reset
hook "$T/sub.json" pre-invocation >/dev/null; sleep 0.3
[ ! -s "$T/pane.log" ] || bad "watch off still opens a pane"

rt true off true > "$T/rt.json"
reset
CTX="$(hook /dev/null context)"
case "$CTX" in *"You are in Rex (agy)."*) ;; *) bad "context lacks rex session-start" ;; esac
case "$CTX" in *"Rex Spatial"*) ;; *) bad "context prints the rules" ;; esac
rt false off true > "$T/rt.json"
CTX="$(hook /dev/null context)"
case "$CTX" in *"You are in Rex (agy)."*) ;; *) bad "context with panes off dropped rex session-start" ;; esac
case "$CTX" in *"Rex Spatial"*) bad "context with panes off still printed spatial rules" ;; esac
eq "$(hook /dev/null context SHIM_NO_SESSION_START=1)" "" "context with panes off and no rex session-start prints nothing"

# codex: context, resume report, no-tty guard (shared daemon), stdin drained on early exits
cat > "$T/bin/ps" <<'SH'
#!/usr/bin/env bash
case "$*" in *tty=*) printf '%s\n' "${PS_TTY-ttys999}" ;; *) exec /bin/ps "$@" ;; esac
SH
chmod +x "$T/bin/ps"
CODEX=22222222-3333-4444-5555-666666666666
HA=codex
rt true off true > "$T/rt.json"
reset
OUT="$(hook "$FX/codex-session-start.json" session-start)"
eq "$(printf '%s' "$OUT" | jq -r '.hookSpecificOutput.hookEventName')" SessionStart "codex output event name"
CTX="$(printf '%s' "$OUT" | jq -r '.hookSpecificOutput.additionalContext')"
case "$CTX" in *"Rex Spatial"*) ;; *) bad "codex context lacks the rules" ;; esac
case "$CTX" in *"You are in Rex"*) bad "codex duplicated rex session-start" ;; esac
grep -q '^__internal session-start' "$T/rex.log" && bad "codex called rex __internal session-start"
CTX_NOWHO="$(hook "$FX/codex-session-start.json" session-start SHIM_NO_WHOAMI=1 | jq -r '.hookSpecificOutput.additionalContext')"
case "$CTX_NOWHO" in *"Rex: block=blk"*) ;; *) bad "codex without whoami lacks Rex: block= fallback" ;; esac
HA=claude
reset
hook /dev/null context >/dev/null
grep -q '^__internal session-start' "$T/rex.log" && bad "claude called rex __internal session-start"
HA=codex
reset
OUT="$(hook "$FX/codex-session-start.json" session-start)"
REC="$(tr -d '\033' < "$T/tty")"
BODY="${REC#*]7577;}"; BODY="${BODY%:mac=*}"
ARGV="$(printf '%s' "$BODY" | sed 's/.*:argv=//; s/:cwd=.*//' | tr ',' '\n' | { cat; echo; } | while read -r p; do printf '%s ' "$(printf '%s' "$p" | base64 -d)"; done)"
eq "$ARGV" "codex resume $CODEX " "codex resume argv"
case "$(hook "$FX/codex-session-start.json" session-start PS_TTY='??')" in *"Rex Spatial"*) ;; *) bad "test seams do not bypass the tty guard" ;; esac
rt true off true | jq '.agents.codex={panes:false,watch:"off"}' > "$T/rt.json"
reset
eq "$(hook "$FX/codex-session-start.json" session-start)" "" "codex panes off prints nothing"
[ -s "$T/tty" ] || bad "codex panes off still reports"

# panes off: no watcher even with watch on; panes on: the watcher starts
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> "%s"\n' "$T/watch.log" > "$T/rexcraft-watch"
chmod +x "$T/rexcraft-watch"
mkdir -p "$T/root/bin"
cp "$ROOT/bin/rexcraft-cfg" "$T/root/bin/"; cp "$T/rexcraft-watch" "$T/root/bin/rexcraft-watch"
rt true split true | jq '.agents.codex={panes:false,watch:"split"}' > "$T/rt.json"
reset; : > "$T/watch.log"
hook "$FX/codex-session-start.json" session-start REXCRAFT_DIR="$T/root" >/dev/null; sleep 0.5
[ ! -s "$T/watch.log" ] || bad "panes off still starts the watcher"
rt true split true | jq '.agents.codex={panes:true,watch:"split"}' > "$T/rt.json"
reset; : > "$T/watch.log"
hook "$FX/codex-session-start.json" session-start REXCRAFT_DIR="$T/root" >/dev/null; sleep 0.5
[ -s "$T/watch.log" ] || bad "panes on does not start the watcher"
rt true off true > "$T/rt.json"

# no-tty guard: seams unset, ps stub says no tty -> no output, no report, no label, no rex call
rt true off true > "$T/rt.json"
ptest() { # <tty-name> [env...]: codex hook with the test seams removed and the payload pid set
  local t="$1"; shift
  jq --arg p "$$" '.pid=($p|tonumber)' "$FX/codex-session-start.json" > "$T/cx.json"
  env PATH="$T/bin:$PATH" REX_BIN_DIR="$T/bin" SHIM_LOG="$T/rex.log" REXCRAFT_RUNTIME="$T/rt.json" PS_TTY="$t" \
    OSC7577_TOKEN=tok REX_BLOCK=blk TMPDIR="$T/tmp" REXCRAFT_PANE="$T/pane" "$@" \
    perl -e 'use POSIX; POSIX::setsid(); exec @ARGV' "$HK" codex session-start < "$T/cx.json"
}
for t in '??' '?' ''; do
  reset
  eq "$(ptest "$t")" "" "codex hook with tty '$t' prints nothing"
  [ ! -e "$T/tty" ] && [ ! -s "$T/rex.log" ] || bad "codex hook with tty '$t' did work"
done
reset
case "$(ptest ttys999 | jq -r '.hookSpecificOutput.additionalContext' 2>/dev/null)" in *"Rex Spatial"*) ;; *) bad "codex hook with a tty prints no context" ;; esac
reset
eq "$(PS_TTY=ttys999 env PATH="$T/bin:$PATH" REX_BIN_DIR="$T/bin" REXCRAFT_RUNTIME="$T/rt.json" REX_BLOCK=blk TMPDIR="$T/tmp" "$HK" codex session-start < "$FX/codex-session-start.json")" "" "codex hook without an agent pid prints nothing"

# stdin is drained before an early exit: a large writer must not get SIGPIPE
reset
mkfifo "$T/fifo"
env -u REX_BLOCK "$HK" codex session-start < "$T/fifo" >/dev/null 2>&1 &
EP=$!
head -c 300000 /dev/zero > "$T/fifo" 2>/dev/null
eq "$?" 0 "early exit drains stdin"
wait "$EP"
HA=agy

# copilot and droid: resume report and label without a tty guard; droid prints context; panes gates context only; token recovery
argv_of() { # decode the argv of the last OSC 7577 record in $T/tty
  local rec body
  rec="$(tr -d '\033' < "$T/tty")"
  body="${rec#*]7577;}"; body="${body%:mac=*}"
  printf '%s' "$body" | sed 's/.*:argv=//; s/:cwd=.*//' | tr ',' '\n' | { cat; echo; } | while read -r p; do printf '%s ' "$(printf '%s' "$p" | base64 -d)"; done
}
COPILOT=33333333-4444-5555-6666-777777777777
DROID=44444444-5555-6666-7777-888888888888
for HA in copilot droid; do
  case "$HA" in copilot) WANT="copilot --resume $COPILOT " ;; droid) WANT="droid --resume $DROID " ;; esac
  rt true off true | jq --arg a "$HA" '.agents[$a]={panes:true,watch:"off"}' > "$T/rt.json"
  reset
  OUT="$(hook "$FX/$HA-session-start.json" session-start PS_TTY='??')"
  eq "$(argv_of)" "$WANT" "$HA resume argv"
  grep -q "^api call -s blk session.set_block_label .*$HA · demo" "$T/rex.log" || bad "$HA label not set"
  if [ "$HA" = droid ]; then
    CTX="$(printf '%s' "$OUT" | jq -r '.hookSpecificOutput.additionalContext')"
    case "$CTX" in *"You are in Rex (droid)."*) ;; *) bad "droid context lacks rex session-start" ;; esac
    case "$CTX" in *"Rex Spatial"*) ;; *) bad "droid context lacks the rules" ;; esac
    eq "$(printf '%s' "$OUT" | jq -r '.hookSpecificOutput.hookEventName')" SessionStart "droid output event name"
  else
    eq "$OUT" "" "copilot prints nothing"
    grep -q '^whoami' "$T/rex.log" && bad "copilot built context it never prints"
    grep -q '^__internal session-start' "$T/rex.log" && bad "copilot ran rex session-start it never prints"
  fi
  rt true off true | jq --arg a "$HA" '.agents[$a]={panes:false,watch:"off"}' > "$T/rt.json"
  reset
  if [ "$HA" = droid ]; then
    CTX="$(hook "$FX/$HA-session-start.json" session-start | jq -r '.hookSpecificOutput.additionalContext')"
    case "$CTX" in *"You are in Rex (droid)."*) ;; *) bad "droid panes off dropped rex session-start" ;; esac
    case "$CTX" in *"Rex Spatial"*) bad "droid panes off still printed spatial rules" ;; esac
    eq "$(hook "$FX/$HA-session-start.json" session-start SHIM_NO_SESSION_START=1)" "" "droid panes off without rex session-start prints nothing"
  else
    eq "$(hook "$FX/$HA-session-start.json" session-start)" "" "$HA panes off prints nothing"
  fi
  eq "$(argv_of)" "$WANT" "$HA panes off still reports"
  grep -q set_block_label "$T/rex.log" || bad "$HA panes off must not stop the label"
  rt true off false | jq --arg a "$HA" '.agents[$a]={panes:true,watch:"off"}' > "$T/rt.json"
  reset
  hook "$FX/$HA-session-start.json" session-start >/dev/null
  grep -q set_block_label "$T/rex.log" && bad "$HA labels off still labels"
  eq "$(argv_of)" "$WANT" "$HA labels off still reports"
  reset
  hook "$FX/$HA-session-start.json" session-start env -u REX_BLOCK >/dev/null
  [ ! -e "$T/tty" ] || bad "$HA without REX_BLOCK wrote the tty"
done

# pi and omp (extension payload with the agent pid): resume report from the payload pid, label, rules context only for pi, omp watcher
PI=55555555-6666-7777-8888-999999999999
jq --arg p "$$" '.pid=($p|tonumber)' "$FX/pi-session-start.json" > "$T/pi.json"
for HA in pi omp; do
  case "$HA" in pi) WANT="pi --session $PI " ;; omp) WANT="omp --resume $PI " ;; esac
  rt true off true | jq --arg a "$HA" '.agents[$a]={panes:true,watch:"off"}' > "$T/rt.json"
  reset
  OUT="$(hook "$T/pi.json" session-start REXCRAFT_AGENT_PID=1)"
  eq "$OUT" "" "$HA session-start prints nothing"
  eq "$(argv_of)" "$WANT" "$HA resume argv"
  case "$(tr -d '\033' < "$T/tty")" in *"]7577;pid=$$:"*) ;; *) bad "$HA report ignores the payload pid" ;; esac
  grep -q "^api call -s blk session.set_block_label .*$HA · demo" "$T/rex.log" || bad "$HA label not set"
  rt true off true | jq --arg a "$HA" '.agents[$a]={panes:false,watch:"off"}' > "$T/rt.json"
  reset
  hook "$T/pi.json" session-start >/dev/null
  eq "$(argv_of)" "$WANT" "$HA panes off still reports"
  grep -q set_block_label "$T/rex.log" || bad "$HA panes off must not stop the label"
  CTX="$(hook /dev/null context)"
  case "$CTX" in *"You are in Rex ($HA)."*) ;; *) bad "$HA context with panes off dropped rex session-start" ;; esac
  case "$CTX" in *"Rex Spatial"*) bad "$HA context with panes off still printed spatial rules" ;; esac
  eq "$(hook /dev/null context SHIM_NO_SESSION_START=1)" "" "$HA context with panes off and no rex session-start prints nothing"
  rt true off false | jq --arg a "$HA" '.agents[$a]={panes:true,watch:"off"}' > "$T/rt.json"
  reset
  hook "$T/pi.json" session-start >/dev/null
  grep -q set_block_label "$T/rex.log" && bad "$HA labels off still labels"
  eq "$(argv_of)" "$WANT" "$HA labels off still reports"
  reset
  hook "$T/pi.json" session-start env -u REX_BLOCK >/dev/null
  [ ! -e "$T/tty" ] || bad "$HA without REX_BLOCK wrote the tty"
  rt true off true | jq --arg a "$HA" '.agents[$a]={panes:true,watch:"off"}' > "$T/rt.json"
  CTX="$(hook /dev/null context)"
  case "$CTX" in *"You are in Rex ($HA)."*) ;; *) bad "$HA context lacks rex session-start" ;; esac
  case "$CTX" in *"Rex Spatial"*) ;; *) bad "$HA context lacks the rules" ;; esac
done
# report event: resume only (no label, no watcher, no context, no output), also with panes off
cp "$ROOT/bin/rexcraft-report" "$T/root/bin/"
for HA in pi omp; do
  case "$HA" in pi) WANT="pi --session $PI " ;; omp) WANT="omp --resume $PI " ;; esac
  rt true off true | jq --arg a "$HA" '.agents[$a]={panes:false,watch:"split"}' > "$T/rt.json"
  reset; : > "$T/watch.log"
  OUT="$(hook "$T/pi.json" report REXCRAFT_AGENT_PID=1 REXCRAFT_DIR="$T/root")"
  eq "$OUT" "" "$HA report prints nothing"
  eq "$(argv_of)" "$WANT" "$HA report re-reports the resume record"
  grep -q set_block_label "$T/rex.log" && bad "$HA report must not label"
  sleep 0.5
  [ ! -s "$T/watch.log" ] || bad "$HA report started a watcher"
  reset
  hook "$T/pi.json" report env -u REX_BLOCK >/dev/null
  [ ! -e "$T/tty" ] || bad "$HA report without REX_BLOCK wrote the tty"
  # the session-start marker must not stop a later report; a second session-start stays quiet
  reset
  hook "$T/pi.json" session-start REXCRAFT_DIR="$T/root" >/dev/null
  s1="$(SIZE)"
  hook "$T/pi.json" session-start REXCRAFT_DIR="$T/root" >/dev/null
  eq "$(SIZE)" "$s1" "$HA second session-start emits nothing"
  hook "$T/pi.json" report REXCRAFT_DIR="$T/root" >/dev/null
  [ "$(SIZE)" -gt "$s1" ] || bad "$HA report after session-start emitted no record"
  s2="$(SIZE)"
  hook "$T/pi.json" report REXCRAFT_DIR="$T/root" >/dev/null
  [ "$(SIZE)" -gt "$s2" ] || bad "$HA second report emitted no record"
done
rm -f "$T/root/bin/rexcraft-report"
HA=agy

# omp watcher: started with the root id, pid and session file only when panes is on and watch is not off; pi never starts one
for HA in omp pi; do
  for mode in split off; do
    for panes in true false; do
      rt true off true | jq --arg a "$HA" --arg m "$mode" --argjson p "$panes" '.agents[$a]={panes:$p,watch:$m}' > "$T/rt.json"
      reset; : > "$T/watch.log"
      hook "$T/pi.json" session-start REXCRAFT_DIR="$T/root" >/dev/null; sleep 0.5
      if [ "$HA" = omp ] && [ "$mode" = split ] && [ "$panes" = true ]; then
        eq "$(cat "$T/watch.log")" "omp $PI $$ /work/demo/.sessions/root.jsonl" "omp watcher args"
      else
        [ ! -s "$T/watch.log" ] || bad "$HA watch=$mode panes=$panes started a watcher"
      fi
    done
  done
done
HA=agy
rt true off true > "$T/rt.json"

# token recovery: no OSC7577_TOKEN in the hook env; the nearest ancestor with our REX_BLOCK has it
mkdir -p "$T/ps"
cat > "$T/ps/ps" <<'SH'
#!/usr/bin/env bash
pid="${*: -1}"
case "$*" in
  *-Eww*) cat "$PSDIR/env.$pid" 2>/dev/null ;;
  *ppid=*) cat "$PSDIR/ppid.$pid" 2>/dev/null ;;
  *) exec /bin/ps "$@" ;;
esac
SH
chmod +x "$T/ps/ps"
export PSDIR="$T/psd"; mkdir -p "$PSDIR"
echo 300 > "$PSDIR/ppid.400"; echo 200 > "$PSDIR/ppid.300"; echo 100 > "$PSDIR/ppid.200"; echo 1 > "$PSDIR/ppid.100"
echo '/bin/droid x HOME=/h REX_BLOCK=blk' > "$PSDIR/env.400"
echo '/bin/node REX_BLOCK=blk2 OSC7577_TOKEN=decoyblk2' > "$PSDIR/env.300"
echo '/bin/zsh OSC7577_TOKEN=decoyother REX_BLOCK=other' > "$PSDIR/env.200"
echo '/bin/Rex A=1 OSC7577_TOKEN=secret-tok B=2 REX_BLOCK=blk' > "$PSDIR/env.100"
HA=droid
rt true off true > "$T/rt.json"
rtok() { reset; hook "$FX/droid-session-start.json" session-start env -u OSC7577_TOKEN PATH="$T/ps:$PATH" REXCRAFT_AGENT_PID=400 2>&1; }
OUT="$(rtok)"
case "$OUT" in *secret-tok*) bad "token printed" ;; esac
eq "$(argv_of)" "droid --resume $DROID " "recovered token reports"
REC="$(tr -d '\033' < "$T/tty")"; BODY="${REC#*]7577;}"; BODY="${BODY%:mac=*}"; MAC="${REC#*:mac=}"; MAC="${MAC%%\\*}"
eq "$MAC" "$(printf '%s:%s' "$BODY" secret-tok | shasum -a 256 | awk '{print $1}')" "recovered token mac"
case "$REC" in *secret-tok*) bad "token in the record" ;; esac
echo '/bin/Rex A=1 OSC7577_TOKEN=secret-tok REX_BLOCK=elsewhere' > "$PSDIR/env.100"
rtok >/dev/null
[ ! -s "$T/tty" ] || bad "token taken from another block"
echo '/bin/Rex A=1 REX_BLOCK=blk' > "$PSDIR/env.100"
rtok >/dev/null
[ ! -s "$T/tty" ] || bad "reported without any token"
echo '/bin/Rex A=1 XOSC7577_TOKEN=nope OSC7577_TOKEN_X=nope REX_BLOCK=blk' > "$PSDIR/env.100"
rtok >/dev/null
[ ! -s "$T/tty" ] || bad "token matched a similar key"

# the report never prints or stores the token; direct calls so output is not discarded
echo '/bin/Rex A=1 OSC7577_TOKEN=secret-tok B=2 REX_BLOCK=blk' > "$PSDIR/env.100"
rrep() { env OSC7577_TOKEN= REX_BLOCK=blk REXCRAFT_AGENT_PID=400 PATH="$T/ps:$PATH" REXCRAFT_REPORT_TTY="$T/tty" TMPDIR="$T/tmp" "$@" timeout 10 "$ROOT/bin/rexcraft-report" droid "$DROID" 2>&1; }
reset
eq "$(rrep)" "" "report prints nothing"
[ -s "$T/tty" ] || bad "direct report with a recovered token wrote nothing"
reset
eq "$(rrep REXCRAFT_HOOK_DEBUG=1)" "" "report with debug prints nothing"
grep -rq secret-tok "$T/tmp" 2>/dev/null && bad "token stored in the state dir"
case "$(tr -d '\033' < "$T/tty")" in *secret-tok*) bad "token in the record" ;; esac

# walk bounds: a ppid cycle ends; the walk stops at pid 1; a token value may contain '='
echo '/bin/Rex A=1 REX_BLOCK=blk' > "$PSDIR/env.100"
echo 400 > "$PSDIR/ppid.100"
reset
rrep >/dev/null
eq "$?" 0 "ppid cycle exit"
[ ! -s "$T/tty" ] || bad "ppid cycle reported"
echo 1 > "$PSDIR/ppid.100"
echo 1 > "$PSDIR/ppid.400"
echo '/bin/launchd OSC7577_TOKEN=pid1tok REX_BLOCK=blk' > "$PSDIR/env.1"
reset
rrep >/dev/null
[ ! -s "$T/tty" ] || bad "token taken from pid 1"
echo 300 > "$PSDIR/ppid.400"
echo '/bin/Rex OSC7577_TOKEN=a=b== REX_BLOCK=blk' > "$PSDIR/env.100"
reset
rrep >/dev/null
REC="$(tr -d '\033' < "$T/tty")"; BODY="${REC#*]7577;}"; BODY="${BODY%:mac=*}"; MAC="${REC#*:mac=}"; MAC="${MAC%%\\*}"
eq "$MAC" "$(printf '%s:%s' "$BODY" 'a=b==' | shasum -a 256 | awk '{print $1}')" "token with '=' in the mac"
HA=agy

[ "$FAILED" = 0 ] && echo "hook-test: PASS" || exit 1
