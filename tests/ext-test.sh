#!/usr/bin/env bash
# ext-test.sh — integrations/pi/rexcraft.ts (pi and omp extension) driven by a fake extension API and a stub hook
# Exit 77 = skipped (check.sh prints the last line as the reason); needs node with TypeScript support, else only a syntax check runs
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
if ! command -v node >/dev/null 2>&1; then
  echo "node not on PATH; the extension is untested"
  exit 77
fi
if [ -n "${REXCRAFT_EXT_NO_TS:-}" ] || ! node -e 'process.exit(process.features.typescript ? 0 : 1)' >/dev/null 2>&1; then
  X="$(mktemp -d)"
  trap 'rm -rf "$X"' EXIT
  if node -e 'process.exit(typeof require("node:module").stripTypeScriptTypes === "function" ? 0 : 1)' >/dev/null 2>&1; then
    node -e 'const m=require("node:module"),fs=require("node:fs");fs.writeFileSync(process.argv[1],m.stripTypeScriptTypes(fs.readFileSync(process.argv[2],"utf8")))' "$X/ext.mjs" "$ROOT/integrations/pi/rexcraft.ts" 2>"$X/err" &&
      node --check "$X/ext.mjs" 2>>"$X/err" || { echo "ext-test: FAIL syntax"; cat "$X/err"; exit 1; }
    echo "node has no TypeScript support; only the syntax of the extension was checked"
  else
    echo "node has no TypeScript support and cannot strip types; the extension is untested"
  fi
  exit 77
fi
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
FAILED=0
bad() { echo "ext-test: FAIL $*"; FAILED=1; }

# a copy of the repo layout whose hook is a stub that logs its arguments and stdin; the extension is loaded through a symlink
R="$T/repo"
mkdir -p "$R/integrations/pi" "$R/bin" "$T/ext" "$T/noexec/bin"
cp "$ROOT/integrations/pi/rexcraft.ts" "$R/integrations/pi/rexcraft.ts"
cat > "$R/bin/rexcraft-hook" <<SH
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$T/hook.log"
case "\$2" in
  session-start|report) cat >> "$T/hook.log"; echo >> "$T/hook.log" ;;
  context) [ -z "\${STUB_SLEEP:-}" ] || sleep "\$STUB_SLEEP"; printf '%s' "\${STUB_CONTEXT-RULES TEXT}" ;;
esac
exit \${STUB_EXIT:-0}
SH
chmod +x "$R/bin/rexcraft-hook"
ln -s "$R/integrations/pi/rexcraft.ts" "$T/ext/rexcraft.ts"
printf '#!/bin/sh\n' > "$T/noexec/bin/rexcraft-hook"

cat > "$T/driver.ts" <<'TS'
import assert from "node:assert";
import { readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";

const T = process.argv[2];
const omp = process.env.REXCRAFT_EXT_AGENT === "omp";
const handlers: Record<string, Function> = {};
const mod = await import(join(T, "ext", "rexcraft.ts"));
mod.default({ on: (name: string, fn: Function) => { handlers[name] = fn; } });
const ctx = { sessionManager: { getSessionId: () => "sess-1", getSessionFile: () => "/synthetic/s.jsonl" } };
const logFile = join(T, "hook.log");
const log = () => { try { return readFileSync(logFile, "utf8"); } catch { return ""; } };
const reset = () => writeFileSync(logFile, "");
const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));
const until = async (n: number) => { for (let i = 0; i < 150 && log().split("\n").length - 1 < n; i++) await sleep(100); };
const quiet = async (fn: () => void) => { fn(); await sleep(600); };

assert.equal(Object.keys(handlers).sort().join(","), omp ? "agent_end,session_start" : "agent_end,before_agent_start,session_start", "handlers");

// session_start spawns the hook with the session id, cwd, session file and this process's pid
reset();
process.env.REX_BLOCK = "blk";
handlers.session_start({}, ctx);
await until(2);
const lines = log().split("\n");
assert.equal(lines[0], `${omp ? "omp" : "pi"} session-start`, "hook args");
const p = JSON.parse(lines[1]);
assert.deepEqual([p.session_id, p.cwd, p.transcript_path, p.pid], ["sess-1", process.cwd(), "/synthetic/s.jsonl", process.pid], "payload");

// agent_end re-reports with the report event and the same payload
reset();
handlers.agent_end({}, ctx);
await until(2);
const rl = log().split("\n");
assert.equal(rl[0], `${omp ? "omp" : "pi"} report`, "agent_end hook args");
const rp = JSON.parse(rl[1]);
assert.deepEqual([rp.session_id, rp.cwd, rp.transcript_path, rp.pid], ["sess-1", process.cwd(), "/synthetic/s.jsonl", process.pid], "agent_end payload");
reset();
delete process.env.REX_BLOCK;
await quiet(() => handlers.agent_end({}, ctx));
assert.equal(log(), "", "agent_end without REX_BLOCK spawns nothing");
process.env.REX_BLOCK = "blk";
await quiet(() => handlers.agent_end({}, { sessionManager: { getSessionId: () => { throw new Error("boom"); } } }));
assert.equal(log(), "", "agent_end with a throwing session manager spawns nothing");

// no REX_BLOCK, a missing hook, a failing hook and a bare context: nothing spawned, nothing thrown
reset();
delete process.env.REX_BLOCK;
await quiet(() => handlers.session_start({}, ctx));
assert.equal(log(), "", "no REX_BLOCK spawns nothing");
process.env.REX_BLOCK = "blk";
process.env.REXCRAFT_DIR = join(T, "none");
await quiet(() => handlers.session_start({}, ctx));
delete process.env.REXCRAFT_DIR;
process.env.STUB_EXIT = "1";
await quiet(() => handlers.session_start({}, {}));
delete process.env.STUB_EXIT;
process.env.REXCRAFT_DIR = join(T, "noexec");
await quiet(() => handlers.session_start({}, ctx));
delete process.env.REXCRAFT_DIR;
reset();
await quiet(() => handlers.session_start({}, { sessionManager: { getSessionId: () => { throw new Error("boom"); } } }));
assert.equal(log(), "", "a throwing session manager spawns nothing");

if (!omp) {
  const go = (base: string | undefined, c: any = ctx) => {
    const ev: any = { systemPromptOptions: { appendSystemPrompt: base } };
    handlers.before_agent_start(ev, c);
    return ev.systemPromptOptions.appendSystemPrompt;
  };
  // the rules are appended once, fetched once per session, and left out when the hook prints nothing
  reset();
  const ev: any = { systemPromptOptions: { appendSystemPrompt: "base" } };
  handlers.before_agent_start(ev, ctx);
  handlers.before_agent_start(ev, ctx);
  assert.equal(ev.systemPromptOptions.appendSystemPrompt, "base\n\nRULES TEXT", "context appended once");
  assert.equal(log(), "pi context\n", "context fetched once per session");
  assert.equal(go(undefined, { sessionManager: { getSessionId: () => "sess-2" } }), "RULES TEXT", "context with no base");
  process.env.STUB_EXIT = "1";
  assert.equal(go("base", { sessionManager: { getSessionId: () => "sess-5" } }), "base", "a failing hook leaves the prompt alone");
  delete process.env.STUB_EXIT;
  // a failing hook and a hook past the timeout are each tried once per session
  for (const [mode, sess] of [["exit", "sess-6"], ["slow", "sess-7"]]) {
    reset();
    process.env.STUB_EXIT = mode === "exit" ? "1" : "";
    process.env.STUB_SLEEP = mode === "slow" ? "6" : "";
    const c = { sessionManager: { getSessionId: () => sess } };
    const t0 = Date.now();
    go("base", c);
    const first = Date.now() - t0;
    go("base", c);
    assert.equal(log(), "pi context\n", `${mode}: a failed hook runs once per session`);
    assert.ok(Date.now() - t0 < first + 1500, `${mode}: the second prompt does not wait for the hook`);
    delete process.env.STUB_EXIT;
    delete process.env.STUB_SLEEP;
  }
  process.env.STUB_CONTEXT = "";
  assert.equal(go("base", { sessionManager: { getSessionId: () => "sess-3" } }), "base", "no context when the hook prints nothing");
  delete process.env.STUB_CONTEXT;
  reset();
  delete process.env.REX_BLOCK;
  assert.equal(go("base", { sessionManager: { getSessionId: () => "sess-4" } }), "base", "no context without REX_BLOCK");
  assert.equal(log(), "", "no REX_BLOCK runs no hook for context");
  process.env.REX_BLOCK = "blk";
  // pi-mono string return API (event.systemPrompt)
  reset();
  const ret = handlers.before_agent_start({ systemPrompt: "mono-base" }, { sessionManager: { getSessionId: () => "sess-mono" } });
  assert.deepEqual(ret, { systemPrompt: "mono-base\n\nRULES TEXT" }, "pi-mono systemPrompt return");
  assert.equal(handlers.before_agent_start({ systemPrompt: "mono-base\n\nRULES TEXT" }, { sessionManager: { getSessionId: () => "sess-mono" } }), undefined, "pi-mono does not double-append");
  handlers.before_agent_start({}, ctx);
  handlers.before_agent_start({ systemPromptOptions: {} }, {});
}
TS

for agent in pi omp; do
  env -u REXCRAFT_DIR -u REX_BLOCK REXCRAFT_EXT_AGENT="$agent" node "$T/driver.ts" "$T" > "$T/out" 2> "$T/err" || { bad "$agent: $(grep -m1 -E 'AssertionError|Error' "$T/err")"; sed -n 1,12p "$T/err"; }
  [ ! -s "$T/out" ] || bad "$agent extension printed to stdout"
done

[ "$FAILED" = 0 ] && echo "ext-test: PASS" || exit 1
