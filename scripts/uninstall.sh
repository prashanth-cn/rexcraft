#!/usr/bin/env bash
# uninstall.sh — remove what install.sh added; leaves leaf, other plugins and the rest of your config alone
# Usage: uninstall.sh [--yes] [--no-reload]

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC2034 # read by unlink_ours in lib.sh
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
# shellcheck source=lib.sh
. "$SCRIPT_DIR/lib.sh"

YES=0
RELOAD=1
for arg in "$@"; do
  case "$arg" in
    --yes) YES=1 ;;
    --no-reload) RELOAD=0 ;;
    *) echo "Usage: $0 [--yes] [--no-reload]" >&2; exit 2 ;;
  esac
done

echo "==> Uninstalling rexcraft..."

"$SCRIPT_DIR/guardian-ctl.sh" uninstall-service || true
"$SCRIPT_DIR/guardian-ctl.sh" stop || true

CONF_DIR="$(rex_conf_dir)"
unlink_ours "$CONF_DIR/rexcraft"
for a in $(bash "$SCRIPT_DIR/integrations.sh" list); do bash "$SCRIPT_DIR/integrations.sh" remove "$a"; done

block_remove "$CONF_DIR/init.lua" "-- >>> rexcraft >>>" "-- <<< rexcraft <<<"
block_remove "$HOME/.zshrc" "# >>> rexcraft >>>" "# <<< rexcraft <<<"

CFG="$(cfg_file)"
if [ -f "$CFG" ] && [ "$YES" = 0 ] && { : < /dev/tty; } 2>/dev/null; then
  printf 'Delete your rexcraft config %s? [y/N] ' "$CFG" > /dev/tty
  read -r ans < /dev/tty || ans=""
  case "$ans" in
    y|Y|yes) rm -f "$CFG"; rmdir "$(dirname "$CFG")" 2>/dev/null || true; echo "removed: $CFG" ;;
  esac
fi
[ -f "$CFG" ] && echo "kept: $CFG"

if [ "$RELOAD" = 1 ]; then
  if REX_BIN="$(find_rex 2>/dev/null)"; then "$REX_BIN" config reload || true; fi
fi

echo "rexcraft uninstalled."
