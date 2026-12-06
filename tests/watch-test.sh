#!/usr/bin/env bash
# watch-test.sh — bin/rexcraft-watch (codex): child and grandchild rollouts get a pane, others do not; one watcher per root; exits with the agent
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
W="$ROOT/bin/rexcraft-watch"
T="$(mktemp -d)"
WP=0 SP=0 W2=0 OP=0 OS=0
trap 'kill "$WP" "$W2" "$SP" "$OP" "$OS" 2>/dev/null; rm -rf "$T"' EXIT
FAILED=0
bad() { echo "watch-test: FAIL $*"; FAILED=1; }
eq() { [ "$1" = "$2" ] || bad "$3 (got '$1', want '$2')"; }

mkdir -p "$T/tmp"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> "%s"\n' "$T/pane.log" > "$T/pane"
chmod +x "$T/pane"
: > "$T/pane.log"
DAY="$T/c/sessions/$(date +%Y/%m/%d)"
mkdir -p "$DAY"
RID=aaaaaaaa-0000-4000-8000-000000000000
CID=aaaaaaaa-0000-4000-8000-000000000001
GID=aaaaaaaa-0000-4000-8000-000000000002
meta() { # id parent nick path
  jq -cn --arg i "$1" --arg p "$2" --arg n "$3" --arg a "$4" '{type:"session_meta",payload:({id:$i,thread_source:"subagent",agent_nickname:$n,agent_path:$a} + (if $p == "" then {} else {parent_thread_id:$p} end))}'
}
lines() { wc -l < "$T/pane.log" | tr -d ' '; }
wait_lines() { local i=0; while [ "$(lines)" -lt "$1" ] && [ "$i" -lt 40 ]; do sleep 0.1; i=$((i + 1)); done; }
watch() { exec env CODEX_HOME="$T/c" TMPDIR="$T/tmp" REXCRAFT_PANE="$T/pane" "$W" codex "$RID" "$SP" "$@"; }

# a resumed root: a finished child older than the watcher is ignored
OLD=aaaaaaaa-0000-4000-8000-0000000000ff
meta "$OLD" "$RID" Old o > "$DAY/rollout-2026-01-01T00-00-00-$OLD.jsonl"
: > "$T/root.jsonl"
touch -t 201901010000 "$T/root.jsonl"
touch -t 202001010000 "$DAY/rollout-2026-01-01T00-00-00-$OLD.jsonl"

sleep 60 &
SP=$!
watch "$T/root.jsonl" > /dev/null 2>&1 &
WP=$!
sleep 0.5
meta "$RID" "" Root root > "$DAY/rollout-2026-01-01T00-00-00-$RID.jsonl"

meta "$CID" "$RID" Nick x > "$DAY/rollout-2026-01-01T00-00-01-$CID.jsonl"
wait_lines 1
eq "$(sed -n 1p "$T/pane.log")" "open codex $CID codex Nick: x $DAY/rollout-2026-01-01T00-00-01-$CID.jsonl $SP codex" "child pane args"

meta "$GID" "$CID" Grand y > "$DAY/rollout-2026-01-01T00-00-02-$GID.jsonl"
wait_lines 2
eq "$(sed -n 2p "$T/pane.log" | cut -d' ' -f1-3)" "open codex $GID" "grandchild pane"

meta bbbbbbbb-0000-4000-8000-000000000009 bbbbbbbb-0000-4000-8000-000000000008 Other z > "$DAY/rollout-2026-01-01T00-00-03-other.jsonl"
printf '{"type":"session_meta","payl' > "$DAY/rollout-2026-01-01T00-00-04-partial.jsonl"
sleep 2.5
eq "$(lines)" 2 "unrelated and partial rollouts open nothing, repeats open nothing"

# a second watcher for the same root exits at once
watch > /dev/null 2>&1 &
W2=$!
i=0; while kill -0 "$W2" 2>/dev/null && [ "$i" -lt 30 ]; do sleep 0.1; i=$((i + 1)); done
kill -0 "$W2" 2>/dev/null && { bad "second watcher keeps running"; kill "$W2" 2>/dev/null; }
kill -0 "$WP" 2>/dev/null || bad "first watcher stopped"

# a partial first line is retried and opened once complete
GID2=aaaaaaaa-0000-4000-8000-000000000003
meta "$GID2" "$RID" Late w > "$DAY/rollout-2026-01-01T00-00-04-partial.jsonl"
wait_lines 3
eq "$(sed -n 3p "$T/pane.log" | cut -d' ' -f1-3)" "open codex $GID2" "completed first line is picked up"

grep -q "$OLD" "$T/pane.log" && bad "an old child of a resumed root got a pane"

# the watcher ends with the agent
kill "$SP" 2>/dev/null; wait "$SP" 2>/dev/null
i=0; while kill -0 "$WP" 2>/dev/null && [ "$i" -lt 30 ]; do sleep 0.1; i=$((i + 1)); done
kill -0 "$WP" 2>/dev/null && bad "watcher outlives the agent"
[ ! -e "$T/tmp/rexcraft-panes-$(id -u)/watch-codex-$RID.pid" ] || bad "pidfile left behind"

# omp: children are the .jsonl files in the folder beside the root session file; older and non-jsonl files get no pane
: > "$T/pane.log"
ORID=aaaaaaaa-0000-4000-8000-0000000000a0
mkdir -p "$T/o/root"
: > "$T/o/root.jsonl"
touch -t 201901010000 "$T/o/root.jsonl"
printf '{"type":"session"}\n' > "$T/o/root/Old.jsonl"
touch -t 202001010000 "$T/o/root/Old.jsonl"
sleep 60 &
OS=$!
env TMPDIR="$T/tmp" REXCRAFT_PANE="$T/pane" "$W" omp "$ORID" "$OS" "$T/o/root.jsonl" > /dev/null 2>&1 &
OP=$!
sleep 0.5
printf '{"type":"session"}\n' > "$T/o/root/Explore.jsonl"
printf 'x\n' > "$T/o/root/Explore.md"
wait_lines 1
eq "$(sed -n 1p "$T/pane.log")" "open omp aaaaaaaa-Explore omp Explore $T/o/root/Explore.jsonl $OS omp" "omp child pane args"
printf '{"type":"session"}\n' > "$T/o/root/Review.jsonl"
wait_lines 2
eq "$(sed -n 2p "$T/pane.log" | cut -d' ' -f1-3)" "open omp aaaaaaaa-Review" "second omp child pane"
sleep 2.5
eq "$(lines)" 2 "omp old, non-jsonl and repeated files open nothing more"
kill "$OS" 2>/dev/null; wait "$OS" 2>/dev/null
i=0; while kill -0 "$OP" 2>/dev/null && [ "$i" -lt 30 ]; do sleep 0.1; i=$((i + 1)); done
kill -0 "$OP" 2>/dev/null && bad "omp watcher outlives the agent"

[ "$FAILED" = 0 ] && echo "watch-test: PASS" || exit 1
