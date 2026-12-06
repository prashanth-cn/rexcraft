---
description: Where to run work inside Rex: panes, floats, tabs, sessions
alwaysApply: true
---

# Rex Spatial Orchestration Rules (`rexcraft`)

When running inside Rex (`$REX_BLOCK` is set), treat the terminal as a **spatial workspace**, not a single scrolling pane.

## Spatial Placement Matrix (Default Policy)

To open another agent like you, omit `agent=` (or pass `agent=self`): rexcraft opens the same harness you run in, whatever model you are. Name a different agent only when the user asks for it. Run it as `rex do -b "$REX_BLOCK" ...` so rexcraft reads your pane, not the focused one.

1. **Same pane (in-process):** Fast read-only lookups, file edits, and <10s commands (use your own subagent tool for quick research).
2. **Side-by-side split (`rex split -b "$REX_BLOCK" --split=right --ratio 40`):** Live test/check runs, pair-worker agents (`rex do -b "$REX_BLOCK" agent_dispatch placement=split_right`), or log tailing the user wants to watch alongside you.
3. **Floating overlay (`rex do float_lazygit`, `rex do -b "$REX_BLOCK" agent_dispatch placement=float`, `rex do float_agent_diff`):** Ephemeral diff reviews, `lazygit`, or side questions that shouldn't disturb tiled splits.
4. **Same session, dedicated tab (`rex window new NAME` or `rex do -b "$REX_BLOCK" swarm_grid`):**
   - **Visible, human-steerable parallel workers:** When the user asks for multi-step parallel coding workers or interactive sub-agents they may want to watch or steer live, prefer spawning visible Rex panes (a `"Workers"` tab via `rex do -b "$REX_BLOCK" swarm_grid` or labeled panes from `rex do -b "$REX_BLOCK" agent_dispatch`, the same harness as you unless the user names another) and supervise them via `rex capture -b <id> --trim --unwrap`, `rex block call -b <id> program_status`, and `rex send` / `rex send-key`.
   - **Dev servers:** Always launch dev servers in an unfocused interactive shell tab (`rex window new Server --focus=false --json`, then `rex send` + `rex send-key enter`) so `Ctrl+C` or crashes return to a reusable shell prompt. Never run a dev server directly with `--keep-open`.
5. **Isolated new session (`rex new NAME` or `rex do -b "$REX_BLOCK" agent_dispatch placement=new_session`):** Separate repos, independent feature worktrees, or long autonomous runs. Use `rex do promote_tab_to_session` to promote a running tab without killing its processes.
6. **Remote host offloading (`rex -S <host> ...` or `rex do -b "$REX_BLOCK" agent_dispatch host=<host>`):** Offer remote offloading when running heavy builds/renders or jobs that should outlast this Mac.

## Hygiene & Conventions
- **Use `rex open <url-or-file>`** instead of `open` so `localhost` ports on remote hosts auto-forward to the user's browser.
- **Pass `--focus=false`** for background tabs/splits unless the user asked to see them immediately.
- **Always save full IDs** (`.session_id`, `.window_id`, `.block_ids[0]`) from `--json` output rather than relying on mutable labels.
- **Name the session proactively:** On the first request that identifies the task, run `rex session rename <label>` without waiting to be asked (2–4 lowercase hyphenated words, e.g. `fix-login-redirect`; keep the existing label if it already describes the work). Use the same naming style for new sessions and tabs.
- **Turn this off with `rexcraft settings` (agents.<name>.panes).**
- **Load the `rexcraft` skill** whenever using custom `rexcraft` Lua actions (`agent_dispatch`, `swarm_grid`, `mission_control`, `agent_remote`, `project_open`, `project_workspace`, `promote_tab_to_session`, `reopen_window`, `run_in_split`, `float_agent_diff`, `float_lazygit`, `float_shell`, `git_stage_pick`, `git_new_branch`, `focus_zen`, `guardian_start`, `rexcraft_help`, `rexcraft_docs`, `rexcraft_settings`).
