#!/usr/bin/env bash
# rexcraft agy plugin: hands every hook event to the shared bin/rexcraft-hook
HOOK="$(cd -P "$(dirname "$0")/../.." 2>/dev/null && pwd -P)/bin/rexcraft-hook"
[ -x "$HOOK" ] || { cat >/dev/null 2>&1; printf '{}\n'; exit 0; }
exec "$HOOK" agy "${1:-}"
