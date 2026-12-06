# Agents

What each agent supports, how to open "another agent like you", and subagent watch panes. [Back to the README](../README.md).

Every agent gets the rexcraft skill. On top of that:

| | claude | agy | codex | opencode | pi | omp | copilot | droid |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Dispatch | yes | yes | yes | yes | yes | yes | yes | yes |
| Own keys | c, ⇧c | g, ⇧g | o, ⇧o | picker | picker | picker | picker | picker |
| Resume after restart | Rex hook | hook | hook | no | extension | extension | hook | hook |
| Rules | link | hook | hook | no | extension | link | in progress | in progress |
| Subagent watch panes | plugin | hook | rollout watcher | no | none | session watcher | in progress | in progress |
| Pane label | yes | yes | yes | yes | yes | yes | yes | yes |

"Link" means a rules file in the agent's own folder. "Hook" and "extension" mean rexcraft adds the rules, or reports the session to Rex, when a session starts.

- Codex: rexcraft starts it as `codex --no-daemon`, so its hooks run in the pane's own process. Approve rexcraft's hook once with `/hooks`. Rex's own codex hook is optional.
- OpenCode: skill only. Its plugins run in a shared background service, outside the pane.
- pi: the skill, the rules (added to the prompt by the rexcraft extension), resume and the label. It has no subagents, so no watch panes. It opens pi panes for workers.
- omp: the skill, the rules file, resume and the label from the extension, and subagent watch panes.
- Copilot and Droid: the skill, dispatch, resume and the label work now. Droid's rules hook is wired (pending live model verification); Copilot rules and subagent watch panes for both are in progress, pending model access.
- OpenCode and oh-my-pi also read Claude Code's skills folder, so they see the rexcraft skill while Claude's integration is on.

## Open another agent like you

To open another agent like you from a script or an agent, run `rex do -b "$REX_BLOCK" agent_dispatch` without `agent=` (or with `agent=self`): rexcraft opens the harness running in that pane. Multi-model harnesses open themselves (pi opens pi, omp opens omp, not the vendor CLI). From a plain shell it opens `default_agent`. Name an agent only when you want a specific one. The dispatch picker lists only installed agents (reload Rex after installing one).

## Subagent watch panes

Opt in with `subagents.watch`. Each subagent that a running agent starts gets a watch-only pane. The pane follows the subagent, then closes `close_after` seconds after it ends.

- Claude Code: needs the `rexcraft-panes` plugin. The `claude` install component adds it, and needs the `claude` CLI.
- agy: needs the `agy` component, whose plugin hook opens the pane.
- Codex: needs the `codex` component. A watcher follows the subagent rollouts under `~/.codex/sessions`.
- omp: needs the `omp` component. A watcher follows the session folder of the root session.
- pi and OpenCode: none. Copilot and Droid: in progress.

You cannot steer a watch pane. Steerable agents come only from rexcraft's own `agent_dispatch` and swarm actions.
