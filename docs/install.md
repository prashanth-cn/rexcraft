# Install

Requirements, install, flags, components, doctor and uninstall. [Back to the README](../README.md).

## Requirements

- macOS and Rex Terminal.
- `git` and `jq`. The shell helpers need `zsh`.
- Recommended: `lazygit`.
- Optional: `claude`, `agy`, `codex`, `opencode`, `pi`, `omp`, `copilot`, `droid` (only to launch that agent) and `leaf` (the docs viewer; `less` is the fallback).
- Each agent must be on the login PATH (`~/.zprofile`), because Rex panes and resume start it with that PATH. An agent found only in `~/.zshrc` still works from the picker, since rexcraft starts it by its full path. `scripts/doctor.sh` warns about it, and Rex resume needs the `~/.zprofile` entry.

Example for `~/.zprofile`:

```sh
export PATH="$HOME/bin:$PATH"
```

## Install

```sh
curl -fsSL https://raw.githubusercontent.com/prashanth-cn/rexcraft/main/install.sh | bash
```

The installer opens a component checklist (arrows, space, enter). For a run without questions:

```sh
curl -fsSL https://raw.githubusercontent.com/prashanth-cn/rexcraft/main/install.sh | bash -s -- --yes --components=lua,shell,agy,claude
```

From a clone, run `./install.sh`.

## Components

`lua`, `shell`, `claude`, `agy`, `codex`, `opencode`, `pi`, `omp`, `copilot`, `droid`, `guardian`, `service`.

Each agent component links the rexcraft skill (and rules, where the agent loads them from a folder). `claude` also installs the `rexcraft-panes` plugin.

Other flags: `--projects-dir`, `--agent`, `--agent-leader`, `--layout-leader`, `--no-reload`.

## Check and uninstall

Check the result with `scripts/doctor.sh`. It warns when an agent is not on the login PATH.

`scripts/uninstall.sh` removes the links, hooks and config blocks. It keeps your `config.lua` (unless you confirm) and the checkout.

## What rexcraft changes in other tools

- It edits only its own entries, with a backup: in `~/.codex/hooks.json` and in `~/.factory/settings.json`.
- It creates `~/.copilot/hooks/rexcraft.json`, and links the skill, rules and extension files into each agent's own folders.
- It never edits your AGENTS.md, copilot-instructions.md or `~/.claude/settings.json` hooks directly (the `claude` component runs `claude plugin install`). `scripts/uninstall.sh` removes all of it.
