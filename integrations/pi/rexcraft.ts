// rexcraft extension for pi and oh-my-pi: reports the session to Rex and, in pi, adds the rexcraft rules to the system prompt
import { execFileSync, spawn } from "node:child_process";
import { existsSync, realpathSync } from "node:fs";
import { basename, dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const selfUrl = fileURLToPath(import.meta.url);
const envAgent = process.env.REXCRAFT_EXT_AGENT;
const agent = envAgent
  ? (envAgent === "omp" ? "omp" : "pi")
  : (basename(process.execPath) === "omp" || basename(process.argv[1] || "") === "omp" || selfUrl.includes("/.omp/") ? "omp" : "pi");

function hookPath(): string {
  const dir = process.env.REXCRAFT_DIR || dirname(dirname(dirname(realpathSync(selfUrl))));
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
      const hasPromptStr = !opts && typeof event?.systemPrompt === "string";
      if (!opts && !hasPromptStr) return;
      const hook = hookPath();
      if (!existsSync(hook)) return;
      const id = String(ctx?.sessionManager?.getSessionId?.() ?? "");
      let text: string | undefined = rules.get(id);
      if (text === undefined) {
        rules.set(id, "");
        text = execFileSync(hook, [agent, "context"], { encoding: "utf8", timeout: 3000, stdio: ["ignore", "pipe", "ignore"] });
        rules.set(id, text);
      }
      const trimmed = text.trim();
      if (!trimmed) return;
      if (opts) {
        const cur = String(opts.appendSystemPrompt ?? "");
        if (!cur.includes(trimmed)) opts.appendSystemPrompt = `${cur ? `${cur}\n\n` : ""}${text}`;
      } else if (hasPromptStr) {
        const cur = String(event.systemPrompt);
        if (!cur.includes(trimmed)) return { systemPrompt: `${cur ? `${cur}\n\n` : ""}${text}` };
      }
    } catch {}
  });
}
