#!/usr/bin/env bash
# rexcraft bootstrap: fetch or update the checkout, then run scripts/install.sh with the same flags.
# curl -fsSL https://raw.githubusercontent.com/$REXCRAFT_GH/main/install.sh | bash
# Flags: --from <path|git-url> (or REXCRAFT_SRC), --dir <path> (or REXCRAFT_DIR); the rest goes to scripts/install.sh.
set -euo pipefail

REXCRAFT_GH="prashanth-cn/rexcraft"
src="${REXCRAFT_SRC:-}"
dir="${REXCRAFT_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/rexcraft}"
args=()
while [ $# -gt 0 ]; do
  case "$1" in
    --from) [ $# -ge 2 ] || { echo "Error: --from needs a value" >&2; exit 2; }; src="$2"; shift 2 ;;
    --from=*) src="${1#--from=}"; shift ;;
    --dir) [ $# -ge 2 ] || { echo "Error: --dir needs a value" >&2; exit 2; }; dir="$2"; shift 2 ;;
    --dir=*) dir="${1#--dir=}"; shift ;;
    *) args+=("$1"); shift ;;
  esac
done

[ "$(uname -s)" = Darwin ] || { echo "Error: rexcraft supports macOS only." >&2; exit 1; }
command -v git >/dev/null 2>&1 || { echo "Error: git not found. Install it: xcode-select --install" >&2; exit 1; }
if ! command -v rex >/dev/null 2>&1 \
  && [ ! -x "${REX_BIN_DIR:-/nonexistent}/rex" ] \
  && [ ! -x "$HOME/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS/rex" ]; then
  echo "Error: rex not found. Install Rex Terminal from https://www.superlogical.com/rex" >&2
  exit 1
fi
command -v jq >/dev/null 2>&1 || { echo "Error: jq not found. Install it: brew install jq" >&2; exit 1; }

if [ -z "$src" ] && [ -f "$0" ] && [ -f "$(dirname "$0")/scripts/install.sh" ]; then
  dir="$(cd "$(dirname "$0")" && pwd)"
elif [ -d "$dir/.git" ]; then
  echo "==> Updating $dir"
  git -C "$dir" pull --ff-only --quiet
else
  [ -e "$dir" ] && [ -n "$(ls -A "$dir" 2>/dev/null)" ] && { echo "Error: $dir exists and is not a rexcraft checkout; use --dir" >&2; exit 1; }
  echo "==> Cloning into $dir"
  mkdir -p "$(dirname "$dir")"
  git clone --quiet "${src:-https://github.com/$REXCRAFT_GH.git}" "$dir"
fi

exec bash "$dir/scripts/install.sh" ${args[@]+"${args[@]}"}
