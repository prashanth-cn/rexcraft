# Development

Folder structure, checks, tests and the key table. [Back to the README](../README.md).

## Folder structure

```text
install.sh        curl bootstrap
lua/rexcraft/     config, keys, actions
scripts/          install, uninstall, doctor, check, key table
shell/            zsh helpers (rhelp, rstatus, rwrap)
daemons/          guardian: pane labels, ports, failure zoom
agy-plugin/       agy hooks and plugin
skill/            the rexcraft skill every agent links
rules/            placement rules (omp rules file, hook and extension context)
claude/           Claude Code rule
claude-mod/       rexcraft-panes plugin for Claude Code
integrations/     pi and omp extension
bin/              hook, report, watch and pane helpers
bin/fmt/          transcript formatters for watch panes
tests/            unit, install and pane tests
assets/           icon (SVG, PNG, animated SVG)
```

## Checks

`scripts/check.sh` runs syntax checks, lint, JSON checks, the agy plugin check, the config load, the key table check, the tests and a check that the links in the docs resolve. `scripts/check.sh --hygiene` adds a scan for leaked private names.

Tests are in `tests/` (unit, hook, pane, watch, fmt, ext, checklist, doctor, settings and install tests) plus `claude plugin test claude-mod`.

## The key table

The table in [keys.md](keys.md) is generated from the defaults. To print it, run `rex do scripts/keytable.lua defaults=1`, then paste it between the `keys:begin` and `keys:end` markers. `scripts/check.sh` runs `rex do scripts/keytable.lua check=1`, which fails when the table is out of date.
