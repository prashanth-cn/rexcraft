# Settings and config

The settings screen, the `rexcraft settings` command and the `config.lua` file. [Back to the README](../README.md).

## Settings screen

`rexcraft settings` (or `Alt+Cmd+L ,`) opens a screen of toggles. `rexcraft settings list|get|set|reset` does the same from a script. Values are saved in a managed block of `config.lua` that wins over the rest of the file. Keys, leaders, ratios, floats, swarms, `agent_order` and `projects_dir` stay in the config file.

| Key | Default | What it gates |
| --- | --- | --- |
| `agents.<name>.panes` | on | The agent's rexcraft skill and spatial rules (base Rex session-start stays on) |
| `agents.<name>.watch` | default | That agent's subagent panes: default, off, split, tab, float |
| `subagents.watch` | off | Default placement of subagent panes |
| `subagents.close_after` | 30 | Seconds a finished subagent pane stays |
| `guardian.labels` `guardian.ports` `guardian.zoom_on_fail` | on | Pane labels, port detection, zoom of a failed test pane |
| `workspace.git` | on | Git tab in project workspaces |
| `resume.<name>` | on | rexcraft's resume rules: agy, omp, droid, nvim, lazygit, htop, npm_dev |
| `shell.browser` `shell.aliases` | on | `BROWSER="rex open"`, and the `rdo rls ropen rcap` aliases |
| `dispatch.auto_close` | off | Seconds before a finished prompted `agent_dispatch` pane closes (`off`, `0`, `10`, `30`, `60`, `300`) |

## Configure

Edit `~/.config/rexcraft/config.lua`. The installer owns the block at the top. Write your own settings below it. Your settings win over the defaults. Set fields; assigning a whole table replaces what the installer wrote (`keys`, `guardian`).

```lua
-- below the installer block
cfg.agents = {
  aider = { title = "Aider", label = "aider", cmd = { "aider" } },
  opencode = false,                               -- remove an agent
}
cfg.swarms = { grid = { workers = 6 } }           -- the title follows the worker count
cfg.ratios = { split_right = 0.5 }
cfg.keys.hint = "shift+/"                         -- key after a leader that shows the hints
cfg.keys.resize_mode = { left = { "a", "left" } } -- resize mode keys: left, down, up, right, balance, exit
cfg.keys.override = {
  help = "alt+cmd+h",                             -- move a key
  focus_zen = false,                              -- unbind
}
cfg.keys.add = {
  { id = "tests", seq = "agent", key = "y", action = "run_in_split", args = { cmd = "just test" }, title = "Run tests" },
}
cfg.subagents = { watch = "split" }               -- "off" (default), "split", "tab" or "float"
```

Press a leader key twice to send it to the pane. Other keys: `default_agent`, `agent_order`, `floats`, `guardian`, `projects_dir`, `viewer`. See `lua/rexcraft/config.lua` for every default.
