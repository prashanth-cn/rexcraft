<p align="center"><img src="assets/icon-anim.svg" width="160" alt="rexcraft icon"></p>

# rexcraft

Key bindings and commands for [Rex Terminal](https://www.superlogical.com/rex). Open your coding agents in splits, floating panes, worker tabs, worktrees or on remote hosts, and keep them side by side while they work.

![Command launcher over a tiled Rexcraft workspace](assets/screenshot-launcher.png)

| Floating `lazygit` (`⌥⌘g`) | Settings float (`⌥⌘l ,`) |
| --- | --- |
| ![Floating lazygit overlay](assets/screenshot-float.png) | ![Rexcraft settings float](assets/screenshot-settings.png) |

## What you get

- Open any agent beside you with one key: Claude Code, agy, Codex, OpenCode, pi, oh-my-pi, Copilot CLI or Droid.
- Agents open their own helpers in visible panes. Multi-model harnesses like pi and omp open themselves, not the vendor CLI.
- Watch subagents in their own panes.
- Panes come back after a Rex restart (resume).
- Floating lazygit and a floating shell.
- A settings screen (`rexcraft settings`) to switch any of it off.

## Install

```sh
curl -fsSL https://raw.githubusercontent.com/prashanth-cn/rexcraft/main/install.sh | bash
```

From a clone, run `./install.sh`. Check the result with `scripts/doctor.sh`. For requirements, flags, components and uninstall, see [docs/install.md](docs/install.md).

## First keys

| Key | What it does |
| --- | --- |
| `⌥⌘/` | Help and command launcher |
| `⌃space d` | Dispatch picker: pick an agent and where it opens |
| `⌃space s` | Default agent in a split on the right |
| `⌃space f` | Default agent in a floating pane |
| `⌃space t` | Swarm: parallel workers in a grid, in a new tab |
| `⌥⌘g` | Floating lazygit |
| `⌃space m` | Mission Control: jump to any agent pane |
| `⌥⌘l ,` | Settings |

All keys are in [docs/keys.md](docs/keys.md).

## Supported agents

Claude Code, agy, Codex, OpenCode, pi, oh-my-pi (omp), Copilot CLI and Droid. What each one supports is in [docs/agents.md](docs/agents.md).

## Docs

- [Install](docs/install.md): requirements, flags, components, doctor, uninstall.
- [Keys](docs/keys.md): every key and command.
- [Agents](docs/agents.md): what each agent supports, subagent watch panes.
- [Settings](docs/settings.md): the settings screen and `config.lua`.
- [Development](docs/development.md): folder structure, checks, tests.

## License

MIT. See `LICENSE`.
