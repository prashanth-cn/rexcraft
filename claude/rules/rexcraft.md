# Rex Spatial Orchestration (`rexcraft`, Claude Code)

Applies only when `$REX_BLOCK` is set (Claude Code is running inside a Rex pane). Rex's own `rex` skill and SessionStart hook cover the CLI basics; this rule covers *where* work should run. Load the `rexcraft` skill before calling any `rex do <rexcraft_action>`.

## In-process `Agent` subagents vs. visible Rex panes

- **Use an in-process `Agent` subagent** for work whose result only you need: searches, reading many files, running a test suite and reporting pass/fail, a review that returns findings. The user doesn't watch it, and only its summary comes back to you. Rex already shows each subagent as a child status record on this pane, so it doesn't need a pane of its own.
- **Spawn a visible Rex pane** when the user may want to watch, steer, or take over the work: an interactive pair agent, a long coding job, anything that may ask its own questions, or when the user asks for "workers", "a swarm", or "another claude/agy/codex". Supervise it with `rex block call -b <id> program_status`, `rex capture -b <id> --trim --unwrap | tail -n 80`, and `rex send` / `rex send-key`.

## Placement matrix

To open another agent like you, omit `agent=` (or pass `agent=self`): rexcraft opens the same harness you run in, whatever model you are. Name a different agent only when the user asks for it. Run it as `rex do -b "$REX_BLOCK" ...` so rexcraft reads your pane, not the focused one.

1. **This pane:** reads, edits, and commands that finish in under ~10 s.
2. **Side split** (`rex do -b "$REX_BLOCK" agent_dispatch placement=split_right prompt="…" --json`, or `rex split -b "$REX_BLOCK" --split=right --ratio 40`): one pair worker, a live test or log tail the user watches beside you.
3. **Floating overlay** (`rex do float_lazygit`, `rex do float_shell`, `rex do -b "$REX_BLOCK" agent_dispatch placement=float`, `rex do float_agent_diff`): short diff reviews and side questions that shouldn't change the tiled layout.
4. **Dedicated tab in this session** (`rex do -b "$REX_BLOCK" swarm_grid swarm=stack label="Workers" --json`, or `rex window new NAME`): parallel, steerable workers. Name `agent=` only when the user asks for a specific agent (keys: `agy`, `agy_plan`, `claude`, `claude_plan`, `codex`, `opencode`, `pi`, `omp`, `copilot`, `droid`, `shell`).
5. **Isolated session or worktree** (`placement=new_session`, `placement=worktree_tab worktree=<name>`): separate repos, parallel feature branches, long autonomous runs. `rex do promote_tab_to_session label=<name>` moves a running tab out without killing its processes.
6. **Remote host** (`rex do -b "$REX_BLOCK" agent_dispatch host=<host>` or `rex -S <host> …`): offer it for heavy builds, renders, or jobs that should outlast this Mac.

## Hygiene

- **Dev servers** go in an unfocused shell tab: `rex window new Server --focus=false --json`, then `rex send` + `rex send-key enter`. Never run them with `--keep-open`, so `Ctrl+C` or a crash leaves a reusable shell prompt.
- **Use `rex open <url-or-file>`**, not `open`: it forwards `localhost` ports from remote hosts to the user's browser.
- Pass `--focus=false` for background tabs and splits unless the user wants to see them now.
- Save full IDs (`.session_id`, `.window_id`, `.block_ids[0]`) from `--json` output; labels change.
- Name new sessions and tabs with 2–4 lowercase hyphenated words.
- Don't emit OSC 7501 yourself for this pane: Claude Code already reports its root status, its questions, and one child record per subagent or background task.
