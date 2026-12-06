---
name: rexcraft
description: Drive the Rexcraft Lua Command Center from Claude Code, agy, Codex, OpenCode, pi, oh-my-pi (omp), Copilot CLI and Droid (spatial multi-agent dispatch, swarm grids, floating overlays, Mission Control, tab-to-session promotion, and remote host offloading via `rex do`). Use it inside Rex ($REX_BLOCK set) when starting a dev server, long tests, parallel workers or subagents the user may watch.
---

# Rexcraft

Run an action with `rex do <action> [key=value ...]`, or from the Rex command palette. Add `--json` to inspect IDs (`.block_ids[0]` for splits/tabs/swarms, `.initial_windows[0].block_ids[0]` for `new_session`, `.block_id` for `rex split`).

Every agent that loads this skill shares it.

To open another agent like you, omit `agent=` (or pass `agent=self`): rexcraft opens the same harness you run in, whatever model you are. Name a different agent only when the user asks for it. Run it as `rex do -b "$REX_BLOCK" ...` so rexcraft reads your pane, not the focused one.

Agent keys for `agent=` (or `default`, or `self`): `agy`, `agy_plan`, `claude`, `claude_plan`, `codex`, `opencode`, `pi`, `omp`, `copilot`, `droid`, `shell`, plus any agent in the user's config.

## Available Actions

| Action | Arguments | Purpose |
| :--- | :--- | :--- |
| `agent_dispatch` | `agent?` (default `self`: your own harness; from a plain shell, `default`), `placement?`, `prompt?`, `label?`, `cwd?`, `worktree?`, `host?`, `auto_close?` (`off`, `on`, or seconds; follows `dispatch.auto_close` when a prompt is given) | Start an agent. `placement`: `split_right`, `split_below`, `float`, `new_tab`, `new_session`, `worktree_tab`, `swarm:<key>` or `remote:<host>`. `host=<host>` replaces `placement`. Without `placement`, interactive keys open a picker and CLI calls default to `split_right` |
| `swarm_grid` | `swarm?` (`grid`, `stack` or any configured swarm), `agent?`, `cwd?`, `label?` | Open a worker tab of one agent |
| `mission_control` | none | Switcher across all sessions, most urgent first. Without a UI it returns `entries` (session, window, block, label, app, state, kind) |
| `agent_remote` | `host?`, `agent?` | Open an agent session on a remote host (`host` is a name from `rex hosts`) |
| `float_lazygit` | none | Floating `lazygit` in the current repo |
| `float_shell` | none | Floating scratch shell in the current directory |
| `float_agent_diff` | none | Floating overlay: agent on the left, `lazygit` on the right |
| `project_open` | `path?`, `mode?` (`workspace`, `session`, `tab`, `tab_shell`), `agent?` | Open a project from the projects dir |
| `project_workspace` | `path?` | Open or jump to the workspace of the current repo (git, dev server, agent) |
| `promote_tab_to_session` | `label?` | Move the active tab, with its processes, to a new session |
| `reopen_window` | `index?`, `label?`, `list?`, `force?` | Reopen the last closed tab/pane via live Rex undo (~1 min), or restore a closed tab (splits, cwds, resumed agents) from guardian history. Deduplicates against already-open tabs and recent reopens (`reopened: "already_open"`). Pass `list=true --json` to inspect closed tabs |
| `run_in_split` | `cmd?`, `label?`, `ratio?` | Run a command in a bottom split that stays open |
| `git_stage_pick` | none | Pick unstaged files and `git add` them |
| `git_new_branch` | none | Ask for a name, then `git switch -c` |
| `focus_zen` | none | Zoom the pane and toggle the sidebar |
| `guardian_start` | none | Start the guardian daemon |
| `rexcraft_help` | none | Searchable list of every rexcraft command |
| `rexcraft_docs` | none | Read the README in a floating viewer |
| `rexcraft_settings` | none | Float with the rexcraft toggles (`rexcraft settings` in a shell does the same) |

## Recipes for Visible Sub-Agents

### Start a worker like you in a side split and supervise it
```sh
out=$(rex do -b "$REX_BLOCK" agent_dispatch placement=split_right label="worker-tests" prompt="Run the test suite and fix failures" --json)
blk=$(printf '%s' "$out" | jq -r '.block_ids[0]')
# Inspect status or output later:
rex block call -b "$blk" program_status
rex capture -b "$blk" --trim --unwrap | tail -n 80
```

### Start an agent in a git worktree
```sh
rex do -b "$REX_BLOCK" agent_dispatch placement=worktree_tab worktree=feat-audit prompt="Audit the lint setup" --json
```

### Open a lead + workers tab
```sh
rex do -b "$REX_BLOCK" swarm_grid swarm=stack label="Swarm" --json
```

### Offload a heavy job to a remote host
```sh
rex do -b "$REX_BLOCK" agent_dispatch host=<host> label="remote-batch" prompt="Run the full build and test run" --json
```

### Visible Claude Code workers (when the user asks for a specific agent)
```sh
# One steerable claude pane beside you
rex do -b "$REX_BLOCK" agent_dispatch agent=claude placement=split_right label="claude-tests" prompt="Run the tests and fix failures" --json
# A lead + workers claude swarm tab, or plan-mode claude in an isolated worktree
rex do -b "$REX_BLOCK" swarm_grid swarm=stack agent=claude label="Workers" --json
rex do -b "$REX_BLOCK" agent_dispatch agent=claude_plan placement=worktree_tab worktree=feat-x prompt="Plan feature X" --json
```

Claude Code reports its own status to Rex: the root record goes `blocked` when it waits for the user, and each subagent or background task gets a child record. `rex block call -b <id> program_status` shows them.

With `subagents.watch` on, subagents that an agent starts itself also get a watch-only pane. You cannot steer it. Only `agent_dispatch` and `swarm_grid` give steerable panes.

Turned off per agent with `rexcraft settings`.
