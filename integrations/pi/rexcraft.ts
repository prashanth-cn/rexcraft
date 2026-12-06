// rexcraft extension for pi and oh-my-pi: reports the session to Rex and, in pi, adds the rexcraft rules to the system prompt
import { execFileSync, spawn } from "node:child_process";
import { existsSync, realpathSync } from "node:fs";
import { basename, dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const agent = (process.env.REXCRAFT_EXT_AGENT || basename(process.execPath)) === "omp" ? "omp" : "pi";

function hookPath(): string {
  const dir = process.env.REXCRAFT_DIR || dirname(dirname(dirname(realpathSync(fileURLToPath(import.meta.url)))));
  return join(dir, "bin", "rexcraft-hook");
}

export default function (pi: any) {
  const rules = new Map<string, string>();

  // omp publishes its own resume record after the first prompt, so the report is repeated at each agent end
  const report = (event: string) => (_event: any, ctx: any) => {
    try {
      if (!process.env.REX_BLOCK) return;
      const hook = hookPath();
      if (!existsSync(hook)) return;
      const sm = ctx?.sessionManager;
      const payload = JSON.stringify({
        session_id: sm?.getSessionId?.(),
        cwd: process.cwd(),
        transcript_path: sm?.getSessionFile?.(),
        pid: process.pid,
      });
      const child = spawn(hook, [agent, event], { detached: true, stdio: ["pipe", "ignore", "ignore"] });
      child.on("error", () => {});
      child.stdin.on("error", () => {});
      child.stdin.end(payload);
      child.unref();
    } catch {}
  };
  pi.on("session_start", report("session-start"));
  pi.on("agent_end", report("report"));

  // omp gets the rules from its rules folder (alwaysApply), so only pi injects them here
  if (agent !== "pi") return;
  pi.on("before_agent_start", (event: any, ctx: any) => {
    try {
      if (!process.env.REX_BLOCK) return;
      const opts = event?.systemPromptOptions;
      if (!opts) return;
      const id = String(ctx?.sessionManager?.getSessionId?.() ?? "");
      let text: string | undefined = rules.get(id);
      if (text === undefined) {
        rules.set(id, "");
        text = execFileSync(hookPath(), [agent, "context"], { encoding: "utf8", timeout: 3000, stdio: ["ignore", "pipe", "ignore"] });
        rules.set(id, text);
      }
      const cur = String(opts.appendSystemPrompt ?? "");
      if (text.trim() && !cur.includes(text.trim())) opts.appendSystemPrompt = `${cur ? `${cur}\n\n` : ""}${text}`;
    } catch {}
  });
}
